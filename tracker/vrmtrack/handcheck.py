"""手の読み取りの念押し: 伸ばした指を「折れている」と取り違えたときに直す。

MediaPipe は、手の向きによって、伸ばした中指を折れた指と取り違えることがある (ピースで起きやすい)。
その 1 枚の結果だけを見ても、本当に折った指とは見分けられない。ただし手のまわりを少し回したり
小さくしたりして読み直すと、取り違えのときは「まっすぐ」と読めることが多く、本当に折っていれば
どう変えても「折れている」と読める。そこで、人差し指か中指の片方が伸びているのにもう片方が折れて見えるときだけ、
別スレッドで読み直し、まっすぐと読めたらその指の点を差し替える。

画像はメモリの中で読み直すだけで、保存も表示もしない。
"""
from __future__ import annotations

import math
from concurrent.futures import Future, ThreadPoolExecutor
from types import SimpleNamespace

import cv2
import numpy as np

from .mathq import angle_between, frame

CHAINS = {"Index": (5, 6, 7, 8), "Middle": (9, 10, 11, 12), "Ring": (13, 14, 15, 16), "Little": (17, 18, 19, 20)}
BENT = math.radians(75)        # 第二 + 第一関節の曲げがこれを超えたら「折れている」
STRAIGHT = math.radians(50)    # これより小さければ「伸びている」
NEAR = math.radians(65)        # 隣の指がこれより小さければ、その指を疑う
# 読み直すときの (回す角度, 縮める割合, ぼかし)
VARIANTS = ((0.0, 1.0, 1.2), (-30.0, 0.55, 1.2), (30.0, 1.0, 1.2), (0.0, 0.55, 0.0), (30.0, 0.55, 1.2))
HOLD = 0.20                    # 読み直しの結果を待つ間、直前の指を保つ時間 (秒)
VOTE = 0.35                    # 「まっすぐ」と読めた結果を使い続ける時間 (秒)


def _pts(lms) -> np.ndarray:
    return np.array([[p.x, p.y, p.z] for p in lms], dtype=float)


def _curl(p: np.ndarray, finger: str) -> float:
    a, b, c, d = (p[i] for i in CHAINS[finger])
    return angle_between(b - a, c - b) + angle_between(c - b, d - c)


def suspects(world: np.ndarray) -> list[str]:
    """人差し指と中指のうち、もう片方が伸びているのに折れて見える指。
    (薬指・小指は、ピースのように中指だけ伸ばして折るのがふつうなので疑わない)"""
    curl = {f: _curl(world, f) for f in ("Index", "Middle")}
    return [f for f, o in (("Index", "Middle"), ("Middle", "Index")) if curl[f] > BENT and curl[o] < NEAR]


def _hand_frame(p: np.ndarray) -> np.ndarray:
    return frame(p[9] - p[0], p[5] - p[17])


def transplant(dst: np.ndarray, src: np.ndarray, finger: str) -> np.ndarray:
    """src の指の形を、手の向きをそろえて dst へ移す (指の付け根は dst のまま)。"""
    r = _hand_frame(dst) @ _hand_frame(src).T
    ids = CHAINS[finger]
    k = float(np.linalg.norm(dst[9] - dst[0])) / max(1e-6, float(np.linalg.norm(src[9] - src[0])))
    out = dst.copy()
    for i in ids[1:]:
        out[i] = dst[ids[0]] + r @ (src[i] - src[ids[0]]) * k
    return out


def _crop(rgb: np.ndarray, lms) -> np.ndarray | None:
    h, w = rgb.shape[:2]
    xs, ys = np.array([p.x for p in lms]) * w, np.array([p.y for p in lms]) * h
    cx, cy = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    r = max(xs.max() - xs.min(), ys.max() - ys.min()) * 1.1
    if r < 16:
        return None
    s = 320.0 / (2 * r)
    m = np.array([[s, 0, 160 - cx * s], [0, s, 160 - cy * s]], dtype=float)
    return cv2.warpAffine(rgb, m, (320, 320), flags=cv2.INTER_AREA if s < 1 else cv2.INTER_LINEAR,
                          borderMode=cv2.BORDER_REPLICATE)


def _vary(img: np.ndarray, rot: float, scale: float, blur: float) -> np.ndarray:
    out = cv2.warpAffine(img, cv2.getRotationMatrix2D((160, 160), rot, scale), (320, 320), borderMode=cv2.BORDER_REPLICATE)
    return cv2.GaussianBlur(out, (0, 0), blur) if blur > 0 else out


class HandCheck:
    """detect(rgb 画像) -> (21 点のワールド座標, 左右の名前) か None を返す関数で読み直す。"""

    def __init__(self, detect, background: bool = True) -> None:
        self._detect = detect
        self._pool = ThreadPoolExecutor(max_workers=1) if background else None
        self._job: tuple[str, Future] | None = None
        self._st: dict[str, dict] = {}

    def close(self) -> None:
        if self._pool is not None:
            self._pool.shutdown(wait=True, cancel_futures=True)

    def _review(self, img: np.ndarray, fingers: list[str], label: str) -> dict:
        found = {}
        for v in VARIANTS:
            r = self._detect(_vary(img, *v))
            if r is None or (label and r[1] and r[1] != label):
                continue
            for f in fingers:
                if f not in found and _curl(r[0], f) < STRAIGHT:
                    found[f] = r[0]
            if len(found) == len(fingers):
                break
        return found

    def _collect(self, t: float) -> None:
        if self._job is None or not self._job[1].done():
            return
        key, fut = self._job
        self._job = None
        st = self._st.get(key)
        if st is None:
            return
        try:
            found = fut.result()
        except Exception:
            found = {}
        st["reviewed"] = True
        for f, p in found.items():
            st["vote"][f] = (p, t)

    def apply(self, rgb: np.ndarray, hands: list, t: float) -> list:
        """hands: [(画像の点, ワールドの点, (左右, 確からしさ) か None), ...]。直したものを同じ形で返す。"""
        self._collect(t)
        out, seen = [], set()
        for i, (img_lms, wl, hl) in enumerate(hands):
            key = hl[0] if hl and hl[0] else str(i)
            if key in seen:
                key = f"{key}#{i}"
            seen.add(key)
            st = self._st.setdefault(key, {"vote": {}, "good": None, "since": None, "reviewed": False, "t": t})
            if t - st["t"] > 0.5:
                st.update(vote={}, good=None, since=None, reviewed=False)
            st["t"] = t
            p = _pts(wl)
            bad = suspects(p)
            if not bad:
                st.update(vote={}, good=p, since=None, reviewed=False)
                out.append((img_lms, wl, hl))
                continue
            if st["since"] is None:
                st["since"] = t
            if self._job is None:
                img = _crop(rgb, img_lms)
                if img is not None:
                    args = (img, bad, hl[0] if hl else "")
                    if self._pool is not None:
                        self._job = (key, self._pool.submit(self._review, *args))
                    else:
                        fut: Future = Future()
                        fut.set_result(self._review(*args))
                        self._job = (key, fut)
                        self._collect(t)
            q = p
            for f in bad:
                vote = st["vote"].get(f)
                if vote is not None and t - vote[1] <= VOTE:
                    q = transplant(q, vote[0], f)
                elif not st["reviewed"] and t - st["since"] < HOLD and st["good"] is not None \
                        and _curl(st["good"], f) < STRAIGHT:
                    q = transplant(q, st["good"], f)
            out.append((img_lms, wl if q is p else [SimpleNamespace(x=v[0], y=v[1], z=v[2]) for v in q], hl))
        return out
