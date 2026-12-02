extends SceneTree

## 体・頭への腕めり込み回避 2-Bone IK と SpringBone 手コライダー連携のテスト。

const VrmLoaderScript := preload("res://scripts/vrm/vrm_loader.gd")
const VrmSpringBoneScript := preload("res://scripts/vrm/vrm_springbone.gd")
const VrmHumanoidScript := preload("res://scripts/vrm/vrm_humanoid.gd")
const VrmRuntimeScript := preload("res://scripts/vrm/vrm_runtime.gd")
const VrmArmAvoidanceScript := preload("res://scripts/vrm/vrm_arm_avoidance.gd")

var _ran := false


func _process(_delta: float) -> bool:
	if _ran:
		return false
	_ran = true
	var ok := _run_tests()
	print("TEST_ARM_AVOIDANCE=", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
	return true


func _check(name: String, cond: bool) -> bool:
	print(("PASS " if cond else "FAIL ") + name)
	return cond


func _run_tests() -> bool:
	var ok := true
	var root_node := Node3D.new()
	get_root().add_child(root_node)

	var path := ProjectSettings.globalize_path("res://../assets/samples/Seed-san.vrm")
	var res: Dictionary = VrmLoaderScript.load_vrm(path)
	if not _check("Sample VRM loaded", bool(res.get("ok", false))):
		return false

	var vrm = res["runtime"]
	root_node.add_child(vrm)
	vrm.manual_step_only = true

	# 左手を胸の真ん中へ深くめり込ませる合成トラッキング姿勢 (+X左, +Y上, +Z前)
	var q_up_in := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.40, -0.80, 0.45).normalized()).normalized()
	var q_lo_world_chest := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.90, 0.25, -0.35).normalized()).normalized()
	var q_lo_in := (q_up_in.inverse() * q_lo_world_chest).normalized()
	var q_hd := Quaternion(Vector3(0.1, 0.2, 0.0).normalized(), deg_to_rad(25.0)).normalized()

	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_in,
		"leftLowerArm": q_lo_in,
		"leftHand": q_hd,
	}

	# 1) 回避オフ: 胸の近くにめり込む位置を記録
	vrm.avoid_body_enabled = false
	vrm.step(0.016)
	var chest_pos_off: Vector3 = vrm.humanoid.get_bone_world_transform("chest").origin
	var hand_pos_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var dist_off: float = hand_pos_off.distance_to(chest_pos_off)
	var tip_bone := "leftMiddleDistal" if vrm.humanoid.has_bone("leftMiddleDistal") else "leftHand"
	var tip_dist_off: float = vrm.humanoid.get_bone_world_transform(tip_bone).origin.distance_to(chest_pos_off)

	# 2) 回避オン: 胸・体幹から前方/外側へ押し出される
	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = true
	for _i in 20:
		vrm.step(0.016)
	var chest_pos_on: Vector3 = vrm.humanoid.get_bone_world_transform("chest").origin
	var hand_pos_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var dist_on: float = hand_pos_on.distance_to(chest_pos_on)
	var tip_dist_on: float = vrm.humanoid.get_bone_world_transform(tip_bone).origin.distance_to(chest_pos_on)
	ok = _check("腕の胸めり込み回避で手首が胸から押し出される (off=%.3f -> on=%.3f)" % [dist_off, dist_on], dist_on > dist_off + 0.04) and ok
	ok = _check("指先 (%s) も胸から押し出される (off=%.3f -> on=%.3f)" % [tip_bone, tip_dist_off, tip_dist_on], tip_dist_on > tip_dist_off + 0.04) and ok
	ok = _check("回避後も前方 (+Z) 側に保たれる", hand_pos_on.z >= chest_pos_on.z + 0.05) and ok

	# 3) 頭部・横髪への腕差し込みでも発散・NaNにならず押し出される
	var q_up_head := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.70, 0.50, 0.45).normalized()).normalized()
	var q_lo_world_head := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.92, 0.15, -0.35).normalized()).normalized()
	var q_lo_head := (q_up_head.inverse() * q_lo_world_head).normalized()
	vrm.avoid_body_enabled = false
	vrm.vmc_bone_overrides["leftUpperArm"] = q_up_head
	vrm.vmc_bone_overrides["leftLowerArm"] = q_lo_head
	vrm.step(0.016)
	var head_off: Vector3 = vrm.humanoid.get_bone_world_transform("head").origin
	var h_dist_off: float = vrm.humanoid.get_bone_world_transform("leftHand").origin.distance_to(head_off)

	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = true
	for _i in 20:
		vrm.step(0.016)
	var head_on: Vector3 = vrm.humanoid.get_bone_world_transform("head").origin
	var h_hand_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var h_dist_on: float = h_hand_on.distance_to(head_on)
	ok = _check("頭部付近へのめり込み回避で手首が押し出される (off=%.3f -> on=%.3f)" % [h_dist_off, h_dist_on], h_dist_on > h_dist_off + 0.03 and h_hand_on.is_finite()) and ok

	# 3b) 手首は前方に出ていて問題ないが二の腕(上腕)が胸へめり込む姿勢での弱い貫通抑制
	var q_up_ua_in := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.60, -0.65, 0.46).normalized()).normalized()
	var q_lo_world_fwd := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.25, 0.10, 0.96).normalized()).normalized()
	var q_lo_ua_in := (q_up_ua_in.inverse() * q_lo_world_fwd).normalized()
	vrm.avoid_body_enabled = false
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_ua_in,
		"leftLowerArm": q_lo_ua_in,
		"leftHand": q_hd,
	}
	vrm.step(0.016)
	var sh_ua_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftUpperArm").origin
	var el_ua_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
	var ua_mid_off: Vector3 = sh_ua_off.lerp(el_ua_off, 0.65)
	var bust_ref_off: Vector3 = vrm.humanoid.get_bone_world_transform("chest").origin + Vector3(0.0, 0.05, 0.06)
	var ua_dist_off: float = ua_mid_off.distance_to(bust_ref_off)

	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = true
	for _i in 20:
		vrm.step(0.016)
	var sh_ua_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftUpperArm").origin
	var el_ua_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
	var hand_ua_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var ua_mid_on: Vector3 = sh_ua_on.lerp(el_ua_on, 0.65)
	var bust_ref_on: Vector3 = vrm.humanoid.get_bone_world_transform("chest").origin + Vector3(0.0, 0.05, 0.06)
	var ua_dist_on: float = ua_mid_on.distance_to(bust_ref_on)
	var ua_gain: float = ua_dist_on - ua_dist_off
	var wr_gain: float = dist_on - dist_off
	ok = _check("二の腕の胸めり込みが手首より弱く抑えられる (off=%.3f -> on=%.3f, ua_gain=%.3f < wr_gain=%.3f)" % [ua_dist_off, ua_dist_on, ua_gain, wr_gain], ua_gain > 0.015 and ua_gain < wr_gain and ua_mid_on.is_finite() and el_ua_on.is_finite() and hand_ua_on.is_finite()) and ok

	# 3c) 自然に腕を下ろした垂れ腕では不自然に外へ開かない
	var q_up_left_hang := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.25, -0.97, 0.0).normalized()).normalized()
	var q_up_right_hang := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(-0.25, -0.97, 0.0).normalized()).normalized()
	vrm.avoid_body_enabled = false
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_left_hang,
		"leftLowerArm": Quaternion.IDENTITY,
		"rightUpperArm": q_up_right_hang,
		"rightLowerArm": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var l_sh_hang: Vector3 = vrm.humanoid.get_bone_world_transform("leftUpperArm").origin
	var l_el_hang_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
	var r_sh_hang: Vector3 = vrm.humanoid.get_bone_world_transform("rightUpperArm").origin
	var r_el_hang_off: Vector3 = vrm.humanoid.get_bone_world_transform("rightLowerArm").origin

	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = true
	for _i in 20:
		vrm.step(0.016)
	var l_el_hang_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
	var r_el_hang_on: Vector3 = vrm.humanoid.get_bone_world_transform("rightLowerArm").origin
	var l_el_delta: float = l_el_hang_on.distance_to(l_el_hang_off)
	var r_el_delta: float = r_el_hang_on.distance_to(r_el_hang_off)
	ok = _check("自然な垂れ腕では二の腕が外へ開かない (L=%.4f, R=%.4f)" % [l_el_delta, r_el_delta], l_el_hang_off.y < l_sh_hang.y and r_el_hang_off.y < r_sh_hang.y and l_el_delta < 0.015 and r_el_delta < 0.015) and ok

	# 以降のセクション用に状態を戻す
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_in,
		"leftLowerArm": q_lo_in,
		"leftHand": q_hd,
	}

	# 4) SpringBone 手コライダーの生成と揺れものへの押し出し作用
	vrm.hand_spring_collide_enabled = true
	vrm.step(0.016)
	var cols: Array = vrm.arm_avoidance.build_hand_spring_colliders(vrm.humanoid)
	var cols_ok: bool = cols.size() >= 4
	var cols_meta_ok: bool = cols.size() == 4
	for ci in range(cols.size()):
		var c = cols[ci]
		if c == null or c.radius <= 0.03:
			cols_ok = false
		if c == null or not (str(c.source_side) in ["left", "right"]) or int(c.source_bone_idx) < 0:
			cols_meta_ok = false
	ok = _check("SpringBone 用の手・前腕コライダー 4 つが生成される", cols_ok and vrm.spring_bone.extra_colliders.size() >= 4) and ok
	ok = _check("手・前腕コライダーに左右・発生元ボーン情報が付与される", cols_meta_ok) and ok

	if not vrm.spring_bone.springs.is_empty() and not vrm.spring_bone.springs[0].joints.is_empty():
		var target_chain = vrm.spring_bone.springs[0]
		for sc in vrm.spring_bone.springs:
			if str(sc.name).to_lower().contains("hair"):
				target_chain = sc
				break
		var js = target_chain.joints[0]
		var tail_test := Vector3(1.0, 1.0, 1.0)
		var sphere_col = VrmSpringBoneScript.ColliderDef.new()
		sphere_col.shape = "sphere"
		sphere_col.w_p0 = tail_test - Vector3(0.0, 0.0, 0.02)
		sphere_col.radius = 0.08
		var pushed: Vector3 = vrm.spring_bone._resolve_collider(sphere_col, tail_test, maxf(0.01, js.hit_radius))
		ok = _check("手コライダー球が SpringBone ジョイントを押せる", pushed.distance_to(sphere_col.w_p0) >= 0.08) and ok

		# 実モデルの髪 SpringBone チェーンに外部コライダーを当てて実際に揺れ動くかを検証
		vrm.step(0.016)
		var center_xf: Transform3D = vrm.spring_bone._get_center_transform(target_chain)
		var tail_world_before: Vector3 = center_xf * js.current_tail
		var tail_before_local: Vector3 = js.current_tail
		var fake_hand = VrmSpringBoneScript.ColliderDef.new()
		fake_hand.shape = "sphere"
		fake_hand.w_p0 = tail_world_before + Vector3(0.0, 0.0, 0.03)
		fake_hand.radius = 0.09
		vrm.hand_spring_collide_enabled = false
		vrm.spring_bone.extra_colliders = [fake_hand]
		vrm.spring_bone.update(0.016)
		var deflect: float = (js.current_tail - tail_before_local).length()
		vrm.spring_bone.extra_colliders.clear()
		vrm.hand_spring_collide_enabled = true
		ok = _check("実モデルの髪 SpringBone (%s) が手コライダーで実際に押し出される (変位=%.4f)" % [target_chain.name, deflect], deflect > 0.005) and ok

	# 5) VMC トラッキングが空のときは干渉せず extra_colliders も空になる
	vrm.vmc_bone_overrides.clear()
	vrm.direct_bone_overrides = {
		"leftUpperArm": q_up_in,
		"leftLowerArm": q_lo_in,
	}
	vrm.step(0.016)
	var hand_direct: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	ok = _check("非トラッキング時は腕回避や手コライダーが介入しない", hand_direct.distance_to(hand_pos_off) < 1e-4 and vrm.spring_bone.extra_colliders.is_empty()) and ok

	# 6) 顔正面に手をかざしたとき、顔の前 (+Z) に留まり横へ大きく逸れない
	var q_up_ff := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(-0.30, -0.35, 0.88).normalized()).normalized()
	var q_lo_world_ff := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(0.75, 0.60, 0.28).normalized()).normalized()
	var q_lo_ff := (q_up_ff.inverse() * q_lo_world_ff).normalized()
	vrm.avoid_body_enabled = false
	vrm.vmc_bone_overrides = {
		"rightUpperArm": q_up_ff,
		"rightLowerArm": q_lo_ff,
		"rightHand": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var hand_ff_off: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = true
	for _i in 20:
		vrm.step(0.016)
	var head_ff: Vector3 = vrm.humanoid.get_bone_world_transform("head").origin
	var hand_ff: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
	var drift_x := absf(hand_ff.x - hand_ff_off.x)
	ok = _check("顔正面にかざした手は前に押し出され横へ大きく逸れない (off_dx=%.3f -> dx=%.3f, drift=%.3f, dz=%.3f)" % [
		absf(hand_ff_off.x - head_ff.x), absf(hand_ff.x - head_ff.x), drift_x, hand_ff.z - head_ff.z],
		absf(hand_ff.x - head_ff.x) < 0.07 and drift_x < 0.04 and (hand_ff.z - head_ff.z) > 0.11 and hand_ff.is_finite()) and ok

	# 7) 解決順の優先検証: extra_colliders (手) が VRM 固有コライダー (頭・体) より先に解決され、体幹/頭めり込みを防ぐ
	if not vrm.spring_bone.springs.is_empty():
		var hair_c = null
		for sc in vrm.spring_bone.springs:
			if str(sc.name).to_lower().contains("hair") and sc.joints.size() >= 2 and not sc.collider_indices.is_empty():
				hair_c = sc
				break
		if hair_c != null:
			vrm.vmc_bone_overrides.clear()
			vrm.direct_bone_overrides.clear()
			vrm.hand_spring_collide_enabled = false
			vrm.spring_bone.extra_colliders.clear()
			for _i in 20:
				vrm.step(0.016)
			var hjs = hair_c.joints[hair_c.joints.size() - 1]
			var h_tail_w: Vector3 = vrm.spring_bone._get_center_transform(hair_c) * hjs.current_tail
			var head_pos_w: Vector3 = vrm.humanoid.get_bone_world_transform("head").origin
			var out_d: Vector3 = (h_tail_w - head_pos_w).normalized()
			var press_h = VrmSpringBoneScript.ColliderDef.new()
			press_h.shape = "sphere"
			press_h.source_side = "left"
			press_h.w_p0 = h_tail_w + out_d * 0.03
			press_h.radius = 0.09
			vrm.spring_bone.extra_colliders = [press_h]
			for _i in 20:
				vrm.spring_bone.update(0.016)
			var h_after_w: Vector3 = vrm.spring_bone._get_center_transform(hair_c) * hjs.current_tail
			var max_head_pen := -999.0
			for ci in hair_c.collider_indices:
				var cd = vrm.spring_bone.colliders[ci]
				if cd == null or cd.shape != "sphere":
					continue
				max_head_pen = maxf(max_head_pen, (cd.radius + hjs.hit_radius) - h_after_w.distance_to(cd.w_p0))
			vrm.spring_bone.extra_colliders.clear()
			ok = _check("extra_colliders 後に VRM 固有コライダーが解決され頭へめり込まない (pen=%.4f)" % max_head_pen, max_head_pen <= 0.002) and ok

	# 8) 腕階層チェーンへの同側 extra_colliders 除外・異側適用・リボン維持・Bust チェーン保護
	var skel_s := Skeleton3D.new()
	root_node.add_child(skel_s)
	var b_hips := skel_s.add_bone("Hips")
	var b_chest := skel_s.add_bone("Chest")
	skel_s.set_bone_parent(b_chest, b_hips)
	var b_lua := skel_s.add_bone("L_UpperArm")
	skel_s.set_bone_parent(b_lua, b_chest)
	var b_lla := skel_s.add_bone("L_LowerArm")
	skel_s.set_bone_parent(b_lla, b_lua)
	var b_lh := skel_s.add_bone("L_Hand")
	skel_s.set_bone_parent(b_lh, b_lla)
	var b_rua := skel_s.add_bone("R_UpperArm")
	skel_s.set_bone_parent(b_rua, b_chest)
	var b_rla := skel_s.add_bone("R_LowerArm")
	skel_s.set_bone_parent(b_rla, b_rua)
	var b_sl_l1 := skel_s.add_bone("J_Sec_L_Sleeve1")
	skel_s.set_bone_parent(b_sl_l1, b_lla)
	var b_sl_l2 := skel_s.add_bone("J_Sec_L_Sleeve2")
	skel_s.set_bone_parent(b_sl_l2, b_sl_l1)
	var b_sl_h1 := skel_s.add_bone("J_Sec_L_Cuff1")
	skel_s.set_bone_parent(b_sl_h1, b_lh)
	var b_sl_h2 := skel_s.add_bone("J_Sec_L_Cuff2")
	skel_s.set_bone_parent(b_sl_h2, b_sl_h1)
	var b_sl_r1 := skel_s.add_bone("J_Sec_R_Sleeve1")
	skel_s.set_bone_parent(b_sl_r1, b_rla)
	var b_sl_r2 := skel_s.add_bone("J_Sec_R_Sleeve2")
	skel_s.set_bone_parent(b_sl_r2, b_sl_r1)
	var b_bust1 := skel_s.add_bone("J_Sec_L_Bust1")
	skel_s.set_bone_parent(b_bust1, b_chest)
	var b_bust2 := skel_s.add_bone("J_Sec_L_Bust2")
	skel_s.set_bone_parent(b_bust2, b_bust1)
	var b_rib1 := skel_s.add_bone("J_Sec_Ribbon1")
	skel_s.set_bone_parent(b_rib1, b_chest)
	var b_rib2 := skel_s.add_bone("J_Sec_Ribbon2")
	skel_s.set_bone_parent(b_rib2, b_rib1)
	for bi in range(skel_s.get_bone_count()):
		skel_s.set_bone_rest(bi, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.05, 0.0)))
	skel_s.reset_bone_poses()

	var node_map_s := {}
	var jnodes_s: Array = []
	for bi in range(skel_s.get_bone_count()):
		node_map_s[bi] = {"type": "bone", "skeleton": skel_s, "bone_idx": bi}
		jnodes_s.append({"name": skel_s.get_bone_name(bi), "children": []})
	var gltf_s := {
		"nodes": jnodes_s,
		"extensions": {
			"VRMC_vrm": {
				"humanoid": {
					"humanBones": {
						"hips": {"node": b_hips},
						"chest": {"node": b_chest},
						"leftUpperArm": {"node": b_lua},
						"leftLowerArm": {"node": b_lla},
						"leftHand": {"node": b_lh},
						"rightUpperArm": {"node": b_rua},
						"rightLowerArm": {"node": b_rla},
					}
				}
			},
			"VRMC_springBone": {
				"colliders": [],
				"colliderGroups": [],
				"springs": [
					{"name": "Sleeve_L", "joints": [{"node": b_sl_l1, "hitRadius": 0.02, "stiffness": 1.0}, {"node": b_sl_l2, "hitRadius": 0.0}]},
					{"name": "Cuff_L", "joints": [{"node": b_sl_h1, "hitRadius": 0.02, "stiffness": 1.0}, {"node": b_sl_h2, "hitRadius": 0.0}]},
					{"name": "Sleeve_R", "joints": [{"node": b_sl_r1, "hitRadius": 0.02, "stiffness": 1.0}, {"node": b_sl_r2, "hitRadius": 0.0}]},
					{"name": "Bust", "joints": [{"node": b_bust1, "hitRadius": 0.02, "stiffness": 1.0}, {"node": b_bust2, "hitRadius": 0.0}]},
					{"name": "ChestRibbon", "joints": [{"node": b_rib1, "hitRadius": 0.02, "stiffness": 1.0}, {"node": b_rib2, "hitRadius": 0.0}]},
				]
			}
		}
	}
	var sb_s := VrmSpringBoneScript.new()
	sb_s.setup(gltf_s, node_map_s)
	var ch_sl_l = sb_s.springs[0]
	var ch_cuff_l = sb_s.springs[1]
	var ch_sl_r = sb_s.springs[2]
	var ch_bust = sb_s.springs[3]
	var ch_rib = sb_s.springs[4]
	ok = _check("腕階層/Bust/リボンのチェーン分類が正しい",
		ch_sl_l.owner_side == "left" and not ch_sl_l.is_bust
		and ch_cuff_l.owner_side == "left" and not ch_cuff_l.is_bust
		and ch_sl_r.owner_side == "right" and not ch_sl_r.is_bust
		and ch_bust.owner_side == "" and ch_bust.is_bust
		and ch_rib.owner_side == "" and not ch_rib.is_bust) and ok

	var test_push := func(chain, side_str: String) -> float:
		skel_s.reset_bone_poses()
		sb_s.reset_state()
		var js = chain.joints[0]
		var before: Vector3 = js.current_tail
		var w_pt: Vector3 = sb_s._get_center_transform(chain) * before
		var ec = VrmSpringBoneScript.ColliderDef.new()
		ec.shape = "sphere"
		ec.source_side = side_str
		ec.w_p0 = w_pt + Vector3(0.0, 0.0, 0.02)
		ec.radius = 0.08
		sb_s.extra_colliders = [ec]
		sb_s.update(0.016)
		sb_s.extra_colliders.clear()
		return (js.current_tail - before).length()

	var sl_l_same: float = test_push.call(ch_sl_l, "left")
	var sl_l_opp: float = test_push.call(ch_sl_l, "right")
	var cuff_l_same: float = test_push.call(ch_cuff_l, "left")
	var sl_r_same: float = test_push.call(ch_sl_r, "right")
	var sl_r_opp: float = test_push.call(ch_sl_r, "left")
	var bust_push: float = test_push.call(ch_bust, "left")
	var rib_push: float = test_push.call(ch_rib, "left")
	ok = _check("同側腕 extra_colliders は除外され異側・リボンは反応し Bust は保護される (L_same=%.4f L_opp=%.4f cuff=%.4f R_same=%.4f R_opp=%.4f Bust=%.4f Rib=%.4f)" % [
		sl_l_same, sl_l_opp, cuff_l_same, sl_r_same, sl_r_opp, bust_push, rib_push],
		sl_l_same < 1e-4 and sl_l_opp > 0.005 and cuff_l_same < 1e-4
		and sl_r_same < 1e-4 and sl_r_opp > 0.005
		and bust_push < 1e-4 and rib_push > 0.005) and ok
	skel_s.free()

	# 9) ソフト胸回避 (apply_soft_bust_yield) と 10) 2段階胸郭コア腕回避の検証
	var soft_ok: bool = _run_soft_bust_and_two_stage_tests(root_node)
	ok = soft_ok and ok

	return ok


