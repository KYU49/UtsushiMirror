extends RefCounted

const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const VrmPropsScript := preload("res://scripts/vrm/vrm_props.gd")
const I18n := preload("res://scripts/core/i18n.gd")

var _win
var _opt_prop: OptionButton
var _opt_prop_hand: OptionButton
var _btn_drink: Button
var _sep_style: HSeparator
var _sl_prop_scale: HSlider
var _cp_drink: ColorPickerButton
var _cp_pad: ColorPickerButton
var _phone_row: HBoxContainer
var _lbl_phone: Label
var _dlg_phone: FileDialog
var _chk_stand_auto: CheckBox
var _sl_stand_h: HSlider
var _lbl_prop_note: Label


func build(win, vb: VBoxContainer) -> void:
	_win = win
	var is_sync: Callable = win.is_syncing_fn()

	# ---- 手に持つ小物
	var c_prop: Dictionary = UiWidgets.card(vb, "手に持つ小物")
	var prop_items: Array = [["", "なし"]]
	for p in VrmPropsScript.ORDER:
		prop_items.append([p, str(VrmPropsScript.PROPS[p].name)])
	_opt_prop = UiWidgets.option_row(c_prop["body"], "持つもの", prop_items, func(pid: String):
		if _win.controller != null:
			_win.controller.set_prop(pid)
		_refresh_prop_ui(),
		is_sync
	)
	_opt_prop_hand = UiWidgets.option_row(c_prop["body"], "持つ手", [["right", "右手"], ["left", "左手"]], func(h: String):
		if _win.controller != null:
			_win.controller.set_prop(str(_win.controller.prop_settings.get("prop", "")), h),
		is_sync
	)
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 8)
	_btn_drink = Button.new()
	_btn_drink.text = I18n.t("飲む")
	_btn_drink.tooltip_text = I18n.t("飲み物を口へ運んで飲みます (トラッキングしていないとき)")
	_btn_drink.pressed.connect(func():
		if _win.controller != null:
			var r: Dictionary = _win.controller.prop_action("drink")
			if not r.get("ok", false):
				_win.show_snackbar(str(r.get("error", "")))
	)
	prow.add_child(_btn_drink)
	c_prop["body"].add_child(prow)

	_sep_style = HSeparator.new()
	_sep_style.add_theme_constant_override("separation", 4)
	c_prop["body"].add_child(_sep_style)

	# 見た目: 大きさ・色・画面の画像・スタンドの高さ (持っている小物に合うものだけ出す)
	_sl_prop_scale = UiWidgets.slider(c_prop["body"], "大きさ", 0.5, 2.0, 0.01, 1.0, func(v: float):
		if _win.controller != null:
			_win.controller.set_prop_options({"scale": v}), is_sync)
	_cp_drink = UiWidgets.color_row(c_prop["body"], "飲み物の色", Color("#a85a12"), func(col: Color):
		if _win.controller != null:
			_win.controller.set_prop_options({"drink_color": "#" + col.to_html(col.a < 0.999)}), is_sync, true)
	_cp_pad = UiWidgets.color_row(c_prop["body"], "コントローラーの色", Color("#2b2e35"), func(col: Color):
		if _win.controller != null:
			_win.controller.set_prop_options({"pad_color": "#" + col.to_html(false)}), is_sync)
	_phone_row = UiWidgets.labeled_row(c_prop["body"], "画面の画像")
	var b_img := Button.new()
	b_img.text = I18n.t("画像を選ぶ…")
	b_img.pressed.connect(func():
		if _dlg_phone == null:
			_dlg_phone = UiWidgets.file_dialog(_win, FileDialog.FILE_MODE_OPEN_FILE,
				PackedStringArray([I18n.t("*.png, *.jpg, *.jpeg, *.webp, *.bmp ; 画像")]), func(path: String):
					if _win.controller != null:
						_win.controller.set_prop_options({"phone_image": path}))
		_dlg_phone.popup_centered())
	_phone_row.add_child(b_img)
	var b_img_reset := Button.new()
	b_img_reset.text = I18n.t("元の画面")
	b_img_reset.pressed.connect(func():
		if _win.controller != null:
			_win.controller.set_prop_options({"phone_image": ""}))
	_phone_row.add_child(b_img_reset)
	_lbl_phone = Label.new()
	_lbl_phone.clip_text = true
	_lbl_phone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lbl_phone.theme_type_variation = "ValueLabel"
	_phone_row.add_child(_lbl_phone)
	_chk_stand_auto = UiWidgets.check(c_prop["body"], "マイクの高さをモデルの口に合わせる", true, func(on: bool):
		if _win.controller != null:
			_win.controller.set_prop_options({"stand_auto": on})
		_refresh_prop_ui(), is_sync)
	_sl_stand_h = UiWidgets.slider(c_prop["body"], "マイクの高さ (m)", 0.5, 2.2, 0.01, 1.45, func(v: float):
		if _win.controller != null:
			_win.controller.set_prop_options({"stand_height": v}), is_sync)
	_lbl_prop_note = UiWidgets.note(c_prop["body"], "大きさは小物ごとに覚えます。トラッキング中は、手の動きに合わせて持ちます。飲み物は口へ近づけるほど口の方へ傾き、マイクは口へ、スマホの画面は顔へ向きます。スタンドマイクは、手を近づけると棒やマイクをつかみます。アーム付きマイクは手を使わず、口の少し下・前に置き、ポップガードが顔に当たらない所で止まります。")


