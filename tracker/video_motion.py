"""動画に映る人 (実写) の動きを取り出す。カメラのトラッキング (vrm_tracker.py) とは別の、待ち時間をかける処理。

- 全部のフレームを、飛ばさずに調べる。
- 体は、前向きと逆向きの両方で追って平均する (追跡の遅れを打ち消す)。
- 手と顔は、体の位置から切り出して拡大してから調べる (遠くに小さく映っていても取れるように)。
- 回転の計算となめらかさは vrmtrack/offline.py。

動画はこの PC の中だけで処理し、どこにも送らない。書き出すのは回転と表情の数値だけ。

使い方:
    python video_motion.py --video dance.mp4 --out dance.motion.json --status status.json
"""
from __future__ import annotations

import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
import json
import os
import sys
import time
from pathlib import Path

import cv2
import numpy as np
import mediapipe as mp

sys.path.insert(0, str(Path(__file__).resolve().parent))
from vrm_tracker import MODEL_DIR, MODELS, ensure_model, load_json, log  # noqa: E402
from vrmtrack.offline import FrameObs, solve_motion  # noqa: E402
from vrmtrack.solver import SolverConfig  # noqa: E402

CHUNK = 90         # 逆向きに追うときの区切り (フレーム)
OVERLAP = 12       # 区切りの先を少し余分に見て、逆向きの追跡を落ち着かせる
MAX_FPS = 60.0
MAX_SIDE = 1920    # これより大きい動画は縮めてから調べる


class Status:
    """進み具合を JSON のファイルに書く (アプリが読む)。"""

    def __init__(self, path: str) -> None:
        self.path = path
        self._last = 0.0

    def put(self, force: bool = False, **d) -> None:
        now = time.monotonic()
        if not self.path or (not force and now - self._last < 0.2):
            return
        self._last = now
        tmp = self.path + ".tmp"
        for _ in range(10):
            try:
                with open(tmp, "w", encoding="utf-8") as f:
                    json.dump(d, f, ensure_ascii=False)
                os.replace(tmp, self.path)
                return
            except OSError:  # アプリが読んでいる最中
                time.sleep(0.02)


class VideoReader:
    """動画を先頭から順に読む。fps が高すぎる動画は間引く。"""

    def __init__(self, path: str) -> None:
        self.cap = cv2.VideoCapture(path)
        if not self.cap.isOpened():
            raise RuntimeError("動画を開けません")
        fps = float(self.cap.get(cv2.CAP_PROP_FPS) or 0.0)
        self.fps = fps if 1.0 <= fps <= 1000.0 else 30.0
        self.total = max(0, int(self.cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0))
        self.i = 0
        self.last_t = -1e9

    def read(self):
        """(時刻, 画像) か None"""
        while True:
            ok, img = self.cap.read()
            if not ok or img is None:
                return None
            t = self.i / self.fps
            ms = float(self.cap.get(cv2.CAP_PROP_POS_MSEC) or 0.0) / 1000.0
            if self.i > 0 and ms > self.last_raw + 1e-6:
                t = ms  # コマの間隔が一定でない動画は、書かれている時刻を使う
            self.last_raw = t
            self.i += 1
            if t - self.last_t < 1.0 / MAX_FPS - 0.002:
                continue
            self.last_t = t
            h, w = img.shape[:2]
            k = MAX_SIDE / max(h, w)
            if k < 1.0:
                img = cv2.resize(img, (max(2, int(w * k)), max(2, int(h * k))), interpolation=cv2.INTER_AREA)
            return t, cv2.cvtColor(img, cv2.COLOR_BGR2RGB)

    def close(self) -> None:
        self.cap.release()


def _image(rgb: np.ndarray):
    return mp.Image(image_format=mp.ImageFormat.SRGB, data=np.ascontiguousarray(rgb))


def crop_square(rgb: np.ndarray, cx: float, cy: float, size: float, out: int) -> tuple[np.ndarray, float, float, float]:
    """中心 (cx, cy)・一辺 size の正方形を out px にして切り出す。はみ出した所は黒。戻り値: (画像, 左, 上, 一辺)"""
    x0, y0 = cx - size / 2, cy - size / 2
    k = out / size
    m = np.array([[k, 0.0, -x0 * k], [0.0, k, -y0 * k]], dtype=np.float64)
    inter = cv2.INTER_AREA if k < 0.6 else cv2.INTER_CUBIC
    return cv2.warpAffine(rgb, m, (out, out), flags=inter, borderMode=cv2.BORDER_CONSTANT), x0, y0, size


