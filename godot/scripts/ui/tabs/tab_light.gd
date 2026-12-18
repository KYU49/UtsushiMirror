extends RefCounted

const LightDirectionPadScript := preload("res://scripts/ui/light_direction_pad.gd")
const UiTheme := preload("res://scripts/ui/ui_theme.gd")
const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const I18n := preload("res://scripts/core/i18n.gd")

var _win
var _pad: Control
var _dir_lbl: Label
var _chk_gizmo: CheckBox

var _sl_az: HSlider
var _sl_el: HSlider
var _sl_key_e: HSlider
var _cp_key: ColorPickerButton
var _sl_fill_e: HSlider
var _cp_fill: ColorPickerButton
var _sl_rim_e: HSlider
var _cp_rim: ColorPickerButton
var _sl_amb_e: HSlider
var _cp_amb: ColorPickerButton

var _chk_sh_en: CheckBox
var _sl_sh_opac: HSlider
var _sl_sh_soft: HSlider
var _sl_sh_blur: HSlider
var _opt_sh_qual: OptionButton
var _sl_sh_dist: HSlider
var _sl_sh_bias: HSlider
var _sl_sh_nbias: HSlider

var _opt_dyn: OptionButton
var _dyn_desc: Label
var _sl_dyn_int: HSlider
var _sl_dyn_speed: HSlider
var _sl_dyn_bpm: HSlider
var _dyn_ids: Array = []
var _dyn_filled := false


