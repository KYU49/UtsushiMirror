"""指の曲げ・開きと、折れた指の読み直し (handcheck) を合成した手の点で確かめる (カメラ・モデル不要)。"""
import math
import sys
from pathlib import Path
from types import SimpleNamespace as L

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from vrmtrack.handcheck import HandCheck, _curl, suspects  # noqa: E402
from vrmtrack.mathq import q_axis_angle, q_rot  # noqa: E402
from vrmtrack.solver import Solver, SolverConfig, SolveResult  # noqa: E402

ok = True


def check(name, cond):
    global ok
    print(("PASS " if cond else "FAIL ") + name)
    ok = ok and bool(cond)


def right_hand(index=(0, 0, 0), middle=(0, 0, 0), others=(70, 90, 45), splay=(8, -6),
               ring_little_splay=(-8, -14)):
    """右手を VRM の T ポーズの空間 (指先 -X, 掌 -Y, 人差し指側 +Z) で作り、掌をカメラへ向ける。曲げは度。"""
    p = [np.zeros(3), np.array([-.02, -.01, .025]), np.array([-.045, -.02, .035]), np.array([-.06, -.035, .02]), np.array([-.065, -.04, 0.])]
    for z, ang, seg, curl in ((.025, splay[0], (.04, .024, .02), index), (.003, splay[1], (.045, .028, .021), middle),
                              (-.018, ring_little_splay[0], (.04, .026, .02), others),
                              (-.037, ring_little_splay[1], (.032, .019, .018), others)):
        c = np.array([-.088, 0., z])
        p.append(c)
        a, s = 0.0, math.radians(ang)
        for ln, k in zip(seg, curl):
            a += math.radians(k)
            c = c + ln * np.array([-math.cos(a) * math.cos(s), -math.sin(a), math.cos(a) * math.sin(s)])
            p.append(c)
    return np.array([q_rot(q_axis_angle([1, 0, 0], -math.pi / 2), v) for v in p])  # 向きはどちらでもよい


def lms(p):
    return [L(x=v[0], y=-v[1], z=-v[2]) for v in p]


def solve(p, **kw):
    s, r = Solver(SolverConfig(mirror=False, **kw)), SolveResult()
    s._solve_one_hand("right", lms(p), r)
    return r.bones


def curl(b, name):
    return math.degrees(2 * math.atan2(abs(b["right" + name][2]), abs(b["right" + name][3])))


def lateral(b, name):
    return math.degrees(math.atan2(*(lambda v: (v[2], -v[0]))(q_rot(b["right" + name], np.array([-1.0, 0, 0])))))


b = solve(right_hand())
check("ピース: 人差し指と中指はまっすぐ", all(curl(b, f + j) < 2 for f in ("Index", "Middle") for j in ("Proximal", "Intermediate", "Distal")))
check("ピース: 薬指は曲がる", curl(b, "RingIntermediate") > 70)
check("ピース: 指が左右に開く", lateral(b, "IndexProximal") > 4 and lateral(b, "MiddleProximal") < -3)
b0 = solve(right_hand(), finger_spread=0.0)
check("開きを 0 にすると左右へ動かない", abs(lateral(b0, "IndexProximal")) < 0.1)
b = solve(right_hand(middle=(0, 10, 60)))
check("第二関節が伸びていれば第一関節だけ折れない", curl(b, "MiddleDistal") < 12)
b = solve(right_hand(middle=(0, -25, 0)))
check("反対側への小さな折れは曲げにしない", curl(b, "MiddleIntermediate") < 2)
b = solve(right_hand(middle=(70, 95, 50)))
check("本当に曲げた中指は曲がる", curl(b, "MiddleIntermediate") > 80 and curl(b, "MiddleDistal") > 35)
b = solve(right_hand(middle=(50, 45, 40)))
check(f"アーチの指: 第二関節と第一関節が入れたとおりに曲がる ({curl(b, 'MiddleIntermediate'):.0f}° {curl(b, 'MiddleDistal'):.0f}°)",
      curl(b, "MiddleIntermediate") > 42 and curl(b, "MiddleDistal") > 37)
