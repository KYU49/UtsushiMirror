extends RefCounted

const VrmHumanoidScript := preload("res://scripts/vrm/vrm_humanoid.gd")
const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const VrmPropsScript := preload("res://scripts/vrm/vrm_props.gd")

const BONE_GROUPS := [
	["all", "すべてのボーン"],
	["torso", "体幹・頭"],
	["arms", "腕・肩"],
	["legs", "脚・足"],
	["l_fingers", "左手指"],
	["r_fingers", "右手指"],
]

var _win
var _opt_group: OptionButton
var _opt_bone: OptionButton
var _cur_bone: String = "head"
var _sl_bx: HSlider
var _sl_by: HSlider
var _sl_bz: HSlider
var _sl_hx: HSlider
var _sl_hy: HSlider
var _sl_hz: HSlider
var _opt_prop: OptionButton
var _opt_prop_hand: OptionButton
var _btn_drink: Button
var _lbl_prop_note: Label
var _sl_prop_scale: HSlider
var _cp_drink: ColorPickerButton
var _cp_pad: ColorPickerButton
var _phone_row: HBoxContainer
var _lbl_phone: Label
var _chk_stand_auto: CheckBox
var _sl_stand_h: HSlider
var _dlg_phone: FileDialog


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
	_btn_drink.text = "飲む"
	_btn_drink.tooltip_text = "飲み物を口へ運んで飲みます (トラッキングしていないとき)"
	_btn_drink.pressed.connect(func():
		if _win.controller != null:
			var r: Dictionary = _win.controller.prop_action("drink")
			if not r.get("ok", false):
				_win.show_snackbar(str(r.get("error", "")))
	)
	prow.add_child(_btn_drink)
	c_prop["body"].add_child(prow)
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
	b_img.text = "画像を選ぶ…"
	b_img.pressed.connect(func():
		if _dlg_phone == null:
			_dlg_phone = UiWidgets.file_dialog(_win, FileDialog.FILE_MODE_OPEN_FILE,
				PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.bmp ; 画像"]), func(path: String):
					if _win.controller != null:
						_win.controller.set_prop_options({"phone_image": path}))
		_dlg_phone.popup_centered())
	_phone_row.add_child(b_img)
	var b_img_reset := Button.new()
	b_img_reset.text = "元の画面"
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

	# ---- プリセット
	var c_pre: Dictionary = UiWidgets.card(vb, "ポーズプリセット")
	var pg := GridContainer.new()
	pg.columns = 4
	pg.add_theme_constant_override("h_separation", 8)
	pg.add_theme_constant_override("v_separation", 8)
	c_pre["body"].add_child(pg)

	var presets := [
		["a_pose", "A ポーズ"],
		["attention", "気をつけ"],
		["wave", "手を振る"],
		["peace", "ピース"],
		["sit", "座る"],
		["hands_on_hips", "腰に手"],
	]
	for item in presets:
		var pid: String = item[0]
		var plabel: String = item[1]
		var b := Button.new()
		b.text = plabel
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func():
			if _win.controller != null:
				_win.controller.apply_pose_preset(pid, 0.25, false)
		)
		pg.add_child(b)

	var b_reset := Button.new()
	b_reset.text = "全リセット"
	b_reset.theme_type_variation = "DangerButton"
	b_reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b_reset.pressed.connect(func():
		if _win.controller != null:
			_win.controller.reset_bones_pose()
	)
	pg.add_child(b_reset)

	# ---- ボーン個別回転
	var c_bone: Dictionary = UiWidgets.card(vb, "ボーン個別調整 (正規化 Euler °)")
	_opt_group = UiWidgets.option_row(c_bone["body"], "部位フィルタ", BONE_GROUPS, func(grp: String):
		_populate_bone_list(grp),
		is_sync
	)

	var brow := UiWidgets.labeled_row(c_bone["body"], "ボーン選択")
	_opt_bone = OptionButton.new()
	_opt_bone.clip_text = true
	_opt_bone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_opt_bone.item_selected.connect(func(idx: int):
		var meta: Variant = _opt_bone.get_item_metadata(idx)
		_cur_bone = str(meta) if meta != null else _opt_bone.get_item_text(idx)
		_sync_selected_bone_sliders()
	)
	brow.add_child(_opt_bone)
	_populate_bone_list("all")

	var qrow := GridContainer.new()
	qrow.columns = 4
	qrow.add_theme_constant_override("h_separation", 6)
	qrow.add_theme_constant_override("v_separation", 6)
	c_bone["body"].add_child(qrow)
	for qb_name in ["head", "neck", "spine", "leftUpperArm", "rightUpperArm", "leftUpperLeg", "rightUpperLeg"]:
		var qb := Button.new()
		qb.text = qb_name
		qb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		qb.pressed.connect(func():
			_cur_bone = qb_name
			UiWidgets.select_option_by_meta(_opt_group, "all")
			_populate_bone_list("all")
			UiWidgets.select_option_by_text(_opt_bone, qb_name)
			_sync_selected_bone_sliders()
		)
		qrow.add_child(qb)

	var push_bone := func(_v: float):
		if _win.controller != null:
			_win.controller.set_single_bone_euler(_cur_bone, Vector3(_sl_bx.value, _sl_by.value, _sl_bz.value))
	_sl_bx = UiWidgets.slider(c_bone["body"], "X (前後傾き °)", -180.0, 180.0, 1.0, 0.0, push_bone, is_sync)
	_sl_by = UiWidgets.slider(c_bone["body"], "Y (ひねり °)", -180.0, 180.0, 1.0, 0.0, push_bone, is_sync)
	_sl_bz = UiWidgets.slider(c_bone["body"], "Z (左右傾き °)", -180.0, 180.0, 1.0, 0.0, push_bone, is_sync)

	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	c_bone["body"].add_child(act_row)
	var b_clr := Button.new()
	b_clr.text = "このボーンを解除"
	b_clr.pressed.connect(func():
		if _win.controller != null:
			_win.controller.clear_single_bone_pose(_cur_bone)
			_sync_selected_bone_sliders()
	)
	act_row.add_child(b_clr)

	var b_m_lr := Button.new()
	b_m_lr.text = "左 → 右 ミラー"
	b_m_lr.pressed.connect(func():
		if _win.controller != null:
			_win.controller.mirror_bones_pose(true)
			_sync_selected_bone_sliders()
	)
	act_row.add_child(b_m_lr)

	var b_m_rl := Button.new()
	b_m_rl.text = "右 → 左 ミラー"
	b_m_rl.pressed.connect(func():
		if _win.controller != null:
			_win.controller.mirror_bones_pose(false)
			_sync_selected_bone_sliders()
	)
	act_row.add_child(b_m_rl)

	# ---- Hips 位置オフセット
	var c_hips: Dictionary = UiWidgets.card(vb, "腰 (Hips) 位置オフセット (m)")
	var push_hips := func(_v: float):
		if _win.controller != null:
			_win.controller.set_direct_hips_offset(Vector3(_sl_hx.value, _sl_hy.value, _sl_hz.value), true)
	_sl_hx = UiWidgets.slider(c_hips["body"], "腰 X (左右 m)", -1.5, 1.5, 0.01, 0.0, push_hips, is_sync)
	_sl_hy = UiWidgets.slider(c_hips["body"], "腰 Y (上下 m)", -1.5, 1.5, 0.01, 0.0, push_hips, is_sync)
	_sl_hz = UiWidgets.slider(c_hips["body"], "腰 Z (前後 m)", -1.5, 1.5, 0.01, 0.0, push_hips, is_sync)

	var b_hrst := Button.new()
	b_hrst.text = "腰位置をリセット"
	b_hrst.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b_hrst.pressed.connect(func():
		if _win.controller != null:
			_win.controller.set_direct_hips_offset(Vector3.ZERO, false)
			_win.begin_sync()
			_sl_hx.value = 0.0
			_sl_hy.value = 0.0
			_sl_hz.value = 0.0
			_win.end_sync()
	)
	c_hips["body"].add_child(b_hrst)


