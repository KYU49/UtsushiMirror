"""動画用の計算 (vrmtrack/offline.py) の試験。決まった動きのランドマークを作り、同じ動きに戻るかを見る。

実行: tracker/.venv/Scripts/python.exe tracker/tests/test_offline.py
"""
import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from vrmtrack.mathq import IDENT, angle_between, norm, q_mul, q_rot  # noqa: E402
from vrmtrack.offline import X, Y, FrameObs, fill_quats, smooth_quats, solve_motion  # noqa: E402
from vrmtrack.solver import SolverConfig, q_angle  # noqa: E402
from vrmtrack.mathq import q_axis_angle  # noqa: E402

FPS = 30.0


def body(arm=0.0, elbow=0.0, knee=0.0, lift=0.0, lean=0.0, x=0.0):
    """VRM 空間の 33 点。arm: 左腕を前へ上げる角度, elbow: 左肘の曲げ, knee: しゃがみ, lift: 宙に浮く高さ"""
    p = np.zeros((33, 3))
    thigh = np.array([0, -math.cos(knee), math.sin(knee)]) * 0.42
    shin = np.array([0, -math.cos(knee), -math.sin(knee)]) * 0.42
    for s, h, k, a, he, to in ((1, 23, 25, 27, 29, 31), (-1, 24, 26, 28, 30, 32)):
        p[h] = [0.1 * s, 0, 0]
        p[k] = p[h] + thigh
        p[a] = p[k] + shin
        p[he] = p[a] + [0, -0.07, -0.04]
        p[to] = p[a] + [0, -0.07, 0.15]
    up = np.array([0, math.cos(lean), math.sin(lean)]) * 0.5
    for s, sh, el, wr in ((1, 11, 13, 15), (-1, 12, 14, 16)):
        p[sh] = up + [0.18 * s, 0, 0]
        ang = arm if s > 0 else 0.0
        d = np.array([0, -math.cos(ang), math.sin(ang)])
        e = ang + (elbow if s > 0 else 0.0)
        p[el] = p[sh] + d * 0.28
        p[wr] = p[el] + np.array([0, -math.cos(e), math.sin(e)]) * 0.25
        for j in ((17, 19, 21) if s > 0 else (18, 20, 22)):
            p[j] = p[wr]
    p[0] = up + [0, 0.2, 0.1]
    p[7], p[8] = up + [0.07, 0.22, 0], up + [-0.07, 0.22, 0]
    for j in (1, 2, 3, 4, 5, 6, 9, 10):
        p[j] = p[0]
    foot = min(p[j][1] for j in (29, 30, 31, 32))
    hip_h = -foot + lift
    img = np.column_stack([0.9 + (p[:, 0] + x) * 0.45, 0.95 - (p[:, 1] + hip_h) * 0.45])
    return p, img


def clip(n, fn):
    out = []
    for i in range(n):
        t = i / FPS
        p, img = body(**fn(t))
        out.append(FrameObs(t, p, img, np.ones(33)))
    return out


def arm_dir(m, i, side="left", part="UpperArm"):
    q = IDENT
    for b in ["hips", "spine", "chest", "upperChest", side + "Shoulder", side + "UpperArm"] + ([side + "LowerArm"] if part == "LowerArm" else []):
        q = q_mul(q, m.bones[b][i])
    return q_rot(q, X if side == "left" else -X)


def test_arm_follows_without_lag():
    f = clip(90, lambda t: {"arm": 0.8 + 0.7 * math.sin(t * 4.0), "elbow": 0.8})
    m = solve_motion(f, SolverConfig(), smooth=0.5)
    err = [math.degrees(angle_between(arm_dir(m, i), f[i].pose_world[13] - f[i].pose_world[11])) for i in range(5, 85)]
    low = [math.degrees(angle_between(arm_dir(m, i, part="LowerArm"), f[i].pose_world[15] - f[i].pose_world[13])) for i in range(5, 85)]
    assert max(err) < 8.0 and max(low) < 8.0, (max(err), max(low))


def test_noise_is_smoothed():
    rng = np.random.default_rng(1)
    f = clip(90, lambda t: {"arm": 0.9, "elbow": 0.9})
    for o in f:
        o.pose_world = o.pose_world + rng.normal(0, 0.012, (33, 3))
    f[40].pose_world[15] += [0.6, 0.4, 0.0]  # 1 フレームだけ手首が飛ぶ
    m = solve_motion(f, SolverConfig(), smooth=0.5)
    for b in ("leftUpperArm", "leftLowerArm"):
        q = m.bones[b]
        step = max(math.degrees(q_angle(q[i], q[i + 1])) for i in range(len(q) - 1))
        assert step < 1.5, (b, step)


def test_gap_is_bridged():
    f = clip(90, lambda t: {"arm": t * 0.5, "elbow": 0.5})
    for o in f[40:52]:
        o.pose_world = o.pose_image = o.pose_vis = None
    m = solve_motion(f, SolverConfig())
    want = np.array([0, -math.cos(46 / FPS * 0.5), math.sin(46 / FPS * 0.5)])
    assert math.degrees(angle_between(arm_dir(m, 46), want)) < 12.0


