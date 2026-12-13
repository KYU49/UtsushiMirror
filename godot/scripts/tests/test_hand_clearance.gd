extends SceneTree
## 「手の位置を補正」(vrm_hand_clearance.gd) の試験。
## 実行: godot --headless --path godot -s res://scripts/tests/test_hand_clearance.gd
const L := preload("res://scripts/vrm/vrm_loader.gd")
const V := preload("res://scripts/vrm/vrma_loader.gd")
const W := preload("res://scripts/vrm/vrma_writer.gd")
const C := preload("res://scripts/vrm/vrm_hand_contact.gd")
var _ok := true


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	call_deferred("_run")


## 手首・指の付け根・指先が体の内側へどれだけ入っているか (m)
func _depth(rt) -> float:
	var h = rt.humanoid
	var inv: Transform3D = rt.global_transform.affine_inverse()
	var low: Transform3D = rt.hand_clearance._to_rest(h, inv, "hips")
	var high: Transform3D = rt.hand_clearance._to_rest(h, inv, "upperChest" if h.has_bone("upperChest") else "chest")
	var worst := 0.0
	for s in ["left", "right"]:
		for b in ["Hand", "MiddleProximal", "MiddleDistal"]:
			worst = maxf(worst, rt.hand_clearance._clear(C._pos(h, inv, s + b), 0.0, low, high,
				rt.hand_clearance._rest_pos(h, "hips").y, rt.hand_clearance._rest_pos(h, "chest").y, 1.0 if s == "left" else -1.0).length())
	return worst


func _settle(rt) -> void:
	for i in 60:
		rt.step(1.0 / 60.0)


## 同じ姿勢だけの動きを再生する
func _hold(rt, bones: Dictionary) -> void:
	var data := {"times": PackedFloat32Array([0.0, 10.0]), "bones": {}}
	for b in bones:
		var q: Quaternion = bones[b]
		data["bones"][b] = PackedFloat32Array([q.x, q.y, q.z, q.w, q.x, q.y, q.z, q.w])
	var path := OS.get_cache_dir().path_join("um_test_clearance_%d.vrma" % OS.get_process_id())
	W.write(path, data)
	var clip = V.load_vrma(path).clip
	DirAccess.remove_absolute(path)
	var pl = V.VrmaPlayer.new()
	pl.add_clip("x", clip)
	rt.animation_player = pl
	pl.play("x", true, 1.0, 0.0)


func _run() -> void:
	for model in ["Seed-san", "VRM1_Constraint_Twist_Sample"]:
		var rt = L.load_vrm(ProjectSettings.globalize_path("res://../assets/samples/" + model + ".vrm"), null).runtime
		rt.manual_step_only = true
		get_root().add_child(rt)
		var pose := {
			# 左手は腰に突き刺さる、右手は横へ伸ばしたまま
			"leftUpperArm": Quaternion(Vector3.BACK, deg_to_rad(-62)),
			"leftLowerArm": Quaternion(Vector3.BACK, deg_to_rad(-62)),
			"rightUpperArm": Quaternion(Vector3.BACK, deg_to_rad(20)),
		}
		_hold(rt, pose)
		_settle(rt)
		var off_l: Vector3 = C._pos(rt.humanoid, Transform3D(), "leftHand")
		var off_r: Vector3 = C._pos(rt.humanoid, Transform3D(), "rightHand")
		rt.animation_hand_fix = true
		_settle(rt)
		var after := _depth(rt)
		var on_l: Vector3 = C._pos(rt.humanoid, Transform3D(), "leftHand")
		var on_r: Vector3 = C._pos(rt.humanoid, Transform3D(), "rightHand")
		rt.animation_hand_fix = false
		_settle(rt)
		var before := _depth(rt)
		_check("%s: 体の形を測れる" % model, rt.hand_clearance._rows.size() > 8)
		_check("%s: 埋まった手が外へ出る (%.1f cm → %.1f cm)" % [model, before * 100, after * 100], before > 0.03 and after < 0.006)
		_check("%s: 手は左の外側へ動く" % model, on_l.x > off_l.x + 0.02)
		_check("%s: 埋まっていない手は動かない" % model, on_r.distance_to(off_r) < 0.0005)
		_check("%s: オフにすると元の動きのまま" % model, C._pos(rt.humanoid, Transform3D(), "leftHand").distance_to(off_l) < 0.0005)
		rt.free()
	print("TEST_HAND_CLEARANCE_RESULT=", "PASS" if _ok else "FAIL")
	quit(0 if _ok else 1)
