#!/usr/bin/env bash
# うつしみらーMin の書き出しの速さを測る (試験用の WSL / Linux)。
#   bash bench.sh <書き出したフォルダ> <モデル.vrm> <設定.umset|""> <時間割.json> [CPU の割合 (既定 150 = 1.5 コア)]
# CPU とメモリを VM と同じくらいに絞る (systemd の scope。無ければ taskset で 2 コア)。
set -uo pipefail
SRC="$1"; VRM="$2"; UMSET="$3"; SEQ="$4"; QUOTA="${5:-150}"
WORK="$HOME/ummin"
PORT="${VRMVIEWER_WS_PORT:-19300}"
export VRMVIEWER_WS_PORT="$PORT"

# 9P (/mnt/d) は遅いので、Linux 側へ写して動かす
mkdir -p "$WORK"
cp -ru "$SRC"/. "$WORK"/
chmod +x "$WORK"/UtsushiMirrorMin.x86_64 "$WORK"/run_min.sh "$WORK"/vrmviewer-cli "$WORK"/vrmviewer-mcp
cp -u "$VRM" "$WORK/bench.vrm"

# WSLg の画面や GPU を使わない (VM と同じく Xvfb + CPU 描画にする)
unset DISPLAY WAYLAND_DISPLAY
export LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
export LD_LIBRARY_PATH="$(echo "$LD_LIBRARY_PATH" | tr ':' '\n' | grep -v '^/usr/lib/wsl' | paste -sd:)"

LIMIT=()
if command -v systemd-run >/dev/null && systemctl is-system-running 2>/dev/null | grep -qE "running|degraded"; then
  LIMIT=(systemd-run --scope --quiet -p CPUQuota="${QUOTA}%" -p MemoryMax=8G -p AllowedCPUs=0-3)
else
  LIMIT=(taskset -c 0,1)
fi

rm -f "$WORK/app.log"
"${LIMIT[@]}" "$WORK/run_min.sh" >"$WORK/app.log" 2>&1 &
APP=$!
cli() { "$WORK/vrmviewer-cli" --ws-url "ws://127.0.0.1:$PORT" "$@"; }
for i in $(seq 1 240); do
  if cli status >/dev/null 2>&1; then break; fi
  sleep 0.5
done
# モデルを読むとカメラが合わせ直されるので、設定はモデルの後に読む
cli rpc load_vrm "{\"path\":\"$WORK/bench.vrm\"}" >/dev/null || echo "load_vrm failed"
if [[ -n "$UMSET" ]]; then
  cli rpc import_settings "{\"path\":\"$UMSET\"}" >/dev/null || echo "import_settings failed"
fi
sleep 2
START=$(date +%s.%N)
cli render-sequence "$SEQ"
END=$(date +%s.%N)
echo "BENCH_WALL_SEC=$(echo "$END - $START" | bc 2>/dev/null || python3 -c "print($END-$START)")"
cli rpc shutdown '{}' >/dev/null 2>&1
sleep 1
kill "$APP" 2>/dev/null
wait "$APP" 2>/dev/null
grep -iE "error|vulkan|opengl|renderer|device" "$WORK/app.log" | head -15
