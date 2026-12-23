extends RefCounted

const ConfigManagerScript := preload("res://scripts/core/config_manager.gd")
const BundledModelsScript := preload("res://scripts/core/bundled_models.gd")
const UiTheme := preload("res://scripts/ui/ui_theme.gd")
const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const ModelInfoWindow := preload("res://scripts/ui/model_info_window.gd")
const I18n := preload("res://scripts/core/i18n.gd")

var _win
var _lbl_path: Label
var _model_path := ""
var _sep_meta: HSeparator
var _lbl_meta: Label
var _info_win: Window
var _chk_first_person: CheckBox
var _mb_box: VBoxContainer
var _sl_expr_block: HSlider
var _recent_box: VBoxContainer
var _last_recent_key: String = "__init__"
var _bundled_box: HBoxContainer
var _bundled_buttons: Array[Dictionary] = []

var _sl_pos_x: HSlider
var _sl_pos_y: HSlider
var _sl_pos_z: HSlider
var _sl_rot_y: HSlider
var _sl_scale: HSlider

var _chk_sb_en: CheckBox
var _opt_sb_preset: OptionButton
var _sl_sb_grav: HSlider
var _sl_sb_stiff: HSlider
var _sl_sb_drag: HSlider
var _sl_sb_inertia: HSlider
var _sl_sb_tip: HSlider
var _sl_sb_turb: HSlider
var _chk_sb_floor: CheckBox
var _sl_wind_x: HSlider
var _sl_wind_y: HSlider
var _sl_wind_z: HSlider


