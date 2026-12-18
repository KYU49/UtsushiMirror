extends RefCounted

const AnimCategoryScript := preload("res://scripts/core/anim_category.gd")
const UiTheme := preload("res://scripts/ui/ui_theme.gd")
const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const I18n := preload("res://scripts/core/i18n.gd")

var _win
var _search_edit: LineEdit
var _opt_cat: OptionButton
var _lbl_count: Label
var _list_card: Control
var _list_scroll: ScrollContainer
var _clip_list_vb: VBoxContainer
var _clip_btns: Dictionary = {} # clip_name -> Button
var _last_list_key: String = "__init__"

var _selected_clip: String = ""
var _cur_playing_clip: String = ""
var _lbl_playing: Label
var _btn_pause: Button
var _sl_seek: HSlider
var _lbl_time: Label
var _updating_seek: bool = false

var _chk_loop: CheckBox
var _sl_speed: HSlider
var _sl_blend: HSlider

var _chk_idle_en: CheckBox
var _chk_breath: CheckBox
var _chk_blink: CheckBox
var _chk_saccade: CheckBox
var _chk_sway: CheckBox
var _sl_idle_int: HSlider

var _cached_anims: Array = []

## 姿勢 (座る・立つ)
var _btn_stand: Button
var _btn_sit: Button
var _lbl_posture: Label
var _sl_posture_speed: HSlider
var _chk_legs_closed: CheckBox
const POSTURE_STATE_TEXT := {"stand": "立っています", "sitting_down": "座っています…", "sit": "座っています", "standing_up": "立ち上がっています…"}


