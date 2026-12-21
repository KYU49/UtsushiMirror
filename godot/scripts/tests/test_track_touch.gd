extends SceneTree
## トラッキング中に左右の指先・手のひらを触れ合わせる補正 (vrm_track_touch.gd) の試験。
## 実行: godot --headless --path godot -s res://scripts/tests/test_track_touch.gd
const L := preload("res://scripts/vrm/vrm_loader.gd")
const T := preload("res://scripts/vrm/vrm_track_touch.gd")
var _ok := true


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	call_deferred("_run")


func _gap(rt, li: int, ri: int) -> float:
	var inv: Transform3D = rt.global_transform.affine_inverse()
	return (T._point(rt.humanoid, inv, "left", li) as Vector3).distance_to(T._point(rt.humanoid, inv, "right", ri))


## 両腕を前へ出す。open: 手の開き具合 (度)
## 両手を顔の近くへ上げる (埋まり回避が手を押す形)。lift_l / lift_r: 左右の前腕を持ち上げる角度 (度)
func _arms_up(rt, lift_l: float, lift_r: float) -> void:
	var lu := Quaternion(Vector3.UP, deg_to_rad(-40.0)) * Quaternion(Vector3.BACK, deg_to_rad(-50.0))
	var ll := Quaternion(Vector3.BACK, deg_to_rad(lift_l)) * Quaternion(Vector3.UP, deg_to_rad(-140.0))
	var rl := Quaternion(Vector3.BACK, deg_to_rad(lift_r)) * Quaternion(Vector3.UP, deg_to_rad(-140.0))
	rt.vmc_bone_overrides = {"leftUpperArm": lu, "leftLowerArm": ll,
		"rightUpperArm": Quaternion(lu.x, -lu.y, -lu.z, lu.w), "rightLowerArm": Quaternion(rl.x, -rl.y, -rl.z, rl.w)}


func _arms(rt, open: float) -> void:
	rt.vmc_bone_overrides = {
		"leftUpperArm": Quaternion(Vector3.UP, deg_to_rad(-60.0)) * Quaternion(Vector3.BACK, deg_to_rad(-35.0)),
		"leftLowerArm": Quaternion(Vector3.UP, deg_to_rad(-open)),
		"rightUpperArm": Quaternion(Vector3.UP, deg_to_rad(60.0)) * Quaternion(Vector3.BACK, deg_to_rad(35.0)),
		"rightLowerArm": Quaternion(Vector3.UP, deg_to_rad(open)),
	}


func _settle(rt, touches: Array) -> void:
	for i in 40:
		rt.vmc_touch = touches
		rt.vmc_touch_msec = Time.get_ticks_msec() if not touches.is_empty() else -100000
		rt.step(1.0 / 30.0)


