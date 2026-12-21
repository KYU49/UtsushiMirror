"""合成ランドマークで Solver の向き・符号を確かめる (カメラ不要)。"""
import math
import sys
from pathlib import Path
from types import SimpleNamespace as L

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from vrmtrack.mathq import q_rot  # noqa: E402
from vrmtrack.solver import Solver, SolverConfig  # noqa: E402


def body(arm_down: bool):
    # MediaPipe ワールド座標: x = 画像右 (本人の左), y = 下, z = 奥
    pts = [L(x=0, y=0, z=0, visibility=1.0) for _ in range(33)]
    def s(i, x, y, z=0.0): pts[i] = L(x=x, y=y, z=z, visibility=1.0)
    s(11, 0.2, -0.5); s(12, -0.2, -0.5)       # 肩 (本人の左が +x)
    s(23, 0.1, 0.0); s(24, -0.1, 0.0)         # 腰
    if arm_down:
        s(13, 0.2, -0.2); s(15, 0.2, 0.05)    # 左腕を下ろす
    else:
        s(13, 0.5, -0.5); s(15, 0.8, -0.5)    # 左腕を水平
    s(14, -0.5, -0.5); s(16, -0.5, -0.8, -0.0)  # 右腕: 肘から先を上へ
    return pts


def check(name, cond):
    print(("PASS " if cond else "FAIL ") + name)
    return cond


ok = True
sv = Solver(SolverConfig(mirror=False, smooth=0.0))
r = sv.solve(pose_world=body(False))
d = q_rot(r.bones["leftUpperArm"], np.array([1.0, 0, 0]))
ok &= check("T字の左上腕は+Xのまま", d[0] > 0.99)
r = sv.solve(pose_world=body(True))
d = q_rot(r.bones["leftUpperArm"], np.array([1.0, 0, 0]))
ok &= check("下ろした左上腕は-Yを向く", d[1] < -0.95)
dl = q_rot(r.bones["rightLowerArm"], np.array([-1.0, 0, 0]))
ok &= check("右前腕は上 (+Y) へ曲がる", dl[1] > 0.95)
ok &= check("胴体はほぼ回転なし", abs(r.bones["spine"][3]) > 0.99)

# 鏡モード: 本人の左腕を下ろす → モデルの右腕が下がる
sv = Solver(SolverConfig(mirror=True, smooth=0.0))
r = sv.solve(pose_world=body(True))
d = q_rot(r.bones["rightUpperArm"], np.array([-1.0, 0, 0]))
ok &= check("鏡モードで左右が入れ替わる", d[1] < -0.95)

# 顔: 本人が自分の左へ向く (カメラから見て画像右 = +X 方向へ鼻が向く)
ang = math.radians(30)
m = np.eye(4)
m[:3, :3] = [[math.cos(ang), 0, math.sin(ang)], [0, 1, 0], [-math.sin(ang), 0, math.cos(ang)]]
sv = Solver(SolverConfig(mirror=False, smooth=0.0))
r = sv.solve(face={"matrix": m, "blendshapes": {"jawOpen": 0.7, "eyeBlinkLeft": 0.9}})
head = r.bones["head"]
from vrmtrack.mathq import q_mul
nose = q_rot(q_mul(r.bones["neck"], head), np.array([0, 0, 1.0]))
ok &= check("顔の向きが+X側へ回る", nose[0] > 0.4)
ok &= check("口が開くと aa", r.blends["aa"] > 0.5)
ok &= check("左目を閉じると blinkLeft", r.blends["blinkLeft"] > 0.8 and r.blends["blinkRight"] < 0.1)
sv = Solver(SolverConfig(mirror=True, smooth=0.0))
r = sv.solve(face={"matrix": m, "blendshapes": {"eyeBlinkLeft": 0.9}})
ok &= check("鏡モードで目の左右も入れ替わる", r.blends["blinkRight"] > 0.8)

# ---- キャリブレーション: カメラが上から見下ろす (頭が 20 度うつむいて見える) → 補正後は正面
from vrmtrack.solver import rest_pose  # noqa: E402
pitch = math.radians(20)
mp_ = np.eye(4)
mp_[:3, :3] = [[1, 0, 0], [0, math.cos(pitch), -math.sin(pitch)], [0, math.sin(pitch), math.cos(pitch)]]
neutral = {"eyeBlinkLeft": 0.35, "eyeBlinkRight": 0.35, "jawOpen": 0.1}
sv = Solver(SolverConfig(mirror=False, smooth=0.0))
sv.start_capture()
for i in range(10):
    sv.solve(face={"matrix": mp_, "blendshapes": neutral}, pose_world=body(True), t=i / 30)
cal = sv.finish_capture()
ok &= check("キャリブレーション結果が記録される", cal.done and cal.head is not None and cal.body is not None)
r = sv.solve(face={"matrix": mp_, "blendshapes": neutral}, pose_world=body(True), t=0.5)
nose = q_rot(q_mul(r.bones["neck"], r.bones["head"]), np.array([0, 0, 1.0]))
ok &= check("補正後は同じ姿勢で正面を向く", nose[2] > 0.99)
ok &= check("補正後は普段の目の細さで閉じない", r.blends["blinkLeft"] < 0.05 and r.blends["aa"] < 0.05)

# ---- 両目の連動
sv = Solver(SolverConfig(mirror=False, smooth=0.0, blink_link=True))
r = sv.solve(face={"matrix": m, "blendshapes": {"eyeBlinkLeft": 1.0, "eyeBlinkRight": 0.0}})
ok &= check("連動オンで両目が同じ値", abs(r.blends["blinkLeft"] - r.blends["blinkRight"]) < 1e-6)

# ---- 表情の自動付与オフ
sv = Solver(SolverConfig(mirror=False, smooth=0.0, expressions=False))
r = sv.solve(face={"matrix": m, "blendshapes": {"mouthSmileLeft": 1.0, "mouthSmileRight": 1.0}})
ok &= check("表情オフで happy は 0", r.blends["happy"] == 0.0)

# ---- 顔だけモード: 頭の回転の一部が背骨へ
sv = Solver(SolverConfig(mirror=False, smooth=0.0, use_body=False, use_hands=False, body_follow=0.5))
r = sv.solve(face={"matrix": m, "blendshapes": {}})
ok &= check("顔だけモードで上半身も少し回る", "spine" in r.bones and abs(r.bones["spine"][3]) < 0.9999)
full = q_mul(q_mul(r.bones["spine"], r.bones["chest"]), q_mul(r.bones["neck"], r.bones["head"]))
ok &= check("頭の最終的な向きは変わらない", q_rot(full, np.array([0, 0, 1.0]))[0] > 0.45)

# ---- 見失った腕は待ってから下ろす
sv = Solver(SolverConfig(mirror=False, smooth=0.0, lost_hold=0.3, lost_return=0.3))
sv.solve(pose_world=body(False), t=0.0)
r = sv.solve(pose_world=None, t=0.1)
d = q_rot(r.bones["leftUpperArm"], np.array([1.0, 0, 0]))
ok &= check("見失った直後は姿勢を保つ", d[0] > 0.99)
for i in range(30):
    r = sv.solve(pose_world=None, t=0.4 + i / 30)
d = q_rot(r.bones["leftUpperArm"], np.array([1.0, 0, 0]))
ok &= check("しばらくすると腕を下ろす", d[1] < -0.9)
ok &= check("下ろした姿勢は rest_pose", abs(abs(float(np.dot(r.bones["leftUpperArm"], rest_pose("leftUpperArm")))) - 1) < 1e-3)

# ---- 全身: 横へ移動すると腰が動く
def img_pose(cx):
    pts = [L(x=0.5, y=0.5, z=0, visibility=1.0) for _ in range(33)]
    for i, (x, y) in {11: (cx + 0.1, 0.4), 12: (cx - 0.1, 0.4), 23: (cx + 0.05, 0.7), 24: (cx - 0.05, 0.7)}.items():
        pts[i] = L(x=x, y=y, z=0, visibility=1.0)
    return pts
sv = Solver(SolverConfig(mirror=False, smooth=0.0, hips_move=True))
sv.solve(pose_world=body(True), pose_image=img_pose(0.5), t=0)
r = sv.solve(pose_world=body(True), pose_image=img_pose(0.6), t=0.03)
ok &= check("画面右へ動くと腰が +X へ", r.hips_pos is not None and r.hips_pos[0] > 0.1)

# ---- One Euro: 止まっているときの揺れを抑える
rng = np.random.default_rng(1)
def jitter_std(smooth):
    sv = Solver(SolverConfig(mirror=False, smooth=smooth))
    ys = []
    for i in range(90):
        a = math.radians(rng.normal(0, 2.0))
        mm = np.eye(4)
        mm[:3, :3] = [[math.cos(a), 0, math.sin(a)], [0, 1, 0], [-math.sin(a), 0, math.cos(a)]]
        rr = sv.solve(face={"matrix": mm, "blendshapes": {}}, t=i / 30)
        ys.append(q_rot(q_mul(rr.bones["neck"], rr.bones["head"]), np.array([0, 0, 1.0]))[0])
    return float(np.std(ys[30:]))
ok &= check("なめらかさを上げると揺れが小さい", jitter_std(0.8) < jitter_std(0.0) * 0.5)

# ---- 目: 左右の同期と可動限界
look = {"eyeLookOutLeft": 1.0, "eyeLookInLeft": 0.0, "eyeLookInRight": 0.2, "eyeLookUpLeft": 1.0, "eyeLookUpRight": 1.0}
def eye_dir(r, side):
    return q_rot(r.bones[side + "Eye"], np.array([0, 0, 1.0]))
sv = Solver(SolverConfig(mirror=False, smooth=0.0, gaze_link=True, gaze_gain=2.0, gaze_limit_h=10.0, gaze_limit_up=5.0))
r = sv.solve(face={"matrix": m, "blendshapes": look})
ok &= check("同期オンで両目が同じ向き", np.allclose(r.bones["leftEye"], r.bones["rightEye"]))
d = eye_dir(r, "left")
ok &= check("左右の可動限界で止まる", abs(math.degrees(math.atan2(d[0], d[2])) - 10.0) < 0.5)
ok &= check("上の可動限界で止まる", abs(math.degrees(math.asin(d[1])) - 5.0) < 0.5)
sv = Solver(SolverConfig(mirror=False, smooth=0.0, gaze_link=False))
r = sv.solve(face={"matrix": m, "blendshapes": look})
ok &= check("同期オフで左右の目が別々に動く", not np.allclose(r.bones["leftEye"], r.bones["rightEye"]))
ok &= check("同期オフ: 外を見る左目の方が大きく動く", eye_dir(r, "left")[0] > eye_dir(r, "right")[0] > 0)

# ---- 表情: 目を閉じただけで笑顔にならない・笑顔で目を閉じてもまばたきを送る・感度と強さ
from vrmtrack.mathq import q_axis_angle  # noqa: E402
from vrmtrack.solver import SolveResult, _twist  # noqa: E402
def blends(cfg_kw, bs):
    sv = Solver(SolverConfig(mirror=False, smooth=0.0, use_body=False, use_hands=False, **cfg_kw))
    return sv.solve(face={"matrix": m, "blendshapes": bs}).blends
b = blends({}, {"eyeBlinkLeft": 0.9, "eyeBlinkRight": 0.9, "mouthSmileLeft": 0.4, "mouthSmileRight": 0.4,
                "eyeSquintLeft": 0.5, "eyeSquintRight": 0.5})
ok &= check("目を閉じただけでは笑顔にならない", b["happy"] < 0.05 and b["blinkLeft"] > 0.8)
b = blends({"happy_sens": 0.5, "happy_gain": 0.7}, {"mouthSmileLeft": 0.9, "mouthSmileRight": 0.9, "eyeBlinkLeft": 0.9, "eyeBlinkRight": 0.9})
ok &= check("笑顔で目を閉じると、笑顔もまばたきも送る (目の崩れはうつしみらー側で防ぐ)", b["happy"] > 0.4 and b["blinkLeft"] > 0.8)
mid = {"mouthSmileLeft": 0.5, "mouthSmileRight": 0.5}
ok &= check("笑顔の強さ 0 で笑顔が付かない", blends({"happy_gain": 0.0}, mid)["happy"] == 0.0)
ok &= check("笑顔の感度を上げると付きやすい", blends({"happy_sens": 0.9}, mid)["happy"] > blends({"happy_sens": 0.1}, mid)["happy"])
brow = {"browDownLeft": 0.6, "browDownRight": 0.6}
ok &= check("怒りの強さで最大値が変わる", blends({"angry_gain": 0.3}, brow)["angry"] < blends({"angry_gain": 1.0}, brow)["angry"])

# ---- 手首のひねりの多くは前腕へ回す
def flat_hand(rot):
    # 左手の基準姿勢: 指は +X、人差し指側が +Z。solver 空間の点を MediaPipe 座標 (x, -y, -z) に戻して渡す
    pts = {0: (0, 0, 0), 5: (0.9, 0, 0.2), 9: (1.0, 0, 0), 13: (0.9, 0, -0.1), 17: (0.9, 0, -0.2), 1: (0.2, 0, 0.3)}
    out = []
    for i in range(21):
        if i in pts:
            v = np.array(pts[i], dtype=float)
        else:
            base = {2: 1, 3: 1, 4: 1, 6: 5, 7: 5, 8: 5, 10: 9, 11: 9, 12: 9, 14: 13, 15: 13, 16: 13, 18: 17, 19: 17, 20: 17}[i]
            k = (i - base)
            v = np.array(pts[base], dtype=float) + np.array([0.15 * k, 0, 0])
        v = q_rot(rot, v)
        out.append(L(x=v[0], y=-v[1], z=-v[2]))
    return out
for share, name in ((0.7, "ひねりの 7 割が前腕へ"), (0.0, "割合 0 なら手首だけでひねる")):
    sv = Solver(SolverConfig(mirror=False, smooth=0.0, forearm_twist=share))
    res = SolveResult()
    res.bones["leftLowerArm"] = np.array([0, 0, 0, 1.0])
    res.bones["__leftLowerArmWorld"] = np.array([0, 0, 0, 1.0])
    sv._solve_one_hand("left", flat_hand(q_axis_angle([1, 0, 0], math.radians(80))), res)
    lo_ang = math.degrees(2 * math.acos(min(1.0, abs(res.bones["leftLowerArm"][3]))))
    hd_ang = math.degrees(2 * math.acos(min(1.0, abs(res.bones["leftHand"][3]))))
    ok &= check(name, abs(lo_ang - 80 * share) < 2.0 and abs(hd_ang - 80 * (1 - share)) < 2.0)
