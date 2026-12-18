#!/usr/bin/env bash
# うつしみらーMin (UtsushiMirrorMin) を Linux の上で作る (Windows から作るときは scripts/export_linux_min.ps1)。
#   GODOT=/path/to/Godot_v4.7.2-stable_mono_linux.x86_64 ./scripts/build_min_linux.sh [書き出し先 (既定 out-min)]
# 要るもの: Rust (cargo)、Godot 4.7.2 と Linux 用の書き出しテンプレート。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/out-min}"
GODOT="${GODOT:-$(command -v godot4 || command -v godot || true)}"
[[ -n "$GODOT" ]] || { echo "Godot が見つかりません。GODOT=... で指定してください" >&2; exit 1; }
cd "$ROOT"

echo "[1/5] cargo build --release"
cargo build --release -p vrm-gdext -p vrm-cli -p vrm-mcp

echo "[2/5] libvrm_gdext.so を godot/bin へ"
mkdir -p godot/bin
cp target/release/libvrm_gdext.so godot/bin/libvrm_gdext.so

echo "[3/5] Godot --import"
"$GODOT" --path godot --headless --import

echo "[4/5] 書き出し (Linux Min)"
mkdir -p "$OUT"
find "$OUT" -mindepth 1 -maxdepth 1 ! -name recordings ! -name screenshots -exec rm -rf {} +
"$GODOT" --path godot --headless --export-release "Linux Min" "$OUT/UtsushiMirrorMin.x86_64"

echo "[5/5] 道具と素材を写す"
cp target/release/vrmviewer-cli target/release/vrmviewer-mcp "$OUT/"
cp min/run_min.sh min/README.md "$OUT/"
cp -r min/examples "$OUT/"
mkdir -p "$OUT/assets/animations" "$OUT/assets/licenses" "$OUT/assets/samples"
cp -r assets/animations/. "$OUT/assets/animations/"
cp -r assets/licenses/. "$OUT/assets/licenses/"
cp assets/samples/models.json "$OUT/assets/samples/" 2>/dev/null || true
for d in MikagamiEi MikagamiSho 卯月ミラ AsorGekki; do
  [[ -d "assets/samples/$d" ]] && cp -r "assets/samples/$d" "$OUT/assets/samples/"
done
cp LICENSE VRM-model_license.md "$OUT/"
chmod +x "$OUT/UtsushiMirrorMin.x86_64" "$OUT/run_min.sh" "$OUT/vrmviewer-cli" "$OUT/vrmviewer-mcp"
echo "できました: $OUT"
