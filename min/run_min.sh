#!/usr/bin/env bash
# うつしみらーMin (UtsushiMirrorMin) を起動する。GPU の無い Linux (VM など) 向け。
#
#   ./run_min.sh [モデル.vrm | 設定.umset]
#
# 画面 (DISPLAY) が無ければ Xvfb の仮の画面の上で動かす。描画は Mesa のソフトウェア描画
# (Vulkan は lavapipe) を使う。操作は WebSocket (既定 127.0.0.1:19100) へ、
# 同じフォルダの vrmviewer-cli か vrmviewer-mcp --min から行う。
#
# 環境変数:
#   VRMVIEWER_WS_PORT   WebSocket の番号 (既定 19100)
#   UMMIN_RENDERER      vulkan (既定。見た目は本体と同じ) / compat (OpenGL。少し軽いが、明るさや影の見た目が変わる)
#   LP_NUM_THREADS      CPU で描くときのスレッドの数。既定は、CPU の割り当て (cgroup の cpu.max) が
#                       あればその数 (1.5 コアなら 2)、無ければ CPU の数。VM の外で絞られているときは手で入れる
#   UMMIN_SCREEN        Xvfb の画面の大きさ (既定 1280x720x24)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$HERE/UtsushiMirrorMin.x86_64"

if [[ ! -x "$BIN" ]]; then
  echo "UtsushiMirrorMin.x86_64 が見つかりません: $BIN" >&2
  exit 1
fi

ARGS=()
case "${UMMIN_RENDERER:-vulkan}" in
  compat|opengl|gl)
    ARGS+=(--rendering-method gl_compatibility --rendering-driver opengl3)
    export LIBGL_ALWAYS_SOFTWARE=1
    ;;
  *)
    ARGS+=(--rendering-driver vulkan)
    # GPU が無いときは Mesa の lavapipe (CPU で描く Vulkan) を選ぶ
    if [[ -z "${VK_ICD_FILENAMES:-}" && -z "${VK_DRIVER_FILES:-}" ]]; then
      for icd in /usr/share/vulkan/icd.d/lvp_icd.x86_64.json /usr/share/vulkan/icd.d/lvp_icd.json; do
        if [[ -f "$icd" ]]; then
          export VK_DRIVER_FILES="$icd"
          export VK_ICD_FILENAMES="$icd"
          break
        fi
      done
    fi
    ;;
esac

# CPU の割り当てが絞られているとき (cgroup の cpu.max)、描くスレッドを割り当てに合わせて減らす。
# 割り当てより多いと、スレッドの切り替えと待ちで遅くなる
if [[ -z "${LP_NUM_THREADS:-}" && -r /proc/self/cgroup ]]; then
  cg="$(awk -F: '$1 == "0" {print $3}' /proc/self/cgroup 2>/dev/null || true)"
  best=""
  while [[ -n "$cg" ]]; do
    if [[ -r "/sys/fs/cgroup$cg/cpu.max" ]]; then
      read -r quota period < "/sys/fs/cgroup$cg/cpu.max" || true
      if [[ "${quota:-max}" != "max" && "${period:-0}" -gt 0 ]]; then
        n=$(( (quota + period - 1) / period ))
        if [[ -z "$best" || "$n" -lt "$best" ]]; then best="$n"; fi
      fi
    fi
    [[ "$cg" == "/" ]] && break
    cg="$(dirname "$cg")"
  done
  if [[ -n "$best" ]]; then
    export LP_NUM_THREADS="$(( best < 1 ? 1 : best ))"
  fi
fi

# 音の出る機器が無くても止まらないように
ARGS+=(--audio-driver Dummy)

if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
  if ! command -v xvfb-run >/dev/null 2>&1; then
    echo "画面がありません。xvfb を入れてください (例: sudo apt install xvfb)" >&2
    exit 1
  fi
  exec xvfb-run -a -s "-screen 0 ${UMMIN_SCREEN:-1280x720x24}" "$BIN" "${ARGS[@]}" "$@"
fi
exec "$BIN" "${ARGS[@]}" "$@"