tw = _twist(q_mul(q_axis_angle([1, 0, 0], 0.6), q_axis_angle([0, 1, 0], 0.3)), np.array([1.0, 0, 0]))
ok &= check("ひねり成分は軸まわりだけ", abs(tw[1]) < 1e-9 and abs(tw[2]) < 1e-9 and tw[0] > 0.2)

# ---- 手の割り当て: 腕が取れていない側には付けない / 画面外の手首では腕を動かさない
def img_wrists(lw, rw):
    pts = img_pose(0.5)
    pts[15] = L(x=lw[0], y=lw[1], z=0, visibility=1.0)
    pts[16] = L(x=rw[0], y=rw[1], z=0, visibility=1.0)
    return pts
sv = Solver(SolverConfig(mirror=False, smooth=0.0))
res = SolveResult()
res.bones["__rightLowerArmWorld"] = np.array([0, 0, 0, 1.0])
hand_at_left = flat_hand(np.array([0, 0, 0, 1.0]))
hand_at_left[0] = L(x=0.62, y=0.5, z=0)
sv._solve_hands([(hand_at_left, flat_hand(np.array([0, 0, 0, 1.0])))], img_wrists((0.62, 0.5), (0.38, 0.5)), res)
ok &= check("腕が取れていない側の手は使わない", not any(k.startswith("left") for k in res.bones) and "rightHand" not in res.bones)
sv = Solver(SolverConfig(mirror=False, smooth=0.0))
r = sv.solve(pose_world=body(True), pose_image=img_wrists((0.6, 1.3), (0.4, 0.5)))
ok &= check("画面の外の手首では腕を動かさない", "leftUpperArm" not in r.bones and "rightUpperArm" in r.bones)

# ---- 小刻みな揺れの抑制
def small_jitter(stab):
    sv = Solver(SolverConfig(mirror=False, smooth=0.3, stabilize=stab))
    rg = np.random.default_rng(3)
    ys = []
    for i in range(120):
        a = math.radians(rg.normal(0, 0.4))
        mm = np.eye(4)
        mm[:3, :3] = [[math.cos(a), 0, math.sin(a)], [0, 1, 0], [-math.sin(a), 0, math.cos(a)]]
        rr = sv.solve(face={"matrix": mm, "blendshapes": {}}, t=i / 30)
        ys.append(q_rot(q_mul(rr.bones["neck"], rr.bones["head"]), np.array([0, 0, 1.0]))[0])
    return float(np.std(np.diff(ys[30:])))
ok &= check("揺れの抑制で細かい揺れが減る", small_jitter(0.5) < small_jitter(0.0) * 0.5)
def big_turn(stab):
    sv = Solver(SolverConfig(mirror=False, smooth=0.3, stabilize=stab))
    for i in range(40):
        a = math.radians(30)
        mm = np.eye(4)
        mm[:3, :3] = [[math.cos(a), 0, math.sin(a)], [0, 1, 0], [-math.sin(a), 0, math.cos(a)]]
        rr = sv.solve(face={"matrix": mm, "blendshapes": {}}, t=i / 30)
    return q_rot(q_mul(rr.bones["neck"], rr.bones["head"]), np.array([0, 0, 1.0]))[0]
ok &= check("大きな動きは抑制されずに届く", abs(big_turn(0.5) - big_turn(0.0)) < 0.02)

# ---- 親指: 3D の向きから求める (開いた親指はほぼそのまま、曲げると大きく回る)
from vrmtrack.mathq import norm  # noqa: E402
def thumb_hand(tdir):
    tdir = norm(np.array(tdir, dtype=float))
    pts = {0: (0, 0, 0), 5: (0.9, 0, 0.2), 9: (1.0, 0, 0), 13: (0.9, 0, -0.1), 17: (0.9, 0, -0.2), 1: (0.2, 0, 0.3)}
    out = []
    for i in range(21):
        if i in pts:
            v = np.array(pts[i], dtype=float)
        elif i in (2, 3, 4):
            v = np.array(pts[1], dtype=float) + tdir * 0.25 * (i - 1)
        else:
            base = {6: 5, 7: 5, 8: 5, 10: 9, 11: 9, 12: 9, 14: 13, 15: 13, 16: 13, 18: 17, 19: 17, 20: 17}[i]
            v = np.array(pts[base], dtype=float) + np.array([0.15 * (i - base), 0, 0])
        out.append(L(x=v[0], y=-v[1], z=-v[2]))
    return out
def thumb_angles(tdir):
    sv = Solver(SolverConfig(mirror=False, smooth=0.0))
    res = SolveResult()
    sv._solve_one_hand("left", thumb_hand(tdir), res)
    return [math.degrees(2 * math.acos(min(1.0, abs(res.bones["leftThumb" + b][3])))) for b in ("Metacarpal", "Proximal", "Distal")], res
a_open, _ = thumb_angles((1, 0, 1))
ok &= check("開いた親指はほぼ回らない", max(a_open) < 3.0)
curl = (0.3, -0.5, -0.8)
a_curl, rr = thumb_angles(curl)
ok &= check("親指を掌の上へ曲げると大きく回る", sum(a_curl) > 60.0)
tip = q_rot(rr.bones["leftThumbMetacarpal"], norm(np.array([1.0, 0, 1.0])))
ok &= check("親指の向きが測った向きに合う", float(np.dot(tip, norm(np.array(curl)))) > 0.95)

# ---- 手は見えているのに腕が取れていない: 手の位置から腕を推定する
def body_no_left_arm():
    pts = body(True)
    for i in (13, 15):
        pts[i] = L(x=pts[i].x, y=pts[i].y, z=pts[i].z, visibility=0.05)
    return pts
def arm_tip(r, side="left"):
    sign = 1.0 if side == "left" else -1.0
    rest = np.array([sign, 0, 0])
    up = q_mul(q_mul(r.bones["chest"], r.bones["spine"]), q_mul(r.bones[side + "Shoulder"], r.bones[side + "UpperArm"]))
    lo = q_mul(up, r.bones[side + "LowerArm"])
    return q_rot(up, rest) * 0.28 + q_rot(lo, rest) * 0.26
img = img_pose(0.5)
for i in (15, 13):
    img[i] = L(x=img[i].x, y=img[i].y, z=0, visibility=0.05)
hand_img = [L(x=0.66, y=0.12, z=0) for _ in range(21)]
sv = Solver(SolverConfig(mirror=False, smooth=0.0))
r = sv.solve(pose_world=body_no_left_arm(), pose_image=img, hands=[(hand_img, flat_hand(np.array([0, 0, 0, 1.0])))])
ok &= check("手から腕を推定する", "leftUpperArm" in r.bones and "leftHand" in r.bones)
tip = arm_tip(r) if "leftUpperArm" in r.bones else np.zeros(3)
ok &= check("推定した腕は手の方 (右上) へ伸びる", tip[1] > 0.1 and tip[0] > 0.05)
sv = Solver(SolverConfig(mirror=False, smooth=0.0, arm_from_hand=False))
r = sv.solve(pose_world=body_no_left_arm(), pose_image=img, hands=[(hand_img, flat_hand(np.array([0, 0, 0, 1.0])))])
ok &= check("推定オフなら腕を付けない", "leftUpperArm" not in r.bones)

# ---- 肩の上げ下げ
def img_shrug(dl, dr):
    pts = img_pose(0.5)
    pts[7] = L(x=0.55, y=0.25, z=0, visibility=1.0)
    pts[8] = L(x=0.45, y=0.25, z=0, visibility=1.0)
    pts[11] = L(x=0.6, y=0.4 - dl, z=0, visibility=1.0)
    pts[12] = L(x=0.4, y=0.4 - dr, z=0, visibility=1.0)
    return pts
def shrug(gain, sens=0.5, dl=0.06):
    sv = Solver(SolverConfig(mirror=False, smooth=0.0, shoulder_gain=gain, shoulder_sens=sens))
    sv.solve(pose_world=body(True), pose_image=img_shrug(0, 0), t=0)
    return sv.solve(pose_world=body(True), pose_image=img_shrug(dl, 0), t=0.03)
r = shrug(1.0)
ok &= check("左肩をすくめると左肩が上がる", q_rot(r.bones["leftShoulder"], np.array([1.0, 0, 0]))[1] > 0.1)
ok &= check("右肩はそのまま", abs(r.bones["rightShoulder"][3]) > 0.999)
ok &= check("肩を上げても腕の向きは変わらない", arm_tip(r)[1] < -0.5)
ok &= check("強さ 0 なら肩は動かない", abs(shrug(0.0).bones["leftShoulder"][3]) > 0.9999)
ok &= check("感度を下げると小さな動きでは動かない", abs(shrug(1.0, 0.0, 0.015).bones["leftShoulder"][3]) > 0.9999
            and abs(shrug(1.0, 1.0, 0.015).bones["leftShoulder"][3]) < 0.9999)

# ---- 手が止まっているのに腕の検出がちらつく: 腕が跳ねない
def flicker_run(mode, frames=40):
    sv = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
    tips = []
    for i in range(frames):
        bad = i % 2 == 1
        bw = body(True)
        im = img_pose(0.5)
        im[15] = L(x=0.6, y=0.675, z=0, visibility=1.0)
        im[13] = L(x=0.6, y=0.55, z=0, visibility=1.0)
        if bad and mode == "lost":   # 腕が取れたり取れなかったり
            for k in (13, 15):
                bw[k] = L(x=bw[k].x, y=bw[k].y, z=bw[k].z, visibility=0.05)
                im[k] = L(x=im[k].x, y=im[k].y, z=0, visibility=0.05)
        if bad and mode == "jump":   # 姿勢推定の手首だけが別の所へ飛ぶ
            bw = body(False)
            im[15] = L(x=0.95, y=0.4, z=0, visibility=1.0)
        hand = [L(x=0.6, y=0.675, z=0) for _ in range(21)]
        r = sv.solve(pose_world=bw, pose_image=im, hands=[(hand, flat_hand(np.array([0, 0, 0, 1.0])))], t=i / 30)
        tips.append(arm_tip(r))
    steps = [math.degrees(angle_between(tips[i], tips[i - 1])) for i in range(10, frames)]
    return max(steps), tips[-1]
from vrmtrack.mathq import angle_between  # noqa: E402
mx, last = flicker_run("lost")
ok &= check(f"腕の検出がちらついても腕は跳ねない (最大 {mx:.1f}°/フレーム)", mx < 4.0 and last[1] < -0.3)
mx, last = flicker_run("jump")
ok &= check(f"姿勢推定の手首だけ飛んでも腕は手に合わせたまま (最大 {mx:.1f}°/フレーム)", mx < 4.0 and last[1] < -0.3)

# ---- 数値安全性・設定エラー耐性・VMC
from vrmtrack.mathq import frame as q_frame, q_from_matrix, q_slerp  # noqa: E402
from vrmtrack.solver import _Euro  # noqa: E402
from vrmtrack.vmc import _cap, osc_message  # noqa: E402

v_rot = q_rot(q_axis_angle([0, 1, 0], math.pi * 0.5), np.array([0.0, 0.0, 1.0]))
ok &= check("q_rot で Z軸が90度回転し +X になる", np.allclose(v_rot, [1.0, 0.0, 0.0], atol=1e-6))

basis_col = q_frame(np.array([1.0, 0.0, 0.0]), np.array([1.0, 0.0, 0.0]))
ok &= check("collinear な frame 入力でも正規直交行列を返す", np.allclose(basis_col.T @ basis_col, np.eye(3), atol=1e-6))

q_deg = q_from_matrix(np.diag([-1.0001, -1.0001, 1.0]))
ok &= check("わずかに非直交な行列でも NaN/例外にならない", np.all(np.isfinite(q_deg)) and abs(np.linalg.norm(q_deg) - 1.0) < 1e-6)
ok &= check("同一クォータニオンの slerp は有限", np.all(np.isfinite(q_slerp(np.array([0, 0, 0, 1.0]), np.array([0, 0, 0, 1.0]), 0.5))))

cfg_bad = SolverConfig()
cfg_bad.update({"smooth": "not_a_float", "calib_delay": "bad", "head_gain": float("nan")})
ok &= check("不正な型や NaN の update は無視して維持する", cfg_bad.smooth == 0.85 and cfg_bad.head_gain == 1.0)

eu = _Euro()
eu.quat(np.array([0, 0, 0, 1.0]), 1.0 / 30, 1.0, 0.5)
q_after_nan = eu.quat(np.array([float("nan"), 0, 0, 1.0]), 1.0 / 30, 1.0, 0.5)
ok &= check("_Euro.quat は NaN を入れても壊れない", np.allclose(q_after_nan, [0, 0, 0, 1.0]))
eu_v = _Euro()
eu_v.value(0.5, 1.0 / 30, 1.0, 0.5)
v_after_nan = eu_v.value(float("nan"), 1.0 / 30, 1.0, 0.5)
ok &= check("_Euro.value は NaN を入れても壊れない", float(v_after_nan) == 0.5)

sv_hip = Solver(SolverConfig(mirror=True, smooth=0.0, hips_move=True))
sv_hip.solve(pose_world=body(True), pose_image=img_pose(0.45), t=0.0)
ok &= check("未キャリブレーションの _solve_hips は calib.hip を書き換えない", sv_hip.calib.hip is None)
sv_hip.cfg.mirror = False
r_hip_flip = sv_hip.solve(pose_world=body(True), pose_image=img_pose(0.45), t=0.03)
ok &= check("ミラー切替時に hips 基準が再初期化される", r_hip_flip.hips_pos is not None and abs(float(r_hip_flip.hips_pos[0])) < 1e-5)

ok &= check("VMC 親指マッピング", _cap("leftThumbMetacarpal") == "LeftThumbProximal" and _cap("rightThumbProximal") == "RightThumbIntermediate")
osc_pkt = osc_message("/VMC/Ext/OK", 1)
ok &= check("OSC メッセージは4バイト境界", len(osc_pkt) % 4 == 0 and osc_pkt.startswith(b"/VMC/Ext/OK\x00"))

