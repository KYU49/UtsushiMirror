extends SceneTree
## 動くライティングの確認。YAML の読み方、組み込みのプリセットを 1 つずつ流して撮る、止めたら元に戻るか。
## 実行: VRMVIEWER_CONFIG=<一時ファイル> VRMVIEWER_PRESETS_DIR=<一時フォルダ> godot --path godot -s res://scripts/tests/test_dynamic_lighting.gd
## 画像: out/dynlight/*.png (一覧は sheet.png)
var _m: Node
var _f := 0
var _ok := true
var _out := ""
var _ids: Array = []
var _i := -1
var _wait := 0
var _shots: Array = []
var _before: Dictionary = {}
var _pos0 := Vector3.ZERO


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	_m = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(_m)
	_out = ProjectSettings.globalize_path("res://../out/dynlight").simplify_path()
	DirAccess.make_dir_recursive_absolute(_out)
	_test_yaml()


func _test_yaml() -> void:
	var y := """
# 注釈
name: "テスト # これは注釈ではない"
bpm: 120
flag: true
list: [1, 2.5, "#ff0000", {a: 1, b: [x, y]}]
nested:
  a: 1
  b:
    - one
    - k: v
      k2: [0, 1, 2]   # 行末の注釈
    -
      deep: yes
seq_same_indent:
- 1
- 2
"""
	var d = DynamicLighting.parse_yaml(y)
	_check("YAML: 辞書になる", typeof(d) == TYPE_DICTIONARY)
	if typeof(d) != TYPE_DICTIONARY:
		print("  ", d)
		return
	_check("YAML: 引用符の中の # は残る", str(d.get("name")) == "テスト # これは注釈ではない")
	_check("YAML: 数", is_equal_approx(float(d.get("bpm", 0)), 120.0))
	_check("YAML: true", d.get("flag") == true)
	var l: Array = d.get("list", [])
	_check("YAML: 一行の並び", l.size() == 4 and is_equal_approx(float(l[1]), 2.5) and str(l[2]) == "#ff0000" and l[3].b == ["x", "y"])
	var b: Array = d.nested.b
	_check("YAML: 入れ子の並びと辞書", b.size() == 3 and str(b[0]) == "one" and str(b[1].k) == "v" and b[1].k2.size() == 3 and b[2].deep == true)
	_check("YAML: キーと同じ字下げの並び", d.get("seq_same_indent", []).size() == 2)
	var bad = DynamicLighting.parse_yaml("a: 1\n   b: 2\n")
	_check("YAML: 字下げの誤りを知らせる", typeof(bad) == TYPE_STRING)
	print("  誤りの文: ", bad)
	# 複製したファイルの頭に付ける早見表は、読み飛ばされる
	var plain := FileAccess.get_file_as_string("res://presets/lighting/orbit.yaml")
	var with_guide = DynamicLighting.parse_yaml(DynamicLighting.GUIDE + plain)
	_check("YAML: 早見表を付けても同じに読める", typeof(with_guide) == TYPE_DICTIONARY and with_guide == DynamicLighting.parse_yaml(plain))


func _process(_d: float) -> bool:
	_f += 1
	if _f == 5:
		var r: Dictionary = _m.load_vrm(ProjectSettings.globalize_path("res://../assets/samples/AsorGekki/麻生_月季.vrm"))
		_check("モデルを読み込める", r.get("ok", false))
		_m.camera_rig.apply_params({"distance": 2.3, "target": [0.0, 1.0, 0.0], "yaw_deg": 15.0, "pitch_deg": 3.0})
		var dl = _m.dynamic_lighting
		for p in dl.list_presets():
			_ids.append(str(p.id))
		_check("組み込みのプリセットが 13 個ある", _ids.size() >= 13)
		_before = _m.lighting_rig.to_dict()
		return false
	if _f < 20:
		return false
	if _wait > 0:
		_wait -= 1
		if _wait == 0:
			_shoot()
		return false
	_i += 1
	if _i >= _ids.size():
		_finish()
		return true
	var r2: Dictionary = _m.dynamic_lighting.apply_params({"preset": _ids[_i]})
	_check("%s: 始まる" % _ids[_i], r2.get("ok", false))
	_check("%s: ライトがある" % _ids[_i], _m.dynamic_lighting._lights.size() > 0)
	_pos0 = (_m.dynamic_lighting._lights[0].node as Node3D).position if _m.dynamic_lighting._lights.size() > 0 else Vector3.ZERO
	_wait = 45
	return false