func _refresh_prop_ui() -> void:
	if _win.controller == null or _opt_prop == null:
		return
	var ps: Dictionary = _win.controller.prop_settings
	var pid := str(ps.get("prop", ""))
	var def: Dictionary = VrmPropsScript.PROPS.get(pid, {})
	var kind := str(def.get("kind", ""))
	_opt_prop_hand.disabled = pid == "" or not (kind in ["single", "boom"])
	# アーム付きマイクでは、左右はアームを出す側
	var hand_lbl := _opt_prop_hand.get_parent().get_child(0) as Label
	if hand_lbl != null:
		hand_lbl.text = I18n.t("アームの側" if kind == "boom" else "持つ手")
	_opt_prop_hand.set_item_text(0, I18n.t("右" if kind == "boom" else "右手"))
	_opt_prop_hand.set_item_text(1, I18n.t("左" if kind == "boom" else "左手"))
	_btn_drink.visible = str(def.get("aim", "")) == "upright"
	_btn_drink.get_parent().visible = _btn_drink.visible
	_sep_style.visible = pid != ""
	_sl_prop_scale.get_parent().visible = pid != ""
	_cp_drink.get_parent().visible = pid in ["coffee", "glass"]
	_cp_pad.get_parent().visible = pid == "controller"
	_phone_row.visible = pid in ["phone", "phone2"]
	_chk_stand_auto.visible = pid == "stand_mic"
	_sl_stand_h.get_parent().visible = pid == "stand_mic" and not bool(ps.get("stand_auto", true))
	var img := str(ps.get("phone_image", ""))
	_lbl_phone.text = img.get_file() if img != "" else I18n.t("組み込みの画面")
	_lbl_phone.tooltip_text = img


func sync(_st: Dictionary) -> void:
	if _win.controller == null or _opt_prop == null:
		return
	_win.begin_sync()
	UiWidgets.select_option_by_meta(_opt_prop, str(_win.controller.prop_settings.get("prop", "")))
	UiWidgets.select_option_by_meta(_opt_prop_hand, str(_win.controller.prop_settings.get("hand", "right")))
	var ps: Dictionary = _win.controller.prop_settings
	var pid := str(ps.get("prop", ""))
	_sl_prop_scale.value = float((ps.get("scales", {}) as Dictionary).get(pid, 1.0))
	_cp_drink.color = Color(str(ps.get("drink_color", "#a85a12")))
	_cp_pad.color = Color(str(ps.get("pad_color", "#2b2e35")))
	_chk_stand_auto.button_pressed = bool(ps.get("stand_auto", true))
	_sl_stand_h.value = float(ps.get("stand_height", 1.45))
	_win.end_sync()
	_refresh_prop_ui()
