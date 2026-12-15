extends RefCounted

const ConfigManagerScript := preload("res://scripts/core/config_manager.gd")
const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const I18n := preload("res://scripts/core/i18n.gd")

var _loaded: bool = false
var _text_edit: TextEdit
var _set_open: Callable


func build(_win, vb: VBoxContainer, collapsible: bool = false, start_open: bool = true) -> void:
	var c: Dictionary = UiWidgets.card(vb, "ライセンス・オープンソースクレジット", collapsible, start_open)
	_set_open = c["set_open"]
	UiWidgets.note(c["body"], "本ソフトウェアが利用しているエンジン・同梱アセット・OSS ライブラリのライセンス表記です。")
	_text_edit = TextEdit.new()
	_text_edit.editable = false
	_text_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_text_edit.custom_minimum_size = Vector2(0, 360 if collapsible else 560)
	_text_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text_edit.text = I18n.t("（開くとライセンス情報を読み込みます）")
	c["body"].add_child(_text_edit)
	if collapsible:
		for ch in (c["header"] as Node).get_children():
			if ch is Button:
				(ch as Button).pressed.connect(func():
					if c["body"].visible:
						ensure_loaded()
				)


func open_and_load() -> void:
	if _set_open.is_valid():
		_set_open.call(true)
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded or _text_edit == null:
		return
	_loaded = true
	_text_edit.text = _build_license_text()


func sync(_st: Dictionary) -> void:
	if not _loaded and _text_edit != null and _text_edit.is_visible_in_tree():
		ensure_loaded()


static func _build_license_text() -> String:
	var parts := PackedStringArray()
	var vrm_lic_candidates := [
		ConfigManagerScript.get_app_root_dir().path_join("VRM-model_license.md"),
		ProjectSettings.globalize_path("res://../VRM-model_license.md"),
	]
	for p in vrm_lic_candidates:
		if FileAccess.file_exists(p):
			parts.append(
				"[同梱VRMモデル 利用規約 / Bundled VRM Model Terms of Use (VRM-model_license.md)]\n"
				+ FileAccess.get_file_as_string(p).strip_edges()
			)
			break

	var candidates := [
		ConfigManagerScript.get_app_root_dir().path_join("assets/licenses/THIRD_PARTY_NOTICES.txt"),
		ProjectSettings.globalize_path("res://../assets/licenses/THIRD_PARTY_NOTICES.txt"),
	]
	for p in candidates:
		if FileAccess.file_exists(p):
			parts.append(FileAccess.get_file_as_string(p).strip_edges())
			break

	parts.append("\n================================================================\n[Godot Engine License]\n")
	parts.append(Engine.get_license_text().strip_edges())

	var comps := Engine.get_copyright_info()
	if not comps.is_empty():
		parts.append("\n================================================================\n[Godot Engine Built-in Components]\n")
		for comp in comps:
			if typeof(comp) != TYPE_DICTIONARY:
				continue
			var cname := str(comp.get("name", ""))
			var p_arr: Array = comp.get("parts", [])
			var lics := PackedStringArray()
			for p in p_arr:
				if typeof(p) == TYPE_DICTIONARY and p.has("license"):
					lics.append(str(p["license"]))
			parts.append("- %s (%s)" % [cname, ", ".join(lics)])
	return "\n\n".join(parts)
