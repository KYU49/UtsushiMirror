extends RefCounted
## 「トラッキング」ページの、動画から動きを取り込むカードと、動きを記録して .vrma にするカード

const UiTheme := preload("res://scripts/ui/ui_theme.gd")
const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const I18n := preload("res://scripts/core/i18n.gd")
const VIDEO_FILTER := "*.mp4,*.webm,*.mov,*.mkv,*.avi,*.m4v,*.wmv ; 動画"

var _win
var video_btn: Button
var video_stop_btn: Button  # 取り込んだ動きの再生を止める (再生中だけ出す)
var video_bar: ProgressBar
var video_lbl: Label
var video_path_lbl: Label
var rec_btn: Button
var rec_lbl: Label
var rec_path_lbl: Label
var _dlg: FileDialog
var _checks := {}
var _opts := {}
var _smooth: HSlider


func build(win, vb: VBoxContainer) -> void:
	_win = win
	var is_sync: Callable = win.is_syncing_fn()
	var apply_set := func(d: Dictionary):
		if _win.controller != null:
			_win.controller.apply_tracking_settings(d)

	# ---- 動画から
	var v: VBoxContainer = UiWidgets.card(vb, "動画から動きを取り込む (実写)")["body"]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	v.add_child(row)
	video_btn = Button.new()
	video_btn.theme_type_variation = "AccentButton"
	video_btn.pressed.connect(_on_video_pressed)
	row.add_child(video_btn)
	video_stop_btn = Button.new()
	video_stop_btn.text = I18n.t("■ 停止")
	video_stop_btn.visible = false
	video_stop_btn.pressed.connect(func():
		if _win.controller != null:
			_win.controller.stop_animation_internal()
		update_live()
	)
	row.add_child(video_stop_btn)
	video_bar = ProgressBar.new()
	video_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	video_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	video_bar.max_value = 1.0
	video_bar.step = 0.001
	row.add_child(video_bar)
	video_lbl = UiWidgets.note(v, "")
	video_path_lbl = _path_label(v, func() -> String: return _win.controller.video_motion_path if _win.controller != null else "")
	_opts["video_model"] = UiWidgets.option_row(v, "体の検出の精度", [
		["heavy", "高精度 (初回にモデルをダウンロード)"],
		["full", "標準 (速い)"],
	], func(x: String): apply_set.call({"video_model": x}), is_sync)
	_opts["video_legs"] = UiWidgets.option_row(v, "脚の動き", [
		["auto", "自動 (映っていれば使う)"],
		["on", "使う"],
		["off", "使わない"],
	], func(x: String): apply_set.call({"video_legs": x}), is_sync)
	_smooth = UiWidgets.slider(v, "動きのなめらかさ", 0.0, 1.0, 0.05, 0.5, func(x: float): apply_set.call({"video_smooth": x}), is_sync)
	_checks["video_move"] = UiWidgets.check(v, "立ち位置の移動も取り込む", true, func(on: bool): apply_set.call({"video_move": on}), is_sync)
	_checks["video_mirror"] = UiWidgets.check(v, "左右を反転して取り込む", false, func(on: bool): apply_set.call({"video_mirror": on}), is_sync)

	_dlg = UiWidgets.file_dialog(_win, FileDialog.FILE_MODE_OPEN_FILE, PackedStringArray([I18n.t(VIDEO_FILTER)]), func(p: String):
		var r: Dictionary = _win.controller.start_video_motion(p)
		if not r.get("ok", false):
			_win.show_snackbar(str(r.get("error", "")))
		update_live()
	)

	# ---- 記録
	var c: VBoxContainer = UiWidgets.card(vb, "動きを記録して VRMA にする")["body"]
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 12)
	c.add_child(row2)
	rec_btn = Button.new()
	rec_btn.pressed.connect(func():
		if _win.controller == null:
			return
		var r: Dictionary = _win.controller.toggle_motion_record()
		if not r.get("ok", false):
			_win.show_snackbar(str(r.get("error", "")))
		update_live()
	)
	row2.add_child(rec_btn)
	rec_lbl = Label.new()
	rec_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row2.add_child(rec_lbl)
	rec_path_lbl = _path_label(c, func() -> String: return _win.controller.motion_record_path if _win.controller != null else "")
	_opts["rec_delay"] = UiWidgets.option_row(c, "始めるまでの待ち", [
		["0", "すぐ"], ["3", "3 秒"], ["5", "5 秒"], ["10", "10 秒"],
	], func(x: String): apply_set.call({"rec_delay": int(x)}), is_sync)
	_opts["rec_length"] = UiWidgets.option_row(c, "記録する長さ", [
		["0", "停止を押すまで"], ["3", "3 秒"], ["5", "5 秒"], ["10", "10 秒"], ["30", "30 秒"], ["60", "60 秒"],
	], func(x: String): apply_set.call({"rec_length": int(x)}), is_sync)
	update_live()


