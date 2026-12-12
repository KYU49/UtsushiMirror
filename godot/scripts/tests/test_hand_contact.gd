extends SceneTree
## 拍手・祈るで、体型によらず両手のひらが合わさるか (vrm_hand_contact.gd) を確かめる。
## 同梱のモデルの肩幅と腕の長さを変えて試す。
## 実行: godot --headless --path godot -s res://scripts/tests/test_hand_contact.gd
const L := preload("res://scripts/vrm/vrm_loader.gd")
const V := preload("res://scripts/vrm/vrma_loader.gd")
const HC := preload("res://scripts/vrm/vrm_hand_contact.gd")
const CLIPS := ["female_cheer_clap_01", "male_cheer_clap_01", "female_pose_pray_01", "male_pose_pray_01"]
const DT := 1.0 / 60.0
var _ok := true


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	for body in [["そのまま", 1.0, 1.0], ["肩幅1.5倍", 1.5, 1.0], ["肩幅0.6倍", 0.6, 1.0], ["腕1.4倍", 1.0, 1.4], ["腕0.65倍", 1.0, 0.65]]:
		for model in ["Seed-san", "VRM1_Constraint_Twist_Sample"]:
			var rt = _load(model, body[1], body[2])
			for c in CLIPS:
				_test_contact("%s %s %s" % [model, body[0], c], rt, c)
			rt.free()
	_test_smooth()
	_test_off()
	print("TEST_HAND_CONTACT_RESULT=", "PASS" if _ok else "FAIL")
	quit(0 if _ok else 1)


func _load(model: String, shoulder: float, arm: float):
	var rt = L.load_vrm(ProjectSettings.globalize_path("res://../assets/samples/" + model + ".vrm"), null).runtime
	rt.manual_step_only = true
	get_root().add_child(rt)
	var skel: Skeleton3D = rt.humanoid.skeleton
	for s in ["left", "right"]:
		for e in [["Shoulder", shoulder], ["UpperArm", shoulder], ["LowerArm", arm], ["Hand", arm]]:
			var i: int = rt.humanoid.get_bone_idx(s + e[0])
			if i >= 0:
				var rest := skel.get_bone_rest(i)
				rest.origin *= e[1]
				skel.set_bone_rest(i, rest)
	rt.animation_player = V.VrmaPlayer.new()
	for c in CLIPS + ["female_idle_relaxed_01"]:
		rt.animation_player.add_clip(c, V.load_vrma("res://../assets/animations/utsushi/" + c + ".vrma", null, c).clip)
	return rt


func _wrist(rt, side: String) -> Vector3:
	return rt.humanoid.get_bone_world_transform(side + "Hand").origin


## 左右の手の面の間の距離 (めり込んでいれば負)
func _gap(rt) -> float:
	var inv: Transform3D = rt.global_transform.affine_inverse()
	var axis := HC._side_axis(rt.last_composed_bones)
	var u := axis.cross(Vector3.UP).normalized()
	var v := axis.cross(u)
	var near := {}
	var gap := INF
	for p in rt.hand_contact._hand_points(rt.humanoid, inv, "left", inv * _wrist(rt, "left")):
		p += inv * _wrist(rt, "left")
		var c := Vector2i(roundi(p.dot(u) / 0.01), roundi(p.dot(v) / 0.01))
		near[c] = minf(near.get(c, INF), p.dot(axis))
	for p in rt.hand_contact._hand_points(rt.humanoid, inv, "right", inv * _wrist(rt, "right")):
		p += inv * _wrist(rt, "right")
		var c := Vector2i(roundi(p.dot(u) / 0.01), roundi(p.dot(v) / 0.01))
		if near.has(c):
			gap = minf(gap, float(near[c]) - p.dot(axis))
	return gap


func _test_contact(label: String, rt, c: String) -> void:
	var pl = rt.animation_player
	pl.play(c, true, 1.0, 0.0)
	var clap := "clap" in c
	var lo := INF   # 合わさる間の、いちばん近い / 遠いすき間
	var hi := -INF
	var opened := 0.0
	for i in 80:
		pl.time_sec = i * 0.05
		rt.step(0.0)
		var g := _gap(rt)
		lo = minf(lo, g)
		if not clap and i * 0.05 >= 1.7:
			hi = maxf(hi, g)
		opened = maxf(opened, _wrist(rt, "left").distance_to(_wrist(rt, "right")))
	if clap:
		_check("%s: 手が合わさり、めり込まない (%.1f mm)、開く (%.0f mm)" % [label, lo * 1000, opened * 1000], absf(lo) < 0.012 and opened > 0.12)
	else:
		_check("%s: 手を合わせたまま (%.1f〜%.1f mm)" % [label, lo * 1000, hi * 1000], lo > -0.012 and hi < 0.008)


## 立ち姿からの切り替わり・動きの途中で、手が飛ばない
func _test_smooth() -> void:
	for model in ["Seed-san", "VRM1_Constraint_Twist_Sample"]:
		var rt = _load(model, 1.0, 1.0)
		var worst := 0.0
		var where := ""
		var prev := {}
		for c in ["female_idle_relaxed_01", "female_cheer_clap_01", "male_pose_pray_01", "male_cheer_clap_01", "female_idle_relaxed_01", "female_pose_pray_01"]:
			rt.animation_player.play(c, "pose" not in c, 1.0, 0.25)
			for i in 200:
				rt.step(DT)
				for s in ["left", "right"]:
					var x := _wrist(rt, s)
					var q: Quaternion = HC._chain(rt.last_composed_bones, s, "Hand")
					if prev.has(s):
						var d: float = maxf(x.distance_to(prev[s][0]), q.angle_to(prev[s][1]) * 0.1)
						if d > worst:
							worst = d
							where = "%s %.2f秒" % [c, i * DT]
					prev[s] = [x, q]
		_check("%s: 1 コマの手の動きが大きすぎない (%.1f mm, %s)" % [model, worst * 1000, where], worst < 0.07)
		rt.free()


## 腕を下ろした姿勢・ほかの動き・トラッキング中の腕は変えない
func _test_off() -> void:
	var rt = _load("Seed-san", 1.0, 1.0)
	var pl = rt.animation_player
	pl.play("female_pose_pray_01", true, 1.0, 0.0)
	var raw: Dictionary = pl.current_clip.evaluate(0.8, rt.humanoid.hips_rest_height)["bones"]
	pl.time_sec = 0.8
	rt.step(0.0)
	_check("腕を下ろしているときは元の動きのまま", (rt.last_composed_bones["leftUpperArm"] as Quaternion).angle_to(raw["leftUpperArm"]) < 0.01)
	pl.play("female_idle_relaxed_01", true, 1.0, 0.0)
	raw = pl.current_clip.evaluate(0.0, rt.humanoid.hips_rest_height)["bones"]
	rt.step(0.0)
	_check("ほかの動きは変えない", (rt.last_composed_bones["leftHand"] as Quaternion).angle_to(raw["leftHand"]) < 0.001)
	pl.play("female_cheer_clap_01", true, 1.0, 0.0)
	rt.avoid_body_enabled = false
	var q := Quaternion(Vector3.UP, 0.7)
	rt.vmc_bone_overrides = {"leftLowerArm": q}
	rt.step(0.0)
	_check("腕をトラッキングしているときは効かない", (rt.last_composed_bones["leftLowerArm"] as Quaternion).angle_to(q) < 0.001)
	rt.free()