func _run() -> void:
	for model in ["AsorGekki/麻生_月季", "MikagamiEi/美鏡エイ"]:
		var rt = L.load_vrm(ProjectSettings.globalize_path("res://../assets/samples/" + model + ".vrm"), null).runtime
		rt.manual_step_only = true
		rt.avoid_body_enabled = false
		get_root().add_child(rt)
		# 人差し指の先 (1, 1) を合わせる。補正の前後で隙間を比べる
		var open := 40.0
		_arms(rt, open)
		_settle(rt, [])
		var before := _gap(rt, 1, 1)
		while before > 0.12 and open < 80.0:
			open += 4.0
			_arms(rt, open)
			_settle(rt, [])
			before = _gap(rt, 1, 1)
		var wrists_before: Vector3 = rt.humanoid.get_bone_world_transform("leftHand").origin
		var turn_before: Quaternion = rt.humanoid.get_bone_world_transform("leftHand").basis.get_rotation_quaternion()
		_settle(rt, [[7, 1.0]])
		var after := _gap(rt, 1, 1)
		_check("%s: 人差し指の先が触れ合う (%.1f cm → %.1f cm)" % [model, before * 100, after * 100], before > 0.03 and after < 0.02)
		var rot_ok: bool = rt.humanoid.get_bone_world_transform("leftHand").basis.get_rotation_quaternion().angle_to(turn_before) < 0.02
		_check("%s: 手首は動き、手の向きは変わらない" % model, rt.humanoid.get_bone_world_transform("leftHand").origin.distance_to(wrists_before) > 0.01 and rot_ok)
		# 知らせが止まると元に戻る
		_settle(rt, [])
		_check("%s: 触れ合いが無くなると元に戻る (%.1f cm)" % [model, _gap(rt, 1, 1) * 100], absf(_gap(rt, 1, 1) - before) < 0.005)
		# 人とモデルの体の比の違いで、触れていてもキャラでは 15 cm 以上離れることがある。それでも触れ合わせる
		var o2 := open
		_arms(rt, o2)
		_settle(rt, [])
		var mid := _gap(rt, 1, 1)
		while mid < 0.16 and o2 > 0.0:
			o2 -= 2.0
			_arms(rt, o2)
			_settle(rt, [])
			mid = _gap(rt, 1, 1)
		_settle(rt, [[7, 1.0]])
		_check("%s: 少し離れた指先も触れ合う (%.1f cm → %.1f cm)" % [model, mid * 100, _gap(rt, 1, 1) * 100], mid >= 0.16 and mid < 0.22 and _gap(rt, 1, 1) < 0.02)
		# 手を顔の近くへ上げると、埋まり回避が左右の手を別々の量だけ押す。それでも、触れ合わせた指先はくっつく
		rt.avoid_body_enabled = true
		for c in [[60.0, 45.0], [60.0, 50.0]]:
			_arms_up(rt, c[0], c[1])
			_settle(rt, [])
			var g_pre := _gap(rt, 1, 1)
			if g_pre > 0.22:  # 触れ合わせの届く範囲の外 (手の大きなモデル)
				continue
			_settle(rt, [[7, 1.0]])
			_check("%s: 埋まり回避が左右の手を別々に押しても指先が触れ合う (%.1f cm → %.1f cm)" % [model, g_pre * 100, _gap(rt, 1, 1) * 100], _gap(rt, 1, 1) < 0.02)
		rt.avoid_body_enabled = false
		# 指先を隣の指へ寄せる組が来ても (左の人差し指・中指・薬指を、どれも右の人差し指へ)、左右の指はめり込まない
		var pen_ok := false
		for op in [75.0, 90.0, 105.0]:
			_arms(rt, op)
			_settle(rt, [])
			if _gap(rt, 1, 1) > 0.2:
				continue
			_settle(rt, [[7, 1.0], [13, 1.0], [19, 1.0]])
			var inv_p: Transform3D = rt.global_transform.affine_inverse()
			var thick: float = T._thickness(rt.humanoid, inv_p)
			var closest := INF
			for a in T._finger_segs(rt.humanoid, inv_p, "left"):
				for b in T._finger_segs(rt.humanoid, inv_p, "right"):
					var cp := Geometry3D.get_closest_points_between_segments(a[0], a[1], b[0], b[1])
					closest = minf(closest, cp[0].distance_to(cp[1]))
			_check("%s: 隣の指へ寄せる組が来ても指はめり込まない (指の骨どうし %.1f cm、指の太さ %.1f cm、人差し指の先 %.1f cm)" % [model, closest * 100, thick * 100, _gap(rt, 1, 1) * 100],
				closest > thick * 0.9 and _gap(rt, 1, 1) < 0.05)
			pen_ok = true
			break
		_check("%s: めり込みを見る形が見つかる" % model, pen_ok)
		# 隙間が大きすぎるときは見間違いとみなして寄せない
		_arms(rt, 0.0)
		_settle(rt, [])
		var wide := _gap(rt, 1, 1)
		_settle(rt, [[7, 1.0]])
		_check("%s: 遠く離れた手は寄せない (%.1f cm → %.1f cm)" % [model, wide * 100, _gap(rt, 1, 1) * 100], wide > 0.32 and absf(_gap(rt, 1, 1) - wide) < 0.002)
		rt.free()
	print("TEST_TRACK_TOUCH_RESULT=", "PASS" if _ok else "FAIL")
	quit(0 if _ok else 1)