func build(win, vb: VBoxContainer) -> void:
	_win = win
	var is_sync: Callable = win.is_syncing_fn()

	# ---- 再生コントロール (操作しやすい最上段に配置)
	var c_ply: Dictionary = UiWidgets.card(vb, "再生コントロール")
	_lbl_playing = Label.new()
	_lbl_playing.add_theme_color_override("font_color", UiTheme.VALUE_TEXT)
	_lbl_playing.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_playing.text = I18n.t("停止中")
	c_ply["body"].add_child(_lbl_playing)

	var brow := HBoxContainer.new()
	brow.add_theme_constant_override("separation", 8)
	c_ply["body"].add_child(brow)

	var b_play := Button.new()
	b_play.text = I18n.t("▶ 再生")
	b_play.theme_type_variation = "AccentButton"
	b_play.pressed.connect(func():
		if _win.controller == null:
			return
		var target := _selected_clip if _selected_clip != "" else _cur_playing_clip
		if target == "" and not _cached_anims.is_empty():
			target = str(_cached_anims[0])
		if target != "":
			_win.controller.play_animation_internal(target, _chk_loop.button_pressed, _sl_speed.value, _sl_blend.value)
	)
	brow.add_child(b_play)

	_btn_pause = Button.new()
	_btn_pause.text = I18n.t("一時停止")
	_btn_pause.pressed.connect(func():
		if _win.controller == null or _win.controller.vrma_player == null:
			return
		var p: bool = bool(_win.controller.vrma_player.paused)
		_win.controller.set_animation_params({"paused": not p})
	)
	brow.add_child(_btn_pause)

	var b_stop := Button.new()
	b_stop.text = I18n.t("■ 停止")
	b_stop.pressed.connect(func():
		if _win.controller != null:
			_win.controller.stop_animation_internal()
	)
	brow.add_child(b_stop)

	var b_open := Button.new()
	b_open.text = I18n.t("VRMA / NPZ を開く...")
	b_open.pressed.connect(func():
		if _win.controller != null:
			_win.controller.open_vrma_file_dialog()
	)
	brow.add_child(b_open)

	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 8)
	c_ply["body"].add_child(srow)
	srow.add_child(UiWidgets.row_label("再生位置", 110))
	_sl_seek = HSlider.new()
	_sl_seek.min_value = 0.0
	_sl_seek.max_value = 1.0
	_sl_seek.step = 0.002
	_sl_seek.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sl_seek.value_changed.connect(func(v: float):
		if _updating_seek or _win.is_syncing or _win.controller == null:
			return
		var vp = _win.controller.vrma_player
		if vp != null and vp.current_clip != null:
			vp.seek(v * float(vp.current_clip.duration))
	)
	srow.add_child(_sl_seek)
	_lbl_time = Label.new()
	_lbl_time.theme_type_variation = "ValueLabel"
	_lbl_time.custom_minimum_size.x = 104
	_lbl_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_lbl_time.text = "0.0s / 0.0s"
	srow.add_child(_lbl_time)

	_chk_loop = UiWidgets.check(c_ply["body"], "ループ再生", true, func(on: bool):
		if _win.controller != null:
			_win.controller.set_animation_params({"looping": on}),
		is_sync
	)
	_chk_hand_fix = UiWidgets.check(c_ply["body"], "手の位置を補正", false, func(on: bool):
		if _win.controller != null:
			_win.controller.set_animation_params({"hand_fix": on}),
		is_sync
	)
	_sl_speed = UiWidgets.slider(c_ply["body"], "再生速度 (倍)", 0.1, 3.0, 0.05, 1.0, func(v: float):
		if _win.controller != null:
			_win.controller.set_animation_params({"speed": v}),
		is_sync
	)
	_sl_blend = UiWidgets.slider(c_ply["body"], "ブレンド時間 (秒)", 0.0, 1.0, 0.05, 0.25, func(_v: float): pass, is_sync)

	var fold_row := HBoxContainer.new()
	fold_row.add_theme_constant_override("separation", 8)
	c_ply["body"].add_child(fold_row)
	var b_dir := Button.new()
	b_dir.text = I18n.t("プリセットフォルダを開く")
	b_dir.pressed.connect(func():
		if _win.controller != null:
			_win.controller.open_presets_folder("animations")
	)
	fold_row.add_child(b_dir)

	var b_rel := Button.new()
	b_rel.text = I18n.t("フォルダを再スキャン")
	b_rel.pressed.connect(func():
		if _win.controller != null:
			var n: int = _win.controller.reload_animation_presets()
			_win.show_snackbar(I18n.tf("モーションプリセットを再読込しました（%d 件）", [n]))
	)
	fold_row.add_child(b_rel)

	# ---- 姿勢 (座る・立つ)。座っている間も、上半身のモーション・表情・口パクはそのまま動く
	var c_post: Dictionary = UiWidgets.card(vb, "姿勢 (座る・立つ)")
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 8)
	c_post["body"].add_child(prow)
	var pgroup := ButtonGroup.new()
	_btn_stand = Button.new()
	_btn_stand.text = I18n.t("立つ")
	_btn_stand.toggle_mode = true
	_btn_stand.button_group = pgroup
	_btn_stand.custom_minimum_size = Vector2(96, 0)
	_btn_stand.pressed.connect(func(): _set_posture("stand"))
	prow.add_child(_btn_stand)
	_btn_sit = Button.new()
	_btn_sit.text = I18n.t("座る")
	_btn_sit.toggle_mode = true
	_btn_sit.button_group = pgroup
	_btn_sit.custom_minimum_size = Vector2(96, 0)
	_btn_sit.pressed.connect(func(): _set_posture("sit"))
	prow.add_child(_btn_sit)
	_lbl_posture = Label.new()
	_lbl_posture.add_theme_color_override("font_color", UiTheme.VALUE_TEXT)
	_lbl_posture.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lbl_posture.text = I18n.t("立っています")
	prow.add_child(_lbl_posture)
	_sl_posture_speed = UiWidgets.slider(c_post["body"], "動きの速さ (倍)", 0.25, 2.5, 0.05, 1.0, func(v: float):
		if _win.controller != null:
			_win.controller.posture.apply({"speed": v}),
		is_sync
	)
	_chk_legs_closed = UiWidgets.check(c_post["body"], "足を閉じて座る", false, func(on: bool):
		if _win.controller != null:
			_win.controller.posture.apply({"legs_closed": on}),
		is_sync
	)
	UiWidgets.note(c_post["body"], "座ると腰から下だけが座る動きになります。上半身のモーション (ピースなど)・表情・口パクはそのまま使えます。座っている間は歩けません。")

	# ---- アニメーション一覧 (コンパクトな専用スクロール枠)
	var c_list: Dictionary = UiWidgets.card(vb, "アニメーション一覧")
	# 見出しの右端: 再生中のモーションを止めて、普段の待機の姿に戻す
	var b_clear := Button.new()
	b_clear.text = I18n.t("解除")
	b_clear.tooltip_text = I18n.t("再生中のモーションを止めて、待機の姿に戻します")
	b_clear.pressed.connect(func():
		if _win.controller != null:
			_win.controller.stop_animation_internal()
			_selected_clip = ""
	)
	c_list["header"].add_child(b_clear)
	_list_card = c_list["card"]
	var frow := HBoxContainer.new()
	frow.add_theme_constant_override("separation", 8)
	c_list["body"].add_child(frow)

	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = I18n.t("クリップ名で検索...")
	_search_edit.clear_button_enabled = true
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.text_changed.connect(func(_t: String):
		_last_list_key = "__dirty__"
		_rebuild_clip_list(_cached_anims)
	)
	frow.add_child(_search_edit)

	_opt_cat = OptionButton.new()
	_opt_cat.custom_minimum_size.x = 150
	_opt_cat.add_item(I18n.t("すべてのカテゴリ"))
	_opt_cat.set_item_metadata(0, "__all__")
	var ci := 1
	for cat in AnimCategoryScript.ORDER:
		_opt_cat.add_item(AnimCategoryScript.category_display_name(str(cat)))
		_opt_cat.set_item_metadata(ci, str(cat))
		ci += 1
	_opt_cat.item_selected.connect(func(_idx: int):
		_last_list_key = "__dirty__"
		_rebuild_clip_list(_cached_anims)
	)
	frow.add_child(_opt_cat)

	var meta_row := HBoxContainer.new()
	meta_row.add_theme_constant_override("separation", 12)
	c_list["body"].add_child(meta_row)

	_lbl_count = Label.new()
	_lbl_count.theme_type_variation = "MutedLabel"
	_lbl_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta_row.add_child(_lbl_count)

	for leg in [
		["■ 女性向け", Color("#e06c9f")],
		["■ 男性向け", Color("#58a6ff")],
		["■ 共通", UiTheme.TEXT_MUTED],
	]:
		var ll := Label.new()
		ll.text = I18n.t(leg[0])
		ll.add_theme_color_override("font_color", leg[1])
		ll.add_theme_font_size_override("font_size", 11)
		meta_row.add_child(ll)

	var list_scroll := ScrollContainer.new()
	list_scroll.custom_minimum_size = Vector2(0, 260)
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll = list_scroll
	c_list["body"].add_child(list_scroll)

	_clip_menu = PopupMenu.new()
	_clip_menu.add_item(I18n.t("削除 (ごみ箱へ移す)"), 0)
	_clip_menu.id_pressed.connect(func(_id: int):
		if _win.controller == null:
			return
		var r: Dictionary = _win.controller.delete_preset_animation(_menu_clip)
		_win.show_snackbar(I18n.t("ごみ箱へ移しました: ") + _menu_clip if r.get("ok", false) else str(r.get("error", "")))
	)
	_win.add_child(_clip_menu)

	_clip_list_vb = VBoxContainer.new()
	_clip_list_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_clip_list_vb.add_theme_constant_override("separation", 10)
	list_scroll.add_child(_clip_list_vb)

	# ---- Procedural Idle
	var c_idle: Dictionary = UiWidgets.card(vb, "自然な待機モーション (Procedural Idle)")
	var push_idle := func():
		if _win.controller != null:
			_win.controller.procedural_idle.apply_params({
				"enabled": _chk_idle_en.button_pressed,
				"breathing": _chk_breath.button_pressed,
				"blink": _chk_blink.button_pressed,
				"saccade": _chk_saccade.button_pressed,
				"sway": _chk_sway.button_pressed,
				"intensity": _sl_idle_int.value,
			})
	_chk_idle_en = UiWidgets.check(c_idle["body"], "待機モーション有効", true, func(_on: bool): push_idle.call(), is_sync)
	_chk_breath = UiWidgets.check(c_idle["body"], "呼吸 (胸の上下)", true, func(_on: bool): push_idle.call(), is_sync)
	_chk_blink = UiWidgets.check(c_idle["body"], "自動まばたき", true, func(_on: bool): push_idle.call(), is_sync)
	_chk_saccade = UiWidgets.check(c_idle["body"], "視線の微動 (サッケード)", true, func(_on: bool): push_idle.call(), is_sync)
	_chk_sway = UiWidgets.check(c_idle["body"], "体の重心揺れ", true, func(_on: bool): push_idle.call(), is_sync)
	_sl_idle_int = UiWidgets.slider(c_idle["body"], "待機モーションの強さ", 0.0, 2.5, 0.05, 1.0, func(_v: float): push_idle.call(), is_sync)


