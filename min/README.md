# うつしみらーMin (UtsushiMirrorMin)

**うつしみらーの機能を絞った Linux 版 (機能制限版) です。** Windows 版と同じことはできません。GPU の無い VM の中で、MCP や CLI から操作して動画を書き出すために作りました。
画面での操作はできません(設定画面・右クリックメニュー・ショートカット・タスクトレイはありません)。

中身は本体と同じプロジェクト(`godot/`)を使っています。Min 用の起動画面は `godot/scenes/min_main.tscn`、書き出し設定は `Linux Min` です。

## 入っている機能・外した機能

| 本体のタブ | Min |
|---|---|
| モデル | 読み込み・位置・揺れ物・表情の拘束・一人称(同梱モデルは入っていません。自分の VRM を `load_vrm` で読みます) |
| トラッキング | なし |
| 表情・口パク | 全部(表情・視線・音声からのリップシンク・文からの口パク) |
| ポーズ・モーション | 全部 + **座る・立つの切り替え** |
| 小物 | なし |
| カメラ / ライト / 見た目・効果 | 全部 |
| 背景・ウィンドウ | 背景だけ(ウィンドウの透過・最前面などはなし) |
| 配信・録画 | 録画・スクリーンショット・時間割での書き出し(OBS 連携・仮想カメラはなし) |
| 連携・システム | WebSocket の命令(MCP / CLI)だけ。VMC・ショートカットはなし |

## VM の準備 (Ubuntu / Debian の例)

```sh
sudo apt install xvfb mesa-vulkan-drivers libvulkan1 libgl1 libegl1 \
  libxcursor1 libxinerama1 libxrandr2 libxi6 libfontconfig1 ffmpeg
```

- 描画は Mesa のソフトウェア描画(Vulkan は lavapipe)で行います。GPU は要りません。
- 録画には `ffmpeg` を使います(PATH にあるもの。`VRMVIEWER_FFMPEG` で場所を指定することもできます)。

## 起動

```sh
chmod +x UtsushiMirrorMin.x86_64 run_min.sh vrmviewer-cli vrmviewer-mcp
./run_min.sh &
./vrmviewer-cli status
```

- 画面(DISPLAY)が無ければ、`run_min.sh` が Xvfb の仮の画面の上で起動します。
- WebSocket は `127.0.0.1:19100` です(`VRMVIEWER_WS_PORT` で変更できます)。
- `UMMIN_RENDERER=compat ./run_min.sh` にすると OpenGL で描きます(少し軽くなりますが、明るさや影の見た目が変わります)。
- 設定(前回の状態)は `~/.local/share/UtsushiMirrorMin/` に保存されます。

## MCP

```json
{
  "mcpServers": {
    "utsushimirror-min": { "command": "/path/to/vrmviewer-mcp", "args": ["--min"] }
  }
}
```

`--min` を付けると、Min で使えない道具(ウィンドウ・OBS 連携・仮想カメラ・小物・同梱モデル)が一覧から外れます。

## 座る・立つ

```sh
./vrmviewer-cli rpc set_posture '{"posture":"sit"}'      # 座る → 座って待つ
./vrmviewer-cli rpc play_animation '{"name":"female_pose_peaceshy_01"}'   # 座ったままピース
./vrmviewer-cli rpc set_posture '{"posture":"stand"}'    # 立ち上がる
```

- 座っている間(と、座る・立ち上がる途中)は、腰と脚だけを座る動きにします。上半身・顔・手は `play_animation` のモーション、表情、リップシンク、`talk` のまま動きます。
- `instant: true` を付けると、途中の動きを使わずにすぐ切り替えます(動画の最初から座らせたいとき)。
- 座っている間は `walk` を受け付けません。
- 使う動きは `sit_down_clip` / `sit_idle_clip` / `stand_up_clip` で変えられます(既定は `Sitting_Enter` / `Sitting_Idle_Loop` / `Sitting_Exit`)。

## 動画の書き出し(時間割)

GPU の無い PC では、実時間の録画(`start_recording`)は描画が追いつかず、カクカクになります。**時間割での書き出し(`render_sequence`)を使ってください。** 1 コマずつ描くので、遅い PC でも動画は滑らかになり、口と音もずれません。

```sh
./vrmviewer-cli rpc load_vrm '{"path":"/path/to/model.vrm"}'   # 先にモデルを読む (起動時に ./run_min.sh model.vrm でも可)
./vrmviewer-cli render-sequence examples/seated_talk.json
```

`tracks` に書けるもの:

| 列 | 中身 |
|---|---|
| `animations` | `{time_sec, name, looping, speed, blend_sec}` |
| `posture` | `{time_sec, posture: "sit" / "stand", instant, speed}` |
| `talk` | `{time_sec, text, duration_sec, speed, intensity}`(文から口パク) |
| `lipsync` | `{time_sec, path, offset_sec, intensity, emotion}`(音声に口を合わせます。音は書き出した動画に重ねます) |
| `expressions` / `camera` / `bones` / `lookat` / `lighting` | キーフレーム(本体と同じ) |
| `commands` | `{time_sec, method, params}`: どの命令でも、その時刻に呼べます(`set_background`、`effects.set`、`apply_camera_preset`、`load_vrm` など) |

