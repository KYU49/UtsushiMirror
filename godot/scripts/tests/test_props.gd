extends SceneTree
## 手に持つ小物の確認。サンプルのモデルに 1 つずつ持たせて撮り、手と小物が離れていないか・決まりが効くかを見る。
## 実行: VRMVIEWER_CONFIG=<一時ファイル> godot --path godot -s res://scripts/tests/test_props.gd
## 画像: out/props/*.png (一覧は sheet.png)
var _m: Node
var _f := 0
var _ok := true
var _out := ""
var _jobs: Array = []
var _i := -1
var _wait := 0
var _shots: Array = []


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	_m = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(_m)
	_out = ProjectSettings.globalize_path("res://../out/props").simplify_path()
	DirAccess.make_dir_recursive_absolute(_out)
	# [名前, 小物, 手, トラッキングの腕 (正規化した回転の度数) or {}, 動き]
	var raised := {
		"rightUpperArm": Vector3(0, 0, 62), "rightLowerArm": Vector3(0, 75, 0), "rightHand": Vector3(40, 0, 25),
	}
	_jobs = [
		["mic", "mic", "right", {}, ""],
		["stand_mic", "stand_mic", "right", {}, ""],
		["phone", "phone", "right", {}, ""],
		["phone2", "phone2", "right", {}, ""],
		["controller", "controller", "right", {}, ""],
		["coffee", "coffee", "right", {}, ""],
		["can_left", "can", "left", {}, ""],
		["glass", "glass", "right", {}, ""],
		["coffee_drink", "coffee", "right", {}, "drink"],
		["can_tracked", "can", "right", raised, ""],
		["mic_tracked", "mic", "right", raised, ""],
	]


func _process(_d: float) -> bool:
	_f += 1
	if _f == 5:
		var r: Dictionary = _m.load_vrm(ProjectSettings.globalize_path("res://../assets/samples/Seed-san.vrm"))
		_check("モデルを読み込める", r.get("ok", false))
		_m.camera_rig.apply_params({"distance": 1.25, "target": [0.0, 1.15, 0.0], "yaw_deg": 22.0, "pitch_deg": 4.0})
		return false
	if _f < 20:
		return false
	if _wait > 0:
		_wait -= 1
		if _wait == 0:
			_finish_job()
		return false
	_i += 1
	if _i >= _jobs.size():
		_m.set_prop("")
		_make_sheet()
		print("TEST_PROPS_RESULT=", "PASS" if _ok else "FAIL")
		return true
	var job: Array = _jobs[_i]
	var vrm = _m.current_vrm
	vrm.vmc_bone_overrides.clear()
	for b in (job[3] as Dictionary).keys():
		var e: Vector3 = job[3][b]
		vrm.vmc_bone_overrides[b] = Quaternion.from_euler(Vector3(deg_to_rad(e.x), deg_to_rad(e.y), deg_to_rad(e.z)))
	_m.set_prop(str(job[1]), str(job[2]))
	_wait = 50
	if str(job[4]) == "drink":
		_wait = 140
		_m.prop_action("drink")
	return false


func _finish_job() -> void:
	var job: Array = _jobs[_i]
	var vrm = _m.current_vrm
	var props = vrm.props
	var node: Node3D = props._node
	_check("%s: 小物が出る" % job[0], node != null and node.visible)
	if node != null:
		var h := str(job[2])
		var kind := str(props.PROPS[str(job[1])].kind)
		var hands := ["left", "right"] if kind == "two" else ([h] if kind == "single" else [])
		for s in hands:
			var root_inv: Transform3D = vrm.global_transform.affine_inverse()
			var wr: Vector3 = root_inv * vrm.humanoid.get_bone_world_transform(s + "Hand").origin
			var d := wr.distance_to(node.position)
			print("  %s %s hand-prop %.3f" % [job[0], s, d])
			_check("%s: %s の手と小物が近い" % [job[0], s], d < 0.16)
		if str(job[1]) in ["can", "coffee", "glass"] and str(job[4]) == "":
			var upd: float = node.basis.y.normalized().dot(Vector3.UP)
			print("  up dot %.3f" % upd)
			_check("%s: 飲み口が上を向く" % job[0], upd > 0.97)
		if str(job[0]) == "coffee_drink":
			pass
		if str(job[1]) == "stand_mic":
			_check("スタンドの底が床にある", absf(node.position.y) < 0.03)
	var img: Image = get_root().get_texture().get_image()
	img.save_png(_out.path_join(str(job[0]) + ".png"))
	_shots.append([str(job[0]), img])


func _make_sheet() -> void:
	if _shots.is_empty():
		return
	var w := 380
	var h := 420
	var cols := 4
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
