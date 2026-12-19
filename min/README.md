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

「時間割」は、`render_sequence` に渡す JSON のことです(`vrmviewer-cli render-sequence 〇〇.json`、または MCP の `vrm_render_sequence`)。一番上の階層に動画全体の指定(長さ・大きさ・速さ)を書き、`tracks` に「何秒に何をするか」を書きます。例は `examples/seated_talk.json` です。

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
| `expressions` / `camera` / `bones` / `lookat` / `lighting` | キーフレーム(本体と同じ)。`easing` は、そのキーフレームへ向かう動きの緩急: `linear`(等速)/ `ease_in` / `ease_out` / `ease_in_out` / `smooth`(出だしと止まり際がとてもゆっくり)/ `step`。`bones`(首をかしげるなど)は、書かなければ `smooth` になります。ほかは `linear` です。首をかしげる動きは 1 秒ほどかけると自然です |
| `commands` | `{time_sec, method, params}`: どの命令でも、その時刻に呼べます(`set_background`、`effects.set`、`apply_camera_preset`、`load_vrm` など) |

同じ時刻の命令は、書いた順に実行します。失敗した命令は、結果の `command_errors` に入ります。

一番上の階層に書けるもの:

| 項目 | 中身 | 既定 |
|---|---|---|
| `output_path` | 書き出す動画の場所 | (必須) |
| `duration_sec` | 動画の長さ(秒) | (必須) |
| `fps` / `width` / `height` | 動画のコマ数と大きさ | 60 / 1920 / 1080 |
| `format` / `transparent` | `mp4` か `webm_alpha`(背景の透過) | `mp4` / false |
| `audio_path` / `lipsync_audio` | 重ねる音 / `lipsync` の音を重ねるか | なし / true |
| `reset_before_start` | 始める前に表情と骨を戻す | false |
| `render_fps` / `render_scale` / `encoder_preset` / `crf` | 速さと画質(下の「書き出しの速さ」) | |
| `cast_shadows` | 落ち影(髪が顔に落とす影など)を描くか | false |
| `body_cache` | 重ねる方式(下の「重ねる方式」)を使うか | false |

### 書き出しの速さ

GPU が無いと、絵はすべて CPU で描きます。Min では、時間割に指定が無いとき、次の既定で書き出します。YouTube などに出せる画質(1920x1080・1 秒 30 コマ・輪郭をなめらかにする処理あり)にし、落ち影だけを省きます。

| 項目 | 中身 | Min の既定 | 本体の既定 |
|---|---|---|---|
| `render_fps` | 違う絵を描くのは 1 秒に何コマか(残りは同じ絵を繰り返す。動画は `fps` のまま) | `fps`(多くても 30) | `fps` |
| `render_scale` | 描く大きさの倍率(0.25〜1)。下げると輪郭が粗くなるので、動画を出すときは 1 のままにする | 1 | 1 |
| `encoder_preset` | mp4 の圧縮の速さ(`ultrafast` / `superfast` / `veryfast` / `fast` など) | `veryfast` | `fast` |
| `crf` | mp4 の画質(小さいほどきれいで大きい) | 18 | 18 |
| `cast_shadows` | 落ち影を描くか。false のときは、光を簡単に計算する軽い描き方になる(体の向きによる陰はそのまま) | false | (本体では使わない) |

1.5 コア・8GB の VM(Ubuntu 24.04)での目安(1920x1080・30 コマ、胸から上、画面効果あり)。5 分の動画で測り、30 分は計算で出しています:

| 指定 | かかる時間 |
|---|---|
| 既定(毎コマ描く) | 動画 1 秒あたり約 7.5 秒(30 分の動画が約 3 時間 45 分。計算値)。長い動画には `body_cache` を使ってください |
| `"body_cache": true`(2 回目から) | 動画 1 秒あたり約 0.56 秒(30 分の動画が約 17 分)+ 首をかしげるなどの動き 1 回(6 秒ほど)につき約 42 秒 |
| `"body_cache": true`(初めてのポーズ) | 上の時間に、ポーズ 1 つにつき約 8 分を足す |