class Detector:
    def __init__(self, pose_model: str, conf: float, use_face: bool, use_hands: bool, two_way: bool = True) -> None:
        V, Base = mp.tasks.vision, mp.tasks.BaseOptions
        self.V, self.conf, self.two_way = V, conf, two_way
        # 日本語などを含むフォルダでも読めるよう、モデルは中身で渡す
        self._pose_data = Path(ensure_model("pose_" + pose_model)).read_bytes()
        self.fwd = self._pose()
        img = V.RunningMode.IMAGE
        self.face = self.hand = None
        if use_face:
            self.face = V.FaceLandmarker.create_from_options(V.FaceLandmarkerOptions(
                base_options=Base(model_asset_buffer=Path(ensure_model("face")).read_bytes()), running_mode=img, num_faces=1,
                min_face_detection_confidence=0.35, min_face_presence_confidence=0.35,
                output_face_blendshapes=True, output_facial_transformation_matrixes=True))
        if use_hands:
            data = Path(ensure_model("hand")).read_bytes()
            # 左右を同時に調べるので 2 つ作る
            self.hand = {s: V.HandLandmarker.create_from_options(V.HandLandmarkerOptions(
                base_options=Base(model_asset_buffer=data), running_mode=img, num_hands=2,
                min_hand_detection_confidence=0.35, min_hand_presence_confidence=0.4)) for s in ("left", "right")}
        self.pool = ThreadPoolExecutor(max_workers=4)
        self.offset = 0

    def _pose(self):
        V = self.V
        return V.PoseLandmarker.create_from_options(V.PoseLandmarkerOptions(
            base_options=mp.tasks.BaseOptions(model_asset_buffer=self._pose_data), running_mode=V.RunningMode.VIDEO, num_poses=1,
            min_pose_detection_confidence=self.conf, min_pose_presence_confidence=self.conf,
            min_tracking_confidence=self.conf))

    @staticmethod
    def _pose_arrays(r, w: int, h: int):
        if not r.pose_landmarks:
            return None
        im, wo = r.pose_landmarks[0], r.pose_world_landmarks[0]
        world = np.array([[p.x, -p.y, -p.z] for p in wo])
        image = np.array([[p.x * w / h, p.y] for p in im])
        vis = np.array([(p.visibility if p.visibility is not None else 1.0)
                        if (-0.02 <= p.x <= 1.02 and -0.02 <= p.y <= 1.02) else 0.0 for p in im])
        return world, image, vis

    def _track(self, lm, seq, ts):
        out = []
        for (_t, rgb), ms in zip(seq, ts):
            h, w = rgb.shape[:2]
            out.append(self._pose_arrays(lm.detect_for_video(_image(rgb), ms), w, h))
        return out

    def chunk(self, seq: list, n_new: int) -> list[FrameObs]:
        """seq の先頭 n_new フレームの結果を返す (残りは、逆向きの追跡を落ち着かせるための先読み)。"""
        ts = [self.offset + int(round((t - seq[0][0]) * 1000.0)) + i for i, (t, _) in enumerate(seq)]
        f_job = self.pool.submit(self._track, self.fwd, seq[:n_new], ts[:n_new])
        back = None
        if self.two_way:
            rev = self._pose()
            try:
                span = ts[-1]
                back = self._track(rev, seq[::-1], [span - x for x in ts[::-1]])[::-1]
            finally:
                rev.close()
        fwd = f_job.result()
        self.offset = ts[n_new - 1] + 1
        out = []
        for i in range(n_new):
            t, rgb = seq[i]
            obs = FrameObs(t)
            pose = self._merge(fwd[i], back[i] if back is not None else None)
            if pose is not None:
                obs.pose_world, obs.pose_image, obs.pose_vis = pose
            self._parts(rgb, obs)
            out.append(obs)
        return out

    @staticmethod
    def _merge(a, b):
        """前向きと逆向きの平均。2 つが大きく食い違う点は、確からしい方に寄せて重みを下げる。"""
        if a is None or b is None:
            return a if b is None else b
        wa, wb = a[2] ** 2 + 1e-3, b[2] ** 2 + 1e-3
        gap = np.linalg.norm(a[0] - b[0], axis=1)
        far = gap > 0.12
        pick = wa >= wb
        ka = np.where(far, pick.astype(float), wa / (wa + wb))[:, None]
        vis = np.where(far, np.maximum(a[2], b[2]) * np.clip(1.3 - gap * 2.5, 0.3, 1.0), np.maximum(a[2], b[2]))
        return a[0] * ka + b[0] * (1 - ka), a[1] * ka + b[1] * (1 - ka), vis

    def _parts(self, rgb: np.ndarray, obs: FrameObs) -> None:
        """顔と手を、切り出して拡大してから調べる。"""
        h = rgb.shape[0]
        jobs = {}
        img = obs.pose_image * h if obs.pose_image is not None else None
        if self.face is not None:
            jobs["face"] = self.pool.submit(self._find_face, rgb, img)
        if self.hand is not None and img is not None:
            for side, el, wr, ix, pk in (("left", 13, 15, 19, 17), ("right", 14, 16, 20, 18)):
                if obs.pose_vis[wr] < 0.2:
                    continue
                jobs[side] = self.pool.submit(self._find_hand, side, rgb, img, el, wr, ix, pk)
        got = {k: j.result() for k, j in jobs.items()}
        obs.face = got.pop("face", None)
        l, r = got.get("left"), got.get("right")
        if l is not None and r is not None and float(np.linalg.norm(l[1] - r[1])) < 0.35 * max(l[2], r[2]):
            # 左右の切り出しで同じ手を見つけた: 近い方の腕の手とする
            got["right" if l[3] <= r[3] else "left"] = None
        obs.hands = {k: v[0] for k, v in got.items() if v is not None}

    def _find_face(self, rgb, img):
        h, w = rgb.shape[:2]
        tries = []
        if img is not None:
            head = img[:11]
            c = head.mean(axis=0)
            span = max(float(np.ptp(head[:, 0])), float(np.ptp(head[:, 1])) * 1.6, 0.35 * float(np.linalg.norm(img[11] - img[12])))
            tries = [(c[0], c[1], max(24.0, span * 2.6)), (c[0], c[1], max(24.0, span * 4.0))]
        for cx, cy, size in tries or [(w / 2, h / 2, float(max(w, h)))]:
            part, *_ = crop_square(rgb, cx, cy, size, 512)
            r = self.face.detect(_image(part))
            if r.face_landmarks:
                return {"matrix": np.array(r.facial_transformation_matrixes[0]) if r.facial_transformation_matrixes else None,
                        "blendshapes": {c.category_name: c.score for c in (r.face_blendshapes[0] if r.face_blendshapes else [])}}
        return None

    def _find_hand(self, side, rgb, img, el, wr, ix, pk):
        fore = img[wr] - img[el]
        sh = float(np.linalg.norm(img[11] - img[12]))
        reach = max(float(np.linalg.norm(fore)), 0.45 * sh, 12.0)
        c = img[wr] * 0.5 + (img[ix] + img[pk]) * 0.25 + fore * 0.12
        for k in (1.7, 2.6):
            part, x0, y0, size = crop_square(rgb, c[0], c[1], reach * k, 384)
            r = self.hand[side].detect(_image(part))
            best = None
            for j, lms in enumerate(r.hand_landmarks or []):
                wrist = np.array([x0 + lms[0].x * size, y0 + lms[0].y * size])
                mid = np.array([x0 + lms[9].x * size, y0 + lms[9].y * size])
                palm = float(np.linalg.norm(mid - wrist))
                d = float(np.linalg.norm(wrist - img[wr])) / reach
                cat = r.handedness[j][0] if r.handedness and r.handedness[j] else None
                cost = d
                if cat is not None and str(cat.category_name).lower() != side:
                    cost += 0.5 * float(cat.score)
                if d <= 0.7 and cost <= 0.9 and (best is None or cost < best[3]):
                    best = (r.hand_world_landmarks[j], (wrist + mid) / 2, max(palm, 1.0), cost)
            if best is not None:
                return best
        return None

    def close(self) -> None:
        self.pool.shutdown(wait=True)
        for lm in [self.fwd, self.face] + list((self.hand or {}).values()):
            if lm is not None:
                lm.close()


