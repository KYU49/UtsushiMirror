"""動画から取り出したランドマークの列を、まとめて VRM の動きにする (リアルタイムでない処理)。

カメラのトラッキング (solver.py) は「今までのフレーム」しか使えないので、なめらかにすると遅れ、
速く追うと震える。動画は先に全部のフレームを見られるので、前後のフレームを同じだけ使う。
  1. 飛んだ点を捨て、見えないあいだは前後からつなぐ (遅れは出ない)
  2. 腰・胸・腕・脚・足・頭・手・指の回転を求める。腕と脚のひねりは、肘と膝の曲がる向きから決める
  3. 止まっているところは強く、速いところは弱く、前後対称になめらかにする
  4. 足が床に着くように腰の高さを決める (両足が浮いたところだけジャンプとみなす)

座標は VRM 正規化空間 (Y 上, +Z 前, +X = モデルの左)。長さは、腰の高さを 1 とした比で返す。
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np

from .mathq import IDENT, frame, norm, q_axis_angle, q_from_matrix, q_from_to, q_inv, q_mul, q_rot, q_scale, q_slerp
from .solver import (FINGER_BONES, HAND_BONES, P_L_ANK, P_L_EAR, P_L_EL, P_L_FOOT, P_L_HIP, P_L_KNEE, P_L_SH, P_L_WR,
                     P_NOSE, P_R_ANK, P_R_EAR, P_R_EL, P_R_FOOT, P_R_HIP, P_R_KNEE, P_R_SH, P_R_WR, Solver,
                     SolverConfig, SolveResult, _swap_lr, rest_pose)

P_L_HEEL, P_R_HEEL = 29, 30
X, Y, Z = np.eye(3)
EYE_BONES = ("leftEye", "rightEye")
DEPTH_MIX = 0.45   # 腕の奥行きを、骨の長さから求めた値にどれだけ寄せるか


@dataclass
class FrameObs:
    """1 フレーム分の検出結果。画像座標は、画像の高さを 1 とした (x, y)。"""
    t: float
    pose_world: np.ndarray | None = None   # (33, 3) VRM 空間 (メートル, 腰が原点)
    pose_image: np.ndarray | None = None   # (33, 2)
    pose_vis: np.ndarray | None = None     # (33,) 見えている確からしさ。画面の外は 0
    hands: dict = field(default_factory=dict)  # "left"/"right" (本人の左右) → 手のランドマーク (21 個, .x .y .z)
    face: dict | None = None               # {"matrix": 4x4, "blendshapes": {...}}


@dataclass
class Motion:
    times: np.ndarray
    bones: dict        # VRM のボーン名 → (T, 4) の回転
    hips: np.ndarray   # (T, 3) 腰の移動 (腰の高さを 1 とした比)
    blends: dict       # 表情名 → (T,) 0..1
    gaze: np.ndarray | None = None  # (T, 4) 頭から見た目の向き
    info: dict = field(default_factory=dict)


# ---------------------------------------------------------------- 時間方向の処理
def _gauss(times: np.ndarray, sigma: float):
    """前後対称の重みつき平均に使う (フレーム番号のずれ, 重み) の組。"""
    dt = float(np.median(np.diff(times))) if len(times) > 1 else 1.0 / 30.0
    n = max(1, int(math.ceil(3.0 * sigma / max(1e-4, dt))))
    k = np.arange(-n, n + 1)
    return k, np.exp(-0.5 * (k * dt / max(1e-6, sigma)) ** 2)


def smooth_weighted(v: np.ndarray, w: np.ndarray, times: np.ndarray, sigma: float) -> tuple[np.ndarray, np.ndarray]:
    """(T, ...) の値を重み w (T,) で前後対称になめらかにする。戻り値: (値, その時刻の周りの重みの割合)"""
    t_n = len(v)
    acc = np.zeros_like(v, dtype=float)
    wsum = np.zeros(t_n)
    ksum = np.zeros(t_n)
    ws = w.reshape((-1,) + (1,) * (v.ndim - 1))
    for k, g in zip(*_gauss(times, sigma)):
        a, b = max(0, -k), min(t_n, t_n - k)
        if b <= a:
            continue
        acc[a:b] += g * ws[a + k:b + k] * v[a + k:b + k]
        wsum[a:b] += g * w[a + k:b + k]
        ksum[a:b] += g
    out = np.where((wsum > 1e-6).reshape(ws.shape), acc / np.maximum(wsum, 1e-9).reshape(ws.shape), v)
    return out, wsum / np.maximum(ksum, 1e-9)


def drop_outliers(v: np.ndarray, w: np.ndarray, limit: float, half: int = 3) -> np.ndarray:
    """前後の中央値から limit より離れた点の重みを 0 にする。v は (T, D)。"""
    out = w.copy()
    ok = w > 0.0
    for i in np.flatnonzero(ok):
        a, b = max(0, i - half), min(len(v), i + half + 1)
        near = v[a:b][ok[a:b]]
        if len(near) >= 4 and float(np.linalg.norm(v[i] - np.median(near, axis=0))) > limit:
            out[i] = 0.0
    return out


def fill_gaps(v: np.ndarray, ok: np.ndarray) -> np.ndarray:
    """ok でないところを、前後の値から直線でつなぐ。端は近い値のまま。"""
    idx = np.flatnonzero(ok)
    if len(idx) == 0 or len(idx) == len(v):
        return v
    out = v.copy()
    t = np.arange(len(v))
    flat = out.reshape(len(v), -1)
    for d in range(flat.shape[1]):
        flat[:, d] = np.interp(t, idx, flat[idx, d])
    return flat.reshape(v.shape)


def short_gaps(ok: np.ndarray, times: np.ndarray, sec: float) -> np.ndarray:
    """sec 秒より短い抜け (両側は取れている) のフレーム"""
    out = np.zeros(len(ok), dtype=bool)
    idx = np.flatnonzero(ok)
    for a, b in zip(idx[:-1], idx[1:]):
        if b - a > 1 and times[b] - times[a] <= sec:
            out[a + 1:b] = True
    return out


def align_signs(q: np.ndarray) -> np.ndarray:
    """隣のフレームと同じ側の符号にそろえる (補間や平均で遠回りしないように)。"""
    q = np.array(q, dtype=float)
    for i in range(1, len(q)):
        if float(np.dot(q[i - 1], q[i])) < 0.0:
            q[i] = -q[i]
    return q


def smooth_quats(q: np.ndarray, times: np.ndarray, strength: float) -> np.ndarray:
    """回転の列を前後対称になめらかにする。止まっているところは強く、速いところは弱く効かせる。"""
    if len(q) < 3 or strength <= 0.0:
        return align_signs(q)
    q = align_signs(q)
    one = np.ones(len(q))
    unit = lambda a: a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)  # noqa: E731
    light = unit(smooth_weighted(q, one, times, 0.012 + 0.025 * strength)[0])
    heavy = unit(smooth_weighted(q, one, times, 0.03 + 0.13 * strength)[0])
    # 速さは、細かい震えに引っぱられないよう、なめらかにした方で測る (度/秒)
    mid = unit(smooth_weighted(q, one, times, 0.07)[0])
    d = np.abs(np.sum(mid[2:] * mid[:-2], axis=1)).clip(0.0, 1.0)
    sp = np.degrees(2.0 * np.arccos(d)) / np.maximum(times[2:] - times[:-2], 1e-3)
    sp = np.concatenate([sp[:1], sp, sp[-1:]])
    sp = smooth_weighted(sp[:, None], one, times, 0.06)[0][:, 0]
    k = np.clip((sp - 15.0) / 75.0, 0.0, 1.0)[:, None]
    return unit(heavy * (1.0 - k) + light * k)


def fill_quats(q: np.ndarray, ok: np.ndarray, times: np.ndarray, rest: np.ndarray, hold: float = 0.6,
               back: float = 0.5) -> np.ndarray:
    """見えないあいだの回転: 短ければ前後をつなぎ、長ければ自然な姿勢に下ろして、見えたら戻す。
    rest は 1 つの回転か、フレームごとの回転 (T, 4)。"""
    rest = np.broadcast_to(np.asarray(rest, dtype=float), np.shape(q))
    idx = np.flatnonzero(ok)
    out = np.array(q, dtype=float)
    if len(idx) == 0:
        out[:] = rest
        return out

    def ease(x: float) -> float:
        x = max(0.0, min(1.0, x))
        return x * x * (3.0 - 2.0 * x)

    bounds = [-1] + idx.tolist() + [len(q)]
    for a, b in zip(bounds[:-1], bounds[1:]):
        if b - a <= 1:
            continue
        ta = times[a] if a >= 0 else None
        tb = times[b] if b < len(q) else None
        for i in range(a + 1, b):
            t = times[i]
            if ta is not None and tb is not None and tb - ta <= hold * 2.0 + back:
                out[i] = q_slerp(out[a], q[b], ease((t - ta) / (tb - ta)))
                continue
            ka = ease((t - ta - hold) / back) if ta is not None else 1.0   # 0 = 見失う直前の姿勢, 1 = 下ろした姿勢
            kb = ease((tb - t) / back) if tb is not None else 1.0          # 見える直前に 0 へ
            cur = q_slerp(out[a], rest[i], ka) if ta is not None else rest[i]
            out[i] = q_slerp(q[b], cur, kb) if tb is not None else cur
    return out


# ---------------------------------------------------------------- 1 フレームの計算
class _HandSolver(Solver):
    """手首と指だけを solver.py の計算で求める (なめらかさと見失いの処理は、こちらでまとめて行う)。"""

    def __init__(self, cfg: SolverConfig) -> None:
        super().__init__(cfg)

    def hand(self, side: str, lms, lower_world: np.ndarray, lower: np.ndarray, t: float) -> dict:
        self._t_now = t
        res = SolveResult()
        res.bones[f"{side}LowerArm"] = lower
        res.bones[f"__{side}LowerArmWorld"] = lower_world
        self._solve_one_hand(side, lms, res)
        return res.bones


def _along_body(d: np.ndarray, wrist: np.ndarray, p: np.ndarray, hips_w: np.ndarray) -> np.ndarray:
    """見えない手 (ポケットの中・腰の後ろなど) の向き。前腕の向き d のままだと体に刺さるとき、体の面に沿わせる。
    体は、腰から肩までを楕円の柱とみなす。戻り値: d からの回転 (世界)"""
    hip_c, sh_c = (p[P_L_HIP] + p[P_R_HIP]) / 2, (p[P_L_SH] + p[P_R_SH]) / 2
    tall = max(0.2, float(np.linalg.norm(sh_c - hip_c)))
    v = q_rot(q_inv(hips_w), wrist - hip_c) / tall
    if not -0.5 < v[1] < 1.0:
        return IDENT
    half = np.array([0.36, 0.26])                   # 体の幅と厚みの半分 (胴の長さ = 1)
    e = np.array([v[0], v[2]]) / half
    far = float(np.linalg.norm(e))                  # 1 = 体の表面
    g = 1.0 - max(0.0, min(1.0, (far - 1.15) / 0.5))
    g *= min(1.0, (v[1] + 0.5) / 0.15, (1.0 - v[1]) / 0.15)
    if g <= 0.0 or far < 1e-3:
        return IDENT
    n = e / half
    n = q_rot(hips_w, norm(np.array([n[0], 0.0, n[1]])))
    into = float(d @ n)
    if into >= 0.12:
        return IDENT
    want = norm(d - n * (into - 0.12))              # 面に沿って、わずかに外向き
    q = q_from_to(d, want)
    ang = 2.0 * math.acos(min(1.0, abs(float(q[3]))))
    return q_scale(q, g * min(1.0, math.radians(50) / max(ang, 1e-6)))


def _limb(rest_dir, rest_hinge, d1, d2, parent_world, hint=None, hint_w: float = 0.0):
    """2 本の骨 (腕・脚) の世界の回転。骨の向きに加え、関節の曲がる面からひねりを決める。
    伸びているときは曲がる面が決まらないので、親からの最短の回転 (と hint) に寄せる。"""
    d1, d2 = norm(d1), norm(d2)
    short = q_mul(q_from_to(q_rot(parent_world, rest_dir), d1), parent_world)
    h_short = q_rot(short, rest_hinge)
    c = np.cross(d1, d2)
    s = float(np.linalg.norm(c))
    w = max(0.0, min(1.0, (s - 0.2) / 0.45))
    h = h_short * (1.0 - w)
    if hint is not None and hint_w > 0.0:
        h = h * (1.0 - hint_w) + hint * (1.0 - w) * hint_w
    if s > 1e-6:
        n = c / s
        # 逆に曲がって見える (奥行きの誤り) ときは、その面を使わない
        w2 = w * max(0.0, min(1.0, (float(np.dot(n, h_short)) + 0.5) / 0.5))
        h = h + n * w2 + h_short * (w - w2)
    m_rest = frame(rest_dir, rest_hinge)
    q1 = q_from_matrix(frame(d1, h) @ m_rest.T)
    q2 = q_mul(q_from_to(q_rot(q1, rest_dir), d2), q1)
    return q1, q2


def _lean_bias(W: np.ndarray, ok: np.ndarray, legs: bool) -> float:
    """体がまっすぐなはずのフレームの前後の傾き (度)。カメラの上下の傾きと、MediaPipe の奥行きの癖
    (立っているだけで 10〜20 度前へ傾く) の両方が入っている。分からなければ 0。"""
    vals = []
    for p in W[ok]:
        sh, hip = (p[P_L_SH] + p[P_R_SH]) / 2, (p[P_L_HIP] + p[P_R_HIP]) / 2
        u = norm(sh - hip)
        if legs:
            knee, ank = (p[P_L_KNEE] + p[P_R_KNEE]) / 2, (p[P_L_ANK] + p[P_R_ANK]) / 2
            # 腰や膝を曲げているフレームは使わない
            if float(u @ norm(hip - ank)) < 0.9 or float(norm(hip - knee) @ norm(knee - ank)) < 0.75:
                continue
            u = norm(sh - ank)
        if abs(u[0]) > 0.5:
            continue
        vals.append(math.degrees(math.atan2(u[2], u[1])))
    if len(vals) < max(8, len(W) // 12):
        return 0.0
    return float(np.clip(np.median(vals), -35.0, 35.0))


def _limb_depth(W: np.ndarray, I: np.ndarray, ok: np.ndarray, scale: np.ndarray, mix: float) -> None:  # noqa: E741
    """腕の奥行きを、骨の長さが変わらないことから補う (画像の上で短く見えた分だけ、前後に傾いている)。W を書き換える。"""
    for chain in ((P_L_SH, P_L_EL, P_L_WR), (P_R_SH, P_R_EL, P_R_WR)):
        moved = W[:, chain[0]].copy()
        before = W[:, chain[0]].copy()
        kids = {P_L_WR: (17, 19, 21), P_R_WR: (18, 20, 22)}[chain[2]]
        for a, b in zip(chain[:-1], chain[1:]):
            d = W[:, b] - before
            flat = (I[:, b] - I[:, a]) * np.array([1.0, -1.0]) / scale[:, None]
            good = ok[:, a] & ok[:, b]
            before = W[:, b].copy()
            if good.sum() >= 5:
                full = float(np.percentile(np.linalg.norm(d[good], axis=1), 60))
                full = max(full, float(np.percentile(np.linalg.norm(flat[good], axis=1), 85)))
                dz = np.sqrt(np.maximum(full ** 2 - np.sum(flat ** 2, axis=1), 0.0))
                # 向き (手前か奥か) は、MediaPipe の奥行きの符号。ほぼ 0 のときは、なめらかに切り替える
                sg = np.tanh(d[:, 2] / (0.12 * full))
                new = np.column_stack([flat, dz * sg])
                d = np.where(good[:, None], d * (1.0 - mix) + new * mix, d)
            W[:, b] = moved + d
            moved = W[:, b].copy()
        for c in kids:
            W[:, c] += moved - before


def solve_motion(frames: list[FrameObs], cfg: SolverConfig, smooth: float = 0.5, legs: str = "auto",
                 mirror: bool = False, move: bool = True, progress=None) -> Motion:
    """検出結果の列 → 動き。legs: "auto" / "on" / "off"。smooth: 0〜1 (なめらかさ)。"""
    n = len(frames)
    if n == 0:
        raise ValueError("フレームがありません")
    times = np.array([f.t for f in frames], dtype=float)
    times -= times[0]
    say = progress or (lambda _x: None)
    has = np.array([f.pose_world is not None for f in frames])
    W = np.zeros((n, 33, 3))
    I = np.zeros((n, 33, 2))  # noqa: E741
    V = np.zeros((n, 33))
    for i, f in enumerate(frames):
        if has[i]:
            W[i], I[i], V[i] = f.pose_world, f.pose_image, f.pose_vis
    thr = cfg.min_visibility * 0.8

    # ---- ランドマークごとに、飛んだ点を除いて前後からなめらかにする
    ok = np.zeros((n, 33), dtype=bool)
    for j in range(33):
        w = np.where(has & (V[:, j] >= thr), V[:, j], 0.0)
        w = drop_outliers(W[:, j], w, 0.16)
        ok[:, j] = w > 0.0
        # 短い抜けと飛んだ点は、前後から直線でつないで、取れたものとして扱う
        gap = short_gaps(ok[:, j], times, 0.25)
        if gap.any():
            W[gap, j] = fill_gaps(W[:, j], ok[:, j])[gap]
            I[gap, j] = fill_gaps(I[:, j], ok[:, j])[gap]
            w = np.where(gap, 0.3, w)
            ok[gap, j] = True
        # 見えないところは推測の値を弱く使う (つなぎ目で急に変わらないように)
        soft = np.maximum(w, np.where(has, 0.02, 0.0))
        W[:, j] = smooth_weighted(W[:, j], soft, times, 0.01 + 0.04 * smooth)[0]
        I[:, j] = smooth_weighted(I[:, j], soft, times, 0.01 + 0.04 * smooth)[0]
    seen_any = has | ok.any(axis=1)
    W = fill_gaps(W, seen_any)
    I = fill_gaps(I, seen_any)  # noqa: E741
    say(0.2)

    body_ok = ok[:, P_L_SH] & ok[:, P_R_SH]
    hip_ok = body_ok & ok[:, P_L_HIP] & ok[:, P_R_HIP]
    leg_ok = hip_ok & ok[:, P_L_KNEE] & ok[:, P_R_KNEE] & ok[:, P_L_ANK] & ok[:, P_R_ANK]
    seen = max(1, int(body_ok.sum()))
    use_legs = cfg.use_body and (legs == "on" or (legs == "auto" and leg_ok.sum() >= 0.5 * seen))
    use_hips = hip_ok.sum() >= 0.5 * seen

    # 顔と手の検出にはこの癖が無いので、体だけを起こす
    pitch = _lean_bias(W, leg_ok if use_legs else hip_ok, use_legs) if use_hips else 0.0
    if abs(pitch) > 1.0:
        r = q_axis_angle(X, -math.radians(pitch))
        W = np.stack([q_rot(r, v) for v in W.reshape(-1, 3)]).reshape(W.shape)
    else:
        pitch = 0.0
    if cfg.use_body and use_hips:
        _torso_depth(W, I, hip_ok, _image_scale(W, I, hip_ok, times, use_legs, 0.1), times)

    if cfg.use_body and use_hips:
        _limb_depth(W, I, ok, _image_scale(W, I, hip_ok, times, use_legs, 0.1), DEPTH_MIX)

    scale = _body_scale(W, I, leg_ok if use_legs else hip_ok, times, use_legs, 0.15 + 0.25 * smooth)

    # 手首が見えている度合い。見えなくなるとき、肘の曲がる面から決めた上腕のひねりを少しずつ戻す
    wrist = {j: smooth_weighted(ok[:, j].astype(float), np.ones(n), times, 0.2)[0] for j in (P_L_WR, P_R_WR)}

    bones: dict[str, np.ndarray] = {}
    valid: dict[str, np.ndarray] = {}

    def put(i: int, name: str, q: np.ndarray, good: bool = True) -> None:
        if name not in bones:
            bones[name] = np.tile(IDENT, (n, 1))
            valid[name] = np.zeros(n, dtype=bool)
        if good and np.all(np.isfinite(q)):
            bones[name][i] = q
            valid[name][i] = True

    hidden = {f"{s}Hand": np.tile(rest_pose(f"{s}Hand"), (n, 1)) for s in ("left", "right")}  # 見えない手の向き
    hs = _HandSolver(cfg)
    hs.cfg.mirror = False
    face_cfg = SolverConfig(**{**cfg.__dict__, "mirror": False, "smooth": 0.0})
    fs = Solver(face_cfg)
    blends: dict[str, np.ndarray] = {}
    face_seen = np.zeros(n, dtype=bool)
    hips_world = np.tile(IDENT, (n, 1))
    # モデルの骨は伸び縮みしないので、足までの高さは決まった長さの骨で計算する
    bone = {k: float(np.median(np.linalg.norm(W[leg_ok, a] - W[leg_ok, b], axis=1))) if leg_ok.any() else 0.4
            for k, a, b in (("l1", P_L_HIP, P_L_KNEE), ("r1", P_R_HIP, P_R_KNEE), ("l2", P_L_KNEE, P_L_ANK), ("r2", P_R_KNEE, P_R_ANK))}
    thigh, shin = (bone["l1"] + bone["r1"]) / 2, (bone["l2"] + bone["r2"]) / 2
    feet_low = np.zeros(n)          # 腰から、いちばん低い足までの高さ (メートル)
    feet_img = np.zeros((n, 2))     # 左右の足の、画像での高さ (下が大きい)

    for i, f in enumerate(frames):
        if i % 50 == 0:
            say(0.2 + 0.6 * i / n)
        p = W[i]
        good = bool(body_ok[i])
        sh_c = (p[P_L_SH] + p[P_R_SH]) / 2
        hip_c = (p[P_L_HIP] + p[P_R_HIP]) / 2
        chest_w = IDENT.copy()
        if cfg.use_body:
            up = norm(sh_c - hip_c) if use_hips else Y
            chest_w = q_from_matrix(frame(p[P_L_SH] - p[P_R_SH], up))
            if use_hips:
                # 骨盤は、背骨の傾きを一部だけ受け持つ (残りは背骨が曲がる)
                hips_w = q_from_matrix(frame(p[P_L_HIP] - p[P_R_HIP], norm(up * 0.5 + Y * 0.5)))
            else:
                hips_w = IDENT.copy()
            hips_world[i] = hips_w
            put(i, "hips", hips_w, good)
            rel = q_mul(q_inv(hips_w), chest_w)
            third = q_scale(rel, 1.0 / 3.0)
            put(i, "spine", third, good)
            put(i, "chest", third, good)
            put(i, "upperChest", third, good)

            for side, sx, s_i, e_i, w_i in (("left", 1.0, P_L_SH, P_L_EL, P_L_WR), ("right", -1.0, P_R_SH, P_R_EL, P_R_WR)):
                arm = good and bool(ok[i, e_i])
                fore = arm and bool(ok[i, w_i])
                d1, d2 = p[e_i] - p[s_i], p[w_i] - p[e_i]
                # 腕を水平より上げると、鎖骨も持ち上がる
                lift = float(norm(d1) @ q_rot(chest_w, Y))
                sh_q = q_axis_angle([0.0, 0.0, sx], math.radians(18.0 * max(0.0, min(1.0, lift + 0.1)) * cfg.shoulder_gain))
                put(i, f"{side}Shoulder", sh_q, arm)
                parent = q_mul(chest_w, sh_q)
                # T ポーズでは、肘は前へ曲がる。左腕: 上腕 +X, 前腕 +Z → 軸は -Y
                fw = float(wrist[w_i][i])
                up_w, _ = _limb(X * sx, -Y * sx, d1, d2, parent)
                if fw < 0.999:
                    up_w = q_slerp(q_mul(q_from_to(q_rot(parent, X * sx), norm(d1)), parent), up_w, fw)
                lo_w = q_mul(q_from_to(q_rot(up_w, X * sx), norm(d2 if fore else d1)), up_w)
                put(i, f"{side}UpperArm", q_mul(q_inv(parent), up_w), arm)
                lower = q_mul(q_inv(up_w), lo_w)
                got = {}
                if cfg.use_hands and fore and side in f.hands:
                    lms = f.hands[side]
                    got = hs.hand(side, lms, lo_w, lower, float(times[i]))
                    lower = got.pop(f"{side}LowerArm", lower)
                put(i, f"{side}LowerArm", lower, fore)
                if fore:
                    q = _along_body(norm(d2), p[w_i], p, hips_w)
                    hidden[f"{side}Hand"][i] = q_mul(q_mul(q_inv(lo_w), q_mul(q, lo_w)), rest_pose(f"{side}Hand"))
                elif i > 0:
                    hidden[f"{side}Hand"][i] = hidden[f"{side}Hand"][i - 1]
                if cfg.use_hands:
                    for b in HAND_BONES:
                        put(i, f"{side}{b}", got.get(f"{side}{b}", IDENT), f"{side}{b}" in got)

            if use_legs:
                low = 0.0
                for side, h_i, k_i, a_i, heel, toe in (
                        ("left", P_L_HIP, P_L_KNEE, P_L_ANK, P_L_HEEL, P_L_FOOT),
                        ("right", P_R_HIP, P_R_KNEE, P_R_ANK, P_R_HEEL, P_R_FOOT)):
                    kn = good and bool(ok[i, k_i])
                    an = kn and bool(ok[i, a_i])
                    d1, d2 = p[k_i] - p[h_i], p[a_i] - p[k_i]
                    foot = norm(p[toe] - p[heel])
                    hint = np.cross(-norm(d1), foot)  # 足先の向きから、膝の横の軸
                    hint_w = 0.7 if float(np.linalg.norm(hint)) > 0.5 else 0.0
                    ul_w, ll_w = _limb(-Y, X, d1, d2, hips_w, norm(hint), hint_w)
                    put(i, f"{side}UpperLeg", q_mul(q_inv(hips_w), ul_w), kn)
                    put(i, f"{side}LowerLeg", q_mul(q_inv(ul_w), ll_w), an)
                    ft_w = q_from_matrix(frame(foot, q_rot(ll_w, X)) @ frame(Z, X).T)
                    ft = q_mul(q_inv(ll_w), ft_w)
                    ang = 2.0 * math.acos(min(1.0, abs(float(ft[3]))))
                    if ang > math.radians(50):
                        ft = q_scale(ft, math.radians(50) / ang)
                    put(i, f"{side}Foot", ft, an)
                    ank_y = p[h_i][1] - hip_c[1] + norm(d1)[1] * thigh + norm(d2)[1] * shin
                    low = min(low, ank_y + min(float(p[heel][1] - p[a_i][1]), float(p[toe][1] - p[a_i][1]), -0.06))
                feet_low[i] = low
                feet_img[i] = [max(I[i, P_L_HEEL, 1], I[i, P_L_FOOT, 1]), max(I[i, P_R_HEEL, 1], I[i, P_R_FOOT, 1])]

        # 顔 (向き・表情・視線)
        if cfg.use_face and f.face is not None:
            res = SolveResult()
            fs._solve_face(f.face, chest_w, res, cfg.use_body)
            for b, q in res.bones.items():
                put(i, b, q)
            for k, v in res.blends.items():
                blends.setdefault(k, np.zeros(n))[i] = v
            face_seen[i] = True
        elif cfg.use_body and good and ok[i, P_NOSE] and ok[i, P_L_EAR] and ok[i, P_R_EAR]:
            # 顔が取れない向き (横・うつむき) では、耳と鼻から頭の向きを見積もる
            ear = p[P_L_EAR] - p[P_R_EAR]
            fwd = p[P_NOSE] - (p[P_L_EAR] + p[P_R_EAR]) / 2
            m = frame(norm(ear), norm(fwd))
            hw = q_from_matrix(np.stack([m[:, 0], np.cross(m[:, 1], m[:, 0]), m[:, 1]], axis=1))
            hw = q_mul(hw, q_axis_angle(X, -math.radians(12)))  # 鼻は耳の真ん中より少し下にある
            rel = q_mul(q_inv(chest_w), hw)
            neck = q_scale(rel, 0.4)
            put(i, "neck", neck)
            put(i, "head", q_mul(q_inv(neck), rel))

    # ---- 見えないあいだをつなぎ、なめらかにする
    out: dict[str, np.ndarray] = {}
    for name in hidden:
        bones.setdefault(name, hidden[name].copy())
        valid.setdefault(name, np.zeros(n, dtype=bool))
    for name, q in bones.items():
        if not valid[name].any() and name not in hidden:
            continue
        is_finger = any(b in name for names in FINGER_BONES.values() for b in names)
        q = fill_quats(align_signs(q), valid[name], times, hidden[name] if name in hidden else _rest(name))
        out[name] = smooth_quats(q, times, min(1.0, smooth * (1.3 if is_finger else 1.0)) if name not in EYE_BONES else smooth * 0.4)
    say(0.9)

    for k in list(blends):
        v = fill_gaps(blends[k], face_seen)
        # 長く顔が見えないあいだは、無表情に戻す
        _, c = smooth_weighted(v[:, None], face_seen.astype(float), times, 0.35)
        v = v * np.clip(c * 4.0, 0.0, 1.0)
        sig = 0.012 if k.startswith("blink") else 0.02 + 0.06 * smooth
        blends[k] = np.clip(smooth_weighted(v[:, None], np.ones(n), times, sig)[0][:, 0], 0.0, 1.0)

    gaze = None
    if all(b in out for b in EYE_BONES):
        gaze = align_signs(np.stack([q_slerp(a, b, 0.5) for a, b in zip(out["leftEye"], out["rightEye"])]))
    for b in EYE_BONES:
        out.pop(b, None)

    hips = np.zeros((n, 3))
    if cfg.use_body and use_hips and move:
        hips = _hips_path(W, I, scale, hip_ok, leg_ok, times, use_legs, feet_low, feet_img, smooth)

    if mirror:
        out, hips, blends, gaze = _mirrored(out, hips, blends, gaze)
    out = {k: align_signs(q) for k, q in out.items()}
    say(1.0)
    return Motion(times, out, hips, blends, gaze, {
        "legs": bool(use_legs), "lean_fix": round(pitch, 1),
        "body_rate": round(float(body_ok.mean()), 3), "face_rate": round(float(face_seen.mean()), 3),
        "hand_rate": round(float(np.mean([len(f.hands) / 2 for f in frames])), 3),
    })


def _rest(name: str) -> np.ndarray:
    """見えないときの自然な姿勢。"""
    if name.endswith("Proximal") or name.endswith("Intermediate") or name.endswith("Distal"):
        if "Thumb" not in name:
            return q_axis_angle([0.0, 0.0, -1.0 if name.startswith("left") else 1.0], math.radians(18))
    return rest_pose(name)


def _torso_depth(W: np.ndarray, I: np.ndarray, ok: np.ndarray, scale: np.ndarray, times: np.ndarray) -> None:  # noqa: E741
    """深いお辞儀などで、MediaPipe の胴の傾きが浅く出るのを補う。胴が画像の上で短く見えた分から傾きを求める。W を書き換える。"""
    if ok.sum() < 8:
        return
    sh, hip = (W[:, P_L_SH] + W[:, P_R_SH]) / 2, (W[:, P_L_HIP] + W[:, P_R_HIP]) / 2
    flat = np.linalg.norm((I[:, P_L_SH] + I[:, P_R_SH] - I[:, P_L_HIP] - I[:, P_R_HIP]) / 2, axis=1) / scale
    ratio = flat / max(1e-3, float(np.percentile(flat[ok], 85)))
    u = sh - hip
    cur = np.arctan2(u[:, 2], np.linalg.norm(u[:, :2], axis=1))     # + = 手前へ倒れている
    want = np.arccos(np.clip(ratio, 0.0, 1.0))
    # 少しの縮みは誤差のことが多いので使わない。倒れる向きは、MediaPipe の奥行きがはっきりしているときだけ信じる
    mix = np.clip((0.92 - ratio) / 0.17, 0.0, 1.0) * np.clip((np.abs(cur) - math.radians(5)) / math.radians(8), 0.0, 1.0)
    add = np.where(ok, np.maximum(want - np.abs(cur), 0.0) * mix * np.sign(cur), 0.0)
    add = smooth_weighted(add[:, None], np.ones(len(W)), times, 0.05)[0][:, 0]
    for i in np.flatnonzero(np.abs(add) > 0.01):
        side = norm(np.cross(norm(u[i]), Z))        # 手前へ倒すときの軸
        if float(np.linalg.norm(side)) < 0.5:
            continue
        q = q_axis_angle(side, float(add[i]))
        top = hip[i] + q_rot(q, u[i])
        W[i, 11:23] += top - sh[i]                  # 腕の向きは画像で測れているので、付け根だけ動かす
        W[i, :11] = [top + q_rot(q, v - sh[i]) for v in W[i, :11]]


def _image_scale(W, I, good, times, use_legs: bool, sigma: float) -> np.ndarray:  # noqa: E741
    """1 メートルが画像でどれだけの長さか (体の点の広がりを比べる)。"""
    body = [P_L_SH, P_R_SH, P_L_HIP, P_R_HIP] + ([P_L_KNEE, P_R_KNEE, P_L_ANK, P_R_ANK] if use_legs else [])
    a = W[:, body, :2] - W[:, body, :2].mean(axis=1, keepdims=True)
    b = I[:, body] - I[:, body].mean(axis=1, keepdims=True)
    raw = np.sqrt(np.sum(b ** 2, axis=(1, 2))) / np.maximum(np.sqrt(np.sum(a ** 2, axis=(1, 2))), 1e-3)
    s = smooth_weighted(raw[:, None], good.astype(float), times, sigma)[0][:, 0]
    return np.maximum(fill_gaps(s, good), 1e-3)


def _body_scale(W, I, good, times, use_legs: bool, sigma: float) -> np.ndarray:  # noqa: E741
    """1 メートルが画像でどれだけの長さか。骨の長さは変わらないので、傾いて短く見える骨ではなく、いちばん長く見えている骨で測る。"""
    sides = [(P_L_SH, P_L_HIP), (P_R_SH, P_R_HIP)]
    sides += [(P_L_HIP, P_L_KNEE), (P_R_HIP, P_R_KNEE), (P_L_KNEE, P_L_ANK), (P_R_KNEE, P_R_ANK)] if use_legs else [(P_L_SH, P_R_SH)]
    if not good.any():
        return np.ones(len(W))
    r = np.stack([np.linalg.norm(I[:, a] - I[:, b], axis=1) / max(0.05, float(np.median(np.linalg.norm(W[good, a] - W[good, b], axis=1))))
                  for a, b in sides], axis=1)
    if use_legs:
        r[:, :2] *= 0.92  # 腕を上げると肩が上がって胴が長く見えるので、脚が短く見えるとき (しゃがむなど) だけ効くように
    raw = np.sort(r, axis=1)[:, -(3 if use_legs else 2):].mean(axis=1)
    s = smooth_weighted(raw[:, None], good.astype(float), times, sigma)[0][:, 0]
    return np.maximum(fill_gaps(s, good), 1e-3)


def _hips_path(W, I, scale, hip_ok, leg_ok, times, use_legs, feet_low, feet_img, smooth) -> np.ndarray:  # noqa: E741
    """画像での体の位置と大きさから、腰の移動を求める (腰の高さ = 1)。"""
    n = len(W)
    good = leg_ok if use_legs else hip_ok
    if good.sum() < 3:
        return np.zeros((n, 3))
    s = scale
    s0 = float(np.median(s[np.flatnonzero(good)[:max(3, int(good.sum() * 0.1))]]))
    c = (I[:, P_L_HIP] + I[:, P_R_HIP]) / 2
    c = fill_gaps(c, hip_ok)
    leg = np.percentile(-feet_low[good], 90) if use_legs else 0.9
    height = max(0.5, float(leg))
    hips = np.zeros((n, 3))
    hips[:, 0] = (c[:, 0] - c[np.flatnonzero(good)[0], 0]) / s
    # 一般的なカメラの画角 (縦およそ 45 度) とみなした、カメラまでの距離の変化
    hips[:, 2] = 1.2 * (1.0 / s0 - 1.0 / s)
    if use_legs:
        low = fill_gaps(feet_low, good)
        # ジャンプ: 両足の画像での高さが、前後の数秒の床の線より上がった分
        foot = fill_gaps(np.max(feet_img, axis=1), good)
        floor = np.empty(n)
        for i in range(n):
            m = np.abs(times - times[i]) <= 0.8
            floor[i] = np.percentile(foot[m], 85)
        up = np.maximum(0.0, (floor - foot) / s - 0.05)
        hips[:, 1] = -low - height + up
        hips[:, 1] = np.clip(hips[:, 1], -height * 0.9, height)
    one = np.ones(n)
    hips[:, [0, 2]] = smooth_weighted(hips[:, [0, 2]], one, times, 0.03 + 0.12 * smooth)[0]
    hips[:, 1:2] = smooth_weighted(hips[:, 1:2], one, times, 0.015 + 0.04 * smooth)[0]
    return hips / height


def _mirrored(bones, hips, blends, gaze):
    """左右を入れ替えて鏡写しにする。"""
    flip = np.array([1.0, -1.0, -1.0, 1.0])

    def other(k: str) -> str:
        if k.startswith("left"):
            return "right" + k[4:]
        if k.startswith("right"):
            return "left" + k[5:]
        return _swap_lr(k)

    return ({other(k): q * flip for k, q in bones.items()}, hips * np.array([-1.0, 1.0, 1.0]),
            {other(k): v for k, v in blends.items()}, gaze * flip if gaze is not None else None)