var _chk_hand_fix: CheckBox
var _clip_menu: PopupMenu  # 追加したモーションの右クリックのメニュー
var _menu_clip := ""


static func _clip_variation(nm: String) -> String:
	var g: String = AnimCategoryScript.gender_of(nm)
	if g == "female":
		return "AnimClipButtonFemale"
	if g == "male":
		return "AnimClipButtonMale"
	return "AnimClipButton"


func _rebuild_clip_list(anims: Array) -> void:
	var cat_meta: String = str(_opt_cat.get_item_metadata(_opt_cat.selected)) if _opt_cat.selected >= 0 else "__all__"
	var q: String = _search_edit.text.strip_edges().to_lower()
	var added_names: Array = _win.controller.get_preset_animation_names() if _win.controller != null else []
	var list_key := JSON.stringify(anims) + "|" + JSON.stringify(added_names) + "|" + cat_meta + "|" + q
	if list_key == _last_list_key:
		return
	_last_list_key = list_key

	for c in _clip_list_vb.get_children():
		c.queue_free()
	_clip_btns.clear()

	var only_cat := "" if cat_meta == "__all__" else cat_meta
	var groups: Array = AnimCategoryScript.group(anims, added_names)
	var shown := 0
	for g in groups:
		var gname := str(g[0])
		if only_cat != "" and gname != only_cat:
			continue
		var matched: Array[String] = []
		for nm_raw in g[1]:
			var nm := str(nm_raw)
			var disp: String = AnimCategoryScript.display_name(nm)
			if q != "" and not nm.to_lower().contains(q) and not disp.to_lower().contains(q):
				continue
			matched.append(nm)
		if matched.is_empty():
			continue

		var cat_hdr := HBoxContainer.new()
		cat_hdr.add_theme_constant_override("separation", 8)
		_clip_list_vb.add_child(cat_hdr)

		var cat_lbl := Label.new()
		var cat_disp: String = AnimCategoryScript.category_display_name(gname)
		cat_lbl.text = "%s (%d)" % [cat_disp, matched.size()]
		cat_lbl.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
		cat_lbl.add_theme_font_size_override("font_size", 12)
		cat_hdr.add_child(cat_lbl)

		var cat_sep := HSeparator.new()
		cat_sep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cat_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		cat_hdr.add_child(cat_sep)

		var cat_grid := GridContainer.new()
		cat_grid.columns = 2
		cat_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cat_grid.add_theme_constant_override("h_separation", 8)
		cat_grid.add_theme_constant_override("v_separation", 6)
		_clip_list_vb.add_child(cat_grid)

		for nm in matched:
			shown += 1
			var disp: String = AnimCategoryScript.display_name(nm)
			var b := Button.new()
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			b.tooltip_text = "%s [%s]" % [nm, cat_disp]
			b.theme_type_variation = "AccentButton" if nm == _cur_playing_clip else _clip_variation(nm)
			b.text = ("▶ " + disp) if nm == _cur_playing_clip else disp
			b.pressed.connect(func():
				_selected_clip = nm
				if _win.controller != null:
					_win.controller.play_animation_internal(nm, _chk_loop.button_pressed, _sl_speed.value, _sl_blend.value)
			)
			b.gui_input.connect(func(ev: InputEvent):
				if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT \
						and _win.controller != null and _win.controller.preset_animation_path(nm) != "":
					_menu_clip = nm
					_clip_menu.reset_size()
					_clip_menu.popup(Rect2i(DisplayServer.mouse_get_position(), Vector2i.ZERO))
			)
			cat_grid.add_child(b)
			_clip_btns[nm] = b

	_lbl_count.text = I18n.tf("%d 件表示 / 全 %d 件", [shown, anims.size()])