# ---- 脚: 画角外検出・部分ロスト時の自然垂下・膝の過伸展防止
def leg_frame(knee_z=-0.25, ank_z=0.1, leg_vis=1.0, ank_img_y=0.90, knee_img_y=0.72):
    w = body(True)
    # 脚を持ち上げて膝を後ろへ曲げる姿勢 (MediaPipe: -z が前方, +y が下)
    w[25] = L(x=0.1, y=0.35, z=knee_z, visibility=leg_vis)
    w[26] = L(x=-0.1, y=0.35, z=knee_z, visibility=leg_vis)
    w[27] = L(x=0.1, y=0.65, z=ank_z, visibility=leg_vis)
    w[28] = L(x=-0.1, y=0.65, z=ank_z, visibility=leg_vis)
    im = img_pose(0.5)
    im[25] = L(x=0.55, y=knee_img_y, z=0.0, visibility=leg_vis)
    im[26] = L(x=0.45, y=knee_img_y, z=0.0, visibility=leg_vis)
    im[27] = L(x=0.55, y=ank_img_y, z=0.0, visibility=leg_vis)
    im[28] = L(x=0.45, y=ank_img_y, z=0.0, visibility=leg_vis)
    return w, im

sv_leg = Solver(SolverConfig(mirror=False, smooth=0.0, use_legs=True, arms_rest=True, lost_hold=0.2, lost_return=0.3))
# まず通常状態で脚を上げた姿勢を数フレーム記録
for i in range(5):
    wl, il = leg_frame(knee_z=-0.35, ank_z=0.05)
    r_leg_on = sv_leg.solve(pose_world=wl, pose_image=il, t=i / 30.0)
ul_dir_on = q_rot(r_leg_on.bones["leftUpperLeg"], np.array([0.0, -1.0, 0.0]))
ok &= check("脚トラッキング中は上腿が前へ上がる", ul_dir_on[2] > 0.3)

# 足首・膝が画角外 (y=1.15) に出たら lost_hold 中は保持し、その後自然に下がる
leg_dirs = []
for i in range(5, 65):
    wl, il = leg_frame(knee_z=-0.35, ank_z=0.05, ank_img_y=1.18, knee_img_y=1.12)
    rl = sv_leg.solve(pose_world=wl, pose_image=il, t=i / 30.0)
    leg_dirs.append(q_rot(rl.bones["leftUpperLeg"], np.array([0.0, -1.0, 0.0])))
leg_steps = [math.degrees(angle_between(leg_dirs[i], leg_dirs[i - 1])) for i in range(1, len(leg_dirs))]
ok &= check(f"画角外の脚は滑らかに下りる (最大 {max(leg_steps):.1f}°/F, 最終Y={leg_dirs[-1][1]:.2f})",
            max(leg_steps) < 8.0 and leg_dirs[-1][1] < -0.98)

# 膝だけ映り足首のみ画角外: 上腿は追い続け、下腿だけ垂直 (IDENT) に戻る
sv_knee = Solver(SolverConfig(mirror=False, smooth=0.0, use_legs=True, arms_rest=True, lost_hold=0.1, lost_return=0.25))
for i in range(5):
    wk, ik = leg_frame(knee_z=-0.3, ank_z=0.25, ank_img_y=0.92, knee_img_y=0.70)
    sv_knee.solve(pose_world=wk, pose_image=ik, t=i / 30.0)
for i in range(5, 50):
    wk, ik = leg_frame(knee_z=-0.3, ank_z=0.25, ank_img_y=1.18, knee_img_y=0.70)
    rk = sv_knee.solve(pose_world=wk, pose_image=ik, t=i / 30.0)
ul_k = q_rot(rk.bones["leftUpperLeg"], np.array([0.0, -1.0, 0.0]))
ll_k = q_rot(rk.bones["leftLowerLeg"], np.array([0.0, -1.0, 0.0]))
ok &= check("膝のみ見えている時は上腿が追従し下腿は自然に戻る", ul_k[2] > 0.3 and ll_k[1] < -0.95)

# 膝の過伸展クランプ: 膝より大きく前方 (-z) に足首が突き出ても逆関節にならない
sv_hyp = Solver(SolverConfig(mirror=False, smooth=0.0, use_legs=True))
wh, ih = leg_frame(knee_z=0.0, ank_z=-0.35)
rh = sv_hyp.solve(pose_world=wh, pose_image=ih, t=0.0)
shin_h = q_rot(rh.bones["leftLowerLeg"], np.array([0.0, -1.0, 0.0]))
ok &= check("膝の過伸展 (+Z 方向) が防止される", shin_h[2] <= 0.025)

# ---- 方向コヒーレンス加重 + 2次カスケードフィルタ: 手振り滑らかさ & 交互ジッター抑制
eu_wave = _Euro()
wave_raw = []
wave_filt = []
rng_w = np.random.default_rng(7)
for i in range(90):
    t_w = i / 30.0
    ang_w = math.radians(28.0) * math.sin(2.0 * math.pi * 1.2 * t_w) + math.radians(float(rng_w.normal(0.0, 0.35)))
    q_raw = q_axis_angle([0.0, 0.0, 1.0], ang_w)
    wave_raw.append(q_raw)
    wave_filt.append(eu_wave.quat(q_raw, 1.0 / 30.0, 1.2, 1.3, stab=math.radians(1.0)))
raw_jerk = float(np.std(np.diff([2.0 * math.atan2(q[2], q[3]) for q in wave_raw[30:]], n=3)))
filt_jerk = float(np.std(np.diff([2.0 * math.atan2(q[2], q[3]) for q in wave_filt[30:]], n=3)))
filt_amp = max(abs(2.0 * math.atan2(q[2], q[3])) for q in wave_filt[30:])
ok &= check(f"手振り軌道のジャークを大幅に低減しつつ振幅を維持 (jerk比={filt_jerk / raw_jerk:.2f}, 振幅={math.degrees(filt_amp):.1f}°)",
            filt_jerk < raw_jerk * 0.50 and math.degrees(filt_amp) > 22.0)

eu_jit = _Euro()
jit_deg = []
for i in range(60):
    sgn = 1.0 if (i % 2 == 0) else -1.0
    q_j = q_axis_angle([0.0, 1.0, 0.0], math.radians(0.8 * sgn))
    q_o = eu_jit.quat(q_j, 1.0 / 30.0, 2.0, 1.3, stab=math.radians(1.0))
    jit_deg.append(math.degrees(2.0 * math.atan2(q_o[1], q_o[3])))
ok &= check(f"交互微細振動 (±0.8°) を 1/4 以下に減衰 (std={float(np.std(jit_deg[20:])):.3f}°)",
            float(np.std(jit_deg[20:])) < 0.20)

# ---- 手主導ハイブリッド腕IK・handedness割り当て・顔近接安定化
def pose_with_face():
    im = img_pose(0.5)
    im[0] = L(x=0.50, y=0.25, z=0.0, visibility=1.0)
    im[15] = L(x=0.60, y=0.675, z=0.0, visibility=1.0)
    im[13] = L(x=0.60, y=0.55, z=0.0, visibility=1.0)
    return im

# 1) Pose腕ロスト直後でも手が動けば手主導で腕が即座に追従する
sv_hd = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
for i in range(4):
    h0 = [L(x=0.60, y=0.675, z=0.0) for _ in range(21)]
    sv_hd.solve(pose_world=body(True), pose_image=pose_with_face(), hands=[(h0, flat_hand(np.array([0, 0, 0, 1.0])))], t=i / 30.0)
tip_low = arm_tip(sv_hd.solve(pose_world=body(True), pose_image=pose_with_face(),
                              hands=[([L(x=0.60, y=0.675, z=0.0) for _ in range(21)], flat_hand(np.array([0, 0, 0, 1.0])))], t=4 / 30.0))
im_lost = pose_with_face()
for k in (13, 15):
    im_lost[k] = L(x=0.60, y=0.675, z=0.0, visibility=0.05)
bw_lost = body_no_left_arm()
for i in range(5, 8):
    y_up = 0.675 - 0.14 * (i - 4)  # 上へ手を動かす
    h_up = [L(x=0.66, y=y_up, z=0.0) for _ in range(21)]
    r_hd = sv_hd.solve(pose_world=bw_lost, pose_image=im_lost, hands=[(h_up, flat_hand(np.array([0, 0, 0, 1.0])))], t=i / 30.0)
tip_hi = arm_tip(r_hd)
ok &= check("Pose腕欠損中に手が動くと即座に腕が追従する", tip_hi[1] > tip_low[1] + 0.15)

# 2) 顔付近に手を上げても肘ポールが180度反転せず安定する
sv_fc = Solver(SolverConfig(mirror=False, smooth=0.5, stabilize=0.3))
elbows = []
rng_fc = np.random.default_rng(11)
for i in range(30):
    im_fc = pose_with_face()
    for k in (13, 15):
        im_fc[k] = L(x=0.50, y=0.28, z=0.0, visibility=0.2)
    hx = 0.51 + float(rng_fc.normal(0.0, 0.008))
    hy = 0.27 + float(rng_fc.normal(0.0, 0.008))
    h_fc = [L(x=hx, y=hy, z=0.0) for _ in range(21)]
    h_fc[9] = L(x=hx, y=hy - 0.04, z=0.0)
    rf = sv_fc.solve(pose_world=body_no_left_arm(), pose_image=im_fc,
                     hands=[(h_fc, flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.95))], t=i / 30.0)
    up_f = q_mul(q_mul(rf.bones["chest"], rf.bones["spine"]), q_mul(rf.bones["leftShoulder"], rf.bones["leftUpperArm"]))
    elbows.append(q_rot(up_f, np.array([1.0, 0.0, 0.0])))
el_steps = [math.degrees(angle_between(elbows[i], elbows[i - 1])) for i in range(5, len(elbows))]
ok &= check(f"顔付近で手を動かしても肘ポールが急反転しない (最大 {max(el_steps):.1f}°/F)", max(el_steps) < 12.0)

# 3) 正中線越えの左手も handedness により右腕と取り違えない
sv_hn = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
im_hn = pose_with_face()
for k in (13, 15):
    im_hn[k] = L(x=0.5, y=0.35, z=0.0, visibility=0.1)
for i, hx in enumerate((0.62, 0.55, 0.44)):
    h_cross = [L(x=hx, y=0.36, z=0.0) for _ in range(21)]
    # 非反転入力で本人の物理左手 = MediaPipe Tasks HandLandmarker の "Left"
    r_hn = sv_hn.solve(pose_world=body_no_left_arm(), pose_image=im_hn,
                       hands=[(h_cross, flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.95))], t=i / 30.0)
ok &= check("正中線を越えても handedness で左手として維持される", "leftHand" in r_hn.bones and "rightHand" not in r_hn.bones)

# 4) 顔付近の 1 フレーム外れ値ジャンプは棄却される
sv_out = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
im_o = pose_with_face()
for k in (13, 15):
    im_o[k] = L(x=0.52, y=0.28, z=0.0, visibility=0.1)
for i in range(6):
    r_prev = sv_out.solve(pose_world=body_no_left_arm(), pose_image=im_o,
                          hands=[([L(x=0.52, y=0.28, z=0.0) for _ in range(21)], flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.95))], t=i / 30.0)
tip_before_spike = arm_tip(r_prev)
r_spike = sv_out.solve(pose_world=body_no_left_arm(), pose_image=im_o,
                       hands=[([L(x=0.80, y=0.22, z=0.0) for _ in range(21)], flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.95))], t=6 / 30.0)
tip_on_spike = arm_tip(r_spike)
spike_deg = math.degrees(angle_between(tip_before_spike, tip_on_spike))
ok &= check(f"顔付近の1フレーム外れ値テレポートを棄却 (跳ね={spike_deg:.2f}°)", spike_deg < 3.0)

# 5) 片手(右手)だけ見えて左腕がPoseで欠損していても、左腕が右手を奪って崩れない (非ミラー / ミラー両対応)
for mir, hl_lbl in ((False, "Right"), (True, "Left")):
    sv_one = Solver(SolverConfig(mirror=mir, smooth=0.0, stabilize=0.0))
    bw_one = body_no_left_arm() if not mir else body(True)
    if mir:
        # 鏡モード時は本人の左手(lm 13,15)を欠損させてモデルの右腕のみ生かすつもりの逆に、モデルの左腕(14,16)を欠損させる
        for k in (14, 16):
            bw_one[k] = L(x=bw_one[k].x, y=bw_one[k].y, z=bw_one[k].z, visibility=0.05)
    im_one = pose_with_face()
    if mir:
        # mirror=True: _side(15,16) -> lw=16, rw=15。モデルの右腕(=lm 15)を有効にし、モデルの左腕(=lm 16)を無効に
        im_one[15] = L(x=0.60, y=0.50, z=0.0, visibility=1.0)
        im_one[16] = L(x=0.40, y=0.50, z=0.0, visibility=0.05)
        hx_one = 0.62  # _pi(0.62) = 0.38 (モデル右側)
    else:
        # mirror=False: rw=16 を有効、lw=15 を無効に
        im_one[16] = L(x=0.38, y=0.50, z=0.0, visibility=1.0)
        im_one[15] = L(x=0.62, y=0.50, z=0.0, visibility=0.05)
        im_one[13] = L(x=0.62, y=0.45, z=0.0, visibility=0.05)
        hx_one = 0.43  # Pose 右手首から少しだけ内側にズレた位置
    h_one = [L(x=hx_one, y=0.48, z=0.0) for _ in range(21)]
    r_one = sv_one.solve(pose_world=bw_one, pose_image=im_one,
                         hands=[(h_one, flat_hand(np.array([0, 0, 0, 1.0])), (hl_lbl, 0.85))], t=0.0)
    ok &= check(f"右手のみ検出時に左腕が右手を奪わない (mirror={mir})",
                "rightHand" in r_one.bones and "leftHand" not in r_one.bones and "leftUpperArm" not in r_one.bones)