同じ時刻の命令は、書いた順に実行します。失敗した命令は、結果の `command_errors` に入ります。

### 書き出しの速さ

GPU が無いと、絵はすべて CPU で描きます。Min では、時間割に指定が無いとき、次の既定で書き出します(見た目の効果・影・揺れ物はそのままで、細かさとコマ数を落とします)。

| 項目 | 中身 | Min の既定 | 本体の既定 |
|---|---|---|---|
| `render_fps` | 違う絵を描くのは 1 秒に何コマか(残りは同じ絵を繰り返す。動画は `fps` のまま) | 15 | `fps` |
| `render_scale` | 描く大きさの倍率(0.25〜1)。小さく描いて `width` x `height` へ拡大する | 0.5 | 1 |
| `encoder_preset` | mp4 の圧縮の速さ(`ultrafast` / `superfast` / `veryfast` / `fast` など) | `veryfast` | `fast` |
| `crf` | mp4 の画質(小さいほどきれいで大きい) | 18 | 18 |

1.5 コア・8GB の VM(Ubuntu 24.04)での目安(1280x720、胸から上、画面効果あり):

| 指定 | 動画 1 秒あたりの時間 |
|---|---|
| 既定(15 コマ・0.5 倍・`veryfast`) | 約 1.0 秒(30 分の動画が約 30 分半。メモリは 2.5GB ほど、ファイルは約 300MB) |
| `"encoder_preset": "ultrafast"` を足す | 約 1.0 秒(動画のファイルは約 3.5 倍) |
| `"render_scale": 0.75` | 約 1.6 秒(細かいところがきれい) |
| `"render_fps": 30, "render_scale": 1` | 約 4 秒(本体と同じ) |

- 画面効果のうち、絵画(`kuwahara`)はとても重いので、急ぐときは `effects.set` で 0 にしてください。
- CPU の割り当てが絞られているとき(cgroup の `cpu.max`)、`run_min.sh` は描くスレッドの数をそれに合わせます。VM の外(ハイパーバイザー)で絞られているときは見えないので、`LP_NUM_THREADS=2 ./run_min.sh` のように入れると少し速くなります。
- 影の細かさなどは `set_render_perf` で変えられます(`shadow_atlas`: 512〜8192、`shadow_filter`: `hard` / `very_low` / `low` / `medium` / `high` / `ultra`、`shadow_split`: `pssm4` / `pssm2` / `ortho`、`spring_hz`: 揺れ物の計算の細かさ 30〜240)。Min の既定は `2048` / `very_low` / `pssm2` / `60` です。
- 結果の `timing` に、1 コマあたりの時間の内訳(`step` = 動きの計算、`render` = 描画、`read` / `push` = 受け渡し)が入ります。

## 主な命令(`vrmviewer-cli rpc <命令> '<JSON>'`)

- モデル: `load_vrm`, `set_model_transform`, `reset_model_transform`, `set_spring_bone`, `set_expr_block`, `set_first_person`
- 表情・口: `set_expressions`, `reset_expressions`, `set_lookat`, `set_lipsync_mode`, `lipsync`, `talk`, `set_lipsync_options`
- ポーズ・モーション: `play_animation`, `stop_animation`, `set_animation_params`, `load_vrma`, `list_animations`, `set_bones`, `reset_bones`, `apply_pose_preset`, `mirror_pose`, `set_idle_params`, `set_posture`, `walk`, `turn`
- カメラ・ライト・見た目: `set_camera`, `apply_camera_preset`, `camera_auto_frame`, `set_lighting`, `set_dynamic_lighting`, `effects.set`, `effects.get`, `apply_shader_preset`, `save_shader_preset`, `import_effects`, `export_effects`
- 背景・出力: `set_background`, `set_output_viewport`, `capture_screenshot`, `render_sequence`, `start_recording`, `stop_recording`, `set_capture_options`
- その他: `get_state`, `import_settings`, `export_settings`, `save_config`, `set_render_perf`, `shutdown`

## 試験の環境 (Windows の WSL)

`min/wsl/` に、Windows の WSL(Ubuntu 24.04)の上で、VM と同じくらいに CPU とメモリを絞って書き出しの速さを測るスクリプトがあります。

- `setup_ubuntu.sh`: 要るものを apt で入れる
- `bench.sh <書き出したフォルダ> <モデル.vrm> <設定.umset> <時間割.json> [CPU の割合 (既定 150)]`: 1.5 コア・8GB に絞って書き出し、かかった時間と CPU の使用時間を出す(`PERF_SEC` を入れると perf で記録する)
- `bench_many.sh <名前...>`: `v/v_<名前>.json` を順に測る(`BENCH_VRM` / `BENCH_UMSET` にモデルと設定を入れる)

## 作り方

- Windows から作る: `scripts/export_linux_min.ps1`(cargo-zigbuild と zig、Godot の Linux 用書き出しテンプレートが要ります)
- Linux の上で作る: `GODOT=/path/to/godot ./scripts/build_min_linux.sh`