func build(win, vb: VBoxContainer) -> void:
	_win = win
	var is_sync: Callable = win.is_syncing_fn()

	# ---- VRM モデル
	var c_mod: Dictionary = UiWidgets.card(vb, "VRM モデル")
	var row_act := HBoxContainer.new()
	row_act.add_theme_constant_override("separation", 8)
	c_mod["body"].add_child(row_act)

	var b_open := Button.new()
	b_open.text = I18n.t("VRM を開く...")
	b_open.theme_type_variation = "AccentButton"
	b_open.pressed.connect(func():
		if _win.controller != null:
			_win.controller.open_vrm_file_dialog()
	)
	row_act.add_child(b_open)

	var b_unload := Button.new()
	b_unload.text = I18n.t("モデルを外す")
	b_unload.theme_type_variation = "DangerButton"
	b_unload.pressed.connect(func():
		if _win.controller == null or _win.controller.current_vrm == null:
			return
		_win.confirm(
			I18n.t("モデルを外す"),
			I18n.t("現在表示中の VRM モデルを外しますか？\n（いつでも右クリックやこの画面から読み直せます）"),
			I18n.t("モデルを外す"),
			func():
				if _win.controller != null:
					_win.controller.unload_vrm()
		)
	)
	row_act.add_child(b_unload)

	_lbl_path = Label.new()
	_lbl_path.theme_type_variation = "DimLabel"
	_lbl_path.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_path.text = I18n.t("未読み込み — メインウィンドウに .vrm ファイルをドラッグ＆ドロップできます")
	c_mod["body"].add_child(_lbl_path)
	UiWidgets.path_link(_lbl_path, func(): return _model_path)

	_sep_meta = HSeparator.new()
	_sep_meta.visible = false
	c_mod["body"].add_child(_sep_meta)

	_lbl_meta = Label.new()
	_lbl_meta.theme_type_variation = "MutedLabel"
	_lbl_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c_mod["body"].add_child(_lbl_meta)
	UiWidgets.click_link(_lbl_meta, func() -> bool: return _model_path != "", open_model_info)

	_chk_first_person = UiWidgets.check(c_mod["body"], "一人称メッシュ表示 (頭パーツ非表示)", false, func(on: bool):
		if _win.controller != null:
			_win.controller.set_first_person_mode(on),
		is_sync
	)

	# override が block の表情 (まばたき・視線・口を止める) があるモデルだけ出す
	_mb_box = VBoxContainer.new()
	_mb_box.add_theme_constant_override("separation", 4)
	_mb_box.visible = false
	c_mod["body"].add_child(_mb_box)
	_sl_expr_block = UiWidgets.slider(_mb_box, "表情のブロックの強さ", 0.0, 1.0, 0.05, 1.0, func(v: float):
		if _win.controller != null:
			_win.controller.set_expr_block_strength(v),
		is_sync
	)

	# ---- 同梱モデル
	var c_bnd: Dictionary = UiWidgets.card(vb, "同梱モデル")
	_bundled_box = HBoxContainer.new()
	_bundled_box.add_theme_constant_override("separation", 8)
	c_bnd["body"].add_child(_bundled_box)
	_build_bundled_buttons()

	# ---- 最近使った VRM
	var c_rec: Dictionary = UiWidgets.card(vb, "最近使った VRM")
	_recent_box = VBoxContainer.new()
	_recent_box.add_theme_constant_override("separation", 4)
	c_rec["body"].add_child(_recent_box)

	# ---- 配置・スケール
	var c_xf: Dictionary = UiWidgets.card(vb, "配置・スケール (モデルルート)")
	var apply_xf := func(_v: float):
		if _win.controller != null:
			_win.controller.set_model_transform({
				"position": [_sl_pos_x.value, _sl_pos_y.value, _sl_pos_z.value],
				"rotation_y_deg": _sl_rot_y.value,
				"scale": _sl_scale.value,
			})
	_sl_pos_x = UiWidgets.slider(c_xf["body"], "X 位置 (m)", -3.0, 3.0, 0.01, 0.0, apply_xf, is_sync)
	_sl_pos_y = UiWidgets.slider(c_xf["body"], "Y 位置 (m)", -2.0, 2.0, 0.01, 0.0, apply_xf, is_sync)
	_sl_pos_z = UiWidgets.slider(c_xf["body"], "Z 位置 (m)", -3.0, 3.0, 0.01, 0.0, apply_xf, is_sync)
	_sl_rot_y = UiWidgets.slider(c_xf["body"], "Y 回転 (°)", -180.0, 180.0, 1.0, 0.0, apply_xf, is_sync)
	_sl_scale = UiWidgets.slider(c_xf["body"], "スケール", 0.1, 3.0, 0.01, 1.0, apply_xf, is_sync)

	var b_reset_xf := Button.new()
	b_reset_xf.text = I18n.t("配置をリセット")
	b_reset_xf.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b_reset_xf.pressed.connect(func():
		if _win.controller != null:
			_win.controller.reset_model_transform()
	)
	c_xf["body"].add_child(b_reset_xf)

	# ---- 揺れもの・風
	var c_sb: Dictionary = UiWidgets.card(vb, "揺れもの (SpringBone) と風")
	var apply_sb := func():
		if _win.controller != null:
			_win.controller.set_spring_bone_params({
				"enabled": _chk_sb_en.button_pressed,
				"gravity_scale": _sl_sb_grav.value,
				"stiffness_scale": _sl_sb_stiff.value,
				"drag_scale": _sl_sb_drag.value,
				"inertia_scale": _sl_sb_inertia.value,
				"tip_flexibility": _sl_sb_tip.value,
				"wind_turbulence": _sl_sb_turb.value,
				"floor_collision": _chk_sb_floor.button_pressed,
				"wind": [_sl_wind_x.value, _sl_wind_y.value, _sl_wind_z.value],
			})
	_chk_sb_en = UiWidgets.check(c_sb["body"], "SpringBone 有効", true, func(_on: bool): apply_sb.call(), is_sync)
	_opt_sb_preset = UiWidgets.option_row(
		c_sb["body"],
		"質感プリセット",
		[
			["default", "標準 (モデル設定)"],
			["silky", "さらさら・自然"],
			["heavy", "しっとり・重め"],
			["fluffy", "ふわふわ・軽め"],
			["custom", "カスタム"],
		],
		func(meta_v: Variant):
			if _win.controller != null and str(meta_v) != "custom":
				_win.controller.set_spring_bone_params({"preset": str(meta_v)}),
		is_sync
	)
	_sl_sb_grav = UiWidgets.slider(c_sb["body"], "重力の倍率", 0.0, 3.0, 0.05, 1.0, func(_v: float): apply_sb.call(), is_sync)
	_sl_sb_stiff = UiWidgets.slider(c_sb["body"], "硬さ・張り具合", 0.0, 3.0, 0.05, 1.0, func(_v: float): apply_sb.call(), is_sync)
	_sl_sb_drag = UiWidgets.slider(c_sb["body"], "空気抵抗・収まり", 0.05, 2.5, 0.05, 1.0, func(_v: float): apply_sb.call(), is_sync)
	_sl_sb_inertia = UiWidgets.slider(c_sb["body"], "動きへの追従・慣性", 0.3, 2.5, 0.05, 1.0, func(_v: float): apply_sb.call(), is_sync)
	_sl_sb_tip = UiWidgets.slider(c_sb["body"], "毛先のしなり", 0.0, 1.0, 0.05, 0.0, func(_v: float): apply_sb.call(), is_sync)
	_chk_sb_floor = UiWidgets.check(c_sb["body"], "床との当たり判定", true, func(_on: bool): apply_sb.call(), is_sync)
	_sl_wind_x = UiWidgets.slider(c_sb["body"], "風 X (横 m/s)", -5.0, 5.0, 0.1, 0.0, func(_v: float): apply_sb.call(), is_sync)
	_sl_wind_y = UiWidgets.slider(c_sb["body"], "風 Y (上下 m/s)", -5.0, 5.0, 0.1, 0.0, func(_v: float): apply_sb.call(), is_sync)
	_sl_wind_z = UiWidgets.slider(c_sb["body"], "風 Z (前後 m/s)", -5.0, 5.0, 0.1, 0.0, func(_v: float): apply_sb.call(), is_sync)
	_sl_sb_turb = UiWidgets.slider(c_sb["body"], "風のゆらぎ", 0.0, 1.0, 0.05, 0.35, func(_v: float): apply_sb.call(), is_sync)

	var b_calm := Button.new()
	b_calm.text = I18n.t("風を止める")
	b_calm.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b_calm.pressed.connect(func():
		if _win.controller != null:
			_win.controller.set_spring_bone_params({"wind": [0.0, 0.0, 0.0]})
	)
	c_sb["body"].add_child(b_calm)


