extends SceneTree

## モデルの情報ウィンドウ: 数え方、利用条件の表示 (VRM 0.x / 1.0)、サービスの上限との照合、開く・閉じる。
## 実行: godot --headless --path godot -s res://scripts/tests/test_model_info.gd
## 絵も保存する: TEST_OUT_DIR=<フォルダ> を付けて、--headless なしで動かす。

const Inspector := preload("res://scripts/vrm/vrm_inspector.gd")
const Limits := preload("res://scripts/vrm/vrm_service_limits.gd")
const GlbReader := preload("res://scripts/vrm/glb_reader.gd")
const BundledModels := preload("res://scripts/core/bundled_models.gd")
const InfoWindow := preload("res://scripts/ui/model_info_window.gd")
const UiHelp := preload("res://scripts/ui/ui_help.gd")
const I18n := preload("res://scripts/core/i18n.gd")
const I18nEn := preload("res://scripts/core/i18n_en.gd")

## GLB の JSON を Python で別に数えた値
const EXPECTED := {
	"MikagamiEi": {"triangles": 84874, "vertices": 60260, "submeshes": 13, "meshes": 7, "skinned_meshes": 7, "basic_meshes": 0, "materials": 11, "nodes": 130, "bones": 123, "springs": 19, "spring_joints": 61, "spring_colliders": 22, "textures": 7, "blend_shapes": 26, "file_bytes": 50692956},
	"MikagamiSho": {"triangles": 86473, "vertices": 58486, "submeshes": 12, "meshes": 10, "materials": 5, "nodes": 102, "bones": 92, "springs": 10, "spring_joints": 37, "spring_colliders": 1, "textures": 5, "blend_shapes": 26, "file_bytes": 38920172},
	"UzukiMira": {"triangles": 86701, "vertices": 60798, "submeshes": 26, "meshes": 20, "materials": 11, "nodes": 301, "bones": 281, "springs": 51, "spring_joints": 196, "spring_colliders": 128, "textures": 9, "blend_shapes": 28, "file_bytes": 26979804},
	"AsorGekki": {"triangles": 87184, "vertices": 59502, "submeshes": 14, "meshes": 11, "materials": 6, "nodes": 176, "bones": 165, "springs": 30, "spring_joints": 110, "spring_colliders": 48, "textures": 6, "blend_shapes": 26, "file_bytes": 19454228},
}

var _m: Node
var _f := 0
var _ok := true
var _cfg := ""
var _out := ""


func _check(label: String, cond: bool, detail: String = "") -> void:
	print(("PASS " if cond else "FAIL ") + label + ((" :: " + detail) if not cond and detail != "" else ""))
	_ok = _ok and cond


func _initialize() -> void:
	_out = OS.get_environment("TEST_OUT_DIR")
	_cfg = OS.get_temp_dir().path_join("vrmviewer_test_model_info_%d.json" % OS.get_process_id())
	OS.set_environment("VRMVIEWER_CONFIG", _cfg)
	OS.set_environment("VRMVIEWER_NO_UPDATE_CHECK", "1")
	OS.set_environment("VRMVIEWER_NO_SETTINGS", "1")
	OS.set_environment("VRMVIEWER_LANG", "ja")
	_m = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(_m)


func _process(_d: float) -> bool:
	_f += 1
	if _f == 1:
		_test_counts()
		_test_images()
		_test_vrm0()
		_test_limits()
		_test_translations()
	elif _f == 6:
		_test_window()
	elif _f == 10:
		_test_follow()
		if _out != "":
			_shots()
		else:
			_finish()
	return false


func _finish() -> void:
	_m.free()
	if FileAccess.file_exists(_cfg):
		DirAccess.remove_absolute(_cfg)
	print("TEST_MODEL_INFO_RESULT=" + ("PASS" if _ok else "FAIL"))
	quit(0 if _ok else 1)


func _path(id: String) -> String:
	for e in BundledModels.list_bundled_models():
		if str(e.get("id", "")) == id:
			return str(e["vrm_path"])
	return ""