# 6) 同じ右手への二重検出 (距離 0.07) があっても片腕に重複・反対腕奪取しない
sv_dup = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
im_dup = pose_with_face()
im_dup[16] = L(x=0.38, y=0.50, z=0.0, visibility=1.0)
im_dup[15] = L(x=0.62, y=0.50, z=0.0, visibility=0.05)
im_dup[13] = L(x=0.62, y=0.45, z=0.0, visibility=0.05)
h_dup1 = [L(x=0.38, y=0.48, z=0.0) for _ in range(21)]
h_dup2 = [L(x=0.45, y=0.48, z=0.0) for _ in range(21)]
r_dup = sv_dup.solve(pose_world=body_no_left_arm(), pose_image=im_dup,
                     hands=[(h_dup1, flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.9)),
                            (h_dup2, flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.55))], t=0.0)
ok &= check("右手の二重検出ゴーストで左腕が奪われない",
            "rightHand" in r_dup.bones and "leftHand" not in r_dup.bones and "leftUpperArm" not in r_dup.bones)

# 7) Poseで両腕が欠損中に右側へ左手と同じ位置に同ラベルのゴーストが2つ出ても片手のみ採用
sv_gh = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
bw_none = body_no_left_arm()
for k in (14, 16):
    bw_none[k] = L(x=bw_none[k].x, y=bw_none[k].y, z=bw_none[k].z, visibility=0.05)
im_none = pose_with_face()
for k in (13, 14, 15, 16):
    im_none[k] = L(x=0.5, y=0.5, z=0.0, visibility=0.05)
h_gh1 = [L(x=0.32, y=0.45, z=0.0) for _ in range(21)]
h_gh2 = [L(x=0.42, y=0.45, z=0.0) for _ in range(21)]
r_gh = sv_gh.solve(pose_world=bw_none, pose_image=im_none,
                   hands=[(h_gh1, flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.92)),
                          (h_gh2, flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.70))], t=0.0)
ok &= check("同ラベルの近接ゴースト手があっても右手のみに割り当てる",
            "rightHand" in r_gh.bones and "leftHand" not in r_gh.bones and "leftUpperArm" not in r_gh.bones)

# 7b) 右手だけを顔の前へ上げ、姿勢推定が左の手首まで同じ所に置いても、左腕は顔へ寄せない
sv_gw = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
im_gw = pose_with_face()
im_gw[16] = L(x=0.47, y=0.28, z=0.0, visibility=1.0)
im_gw[14] = L(x=0.40, y=0.45, z=0.0, visibility=1.0)
im_gw[15] = L(x=0.49, y=0.29, z=0.0, visibility=0.9)
im_gw[13] = L(x=0.60, y=0.50, z=0.0, visibility=0.9)
h_gw = [L(x=0.47, y=0.28, z=0.0) for _ in range(21)]
h_gw[9] = L(x=0.47, y=0.24, z=0.0)
for i in range(3):
    r_gw = sv_gw.solve(pose_world=body(True), pose_image=im_gw,
                       hands=[(h_gw, flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.9))], t=i / 30.0)
ok &= check("片手を顔へ上げたとき、見えている手に重なった反対の手首で反対の腕を動かさない",
            "rightHand" in r_gw.bones and "leftUpperArm" not in r_gw.bones)

# 7c) 左右の手を寄せて手のひらを合わせると、二つの手が画面でほぼ重なる。左右とも手を残す
def hand_at(cx, tip_dx=0.0):
    h = [L(x=cx, y=0.45, z=0.0) for _ in range(21)]
    h[0] = L(x=cx, y=0.50, z=0.0)
    h[9] = L(x=cx, y=0.42, z=0.0)
    h[8] = L(x=cx + tip_dx, y=0.40, z=0.0)
    return h


def pray_pose(lx, rx):
    im = pose_with_face()
    im[15] = L(x=lx, y=0.50, z=0.0, visibility=1.0)
    im[16] = L(x=rx, y=0.50, z=0.0, visibility=1.0)
    im[13] = L(x=0.68, y=0.62, z=0.0, visibility=1.0)
    im[14] = L(x=0.32, y=0.62, z=0.0, visibility=1.0)
    return im


for ghost_case in (False, True):
    sv_pr = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
    fr = 0
    if not ghost_case:
        for i in range(6):  # 離れた所から両手を寄せる
            gap = 0.12 - i * 0.02
            r_pr = sv_pr.solve(pose_world=body(False), pose_image=pray_pose(0.5 + gap, 0.5 - gap),
                               hands=[(hand_at(0.5 + gap), flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.9)),
                                      (hand_at(0.5 - gap), flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.9))], t=fr / 30.0)
            fr += 1
    for i in range(20):
        r_pr = sv_pr.solve(pose_world=body(False), pose_image=pray_pose(0.505, 0.495),
                           hands=[(hand_at(0.505), flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.88)),
                                  (hand_at(0.495), flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.9))], t=fr / 30.0)
        fr += 1
    # 姿勢推定だけでも手の骨は入るので、手を実際に割り当てたかで見る
    both_seen = all(abs(sv_pr._hand_seen_t.get(sd, -1.0) - (fr - 1) / 30.0) < 1e-6 for sd in ("left", "right"))
    if ghost_case:
        ok &= check("直前に両手を追えていなければ、重なった二つの手は二重検出として片方を捨てる",
                    not both_seen)
    else:
        ok &= check("両手を寄せて手のひらを合わせても、両方の手が残る",
                    both_seen)

# 7c3) 手のひらを合わせて横から見ると、左右の指先が少しずつずれて縦に並ぶ。
#      どの指先も十分近いときは、いちばん近い指先 (同じ指) を相手にする (隣の指へ寄せると手が重なる)
def edge_hand(cx):
    h = [L(x=cx, y=0.60, z=0.0) for _ in range(21)]
    h[9] = L(x=cx, y=0.48, z=0.0)
    for n, tip in enumerate((4, 8, 12, 16, 20)):
        h[tip] = L(x=cx, y=0.40 + 0.012 * n, z=0.0)
    return h


sv_edge = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
pairs_edge = sv_edge._touch_pairs({"left": (edge_hand(0.505),), "right": (edge_hand(0.495),)})
ok &= check(f"横から見た合わせた手では、同じ指どうしが組になる ({[(l, r) for l, r, _ in pairs_edge]})",
            len(pairs_edge) > 0 and all(l == r for l, r, _ in pairs_edge))

# 7c2) 合わせた手を下から上げてきたとき (二つの手を一度も別々に追えていない) も、左右の判定が逆ではっきりしていて
#      手首どうしが離れていれば、両方の手を残す
sv_up = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
for i in range(10):
    sv_up.solve(pose_world=body(False), pose_image=pray_pose(0.53, 0.47),
                hands=[(hand_at(0.53), flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.95)),
                       (hand_at(0.47), flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.95))], t=i / 30.0)
both_up = all(abs(sv_up._hand_seen_t.get(sd, -1.0) - 9 / 30.0) < 1e-6 for sd in ("left", "right"))
ok &= check("合わせた手を下から上げてきても、両方の手が残る", both_up)

# 7d) 左右の人差し指の先を合わせると、その組を触れ合いとして送る。離れていれば送らない
for tip_gap, want in ((0.01, True), (0.10, False)):
    sv_tc = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
    for i in range(3):
        r_tc = sv_tc.solve(pose_world=body(False), pose_image=pray_pose(0.58, 0.42),
                           hands=[(hand_at(0.58, -(0.08 - tip_gap / 2)), flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.9)),
                                  (hand_at(0.42, 0.08 - tip_gap / 2), flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.9))], t=i / 30.0)
    got = [(a, b) for a, b, k in r_tc.touch if k > 0.95]  # くっついた指先は全部寄せる強さで送る
    ok &= check(f"人差し指の先の触れ合い (隙間 {tip_gap}): {r_tc.touch}", ((1, 1) in got) == want and all(p == (1, 1) for p in got))

# 7e) 手の大きさの基準は左右で共通。先に小さく映った手があっても、同じ大きさに映る左右の手は同じ奥行きになる
def hand_sized(cx, k):
    h = [L(x=cx, y=0.45, z=0.0) for _ in range(21)]
    h[0] = L(x=cx, y=0.45 + 0.05 * k, z=0.0)
    h[9] = L(x=cx, y=0.45 - 0.03 * k, z=0.0)
    return h


sv_ps = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
fr = 0
for i in range(5):  # 左手だけ、小さく映る (横向きなど)
    sv_ps.solve(pose_world=body(False), pose_image=pray_pose(0.62, 0.38),
                hands=[(hand_sized(0.62, 0.6), flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.9))], t=fr / 30.0)
    fr += 1
for i in range(6):  # 両手が同じ大きさに映る
    sv_ps.solve(pose_world=body(False), pose_image=pray_pose(0.62, 0.38),
                hands=[(hand_sized(0.62, 1.0), flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.9)),
                       (hand_sized(0.38, 1.0), flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.9))], t=fr / 30.0)
    fr += 1
ps_l = float(sv_ps._palm_scale_f["left"].prev)
ps_r = float(sv_ps._palm_scale_f["right"].prev)
ok &= check(f"同じ大きさに映る左右の手は、手の大きさの比も同じ (左 {ps_l:.2f} 右 {ps_r:.2f})", abs(ps_l - ps_r) < 0.01)

# 7f) 姿勢推定の奥行きを混ぜても、腕が届かなくても、絵で測った手首の横と高さは変わらない
def wrist_from_arm(sv, side, up, lo):
    sg = 1.0 if side == "left" else -1.0
    u = q_mul(sv._chest_world, up)
    w = q_mul(u, lo)
    return q_rot(u, np.array([sg, 0.0, 0.0])) * 0.28 + q_rot(w, np.array([sg, 0.0, 0.0])) * 0.26


sv_ah = Solver(SolverConfig(mirror=True))
sv_ah._chest_world = np.array([0, 0, 0, 1.0])
sv_ah._dt = 1 / 30
heights = []
for hand_xy, pz, trust in (((0.56, 0.36), 0.10, 0.5), ((0.56, 0.36), 0.40, 0.5), ((0.56, 0.36), 0.40, 1.0),
                           ((0.505, 0.36), 0.10, 0.5), ((0.505, 0.36), 0.40, 0.5)):
    sv_ah._pole_f.clear()
    pv = (np.array([0.2, -0.15, 0.05]), np.array([-0.08, 0.15, pz]))
    up_a, lo_a = sv_ah._arm_from_hand("left", np.array(hand_xy), np.array([0.62, 0.55]), 0.25,
                                      pose_trust=trust, pose_vec=pv, face_near=1.0, face_c=np.array([0.5, 0.30]))
    heights.append((hand_xy, wrist_from_arm(sv_ah, "left", up_a, lo_a)))
for hxy in ((0.56, 0.36), (0.505, 0.36)):
    ws = [w for k, w in heights if k == hxy]
    spread = max(max(abs(a[0] - b[0]), abs(a[1] - b[1])) for a in ws for b in ws)
    ok &= check(f"姿勢推定の奥行きが変わっても手首の横と高さは同じ (手 {hxy}: ずれ {spread * 100:.2f} cm)", spread < 0.002)
sv_ah._pole_f.clear()
up_a, lo_a = sv_ah._arm_from_hand("left", np.array([0.23, 0.45]), np.array([0.62, 0.55]), 0.25, face_near=1.0)
w_far = wrist_from_arm(sv_ah, "left", up_a, lo_a)
ok &= check(f"顔の近くで腕が届かないときも、手首の高さは絵のまま (高さ {w_far[1]:.3f}、絵では {0.10 * 0.32 / 0.25:.3f})",
            abs(float(w_far[1]) - 0.10 * 0.32 / 0.25) < 0.002)

# 7g) 胸の前で両手が触れ合っている (祈るなど) ときも、姿勢推定の奥行きで手首の高さが変わらない
for keep, want_same in ((1.0, True), (0.0, False)):
    ws = []
    for pz in (0.10, 0.40):
        sv_ah._pole_f.clear()
        pv = (np.array([0.2, -0.15, 0.05]), np.array([-0.08, -0.05, pz]))
        up_a, lo_a = sv_ah._arm_from_hand("left", np.array([0.52, 0.62]), np.array([0.62, 0.55]), 0.25,
                                          pose_trust=0.6, pose_vec=pv, keep_xy=keep)
        ws.append(wrist_from_arm(sv_ah, "left", up_a, lo_a))
    spread = max(abs(float(ws[0][0] - ws[1][0])), abs(float(ws[0][1] - ws[1][1])))
    if want_same:
        ok &= check(f"胸の前で触れ合う手は、奥行きが変わっても手首の横と高さが同じ (ずれ {spread * 100:.2f} cm)", spread < 0.002)
    else:
        ok &= check(f"触れ合っていない胸の前の手は前のまま (ずれ {spread * 100:.2f} cm)", spread > 0.005)

# 7h) 触れ合っている手で姿勢推定の腕が短く出ても、手首を肩と同じ前後の位置 (胸の中) へ下げない
sv_ah._pole_f.clear()
up_a, lo_a = sv_ah._arm_from_hand("left", np.array([0.51, 0.60]), np.array([0.62, 0.55]), 0.25)
z_hand = float(wrist_from_arm(sv_ah, "left", up_a, lo_a)[2])
sv_ah._pole_f.clear()
pv = (np.array([0.2, -0.15, 0.05]), np.array([-0.072, -0.036, 0.089]))
up_a, lo_a = sv_ah._arm_from_hand("left", np.array([0.51, 0.60]), np.array([0.62, 0.55]), 0.25,
                                  pose_trust=0.8, pose_vec=pv, keep_xy=1.0)
z_short = float(wrist_from_arm(sv_ah, "left", up_a, lo_a)[2])
ok &= check(f"触れ合う手で腕が短く出ても、手首は手の大きさから決めた前後の位置より後ろへ下がらない ({z_short:.3f} / {z_hand:.3f})",
            z_short >= z_hand - 0.002)