func build(win, vb: VBoxContainer) -> void:
	_win = win
	var is_sync: Callable = win.is_syncing_fn()

	# ---- プリセット
	var c_pre: Dictionary = UiWidgets.card(vb, "ライティングプリセット")
	var pg := GridContainer.new()
	pg.columns = 3
	pg.add_theme_constant_override("h_separation", 8)
	pg.add_theme_constant_override("v_separation", 8)
	c_pre["body"].add_child(pg)

	var presets := [
		["studio", "スタジオ"],
		["daylight", "昼光"],
		["sunset", "夕焼け"],
		["dramatic", "ドラマチック"],
		["flat_toon", "フラットトゥーン"],
	]
	for item in presets:
		var pid: String = item[0]
		var plabel: String = item[1]
		var b := Button.new()
		b.text = I18n.t(plabel)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func():
			if _win.controller != null:
				_win.controller.lighting_rig.apply_preset(pid)
		)
		pg.add_child(b)

	# ---- ライト方向パッド
	var c_pad: Dictionary = UiWidgets.card(vb, "ライト方向・プレビュー (ドラッグで直感操作)")
	var pad_center := HBoxContainer.new()
	pad_center.alignment = BoxContainer.ALIGNMENT_CENTER
	c_pad["body"].add_child(pad_center)

	_pad = LightDirectionPadScript.new()
	_pad.custom_minimum_size = Vector2(210, 210)
	_pad.direction_changed.connect(func(az: float, el: float):
		if not _win.is_syncing and _win.controller != null:
			_win.controller.lighting_rig.apply_params({"key_azimuth_deg": az, "key_elevation_deg": el})
	)
	pad_center.add_child(_pad)

	_dir_lbl = Label.new()
	_dir_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_dir_lbl.add_theme_color_override("font_color", UiTheme.VALUE_TEXT)
	_dir_lbl.add_theme_font_size_override("font_size", 13)
	c_pad["body"].add_child(_dir_lbl)

	var qg := GridContainer.new()
	qg.columns = 4
	qg.add_theme_constant_override("h_separation", 6)
	qg.add_theme_constant_override("v_separation", 6)
	c_pad["body"].add_child(qg)

	var quick_dirs := [
		["正面", 0.0, 20.0],
		["右前 45°", 45.0, 28.0],
		["左前 45°", -45.0, 28.0],
		["真上", 0.0, 80.0],
		["右真横", 90.0, 15.0],
		["左真横", -90.0, 15.0],
		["後ろ (逆光)", 180.0, 22.0],
		["下から", 0.0, -30.0],
	]
	for item in quick_dirs:
		var qlabel: String = item[0]
		var az: float = item[1]
		var el: float = item[2]
		var qb := Button.new()
		qb.text = I18n.t(qlabel)
		qb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		qb.pressed.connect(func():
			if _win.controller != null:
				_win.controller.lighting_rig.apply_params({"key_azimuth_deg": az, "key_elevation_deg": el})
		)
		qg.add_child(qb)

	_chk_gizmo = UiWidgets.check(c_pad["body"], "3D ライト方向矢印を表示 (撮影・OBSには写りません)", false, func(on: bool):
		if _win.controller != null:
			_win.controller.lighting_rig.apply_params({"show_gizmo": on}),
		is_sync
	)

	# ---- 動くライティング (YAML)
	var c_dyn: Dictionary = UiWidgets.card(vb, "動くライティング", true, false)
	_opt_dyn = UiWidgets.option_row(c_dyn["body"], "動き", [["", "なし"]], func(id):
		_dyn_apply({"preset": str(id)}), is_sync)
	_dyn_desc = UiWidgets.note(c_dyn["body"], "")
	_sl_dyn_int = UiWidgets.slider(c_dyn["body"], "明るさ", 0.0, 2.0, 0.05, 1.0, func(v: float):
		_dyn_apply({"intensity": v}), is_sync)
	_sl_dyn_speed = UiWidgets.slider(c_dyn["body"], "速さ", 0.0, 3.0, 0.05, 1.0, func(v: float):
		_dyn_apply({"speed": v}), is_sync)
	_sl_dyn_bpm = UiWidgets.slider(c_dyn["body"], "テンポ (BPM)", 40.0, 240.0, 1.0, 120.0, func(v: float):
		_dyn_apply({"bpm": v}), is_sync)
	var dyn_row := HBoxContainer.new()
	dyn_row.add_theme_constant_override("separation", 8)
	c_dyn["body"].add_child(dyn_row)
	var b_dyn_dir := Button.new()
	b_dyn_dir.text = I18n.t("フォルダを開く")
	b_dyn_dir.pressed.connect(func():
		if _win.controller != null:
			_win.controller.open_presets_folder("lighting"))
	dyn_row.add_child(b_dyn_dir)
	var b_dyn_copy := Button.new()
	b_dyn_copy.text = I18n.t("複製して編集")
	b_dyn_copy.tooltip_text = I18n.t("選んでいる動きの YAML を自分のフォルダへ写して開きます。保存すると自動で読み込み直します")
	b_dyn_copy.pressed.connect(_dyn_copy)
	dyn_row.add_child(b_dyn_copy)
	var b_dyn_rel := Button.new()
	b_dyn_rel.text = I18n.t("読み込み直す")
	b_dyn_rel.pressed.connect(func():
		if _win.controller == null:
			return
		_fill_dyn_options()
		_win.controller.dynamic_lighting.reload()
		_win.show_snackbar(I18n.tf("動くライティングを読み込み直しました (%d 件)", [_dyn_ids.size() - 1])))
	dyn_row.add_child(b_dyn_rel)
	UiWidgets.note(c_dyn["body"], "ライトの並び・色・動きを YAML で書いたものです。フォルダに .yaml を置くと、ここに並びます。止めると元のライトに戻ります。")
	_fill_dyn_options()

	# ---- ライト詳細
	var c_det: Dictionary = UiWidgets.card(vb, "ライト詳細 (Key / Fill / Rim / 環境光)", true, false)
	var pair: Array
	_sl_az = UiWidgets.slider(c_det["body"], "Key 方位角", -180.0, 180.0, 1.0, 35.0, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"key_azimuth_deg": v}), is_sync)
	_sl_el = UiWidgets.slider(c_det["body"], "Key 仰角", -60.0, 85.0, 1.0, 30.0, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"key_elevation_deg": v}), is_sync)
	pair = _color_pair(c_det["body"])
	_cp_key = UiWidgets.color_row(pair[0], "Key 色", Color("#fff8f0"), func(col: Color):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"key_color": "#" + col.to_html(false)}), is_sync)
	_sl_key_e = UiWidgets.slider(pair[1], "Key 強さ", 0.0, 4.0, 0.05, 1.15, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"key_energy": v}), is_sync)

	pair = _color_pair(c_det["body"], true)
	_cp_fill = UiWidgets.color_row(pair[0], "Fill 色", Color("#dce8ff"), func(col: Color):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"fill_color": "#" + col.to_html(false)}), is_sync)
	_sl_fill_e = UiWidgets.slider(pair[1], "Fill 強さ", 0.0, 3.0, 0.05, 0.42, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"fill_energy": v}), is_sync)

	pair = _color_pair(c_det["body"], true)
	_cp_rim = UiWidgets.color_row(pair[0], "Rim 色", Color("#ffffff"), func(col: Color):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"rim_color": "#" + col.to_html(false)}), is_sync)
	_sl_rim_e = UiWidgets.slider(pair[1], "Rim 強さ", 0.0, 3.0, 0.05, 0.55, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"rim_energy": v}), is_sync)

	pair = _color_pair(c_det["body"], true)
	_cp_amb = UiWidgets.color_row(pair[0], "環境光色", Color("#e6ebf5"), func(col: Color):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"ambient_color": "#" + col.to_html(false)}), is_sync)
	_sl_amb_e = UiWidgets.slider(pair[1], "環境光強さ", 0.0, 2.0, 0.02, 0.45, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"ambient_energy": v}), is_sync)

	# ---- 落ち影 (キーライトの影)
	var c_sh: Dictionary = UiWidgets.card(vb, "落ち影 (キーライトの影)", true, false)
	_chk_sh_en = UiWidgets.check(c_sh["body"], "影を出す", true, func(on: bool):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadows_enabled": on}), is_sync)
	_sl_sh_opac = UiWidgets.slider(c_sh["body"], "落ち影の濃さ", 0.0, 2.0, 0.02, 1.0, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadow_opacity": v}), is_sync)
	_sl_sh_soft = UiWidgets.slider(c_sh["body"], "影のぼけ (光源の大きさ)", 0.0, 12.0, 0.1, 0.0, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadow_softness": v}), is_sync)
	_sl_sh_blur = UiWidgets.slider(c_sh["body"], "影の縁のなめらかさ", 0.0, 4.0, 0.05, 1.0, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadow_blur": v}), is_sync)
	_opt_sh_qual = UiWidgets.option_row(c_sh["body"], "影の品質", [
		["low", "低 (軽い)"],
		["medium", "中"],
		["high", "高 (標準)"],
		["ultra", "最高 (くっきり)"],
	], func(q: String):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadow_quality": q}), is_sync)
	_sl_sh_dist = UiWidgets.slider(c_sh["body"], "影を描く距離 (m)", 2.0, 40.0, 0.5, 12.0, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadow_distance": v}), is_sync)
	_sl_sh_bias = UiWidgets.slider(c_sh["body"], "影のずれ", 0.0, 0.5, 0.005, 0.1, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadow_bias": v}), is_sync)
	_sl_sh_nbias = UiWidgets.slider(c_sh["body"], "法線方向のずれ", 0.0, 5.0, 0.05, 2.0, func(v: float):
		if _win.controller != null: _win.controller.lighting_rig.apply_params({"shadow_normal_bias": v}), is_sync)

	var sh_btns := HBoxContainer.new()
	sh_btns.add_theme_constant_override("separation", 8)
	c_sh["body"].add_child(sh_btns)
	var b_sharp := Button.new()
	b_sharp.text = I18n.t("くっきり影にする")
	b_sharp.pressed.connect(func():
		if _win.controller != null:
			_win.controller.lighting_rig.apply_params(_win.controller.lighting_rig.SHARP_SHADOW)
	)
	sh_btns.add_child(b_sharp)
	var b_sh_rst := Button.new()
	b_sh_rst.text = I18n.t("落ち影を初期値に戻す")
	b_sh_rst.pressed.connect(func():
		if _win.controller != null:
			_win.controller.lighting_rig.apply_params(_win.controller.lighting_rig.SHADOW_DEFAULTS)
	)
	sh_btns.add_child(b_sh_rst)


func _dyn_apply(p: Dictionary) -> void:
	if _win.controller == null:
		return
	var r: Dictionary = _win.controller.dynamic_lighting.apply_params(p)
	if not r.get("ok", false):
		_win.show_snackbar(str(r.get("error", "")))


func _fill_dyn_options() -> void:
	if _win.controller == null or _opt_dyn == null:
		return
	_dyn_filled = true
	_opt_dyn.clear()
	_dyn_ids = [""]
	_opt_dyn.add_item(I18n.t("なし"))
	_opt_dyn.set_item_metadata(0, "")
	for p in _win.controller.dynamic_lighting.list_presets():
		var i := _opt_dyn.item_count
		_opt_dyn.add_item(I18n.t(str(p.name)) + ("" if p.builtin else I18n.t(" (自分のもの)")))
		_opt_dyn.set_item_metadata(i, str(p.id))
		_opt_dyn.set_item_tooltip(i, I18n.t(str(p.description)))
		_dyn_ids.append(str(p.id))
	UiWidgets.select_option_by_meta(_opt_dyn, str(_win.controller.dynamic_lighting.preset_id))


## 選んでいる動き (なしなら「バンド風」) の YAML を自分のフォルダへ写して、そのファイルを開く
func _dyn_copy() -> void:
	if _win.controller == null:
		return
	var dl = _win.controller.dynamic_lighting
	var res: Dictionary = dl.duplicate_preset_to_user_dir()
	if not res.get("ok", false):
		_win.show_snackbar(str(res.get("error", "")))
		return
	var base := str(res["id"])
	var dst_path := str(res["path"])
	_fill_dyn_options()
	dl.apply_params({"preset": base})
	OS.shell_open(dst_path)
	_win.show_snackbar(I18n.tf("%s.yaml を作りました。書き換えて保存すると、すぐに反映されます", [base]))


func sync(st: Dictionary) -> void:
	var dyn: Dictionary = st.get("dynamic_lighting", {})
	if _opt_dyn != null:
		var did := str(dyn.get("preset", ""))
		if not _dyn_filled or (did != "" and not (did in _dyn_ids)):
			_fill_dyn_options()
		UiWidgets.select_option_by_meta(_opt_dyn, did)
		var err := str(dyn.get("error", ""))
		_dyn_desc.text = ("⚠ " + err) if err != "" else I18n.t(str(dyn.get("description", "止まっています")))
		_sl_dyn_int.value = float(dyn.get("intensity", 1.0))
		_sl_dyn_speed.value = float(dyn.get("speed", 1.0))
		var bpm_v := float(dyn.get("bpm", 0.0))
		_sl_dyn_bpm.value = bpm_v if bpm_v > 0.0 and did != "" else 120.0
		_sl_dyn_bpm.editable = did != ""
	var lt: Dictionary = st.get("lighting", {})
	var az := float(lt.get("key_azimuth_deg", 35.0))
	var el := float(lt.get("key_elevation_deg", 30.0))
	var key_col := Color(str(lt.get("key_color", "#fff8f0")))
	var fill_col := Color(str(lt.get("fill_color", "#dce8ff")))
	var amb_e := float(lt.get("ambient_energy", 0.45))
	_pad.set_values(az, el, key_col, fill_col, amb_e)
	if _win.controller != null and _win.controller.lighting_rig != null:
		_dir_lbl.text = I18n.t("現在の光向き: ") + str(_win.controller.lighting_rig.describe_direction(az, el))
	else:
		_dir_lbl.text = I18n.tf("方位角 %.0f° / 仰角 %.0f°", [az, el])

	_chk_gizmo.button_pressed = bool(lt.get("show_gizmo", false))
	_sl_az.value = az
	_sl_el.value = el
	_sl_key_e.value = float(lt.get("key_energy", 1.15))
	_cp_key.color = key_col
	_sl_fill_e.value = float(lt.get("fill_energy", 0.42))
	_cp_fill.color = Color(str(lt.get("fill_color", "#dce8ff")))
	_sl_rim_e.value = float(lt.get("rim_energy", 0.55))
	_cp_rim.color = Color(str(lt.get("rim_color", "#ffffff")))
	_sl_amb_e.value = float(lt.get("ambient_energy", 0.45))
	_cp_amb.color = Color(str(lt.get("ambient_color", "#e6ebf5")))

	_chk_sh_en.button_pressed = bool(lt.get("shadows_enabled", true))
	_sl_sh_opac.value = float(lt.get("shadow_opacity", 1.0))
	_sl_sh_soft.value = float(lt.get("shadow_softness", 0.0))
	_sl_sh_blur.value = float(lt.get("shadow_blur", 1.0))
	UiWidgets.select_option_by_meta(_opt_sh_qual, str(lt.get("shadow_quality", "high")))
	_sl_sh_dist.value = float(lt.get("shadow_distance", 12.0))
	_sl_sh_bias.value = float(lt.get("shadow_bias", 0.1))
	_sl_sh_nbias.value = float(lt.get("shadow_normal_bias", 2.0))


## 光の色と強さを 1 組にする。幅が足りれば横に、足りなければ縦に (色が先) 並ぶ。戻り値: [色を入れる所, 強さを入れる所]
## with_sep: 前の組との間に区切り線を入れる (縦に並んだときだけ見せる)
## 横に並んだときは、強さのラベルを隠す
static func _color_pair(parent: VBoxContainer, with_sep: bool = false) -> Array:
	var sep: HSeparator = null
	if with_sep:
		sep = HSeparator.new()
		parent.add_child(sep)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 18)
	flow.add_theme_constant_override("v_separation", 7)
	parent.add_child(flow)
	var col := VBoxContainer.new()
	col.custom_minimum_size.x = UiWidgets.LABEL_WIDTH + 106
	flow.add_child(col)
	var strength := VBoxContainer.new()
	strength.custom_minimum_size.x = 330
	strength.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_child(strength)
	# 横に並んだときは、強さのラベルを出さない
	flow.sort_children.connect(func():
		var stacked := strength.position.y > 1.0
		if sep != null:
			sep.visible = stacked
		if strength.get_child_count() > 0 and strength.get_child(0).get_child_count() > 0:
			strength.get_child(0).get_child(0).visible = stacked)
	return [col, strength]