func _build_soft_bust_test_vrm(parent_node: Node3D) -> Dictionary:
	var runtime = VrmRuntimeScript.new()
	var gen_root := Node3D.new()
	runtime.add_child(gen_root)
	var skel := Skeleton3D.new()
	gen_root.add_child(skel)
	parent_node.add_child(runtime)
	runtime.manual_step_only = true

	var add_b := func(bname: String, parent_idx: int, pos: Vector3, rot: Quaternion = Quaternion.IDENTITY) -> int:
		var bi := skel.add_bone(bname)
		if parent_idx >= 0:
			skel.set_bone_parent(bi, parent_idx)
		skel.set_bone_rest(bi, Transform3D(Basis(rot), pos))
		return bi

	var b_hips: int = add_b.call("J_Bip_C_Hips", -1, Vector3(0.0, 0.90, 0.0))
	var b_spine: int = add_b.call("J_Bip_C_Spine", b_hips, Vector3(0.0, 0.10, 0.0))
	var b_chest: int = add_b.call("J_Bip_C_Chest", b_spine, Vector3(0.0, 0.12, 0.0))
	var b_uchest: int = add_b.call("J_Bip_C_UpperChest", b_chest, Vector3(0.0, 0.12, 0.0))
	var b_neck: int = add_b.call("J_Bip_C_Neck", b_uchest, Vector3(0.0, 0.12, 0.0))
	var b_head: int = add_b.call("J_Bip_C_Head", b_neck, Vector3(0.0, 0.08, 0.0))

	var b_lua: int = add_b.call("J_Bip_L_UpperArm", b_uchest, Vector3(0.14, 0.08, -0.02))
	var b_lla: int = add_b.call("J_Bip_L_LowerArm", b_lua, Vector3(0.22, 0.0, 0.0))
	var b_lh: int = add_b.call("J_Bip_L_Hand", b_lla, Vector3(0.20, 0.0, 0.0))
	var b_lmp: int = add_b.call("J_Bip_L_MiddleProx", b_lh, Vector3(0.06, 0.0, 0.0))
	var b_lmd: int = add_b.call("J_Bip_L_MiddleDist", b_lmp, Vector3(0.05, 0.0, 0.0))

	var b_rua: int = add_b.call("J_Bip_R_UpperArm", b_uchest, Vector3(-0.14, 0.08, -0.02))
	var b_rla: int = add_b.call("J_Bip_R_LowerArm", b_rua, Vector3(-0.22, 0.0, 0.0))
	var b_rh: int = add_b.call("J_Bip_R_Hand", b_rla, Vector3(-0.20, 0.0, 0.0))
	var b_rmp: int = add_b.call("J_Bip_R_MiddleProx", b_rh, Vector3(-0.06, 0.0, 0.0))
	var b_rmd: int = add_b.call("J_Bip_R_MiddleDist", b_rmp, Vector3(-0.05, 0.0, 0.0))

	var q_bust_fwd := Quaternion(Vector3.RIGHT, PI * 0.5)
	var b_lb1: int = add_b.call("J_Sec_L_Bust1", b_uchest, Vector3(0.06, -0.01, 0.065), q_bust_fwd)
	var b_lb2: int = add_b.call("J_Sec_L_Bust2", b_lb1, Vector3(0.0, 0.04, 0.0))
	var b_lb3: int = add_b.call("J_Sec_L_Bust3", b_lb2, Vector3(0.0, 0.04, 0.0))
	var b_rb1: int = add_b.call("J_Sec_R_Bust1", b_uchest, Vector3(-0.06, -0.01, 0.065), q_bust_fwd)
	var b_rb2: int = add_b.call("J_Sec_R_Bust2", b_rb1, Vector3(0.0, 0.04, 0.0))
	var b_rb3: int = add_b.call("J_Sec_R_Bust3", b_rb2, Vector3(0.0, 0.04, 0.0))

	var b_ls1: int = add_b.call("J_Sec_L_Sleeve1", b_lla, Vector3(0.05, 0.0, 0.08))
	var b_ls2: int = add_b.call("J_Sec_L_Sleeve2", b_ls1, Vector3(0.06, 0.0, 0.0))
	var b_rs1: int = add_b.call("J_Sec_R_Sleeve1", b_rla, Vector3(-0.05, 0.0, 0.08))
	var b_rs2: int = add_b.call("J_Sec_R_Sleeve2", b_rs1, Vector3(-0.06, 0.0, 0.0))
	skel.reset_bone_poses()

	var node_map := {}
	var jnodes: Array = []
	for bi in range(skel.get_bone_count()):
		node_map[bi] = {"type": "bone", "skeleton": skel, "bone_idx": bi}
		jnodes.append({"name": skel.get_bone_name(bi), "children": []})

	var gltf := {
		"nodes": jnodes,
		"extensions": {
			"VRMC_vrm": {
				"humanoid": {
					"humanBones": {
						"hips": {"node": b_hips},
						"spine": {"node": b_spine},
						"chest": {"node": b_chest},
						"upperChest": {"node": b_uchest},
						"neck": {"node": b_neck},
						"head": {"node": b_head},
						"leftUpperArm": {"node": b_lua},
						"leftLowerArm": {"node": b_lla},
						"leftHand": {"node": b_lh},
						"leftMiddleProximal": {"node": b_lmp},
						"leftMiddleDistal": {"node": b_lmd},
						"rightUpperArm": {"node": b_rua},
						"rightLowerArm": {"node": b_rla},
						"rightHand": {"node": b_rh},
						"rightMiddleProximal": {"node": b_rmp},
						"rightMiddleDistal": {"node": b_rmd},
					}
				}
			},
			"VRMC_springBone": {
				"colliders": [
					{"node": b_hips, "shape": {"capsule": {"offset": [-0.14, 0.0, 0.0], "tail": [0.14, 0.0, 0.0], "radius": 0.07}}},
					{"node": b_uchest, "shape": {"capsule": {"offset": [0.0, -0.02, -0.04], "tail": [0.0, -0.02, 0.09], "radius": 0.09}}},
					{"node": b_head, "shape": {"sphere": {"offset": [0.0, 0.08, 0.0], "radius": 0.09}}},
				],
				"colliderGroups": [{"colliders": [0, 1, 2]}],
				"springs": [
					{"name": "Bust_L", "joints": [
						{"node": b_lb1, "hitRadius": 0.024, "stiffness": 1.0, "dragForce": 0.5},
						{"node": b_lb2, "hitRadius": 0.024, "stiffness": 1.0, "dragForce": 0.5},
						{"node": b_lb3, "hitRadius": 0.0},
					]},
					{"name": "Bust_R", "joints": [
						{"node": b_rb1, "hitRadius": 0.024, "stiffness": 1.0, "dragForce": 0.5},
						{"node": b_rb2, "hitRadius": 0.024, "stiffness": 1.0, "dragForce": 0.5},
						{"node": b_rb3, "hitRadius": 0.0},
					]},
					{"name": "Sleeve_L", "joints": [
						{"node": b_ls1, "hitRadius": 0.02, "stiffness": 1.0},
						{"node": b_ls2, "hitRadius": 0.0},
					]},
					{"name": "Sleeve_R", "joints": [
						{"node": b_rs1, "hitRadius": 0.02, "stiffness": 1.0},
						{"node": b_rs2, "hitRadius": 0.0},
					]},
				],
			},
		},
	}

	var hum := VrmHumanoidScript.new()
	hum.setup(gen_root, gltf, node_map)
	var sb := VrmSpringBoneScript.new()
	sb.setup(gltf, node_map)
	runtime.initialize_subsystems("", "1.0", hum, null, null, null, null, sb, [], [])
	return {"runtime": runtime, "skel": skel, "b_lb1": b_lb1, "b_rb1": b_rb1}