func _path_label(parent: VBoxContainer, path_fn: Callable) -> Label:
	var l := Label.new()
	l.theme_type_variation = "MutedLabel"
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	parent.add_child(l)
	UiWidgets.path_link(l, path_fn)
	return l


func _on_video_pressed() -> void:
	if _win.controller == null:
		return
	if _win.controller.video_motion.is_busy():
		_win.controller.video_motion.cancel()
		update_live()
	else:
		_dlg.popup_centered(Vector2i(760, 520))


func _is_video_motion_playing() -> bool:
	var p := str(_win.controller.video_motion_path)
	var pl = _win.controller.vrma_player
	return p != "" and pl != null and pl.playing and pl.current_name == p.get_file().get_basename()


static func _clock(sec: float) -> String:
	var s := int(maxf(0.0, sec))
	return "%d:%02d" % [s / 60, s % 60]


func update_live() -> void:
	if video_btn == null:
		return
	var vm = _win.controller.video_motion if _win.controller != null else null
	var busy: bool = vm != null and vm.is_busy()
	video_btn.text = I18n.t("中止" if busy else "動画を選ぶ...")
	video_btn.theme_type_variation = "DangerButton" if busy else "AccentButton"
	video_btn.disabled = vm == null or (not busy and not _win.controller.tracking.is_installed())
	video_bar.visible = busy
	video_stop_btn.visible = not busy and vm != null and _is_video_motion_playing()
	var msg := ""
	var warn := false
	if busy:
		video_bar.value = vm.progress
		match str(vm.stage):
			"model":
				msg = I18n.t("検出用のモデルをダウンロードしています")
			"detect":
				msg = I18n.t("動画を調べています: ") + vm.source.get_file()
				var left: float = vm.remaining_sec()
				if left >= 0.0:
					msg += I18n.tf("  (残り約 %s)", [_clock(left)])
			"solve":
				msg = I18n.t("動きにまとめています")
			_:
				msg = I18n.t("準備しています")
	elif vm != null and vm.error_text != "":
		msg = vm.error_text
		warn = true
	video_lbl.text = msg
	video_lbl.visible = msg != ""
	if warn:
		video_lbl.add_theme_color_override("font_color", UiTheme.STATUS_WARN)
	else:
		video_lbl.remove_theme_color_override("font_color")
	_show_path(video_path_lbl, "" if busy or _win.controller == null else str(_win.controller.video_motion_path))

	var rec = _win.controller.motion_recorder if _win.controller != null else null
	var on: bool = rec != null and rec.is_active()
	rec_btn.text = I18n.t("停止して保存" if on else "記録開始")
	rec_btn.theme_type_variation = "DangerButton" if on else "AccentButton"
	rec_btn.disabled = rec == null or (not on and _win.controller.current_vrm == null)
	if on and rec.state == "waiting":
		rec_lbl.text = I18n.tf("あと %d 秒で始まります", [ceili(rec.wait_left)])
	elif on:
		rec_lbl.text = I18n.t("● 記録中  ") + _clock(rec.elapsed) + (" / " + _clock(rec.length) if rec.length > 0.0 else "")
	else:
		rec_lbl.text = ""
	_show_path(rec_path_lbl, "" if on or _win.controller == null else str(_win.controller.motion_record_path))


func _show_path(lbl: Label, p: String) -> void:
	lbl.visible = p != ""
	var t := I18n.t("保存しました: ") + p.get_file()
	if lbl.visible and lbl.text != t:
		lbl.text = t
		UiWidgets.refresh_path_link(lbl)


func sync(s: Dictionary) -> void:
	for k in _checks:
		if s.has(k):
			(_checks[k] as CheckBox).button_pressed = bool(s[k])
	for k in _opts:
		if s.has(k):
			UiWidgets.select_option_by_meta(_opts[k], str(s[k]))
	if s.has("video_smooth"):
		_smooth.value = float(s["video_smooth"])
	update_live()