# 7i) 人の肩が傾いていても、絵の上で同じ高さの両手は、キャラでも同じ高さになる
def abs_wrist(r, s):
    sg = 1.0 if s == "left" else -1.0
    q = np.array([0, 0, 0, 1.0])
    for n in ("hips", "spine", "chest", "upperChest"):
        if n in r.bones:
            q = q_mul(q, r.bones[n])
    sh = q_rot(q, np.array([sg * 0.07, 0, 0]))
    q = q_mul(q, r.bones.get(s + "Shoulder", np.array([0, 0, 0, 1.0])))
    sh = sh + q_rot(q, np.array([sg * 0.09, 0, 0]))
    q1 = q_mul(q, r.bones[s + "UpperArm"])
    q2 = q_mul(q1, r.bones[s + "LowerArm"])
    return sh + q_rot(q1, np.array([sg, 0, 0])) * 0.28 + q_rot(q2, np.array([sg, 0, 0])) * 0.26


sv_tilt = Solver(SolverConfig(mirror=False, smooth=0.0, stabilize=0.0))
for i in range(10):
    im_t = pray_pose(0.60, 0.40)
    im_t[11] = L(x=im_t[11].x, y=im_t[11].y + 0.02, z=0.0, visibility=1.0)  # 片方の肩だけ下がっている
    r_t = sv_tilt.solve(pose_world=body(False), pose_image=im_t,
                        hands=[(hand_at(0.60), flat_hand(np.array([0, 0, 0, 1.0])), ("Left", 0.95)),
                               (hand_at(0.40), flat_hand(np.array([0, 0, 0, 1.0])), ("Right", 0.95))], t=i / 30.0)
dh = float(abs_wrist(r_t, "left")[1] - abs_wrist(r_t, "right")[1])
ok &= check(f"肩が傾いていても、同じ高さに見える両手は同じ高さ (差 {dh * 100:.1f} cm)", abs(dh) < 0.01)

# ---- 画面下端手首・傾いたカメラ補正・離脱後の再進入反転
# 8) 手首が画面下端 (y=0.995) でも掌中心 (y=0.78) が画角内なら手と指を反映し、手の甲向きが正しく反映される
sv_edge = Solver(SolverConfig(mirror=True, smooth=0.0, hand_edge=0.03))
im_edge = img_pose(0.5)
im_edge[11] = L(x=0.60, y=0.93, z=0.0, visibility=0.8)  # mirror=True -> model right shoulder at _pi=0.40
im_edge[12] = L(x=0.40, y=0.93, z=0.0, visibility=0.8)
im_edge[15] = L(x=0.65, y=0.995, z=0.0, visibility=0.8)
im_edge[13] = L(x=0.65, y=0.95, z=0.0, visibility=0.8)
im_edge[16] = L(x=0.35, y=1.10, z=0.0, visibility=0.05)
im_edge[14] = L(x=0.35, y=1.05, z=0.0, visibility=0.05)
h_img_edge = [L(x=0.65, y=0.995, z=0.0) for _ in range(21)]
h_img_edge[9] = L(x=0.65, y=0.78, z=0.0)
# mirror=True で本人の左手手の甲がカメラ向き -> raw pinky->index = (+0.2, 0, 0), 指上 (0, -1, 0)
pts_back = [L(x=0.0, y=0.0, z=0.0) for _ in range(21)]
pts_back[9] = L(x=0.0, y=-1.0, z=0.0)
pts_back[5] = L(x=0.2, y=-0.9, z=0.0)
pts_back[17] = L(x=-0.2, y=-0.9, z=0.0)
for ki, kv in ((1, (0.2, -0.3, 0.0)), (2, (0.35, -0.5, 0.0)), (3, (0.5, -0.7, 0.0)), (4, (0.6, -0.85, 0.0))):
    pts_back[ki] = L(x=kv[0], y=kv[1], z=kv[2])
bw_edge = body(True)
bw_edge[14] = L(x=-0.5, y=-0.5, z=0.0, visibility=0.05)
bw_edge[16] = L(x=-0.5, y=-0.8, z=0.0, visibility=0.05)
r_edge = sv_edge.solve(pose_world=bw_edge, pose_image=im_edge, hands=[(h_img_edge, pts_back, ("Left", 0.92))], t=0.0)
ok &= check("手首が画面下端(y=0.995)でも掌が画角内なら右手が反映される", "rightHand" in r_edge.bones)
if "rightHand" in r_edge.bones:
    q_rw = q_mul(q_mul(r_edge.bones["chest"], r_edge.bones["spine"]),
                 q_mul(r_edge.bones["rightShoulder"], q_mul(r_edge.bones["rightUpperArm"],
                 q_mul(r_edge.bones["rightLowerArm"], r_edge.bones["rightHand"]))))
    palm_w = q_rot(q_rw, np.array([0.0, -1.0, 0.0]))
    thumb_side_w = q_rot(q_rw, np.array([0.0, 0.0, 1.0]))
    ok &= check("手の甲をカメラに向けたとき掌(-Y)が奥(-Z)、親指側が外側(-X)になる", palm_w[2] < -0.7 and thumb_side_w[0] < -0.7)

# 9) 掌ごと画面左端外 (p2d.x=0.01) のときは依然として除外される
h_img_oob = [L(x=0.99, y=0.50, z=0.0) for _ in range(21)]  # mirror=True -> _pi=0.01 < 0.03
h_img_oob[9] = L(x=0.99, y=0.40, z=0.0)
r_oob = Solver(SolverConfig(mirror=True, smooth=0.0, hand_edge=0.03)).solve(
    pose_world=bw_edge, pose_image=im_edge, hands=[(h_img_oob, pts_back, ("Left", 0.92))], t=0.0)
ok &= check("掌ごと画面端外のときは従来どおり除外される", "rightHand" not in r_oob.bones and "leftHand" not in r_oob.bones)

# 10) 体キャリブレーション(_inv0)で傾いたカメラでも手の向きが補正される
sv_cal = Solver(SolverConfig(mirror=False, smooth=0.0, use_face=False))
tilt = math.radians(25.0)
q_tilt = q_axis_angle([1.0, 0.0, 0.0], tilt)  # カメラが25度ピッチで傾いている基準姿勢
# MediaPipe ワールド座標に逆回転を与えて calib.body に傾いた姿勢を記録
pts_tilted_body = [L(x=0, y=0, z=0, visibility=1.0) for _ in range(33)]
for idx_b, v in ((11, [0.2, 0.5, 0.0]), (12, [-0.2, 0.5, 0.0]), (23, [0.1, 0.0, 0.0]), (24, [-0.1, 0.0, 0.0])):
    vr = q_rot(q_tilt, np.array(v, dtype=float))
    pts_tilted_body[idx_b] = L(x=vr[0], y=-vr[1], z=-vr[2], visibility=1.0)
sv_cal.start_capture()
for i in range(5):
    sv_cal.solve(pose_world=pts_tilted_body, pose_image=img_pose(0.5), t=i / 30.0)
cal_b = sv_cal.finish_capture()
sv_cal._inv0 = np.array([-cal_b.body[0], -cal_b.body[1], -cal_b.body[2], cal_b.body[3]])
# 傾いたカメラ座標内で「体の基準上方向」に沿った手を作る
hand_tilted = flat_hand(q_mul(q_tilt, q_axis_angle([0.0, 0.0, 1.0], math.pi * 0.5)))
res_cal = SolveResult()
res_cal.bones["leftLowerArm"] = np.array([0.0, 0.0, 0.0, 1.0])
res_cal.bones["__leftLowerArmWorld"] = np.array([0.0, 0.0, 0.0, 1.0])
sv_cal._solve_one_hand("left", hand_tilted, res_cal)
finger_cal = q_rot(res_cal.bones["leftHand"], np.array([1.0, 0.0, 0.0]))
ok &= check("体キャリブレーション(_inv0)が手の向きにも効いて上向き(+Y)になる", finger_cal[1] > 0.95)

# 11) 手が0.4秒以上画面から消えてから180度裏返って再登場しても即座に反映される
sv_re = Solver(SolverConfig(mirror=False, smooth=0.0, arms_rest=False))
im_re = pose_with_face()
h_re = [L(x=0.60, y=0.65, z=0.0) for _ in range(21)]
sv_re.solve(pose_world=body(True), pose_image=im_re,
            hands=[(h_re, flat_hand(np.array([0.0, 0.0, 0.0, 1.0])), ("Left", 0.95))], t=0.0)
sv_re.solve(pose_world=body(True), pose_image=im_re, hands=[], t=0.5)
# 180度回転した手 (x 軸反転相当の y-flip -> [0, 1, 0, 0])
r_re = sv_re.solve(pose_world=body(True), pose_image=im_re,
                   hands=[(h_re, flat_hand(q_axis_angle([1.0, 0.0, 0.0], math.pi)), ("Left", 0.95))], t=0.55)
q_lw_re = IDENT = np.array([0.0, 0.0, 0.0, 1.0])
if "leftHand" in r_re.bones:
    q_lw_re = q_mul(q_mul(r_re.bones["chest"], r_re.bones["spine"]),
                    q_mul(r_re.bones["leftShoulder"], q_mul(r_re.bones["leftUpperArm"],
                    q_mul(r_re.bones["leftLowerArm"], r_re.bones["leftHand"]))))
ok &= check("手が一時離脱後に裏返って再登場しても初フレームで反映される",
            "leftHand" in r_re.bones and q_rot(q_lw_re, np.array([0.0, 0.0, 1.0]))[2] < -0.7)

# 12) 反対側の手を下げた直後に頬横に手を上げても、誤 handedness で反対側の腕がクロスして奪わない
sv_cross = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0))
im_cr0 = pose_with_face()
# mirror=True -> lm 15 はモデル右手, lm 16 はモデル左手
im_cr0[11] = L(x=0.68, y=0.86, z=0.0, visibility=0.9)
im_cr0[12] = L(x=0.32, y=0.86, z=0.0, visibility=0.9)
im_cr0[15] = L(x=0.72, y=0.75, z=0.0, visibility=0.9)
im_cr0[13] = L(x=0.76, y=0.92, z=0.0, visibility=0.9)
im_cr0[16] = L(x=0.28, y=1.10, z=0.0, visibility=0.05)
im_cr0[14] = L(x=0.28, y=1.05, z=0.0, visibility=0.05)
h_cr_r = [L(x=0.72, y=0.75, z=0.0) for _ in range(21)]
sv_cross.solve(pose_world=body(True), pose_image=im_cr0,
               hands=[(h_cr_r, flat_hand(np.array([0.0, 0.0, 0.0, 1.0])), ("Left", 0.90))], t=0.0)

im_cr1 = pose_with_face()
im_cr1[11] = L(x=0.68, y=0.86, z=0.0, visibility=0.9)
im_cr1[12] = L(x=0.32, y=0.86, z=0.0, visibility=0.9)
im_cr1[16] = L(x=0.28, y=0.58, z=0.0, visibility=0.9)   # mirror=True でモデル左手首 (_pi=0.72)
im_cr1[14] = L(x=0.22, y=0.88, z=0.0, visibility=0.85)
im_cr1[15] = L(x=0.72, y=1.12, z=0.0, visibility=0.05)  # モデル右手首は下がって欠損
im_cr1[13] = L(x=0.72, y=1.05, z=0.0, visibility=0.05)
bw_cr1 = body(True)
bw_cr1[14] = L(x=-0.25, y=-0.35, z=-0.10, visibility=0.9)
bw_cr1[16] = L(x=-0.18, y=-0.65, z=-0.20, visibility=0.9)
bw_cr1[13] = L(x=0.2, y=-0.2, z=0.0, visibility=0.05)
bw_cr1[15] = L(x=0.2, y=0.05, z=0.0, visibility=0.05)
h_cr_l = [L(x=0.28, y=0.58, z=0.0) for _ in range(21)]
h_cr_l[9] = L(x=0.30, y=0.45, z=0.0)
# 顔横のエッジ姿勢で誤って handedness=("Left", 0.90) (mirror=True ではモデル右腕を主張) が来たケース
r_cr = sv_cross.solve(pose_world=bw_cr1, pose_image=im_cr1,
                      hands=[(h_cr_l, pts_back, ("Left", 0.90))], t=0.35)
ok &= check("反対手下げ直後の顔横で誤handednessが来てもクロス取り違えしない",
            "leftHand" in r_cr.bones and sv_cross._hand_seen_t.get("right", -1.0) == 0.0)

# 13) こめかみ横の手が体キャリブレーションのヨー回転(18°)で顔の中心へ流れず顔外側に保たれる
sv_yaw = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0, use_face=False))
sv_yaw.aspect = 16.0 / 9.0
yaw18 = math.radians(18.0)
q_yaw = q_axis_angle([0.0, 1.0, 0.0], yaw18)
pts_y = [L(x=0, y=0, z=0, visibility=1.0) for _ in range(33)]
for idx_b, v in ((11, [0.2, 0.5, 0.0]), (12, [-0.2, 0.5, 0.0]), (23, [0.1, 0.0, 0.0]), (24, [-0.1, 0.0, 0.0])):
    vr = q_rot(q_yaw, np.array(v, dtype=float))
    pts_y[idx_b] = L(x=vr[0], y=-vr[1], z=-vr[2], visibility=1.0)
im_y = [L(x=0.5, y=0.5, z=0.0, visibility=1.0) for _ in range(33)]
im_y[0] = L(x=1.0 - 0.48, y=0.48, z=0.0, visibility=1.0)
im_y[11] = L(x=1.0 - 0.28, y=0.87, z=0.0, visibility=1.0)
im_y[12] = L(x=1.0 - 0.72, y=0.88, z=0.0, visibility=1.0)
sv_yaw.start_capture()
for i in range(4):
    sv_yaw.solve(pose_world=pts_y, pose_image=im_y, t=i / 30.0)
sv_yaw.finish_capture()

im_y[13] = L(x=1.0 - 0.18, y=0.98, z=0.0, visibility=0.9)
im_y[15] = L(x=1.0 - 0.28, y=0.62, z=0.0, visibility=0.95)
im_y[14] = L(x=1.0 - 0.75, y=1.05, z=0.0, visibility=0.05)
im_y[16] = L(x=1.0 - 0.75, y=1.20, z=0.0, visibility=0.05)
pw_y = [L(x=vr[0], y=-vr[1], z=-vr[2], visibility=1.0) for vr in
        [q_rot(q_yaw, np.array([0.0, 0.0, 0.0])) for _ in range(33)]]