## 読み込み中のモデルの情報ウィンドウを開く
func open_model_info() -> void:
	if _model_path == "":
		return
	if _info_win == null:
		_info_win = ModelInfoWindow.new()
		_win.add_child(_info_win)
		_win.visibility_changed.connect(_hide_info_with_settings)
	if not _fill_model_info():
		return
	if DisplayServer.get_name() == "headless":
		return
	# 小さい画面でも、枠ごと画面に収める
	var area := DisplayServer.screen_get_usable_rect(_win.current_screen).size
	_info_win.popup_centered(Vector2i(820, 800).min(area - Vector2i(40, 80)))


func _fill_model_info() -> bool:
	var r: Dictionary = _info_win.show_model(_model_path)
	if not r.get("ok", false):
		_info_win.hide()
		_win.show_snackbar(I18n.t("モデルの情報を読めません: ") + str(r.get("error", "")))
		return false
	return true


## 開いている間にモデルを替えたら中身も替え、外したら閉じる
func _follow_model() -> void:
	if not is_instance_valid(_info_win) or not _info_win.visible or _info_win.shown_path == _model_path:
		return
	if _model_path == "":
		_info_win.hide()
	else:
		_fill_model_info()


func _hide_info_with_settings() -> void:
	if is_instance_valid(_info_win) and not _win.visible:
		_info_win.hide()


func _build_bundled_buttons() -> void:
	if _bundled_box == null:
		return
	for ch in _bundled_box.get_children():
		ch.queue_free()
	_bundled_buttons.clear()
	for entry in BundledModelsScript.list_bundled_models():
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(92, 140)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.08, 0.095, 0.13, 1.0)
		sb.border_color = Color(0.24, 0.28, 0.36, 1.0)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(8)
		sb.set_content_margin_all(5)
		btn.add_theme_stylebox_override("normal", sb)
		var sb_hov := sb.duplicate() as StyleBoxFlat
		sb_hov.border_color = Color("#c8252e")
		sb_hov.set_border_width_all(2)
		btn.add_theme_stylebox_override("hover", sb_hov)
		btn.add_theme_stylebox_override("pressed", sb_hov)
		btn.add_theme_stylebox_override("focus", sb_hov)

		var vb := VBoxContainer.new()
		vb.set_anchors_preset(Control.PRESET_FULL_RECT)
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_theme_constant_override("separation", 4)
		btn.add_child(vb)

		var tr := TextureRect.new()
		tr.custom_minimum_size = Vector2(78, 106)
		tr.size_flags_vertical = Control.SIZE_EXPAND_FILL
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.texture = BundledModelsScript.load_thumbnail_texture(entry)
		vb.add_child(tr)

		var lbl := Label.new()
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var dname: String = BundledModelsScript.display_name(entry)
		lbl.text = dname
		vb.add_child(lbl)

		btn.tooltip_text = I18n.t("同梱モデルを読み込む: %s") % dname
		var vp := str(entry.get("vrm_path", ""))
		btn.pressed.connect(func():
			if _win.controller != null:
				_win.controller.load_bundled_vrm(vp)
		)
		_bundled_box.add_child(btn)
		_bundled_buttons.append({"button": btn, "label": lbl, "entry": entry})