func _test_counts() -> void:
	for id: String in EXPECTED:
		var r: Dictionary = Inspector.inspect(_path(id))
		_check("%s: 読める" % id, r.get("ok", false), str(r.get("error", "")))
		if not r.get("ok", false):
			continue
		var bad := PackedStringArray()
		for k: String in EXPECTED[id]:
			if r["stats"].get(k) != EXPECTED[id][k]:
				bad.append("%s=%s (正解 %s)" % [k, r["stats"].get(k), EXPECTED[id][k]])
		_check("%s: 数が Python で数えた値と同じ" % id, bad.is_empty(), ", ".join(bad))
		var h: float = r["stats"].get("size", Vector3.ZERO).y
		_check("%s: 身長が人の範囲 (%.2f m)" % [id, h], h > 1.2 and h < 2.2)
	_check("ないファイルはエラーを返す", not Inspector.inspect("Z:/no_such_file.vrm").get("ok", true))


## 見出しから読んだ画像の大きさが、画像を本当に展開した大きさと同じか
func _test_images() -> void:
	for id: String in ["UzukiMira", "MikagamiEi"]:
		var st: Dictionary = Inspector.inspect(_path(id))["stats"]
		var g: Dictionary = GlbReader.read_glb(_path(id))
		var j: Dictionary = g["json"]
		var thumb := int(j["extensions"]["VRMC_vrm"]["meta"]["thumbnailImage"])
		var px := 0
		var side := 0
		for i in j["images"].size():
			if i == thumb:
				continue
			var v: Dictionary = j["bufferViews"][int(j["images"][i]["bufferView"])]
			var o := int(v.get("byteOffset", 0))
			var data: PackedByteArray = g["bin"].slice(o, o + int(v["byteLength"]))
			var img := Image.new()
			if j["images"][i]["mimeType"] == "image/png":
				img.load_png_from_buffer(data)
			else:
				img.load_jpg_from_buffer(data)
			px += img.get_width() * img.get_height()
			side = maxi(side, maxi(img.get_width(), img.get_height()))
		_check("%s: 画像の合計画素数が展開した画像と同じ" % id, st.get("texture_pixels") == px, "%s / %d" % [st.get("texture_pixels"), px])
		_check("%s: 最大の辺が展開した画像と同じ" % id, st.get("texture_max_side") == side)
		_check("%s: 形式が PNG と JPEG" % id, st.get("texture_kinds") == ["JPEG", "PNG"], str(st.get("texture_kinds")))


func _vrm0() -> Dictionary:
	return {
		"accessors": [
			{"count": 30, "min": [-0.5, 0, -0.1], "max": [0.5, 1.5, 0.1]},
			{"count": 60}, {"count": 6},
		],
		"meshes": [
			{"primitives": [
				{"attributes": {"POSITION": 0}, "indices": 1, "targets": [{}, {}, {}]},
				{"attributes": {"POSITION": 0}, "indices": 2, "mode": 5, "targets": [{}, {}, {}]},
			]},
			{"primitives": [{"attributes": {"POSITION": 0}}]},
		],
		"nodes": [
			{"mesh": 0, "skin": 0}, {"mesh": 1}, {"mesh": 1, "translation": [0, 0.5, 0]},
			{"children": [4, 5]}, {"children": [6]}, {}, {}, {},
		],
		"skins": [{"joints": [3, 4, 5]}, {"joints": [4, 5, 6]}],
		"materials": [{}, {}],
		"images": [{}, {}], "textures": [{"source": 1}],
		"extensions": {"VRM": {
			"meta": {
				"title": "旧モデル", "author": "", "allowedUserName": "ExplicitlyLicensedPerson",
				"violentUssageName": "Disallow", "sexualUssageName": "Disallow", "commercialUssageName": "Allow",
				"licenseName": "CC_BY_NC", "texture": 0, "otherPermissionUrl": "https://example.com/terms",
			},
			"humanoid": {"humanBones": [{"bone": "hips", "node": 3}, {"bone": "spine", "node": -1}]},
			"blendShapeMaster": {"blendShapeGroups": [{}, {}]},
			"secondaryAnimation": {
				"boneGroups": [{"bones": [3]}, {"bones": [4, 7]}],
				"colliderGroups": [{"colliders": [{}, {}]}, {"colliders": [{}]}],
			},
		}},
	}


