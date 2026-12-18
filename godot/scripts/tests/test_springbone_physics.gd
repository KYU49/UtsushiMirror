extends SceneTree

## SpringBone 物理ソルバーのリアルさ・時間ステップ不変性・補間・接触・床判定・スケール・風乱流の自動テスト。

const VrmLoaderScript := preload("res://scripts/vrm/vrm_loader.gd")
const VrmSpringBoneScript := preload("res://scripts/vrm/vrm_springbone.gd")

var _ran := false


func _process(_delta: float) -> bool:
	if _ran:
		return false
	_ran = true
	var ok := _run_tests()
	print("TEST_SPRINGBONE_PHYSICS_RESULT=", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
	return true


func _check(name: String, cond: bool) -> bool:
	print(("PASS " if cond else "FAIL ") + name)
	return cond


func _make_chain_rig(
	root_parent: Node3D,
	chain_len: int = 2,
	seg_len: float = 0.15,
	stiffness: float = 0.8,
	drag_force: float = 0.35,
	gravity_power: float = 0.4,
	hit_radius: float = 0.02,
	extra_collider_defs: Array = [],
	chain_name: String = "HairChain"
) -> Dictionary:
	var skel := Skeleton3D.new()
	root_parent.add_child(skel)

	var root_idx := skel.add_bone("root")
	skel.set_bone_rest(root_idx, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.4, 0.0)))

	var node_map: Dictionary = {
		0: {"type": "bone", "skeleton": skel, "bone_idx": root_idx},
	}
	var jnodes: Array = [
		{"name": "root", "children": [1]},
	]
	var joints_json: Array = []

	var parent_bone := root_idx
	for i in range(chain_len + 1):
		var b_name := "j%d" % i
		var b_idx := skel.add_bone(b_name)
		skel.set_bone_parent(b_idx, parent_bone)
		var origin := Vector3(0.0, 0.0, 0.0) if i == 0 else Vector3(0.0, -seg_len, 0.0)
		skel.set_bone_rest(b_idx, Transform3D(Basis.IDENTITY, origin))
		var g_idx := i + 1
		node_map[g_idx] = {"type": "bone", "skeleton": skel, "bone_idx": b_idx}
		jnodes.append({"name": b_name, "children": [g_idx + 1] if i < chain_len else []})
		joints_json.append({
			"node": g_idx,
			"hitRadius": hit_radius,
			"stiffness": stiffness,
			"gravityPower": gravity_power,
			"gravityDir": [0.0, -1.0, 0.0],
			"dragForce": drag_force,
		})
		parent_bone = b_idx

	skel.reset_bone_poses()

	var cols_json: Array = []
	var cg_indices: Array = []
	for ci in range(extra_collider_defs.size()):
		cols_json.append(extra_collider_defs[ci])
		cg_indices.append(ci)

	var cgroups_json: Array = []
	var sp_cgroups: Array = []
	if not cg_indices.is_empty():
		cgroups_json.append({"colliders": cg_indices})
		sp_cgroups.append(0)

	var gltf_json := {
		"nodes": jnodes,
		"extensions": {
			"VRMC_springBone": {
				"specVersion": "1.0",
				"colliders": cols_json,
				"colliderGroups": cgroups_json,
				"springs": [
					{
						"name": chain_name,
						"joints": joints_json,
						"colliderGroups": sp_cgroups,
					}
				],
			}
		},
	}

	var sb := VrmSpringBoneScript.new()
	sb.setup(gltf_json, node_map)
	return {"skel": skel, "sb": sb, "root_idx": root_idx}