b = solve(right_hand(splay=(18, -40)))
check("広いピース: 中指の横開きが曲げに漏れない", all(curl(b, "Middle" + j) < 2 for j in ("Proximal", "Intermediate", "Distal")))
check("広いピース: V字が大きく開く", lateral(b, "IndexProximal") - lateral(b, "MiddleProximal") > 35)
b = solve(right_hand(middle=(12, 0, 0), splay=(10, -35)))
check("広いピース: 少しの奥行き誤差で急に曲がらない", curl(b, "MiddleProximal") < 8)
b_open = solve(right_hand(others=(0, 0, 0), splay=(18, 0), ring_little_splay=(-18, -38)))
check("手を開く: 4本ともまっすぐ", all(curl(b_open, f + j) < 2 for f in ("Index", "Middle", "Ring", "Little") for j in ("Proximal", "Intermediate", "Distal")))
check("手を開く: 指が大きく広がる", lateral(b_open, "IndexProximal") > 14 and lateral(b_open, "RingProximal") < -14 and lateral(b_open, "LittleProximal") < -25)
b_closed = solve(right_hand(others=(0, 0, 0), splay=(0, 0), ring_little_splay=(0, 0)))
closed_lats = [lateral(b_closed, f + "Proximal") for f in ("Index", "Middle", "Ring", "Little")]
check("手を閉じる: 4本ともまっすぐで平行に閉じる", all(curl(b_closed, f + j) < 2 for f in ("Index", "Middle", "Ring", "Little") for j in ("Proximal", "Intermediate", "Distal")) and all(abs(x) < 2.5 for x in closed_lats) and (max(closed_lats) - min(closed_lats)) < 0.5)
b = solve(right_hand(middle=(0, -80, 0)))
check("奥行きが大きく裏返った曲げは残す", curl(b, "MiddleIntermediate") > 60)

# ---- 読み直し
img = np.full((240, 320, 3), 128, np.uint8)
il = [L(x=.4 + .01 * i, y=.3 + .015 * i, z=0) for i in range(21)]
raw = lambda p: np.array([[v.x, v.y, v.z] for v in lms(p)])
V, POINT, FIST = right_hand(), right_hand(middle=(70, 95, 50)), right_hand((70, 95, 50), (70, 95, 50))
check("ピースと握りこぶしは疑わない", not suspects(raw(V)) and not suspects(raw(FIST)))
check("中指だけ折れて見えたら疑う", suspects(raw(POINT)) == ["Middle"])


def run(hc, p, t):
    return np.array([[q.x, q.y, q.z] for q in hc.apply(img, [(il, lms(p), ("Right", 0.9))], t)[0][1]])


calls = []
hc = HandCheck(lambda im: (calls.append(1), (raw(V), "Right"))[1], background=False)
run(hc, V, 0.0)
check("疑わしくなければ読み直さない", not calls)
check("まっすぐと読めたら差し替える", _curl(run(hc, POINT, 0.03), "Middle") < 0.2)
check("薬指は変えない", np.allclose(run(hc, POINT, 0.06)[13:17], raw(POINT)[13:17]))
hc = HandCheck(lambda im: (raw(POINT), "Right"), background=False)
run(hc, V, 0.0)
check("読み直しても折れていれば、そのまま折る", _curl(run(hc, POINT, 0.03), "Middle") > 2.0)
hc = HandCheck(lambda im: (raw(V), "Left"), background=False)
check("反対の手と読めた結果は使わない", _curl(run(hc, POINT, 0.0), "Middle") > 2.0)
hc = HandCheck(lambda im: None, background=False)
check("読み直せなくても動く", _curl(run(hc, POINT, 0.0), "Middle") > 2.0)

print("TEST_FINGERS_RESULT=" + ("PASS" if ok else "FAIL"))
sys.exit(0 if ok else 1)