for idx_b, v in ((11, [0.19, 0.45, 0.0]), (12, [-0.19, 0.45, 0.0]), (23, [0.10, 0.0, 0.0]), (24, [-0.10, 0.0, 0.0]),
                 (13, [0.28, 0.22, 0.12]), (15, [0.18, 0.60, 0.25])):
    vr = q_rot(q_yaw, np.array(v, dtype=float))
    pw_y[idx_b] = L(x=vr[0], y=-vr[1], z=-vr[2], visibility=1.0)
for k_off in (14, 16):
    pw_y[k_off] = L(x=0.0, y=0.0, z=0.0, visibility=0.05)
h_y = [L(x=1.0 - 0.28, y=0.62, z=0.0) for _ in range(21)]
h_y[9] = L(x=1.0 - 0.30, y=0.49, z=0.0)
r_y = sv_yaw.solve(pose_world=pw_y, pose_image=im_y, hands=[(h_y, pts_back, ("Left", 0.92))], t=0.3)
wr_y_x = -0.13 + arm_tip(r_y, "right")[0]
ok &= check(f"こめかみ横の手はキャリブレーション(18°)後も顔外側に保たれる (wr_x={wr_y_x:.3f})", wr_y_x < -0.11)

# 14) 胸高さの低い手で手首が画面下外 (y=1.06) でも指付け根 (y=0.94) が映っていれば手が維持される
sv_low = Solver(SolverConfig(mirror=True, smooth=0.0, hand_edge=0.03))
im_low = pose_with_face()
im_low[11] = L(x=0.68, y=0.88, z=0.0, visibility=0.8)
im_low[12] = L(x=0.32, y=0.88, z=0.0, visibility=0.8)
im_low[16] = L(x=0.22, y=1.06, z=0.0, visibility=0.8)
im_low[14] = L(x=0.16, y=1.15, z=0.0, visibility=0.7)
h_low = [L(x=0.22, y=1.06, z=0.0) for _ in range(21)]
h_low[9] = L(x=0.28, y=0.94, z=0.0)
r_low = sv_low.solve(pose_world=body(True), pose_image=im_low, hands=[(h_low, pts_back, ("Right", 0.90))], t=0.0)
ok &= check("画面下端(手首y=1.06, 掌付け根y=0.94)でも手が維持され勝手に下がらない", "leftHand" in r_low.bones)

# 15) 顎前の片手で handedness がちらついても右腕が左腕に飛ばない
sv_fl = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0))
im_fl = pose_with_face()
im_fl[11] = L(x=0.68, y=0.86, z=0.0, visibility=0.9)
im_fl[12] = L(x=0.32, y=0.86, z=0.0, visibility=0.9)
im_fl[15] = L(x=0.58, y=0.84, z=0.0, visibility=0.9)   # mirror=True -> モデル右手 (_pi=0.42)
im_fl[13] = L(x=0.64, y=0.96, z=0.0, visibility=0.85)
im_fl[16] = L(x=0.32, y=1.10, z=0.0, visibility=0.05)
im_fl[14] = L(x=0.32, y=1.04, z=0.0, visibility=0.05)
bw_fl = body(True)
bw_fl[14] = L(x=-0.2, y=-0.2, z=0.0, visibility=0.05)
bw_fl[16] = L(x=-0.2, y=0.05, z=0.0, visibility=0.05)
h_fl = [L(x=0.58, y=0.84, z=0.0) for _ in range(21)]
h_fl[9] = L(x=0.54, y=0.72, z=0.0)
r_fl0 = sv_fl.solve(pose_world=bw_fl, pose_image=im_fl, hands=[(h_fl, pts_back, ("Left", 0.85))], t=0.0)
r_fl1 = sv_fl.solve(pose_world=bw_fl, pose_image=im_fl, hands=[(h_fl, pts_back, ("Right", 0.85))], t=1 / 30.0)
ok &= check("顎前片手のhandednessちらつきでも反対腕に飛ばない",
            "rightHand" in r_fl0.bones and "rightHand" in r_fl1.bones and "leftHand" not in r_fl1.bones)

# 16) クローズアップで肩が画面下外(y=1.10, vis=0.10)・片側Pose肘欠損でも、挙げた両手が両方とも反映される
sv_cu = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0))
sv_cu.aspect = 16.0 / 9.0
im_cu = [L(x=0.5, y=0.5, z=0.0, visibility=1.0) for _ in range(33)]
im_cu[0] = L(x=0.50, y=0.52, z=0.0, visibility=1.0)
im_cu[11] = L(x=0.86, y=1.10, z=0.0, visibility=0.10)  # mirror=True -> モデル右肩
im_cu[12] = L(x=0.14, y=1.10, z=0.0, visibility=0.10)  # mirror=True -> モデル左肩
im_cu[13] = L(x=0.84, y=1.02, z=0.0, visibility=0.80)
im_cu[15] = L(x=0.78, y=0.88, z=0.0, visibility=0.90)  # モデル右手Poseは映っている
im_cu[14] = L(x=0.16, y=1.20, z=0.0, visibility=0.05)  # モデル左腕Poseは画角外
im_cu[16] = L(x=0.22, y=1.22, z=0.0, visibility=0.05)
bw_cu = body(True)
bw_cu[14] = L(x=-0.2, y=-0.2, z=0.0, visibility=0.05)
bw_cu[16] = L(x=-0.2, y=0.05, z=0.0, visibility=0.05)
h_cu_r = [L(x=0.78, y=0.88, z=0.0) for _ in range(21)]
h_cu_r[9] = L(x=0.77, y=0.72, z=0.0)
h_cu_l = [L(x=0.20, y=0.88, z=0.0) for _ in range(21)]
h_cu_l[9] = L(x=0.21, y=0.72, z=0.0)
r_cu = sv_cu.solve(pose_world=bw_cu, pose_image=im_cu,
                   hands=[(h_cu_r, pts_back, ("Left", 0.90)), (h_cu_l, pts_back, ("Right", 0.90))], t=0.0)
ok &= check("クローズアップ両手で肩低vis・片腕Pose欠損でも両手・両腕が反映される",
            "leftHand" in r_cu.bones and "rightHand" in r_cu.bones
            and "leftUpperArm" in r_cu.bones and "rightUpperArm" in r_cu.bones)

# 17) 同クローズアップ条件で両腕Pose欠損＆両手のhandednessが一時的に同ラベルでも2本とも維持される
bw_cu2 = body(True)
for k in (13, 14, 15, 16):
    bw_cu2[k] = L(x=bw_cu2[k].x, y=bw_cu2[k].y, z=0.0, visibility=0.05)
im_cu2 = list(im_cu)
for k in (13, 14, 15, 16):
    im_cu2[k] = L(x=im_cu2[k].x, y=im_cu2[k].y, z=0.0, visibility=0.05)
r_cu2 = sv_cu.solve(pose_world=bw_cu2, pose_image=im_cu2,
                    hands=[(h_cu_r, pts_back, ("Left", 0.90)), (h_cu_l, pts_back, ("Left", 0.85))], t=0.1)
ok &= check("クローズアップで両腕Pose欠損＆同handednessでも離れた両手が両方維持される",
            "leftHand" in r_cu2.bones and "rightHand" in r_cu2.bones)

# 18) 肘が画面下外 (arm_ok=False) でも Pose 手首が右手上に映っていれば誤 handedness に負けず正しい腕へ付く
sv_pw = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0))
sv_pw.aspect = 16.0 / 9.0
im_pw = pose_with_face()
im_pw[11] = L(x=0.72, y=0.92, z=0.0, visibility=0.8)  # mirror=True -> モデル右肩
im_pw[12] = L(x=0.28, y=0.92, z=0.0, visibility=0.8)  # mirror=True -> モデル左肩
im_pw[14] = L(x=0.22, y=1.08, z=0.0, visibility=0.05) # モデル左肘は画角外
im_pw[16] = L(x=0.28, y=0.94, z=0.0, visibility=0.85) # モデル左手首 Pose は画面下端手上で可視 (_pi=0.72)
im_pw[13] = L(x=0.76, y=1.10, z=0.0, visibility=0.05)
im_pw[15] = L(x=0.72, y=1.15, z=0.0, visibility=0.05) # モデル右手首は画面外
bw_pw = body(True)
for k_off in (13, 14, 15, 16):
    bw_pw[k_off] = L(x=bw_pw[k_off].x, y=bw_pw[k_off].y, z=0.0, visibility=0.05)
h_pw = [L(x=0.28, y=0.94, z=0.0) for _ in range(21)]
h_pw[9] = L(x=0.32, y=0.76, z=0.0)
r_pw = sv_pw.solve(pose_world=bw_pw, pose_image=im_pw, hands=[(h_pw, pts_back, ("Left", 0.92))], t=0.0)
ok &= check("肘が画角外でもPose手首が一致する腕(左手)へ正しく付く",
            "leftHand" in r_pw.bones and "rightHand" not in r_pw.bones)

# 19) 肘もPose手首も欠損中の左側手で、ノイズ水準(0.66)の誤handednessに負けて反対腕にならない
im_ns = pose_with_face()
im_ns[11] = L(x=0.72, y=0.92, z=0.0, visibility=0.8)
im_ns[12] = L(x=0.28, y=0.92, z=0.0, visibility=0.8)
for k_off in (13, 14, 15, 16):
    im_ns[k_off] = L(x=0.5, y=1.15, z=0.0, visibility=0.05)
h_ns = [L(x=0.25, y=0.78, z=0.0) for _ in range(21)]  # _pi=0.75 (モデル左側)
h_ns[9] = L(x=0.26, y=0.62, z=0.0)
sv_ns = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0))
sv_ns.aspect = 16.0 / 9.0
r_ns = sv_ns.solve(pose_world=bw_pw, pose_image=im_ns, hands=[(h_ns, pts_back, ("Left", 0.66))], t=0.0)
ok &= check("ノイズ水準(0.66)の誤handednessで反対側の腕へ裏返らない",
            "leftHand" in r_ns.bones and "rightHand" not in r_ns.bones)

# 20) 鼻・口の前へ手をかざしたとき、外へ逃がさず顔の前 (+Z) の中央付近へ届く
sv_ff = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0, use_face=False))
sv_ff.aspect = 16.0 / 9.0
im_ff = [L(x=0.5, y=0.5, z=0.0, visibility=1.0) for _ in range(33)]
im_ff[0] = L(x=0.50, y=0.45, z=0.0, visibility=1.0)
im_ff[11] = L(x=0.72, y=0.86, z=0.0, visibility=0.95)  # mirror=True -> モデル右肩
im_ff[12] = L(x=0.28, y=0.86, z=0.0, visibility=0.95)  # mirror=True -> モデル左肩
im_ff[13] = L(x=0.70, y=0.88, z=0.0, visibility=0.95)
im_ff[15] = L(x=0.60, y=0.66, z=0.0, visibility=0.95)  # 右手首が口・顎の下横にある (Fig. 3 相当)
im_ff[14] = L(x=0.25, y=1.10, z=0.0, visibility=0.10)
im_ff[16] = L(x=0.25, y=1.20, z=0.0, visibility=0.10)
bw_ff = body(True)
bw_ff[13] = L(x=0.18, y=-0.32, z=-0.05, visibility=0.95)
bw_ff[15] = L(x=0.08, y=-0.45, z=-0.12, visibility=0.95)
h_ff = [L(x=0.60, y=0.66, z=0.0) for _ in range(21)]
h_ff[9] = L(x=0.53, y=0.51, z=0.0)
r_ff = sv_ff.solve(pose_world=bw_ff, pose_image=im_ff, hands=[(h_ff, pts_back, ("Left", 0.92))], t=0.0)
wr_ff = np.array([-0.15, 0.0, 0.0]) + arm_tip(r_ff, "right")
ok &= check(f"鼻・口の前にかざした手は外に逃げず顔の前へ届く (x={wr_ff[0]:.3f}, z={wr_ff[2]:.3f})",
            abs(float(wr_ff[0])) < 0.09 and float(wr_ff[2]) > 0.18)

# 21) 顔の横(耳・こめかみ付近)へ手を上げたとき、鼻の前へ大きく飛び出さず頬横の浅い奥行きに保たれる
for case_lbl, has_pose in (("Pose肘欠損", False), ("Pose前Zバイアス(+0.25)", True)):
    sv_fs = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0, use_face=False))
    sv_fs.aspect = 16.0 / 9.0
    im_fs = [L(x=0.5, y=0.5, z=0.0, visibility=1.0) for _ in range(33)]
    im_fs[0] = L(x=0.55, y=0.46, z=0.0, visibility=1.0)
    im_fs[11] = L(x=0.79, y=0.78, z=0.0, visibility=0.95)  # mirror=True -> モデル右肩
    im_fs[12] = L(x=0.35, y=0.80, z=0.0, visibility=0.95)  # mirror=True -> モデル左肩
    im_fs[14] = L(x=0.30, y=1.10, z=0.0, visibility=0.05)
    im_fs[16] = L(x=0.30, y=1.20, z=0.0, visibility=0.05)
    bw_fs = body(True)
    bw_fs[11] = L(x=0.20, y=-0.50, z=0.0, visibility=0.95)
    bw_fs[12] = L(x=-0.20, y=-0.50, z=0.0, visibility=0.95)
    bw_fs[14] = L(x=-0.20, y=-0.20, z=0.0, visibility=0.05)
    bw_fs[16] = L(x=-0.20, y=0.05, z=0.0, visibility=0.05)
    if has_pose:
        im_fs[13] = L(x=0.84, y=0.92, z=0.0, visibility=0.95)
        im_fs[15] = L(x=0.83, y=0.57, z=0.0, visibility=0.95)
        bw_fs[13] = L(x=0.24, y=-0.35, z=-0.05, visibility=0.95)
        bw_fs[15] = L(x=0.22, y=-0.72, z=-0.25, visibility=0.95)  # _pw で z=+0.25
        z_lim = 0.15
    else:
        im_fs[13] = L(x=0.84, y=1.10, z=0.0, visibility=0.05)
        im_fs[15] = L(x=0.83, y=1.20, z=0.0, visibility=0.05)
        bw_fs[13] = L(x=0.20, y=-0.20, z=0.0, visibility=0.05)
        bw_fs[15] = L(x=0.20, y=0.05, z=0.0, visibility=0.05)
        z_lim = 0.14
    h_fs = [L(x=0.83, y=0.57, z=0.0) for _ in range(21)]
    h_fs[9] = L(x=0.77, y=0.34, z=0.0)
    r_fs = sv_fs.solve(pose_world=bw_fs, pose_image=im_fs, hands=[(h_fs, pts_back, ("Left", 0.92))], t=0.0)
    wr_fs = np.array([-0.15, 0.0, 0.0]) + arm_tip(r_fs, "right")
    ok &= check(f"顔横({case_lbl})で手は顔横＆浅い奥行きに保たれる (x={wr_fs[0]:.3f}, z={wr_fs[2]:.3f})",
                float(wr_fs[0]) < -0.15 and 0.03 < float(wr_fs[2]) < z_lim)