func focus_clip(clip_name: String) -> void:
	if clip_name == "":
		return
	if _win != null and _win.controller != null:
		_cached_anims = _win.controller.get_full_state().get("available_animations", _cached_anims)
	_selected_clip = clip_name
	if _search_edit != null and _search_edit.text != "":
		_search_edit.text = ""
	if _opt_cat != null and _opt_cat.selected >= 0:
		var cat_meta := str(_opt_cat.get_item_metadata(_opt_cat.selected))
		if cat_meta != "__all__" and cat_meta != "追加":
			_opt_cat.select(0)
	_last_list_key = "__dirty__"
	_rebuild_clip_list(_cached_anims)
	_refresh_active_clip_style(clip_name)
	call_deferred("_scroll_to_clip", clip_name)


func _scroll_to_clip(clip_name: String) -> void:
	if _list_card != null and is_instance_valid(_list_card) and _list_card.is_inside_tree():
		var p: Node = _list_card.get_parent()
		while p != null and not (p is ScrollContainer):
			p = p.get_parent()
		if p is ScrollContainer and is_instance_valid(p) and (p as ScrollContainer).is_inside_tree():
			(p as ScrollContainer).ensure_control_visible(_list_card)
	if _list_scroll != null and is_instance_valid(_list_scroll) and _list_scroll.is_inside_tree() and _clip_btns.has(clip_name):
		var btn: Control = _clip_btns[clip_name]
		if btn != null and is_instance_valid(btn) and btn.is_inside_tree():
			_list_scroll.ensure_control_visible(btn)


