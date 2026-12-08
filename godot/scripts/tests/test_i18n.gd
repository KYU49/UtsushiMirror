extends SceneTree

const I18n := preload("res://scripts/core/i18n.gd")
const I18nEn := preload("res://scripts/core/i18n_en.gd")
const I18nHelpEn := preload("res://scripts/core/i18n_help_en.gd")
const UiHelp := preload("res://scripts/ui/ui_help.gd")
const AnimCategory := preload("res://scripts/core/anim_category.gd")
const VrmProps := preload("res://scripts/vrm/vrm_props.gd")
const PostEffects := preload("res://scripts/core/post_effects.gd")
const LightingRig := preload("res://scripts/core/lighting_rig.gd")

var _ok := true
var _ja_rx := RegEx.new()
var _m: Node = null
var _tmp_cfg := ""
var _phase := 0


func _check(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("PASS ", label)
	else:
		print("FAIL ", label, (" :: " + detail) if detail != "" else "")
		_ok = false


func _has_ja(s: String) -> bool:
	return _ja_rx.search(s) != null


func _is_allowed_ja(s: String) -> bool:
	# Language switcher intentionally keeps literal "日本語" / "Language / 表示言語" / "Language / 言語" discoverable.
	return s == "日本語" or s == "Language / 表示言語" or s == "Language / 言語"


func _scan_tree(root: Node, hits: Array[String]) -> void:
	if root == null:
		return
	if root is Window:
		var w := root as Window
		if _has_ja(w.title) and not _is_allowed_ja(w.title):
			hits.append("Window.title: " + w.title)
	if root is ConfirmationDialog:
		var cd := root as ConfirmationDialog
		for s in [cd.title, cd.dialog_text, cd.ok_button_text, cd.cancel_button_text]:
			if _has_ja(s) and not _is_allowed_ja(s):
				hits.append("ConfirmationDialog: " + s)
	if root is OptionButton:
		var ob := root as OptionButton
		for i in ob.item_count:
			var it := ob.get_item_text(i)
			if _has_ja(it) and not _is_allowed_ja(it):
				hits.append("OptionButton[%d]: %s" % [i, it])
			var tt := ob.get_item_tooltip(i)
			if _has_ja(tt) and not _is_allowed_ja(tt):
				hits.append("OptionButton.tooltip[%d]: %s" % [i, tt])
	elif root is MenuButton:
		var mb := root as MenuButton
		if _has_ja(mb.text) and not _is_allowed_ja(mb.text):
			hits.append("MenuButton.text: " + mb.text)
		var pop := mb.get_popup()
		if pop != null:
			_scan_popup(pop, hits)
	elif root is PopupMenu:
		_scan_popup(root as PopupMenu, hits)
	elif root is Button:
		var b := root as Button
		if _has_ja(b.text) and not _is_allowed_ja(b.text):
			hits.append("Button.text: " + b.text)
	elif root is Label:
		var l := root as Label
		if _has_ja(l.text) and not _is_allowed_ja(l.text):
			hits.append("Label.text: " + l.text)
	elif root is LineEdit:
		var le := root as LineEdit
		if _has_ja(le.placeholder_text) and not _is_allowed_ja(le.placeholder_text):
			hits.append("LineEdit.placeholder: " + le.placeholder_text)

	if root is Control:
		var ctrl := root as Control
		if _has_ja(ctrl.tooltip_text) and not _is_allowed_ja(ctrl.tooltip_text):
			hits.append("%s.tooltip: %s" % [ctrl.get_class(), ctrl.tooltip_text])

	for ch in root.get_children():
		_scan_tree(ch, hits)


func _scan_popup(pop: PopupMenu, hits: Array[String]) -> void:
	for i in pop.item_count:
		var txt := pop.get_item_text(i)
		if _has_ja(txt) and not _is_allowed_ja(txt):
			hits.append("PopupMenu[%s]: %s" % [pop.name, txt])


func _initialize() -> void:
	_ja_rx.compile("[\\x{3040}-\\x{30FF}\\x{4E00}-\\x{9FFF}\\x{FF00}-\\x{FFEF}]")

	_tmp_cfg = OS.get_temp_dir().path_join("vrmviewer_test_i18n_%d.json" % OS.get_process_id())
	var tmp_presets := OS.get_temp_dir().path_join("vrmviewer_test_presets_%d" % OS.get_process_id())
	OS.set_environment("VRMVIEWER_CONFIG", _tmp_cfg)
	OS.set_environment("VRMVIEWER_PRESETS_DIR", tmp_presets)
	OS.set_environment("VRMVIEWER_NO_UPDATE_CHECK", "1")
	OS.set_environment("VRMVIEWER_NO_SETTINGS", "1")

	# 1. Locale detection tests
	_check("locale ja -> ja", I18n.detect_system_lang("ja") == "ja")
	_check("locale ja_JP -> ja", I18n.detect_system_lang("ja_JP") == "ja")
	_check("locale ja-JP -> ja", I18n.detect_system_lang("ja-JP") == "ja")
	_check("locale en -> en", I18n.detect_system_lang("en") == "en")
	_check("locale en_US -> en", I18n.detect_system_lang("en_US") == "en")
	_check("locale fr_FR -> en", I18n.detect_system_lang("fr_FR") == "en")
	_check("locale zh_CN -> en", I18n.detect_system_lang("zh_CN") == "en")
	_check("locale ko_KR -> en", I18n.detect_system_lang("ko_KR") == "en")
	_check("locale empty -> en", I18n.detect_system_lang("") == "en" or OS.get_locale_language().to_lower() == "ja" or OS.get_environment("VRMVIEWER_LANG").to_lower().begins_with("ja"))

	# 2. Dictionary completeness & cleanliness
	var missing_help: Array[String] = []
	var ja_in_help: Array[String] = []
	for k in UiHelp.HELP.keys():
		if not I18nHelpEn.HELP.has(k):
			missing_help.append(str(k))
		else:
			var v := str(I18nHelpEn.HELP[k])
			if v.strip_edges() == "" or _has_ja(v):
				ja_in_help.append(str(k))
	_check("all UiHelp keys have English help", missing_help.is_empty(), ", ".join(missing_help))
	_check("all I18nHelpEn entries non-empty without Japanese", ja_in_help.is_empty(), ", ".join(ja_in_help))

	var ja_in_en: Array[String] = []
	for k in I18nEn.STRINGS.keys():
		var v := str(I18nEn.STRINGS[k])
		if v.strip_edges() == "" or (_has_ja(v) and not _is_allowed_ja(v)):
			ja_in_en.append(str(k) + " => " + v)
	_check("all I18nEn entries non-empty without Japanese", ja_in_en.is_empty(), ", ".join(ja_in_en))

	# 3. Core tables in English mode
	I18n.set_mode("en")
	var prop_ja: Array[String] = []
	for p in VrmProps.ORDER:
		var pname := I18n.t(str(VrmProps.PROPS[p].name))
		if _has_ja(pname):
			prop_ja.append(pname)
	_check("all props translated in en", prop_ja.is_empty(), ", ".join(prop_ja))

	var fx_ja: Array[String] = []
	for pid in PostEffects.PRESETS.keys():
		var arr: Array = PostEffects.PRESETS[pid]
		for idx in [0, 1]:
			var s := I18n.t(str(arr[idx]))
			if _has_ja(s):
				fx_ja.append(str(pid) + ":" + s)
	_check("all post-effect presets translated in en", fx_ja.is_empty(), ", ".join(fx_ja))

	var anim_ja: Array[String] = []
	for c in AnimCategory.ORDER:
		var cd := AnimCategory.category_display_name(c)
		if _has_ja(cd):
			anim_ja.append(cd)
	for nm in AnimCategory.NAMES.keys():
		var d := AnimCategory.display_name(str(nm))
		if _has_ja(d):
			anim_ja.append(d)
	for lbl in AnimCategory.LABELS.keys():
		var d2 := AnimCategory.display_name("female_" + str(lbl) + "_01")
		if _has_ja(d2):
			anim_ja.append(d2)
	_check("all animation categories & clip names translated in en", anim_ja.is_empty(), ", ".join(anim_ja))

	var light_ja: Array[String] = []
	for az in [-180.0, -90.0, -45.0, 0.0, 45.0, 90.0, 135.0, 180.0]:
		for el in [-30.0, 0.0, 30.0, 80.0]:
			var dd := LightingRig.describe_direction(az, el)
			if _has_ja(dd):
				light_ja.append(dd)
	_check("all light direction labels translated in en", light_ja.is_empty(), ", ".join(light_ja))

	# 4. Instantiate main scene & audit live UI tree in English (runs after _ready on first _process tick)
	_m = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(_m)


func _process(_delta: float) -> bool:
	if _phase != 0 or _m == null:
		return false
	_phase = 1
	var m := _m
	m.set_language_mode("en", false)
	var sw = m.settings_window
	_check("SettingsWindow built and title is English", sw != null and sw.title == "UtsushiMirror Settings", str(sw.title) if sw != null else "null")

	var dyn_ja: Array[String] = []
	for p in m.dynamic_lighting.list_presets():
		if _has_ja(str(p.name)) or _has_ja(str(p.description)):
			dyn_ja.append(str(p.id) + ": " + str(p.name))
	_check("all 13 dynamic lighting presets translated in en", dyn_ja.is_empty(), ", ".join(dyn_ja))

	var all_tabs := ["Model", "Tracking", "Expr", "Pose", "Props", "Camera", "Light", "Effects", "Window", "Output", "API/Config"]
	for tid in all_tabs:
		sw._select_tab(tid)
	sw._tab_tracking.update_live()
	sw._tab_expr.update_live()
	sw._tab_api.update_live()
	sw._refresh_recent_settings()
	sw._refresh_hdr_tracking()
	m._refresh_context_menu()

	var inst_a: Dictionary = sw.tracking_install_message({"script_found": false, "tracker_dir": "tracker"})
	var inst_b: Dictionary = sw.tracking_install_message({
		"script_found": true, "app_drive": "C:", "app_need_mb": 400, "app_free_mb": 100,
		"same_drive": false, "user_drive": "D:", "user_need_mb": 500, "user_free_mb": 100,
		"uv_found": false,
	})
	_check("tracking_install_message missing script has no Japanese", not _has_ja(str(inst_a.get("text", ""))))
	_check("tracking_install_message low space has no Japanese", not _has_ja(str(inst_b.get("text", ""))))

	var ui_hits: Array[String] = []
	_scan_tree(sw, ui_hits)
	if m._overlay_layer != null:
		_scan_tree(m._overlay_layer, ui_hits)
	if m._context_menu != null:
		_scan_tree(m._context_menu, ui_hits)
	_check("zero Japanese strings remain in live English UI tree", ui_hits.is_empty(), "\n  ".join(ui_hits.slice(0, 20)))

	# 5. Live language switching preserves active tab & config
	sw._select_tab("Camera")
	m.set_language_mode("ja", true)
	_check("switched back to ja updates title", sw.title == "うつしみらー 設定", sw.title)
	_check("active tab preserved across ja switch", sw._active_tab_id == "Camera", sw._active_tab_id)

	m.set_language_mode("en", true)
	_check("switched back to en updates title", sw.title == "UtsushiMirror Settings", sw.title)
	_check("active tab preserved across en switch", sw._active_tab_id == "Camera", sw._active_tab_id)

	var cfg_dict: Dictionary = m.build_config_dict()
	_check("config saves language mode", str(cfg_dict.get("language", "")) == "en")
	m.set_language_mode("ja", false)
	m._apply_config_dict({"language": "en"})
	_check("config restores language mode", m.language_mode == "en" and I18n.lang() == "en")

	m.queue_free()
	if _tmp_cfg != "" and FileAccess.file_exists(_tmp_cfg):
		DirAccess.remove_absolute(_tmp_cfg)

	print("ALL PASSED" if _ok else "SOME FAILED")
	quit(0 if _ok else 1)
	return true