func sync(st: Dictionary) -> void:
	var loaded := bool(st.get("model_loaded", false))
	var mpath := str(st.get("model_path", ""))
	var mname := str(st.get("model_name", ""))
	_model_path = mpath if loaded else ""
	UiWidgets.refresh_path_link(_lbl_path)
	if loaded:
		_lbl_path.text = (mname + "  —  " if mname != "" else "") + mpath
		var meta_parts := PackedStringArray()
		if _win.controller != null and _win.controller.current_vrm != null:
			var vrm = _win.controller.current_vrm
			meta_parts.append("VRM " + str(vrm.vrm_version))
			if vrm.first_person != null:
				var meta: Dictionary = vrm.first_person.meta
				var auth = meta.get("authors", [])
				if typeof(auth) == TYPE_ARRAY and not auth.is_empty():
					meta_parts.append(I18n.t("作者: ") + ", ".join(auth.map(func(x): return str(x))))
				elif typeof(auth) == TYPE_STRING and str(auth) != "":
					meta_parts.append(I18n.t("作者: ") + str(auth))
				if str(meta.get("version", "")) != "":
					meta_parts.append("Ver: " + str(meta["version"]))
		meta_parts.append(I18n.t("詳しい情報を見る") + " ›")
		_lbl_meta.text = " / ".join(meta_parts)
	else:
		_lbl_path.text = I18n.t("未読み込み — メインウィンドウに .vrm ファイルをドラッグ＆ドロップできます")
		_lbl_meta.text = I18n.t("同梱モデルのサムネイルや「VRM を開く...」からも読み込めます。")

	_sep_meta.visible = _model_path != ""
	UiWidgets.refresh_click_link(_lbl_meta)
	# 替えるときも一度「外した」状態を通るので、読み込みが終わってから見る
	_follow_model.call_deferred()

	for item in _bundled_buttons:
		var lbl: Label = item["label"]
		var btn: Button = item["button"]
		var entry: Dictionary = item["entry"]
		var dname: String = BundledModelsScript.display_name(entry)
		lbl.text = dname
		btn.tooltip_text = I18n.t("同梱モデルを読み込む: %s") % dname

	_chk_first_person.button_pressed = bool(st.get("first_person", false))

	var mb: Dictionary = st.get("expr_block", {})
	var mb_names: Array = mb.get("names", [])
	_mb_box.visible = loaded and not mb_names.is_empty()
	if _mb_box.visible:
		_sl_expr_block.value = float(mb.get("strength", 1.0))

	var rec: Array = st.get("recent_vrm_paths", [])
	var rkey := JSON.stringify(rec)
	if rkey != _last_recent_key:
		_last_recent_key = rkey
		for c in _recent_box.get_children():
			c.queue_free()
		if rec.is_empty():
			UiWidgets.note(_recent_box, "履歴はまだありません。")
		else:
			for p_raw in rec:
				var rp := str(p_raw)
				var b := Button.new()
				b.text = rp.get_file()
				b.tooltip_text = rp
				b.alignment = HORIZONTAL_ALIGNMENT_LEFT
				b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				b.pressed.connect(func():
					if _win.controller != null:
						_win.controller.load_vrm(rp)
				)
				_recent_box.add_child(b)

	var xf: Dictionary = st.get("model_transform", {})
	var pos: Array = xf.get("position", [0.0, 0.0, 0.0])
	if pos.size() >= 3:
		_sl_pos_x.value = float(pos[0])
		_sl_pos_y.value = float(pos[1])
		_sl_pos_z.value = float(pos[2])
	_sl_rot_y.value = float(xf.get("rotation_y_deg", 0.0))
	_sl_scale.value = float(xf.get("scale", 1.0))

	var sb: Dictionary = st.get("spring_bone", {})
	_chk_sb_en.button_pressed = bool(sb.get("enabled", true))
	UiWidgets.select_option_by_meta(_opt_sb_preset, str(sb.get("preset", "default")))
	_sl_sb_grav.value = float(sb.get("gravity_scale", 1.0))
	_sl_sb_stiff.value = float(sb.get("stiffness_scale", 1.0))
	_sl_sb_drag.value = float(sb.get("drag_scale", 1.0))
	_sl_sb_inertia.value = float(sb.get("inertia_scale", 1.0))
	_sl_sb_tip.value = float(sb.get("tip_flexibility", 0.0))
	_sl_sb_turb.value = float(sb.get("wind_turbulence", 0.35))
	_chk_sb_floor.button_pressed = bool(sb.get("floor_collision", true))
	var w: Array = sb.get("wind", [0.0, 0.0, 0.0])
	if w.size() >= 3:
		_sl_wind_x.value = float(w[0])
		_sl_wind_y.value = float(w[1])
		_sl_wind_z.value = float(w[2])