func _test_vrm0() -> void:
	var st: Dictionary = Inspector.inspect_gltf(_vrm0())["stats"]
	var want := {
		"vrm_version": "0.x",
		"triangles": 20 + 4 + 10 + 10, # 三角形の並び、帯、番号なしを 2 か所に置く
		"vertices": 30 * 3, "submeshes": 4, "skinned_meshes": 1, "basic_meshes": 2,
		"bones": 4, "expressions": 2, "blend_shapes": 3,
		"springs": 3, "spring_joints": 5, "spring_colliders": 3, # 揺れる骨は 3・4・5・6・7 で、重なりは 1 回
		"textures": 1, "human_bones": ["hips"],
	}
	for k: String in want:
		_check("VRM 0.x: %s" % k, st.get(k) == want[k], "%s / %s" % [st.get(k), want[k]])
	_check("VRM 0.x: 置き場所も入れた高さ", is_equal_approx(st["size"].y, 2.0), str(st["size"]))
	_check("調べられない画像があるときは、大きさを出さない", not st.has("texture_pixels") and not st.has("texture_max"))


func _cell(res: Dictionary, key: String, service: String) -> Dictionary:
	for r: Dictionary in res["rows"]:
		if r["key"] == key:
			return r["cells"].get(service, {})
	return {}


func _service(res: Dictionary, id: String) -> Dictionary:
	for s: Dictionary in res["services"]:
		if s["id"] == id:
			return s
	return {}


func _test_limits() -> void:
	_check("上限ちょうどは収まる", Limits.rank_of(32000, Limits.VRC_PC["triangles"]) == 0)
	_check("1 つ超えると次のランク", Limits.rank_of(32001, Limits.VRC_PC["triangles"]) == 1)
	_check("Poor を超えると Very Poor", Limits.rank_of(70001, Limits.VRC_PC["triangles"]) == 4)
	_check("大きさは 1 辺でも超えたら次のランク", Limits.rank_of(Vector3(1, 3, 1), Limits.VRC_PC["size"]) == 1)
	_check("3 桁ごとの区切り", Limits.commas(1234567) == "1,234,567" and Limits.commas(999) == "999")

	var all_bones: Array = Inspector.REQUIRED_BONES_COMMON.duplicate()
	var small := {
		"vrm_version": "1.0", "triangles": 7000, "submeshes": 1, "materials": 1, "nodes": 80, "bones": 60,
		"skinned_meshes": 1, "basic_meshes": 0, "springs": 0, "spring_joints": 0, "spring_colliders": 0, "constraints": 0,
		"texture_pixels": 1024 * 1024, "texture_pixels_alpha": 0, "texture_max_side": 1024, "texture_kinds": ["PNG"],
		"size": Vector3(1.5, 1.6, 0.4), "file_bytes": 5 * Limits.MB, "human_bones": all_bones,
	}
	var r: Dictionary = Limits.evaluate(small)
	_check("軽いモデルは VRChat のどちらも Excellent", _service(r, "vrc_pc")["rank"] == "Excellent" and _service(r, "vrc_mobile")["rank"] == "Excellent")
	_check("軽いモデルは cluster に収まる", _service(r, "cluster")["level"] == "ok")
	_check("VRM 1.0 は Vket Cloud で使えない", _cell(r, "vrm_version", "vket")["level"] == "over")
	small["vrm_version"] = "0.x"
	r = Limits.evaluate(small)
	_check("VRM 0.x の cluster は chest と neck も要る", _cell(r, "missing_bones", "cluster")["level"] == "over")
	small["human_bones"] = all_bones + ["chest", "neck"]
	small["triangles"] = 80001
	r = Limits.evaluate(small)
	_check("VRM 0.x の cluster は、ポリゴンが多くても超過ではなく自動で削減", _cell(r, "triangles", "cluster")["level"] == "warn" and _service(r, "cluster")["over"] == 0)
	small["triangles"] = 50000
	small["file_bytes"] = 30 * Limits.MB
	r = Limits.evaluate(small)
	_check("Vket Cloud は 50,000 ちょうどで表示されない所がある", _cell(r, "triangles", "vket")["level"] == "warn")
	_check("Vket Cloud は 30 MB ちょうどで超過", _cell(r, "file_bytes", "vket")["level"] == "over")

	var mira: Dictionary = Limits.evaluate(Inspector.inspect(_path("UzukiMira"))["stats"])
	_check("卯月ミラ: cluster はポリゴンと描画の数の 2 項目が超過", _service(mira, "cluster")["over"] == 2, str(_service(mira, "cluster")))
	_check("卯月ミラ: VRChat PC は Very Poor", _service(mira, "vrc_pc")["rank"] == "Very Poor")
	_check("卯月ミラ: 骨 281 本は PC で Poor、モバイルで Very Poor", _cell(mira, "bones", "vrc_pc")["note"] == "Poor" and _cell(mira, "bones", "vrc_mobile")["note"] == "Very Poor")


