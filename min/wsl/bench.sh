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

# WSL の起動直後は systemd がまだ準備中で、枠を作れない。終わるまで待つ
for i in $(seq 1 60); do
  systemctl is-system-running 2>/dev/null | grep -qE "running|degraded" && break
  sleep 1
done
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
# 書き出しの間に使った CPU の時間 (絞った枠の cgroup 全体。ffmpeg と Xvfb も入る)
CG="/sys/fs/cgroup$(cut -d: -f3 /proc/$APP/cgroup 2>/dev/null)"
cpu_us() { awk '/^usage_usec/ {print $2}' "$CG/cpu.stat" 2>/dev/null || echo 0; }
C0=$(cpu_us)
rm -f /tmp/ummin_stop
python3 "$(dirname "$0")/cpu_sampler.py" "$CG" /tmp/ummin_stop > /tmp/ummin_cpu.txt &
SAMP=$!
# PERF_SEC を入れると、その秒数だけ perf で本体を記録する (~/ummin/perf.data)
if [[ -n "${PERF_SEC:-}" ]]; then
  PERF=$(ls /usr/lib/linux-tools/*/perf 2>/dev/null | head -1)
  GPID=$(pgrep -x UtsushiMirrorMi | head -1)
  ( sleep 1; "$PERF" record -q -F 499 -g -p "$GPID" -o "$WORK/perf.data" -- sleep "$PERF_SEC" >/dev/null 2>&1 ) &
fi
START=$(date +%s.%N)
cli render-sequence "$SEQ"
END=$(date +%s.%N)
C1=$(cpu_us)
touch /tmp/ummin_stop; wait $SAMP; cat /tmp/ummin_cpu.txt
echo "BENCH_WALL_SEC=$(python3 -c "print(round($END-$START,2))")"
echo "BENCH_CPU_SEC=$(python3 -c "print(round(($C1-$C0)/1e6,2))")"
# 枠の中で一番多く使ったメモリ (MB)
[[ -r "$CG/memory.peak" ]] && echo "BENCH_MEM_PEAK_MB=$(( $(cat "$CG/memory.peak") / 1048576 ))"
cli rpc shutdown '{}' >/dev/null 2>&1
sleep 1
kill "$APP" 2>/dev/null
wait "$APP" 2>/dev/null
grep -iE "error|vulkan|opengl|renderer|device" "$WORK/app.log" | head -15