# 22) 右手のみでコップ等を口元(正中線付近)へ上げた状態で Pose 一瞬欠損・誤handedness・2重ゴーストが来ても左腕が上がらない
sv_m22 = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0, use_face=False))
sv_m22.aspect = 16.0 / 9.0
im22 = [L(x=0.5, y=0.5, z=0.0, visibility=1.0) for _ in range(33)]
im22[0] = L(x=1.0 - 0.58, y=0.52, z=0.0, visibility=1.0)
im22[11] = L(x=1.0 - 0.28, y=0.84, z=0.0, visibility=0.95)   # mirror -> モデル右肩
im22[12] = L(x=1.0 - 0.84, y=0.86, z=0.0, visibility=0.95)   # mirror -> モデル左肩
im22[13] = L(x=1.0 - 0.48, y=0.96, z=0.0, visibility=0.95)
im22[15] = L(x=1.0 - 0.54, y=0.80, z=0.0, visibility=0.95)
im22[14] = L(x=1.0 - 0.90, y=1.10, z=0.0, visibility=0.90)   # 左肘は下向き
im22[16] = L(x=1.0 - 0.92, y=1.25, z=0.0, visibility=0.05)   # 左手首は画面下外
bw22 = body(True)
bw22[11] = L(x=0.20, y=-0.50, z=0.0, visibility=0.95)
bw22[12] = L(x=-0.20, y=-0.50, z=0.0, visibility=0.95)
bw22[13] = L(x=0.05, y=-0.35, z=-0.10, visibility=0.95)
bw22[15] = L(x=0.01, y=-0.52, z=-0.18, visibility=0.95)
bw22[14] = L(x=-0.22, y=-0.20, z=0.0, visibility=0.05)
bw22[16] = L(x=-0.22, y=0.05, z=0.0, visibility=0.05)
h22_r = [L(x=1.0 - 0.54, y=0.80, z=0.0) for _ in range(21)]
h22_r[9] = L(x=1.0 - 0.59, y=0.66, z=0.0)

# (a) 安定した右手 -> 1〜3フレーム Pose 欠損 + 誤 handedness ("Right", 0.95)
sv_m22.solve(pose_world=bw22, pose_image=im22, hands=[(h22_r, pts_back, ("Left", 0.92))], t=0.0)
im22_dip = list(im22)
im22_dip[13] = L(x=1.0 - 0.48, y=0.96, z=0.0, visibility=0.20)
im22_dip[15] = L(x=1.0 - 0.54, y=0.80, z=0.0, visibility=0.20)
bw22_dip = list(bw22)
bw22_dip[13] = L(x=0.05, y=-0.35, z=-0.10, visibility=0.20)
bw22_dip[15] = L(x=0.01, y=-0.52, z=-0.18, visibility=0.20)
h22_mid = [L(x=1.0 - 0.58, y=0.78, z=0.0) for _ in range(21)]
h22_mid[9] = L(x=1.0 - 0.62, y=0.64, z=0.0)
dip_left = False
for k in range(1, 4):
    r_dip = sv_m22.solve(pose_world=bw22_dip, pose_image=im22_dip, hands=[(h22_mid, pts_back, ("Right", 0.95))], t=k * 0.066)
    dip_left |= ("leftHand" in r_dip.bones or "leftUpperArm" in r_dip.bones)
ok &= check("口元右手Pose一時欠損(1-3F)+誤handednessでも左腕が上がらない", not dip_left)

# (b) その後の交互 handedness 反転 20 フレームでも左腕へ乗り換わらない
alt_left = False
for k in range(4, 24):
    lbl = "Left" if k % 2 == 0 else "Right"
    r_alt = sv_m22.solve(pose_world=bw22, pose_image=im22, hands=[(h22_mid, pts_back, (lbl, 0.92))], t=k * 0.066)
    alt_left |= ("leftHand" in r_alt.bones or "leftUpperArm" in r_alt.bones)
ok &= check("正中線付近でのhandedness連続反転(20F)でも左腕へピンポンしない", not alt_left)

# (c) 左腕垂れ下げ中に口元コップ付近で1フレーム2重ゴースト手が出ても左腕が上がらない
h22_ghost = [L(x=1.0 - 0.72, y=0.76, z=0.0) for _ in range(21)]
h22_ghost[9] = L(x=1.0 - 0.70, y=0.63, z=0.0)
r_gh = sv_m22.solve(pose_world=bw22, pose_image=im22, hands=[(h22_mid, pts_back, ("Left", 0.92)), (h22_ghost, pts_back, ("Right", 0.88))], t=24 * 0.066)
ok &= check("左腕垂れ下げ中に1Fの2重ゴースト手が出ても左腕が上がらない",
            "leftHand" not in r_gh.bones and "leftUpperArm" not in r_gh.bones)

# 23) Fig. 1 回帰: 両腕Poseが画面下へ垂れていても、mirror=True + handedness="Right" の顎/頬横手はモデル左腕へ割り当てられる
for case_lbl, pre_right in (("初見から顎横左手", False), ("直前に胸前で右手を出した後", True)):
    sv_f1 = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0, use_face=False))
    sv_f1.aspect = 16.0 / 9.0
    im_f1 = [L(x=0.5, y=0.5, z=0.0, visibility=1.0) for _ in range(33)]
    im_f1[0] = L(x=1.0 - 0.45, y=0.46, z=0.0, visibility=1.0)
    im_f1[11] = L(x=1.0 - 0.25, y=0.84, z=0.0, visibility=0.95)  # mirror=True -> モデル右肩 (_pi=0.25)
    im_f1[12] = L(x=1.0 - 0.65, y=0.82, z=0.0, visibility=0.95)  # mirror=True -> モデル左肩 (_pi=0.65)
    im_f1[13] = L(x=1.0 - 0.24, y=0.98, z=0.0, visibility=0.85)  # 両肘・手首は画面下へ垂れ
    im_f1[15] = L(x=1.0 - 0.24, y=1.18, z=0.0, visibility=0.05)
    im_f1[14] = L(x=1.0 - 0.67, y=0.98, z=0.0, visibility=0.85)
    im_f1[16] = L(x=1.0 - 0.68, y=1.18, z=0.0, visibility=0.05)
    bw_f1 = body(True)
    for k_off in (13, 14, 15, 16):
        bw_f1[k_off] = L(x=bw_f1[k_off].x, y=bw_f1[k_off].y, z=0.0, visibility=0.05)
    t_f1 = 0.0
    if pre_right:
        im_f1_pre = list(im_f1)
        im_f1_pre[13] = L(x=1.0 - 0.25, y=0.95, z=0.0, visibility=0.9)
        im_f1_pre[15] = L(x=1.0 - 0.36, y=0.82, z=0.0, visibility=0.9)
        bw_f1_pre = list(bw_f1)
        bw_f1_pre[13] = L(x=0.18, y=-0.35, z=-0.05, visibility=0.9)
        bw_f1_pre[15] = L(x=0.08, y=-0.52, z=-0.12, visibility=0.9)
        h_f1_pre = [L(x=1.0 - 0.36, y=0.82, z=0.0) for _ in range(21)]
        h_f1_pre[9] = L(x=1.0 - 0.39, y=0.68, z=0.0)
        sv_f1.solve(pose_world=bw_f1_pre, pose_image=im_f1_pre, hands=[(h_f1_pre, pts_back, ("Left", 0.92))], t=t_f1)
        t_f1 = 0.05
    h_f1_l = [L(x=1.0 - 0.505, y=0.775, z=0.0) for _ in range(21)]
    h_f1_l[9] = L(x=1.0 - 0.565, y=0.62, z=0.0)
    right_wrong = False
    for kf1 in range(3):
        r_f1 = sv_f1.solve(pose_world=bw_f1, pose_image=im_f1, hands=[(h_f1_l, pts_back, ("Right", 0.95))], t=t_f1 + kf1 / 30.0)
        right_wrong |= ("rightHand" in r_f1.bones or "rightUpperArm" in r_f1.bones)
    f1_ok = ("leftHand" in r_f1.bones and sv_f1._hand_seen_t.get("right", -1.0) == 0.0) if pre_right else (not right_wrong and "leftHand" in r_f1.bones)
    ok &= check(f"Fig.1回帰({case_lbl}): 顎横の物理右手('Right')はモデル左腕へ正しく付く", f1_ok)

# 24) Fig. 2 回帰: 右手が胸前で可視Pose、左腕Poseが画面下へ垂れたまま左手を頬横に上げても両手とも落ちない
sv_f2 = Solver(SolverConfig(mirror=True, smooth=0.0, stabilize=0.0, use_face=False))
sv_f2.aspect = 16.0 / 9.0
im_f2 = [L(x=0.5, y=0.5, z=0.0, visibility=1.0) for _ in range(33)]
im_f2[0] = L(x=1.0 - 0.56, y=0.45, z=0.0, visibility=1.0)
im_f2[11] = L(x=1.0 - 0.36, y=0.70, z=0.0, visibility=0.95)   # mirror=True -> モデル右肩 (_pi=0.36)
im_f2[12] = L(x=1.0 - 0.77, y=0.78, z=0.0, visibility=0.95)   # mirror=True -> モデル左肩 (_pi=0.77)
im_f2[13] = L(x=1.0 - 0.42, y=0.85, z=0.0, visibility=0.95)   # モデル右肘・手首 Pose 可視
im_f2[15] = L(x=1.0 - 0.49, y=0.81, z=0.0, visibility=0.95)
im_f2[14] = L(x=1.0 - 0.80, y=1.08, z=0.0, visibility=0.85)   # モデル左腕 Pose は下へ垂れて手首画角外
im_f2[16] = L(x=1.0 - 0.82, y=1.22, z=0.0, visibility=0.05)
bw_f2 = body(True)
bw_f2[11] = L(x=0.20, y=-0.50, z=0.0, visibility=0.95)
bw_f2[12] = L(x=-0.20, y=-0.50, z=0.0, visibility=0.95)
bw_f2[13] = L(x=0.14, y=-0.35, z=-0.08, visibility=0.95)
bw_f2[15] = L(x=0.08, y=-0.52, z=-0.16, visibility=0.95)
bw_f2[14] = L(x=-0.22, y=-0.20, z=0.0, visibility=0.05)
bw_f2[16] = L(x=-0.22, y=0.05, z=0.0, visibility=0.05)
h_f2_r = [L(x=1.0 - 0.44, y=0.72, z=0.0) for _ in range(21)]
h_f2_r[9] = L(x=1.0 - 0.58, y=0.90, z=0.0)
h_f2_l = [L(x=1.0 - 0.63, y=0.81, z=0.0) for _ in range(21)]
h_f2_l[9] = L(x=1.0 - 0.69, y=0.59, z=0.0)
for kf2 in range(5):
    r_f2 = sv_f2.solve(pose_world=bw_f2, pose_image=im_f2,
                       hands=[(h_f2_r, pts_back, ("Left", 0.92)), (h_f2_l, pts_back, ("Right", 0.92))],
                       t=kf2 / 30.0)
ok &= check("Fig.2回帰(通常ラベル5F): 胸前右手と顎横左手の両方が上がり落ちない",
            "rightHand" in r_f2.bones and "leftHand" in r_f2.bones and "leftUpperArm" in r_f2.bones)
r_f2_same = sv_f2.solve(pose_world=bw_f2, pose_image=im_f2,
                        hands=[(h_f2_r, pts_back, ("Left", 0.85)), (h_f2_l, pts_back, ("Left", 0.85))],
                        t=5 / 30.0)
ok &= check("Fig.2回帰(瞬間同ラベル): 両手が出ている状態で瞬間同handednessでも左手が落ちない",
            "rightHand" in r_f2_same.bones and "leftHand" in r_f2_same.bones)

# 25) 1フレーム裏返り(>110°)棄却時に前腕ねじり・手・指が欠落せず維持される
from vrmtrack.solver import q_angle  # noqa: E402
sv_flp = Solver(SolverConfig(mirror=False, smooth=0.0, forearm_twist=0.7, use_face=False))
im_flp = img_pose(0.5)
im_flp[13] = L(x=0.60, y=0.55, z=0.0, visibility=1.0)
im_flp[15] = L(x=0.60, y=0.675, z=0.0, visibility=1.0)
h_flp_img = [L(x=0.60, y=0.675, z=0.0) for _ in range(21)]
h_flp_img[9] = L(x=0.60, y=0.58, z=0.0)
bw_flp = body(True)
q80 = q_axis_angle([1.0, 0.0, 0.0], math.radians(80.0))
q215 = q_axis_angle([1.0, 0.0, 0.0], math.radians(215.0))  # 80° から 135° ジャンプ
for i in range(3):
    r_flp_base = sv_flp.solve(pose_world=bw_flp, pose_image=im_flp,
                              hands=[(h_flp_img, flat_hand(q80), ("Left", 0.95))], t=i / 15.0)
lo_base = r_flp_base.bones["leftLowerArm"].copy()
r_flp_1 = sv_flp.solve(pose_world=bw_flp, pose_image=im_flp,
                       hands=[(h_flp_img, flat_hand(q215), ("Left", 0.95))], t=3 / 15.0)
