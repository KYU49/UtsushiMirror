#!/usr/bin/env bash
# 読み込み直後の状態を確かめる
WORK=$HOME/ummin; PORT=19300; export VRMVIEWER_WS_PORT=$PORT
unset DISPLAY WAYLAND_DISPLAY
cli() { "$WORK/vrmviewer-cli" --ws-url "ws://127.0.0.1:$PORT" "$@"; }
"$WORK/run_min.sh" >"$WORK/dbg.log" 2>&1 &
APP=$!
for i in $(seq 1 240); do cli status >/dev/null 2>&1 && break; sleep 0.5; done
cli rpc load_vrm "{\"path\":\"$WORK/bench.vrm\"}" | head -5
cli rpc get_state '{}' 2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print('model', d.get('model',{}).get('loaded', d.get('vrm_loaded')), 'cam', d.get('camera'))" 2>&1 | head -3
cli rpc import_settings "{\"path\":\"$1\"}" | head -8
sleep 1
cli rpc get_state '{}' 2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print('loaded', d.get('model_loaded'), d.get('model_path'), 'out', d.get('output_viewport'), 'tf', d.get('model_transform'))" 2>&1 | head -6
cli rpc capture_screenshot '{"path":"/tmp/dbg_shot.png"}' | head -4
cli rpc shutdown '{}' >/dev/null 2>&1; sleep 1; kill $APP 2>/dev/null
