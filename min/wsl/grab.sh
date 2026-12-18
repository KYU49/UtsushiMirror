#!/usr/bin/env bash
# 直前の書き出しから 1 コマ取り出す: grab.sh <名前> <秒>  (GRAB_DIR へ g_<名前>.png)
ffmpeg -loglevel error -y -ss "$2" -i "$HOME/ummin/bench_out.mp4" -frames:v 1 "${GRAB_DIR:-.}/g_$1.png"