flip_keep_ok = (
    "leftHand" in r_flp_1.bones
    and "leftIndexProximal" in r_flp_1.bones
    and q_angle(lo_base, r_flp_1.bones["leftLowerArm"]) < math.radians(2.0)
)
# 交互に 80° ↔ 215° を入れても裏返らない
alt_flip_ok = True
for k in range(4, 10):
    qh = q80 if (k % 2 == 0) else q215
    rk = sv_flp.solve(pose_world=bw_flp, pose_image=im_flp,
                      hands=[(h_flp_img, flat_hand(qh), ("Left", 0.95))], t=k / 15.0)
    alt_flip_ok &= q_angle(lo_base, rk.bones["leftLowerArm"]) < math.radians(2.0)
ok &= check("15fps 1F裏返り(>110°)で前腕ねじり・手・指が落ちず交互フリップも抑止される", flip_keep_ok and alt_flip_ok)

# 26) 持続的な 135° ひねりは 15fps でも2フレーム連続一致で採用され滑らかに追従する
sv_sus = Solver(SolverConfig(mirror=False, smooth=0.85, responsiveness=0.5, stabilize=0.5, use_face=False))
q0 = np.array([0.0, 0.0, 0.0, 1.0])
q135 = q_axis_angle([1.0, 0.0, 0.0], math.radians(135.0))
def hand_world_rot(r):
    return q_mul(q_mul(r.bones["chest"], r.bones["spine"]),
                 q_mul(r.bones["leftShoulder"], q_mul(r.bones["leftUpperArm"],
                 q_mul(r.bones["leftLowerArm"], r.bones["leftHand"]))))
hw_seq = []
for i in range(4):
    rs = sv_sus.solve(pose_world=bw_flp, pose_image=im_flp,
                      hands=[(h_flp_img, flat_hand(q0), ("Left", 0.95))], t=i / 15.0)
    hw_seq.append(hand_world_rot(rs))
for i in range(4, 20):
    rs = sv_sus.solve(pose_world=bw_flp, pose_image=im_flp,
                      hands=[(h_flp_img, flat_hand(q135), ("Left", 0.95))], t=i / 15.0)
    hw_seq.append(hand_world_rot(rs))
sus_steps = [math.degrees(q_angle(hw_seq[i], hw_seq[i - 1])) for i in range(1, len(hw_seq))]
sus_err = math.degrees(q_angle(hw_seq[-1], hw_seq[0] if False else q_mul(
    q_mul(rs.bones["chest"], rs.bones["spine"]),
    q_mul(rs.bones["leftShoulder"], q_mul(rs.bones["leftUpperArm"],
    q_mul(Solver(SolverConfig(mirror=False, smooth=0.0, use_face=False)).solve(
        pose_world=bw_flp, pose_image=im_flp, hands=[(h_flp_img, flat_hand(q135), ("Left", 0.95))], t=0.0
    ).bones["leftLowerArm"], Solver(SolverConfig(mirror=False, smooth=0.0, use_face=False)).solve(
        pose_world=bw_flp, pose_image=im_flp, hands=[(h_flp_img, flat_hand(q135), ("Left", 0.95))], t=0.0
    ).bones["leftHand"]))))))
ok &= check(f"持続135°ひねり(15fps)は最大ステップ<55°で滑らかに追従 (max={max(sus_steps):.1f}°, err={sus_err:.1f}°)",
            max(sus_steps) < 55.0 and sus_err < 12.0)

# 27) 15fps での 80° 交互バウンス (0° ↔ 80°) は default smooth=0.85 で強く減衰される
sv_bnc = Solver(SolverConfig(mirror=False, smooth=0.85, responsiveness=0.5, stabilize=0.5, use_face=False))
q80_b = q_axis_angle([1.0, 0.0, 0.0], math.radians(80.0))
bnc_angs = []
for i in range(20):
    qb = q0 if (i % 2 == 0) else q80_b
    rb = sv_bnc.solve(pose_world=bw_flp, pose_image=im_flp,
                      hands=[(h_flp_img, flat_hand(qb), ("Left", 0.95))], t=i / 15.0)
    palm_up = q_rot(hand_world_rot(rb), np.array([0.0, 0.0, 1.0]))
    bnc_angs.append(math.degrees(math.atan2(palm_up[1], palm_up[2])))
bnc_span = max(bnc_angs[10:]) - min(bnc_angs[10:])
ok &= check(f"15fps 80°交互ジャンプは大きく減衰される (振幅幅={bnc_span:.1f}°)", bnc_span < 35.0)

# 28) 前腕ひねりが ±180° を跨いでも LowerArm が反対側へ 240° 反転しない
sv_unw = Solver(SolverConfig(mirror=False, smooth=0.0, forearm_twist=0.7, use_face=False))
lo_seq = []
for k, deg in enumerate((140.0, 165.0, -175.0, -165.0)):
    ru = sv_unw.solve(pose_world=bw_flp, pose_image=im_flp,
                      hands=[(h_flp_img, flat_hand(q_axis_angle([1.0, 0.0, 0.0], math.radians(deg))), ("Left", 0.95))],
                      t=k / 15.0)
    lo_seq.append(ru.bones["leftLowerArm"].copy())
unw_steps = [math.degrees(q_angle(lo_seq[i], lo_seq[i - 1])) for i in range(1, len(lo_seq))]
ok &= check(f"前腕ひねりの ±180° 跨ぎでブランチ反転しない (最大={max(unw_steps):.1f}°)", max(unw_steps) < 25.0)

# 29) 微細動作 (15fps, default smooth=0.85, stabilize=0.5 での 3° ステップ) の追従性を損なわない
sv_sub = Solver(SolverConfig(mirror=False, smooth=0.85, responsiveness=0.5, stabilize=0.5, use_face=False))
for i in range(10):
    r_sub0 = sv_sub.solve(pose_world=bw_flp, pose_image=im_flp,
                          hands=[(h_flp_img, flat_hand(q0), ("Left", 0.95))], t=i / 15.0)
hw_sub0 = hand_world_rot(r_sub0)
q3 = q_axis_angle([1.0, 0.0, 0.0], math.radians(3.0))
for i in range(10, 14):
    r_sub1 = sv_sub.solve(pose_world=bw_flp, pose_image=im_flp,
                          hands=[(h_flp_img, flat_hand(q3), ("Left", 0.95))], t=i / 15.0)
sub_deg = math.degrees(q_angle(hw_sub0, hand_world_rot(r_sub1)))
ok &= check(f"微細な 3° の動きへ素早く追従する (4F後={sub_deg:.2f}°)", sub_deg >= 2.0)

# 30) 奥行き反転等で手首が前腕側 (160°) へ逆折りされても 92° 以内にクランプされ袖の中へめり込まない
sv_wcl = Solver(SolverConfig(mirror=False, smooth=0.0, forearm_twist=0.7))
res_wcl = SolveResult()
res_wcl.bones["leftLowerArm"] = np.array([0.0, 0.0, 0.0, 1.0])
res_wcl.bones["__leftLowerArmWorld"] = np.array([0.0, 0.0, 0.0, 1.0])
sv_wcl._solve_one_hand("left", flat_hand(q_axis_angle([0.0, 1.0, 0.0], math.radians(160.0))), res_wcl)
swing_wcl = math.degrees(angle_between(np.array([1.0, 0.0, 0.0]), q_rot(res_wcl.bones["leftHand"], np.array([1.0, 0.0, 0.0]))))
res_wnorm = SolveResult()
res_wnorm.bones["leftLowerArm"] = np.array([0.0, 0.0, 0.0, 1.0])
res_wnorm.bones["__leftLowerArmWorld"] = np.array([0.0, 0.0, 0.0, 1.0])
sv_wcl._solve_one_hand("left", flat_hand(q_axis_angle([0.0, 1.0, 0.0], math.radians(75.0))), res_wnorm)
swing_wnorm = math.degrees(angle_between(np.array([1.0, 0.0, 0.0]), q_rot(res_wnorm.bones["leftHand"], np.array([1.0, 0.0, 0.0]))))
ok &= check(f"手首逆折り(160°)を92°以内に抑え通常曲げ(75°)は保つ (160->{swing_wcl:.1f}°, 75->{swing_wnorm:.1f}°)",
            swing_wcl <= 93.0 and abs(swing_wnorm - 75.0) < 2.0)

# 31) 前後の動き・前かがみ: depth_gain=0.0 (既定) では前後移動・前傾は一切起きない
def face_at_z(z_cm: float) -> dict:
    mat = np.eye(4)
    mat[2, 3] = z_cm
    return {"matrix": mat, "blendshapes": {}}

sv_d0 = Solver(SolverConfig(mirror=False, smooth=0.0, hips_move=False))
sv_d0.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-60.0), t=0.0)
r_d0 = sv_d0.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-40.0), t=0.05)
spine_dir0 = q_rot(q_mul(r_d0.bones["spine"], r_d0.bones["chest"]), np.array([0.0, 1.0, 0.0]))
ok &= check("既定(depth_gain=0.0)では前かがみでも腰・上体が前後に動かない",
            r_d0.hips_pos is None and abs(float(spine_dir0[2])) < 0.05)

# 32) 上半身モード (depth_gain=1.0, depth_lean=True): 顔を近づけると腰固定のまま前傾し、顔は正面(+Z)を向く
sv_dl = Solver(SolverConfig(mirror=False, smooth=0.0, hips_move=False, depth_gain=1.0, depth_lean=True))
sv_dl.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-60.0), t=0.0)
r_dl = sv_dl.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-40.0), t=0.05)
chest_fwd_dir = q_rot(q_mul(r_dl.bones["spine"], r_dl.bones["chest"]), np.array([0.0, 1.0, 0.0]))
head_full_dl = q_mul(q_mul(r_dl.bones["spine"], r_dl.bones["chest"]), q_mul(r_dl.bones["neck"], r_dl.bones["head"]))
head_nose_dl = q_rot(head_full_dl, np.array([0.0, 0.0, 1.0]))
ok &= check(f"上半身前傾モードで腰固定のまま上体が+Z方向へ前傾し頭は正面維持 (z={chest_fwd_dir[2]:.2f}, nose_z={head_nose_dl[2]:.2f})",
            r_dl.hips_pos is None and float(chest_fwd_dir[2]) > 0.25 and float(head_nose_dl[2]) > 0.95)

# 33) 上半身モード (depth_gain=1.0, depth_lean=False): 腰Zが前方へ移動し、0へ戻すとゼロ復帰する
sv_dz = Solver(SolverConfig(mirror=False, smooth=0.0, hips_move=False, depth_gain=1.0, depth_lean=False))
sv_dz.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-60.0), t=0.0)
r_dz = sv_dz.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-40.0), t=0.05)
sv_dz.cfg.depth_gain = 0.0
r_dz_off = sv_dz.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-40.0), t=0.10)
ok &= check("depth_lean=False で前後Z移動し depth_gain=0 でゼロに戻る",
            r_dz.hips_pos is not None and float(r_dz.hips_pos[2]) > 0.15
            and r_dz_off.hips_pos is not None and abs(float(r_dz_off.hips_pos[2])) < 1e-6)

# 34) 顔だけモード (use_body=False, depth_gain=1.0, depth_lean=True): 顔距離だけで背骨が前傾し頭は前を向く
sv_df = Solver(SolverConfig(mirror=False, smooth=0.0, use_body=False, use_hands=False, hips_move=False,
                            depth_gain=1.0, depth_lean=True))
sv_df.solve(face=face_at_z(-60.0), t=0.0)
r_df = sv_df.solve(face=face_at_z(-40.0), t=0.05)
df_spine_dir = q_rot(q_mul(r_df.bones["spine"], r_df.bones["chest"]), np.array([0.0, 1.0, 0.0]))
df_nose = q_rot(q_mul(q_mul(r_df.bones["spine"], r_df.bones["chest"]), q_mul(r_df.bones["neck"], r_df.bones["head"])),
                np.array([0.0, 0.0, 1.0]))
ok &= check(f"顔だけモードでも前傾し頭は正面維持 (z={df_spine_dir[2]:.2f}, nose_z={df_nose[2]:.2f})",
            "spine" in r_df.bones and float(df_spine_dir[2]) > 0.25 and float(df_nose[2]) > 0.95)

# 35) キャリブレーションで現在位置 (-40cm) を基準にリセットできる
sv_dc = Solver(SolverConfig(mirror=False, smooth=0.0, hips_move=False, depth_gain=1.0, depth_lean=True))
sv_dc.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-60.0), t=0.0)
sv_dc.start_capture()
for i in range(4):
    sv_dc.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-40.0), t=0.05 + i * 0.03)
cal_dc = sv_dc.finish_capture()
r_dc = sv_dc.solve(pose_world=body(True), pose_image=img_pose(0.5), face=face_at_z(-40.0), t=0.25)
dc_spine_dir = q_rot(q_mul(r_dc.bones["spine"], r_dc.bones["chest"]), np.array([0.0, 1.0, 0.0]))
ok &= check("キャリブレーションで前後の基準位置(-40cm)が記憶され前傾が0へ戻る",
            cal_dc.depth is not None and abs(float(cal_dc.depth[0]) - 40.0) < 0.5 and abs(float(dc_spine_dir[2])) < 0.05)

# 36) 顔が取れないときは肩幅の変化にフォールバックして前傾する
def img_pose_sw(half_w: float):
    pts = [L(x=0.5, y=0.5, z=0, visibility=1.0) for _ in range(33)]
    for i, (x, y) in {11: (0.5 + half_w, 0.4), 12: (0.5 - half_w, 0.4), 23: (0.55, 0.7), 24: (0.45, 0.7)}.items():
        pts[i] = L(x=x, y=y, z=0, visibility=1.0)
    return pts

sv_sw = Solver(SolverConfig(mirror=False, smooth=0.0, use_face=False, hips_move=False, depth_gain=1.0, depth_lean=True))
sv_sw.solve(pose_world=body(True), pose_image=img_pose_sw(0.10), t=0.0)
r_sw = sv_sw.solve(pose_world=body(True), pose_image=img_pose_sw(0.15), t=0.05)
sw_spine_dir = q_rot(q_mul(r_sw.bones["spine"], r_sw.bones["chest"]), np.array([0.0, 1.0, 0.0]))
ok &= check(f"顔なし時も肩幅増で前傾へフォールバックする (z={sw_spine_dir[2]:.2f})", float(sw_spine_dir[2]) > 0.25)

print("ALL PASS" if ok else "SOME FAILED")
sys.exit(0 if ok else 1)