def detect_video(path: str, det: Detector, status: Status) -> tuple[list[FrameObs], float]:
    rd = VideoReader(path)
    frames: list[FrameObs] = []
    try:
        buf: list = []
        end = False
        while True:
            while not end and len(buf) < CHUNK + OVERLAP:
                x = rd.read()
                if x is None:
                    end = True
                else:
                    buf.append(x)
            if not buf:
                break
            n = len(buf) if end and len(buf) <= CHUNK + OVERLAP else CHUNK
            for a in range(0, n, CHUNK):
                part = buf[a:]
                frames += det.chunk(part, min(CHUNK, n - a, len(part)))
            buf = buf[n:]
            status.put(stage="detect", frame=rd.i - len(buf), total=max(rd.total, rd.i),
                       progress=min(0.9, 0.9 * (rd.i - len(buf)) / max(1, rd.total or rd.i)))
        return frames, rd.fps
    finally:
        rd.close()


def _pack(a: np.ndarray) -> str:
    return base64.b64encode(np.asarray(a, dtype="<f4").tobytes()).decode("ascii")


def write_motion(path: str, m) -> None:
    d = {"format": "utsushimirror-motion", "version": 1, "times": _pack(m.times),
         "bones": {k: _pack(q) for k, q in m.bones.items()}, "hips": _pack(m.hips),
         "expressions": {k: _pack(v) for k, v in m.blends.items()}, "info": m.info}
    if m.gaze is not None:
        d["gaze"] = _pack(m.gaze)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(d, f, ensure_ascii=False)
    os.replace(tmp, path)