def test_wrist_leaving_frame_does_not_jerk():
    f = clip(90, lambda t: {"arm": 0.9, "elbow": 0.9})
    for o in f[30:70]:
        o.pose_vis = o.pose_vis.copy()
        o.pose_vis[15] = 0.0
    m = solve_motion(f, SolverConfig())
    for b in ("leftUpperArm", "leftLowerArm"):
        q = m.bones[b]
        step = max(math.degrees(q_angle(q[i], q[i + 1])) for i in range(len(q) - 1))
        assert step < 8.0, (b, step)


def test_squat_jump_and_walk():
    m = solve_motion(clip(90, lambda t: {"knee": 0.9 * max(0.0, math.sin(t * 2.0))}), SolverConfig())
    i = int(math.pi / 4 * FPS)
    assert m.info["legs"] and m.hips[i, 1] < -0.25 and abs(m.hips[0, 1]) < 0.05, m.hips[[0, i], 1]
    bend = math.degrees(q_angle(m.bones["leftLowerLeg"][i], IDENT))
    assert 85 < bend < 115, bend
    assert q_rot(m.bones["leftLowerLeg"][i], -Y)[2] < 0.0  # 膝は後ろへ曲がる
    m = solve_motion(clip(90, lambda t: {"lift": 0.3 * max(0.0, math.sin((t - 1.0) * math.pi / 0.5)) if 1.0 < t < 1.5 else 0.0}), SolverConfig())
    assert m.hips[:, 1].max() > 0.15 and abs(m.hips[10, 1]) < 0.04, m.hips[:, 1].max()
    m = solve_motion(clip(90, lambda t: {"x": 0.3 * t}), SolverConfig())
    assert abs(m.hips[-1, 0] * 0.91 - 0.9) < 0.12, m.hips[-1]


def test_mirror_and_legs_off():
    f = clip(60, lambda t: {"arm": 1.2, "elbow": 0.6})
    a, b = solve_motion(f, SolverConfig()), solve_motion(f, SolverConfig(), mirror=True, legs="off")
    da, db = arm_dir(a, 30), arm_dir(b, 30, "right")
    assert np.allclose(da * [-1, 1, 1], db, atol=0.05), (da, db)
    assert "leftUpperLeg" in a.bones and "leftUpperLeg" not in b.bones


def test_lean_bias_is_removed():
    # 立っているだけなのに全体が 15 度手前へ傾いて見える (MediaPipe の癖)
    q = q_axis_angle(X, math.radians(15))
    f = clip(60, lambda t: {})
    for o in f:
        o.pose_world = np.array([q_rot(q, v) for v in o.pose_world])
    m = solve_motion(f, SolverConfig())
    c = IDENT
    for b in ("hips", "spine", "chest", "upperChest"):
        c = q_mul(c, m.bones[b][30])
    assert math.degrees(angle_between(q_rot(c, Y), Y)) < 3.0, m.info


def test_hidden_hand_lies_along_body():
    """見えない手は、腰に当てた腕では体の面に沿い、体から離れた腕では前腕の向きのまま"""
    for x, near in ((0.02, True), (0.5, False)):
        f = clip(60, lambda t: {})
        for o in f:
            p = o.pose_world = o.pose_world.copy()
            p[15] = [0.2 + x, 0.08, 0.02]            # 腰の横の手首
            p[13] = p[15] + [0.2, 0.15, -0.02]       # 肘は外 → 前腕は体の方を向く
            for j in (13, 15):
                o.pose_image[j] = [0.9 + p[j][0] * 0.45, 0.95 - (p[j][1] + 0.91) * 0.45]
        m = solve_motion(f, SolverConfig())
        fore = arm_dir(m, 30, part="LowerArm")
        q = IDENT
        for b in ("hips", "spine", "chest", "upperChest", "leftShoulder", "leftUpperArm", "leftLowerArm", "leftHand"):
            q = q_mul(q, m.bones[b][30])
        hand = q_rot(q, X)
        turn = math.degrees(angle_between(fore, hand))
        assert fore[0] < -0.6, fore
        assert (hand[0] > fore[0] + 0.3 and 20 < turn < 60) if near else turn < 12, (near, fore, hand, turn)


def test_long_loss_returns_to_rest():
    t = np.arange(150) / FPS
    q = np.tile(q_axis_angle(X, 1.0), (150, 1))
    ok = np.ones(150, dtype=bool)
    ok[20:130] = False
    out = fill_quats(q, ok, t, IDENT)
    assert q_angle(out[75], IDENT) < 0.02 and q_angle(out[21], q[0]) < 0.02
    assert max(q_angle(out[i], out[i + 1]) for i in range(149)) < math.radians(8)
    assert np.allclose(np.linalg.norm(smooth_quats(out, t, 0.5), axis=1), 1.0)


if __name__ == "__main__":
    bad = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            try:
                fn()
                print("PASS", name)
            except AssertionError as e:
                bad += 1
                print("FAIL", name, e)
    print("TEST_OFFLINE_RESULT=" + ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)