func _run_soft_bust_and_two_stage_tests(root_node: Node3D) -> bool:
	var ok := true
	var rig := _build_soft_bust_test_vrm(root_node)
	var vrm = rig["runtime"]
	var skel: Skeleton3D = rig["skel"]
	var b_lb1: int = int(rig["b_lb1"])
	var b_rb1: int = int(rig["b_rb1"])
	var rest_l_pos: Vector3 = skel.get_bone_rest(b_lb1).origin
	var rest_r_pos: Vector3 = skel.get_bone_rest(b_rb1).origin
	var rest_l_sc: Vector3 = skel.get_bone_rest(b_lb1).basis.get_scale()
	var rest_r_sc: Vector3 = skel.get_bone_rest(b_rb1).basis.get_scale()
	var rest_l_rot: Quaternion = skel.get_bone_rest(b_lb1).basis.orthonormalized().get_rotation_quaternion()

	# 9a) 垂れ腕 (StandIdle) では Bust1 圧迫が厳密に 0.000 かつ広スカートで腕が開かない
	var q_up_l_hang := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.22, -0.975, 0.0).normalized()).normalized()
	var q_up_r_hang := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(-0.22, -0.975, 0.0).normalized()).normalized()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_hang,
		"leftLowerArm": Quaternion.IDENTITY,
		"rightUpperArm": q_up_r_hang,
		"rightLowerArm": Quaternion.IDENTITY,
	}
	vrm.avoid_body_enabled = false
	vrm.step(0.016)
	var hang_l_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var hang_r_off: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = true
	for _i in 20:
		vrm.step(0.016)
	var hang_l_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var hang_r_on: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
	var hang_bust_pos_d: float = maxf(skel.get_bone_pose_position(b_lb1).distance_to(rest_l_pos), skel.get_bone_pose_position(b_rb1).distance_to(rest_r_pos))
	var hang_bust_sc_d: float = maxf(skel.get_bone_pose_scale(b_lb1).distance_to(rest_l_sc), skel.get_bone_pose_scale(b_rb1).distance_to(rest_r_sc))
	ok = _check("垂れ腕では Bust1 圧迫が厳密に 0.000 かつ広スカートで腕が開かない (bust_d=%.6f, hand_d=%.4f)" % [
		hang_bust_pos_d + hang_bust_sc_d, maxf(hang_l_on.distance_to(hang_l_off), hang_r_on.distance_to(hang_r_off))],
		hang_bust_pos_d < 1e-6 and hang_bust_sc_d < 1e-6
		and hang_l_on.distance_to(hang_l_off) < 0.005 and hang_r_on.distance_to(hang_r_off) < 0.005) and ok

	# 9b & 10a) 脇を締めて両手を胸前へ寄せる姿勢: 手が横 (±X) へ弾かれず Bust1 が後方・内側へ滑らかに避ける
	var q_up_l_tuck := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.08, -0.92, 0.38).normalized()).normalized()
	var q_lo_l_tuck_w := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.36, 0.55, 0.75).normalized()).normalized()
	var q_lo_l_tuck := (q_up_l_tuck.inverse() * q_lo_l_tuck_w).normalized()
	var q_up_r_tuck := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(0.08, -0.92, 0.38).normalized()).normalized()
	var q_lo_r_tuck_w := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(0.36, 0.55, 0.75).normalized()).normalized()
	var q_lo_r_tuck := (q_up_r_tuck.inverse() * q_lo_r_tuck_w).normalized()

	vrm.avoid_body_enabled = false
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_tuck,
		"leftLowerArm": q_lo_l_tuck,
		"leftHand": Quaternion.IDENTITY,
		"rightUpperArm": q_up_r_tuck,
		"rightLowerArm": q_lo_r_tuck,
		"rightHand": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var tuck_l_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var tuck_r_off: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
	var sh_l_pos: Vector3 = vrm.humanoid.get_bone_world_transform("leftUpperArm").origin
	var sh_r_pos: Vector3 = vrm.humanoid.get_bone_world_transform("rightUpperArm").origin
	var bust_l_w_off: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_lb1)).origin
	var bust_r_w_off: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_rb1)).origin

	vrm.avoid_body_enabled = true
	vrm.arm_avoidance.reset()
	vrm.step(0.016)
	var bust_l_step1: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_lb1)).origin
	var d_step1: float = bust_l_step1.distance_to(bust_l_w_off)
	for _i in 24:
		vrm.step(0.016)
	var tuck_l_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var tuck_r_on: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
	var bust_l_w_on: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_lb1)).origin
	var bust_r_w_on: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_rb1)).origin
	var delta_l: Vector3 = bust_l_w_on - bust_l_w_off
	var delta_r: Vector3 = bust_r_w_on - bust_r_w_off
	var l_sc_on: Vector3 = skel.get_bone_pose_scale(b_lb1)
	var dq_l: Quaternion = rest_l_rot.inverse() * skel.get_bone_pose_rotation(b_lb1)
	if dq_l.w < 0.0:
		dq_l = -dq_l
	var rot_l_deg: float = rad_to_deg(dq_l.get_angle())

	ok = _check("腕・袖の接近で Bust1 が後方・内側へ滑らかに避け安全クランプ内に収まる (dz=%.4f, Ldx=%.4f, Rdx=%.4f, sy=%.3f, rot=%.2f°)" % [
		delta_l.z, delta_l.x, delta_r.x, l_sc_on.y, rot_l_deg],
		delta_l.is_finite() and delta_r.is_finite() and l_sc_on.is_finite()
		and delta_l.z < -0.008 and delta_l.z >= -0.036
		and delta_r.z < -0.008 and delta_r.z >= -0.036
		and delta_l.x < -0.002 and delta_r.x > 0.002
		and absf(delta_l.x) <= 0.020 and absf(delta_r.x) <= 0.020
		and delta_l.y <= 0.002 and delta_r.y <= 0.002
		and l_sc_on.y >= 0.829 and l_sc_on.y <= 0.98
		and rot_l_deg <= 10.0
		and d_step1 > 0.0 and d_step1 < delta_l.length()) and ok

	ok = _check("脇締め胸前寄せで手が横 (±X) へ大きく弾かれない (Ldx=%.4f, Rdx=%.4f)" % [
		tuck_l_on.x - tuck_l_off.x, tuck_r_on.x - tuck_r_off.x],
		tuck_l_on.is_finite() and tuck_r_on.is_finite()
		and absf(tuck_l_on.x - tuck_l_off.x) < 0.020 and absf(tuck_r_on.x - tuck_r_off.x) < 0.020
		and (tuck_l_on.x - tuck_l_off.x) < 0.012 and (tuck_r_on.x - tuck_r_off.x) > -0.012
		and tuck_l_on.x < sh_l_pos.x and tuck_r_on.x > sh_r_pos.x) and ok

	# 9c) avoid_body_enabled = false / トラッキング解除で 0 へ戻り reset() で即座にクリア
	vrm.avoid_body_enabled = false
	for _i in 50:
		vrm.step(0.016)
	var off_pos_d: float = skel.get_bone_pose_position(b_lb1).distance_to(rest_l_pos)
	var off_sc_d: float = skel.get_bone_pose_scale(b_lb1).distance_to(rest_l_sc)

	vrm.avoid_body_enabled = true
	for _i in 25:
		vrm.step(0.016)
	var recompress_d: float = skel.get_bone_pose_position(b_lb1).distance_to(rest_l_pos)
	vrm.vmc_bone_overrides.clear()
	for _i in 50:
		vrm.step(0.016)
	var untrack_pos_d: float = skel.get_bone_pose_position(b_lb1).distance_to(rest_l_pos)
	var untrack_sc_d: float = skel.get_bone_pose_scale(b_lb1).distance_to(rest_l_sc)

	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_tuck,
		"leftLowerArm": q_lo_l_tuck,
		"leftHand": Quaternion.IDENTITY,
	}
	for _i in 25:
		vrm.step(0.016)
	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = false
	vrm.step(0.016)
	var reset_pos_d: float = skel.get_bone_pose_position(b_lb1).distance_to(rest_l_pos)
	var reset_sc_d: float = skel.get_bone_pose_scale(b_lb1).distance_to(rest_l_sc)
	ok = _check("avoid_body_enabled=false・トラッキング解除で0へ戻り reset() で即座にクリアされる (off=%.5f, untrack=%.5f, reset=%.5f)" % [
		off_pos_d, untrack_pos_d, reset_pos_d],
		recompress_d > 0.008 and off_pos_d < 1e-3 and off_sc_d < 1e-3
		and untrack_pos_d < 1e-3 and untrack_sc_d < 1e-3
		and reset_pos_d < 1e-5 and reset_sc_d < 1e-5) and ok

	# 9d) 胸下部側から肘・前腕が接近しても Bust1 が上方 (+Y > +0.002 m) へ持ち上がらない
	var q_up_l_low := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.04, -0.94, 0.34).normalized()).normalized()
	var q_lo_l_low_w := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.78, 0.45, 0.43).normalized()).normalized()
	var q_lo_l_low := (q_up_l_low.inverse() * q_lo_l_low_w).normalized()
	var q_up_r_low := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(0.04, -0.94, 0.34).normalized()).normalized()
	var q_lo_r_low_w := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(0.78, 0.45, 0.43).normalized()).normalized()
	var q_lo_r_low := (q_up_r_low.inverse() * q_lo_r_low_w).normalized()
	vrm.avoid_body_enabled = false
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_low,
		"leftLowerArm": q_lo_l_low,
		"leftHand": Quaternion.IDENTITY,
		"rightUpperArm": q_up_r_low,
		"rightLowerArm": q_lo_r_low,
		"rightHand": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var bust_l_low_off: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_lb1)).origin
	var bust_r_low_off: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_rb1)).origin
	var el_l_low: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
	vrm.avoid_body_enabled = true
	vrm.arm_avoidance.reset()
	for _i in 24:
		vrm.step(0.016)
	var bust_l_low_on: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_lb1)).origin
	var bust_r_low_on: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_rb1)).origin
	var dl_low: Vector3 = bust_l_low_on - bust_l_low_off
	var dr_low: Vector3 = bust_r_low_on - bust_r_low_off
	ok = _check("胸下部側からの接近でも Bust1 が上方 (+Y) へ持ち上がらない (el_y=%.3f < bust_y=%.3f, Ldy=%.5f, Rdy=%.5f, Ldz=%.4f)" % [
		el_l_low.y, bust_l_low_off.y, dl_low.y, dr_low.y, dl_low.z],
		dl_low.is_finite() and dr_low.is_finite()
		and el_l_low.y < bust_l_low_off.y
		and dl_low.y <= 0.002 and dr_low.y <= 0.002
		and dl_low.z < -0.005 and dr_low.z < -0.005
		and dl_low.x < -0.001 and dr_low.x > 0.001) and ok

	# 9e) sleeve_pad > 0.01 の広袖前腕前方ポーズで垂れ袖プロキシが効いて十分に後方・内側へ避け、垂れ腕では 0.000 を維持
	var measured_pad: float = VrmArmAvoidanceScript._measure_sleeve_pad(vrm.spring_bone, vrm.humanoid)
	var q_up_l_wide := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.06, -0.25, 0.97).normalized()).normalized()
	var q_lo_l_wide_w := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.96, 0.04, 0.28).normalized()).normalized()
	var q_lo_l_wide := (q_up_l_wide.inverse() * q_lo_l_wide_w).normalized()
	var q_up_r_wide := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(-0.06, -0.25, 0.97).normalized()).normalized()
	var q_lo_r_wide_w := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(0.96, 0.04, 0.28).normalized()).normalized()
	var q_lo_r_wide := (q_up_r_wide.inverse() * q_lo_r_wide_w).normalized()
	vrm.avoid_body_enabled = false
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_wide,
		"leftLowerArm": q_lo_l_wide,
		"leftHand": Quaternion.IDENTITY,
		"rightUpperArm": q_up_r_wide,
		"rightLowerArm": q_lo_r_wide,
		"rightHand": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var bust_l_wide_off: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_lb1)).origin
	var bust_r_wide_off: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_rb1)).origin
	var el_l_wide: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
	vrm.avoid_body_enabled = true
	vrm.arm_avoidance.reset()
	for _i in 24:
		vrm.step(0.016)
	var bust_l_wide_on: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_lb1)).origin
	var bust_r_wide_on: Vector3 = (skel.global_transform * skel.get_bone_global_pose(b_rb1)).origin
	var dl_wide: Vector3 = bust_l_wide_on - bust_l_wide_off
	var dr_wide: Vector3 = bust_r_wide_on - bust_r_wide_off
	ok = _check("広袖前腕前方ポーズ (pad=%.4f) で垂れ袖プロキシにより後方・内側へ避ける (el_y=%.3f, Ldz=%.4f, Ldx=%.4f, Ldy=%.4f)" % [
		measured_pad, el_l_wide.y, dl_wide.z, dl_wide.x, dl_wide.y],
		measured_pad > 0.01
		and dl_wide.is_finite() and dr_wide.is_finite()
		and dl_wide.z < -0.010 and dr_wide.z < -0.010
		and dl_wide.x < -0.003 and dr_wide.x > 0.003
		and dl_wide.y <= 0.002 and dr_wide.y <= 0.002) and ok

	# 広袖モデルでも垂れ腕 (StandIdle) へ戻して reset 後は厳密に 0.000 を維持
	vrm.avoid_body_enabled = true
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_hang,
		"leftLowerArm": Quaternion.IDENTITY,
		"rightUpperArm": q_up_r_hang,
		"rightLowerArm": Quaternion.IDENTITY,
	}
	for _i in 20:
		vrm.step(0.016)
	var wide_hang_d: float = maxf(skel.get_bone_pose_position(b_lb1).distance_to(rest_l_pos), skel.get_bone_pose_position(b_rb1).distance_to(rest_r_pos))
	ok = _check("広袖モデルの垂れ腕 (StandIdle) で Bust1 圧迫が厳密に 0.000 を維持 (d=%.6f)" % wide_hang_d, wide_hang_d < 1e-6) and ok

	# 10b) 胸骨コアへ深く差し込んだときは前方 (+Z) へクリーンに回避される
	var q_up_l_core := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.28, -0.84, 0.46).normalized()).normalized()
	var q_lo_l_core_w := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.84, 0.42, -0.34).normalized()).normalized()
	var q_lo_l_core := (q_up_l_core.inverse() * q_lo_l_core_w).normalized()
	vrm.avoid_body_enabled = false
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_core,
		"leftLowerArm": q_lo_l_core,
		"leftHand": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var core_chest: Vector3 = vrm.humanoid.get_bone_world_transform("chest").origin
	var core_l_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	vrm.avoid_body_enabled = true
	vrm.arm_avoidance.reset()
	for _i in 25:
		vrm.step(0.016)
	var core_l_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	ok = _check("胸骨コアへの深差し込みで前方 (+Z) へクリーンに回避される (off_z=%.3f -> on_z=%.3f, dx=%.4f)" % [
		core_l_off.z, core_l_on.z, core_l_on.x - core_l_off.x],
		core_l_on.is_finite() and core_l_on.z > core_chest.z + 0.08
		and (core_l_on.z - core_l_off.z) > 0.04 and absf(core_l_on.x - core_l_off.x) < 0.04) and ok

	# 10c) 胸下部コルセット肋骨 (chest_pos 付近) への差し込みも chest_core 縦カプセルで前方へ回避される
	var q_up_l_rib := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.26, -0.88, 0.39).normalized()).normalized()
	var q_lo_l_rib_w := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.96, 0.16, -0.16).normalized()).normalized()
	var q_lo_l_rib := (q_up_l_rib.inverse() * q_lo_l_rib_w).normalized()
	vrm.avoid_body_enabled = false
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_rib,
		"leftLowerArm": q_lo_l_rib,
		"leftHand": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var rib_chest: Vector3 = vrm.humanoid.get_bone_world_transform("chest").origin
	var rib_l_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	vrm.avoid_body_enabled = true
	vrm.arm_avoidance.reset()
	for _i in 25:
		vrm.step(0.016)
	var rib_l_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	ok = _check("胸下部コルセット肋骨高さへの差し込みも chest_core 縦カプセルで前方 (+Z) へ回避される (off_z=%.3f -> on_z=%.3f, dx=%.4f)" % [
		rib_l_off.z, rib_l_on.z, rib_l_on.x - rib_l_off.x],
		rib_l_on.is_finite() and rib_l_on.z > rib_chest.z + 0.08
		and (rib_l_on.z - rib_l_off.z) > 0.04 and absf(rib_l_on.x - rib_l_off.x) < 0.04) and ok

	vrm.free()
	return ok