func _run_tests() -> bool:
	var ok := true
	var root_node := Node3D.new()
	get_root().add_child(root_node)

	# 1) Time-step invariance across 30 / 60 / 120 / 144 fps (all simulated for exact 0.50s)
	var tail_by_fps: Dictionary = {}
	for cfg in [[30, 15], [60, 30], [120, 60], [144, 72]]:
		var fps: int = cfg[0]
		var steps: int = cfg[1]
		var dt := 1.0 / float(fps)
		var rig := _make_chain_rig(root_node, 2, 0.15, 0.8, 0.35, 0.4, 0.02)
		var skel: Skeleton3D = rig["skel"]
		var sb = rig["sb"]
		sb.floor_collision_enabled = false
		sb.external_wind = Vector3(1.5, 0.0, 0.0)
		sb.wind_turbulence = 0.0
		for _s in range(steps):
			sb.update(dt)
		var tail_tip: Vector3 = sb.springs[0].joints[1].current_tail
		tail_by_fps[fps] = tail_tip
		skel.free()

	var ref_tail: Vector3 = tail_by_fps[60]
	var max_fps_diff := 0.0
	for fps in [30, 120, 144]:
		max_fps_diff = maxf(max_fps_diff, ref_tail.distance_to(tail_by_fps[fps]))
	ok = _check("30/60/120/144fps の時間ステップ不変性 (max_diff=%.5f)" % max_fps_diff, max_fps_diff < 0.015) and ok

	# 2) Parent swing + sudden stop: smooth follow and clean decay without NaN/divergence
	var rig_swing := _make_chain_rig(root_node, 2, 0.14, 0.9, 0.35, 0.3, 0.02)
	var skel_sw: Skeleton3D = rig_swing["skel"]
	var sb_sw = rig_swing["sb"]
	sb_sw.floor_collision_enabled = false
	var r_idx: int = rig_swing["root_idx"]
	var max_step_jump := 0.0
	var prev_tip := Vector3.ZERO
	var all_finite := true
	var tip_at_stop := Vector3.ZERO
	for f in range(20):
		var ang := sin(float(f) * 0.25) * 0.6
		skel_sw.set_bone_pose_rotation(r_idx, Quaternion(Vector3.FORWARD, ang))
		sb_sw.update(1.0 / 60.0)
		var tip: Vector3 = sb_sw.springs[0].joints[1].current_tail
		if not tip.is_finite():
			all_finite = false
		if f > 0:
			max_step_jump = maxf(max_step_jump, tip.distance_to(prev_tip))
		prev_tip = tip
		tip_at_stop = tip
	skel_sw.set_bone_pose_rotation(r_idx, Quaternion.IDENTITY)
	for _f in range(90):
		sb_sw.update(1.0 / 60.0)
		var tip_d: Vector3 = sb_sw.springs[0].joints[1].current_tail
		if not tip_d.is_finite():
			all_finite = false
	var tip_settled: Vector3 = sb_sw.springs[0].joints[1].current_tail
	ok = _check("親ボーンの連続回転・急停止で発散せず滑らかに減衰 (max_jump=%.4f, settle=%.4f)" % [max_step_jump, tip_settled.distance_to(tip_at_stop)], all_finite and max_step_jump < 0.08 and tip_settled.distance_to(tip_at_stop) > 0.01) and ok
	skel_sw.free()

	# 3) Root teleport / warp spike clamp
	var rig_warp := _make_chain_rig(root_node, 2, 0.15, 1.0, 0.35, 0.3, 0.02)
	var skel_wp: Skeleton3D = rig_warp["skel"]
	var sb_wp = rig_warp["sb"]
	sb_wp.floor_collision_enabled = false
	sb_wp.update(1.0 / 60.0)
	skel_wp.position = Vector3(2.5, 0.0, 0.0)
	sb_wp.update(1.0 / 60.0)
	var j0_wp: VrmSpringBone.JointState = sb_wp.springs[0].joints[0]
	var head_wp: Vector3 = sb_wp._get_parent_world_transform(j0_wp) * j0_wp.rest_local_pos
	var len_wp: float = head_wp.distance_to(j0_wp.current_tail)
	ok = _check("ルート急ワープ後もボーン長と速度が破綻しない (len=%.4f, vel=%.3f)" % [len_wp, j0_wp.vel_center.length()], j0_wp.current_tail.is_finite() and absf(len_wp - 0.15) < 0.002 and j0_wp.vel_center.length() < 10.0) and ok
	skel_wp.free()

	# 4) Multi-collider valley convergence & surface slide (no excessive bounce)
	var valley_cols := [
		{"node": 0, "shape": {"sphere": {"offset": [-0.07, -0.15, -0.02], "radius": 0.09}}},
		{"node": 0, "shape": {"sphere": {"offset": [0.07, -0.15, -0.02], "radius": 0.09}}},
	]
	var rig_val := _make_chain_rig(root_node, 1, 0.16, 0.7, 0.25, 0.8, 0.02, valley_cols)
	var skel_val: Skeleton3D = rig_val["skel"]
	var sb_val = rig_val["sb"]
	sb_val.floor_collision_enabled = false
	for _f in range(30):
		sb_val.update(1.0 / 60.0)
	var tail_val: Vector3 = sb_val.springs[0].joints[0].current_tail
	var max_pen := -999.0
	for cdef in sb_val.colliders:
		var pen: float = (cdef.w_radius + 0.02) - tail_val.distance_to(cdef.w_p0)
		max_pen = maxf(max_pen, pen)
	ok = _check("複数コライダー交差部での非貫通収束 (max_pen=%.4f)" % max_pen, max_pen <= 0.002) and ok
	skel_val.free()

	# 5) VRM 1.0 tail-only collision: mid-shaft collider not touching tail does not push out, while tail collider pushes out
	var mid_col := [
		{"node": 0, "shape": {"sphere": {"offset": [0.02, -0.15, 0.0], "radius": 0.07}}},
	]
	var rig_mid := _make_chain_rig(root_node, 1, 0.30, 0.5, 0.4, 0.2, 0.02, mid_col)
	var skel_mid: Skeleton3D = rig_mid["skel"]
	var sb_mid = rig_mid["sb"]
	sb_mid.floor_collision_enabled = false
	var rest_tail_mid: Vector3 = sb_mid.springs[0].joints[0].current_tail
	for _f in range(25):
		sb_mid.update(1.0 / 60.0)
	var j0_mid: VrmSpringBone.JointState = sb_mid.springs[0].joints[0]
	var mid_drift: float = j0_mid.current_tail.distance_to(rest_tail_mid)
	ok = _check("VRM 1.0 tail-only 衝突: 中間点のみ重なるシャフト途中コライダーで膨張しない (drift=%.6f)" % mid_drift, mid_drift < 1e-4) and ok
	skel_mid.free()

	var tail_col := [
		{"node": 0, "shape": {"sphere": {"offset": [0.02, -0.30, 0.0], "radius": 0.07}}},
	]
	var rig_tail := _make_chain_rig(root_node, 1, 0.30, 0.5, 0.4, 0.2, 0.02, tail_col)
	var skel_tail: Skeleton3D = rig_tail["skel"]
	var sb_tail = rig_tail["sb"]
	sb_tail.floor_collision_enabled = false
	var rest_tail_t: Vector3 = sb_tail.springs[0].joints[0].current_tail
	for _f in range(25):
		sb_tail.update(1.0 / 60.0)
	var j0_tail: VrmSpringBone.JointState = sb_tail.springs[0].joints[0]
	var tail_dist: float = j0_tail.current_tail.distance_to(sb_tail.colliders[0].w_p0)
	var tail_push: float = j0_tail.current_tail.distance_to(rest_tail_t)
	ok = _check("VRM 1.0 tail-only 衝突: tail に接するコライダーには押し出される (dist=%.4f >= 0.088, push=%.4f)" % [tail_dist, tail_push], tail_dist >= 0.088 and tail_push > 0.05) and ok
	skel_tail.free()

	# 6) Floor collider prevents hair/skirt from sinking below floor_y, while bust is excluded
	var rig_fl := _make_chain_rig(root_node, 1, 0.25, 0.4, 0.3, 1.0, 0.02, [], "HairFloor")
	var skel_fl: Skeleton3D = rig_fl["skel"]
	var sb_fl = rig_fl["sb"]
	skel_fl.set_bone_rest(rig_fl["root_idx"], Transform3D(Basis.IDENTITY, Vector3(0.0, 0.10, 0.0)))
	skel_fl.reset_bone_poses()
	sb_fl.reset_state()
	sb_fl.floor_y = 0.0
	sb_fl.floor_collision_enabled = true
	for _f in range(30):
		sb_fl.update(1.0 / 60.0)
	var tail_fl: Vector3 = sb_fl.springs[0].joints[0].current_tail
	ok = _check("床コライダーで髪・スカートが床以下に潜らない (y=%.4f >= 0.015)" % tail_fl.y, tail_fl.y >= 0.015) and ok
	skel_fl.free()

	var rig_bust := _make_chain_rig(root_node, 1, 0.25, 0.4, 0.3, 1.0, 0.02, [], "Bust")
	var skel_bu: Skeleton3D = rig_bust["skel"]
	var sb_bu = rig_bust["sb"]
	skel_bu.set_bone_rest(rig_bust["root_idx"], Transform3D(Basis.IDENTITY, Vector3(0.0, 0.10, 0.0)))
	skel_bu.reset_bone_poses()
	sb_bu.reset_state()
	sb_bu.floor_y = 0.0
	sb_bu.floor_collision_enabled = true
	for _f in range(30):
		sb_bu.update(1.0 / 60.0)
	var tail_bu: Vector3 = sb_bu.springs[0].joints[0].current_tail
	ok = _check("胸ボーン (is_bust) は床コライダー対象外 (y=%.4f < 0.0)" % tail_bu.y, tail_bu.y < 0.0) and ok
	skel_bu.free()

	# 7) Model scale (0.5 and 2.0) preserves scaled bone length and collider radius
	var rig_sc := _make_chain_rig(root_node, 1, 0.15, 0.8, 0.4, 0.3, 0.02, [
		{"node": 0, "shape": {"sphere": {"offset": [0.05, -0.10, 0.0], "radius": 0.06}}},
	])
	var skel_sc: Skeleton3D = rig_sc["skel"]
	var sb_sc = rig_sc["sb"]
	sb_sc.floor_collision_enabled = false
	skel_sc.scale = Vector3(2.0, 2.0, 2.0)
	sb_sc.reset_state()
	for _f in range(20):
		sb_sc.update(1.0 / 60.0)
	var j0_sc: VrmSpringBone.JointState = sb_sc.springs[0].joints[0]
	var head_sc: Vector3 = sb_sc._get_parent_world_transform(j0_sc) * j0_sc.rest_local_pos
	var len_sc: float = head_sc.distance_to(j0_sc.current_tail)
	var rad_sc: float = sb_sc.colliders[0].w_radius
	ok = _check("スケール 2.0 時にボーン長・コライダー半径が追従 (len=%.3f, rad=%.3f)" % [len_sc, rad_sc], absf(len_sc - 0.30) < 0.003 and absf(rad_sc - 0.12) < 0.002) and ok
	skel_sc.free()

	# 8) Zero wind = strictly zero force (no ambient breeze), non-zero wind = organic turbulence phase difference
	var rig_w0 := _make_chain_rig(root_node, 1, 0.15, 1.0, 0.4, 0.0, 0.02)
	var skel_w0: Skeleton3D = rig_w0["skel"]
	var sb_w0 = rig_w0["sb"]
	sb_w0.floor_collision_enabled = false
	sb_w0.external_wind = Vector3.ZERO
	sb_w0.wind_turbulence = 1.0
	var tail_w0_start: Vector3 = sb_w0.springs[0].joints[0].current_tail
	for _f in range(30):
		sb_w0.update(1.0 / 60.0)
	var tail_w0_end: Vector3 = sb_w0.springs[0].joints[0].current_tail
	ok = _check("無風時は微風なしで静止を維持 (delta=%.6f)" % tail_w0_start.distance_to(tail_w0_end), tail_w0_start.distance_to(tail_w0_end) < 1e-5) and ok
	skel_w0.free()

	sb_w0.external_wind = Vector3(2.0, 0.0, 0.0)
	sb_w0.wind_turbulence = 0.5
	var w1: Vector3 = sb_w0._sample_wind(Vector3(0.1, 1.4, 0.0), 0.0, 0.2)
	var w2: Vector3 = sb_w0._sample_wind(Vector3(-0.1, 1.4, 0.0), 2.5, 0.2)
	var w3: Vector3 = sb_w0._sample_wind(Vector3(0.1, 1.4, 0.0), 0.0, 0.85)
	ok = _check("有風時は乱流で空間・時刻の位相差が生じる", w1.distance_to(w2) > 0.05 and w1.distance_to(w3) > 0.05) and ok

	# 9) Zero dt reapplies cached rotation after reset_bone_poses
	var rig_dt0 := _make_chain_rig(root_node, 1, 0.15, 0.5, 0.3, 0.0, 0.02)
	var skel_dt0: Skeleton3D = rig_dt0["skel"]
	var sb_dt0 = rig_dt0["sb"]
	sb_dt0.floor_collision_enabled = false
	sb_dt0.external_wind = Vector3(3.0, 0.0, 0.0)
	for _f in range(15):
		sb_dt0.update(1.0 / 60.0)
	var rot_before: Quaternion = skel_dt0.get_bone_pose_rotation(sb_dt0.springs[0].joints[0].node_ref["bone_idx"])
	skel_dt0.reset_bone_poses()
	sb_dt0.update(0.0)
	var rot_after: Quaternion = skel_dt0.get_bone_pose_rotation(sb_dt0.springs[0].joints[0].node_ref["bone_idx"])
	ok = _check("dt=0 フレームでも前回ポーズが保持されチラつかない", rot_before.angle_to(rot_after) < 1e-4) and ok
	skel_dt0.free()

	# 9b) 遠いコライダーを外しても、全部を見たときと同じ動きになる (体を大きく動かし、揺れものを体へ当てる)
	#     当たり判定を Rust (VrmSpringCollide) で行っても、GDScript と (浮動小数の誤差の内で) 同じ動きになる
	for rel in ["res://../assets/samples/AsorGekki/麻生_月季.vrm", "res://../assets/samples/MikagamiEi/美鏡エイ.vrm"]:
		var tails := []
		var hits := 0
		for mode in [[false, false], [true, false], [true, true]]:
			var cull: bool = mode[0]
			var res_c: Dictionary = VrmLoaderScript.load_vrm(ProjectSettings.globalize_path(rel))
			if not bool(res_c.get("ok", false)):
				break
			var vc = res_c["runtime"]
			root_node.add_child(vc)
			vc.manual_step_only = true
			vc.spring_bone.cull_colliders_enabled = cull
			vc.spring_bone.native_collide_enabled = mode[1]
			vc.spring_bone.external_wind = Vector3(2.0, 0.0, 1.0)
			for f in range(90):
				var a := float(f) * 0.21
				vc.direct_bone_overrides["head"] = Quaternion(Vector3.UP, sin(a) * 0.7) * Quaternion(Vector3.RIGHT, cos(a * 0.7) * 0.5)
				vc.direct_bone_overrides["spine"] = Quaternion(Vector3.FORWARD, sin(a * 1.3) * 0.4)
				vc.direct_bone_overrides["leftUpperArm"] = Quaternion(Vector3.FORWARD, -1.2 + sin(a) * 0.8)
				vc.direct_bone_overrides["rightUpperArm"] = Quaternion(Vector3.FORWARD, 1.2 - cos(a) * 0.8)
				vc.direct_hips_offset = Vector3(sin(a) * 0.15, 0.0, cos(a) * 0.1)
				vc.has_direct_hips_offset = true
				vc.step(1.0 / 15.0 if f % 2 == 0 else 1.0 / 60.0)
				if cull and not mode[1]:
					for sp in vc.spring_bone.springs:
						hits += sp.collider_indices.size() - sp.active_colliders.size()
			var tl := []
			for sp in vc.spring_bone.springs:
				for js in sp.joints:
					tl.append(js.current_tail)
			tails.append(tl)
			vc.free()
		if tails.size() == 3:
			var max_d := 0.0
			var max_n := 0.0
			for i in range(tails[0].size()):
				max_d = maxf(max_d, (tails[0][i] as Vector3).distance_to(tails[1][i]))
				max_n = maxf(max_n, (tails[0][i] as Vector3).distance_to(tails[2][i]))
			ok = _check("遠いコライダーを外しても同じ動き: %s (差の最大 %s m、外した数 %d)" % [rel.get_file(), str(max_d), hits], max_d < 1e-5) and ok
			if ClassDB.class_exists(&"VrmSpringCollide"):
				ok = _check("当たり判定を Rust で行っても同じ動き: %s (差の最大 %s m)" % [rel.get_file(), str(max_n)], max_n < 1e-3) and ok

	# 10) Real sample models stability (60 frames with motion + wind)
	for rel in ["res://../assets/samples/AsorGekki/麻生_月季.vrm", "res://../assets/samples/MikagamiEi/美鏡エイ.vrm"]:
		var path := ProjectSettings.globalize_path(rel)
		var res: Dictionary = VrmLoaderScript.load_vrm(path)
		if not _check("実モデル読込: " + rel.get_file(), bool(res.get("ok", false))):
			ok = false
			continue
		var vrm = res["runtime"]
		root_node.add_child(vrm)
		vrm.manual_step_only = true
		vrm.spring_bone.external_wind = Vector3(1.5, 0.0, 0.5)
		var model_finite := true
		for f in range(60):
			vrm.direct_bone_overrides["head"] = Quaternion(Vector3.UP, sin(float(f) * 0.15) * 0.35)
			vrm.step(1.0 / 60.0)
		for sp in vrm.spring_bone.springs:
			for js in sp.joints:
				if not js.current_tail.is_finite() or not js.vel_center.is_finite():
					model_finite = false
		ok = _check("実モデル SpringBone 60f 安定性: " + rel.get_file(), model_finite and vrm.spring_bone.springs.size() > 0) and ok
		vrm.free()

	# 11) Tip flexibility & Inertia scale differentiation
	var rig_tip0 := _make_chain_rig(root_node, 4, 0.12, 1.0, 0.4, 0.0, 0.01)
	var rig_tip1 := _make_chain_rig(root_node, 4, 0.12, 1.0, 0.4, 0.0, 0.01)
	var sb_t0: VrmSpringBone = rig_tip0["sb"]
	var sb_t1: VrmSpringBone = rig_tip1["sb"]
	sb_t0.floor_collision_enabled = false
	sb_t1.floor_collision_enabled = false
	sb_t0.tip_flexibility = 0.0
	sb_t1.tip_flexibility = 0.85
	sb_t0.external_wind = Vector3(0.35, 0.0, 0.0)
	sb_t1.external_wind = Vector3(0.35, 0.0, 0.0)
	sb_t0.wind_turbulence = 0.0
	sb_t1.wind_turbulence = 0.0
	for _f in range(30):
		sb_t0.update(1.0 / 60.0)
		sb_t1.update(1.0 / 60.0)
	var j0_t0: Vector3 = (sb_t0.springs[0].joints[0].current_tail - (sb_t0._get_parent_world_transform(sb_t0.springs[0].joints[0]) * sb_t0.springs[0].joints[0].rest_local_pos)).normalized()
	var j3_t0: Vector3 = (sb_t0.springs[0].joints[3].current_tail - (sb_t0._get_parent_world_transform(sb_t0.springs[0].joints[3]) * sb_t0.springs[0].joints[3].rest_local_pos)).normalized()
	var j0_t1: Vector3 = (sb_t1.springs[0].joints[0].current_tail - (sb_t1._get_parent_world_transform(sb_t1.springs[0].joints[0]) * sb_t1.springs[0].joints[0].rest_local_pos)).normalized()
	var j3_t1: Vector3 = (sb_t1.springs[0].joints[3].current_tail - (sb_t1._get_parent_world_transform(sb_t1.springs[0].joints[3]) * sb_t1.springs[0].joints[3].rest_local_pos)).normalized()
	var curl0: float = Vector3.DOWN.angle_to(j3_t0) - Vector3.DOWN.angle_to(j0_t0)
	var curl1: float = Vector3.DOWN.angle_to(j3_t1) - Vector3.DOWN.angle_to(j0_t1)
	ok = _check("毛先のしなり (tip_flexibility=0.85) で先端が根元より大きくしなる (curl0=%.3f < curl1=%.3f)" % [curl0, curl1], curl1 > curl0 + 0.10) and ok
	rig_tip0["skel"].free()
	rig_tip1["skel"].free()

	var rig_in0 := _make_chain_rig(root_node, 2, 0.15, 0.9, 0.35, 0.2, 0.01)
	var rig_in1 := _make_chain_rig(root_node, 2, 0.15, 0.9, 0.35, 0.2, 0.01)
	var sk_in0: Skeleton3D = rig_in0["skel"]
	var sk_in1: Skeleton3D = rig_in1["skel"]
	var sb_in0 = rig_in0["sb"]
	var sb_in1 = rig_in1["sb"]
	sb_in0.floor_collision_enabled = false
	sb_in1.floor_collision_enabled = false
	sb_in0.inertia_scale = 1.0
	sb_in1.inertia_scale = 1.6
	var lag0 := 0.0
	var lag1 := 0.0
	for f in range(12):
		var ang_i := float(f) * 0.06
		var q := Quaternion(Vector3.FORWARD, ang_i)
		sk_in0.set_bone_pose_rotation(rig_in0["root_idx"], q)
		sk_in1.set_bone_pose_rotation(rig_in1["root_idx"], q)
		sb_in0.update(1.0 / 60.0)
		sb_in1.update(1.0 / 60.0)
		var target_x := -0.30 * sin(ang_i)
		lag0 = maxf(lag0, absf(sb_in0.springs[0].joints[1].current_tail.x - target_x))
		lag1 = maxf(lag1, absf(sb_in1.springs[0].joints[1].current_tail.x - target_x))
	ok = _check("慣性倍率 (inertia_scale=1.6) で動きへの遅れ・しなりが増加する (1.0=%.4f < 1.6=%.4f)" % [lag0, lag1], lag1 > lag0 + 0.01) and ok
	sk_in0.free()
	sk_in1.free()

	# 12) Real model preset differentiation & anti-oscillation check
	var presets_cfg := {
		"default": {"gravity_scale": 1.0, "stiffness_scale": 1.0, "drag_scale": 1.0, "inertia_scale": 1.0, "tip_flexibility": 0.0},
		"silky": {"gravity_scale": 1.10, "stiffness_scale": 0.55, "drag_scale": 0.45, "inertia_scale": 1.35, "tip_flexibility": 0.65},
		"fluffy": {"gravity_scale": 0.45, "stiffness_scale": 0.35, "drag_scale": 0.38, "inertia_scale": 1.50, "tip_flexibility": 0.80},
		"heavy": {"gravity_scale": 1.90, "stiffness_scale": 0.70, "drag_scale": 1.35, "inertia_scale": 1.25, "tip_flexibility": 0.30},
	}
	for rel in ["res://../assets/samples/AsorGekki/麻生_月季.vrm", "res://../assets/samples/MikagamiEi/美鏡エイ.vrm"]:
		var path := ProjectSettings.globalize_path(rel)
		var metrics := {}
		for pname in presets_cfg.keys():
			var res: Dictionary = VrmLoaderScript.load_vrm(path)
			var vrm = res["runtime"]
			root_node.add_child(vrm)
			vrm.manual_step_only = true
			var pc: Dictionary = presets_cfg[pname]
			vrm.spring_bone.gravity_scale = float(pc["gravity_scale"])
			vrm.spring_bone.stiffness_scale = float(pc["stiffness_scale"])
			vrm.spring_bone.drag_scale = float(pc["drag_scale"])
			vrm.spring_bone.inertia_scale = float(pc["inertia_scale"])
			vrm.spring_bone.tip_flexibility = float(pc["tip_flexibility"])

			# Pick longest hair spring chain & record initial rest tip before settling
			var best_sp = vrm.spring_bone.springs[0]
			for sp in vrm.spring_bone.springs:
				if str(sp.name).to_lower().contains("hair") and sp.joints.size() >= best_sp.joints.size():
					best_sp = sp
			var tip_js = best_sp.joints[best_sp.joints.size() - 1]
			var init_tip: Vector3 = tip_js.current_tail

			# A) Stillness stability: after 120 frames settling (2s), next 60 frames must have near-zero jitter (< 0.001 m/frame)
			for _f in range(120):
				vrm.step(1.0 / 60.0)
			var prev_tails: Array[Vector3] = []
			for sp in vrm.spring_bone.springs:
				for js in sp.joints:
					prev_tails.append(js.current_tail)
			var max_still_step := 0.0
			for _f in range(60):
				vrm.step(1.0 / 60.0)
				var ti := 0
				for sp in vrm.spring_bone.springs:
					for js in sp.joints:
						var cur_t: Vector3 = js.current_tail
						if cur_t.is_finite():
							max_still_step = maxf(max_still_step, cur_t.distance_to(prev_tails[ti]))
						else:
							max_still_step = 999.0
						prev_tails[ti] = cur_t
						ti += 1

			var settled_drop_y: float = init_tip.y - tip_js.current_tail.y

			# B) Swing head for 18 frames then stop abruptly and measure follow-through & convergence over 120 frames
			var max_swing_step := 0.0
			var prev_sw: Vector3 = tip_js.current_tail
			for f in range(18):
				vrm.direct_bone_overrides["head"] = Quaternion(Vector3.UP, sin(float(f) * 0.22) * 0.45)
				vrm.step(1.0 / 60.0)
				max_swing_step = maxf(max_swing_step, tip_js.current_tail.distance_to(prev_sw))
				prev_sw = tip_js.current_tail
			vrm.direct_bone_overrides["head"] = Quaternion.IDENTITY
			var prev_p: Vector3 = tip_js.current_tail
			var follow_travel := 0.0
			var first60_travel := 0.0
			var second60_travel := 0.0
			var p_finite := true
			for f in range(120):
				vrm.step(1.0 / 60.0)
				var cur_p: Vector3 = tip_js.current_tail
				if not cur_p.is_finite():
					p_finite = false
					break
				var d := cur_p.distance_to(prev_p)
				follow_travel += d
				if f < 60:
					first60_travel += d
				else:
					second60_travel += d
				max_swing_step = maxf(max_swing_step, d)
				prev_p = cur_p
			metrics[pname] = {
				"travel": follow_travel,
				"first": first60_travel,
				"second": second60_travel,
				"drop": settled_drop_y,
				"still_max": max_still_step,
				"swing_max": max_swing_step,
				"finite": p_finite,
			}
			vrm.free()

		var tr_def: float = metrics["default"]["travel"]
		var tr_silky: float = metrics["silky"]["travel"]
		var tr_fluffy: float = metrics["fluffy"]["travel"]
		var drop_heavy: float = metrics["heavy"]["drop"]
		var drop_fluffy: float = metrics["fluffy"]["drop"]
		var still_ok: bool = metrics["silky"]["still_max"] < 0.001 and metrics["fluffy"]["still_max"] < 0.001 and metrics["heavy"]["still_max"] < 0.001
		var swing_ok: bool = metrics["silky"]["swing_max"] < 0.06 and metrics["fluffy"]["swing_max"] < 0.06
		var decay_ok: bool = metrics["silky"]["second"] <= metrics["silky"]["first"] * 0.55 + 0.005 and metrics["fluffy"]["second"] <= metrics["fluffy"]["first"] * 0.70 + 0.005
		var all_ok_p: bool = metrics["default"]["finite"] and metrics["silky"]["finite"] and metrics["fluffy"]["finite"] and metrics["heavy"]["finite"]
		ok = _check("%s 暴れ防止・収束 (still=%.5f/%.5f, swing_max=%.4f/%.4f, silky=%.3f->%.3f, fluffy=%.3f->%.3f)" % [
			rel.get_file(), metrics["silky"]["still_max"], metrics["fluffy"]["still_max"],
			metrics["silky"]["swing_max"], metrics["fluffy"]["swing_max"],
			metrics["silky"]["first"], metrics["silky"]["second"],
			metrics["fluffy"]["first"], metrics["fluffy"]["second"]],
			all_ok_p and still_ok and swing_ok and decay_ok) and ok
		ok = _check("%s プリセット質感差 (def=%.3f < silky=%.3f, fluffy=%.3f, heavy_drop=%.4f > fluffy_drop=%.4f)" % [
			rel.get_file(), tr_def, tr_silky, tr_fluffy, drop_heavy, drop_fluffy],
			all_ok_p and tr_silky > tr_def * 1.25 and tr_fluffy > tr_def * 1.25 and drop_heavy > drop_fluffy) and ok

	# 13) Real model skirt regression check (Tokiwa Saki): no barrel/umbrella skirt bloat in A-pose
	var tokiwa_path := "d:/GoogleDrive/Documents/svgCollections/自分の写真やマーク/自画像/vroid/TokiwaSaki/Argon/常葉 紗奇.vrm"
	if FileAccess.file_exists(tokiwa_path):
		var skirt_bones: Array[String] = []
		for prefix in ["J_Sec_SkirtD06_", "J_Sec_SkirtD18_"]:
			for seg in [2, 3, 4, 5]:
				skirt_bones.append(prefix + str(seg))
		var skirt_modes := [
			{"label": "default", "drag_scale": 1.0, "inertia_scale": 1.0, "tip_flexibility": 0.0},
			{"label": "drag=0.45/inertia=1.35/tip=0.65", "drag_scale": 0.45, "inertia_scale": 1.35, "tip_flexibility": 0.65},
		]
		for sm in skirt_modes:
			var tres: Dictionary = VrmLoaderScript.load_vrm(tokiwa_path)
			if not _check("常葉 紗奇.vrm 読込 (%s)" % sm["label"], bool(tres.get("ok", false))):
				ok = false
				continue
			var tvrm = tres["runtime"]
			root_node.add_child(tvrm)
			tvrm.manual_step_only = true
			var tskel: Skeleton3D = tvrm.humanoid.skeleton
			tvrm.humanoid.reset_to_rest_pose()
			var rest_abs_x: Dictionary = {}
			var bones_found := true
			for bname in skirt_bones:
				var bi := tskel.find_bone(bname)
				if bi < 0:
					bones_found = false
					break
				rest_abs_x[bname] = absf(tskel.get_bone_global_pose(bi).origin.x)

			tvrm.direct_bone_overrides = {
				"leftUpperArm": Quaternion.from_euler(Vector3(0.0, 0.0, deg_to_rad(-45.0))),
				"rightUpperArm": Quaternion.from_euler(Vector3(0.0, 0.0, deg_to_rad(45.0))),
				"leftThumbProximal": Quaternion.from_euler(Vector3(0.0, deg_to_rad(15.0), 0.0)),
				"rightThumbProximal": Quaternion.from_euler(Vector3(0.0, deg_to_rad(-15.0), 0.0)),
			}
			tvrm.spring_bone.drag_scale = float(sm["drag_scale"])
			tvrm.spring_bone.inertia_scale = float(sm["inertia_scale"])
			tvrm.spring_bone.tip_flexibility = float(sm["tip_flexibility"])

			var max_bloat := -999.0
			var skirt_finite := bones_found
			if bones_found:
				for _f in range(120):
					tvrm.step(1.0 / 60.0)
					for bname in skirt_bones:
						var pos := tskel.get_bone_global_pose(tskel.find_bone(bname)).origin
						if not pos.is_finite():
							skirt_finite = false
							break
						max_bloat = maxf(max_bloat, absf(pos.x) - float(rest_abs_x[bname]))
					if not skirt_finite:
						break
			ok = _check("常葉 紗奇.vrm Aポーズスカート膨張なし (%s, max_bloat=%.5fm <= 0.00200m)" % [sm["label"], max_bloat],
				bones_found and skirt_finite and max_bloat <= 0.002) and ok
			tvrm.free()

	root_node.free()
	return ok