func _populate_bone_list(grp: String) -> void:
	_opt_bone.clear()
	var idx := 0
	var sel_idx := 0
	for bname in VrmHumanoidScript.ALL_HUMAN_BONES:
		if not _matches_group(bname, grp):
			continue
		_opt_bone.add_item(bname)
		_opt_bone.set_item_metadata(idx, bname)
		if bname == _cur_bone:
			sel_idx = idx
		idx += 1
	if _opt_bone.item_count > 0:
		_opt_bone.select(sel_idx)
		_cur_bone = str(_opt_bone.get_item_metadata(sel_idx))


static func _matches_group(bname: String, grp: String) -> bool:
	match grp:
		"torso":
			return bname in ["hips", "spine", "chest", "upperChest", "neck", "head", "leftEye", "rightEye", "jaw"]
		"arms":
			return bname in ["leftShoulder", "leftUpperArm", "leftLowerArm", "leftHand", "rightShoulder", "rightUpperArm", "rightLowerArm", "rightHand"]
		"legs":
			return bname in ["leftUpperLeg", "leftLowerLeg", "leftFoot", "leftToes", "rightUpperLeg", "rightLowerLeg", "rightFoot", "rightToes"]
		"l_fingers":
			return bname.begins_with("leftThumb") or bname.begins_with("leftIndex") or bname.begins_with("leftMiddle") or bname.begins_with("leftRing") or bname.begins_with("leftLittle")
		"r_fingers":
			return bname.begins_with("rightThumb") or bname.begins_with("rightIndex") or bname.begins_with("rightMiddle") or bname.begins_with("rightRing") or bname.begins_with("rightLittle")
		_:
			return true


func _sync_selected_bone_sliders() -> void:
	if _win.controller == null:
		return
	var map: Dictionary = _win.controller.get_direct_bones_euler_deg()
	var e: Vector3 = map.get(_cur_bone, Vector3.ZERO)
	_win.begin_sync()
	_sl_bx.value = e.x
	_sl_by.value = e.y
	_sl_bz.value = e.z
	_win.end_sync()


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
		hand_lbl.text = "アームの側" if kind == "boom" else "持つ手"
	_opt_prop_hand.set_item_text(0, "右" if kind == "boom" else "右手")
	_opt_prop_hand.set_item_text(1, "左" if kind == "boom" else "左手")
	_btn_drink.visible = str(def.get("aim", "")) == "upright"
	_sl_prop_scale.get_parent().visible = pid != ""
	_cp_drink.get_parent().visible = pid in ["coffee", "glass"]
	_cp_pad.get_parent().visible = pid == "controller"
	_phone_row.visible = pid in ["phone", "phone2"]
	_chk_stand_auto.visible = pid == "stand_mic"
	_sl_stand_h.get_parent().visible = pid == "stand_mic" and not bool(ps.get("stand_auto", true))
	var img := str(ps.get("phone_image", ""))
	_lbl_phone.text = img.get_file() if img != "" else "組み込みの画面"
	_lbl_phone.tooltip_text = img


func sync(_st: Dictionary) -> void:
	if _win.controller != null and _opt_prop != null:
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
	_sync_selected_bone_sliders()
	if _win.controller != null:
		var ho: Vector3 = _win.controller.get_direct_hips_offset()
		_sl_hx.value = ho.x
		_sl_hy.value = ho.y
		_sl_hz.value = ho.z
