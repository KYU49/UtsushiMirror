"""同梱 VRM モデルを同期し、ライセンス文 (VRM-model_license.md) とサムネイルを毎回埋め込む。

元の VRM に VRMC_vrm.meta.thumbnailImage が埋め込まれている場合はそれを優先して
取り出し、未設定の場合のみ assets/samples/thumbnails/ の画像を使って埋め込む。

使い方:
    python scripts/prepare_bundled_models.py [--source-dir <path>]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SAMPLES_DIR = ROOT / "assets" / "samples"
THUMBS_DIR = SAMPLES_DIR / "thumbnails"
LICENSE_PATH = ROOT / "VRM-model_license.md"
MANIFEST_PATH = SAMPLES_DIR / "models.json"
DEFAULT_SOURCE_DIR = r"D:\GoogleDrive\Documents\svgCollections\自分の写真やマーク\自画像\vroid"
LICENSE_URL = "https://github.com/KYU49/UtsushiMirror/blob/main/VRM-model_license.md"
COPYRIGHT_INFO = "© KYU — Governed by UtsushiMirror Bundled VRM Model Terms of Use (VRM-model_license.md, embedded)"

GLB_MAGIC = 0x46546C67
GLB_VERSION = 2
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

MODELS = [
    {"id": "MikagamiEi", "folder": "MikagamiEi", "name": "美鏡エイ", "name_en": "Mikagami Ei", "thumb": "MikagamiEi.png"},
    {"id": "MikagamiSho", "folder": "MikagamiSho", "name": "美鏡ショウ", "name_en": "Mikagami Sho", "thumb": "MikagamiSho.png"},
    {"id": "UzukiMira", "folder": "卯月ミラ", "name": "卯月ミラ", "name_en": "Uzuki Mira", "thumb": "卯月ミラ.png"},
    {"id": "AsorGekki", "folder": "AsorGekki", "name": "麻生 月季", "name_en": "Asor Gekki", "thumb": "AsorGekki.png"},
]

APPEARANCE_KEYS = (
    "lighting",
    "effects",
    "dynamic_lighting",
    "spring_bone",
    "model_transform",
    "first_person",
)


def _pad4(data: bytes, pad_byte: bytes) -> bytes:
    rem = len(data) % 4
    return data if rem == 0 else data + pad_byte * (4 - rem)


def _basename(path_str: str) -> str:
    return path_str.replace("\\", "/").rsplit("/", 1)[-1]


def _resolve_expr_block_strength(src_cfg: dict, vrm_name: str) -> float | None:
    block_map = src_cfg.get("expr_block_by_model")
    if not isinstance(block_map, dict) or not block_map:
        block_map = src_cfg.get("mouth_block_by_model")
    if not isinstance(block_map, dict) or not block_map:
        return None
    for k, v in block_map.items():
        if _basename(str(k)) == vrm_name:
            return max(0.0, min(1.0, float(v)))
    last_vrm = _basename(str(src_cfg.get("last_vrm_path", "")))
    if last_vrm:
        for k, v in block_map.items():
            if _basename(str(k)) == last_vrm:
                return max(0.0, min(1.0, float(v)))
    if len(block_map) == 1:
        val = next(iter(block_map.values()))
        return max(0.0, min(1.0, float(val)))
    return None


def _sanitize_umset(src_cfg: dict, vrm_name: str) -> dict:
    out: dict = {
        "kind": "utsushimirror-settings",
        "version": int(src_cfg.get("version", 1)),
    }
    for key in APPEARANCE_KEYS:
        if key in src_cfg:
            out[key] = src_cfg[key]
    strength = _resolve_expr_block_strength(src_cfg, vrm_name)
    if strength is not None:
        out["expr_block_by_model"] = {vrm_name: strength}
    return out


def _read_glb(vrm_path: Path) -> tuple[dict, bytes]:
    raw = vrm_path.read_bytes()
    if len(raw) < 12:
        raise ValueError(f"GLB too small: {vrm_path}")
    magic, version, total_len = struct.unpack_from("<III", raw, 0)
    if magic != GLB_MAGIC or version != GLB_VERSION:
        raise ValueError(f"Invalid GLB header in {vrm_path}")
    end = min(total_len, len(raw))
    offset = 12
    gltf: dict | None = None
    bin_data = b""
    while offset + 8 <= end:
        chunk_len, chunk_type = struct.unpack_from("<II", raw, offset)
        offset += 8
        if offset + chunk_len > end:
            raise ValueError(f"GLB chunk exceeds file length in {vrm_path}")
        payload = raw[offset : offset + chunk_len]
        if chunk_type == CHUNK_JSON:
            gltf = json.loads(payload.decode("utf-8"))
        elif chunk_type == CHUNK_BIN:
            bin_data = payload
        offset += chunk_len
    if not isinstance(gltf, dict):
        raise ValueError(f"Missing JSON chunk in {vrm_path}")
    return gltf, bin_data


def _write_glb(vrm_path: Path, gltf: dict, bin_data: bytes) -> None:
    json_bytes = _pad4(json.dumps(gltf, ensure_ascii=False, separators=(",", ":")).encode("utf-8"), b" ")
    bin_bytes = _pad4(bin_data, b"\x00")
    total_len = 12 + 8 + len(json_bytes) + (8 + len(bin_bytes) if bin_bytes else 0)
    header = struct.pack("<III", GLB_MAGIC, GLB_VERSION, total_len)
    json_hdr = struct.pack("<II", len(json_bytes), CHUNK_JSON)
    parts = [header, json_hdr, json_bytes]
    if bin_bytes:
        parts.append(struct.pack("<II", len(bin_bytes), CHUNK_BIN))
        parts.append(bin_bytes)
    tmp_path = vrm_path.with_suffix(".vrm.tmp")
    tmp_path.write_bytes(b"".join(parts))
    os.replace(tmp_path, vrm_path)


def _extract_embedded_thumbnail(vrm_path: Path) -> tuple[bytes, str] | None:
    gltf, bin_raw = _read_glb(vrm_path)
    vrm = gltf.get("extensions", {}).get("VRMC_vrm", {})
    meta = vrm.get("meta", {})
    thumb_idx = meta.get("thumbnailImage")
    images = gltf.get("images", [])
    buffer_views = gltf.get("bufferViews", [])
    if not isinstance(thumb_idx, int) or not (0 <= thumb_idx < len(images)):
        return None
    img_entry = images[thumb_idx]
    if not isinstance(img_entry, dict):
        return None
    bv_idx = img_entry.get("bufferView")
    if not isinstance(bv_idx, int) or not (0 <= bv_idx < len(buffer_views)):
        return None
    bv = buffer_views[bv_idx]
    bv_off = int(bv.get("byteOffset", 0))
    bv_len = int(bv.get("byteLength", 0))
    if bv_len <= 0 or bv_off + bv_len > len(bin_raw):
        return None
    data = bin_raw[bv_off : bv_off + bv_len]
    mime = str(img_entry.get("mimeType", "")).lower()
    if mime not in ("image/png", "image/jpeg"):
        mime = "image/jpeg" if data[:2] == b"\xff\xd8" else "image/png"
    return data, mime


def _embed_license_and_thumbnail(
    vrm_path: Path,
    license_text: str,
    license_sha: str,
    thumb_bytes: bytes,
    thumb_sha: str,
    thumb_mime: str = "image/png",
) -> None:
    gltf, bin_raw = _read_glb(vrm_path)
    extensions = gltf.get("extensions")
    if not isinstance(extensions, dict) or not isinstance(extensions.get("VRMC_vrm"), dict):
        raise ValueError(f"Missing VRMC_vrm extension in {vrm_path}")
    vrm = extensions["VRMC_vrm"]
    meta = vrm.get("meta")
    if not isinstance(meta, dict):
        raise ValueError(f"Missing VRMC_vrm.meta in {vrm_path}")

    meta["otherLicenseUrl"] = LICENSE_URL
    meta["copyrightInformation"] = COPYRIGHT_INFO
    meta_extras = meta.get("extras")
    if not isinstance(meta_extras, dict):
        meta_extras = {}
        meta["extras"] = meta_extras
    meta_extras["licenseFile"] = "VRM-model_license.md"
    meta_extras["licenseSha256"] = license_sha
    meta_extras["licenseText"] = license_text
    meta_extras["thumbnailSha256"] = thumb_sha

    root_extras = gltf.get("extras")
    if not isinstance(root_extras, dict):
        root_extras = {}
        gltf["extras"] = root_extras
    root_extras["utsushiMirrorVrmLicense"] = {
        "licenseFile": "VRM-model_license.md",
        "licenseSha256": license_sha,
        "licenseText": license_text,
    }

    images = gltf.setdefault("images", [])
    buffer_views = gltf.setdefault("bufferViews", [])
    buffers = gltf.setdefault("buffers", [{"byteLength": len(bin_raw)}])

    thumb_idx = meta.get("thumbnailImage")
    already_embedded = False
    reusable_bv_idx: int | None = None

    if isinstance(thumb_idx, int) and 0 <= thumb_idx < len(images):
        img_entry = images[thumb_idx]
        if isinstance(img_entry, dict) and isinstance(img_entry.get("bufferView"), int):
            bv_idx = img_entry["bufferView"]
            if 0 <= bv_idx < len(buffer_views):
                bv = buffer_views[bv_idx]
                bv_off = int(bv.get("byteOffset", 0))
                bv_len = int(bv.get("byteLength", 0))
                existing_bytes = bin_raw[bv_off : bv_off + bv_len]
                if hashlib.sha256(existing_bytes).hexdigest() == thumb_sha:
                    already_embedded = True
                    img_entry.pop("uri", None)
                    img_entry["mimeType"] = thumb_mime
                    img_entry.setdefault("name", "thumbnail")
                else:
                    bv_padded_end = ((bv_off + bv_len + 3) // 4) * 4
                    at_tail = bv_off + bv_len <= len(bin_raw) <= bv_padded_end
                    overlap = any(
                        i != bv_idx and (int(obv.get("byteOffset", 0)) + int(obv.get("byteLength", 0))) > bv_off
                        for i, obv in enumerate(buffer_views)
                    )
                    if at_tail and not overlap:
                        reusable_bv_idx = bv_idx

    bin_buf = bytearray(bin_raw)
    if not already_embedded:
        if reusable_bv_idx is not None:
            bv = buffer_views[reusable_bv_idx]
            bv_off = int(bv.get("byteOffset", 0))
            bin_buf = bytearray(bin_buf[:bv_off])
            if len(bin_buf) % 4 != 0:
                bin_buf.extend(b"\x00" * (4 - len(bin_buf) % 4))
            new_off = len(bin_buf)
            bin_buf.extend(thumb_bytes)
            if len(bin_buf) % 4 != 0:
                bin_buf.extend(b"\x00" * (4 - len(bin_buf) % 4))
            bv["buffer"] = 0
            bv["byteOffset"] = new_off
            bv["byteLength"] = len(thumb_bytes)
            bv_idx_final = reusable_bv_idx
        else:
            if len(bin_buf) % 4 != 0:
                bin_buf.extend(b"\x00" * (4 - len(bin_buf) % 4))
            new_off = len(bin_buf)
            bin_buf.extend(thumb_bytes)
            if len(bin_buf) % 4 != 0:
                bin_buf.extend(b"\x00" * (4 - len(bin_buf) % 4))
            bv_idx_final = len(buffer_views)
            buffer_views.append({"buffer": 0, "byteOffset": new_off, "byteLength": len(thumb_bytes)})

        if isinstance(thumb_idx, int) and 0 <= thumb_idx < len(images) and isinstance(images[thumb_idx], dict):
            images[thumb_idx].pop("uri", None)
            images[thumb_idx]["bufferView"] = bv_idx_final
            images[thumb_idx]["mimeType"] = thumb_mime
            images[thumb_idx]["name"] = "thumbnail"
            img_idx_final = thumb_idx
        else:
            img_idx_final = len(images)
            images.append({"bufferView": bv_idx_final, "mimeType": thumb_mime, "name": "thumbnail"})
        meta["thumbnailImage"] = img_idx_final

    buffers[0]["byteLength"] = len(bin_buf)
    _write_glb(vrm_path, gltf, bytes(bin_buf))

    # Post-write verification
    ver_gltf, ver_bin = _read_glb(vrm_path)
    ver_meta = ver_gltf["extensions"]["VRMC_vrm"]["meta"]
    if ver_meta.get("extras", {}).get("licenseText") != license_text:
        raise RuntimeError(f"Post-write verification failed for licenseText in {vrm_path}")
    t_idx = ver_meta.get("thumbnailImage")
    t_bv = ver_gltf["bufferViews"][ver_gltf["images"][t_idx]["bufferView"]]
    t_bytes = ver_bin[int(t_bv.get("byteOffset", 0)) : int(t_bv.get("byteOffset", 0)) + int(t_bv["byteLength"])]
    if hashlib.sha256(t_bytes).hexdigest() != thumb_sha:
        raise RuntimeError(f"Post-write verification failed for thumbnailImage in {vrm_path}")


def _single_direct_file(folder: Path, suffix: str) -> Path | None:
    files = sorted([p for p in folder.iterdir() if p.is_file() and p.suffix.lower() == suffix], key=lambda p: p.name)
    return files[0] if files else None


def prepare(source_dir: Path | None) -> list[dict]:
    if not LICENSE_PATH.is_file():
        raise FileNotFoundError(f"Missing license file: {LICENSE_PATH}")
    license_text = LICENSE_PATH.read_text(encoding="utf-8")
    license_sha = hashlib.sha256(license_text.encode("utf-8")).hexdigest()

    manifest: list[dict] = []
    for entry in MODELS:
        folder = entry["folder"]
        dst_dir = SAMPLES_DIR / folder
        dst_dir.mkdir(parents=True, exist_ok=True)
        src_dir = (source_dir / folder) if source_dir is not None else None
        src_vrm: Path | None = None

        if src_dir is not None and src_dir.is_dir():
            src_vrm = _single_direct_file(src_dir, ".vrm")
            if src_vrm is None:
                raise FileNotFoundError(f"No .vrm file found in {src_dir}")
            for old in dst_dir.iterdir():
                if old.is_file() and old.suffix.lower() == ".vrm" and old.name != src_vrm.name:
                    old.unlink()
            dst_vrm = dst_dir / src_vrm.name
            shutil.copy2(src_vrm, dst_vrm)

            src_umset = _single_direct_file(src_dir, ".umset")
            if src_umset is not None:
                for old in dst_dir.iterdir():
                    if old.is_file() and old.suffix.lower() == ".umset" and old.name != src_umset.name:
                        old.unlink()
                dst_umset = dst_dir / src_umset.name
                src_cfg = json.loads(src_umset.read_text(encoding="utf-8"))
                sanitized = _sanitize_umset(src_cfg, src_vrm.name)
                dst_umset.write_text(json.dumps(sanitized, ensure_ascii=False, indent="\t") + "\n", encoding="utf-8")
            else:
                dst_umset = _single_direct_file(dst_dir, ".umset")
        else:
            dst_vrm = _single_direct_file(dst_dir, ".vrm")
            if dst_vrm is None:
                raise FileNotFoundError(f"No .vrm file found in {dst_dir} (and source dir unavailable: {src_dir})")
            dst_umset = _single_direct_file(dst_dir, ".umset")

        # Prefer embedded thumbnail from the source VRM (or existing destination VRM when offline),
        # falling back to assets/samples/thumbnails/<thumb> if none is embedded.
        probe_vrm = src_vrm if src_vrm is not None else dst_vrm
        embedded_thumb = _extract_embedded_thumbnail(probe_vrm)
        if embedded_thumb is not None:
            thumb_bytes, thumb_mime = embedded_thumb
            thumb_ext = ".jpg" if thumb_mime == "image/jpeg" else ".png"
            thumb_origin = "embedded-vrm"
        else:
            thumb_src = THUMBS_DIR / entry["thumb"]
            if not thumb_src.is_file():
                raise FileNotFoundError(f"Missing thumbnail source: {thumb_src}")
            thumb_bytes = thumb_src.read_bytes()
            thumb_mime = "image/png"
            thumb_ext = ".png"
            thumb_origin = "fallback-png"

        thumb_name = f"thumbnail{thumb_ext}"
        for old_thumb_name in ("thumbnail.png", "thumbnail.jpg"):
            if old_thumb_name != thumb_name:
                old_thumb = dst_dir / old_thumb_name
                if old_thumb.is_file():
                    old_thumb.unlink()
        (dst_dir / thumb_name).write_bytes(thumb_bytes)

        thumb_sha = hashlib.sha256(thumb_bytes).hexdigest()
        _embed_license_and_thumbnail(dst_vrm, license_text, license_sha, thumb_bytes, thumb_sha, thumb_mime)

        umset_rel = f"{folder}/{dst_umset.name}" if dst_umset is not None and dst_umset.is_file() else ""
        manifest.append({
            "id": entry["id"],
            "folder": folder,
            "name": entry["name"],
            "name_en": entry["name_en"],
            "vrm": f"{folder}/{dst_vrm.name}",
            "umset": umset_rel,
            "thumbnail": f"{folder}/{thumb_name}",
        })
        print(f"[prepare_bundled_models] {entry['id']}: {dst_vrm.name} (license + {thumb_origin} thumb verified)")

    MANIFEST_PATH.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync bundled VRM models and embed license + thumbnails.")
    parser.add_argument("--source-dir", default=os.environ.get("UTSUSHIMIRROR_MODEL_SOURCE_DIR", DEFAULT_SOURCE_DIR))
    args = parser.parse_args()
    src = Path(args.source_dir) if args.source_dir else None
    prepare(src)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