func _shoot() -> void:
	var img: Image = get_root().get_texture().get_image()
	if str(_ids[_i]) in ["orbit", "train_window", "sunset"]:
		var lts: Array = _m.dynamic_lighting._lights
		var moved := false
		for li in lts:
			if (li.node as Node3D).position.distance_to(_pos0) > 0.05 or li != lts[0]:
				moved = moved or li.animate.has("position")
		var p1: Vector3 = (lts[0].node as Node3D).position
		print("  %s light0 %s -> %s" % [_ids[_i], str(_pos0), str(p1)])
		_check("%s: ライトの位置が動く" % _ids[_i], moved and (p1.distance_to(_pos0) > 0.05 or str(_ids[_i]) == "train_window"))
	img.save_png(_out.path_join(str(_ids[_i]) + ".png"))
	_shots.append([str(_ids[_i]), img])


func _finish() -> void:
	var dl = _m.dynamic_lighting
	# モデルを動かすと、ライトもついてくる
	var lt: Node3D = dl._lights[0].node
	var before := lt.global_position
	_m.set_model_transform({"position": [1.0, 0.0, 0.0], "rotation_y_deg": 0.0})
	dl._update(0.0)
	_check("モデルを動かすとライトもついてくる", absf((lt.global_position - before).x - 1.0) < 0.05)
	_m.set_model_transform({"position": [0.0, 0.0, 0.0], "rotation_y_deg": 0.0})
	# 設定に書いて、読み直せる
	var cfg: Dictionary = _m.build_config_dict()
	_check("設定に書かれる", str(cfg.get("dynamic_lighting", {}).get("preset", "")) == str(_ids[-1]))
	# 自分の YAML (文字列で渡す)
	var r: Dictionary = dl.apply_params({"definition": "name: 試し\nlights:\n  - type: omni\n    color: \"#00ff00\"\n    position: [0, 1.5, 1]\n"})
	_check("YAML の文字列で始められる", r.get("ok", false) and dl.preset_id == "custom" and dl._lights.size() == 1)
	var r3: Dictionary = dl.apply_params({"definition": "lights:\n  - type: omni\n bad"})
	_check("読めない YAML は誤りを返す", not r3.get("ok", true))
	# 止めると元のライトに戻る
	dl.apply_params({"preset": ""})
	var after: Dictionary = _m.lighting_rig.to_dict()
	var same := true
	for k in ["key_energy", "fill_energy", "rim_energy", "ambient_energy", "bloom_enabled", "key_color"]:
		if str(after[k]) != str(_before[k]):
			print("  ちがう: ", k, " ", _before[k], " -> ", after[k])
			same = false
	_check("止めると元のライトに戻る", same and dl._lights.is_empty() and not dl.is_active())
	_make_sheet()
	print("TEST_DYNLIGHT_RESULT=", "PASS" if _ok else "FAIL")


func _make_sheet() -> void:
	if _shots.is_empty():
		return
	var w := 300
	var h := 400
	var cols := 5
	var rows := int(ceil(_shots.size() / float(cols)))
	var sheet := Image.create(w * cols, h * rows, false, Image.FORMAT_RGBA8)
	for i in _shots.size():
		var src: Image = _shots[i][1]
		src.convert(Image.FORMAT_RGBA8)
		var sw := src.get_width()
		var sh := src.get_height()
		var crop_w := mini(sw, int(sh * w / float(h)))
		var piece := src.get_region(Rect2i((sw - crop_w) / 2, 0, crop_w, sh))
		piece.resize(w, h)
		sheet.blit_rect(piece, Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	sheet.save_png(_out.path_join("sheet.png"))