func _test_translations() -> void:
	var need: Array = ["名前なし", "指定なし", "このモデル", "上限内", "%d 項目が超過", "自動で削減", "自動で縮小", "表示されない所あり", "VRChat モバイル"]
	for r: Array in Limits.ROWS:
		need.append(r[1])
	for t: Dictionary in [InfoWindow.AVATAR_V1, InfoWindow.COMMERCIAL_V1, InfoWindow.CREDIT_V1, InfoWindow.MODIFY_V1, InfoWindow.AVATAR_V0, InfoWindow.ALLOW_V0, InfoWindow.LICENSE_V0]:
		for e: Array in t.values():
			need.append(e[0])
	var missing := need.filter(func(x: String) -> bool: return not I18nEn.STRINGS.has(x))
	_check("英語の文がそろっている", missing.is_empty(), str(missing))
	for h: String in ["利用条件", "モデルの規模", "サービスの上限"]:
		_check("「?」の説明がある: " + h, UiHelp.HELP.has(h))
	_check("「?」の確認日が表と同じ", str(UiHelp.HELP["サービスの上限"]).contains(Limits.CHECKED_ON))


func _texts(n: Node, out: PackedStringArray) -> PackedStringArray:
	if n is Label or n is Button:
		out.append(n.text)
	for c in n.get_children():
		_texts(c, out)
	return out


func _click(l: Label) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	l.gui_input.emit(ev)


func _test_follow() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var w = _m.settings_window._tab_handlers["Model"]._info_win
	_check("開いたままモデルを替えると中身も替わる", w.visible and w.shown_path == _path("AsorGekki"), w.shown_path)