- 5 分の動画(首をかしげる動きが 5 回)の実測は、初めてが 883 秒、2 回目が 378 秒です。メモリの最大は、初めてが約 6GB、2 回目が約 3.4GB です。
- 画面効果のうち、絵画(`kuwahara`)はとても重いので、急ぐときは `effects.set` で 0 にしてください。
- CPU の割り当てが絞られているとき(cgroup の `cpu.max`)、`run_min.sh` は描くスレッドの数をそれに合わせます。VM の外(ハイパーバイザー)で絞られているときは見えないので、`LP_NUM_THREADS=2 ./run_min.sh` のように入れると少し速くなります。
- 影の細かさなどは `set_render_perf` で変えられます(`shadow_atlas`: 512〜8192、`shadow_filter`: `hard` / `very_low` / `low` / `medium` / `high` / `ultra`、`shadow_split`: `pssm4` / `pssm2` / `ortho`、`spring_hz`: 揺れ物の計算の細かさ 30〜240)。Min の既定は `2048` / `very_low` / `pssm2` / `60` です。
- 結果の `timing` に、1 コマあたりの時間の内訳(`step` = 動きの計算、`render` = 描画、`read` / `push` = 受け渡し)と、使った描き方(`render_mode`: `lite` = 軽い描き方 / `standard`)が入ります。
- 輪郭をなめらかにする処理は `set_render_perf` の `antialias`(`none` / `fxaa` / `smaa` / `msaa2` / `msaa2smaa` / `msaa4`)で変えられます。Min の既定は `msaa4` です。
- 落ち影は `set_render_perf` の `cast_shadows` でも切り替えられます(時間割の外で、スクリーンショットなどを撮るとき)。動く照明(`set_dynamic_lighting`)を使っている間は、落ち影の指定にかかわらず普通の描き方になります。

### 重ねる方式 (`body_cache`)

`"body_cache": true` と書いたときだけ使います。体の絵を 1 周分だけ描いて覚え、あとは口(あ・い・う・え・お)とまばたきだけを重ねます。

- 「状態」で見分けます。モデル・設定・モーション・ポーズ(骨の角度・座る / 立つ)・表情(口と目以外)・視線・カメラ・光が同じなら同じ状態です。時刻は関係ないので、首をかしげる・笑うなどを好きな時刻に何度入れても、同じポーズに戻れば覚えた絵を使います。
- 覚える長さ: ループするモーションは、その 1 回分を 15 秒くらいになるまで繰り返した長さ。止めたポーズ(骨の角度で決めたポーズ、終わりで止まったモーション、モーションなし)は 15 秒。待機の小さな揺れも、その長さでちょうど 1 周するようにそろえるので、つなぎ目は飛びません。
- 最初のコマのポーズは、書き出す前に空回しして揺れ物を落ち着かせ、すぐに覚え始めます。途中で初めて出てきた状態は、5 秒続いてから 1 周分を覚えます。5 秒より短い状態(首をかしげて数秒で戻る、など)は、毎回普通に描きます。元のポーズに戻ったら、髪が落ち着くまで 1 秒ほど普通に描き、0.3 秒かけて覚えた絵へ移ります。
- 覚えた絵は `~/.local/share/UtsushiMirrorMin/body_cache` に保存し、次の書き出しでも使います(1920x1080 で 1 つの状態につき 1.5GB ほど。合わせて 8GB を超えたら、長く使っていないものから消します)。同じモデル・同じ設定・同じ大きさなら、2 回目からは前描きが要りません。モデルはファイルの中身で見分けるので、写したり場所を変えたりしても同じモデルです。
- 普通に描く区間: ループしないモーションの途中、モーションのつなぎ、座る・立つの途中、キーフレームで何かが動いている間、`commands` の命令(`talk` / `lipsync` 以外)の直後。
- 体の動きは、覚えた 1 周分の繰り返しになります(揺れ物や待機の小さな揺れも同じ動きの繰り返しです)。
- 口は形ごとに「閉じる・半開き・全開」の 3 つの絵の間を、まばたきは「開く・半分・閉じる」の 3 つの絵を切り替えます。
- 動く照明(`set_dynamic_lighting`)を使っている間は使えません。
- 結果の `timing.body_cache` に、重ねたコマ(`frames_composed`)・覚えたコマ(`frames_built`)・普通に描いたコマ(`frames_drawn`)・ディスクから読んだ状態の数(`loaded_from_disk`)が入ります。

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