def main() -> int:
    for s in (sys.stdout, sys.stderr):
        if hasattr(s, "reconfigure"):
            s.reconfigure(encoding="utf-8", errors="replace")
    ap = argparse.ArgumentParser(description="動画の人の動きを取り出す")
    ap.add_argument("--video", required=True)
    ap.add_argument("--out", required=True, help="結果の JSON")
    ap.add_argument("--status", default="", help="進み具合を書く JSON")
    ap.add_argument("--settings-file", default="", help="表情などの調整値 (カメラのトラッキングと同じもの)")
    ap.add_argument("--pose-model", choices=["lite", "full", "heavy"], default="heavy")
    ap.add_argument("--detect-confidence", type=float, default=0.5)
    ap.add_argument("--smooth", type=float, default=0.5)
    ap.add_argument("--legs", choices=["auto", "on", "off"], default="auto")
    ap.add_argument("--mirror", action="store_true", help="左右を反転する")
    ap.add_argument("--no-move", action="store_true", help="立ち位置の移動を使わない")
    ap.add_argument("--no-face", action="store_true")
    ap.add_argument("--no-hands", action="store_true")
    args = ap.parse_args()

    status = Status(args.status)
    try:
        need = ["pose_" + args.pose_model] + ([] if args.no_face else ["face"]) + ([] if args.no_hands else ["hand"])
        if any(not (MODEL_DIR / MODELS[k][0]).exists() for k in need):
            status.put(force=True, stage="model", progress=0.0)
        cfg = SolverConfig()
        if args.settings_file:
            cfg.update(load_json(args.settings_file))
        cfg.use_face, cfg.use_hands, cfg.use_body = not args.no_face, not args.no_hands, True
        det = Detector(args.pose_model, max(0.1, min(0.95, args.detect_confidence)), cfg.use_face, cfg.use_hands)
        try:
            status.put(force=True, stage="detect", progress=0.0)
            frames, fps = detect_video(args.video, det, status)
        finally:
            det.close()
        if not any(f.pose_world is not None for f in frames):
            raise RuntimeError("動画の中に人が見つかりません")
        status.put(force=True, stage="solve", progress=0.9)
        m = solve_motion(frames, cfg, smooth=max(0.0, min(1.0, args.smooth)), legs=args.legs, mirror=args.mirror,
                         move=not args.no_move, progress=lambda p: status.put(stage="solve", progress=0.9 + 0.1 * p))
        m.info.update(fps=round(fps, 3), frames=len(frames), seconds=round(float(m.times[-1]), 2))
        write_motion(args.out, m)
        status.put(force=True, stage="done", progress=1.0, info=m.info)
        log(f"[video] 完了: {m.info}")
        return 0
    except Exception as e:  # アプリに理由を伝える
        log(f"[video] 失敗: {e!r}")
        status.put(force=True, stage="error", progress=0.0, error=str(e) or repr(e))
        return 1


if __name__ == "__main__":
    sys.exit(main())