func _test_window() -> void:
	var sw = _m.settings_window
	var tab = sw._tab_handlers["Model"]
	sw._select_tab("Model")
	_check("モデルがないときは、クリックできる色にしない", not tab._lbl_meta.has_theme_color_override("font_color"))
	_click(tab._lbl_meta)
	_check("モデルがないときは、押しても開かない", tab._info_win == null)
	_m.load_bundled_vrm(_path("UzukiMira"))
	sw._on_state_changed()
	_check("モデルがあると、クリックできる色と案内になる", tab._lbl_meta.has_theme_color_override("font_color") and tab._lbl_meta.text.contains("詳しい情報を見る"), tab._lbl_meta.text)
	sw.visible = true
	_click(tab._lbl_meta)
	_check("クリックで情報が入る", tab._info_win != null and tab._info_win.shown_path == _path("UzukiMira"))
	var t := "\n".join(_texts(tab._info_win, PackedStringArray()))
	for s in ["卯月ミラ", "KYU", "作者が個別に許可した人だけ", "86,701", "× 72,000", "ライセンスの本文"]:
		_check("ウィンドウに出る: " + s, t.contains(s))
	if DisplayServer.get_name() != "headless":
		_check("ウィンドウが見える", tab._info_win.visible)
		_m.load_bundled_vrm(_path("AsorGekki"))

	# VRM 0.x・未設定・英語
	var w := InfoWindow.new()
	_m.add_child(w)
	w.show_info(Inspector.inspect_gltf(_vrm0()))
	t = "\n".join(_texts(w, PackedStringArray()))
	for s in ["旧モデル", "指定なし", "CC BY-NC (作者名の表示が必要・非営利だけ)", "https://example.com/terms", "自動で削減"]:
		_check("VRM 0.x の表示: " + s, t.contains(s) == (s != "自動で削減"))
	w.show_info(Inspector.inspect_gltf({"extensions": {"VRMC_vrm": {"meta": {}}}}))
	t = "\n".join(_texts(w, PackedStringArray()))
	_check("何も書かれていない VRM 1.0 は、規格の意味で出す", t.contains("名前なし") and t.contains("作者だけ (指定なし)") and t.contains("禁止 (指定なし)"))
	I18n.set_mode("en")
	var v0 := _vrm0()
	v0["extensions"]["VRM"]["meta"]["title"] = "Old"
	var rx := RegEx.create_from_string("[\\x{3040}-\\x{30FF}\\x{4E00}-\\x{9FFF}]")
	for g: Dictionary in [v0, {"extensions": {"VRMC_vrm": {"meta": {}}}}]:
		w.show_info(Inspector.inspect_gltf(g))
		t = w.title + "\n" + "\n".join(_texts(w, PackedStringArray()))
		_check("英語の表示に日本語が残らない", rx.search(t) == null, t)
	I18n.set_mode("ja")
	w.free()


# ---- 目で確かめる絵

func _snap(win: Window, file: String) -> void:
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	win.get_texture().get_image().save_png(_out.path_join(file))


func _shots() -> void:
	var sw = _m.settings_window
	var tab = sw._tab_handlers["Model"]
	await _snap(sw, "tab.png")
	var w = tab._info_win
	var sc: ScrollContainer = w._scroll
	for i in 3:
		sc.scroll_vertical = i * 760
		await _snap(w, "info_%d.png" % i)
	var m := {
		"name": "とても長いモデルの名前がそのまま入っていて一行には収まらない場合の見え方を確かめるためのモデル Very Long Avatar Name Edition 2026",
		"authors": ["長い名前の作者その一", "SecondAuthorWithAnExtremelyLongNameThatHasNoSpacesAtAllToBreakTheLineAnywhereInTheLabelxxxxxxxxxxxxxxxxxxxx"],
		"thirdPartyLicenses": "素材の利用条件。".repeat(60),
		"licenseUrl": "https://example.com/" + "very-long-path/".repeat(12),
		"extras": {"licenseText": "本文の行です。\n".repeat(30)},
	}
	w.size = w.min_size
	var info: Dictionary = Inspector.inspect(_path("MikagamiEi"))
	info["meta"] = m
	w.show_info(info)
	await _snap(w, "small_long_0.png")
	sc.scroll_vertical = 100000
	await _snap(w, "small_long_1.png")
	w.show_info(Inspector.inspect_gltf(_vrm0()))
	await _snap(w, "small_vrm0.png")
	I18n.set_mode("en")
	w.show_info(info)
	for i in 2:
		await process_frame
	sc.scroll_vertical = 100000
	await _snap(w, "small_en.png")
	_m.unload_vrm()
	for i in 3:
		await process_frame
	_check("モデルを外すと閉じる", not w.visible)
	_finish()
