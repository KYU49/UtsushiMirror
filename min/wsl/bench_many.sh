#!/usr/bin/env bash
# 試験の時間割をまとめて測る: bash bench_many.sh <名前...>
#   v/v_<名前>.json を順に書き出し、時間の内訳を 1 行ずつ出す。
#   BENCH_VRM / BENCH_UMSET: 使うモデルと設定ファイル (必須)
#   GRAB_DIR: 指定すると、各回の 7.2 秒目のコマを g_<名前>.png として書き出す
#   UMMIN_RENDERER もそのまま起動スクリプトへ渡る
D=$(cd "$(dirname "$0")" && pwd)
OUT=${BENCH_APP:-$D/../../out-min}
: "${BENCH_VRM:?BENCH_VRM にモデルの場所を入れてください}"
for n in "$@"; do
  out=$(bash "$D/bench.sh" "$OUT" "$BENCH_VRM" "${BENCH_UMSET:-}" "$D/v/v_$n.json" 150 2>&1)
  [[ -n "${GRAB_DIR:-}" ]] && bash "$D/grab.sh" "$n" 7.2
  echo "== $n renderer=${UMMIN_RENDERER:-vulkan}: $(echo "$out" | grep -E "render_ms|step_ms|push_ms|vrm_spring|eng_|BENCH_|CPU_BY" | tr '\n' ' ')"
done