func _refresh_active_clip_style(new_playing: String) -> void:
	if new_playing == _cur_playing_clip:
		return
	if _clip_btns.has(_cur_playing_clip):
		var prev_b: Button = _clip_btns[_cur_playing_clip]
		if is_instance_valid(prev_b):
			prev_b.theme_type_variation = _clip_variation(_cur_playing_clip)
			prev_b.text = AnimCategoryScript.display_name(_cur_playing_clip)
	_cur_playing_clip = new_playing
	if _clip_btns.has(_cur_playing_clip):
		var cur_b: Button = _clip_btns[_cur_playing_clip]
		if is_instance_valid(cur_b):
			cur_b.theme_type_variation = "AccentButton"
			cur_b.text = "▶ " + AnimCategoryScript.display_name(_cur_playing_clip)


func update_scrubber() -> void:
	if _win.controller == null or _win.controller.vrma_player == null:
		return
	var vp = _win.controller.vrma_player
	if not vp.playing or vp.current_clip == null:
		return
	var dur := maxf(float(vp.current_clip.duration), 0.001)
	var t := clampf(float(vp.time_sec), 0.0, dur)
	_updating_seek = true
	_sl_seek.value = clampf(t / dur, 0.0, 1.0)
	_updating_seek = false
	_lbl_time.text = "%.1fs / %.1fs" % [t, dur]


func _set_posture(want: String) -> void:
	if _win.controller == null:
		return
	var r: Dictionary = _win.controller.posture.apply({"posture": want})
	if not r.get("ok", false):
		_win.show_snackbar(str(r.get("error", "")))


func sync(st: Dictionary) -> void:
	var pst: Dictionary = st.get("posture", {})
	if not pst.is_empty() and _btn_sit != null:
		var seated := str(pst.get("posture", "stand")) == "sit"
		_btn_sit.set_pressed_no_signal(seated)
		_btn_stand.set_pressed_no_signal(not seated)
		_lbl_posture.text = I18n.t(POSTURE_STATE_TEXT.get(str(pst.get("state", "stand")), "立っています"))
		_sl_posture_speed.set_value_no_signal(float(pst.get("speed", 1.0)))
		_chk_legs_closed.set_pressed_no_signal(bool(pst.get("legs_closed", false)))
	_cached_anims = st.get("available_animations", [])
	var anim: Dictionary = st.get("animation", {})
	var playing := bool(anim.get("playing", false))
	var paused := bool(anim.get("paused", false))
	var cur_name := str(anim.get("name", "")) if playing else ""

	_rebuild_clip_list(_cached_anims)
	_refresh_active_clip_style(cur_name)

	if playing:
		_selected_clip = cur_name
		_lbl_playing.text = I18n.t("⏸ 一時停止: " if paused else "▶ 再生中: ") + AnimCategoryScript.display_name(cur_name) + " (" + cur_name + ")"
		_btn_pause.text = I18n.t("再開" if paused else "一時停止")
		_btn_pause.disabled = false
	else:
		_lbl_playing.text = I18n.t("停止中")
		_btn_pause.text = I18n.t("一時停止")
		_btn_pause.disabled = true

	var dur := float(anim.get("duration", 0.0))
	var t := float(anim.get("time_sec", 0.0))
	_updating_seek = true
	_sl_seek.value = clampf(t / maxf(dur, 0.001), 0.0, 1.0) if playing else 0.0
	_updating_seek = false
	_lbl_time.text = "%.1fs / %.1fs" % [t, dur]

	_chk_loop.button_pressed = bool(anim.get("looping", true))
	_chk_hand_fix.button_pressed = bool(anim.get("hand_fix", false))
	_sl_speed.value = float(anim.get("speed", 1.0))

	var idl: Dictionary = st.get("idle", {})
	_chk_idle_en.button_pressed = bool(idl.get("enabled", true))
	_chk_breath.button_pressed = bool(idl.get("breathing", true))
	_chk_blink.button_pressed = bool(idl.get("blink", true))
	_chk_saccade.button_pressed = bool(idl.get("saccade", true))
	_chk_sway.button_pressed = bool(idl.get("sway", true))
	_sl_idle_int.value = float(idl.get("intensity", 1.0))
