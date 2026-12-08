extends SceneTree
## 背景動画の確認 (画面のある Godot で流す)。明るさが時間で 0 → 255 に上がる 2 秒の mp4 を作り、
## 「ループ」「最後のフレームで止める」「行って戻る」で背景の明るさの移り変わりを見る。
var _m: Node
var _bg
var _ok := true
var _src := ""
var _modes := ["loop", "hold", "pingpong"]
var _mi := -1
var _t0 := 0
var _samples: Array = []
var _phase := ""


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	var dir := OS.get_environment("TEMP").path_join("bgvideo_test")
	DirAccess.make_dir_recursive_absolute(dir)
	_src = dir.path_join("ramp.mp4")
	var out := []
	if OS.get_environment("BGV_RESTORE") != "1":
		OS.execute("ffmpeg", ["-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i",
		"nullsrc=s=320x240:d=2:r=30,geq=lum='N*255/59':cb=128:cr=128", "-c:v", "libx264", "-pix_fmt", "yuv420p", _src], out, true)
	_m = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(_m)


func _bright() -> float:
	var tex: Texture2D = _bg.main_bg_image_rect.texture
	if tex == null or not _bg.main_bg_image_rect.visible:
		return -1.0
	var img := tex.get_image()
	if img == null or img.is_empty():
		return -1.0
	return img.get_pixel(img.get_width() / 2, img.get_height() / 2).v * 255.0


func _next_mode() -> void:
	_mi += 1
	if _mi >= _modes.size():
		# 保存して、新しく読み込んだ設定に入っているか
		_m.save_config()
		var cfg: Dictionary = load("res://scripts/core/config_manager.gd").load_config().get("config", {})
		var b: Dictionary = cfg.get("background", {})
		_check("設定に保存される", str(b.get("mode")) == "video" and str(b.get("video_end")) == "pingpong" and str(b.get("video_path")) == _src)
		print("RESULT ", "OK" if _ok else "NG")
		quit(0 if _ok else 1)
		return
	_samples.clear()
	_phase = "convert"
	_t0 = Time.get_ticks_msec()
	_bg.apply_background({"mode": "video", "video_path": _src, "video_end": _modes[_mi]})
	print("mode ", _modes[_mi], " status=", _bg.video_status)


func _process(_d: float) -> bool:
	if _bg == null:
		if _m.get("bg_manager") == null:
			return false
		_bg = _m.bg_manager
		if OS.get_environment("BGV_RESTORE") == "1":
			# 前の回で保存した設定から起動した: 行って戻るで流れているか
			print("restore ", _bg.bg_mode, " ", _bg.bg_video_end, " [", _bg._video_playing_end, "] ", _bg.video_status, " ", _bg.bg_video_path)
			_check("起動時に戻る", _bg.bg_mode == "video" and _bg.bg_video_end == "pingpong" and _bg._video_playing_end == "pingpong" and _bg._video_player.is_playing())
			print("RESULT ", "OK" if _ok else "NG")
			quit(0 if _ok else 1)
			return false
		_next_mode()
		return false
	var mode: String = _modes[_mi]
	var now := Time.get_ticks_msec()
	if _phase == "convert":
		if now - _t0 > 60000:
			_check(mode + " 変換が終わる", false)
			_next_mode()
			return false
		if _bg.video_status == "" and _bg._video_playing_end == mode:
			_phase = "sample"
			_t0 = now
		return false
	_samples.append([(now - _t0) / 1000.0, _bright()])
	if now - _t0 < 6500:
		return false
	_judge(mode)
	_next_mode()
	return false


func _judge(mode: String) -> void:
	var line := ""
	for s in _samples:
		if int(s[0] * 10) % 3 == 0:
			line += "%.1f:%d " % [s[0], int(s[1])]
	print(mode, " ", line)
	var vals: Array = []
	for s in _samples:
		vals.append(float(s[1]))
	_check(mode + " 絵が出ている", vals.min() >= 0.0)
	var big_drops := 0
	var down_steps := 0
	for i in range(1, vals.size()):
		var dv: float = vals[i] - vals[i - 1]
		if dv < -120.0:
			big_drops += 1
		elif dv < -1.0:
			down_steps += 1
	var tail: Array = []
	for s in _samples:
		if s[0] > 3.0:
			tail.append(float(s[1]))
	match mode:
		"loop":
			_check("loop 明るい所から暗い所へ飛んで戻る (2 回以上)", big_drops >= 2)
		"hold":
			_check("hold 最後のフレームで止まる", tail.min() > 230.0 and tail.max() - tail.min() < 3.0)
			var shot := get_root().get_texture().get_image()
			var px := shot.get_pixel(12, shot.get_height() / 2)
			print("screen px ", px)
			_check("hold 画面の背景に最後の (白い) フレームが映る", px.v > 0.85)
		"pingpong":
			_check("pingpong 急に暗くならない", big_drops == 0)
			_check("pingpong だんだん暗くなる所がある", down_steps >= 10)
			_check("pingpong 明るい所と暗い所を往復する", vals.max() > 230.0 and tail.min() < 40.0)
