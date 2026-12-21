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


## 頭の中心 (頭の骨の真上、目の高さ)
func _head_center(vrm) -> Vector3:
	var head: Vector3 = vrm.humanoid.get_bone_world_transform("head").origin
	if vrm.humanoid.has_bone("leftEye"):
		head.y = vrm.humanoid.get_bone_world_transform("leftEye").origin.y
	return head


func _check(name: String, cond: bool) -> bool:
	print(("PASS " if cond else "FAIL ") + name)
	return cond


func _run_tests() -> bool:
	var ok := true
	var root_node := Node3D.new()
	get_root().add_child(root_node)

	var path := ProjectSettings.globalize_path("res://../assets/samples/AsorGekki/麻生_月季.vrm")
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
	# 頭に入り込むのは手首より先の指なので、頭の中心 (目の高さ) から指先までの距離で見る
	var head_off: Vector3 = _head_center(vrm)
	var h_dist_off: float = vrm.humanoid.get_bone_world_transform(tip_bone).origin.distance_to(head_off)

	vrm.arm_avoidance.reset()
	vrm.avoid_body_enabled = true
	for _i in 20:
		vrm.step(0.016)
	var head_on: Vector3 = _head_center(vrm)
	var h_hand_on: Vector3 = vrm.humanoid.get_bone_world_transform(tip_bone).origin
	var h_dist_on: float = h_hand_on.distance_to(head_on)
	ok = _check("頭部付近へのめり込み回避で指先が頭から押し出される (off=%.3f -> on=%.3f)" % [h_dist_off, h_dist_on], h_dist_on > h_dist_off + 0.03 and h_hand_on.is_finite()) and ok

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
		absf(hand_ff.x - head_ff.x) < absf(hand_ff_off.x - head_ff.x) + 0.03 and drift_x < 0.04 and (hand_ff.z - head_ff.z) > 0.11 and hand_ff.is_finite()) and ok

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

	# 11) SoftRoot ピボット階層と 12) 前方限定腰・前スカートガードの検証
	var soft_root_waist_ok: bool = _run_soft_root_and_front_waist_tests(root_node)
	ok = soft_root_waist_ok and ok

	# 13) SleeveBase 中間ボーン配下の sleeve_pad 計測・StandIdle 開きゼロ・下部コルセット回避の検証
	var sleeve_base_ok: bool = _run_sleeve_base_and_lower_corset_tests(root_node)
	ok = sleeve_base_ok and ok

	# 14) ソフト袖回避 (apply_soft_sleeve_yield): 広袖の体幹貫通解消・前腕クリアランス・Bust共存・StandIdleゼロ
	var soft_sleeve_ok: bool = _run_soft_sleeve_yield_tests(root_node)
	ok = soft_sleeve_ok and ok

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


func _run_soft_root_and_front_waist_tests(root_node: Node3D) -> bool:
	var ok := true

	# 11) SoftRoot ピボット階層 (js0 が前腕軸上、js1 が径方向オフセット) で _measure_sleeve_pad() > 0.02
	var runtime = VrmRuntimeScript.new()
	var gen_root := Node3D.new()
	runtime.add_child(gen_root)
	var skel := Skeleton3D.new()
	gen_root.add_child(skel)
	root_node.add_child(runtime)
	runtime.manual_step_only = true

	var add_b := func(bname: String, parent_idx: int, pos: Vector3, rot: Quaternion = Quaternion.IDENTITY) -> int:
		var bi := skel.add_bone(bname)
		if parent_idx >= 0:
			skel.set_bone_parent(bi, parent_idx)
		skel.set_bone_rest(bi, Transform3D(Basis(rot), pos))
		return bi

	var b_hips: int = add_b.call("J_Bip_C_Hips", -1, Vector3(0.0, 0.98, 0.0))
	var b_chest: int = add_b.call("J_Bip_C_Chest", b_hips, Vector3(0.0, 0.14, 0.0))
	var b_uchest: int = add_b.call("J_Bip_C_UpperChest", b_chest, Vector3(0.0, 0.12, 0.0))
	var b_head: int = add_b.call("J_Bip_C_Head", b_uchest, Vector3(0.0, 0.18, 0.0))
	var q_arm_rest := Quaternion(Vector3.FORWARD, -PI * 0.5)
	var b_lua: int = add_b.call("J_Bip_L_UpperArm", b_uchest, Vector3(0.09, 0.08, -0.02), q_arm_rest)
	var b_lla: int = add_b.call("J_Bip_L_LowerArm", b_lua, Vector3(0.0, 0.22, 0.0))
	var b_lh: int = add_b.call("J_Bip_L_Hand", b_lla, Vector3(0.0, 0.20, 0.0))
	# js0 (Bell0_0) は LowerArm 軸上 (perp_r = 0.0), js1 (Bell0_1) に回転付き径方向オフセット (-0.085 m)
	var b_bell0: int = add_b.call("J_Sec_L_Bell0_0", b_lla, Vector3(0.0, 0.03, 0.0), Quaternion(Vector3.UP, -PI * 0.5))
	var b_bell1: int = add_b.call("J_Sec_L_Bell0_1", b_bell0, Vector3(-0.085, 0.0, 0.0))
	var b_bell2: int = add_b.call("J_Sec_L_Bell0_2", b_bell1, Vector3(0.0, 0.07, 0.0))
	skel.reset_bone_poses()

	var node_map := {}
	var jnodes: Array = []
	for bi in range(skel.get_bone_count()):
		node_map[bi] = {"type": "bone", "skeleton": skel, "bone_idx": bi}
		jnodes.append({"name": skel.get_bone_name(bi), "children": []})
	var gltf_sr := {
		"nodes": jnodes,
		"extensions": {
			"VRMC_vrm": {
				"humanoid": {
					"humanBones": {
						"hips": {"node": b_hips},
						"chest": {"node": b_chest},
						"upperChest": {"node": b_uchest},
						"head": {"node": b_head},
						"leftUpperArm": {"node": b_lua},
						"leftLowerArm": {"node": b_lla},
						"leftHand": {"node": b_lh},
					}
				}
			},
			"VRMC_springBone": {
				"colliders": [],
				"colliderGroups": [],
				"springs": [
					{"name": "Sleeve_L0", "joints": [
						{"node": b_bell0, "hitRadius": 0.012, "stiffness": 1.0},
						{"node": b_bell1, "hitRadius": 0.020, "stiffness": 1.0},
						{"node": b_bell2, "hitRadius": 0.020, "stiffness": 1.0},
					]},
				],
			},
		},
	}
	var hum_sr := VrmHumanoidScript.new()
	hum_sr.setup(gen_root, gltf_sr, node_map)
	var sb_sr := VrmSpringBoneScript.new()
	sb_sr.setup(gltf_sr, node_map)
	runtime.initialize_subsystems("", "1.0", hum_sr, null, null, null, null, sb_sr, [], [])
	var soft_root_pad: float = VrmArmAvoidanceScript._measure_sleeve_pad(sb_sr, hum_sr)
	ok = _check("SoftRoot 階層 (js0軸上 -> js1径方向) で _measure_sleeve_pad() > 0.02 (pad=%.5f)" % soft_root_pad,
		soft_root_pad > 0.02 and soft_root_pad <= 0.035) and ok
	runtime.free()

	# 12) 前方限定腰・前スカートガード: StandIdle (体側下垂) で押し出し 0.000 を維持し、腰前面アプローチで前方クリアランスを確保
	var rig := _build_soft_bust_test_vrm(root_node)
	var vrm = rig["runtime"]

	# 12a) StandIdle (体側下垂) & ArmsClose (真横下垂): 押し出し厳密 0.000
	var q_hang_l := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.22, -0.975, 0.0).normalized()).normalized()
	var q_hang_r := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(-0.22, -0.975, 0.0).normalized()).normalized()
	var q_close_l := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.05, -0.998, 0.0).normalized()).normalized()
	var q_close_r := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(-0.05, -0.998, 0.0).normalized()).normalized()
	for idle_case in [["StandIdle", q_hang_l, q_hang_r], ["ArmsClose", q_close_l, q_close_r]]:
		var lbl: String = idle_case[0]
		vrm.avoid_body_enabled = false
		vrm.arm_avoidance.reset()
		vrm.vmc_bone_overrides = {
			"leftUpperArm": idle_case[1],
			"leftLowerArm": Quaternion.IDENTITY,
			"rightUpperArm": idle_case[2],
			"rightLowerArm": Quaternion.IDENTITY,
		}
		vrm.step(0.016)
		var l_el_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
		var l_wr_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
		var r_wr_off: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
		vrm.avoid_body_enabled = true
		vrm.arm_avoidance.reset()
		for _i in 20:
			vrm.step(0.016)
		var l_el_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftLowerArm").origin
		var l_wr_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
		var r_wr_on: Vector3 = vrm.humanoid.get_bone_world_transform("rightHand").origin
		var max_d: float = maxf(l_el_on.distance_to(l_el_off), maxf(l_wr_on.distance_to(l_wr_off), r_wr_on.distance_to(r_wr_off)))
		ok = _check("前方腰ガード: %s (体側下垂) で押し出し 0.000 を維持 (max_d=%.6f)" % [lbl, max_d], max_d < 1e-5) and ok

	# 12b) _resolve_obstacles 単体: 腰中心より後方・真横の点では 0.000、腰前面の点では +Z 前方へ逃がす
	var waist_obs: Array = [{
		"type": "capsule",
		"p0": Vector3(0.0, 0.85, 0.045),
		"p1": Vector3(0.0, 0.93, 0.045),
		"r": 0.11,
		"kind": "torso",
		"front_only": true,
		"front_ref": Vector3(0.0, 0.90, 0.0),
		"front_lat_max": 0.077,
	}]
	var fwd_dir := Vector3(0.0, 0.0, 1.0)
	var left_dir := Vector3(1.0, 0.0, 0.0)
	var push_side: Vector3 = VrmArmAvoidanceScript._resolve_obstacles(Vector3(0.11, 0.90, 0.005), 0.03, waist_obs, fwd_dir, left_dir, 1.0)
	var push_side_lat: Vector3 = VrmArmAvoidanceScript._resolve_obstacles(Vector3(0.11, 0.90, 0.020), 0.03, waist_obs, fwd_dir, left_dir, 1.0)
	var push_back: Vector3 = VrmArmAvoidanceScript._resolve_obstacles(Vector3(0.03, 0.90, -0.02), 0.03, waist_obs, fwd_dir, left_dir, 1.0)
	var push_front_deep: Vector3 = VrmArmAvoidanceScript._resolve_obstacles(Vector3(0.02, 0.90, 0.025), 0.03, waist_obs, fwd_dir, left_dir, 1.0)
	var push_front: Vector3 = VrmArmAvoidanceScript._resolve_obstacles(Vector3(0.03, 0.90, 0.09), 0.03, waist_obs, fwd_dir, left_dir, 1.0)
	ok = _check("前方腰ガード: 後方・真横は押し出しゼロ (side=%.6f, side_lat=%.6f, back=%.6f) かつ前方 (+Z) 侵入で前方クリアランス確保 (deep_z=%.4f, front_z=%.4f)" % [
		push_side.length(), push_side_lat.length(), push_back.length(), push_front_deep.z, push_front.z],
		push_side.length() < 1e-6 and push_side_lat.length() < 1e-6 and push_back.length() < 1e-6
		and push_front_deep.z > 0.12 and push_front.z > 0.05) and ok

	# 12c) 腰前面アプローチ (下腹〜前スカート帯) で手首・指先が前方 (+Z) へ押し出される
	var q_up_fw := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.0, -0.88, 0.47).normalized()).normalized()
	var q_lo_fw_w := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.42, -0.89, -0.18).normalized()).normalized()
	var q_lo_fw := (q_up_fw.inverse() * q_lo_fw_w).normalized()
	vrm.avoid_body_enabled = false
	vrm.arm_avoidance.reset()
	vrm.vmc_bone_overrides = {
		"leftUpperArm": q_up_fw,
		"leftLowerArm": q_lo_fw,
		"leftHand": Quaternion.IDENTITY,
	}
	vrm.step(0.016)
	var fw_hips: Vector3 = vrm.humanoid.get_bone_world_transform("hips").origin
	var fw_wr_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var fw_tip_off: Vector3 = vrm.humanoid.get_bone_world_transform("leftMiddleDistal").origin
	vrm.avoid_body_enabled = true
	vrm.arm_avoidance.reset()
	for _i in 24:
		vrm.step(0.016)
	var fw_wr_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftHand").origin
	var fw_tip_on: Vector3 = vrm.humanoid.get_bone_world_transform("leftMiddleDistal").origin
	ok = _check("腰前面アプローチで手首・指先が前方 (+Z) へクリアランス確保される (wr_z: %.3f -> %.3f, tip_z: %.3f -> %.3f, dx=%.4f)" % [
		fw_wr_off.z, fw_wr_on.z, fw_tip_off.z, fw_tip_on.z, fw_wr_on.x - fw_wr_off.x],
		fw_wr_on.is_finite() and fw_tip_on.is_finite()
		and fw_wr_on.z > fw_hips.z + 0.13 and (fw_wr_on.z - fw_wr_off.z) > 0.06
		and (fw_tip_on.z - fw_tip_off.z) > 0.06 and absf(fw_wr_on.x - fw_wr_off.x) < 0.04) and ok

	vrm.free()
	return ok


func _run_sleeve_base_and_lower_corset_tests(root_node: Node3D) -> bool:
	var ok := true

	# 13a) J_Sec_L/R_SleeveBase (UpperArm 直下・前腕と同軸 rest) 配下の広袖で _measure_sleeve_pad() > 0.02
	var runtime = VrmRuntimeScript.new()
	var gen_root := Node3D.new()
	runtime.add_child(gen_root)
	var skel := Skeleton3D.new()
	gen_root.add_child(skel)
	root_node.add_child(runtime)
	runtime.manual_step_only = true

	var add_b := func(bname: String, parent_idx: int, pos: Vector3, rot: Quaternion = Quaternion.IDENTITY) -> int:
		var bi := skel.add_bone(bname)
		if parent_idx >= 0:
			skel.set_bone_parent(bi, parent_idx)
		skel.set_bone_rest(bi, Transform3D(Basis(rot), pos))
		return bi

	var b_hips: int = add_b.call("J_Bip_C_Hips", -1, Vector3(0.0, 1.00, 0.0))
	var b_spine: int = add_b.call("J_Bip_C_Spine", b_hips, Vector3(0.0, 0.05, 0.01))
	var b_chest: int = add_b.call("J_Bip_C_Chest", b_spine, Vector3(0.0, 0.09, 0.0))
	var b_uchest: int = add_b.call("J_Bip_C_UpperChest", b_chest, Vector3(0.0, 0.10, -0.01))
	var b_head: int = add_b.call("J_Bip_C_Head", b_uchest, Vector3(0.0, 0.19, -0.03))

	var q_arm_l := Quaternion(Vector3.BACK, -PI * 0.5)
	var b_lua: int = add_b.call("J_Bip_L_UpperArm", b_uchest, Vector3(0.10, 0.09, -0.02), q_arm_l)
	var b_lla: int = add_b.call("J_Bip_L_LowerArm", b_lua, Vector3(0.0, 0.225, 0.0))
	var b_lh: int = add_b.call("J_Bip_L_Hand", b_lla, Vector3(0.0, 0.204, 0.0))
	var b_lmp: int = add_b.call("J_Bip_L_MiddleProx", b_lh, Vector3(0.0, 0.06, 0.0))
	var b_lmd: int = add_b.call("J_Bip_L_MiddleDist", b_lmp, Vector3(0.0, 0.05, 0.0))
	var b_lsb: int = add_b.call("J_Sec_L_SleeveBase", b_lua, Vector3(0.0, 0.225, 0.0))
	var b_lbell1: int = add_b.call("J_Sec_L_Bell6_1", b_lsb, Vector3(0.085, 0.026, 0.0))
	var b_lbell2: int = add_b.call("J_Sec_L_Bell6_2", b_lbell1, Vector3(0.0, 0.07, 0.0))

	var q_arm_r := Quaternion(Vector3.BACK, PI * 0.5)
	var b_rua: int = add_b.call("J_Bip_R_UpperArm", b_uchest, Vector3(-0.10, 0.09, -0.02), q_arm_r)
	var b_rla: int = add_b.call("J_Bip_R_LowerArm", b_rua, Vector3(0.0, 0.225, 0.0))
	var b_rh: int = add_b.call("J_Bip_R_Hand", b_rla, Vector3(0.0, 0.204, 0.0))
	var b_rmp: int = add_b.call("J_Bip_R_MiddleProx", b_rh, Vector3(0.0, 0.06, 0.0))
	var b_rmd: int = add_b.call("J_Bip_R_MiddleDist", b_rmp, Vector3(0.0, 0.05, 0.0))
	var b_rsb: int = add_b.call("J_Sec_R_SleeveBase", b_rua, Vector3(0.0, 0.225, 0.0))
	var b_rbell1: int = add_b.call("J_Sec_R_Bell6_1", b_rsb, Vector3(-0.085, 0.026, 0.0))
	var b_rbell2: int = add_b.call("J_Sec_R_Bell6_2", b_rbell1, Vector3(0.0, 0.07, 0.0))

	var q_bust_fwd := Quaternion(Vector3.RIGHT, PI * 0.5)
	var b_lb1: int = add_b.call("J_Sec_L_Bust1", b_uchest, Vector3(0.055, -0.02, 0.063), q_bust_fwd)
	var b_lb2: int = add_b.call("J_Sec_L_Bust2", b_lb1, Vector3(0.0, 0.04, 0.0))
	var b_rb1: int = add_b.call("J_Sec_R_Bust1", b_uchest, Vector3(-0.055, -0.02, 0.063), q_bust_fwd)
	var b_rb2: int = add_b.call("J_Sec_R_Bust2", b_rb1, Vector3(0.0, 0.04, 0.0))
	skel.reset_bone_poses()

	var node_map := {}
	var jnodes: Array = []
	for bi in range(skel.get_bone_count()):
		node_map[bi] = {"type": "bone", "skeleton": skel, "bone_idx": bi}
		jnodes.append({"name": skel.get_bone_name(bi), "children": []})
	jnodes[b_lsb]["extensions"] = {
		"VRMC_node_constraint": {
			"constraint": {"aim": {"source": b_lh, "aimAxis": "PositiveY", "weight": 1.0}}
		}
	}
	jnodes[b_rsb]["extensions"] = {
		"VRMC_node_constraint": {
			"constraint": {"aim": {"source": b_rh, "aimAxis": "PositiveY", "weight": 1.0}}
		}
	}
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
				"colliders": [],
				"colliderGroups": [],
				"springs": [
					{"name": "Bust_L", "joints": [{"node": b_lb1, "hitRadius": 0.024, "stiffness": 1.0}, {"node": b_lb2, "hitRadius": 0.0}]},
					{"name": "Bust_R", "joints": [{"node": b_rb1, "hitRadius": 0.024, "stiffness": 1.0}, {"node": b_rb2, "hitRadius": 0.0}]},
					{"name": "Sleeve_L6", "joints": [{"node": b_lbell1, "hitRadius": 0.02, "stiffness": 1.0}, {"node": b_lbell2, "hitRadius": 0.0}]},
					{"name": "Sleeve_R6", "joints": [{"node": b_rbell1, "hitRadius": 0.02, "stiffness": 1.0}, {"node": b_rbell2, "hitRadius": 0.0}]},
				],
			},
		},
	}
	var hum := VrmHumanoidScript.new()
	hum.setup(gen_root, gltf, node_map)
	var sb := VrmSpringBoneScript.new()
	sb.setup(gltf, node_map)
	var constraints := VrmRuntimeScript.VrmConstraintsScript.new()
	constraints.setup(gltf, node_map)
	runtime.initialize_subsystems("", "1.0", hum, null, null, null, constraints, sb, [], [])

	var sb_pad: float = VrmArmAvoidanceScript._measure_sleeve_pad(sb, hum)
	ok = _check("SleeveBase 中間ボーン配下でも _measure_sleeve_pad() > 0.02 (pad=%.5f)" % sb_pad,
		sb_pad > 0.02 and sb_pad <= 0.035) and ok

	# 13a-2) 最大 3 ホップ走査境界 (3ホップは計測、4ホップは無視) & 前腕折れ曲がり時の誤計測防止
	var skel_hop := Skeleton3D.new()
	root_node.add_child(skel_hop)
	var add_bh := func(bname: String, parent_idx: int, pos: Vector3, rot: Quaternion = Quaternion.IDENTITY) -> int:
		var bi := skel_hop.add_bone(bname)
		if parent_idx >= 0:
			skel_hop.set_bone_parent(bi, parent_idx)
		skel_hop.set_bone_rest(bi, Transform3D(Basis(rot), pos))
		return bi
	var h_ua: int = add_bh.call("L_UA", -1, Vector3(0.1, 1.3, 0.0), Quaternion(Vector3.BACK, -PI * 0.5))
	var q_elbow_bend := Quaternion(Vector3.RIGHT, deg_to_rad(30.0))
	var h_la: int = add_bh.call("L_LA", h_ua, Vector3(0.0, 0.22, 0.0), q_elbow_bend)
	var h_hd: int = add_bh.call("L_H", h_la, Vector3(0.0, 0.20, 0.0))
	var h_s1: int = add_bh.call("H1", h_ua, Vector3(0.0, 0.22, 0.0), q_elbow_bend)
	var h_s2: int = add_bh.call("H2", h_s1, Vector3(0.0, 0.02, 0.0))
	var h_s3: int = add_bh.call("H3", h_s2, Vector3(0.0, 0.02, 0.0))
	var h_s4: int = add_bh.call("H4", h_s3, Vector3(0.0, 0.02, 0.0))
	var h_b3_1: int = add_bh.call("Bell3_1", h_s3, Vector3(0.085, 0.01, 0.0))
	var h_b3_2: int = add_bh.call("Bell3_2", h_b3_1, Vector3(0.0, 0.06, 0.0))
	var h_b4_1: int = add_bh.call("Bell4_1", h_s4, Vector3(0.085, 0.01, 0.0))
	var h_b4_2: int = add_bh.call("Bell4_2", h_b4_1, Vector3(0.0, 0.06, 0.0))
	var h_tight1: int = add_bh.call("Tight_1", h_s1, Vector3(0.01, 0.14, 0.0))
	var h_tight2: int = add_bh.call("Tight_2", h_tight1, Vector3(0.0, 0.06, 0.0))
	skel_hop.reset_bone_poses()

	var nm_h := {}
	var jn_h: Array = []
	for bi in range(skel_hop.get_bone_count()):
		nm_h[bi] = {"type": "bone", "skeleton": skel_hop, "bone_idx": bi}
		jn_h.append({"name": skel_hop.get_bone_name(bi), "children": []})
	var make_hop_sb := func(springs_arr: Array) -> float:
		var g_h := {
			"nodes": jn_h,
			"extensions": {
				"VRMC_vrm": {"humanoid": {"humanBones": {
					"leftUpperArm": {"node": h_ua},
					"leftLowerArm": {"node": h_la},
					"leftHand": {"node": h_hd},
				}}},
				"VRMC_springBone": {"colliders": [], "colliderGroups": [], "springs": springs_arr},
			},
		}
		var hum_h := VrmHumanoidScript.new()
		hum_h.setup(skel_hop, g_h, nm_h)
		var sb_h := VrmSpringBoneScript.new()
		sb_h.setup(g_h, nm_h)
		return VrmArmAvoidanceScript._measure_sleeve_pad(sb_h, hum_h)

	var pad_3hop: float = make_hop_sb.call([{"name": "S3", "joints": [{"node": h_b3_1}, {"node": h_b3_2}]}])
	var pad_4hop: float = make_hop_sb.call([{"name": "S4", "joints": [{"node": h_b4_1}, {"node": h_b4_2}]}])
	var pad_tight: float = make_hop_sb.call([{"name": "Tight", "joints": [{"node": h_tight1}, {"node": h_tight2}]}])
	ok = _check("親ボーン走査 3ホップ対応・4ホップ打切り・肘屈曲rest細袖誤検出なし (3hop=%.5f, 4hop=%.5f, tight=%.5f)" % [
		pad_3hop, pad_4hop, pad_tight],
		pad_3hop > 0.02 and pad_4hop < 1e-6 and pad_tight < 1e-6) and ok
	skel_hop.free()

	# 13b) SleeveBase モデル + chest_core 延長でも StandIdle で腕開きゼロ & Bust1 圧迫ゼロを維持
	var q_hang_l := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.22, -0.975, 0.0).normalized()).normalized()
	var q_hang_r := Quaternion(Vector3(-1.0, 0.0, 0.0), Vector3(-0.22, -0.975, 0.0).normalized()).normalized()
	var rest_lb1: Vector3 = skel.get_bone_rest(b_lb1).origin
	var rest_rb1: Vector3 = skel.get_bone_rest(b_rb1).origin
	runtime.avoid_body_enabled = false
	runtime.arm_avoidance.reset()
	runtime.vmc_bone_overrides = {
		"leftUpperArm": q_hang_l,
		"leftLowerArm": Quaternion.IDENTITY,
		"rightUpperArm": q_hang_r,
		"rightLowerArm": Quaternion.IDENTITY,
	}
	runtime.step(0.016)
	var idle_el_off: Vector3 = hum.get_bone_world_transform("leftLowerArm").origin
	var idle_wr_off: Vector3 = hum.get_bone_world_transform("leftHand").origin
	var idle_r_wr_off: Vector3 = hum.get_bone_world_transform("rightHand").origin
	runtime.avoid_body_enabled = true
	runtime.arm_avoidance.reset()
	for _i in 20:
		runtime.step(0.016)
	var idle_el_on: Vector3 = hum.get_bone_world_transform("leftLowerArm").origin
	var idle_wr_on: Vector3 = hum.get_bone_world_transform("leftHand").origin
	var idle_r_wr_on: Vector3 = hum.get_bone_world_transform("rightHand").origin
	var idle_max_d: float = maxf(idle_el_on.distance_to(idle_el_off), maxf(idle_wr_on.distance_to(idle_wr_off), idle_r_wr_on.distance_to(idle_r_wr_off)))
	var idle_bust_d: float = maxf(skel.get_bone_pose_position(b_lb1).distance_to(rest_lb1), skel.get_bone_pose_position(b_rb1).distance_to(rest_rb1))
	ok = _check("SleeveBase + chest_core 延長でも StandIdle で腕開きゼロ & Bust1 圧迫ゼロを維持 (arm_d=%.6f, bust_d=%.6f)" % [idle_max_d, idle_bust_d],
		idle_max_d < 1e-5 and idle_bust_d < 1e-6) and ok

	# 13c) 下部コルセット高さ (chest_pos.lerp(hips_pos, 0.25) 付近) へ胸前寄せ + 手首ひねり (±130°) でも前方へ回避される
	var q_up_l_cor := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(0.20, -0.91, 0.36).normalized()).normalized()
	var q_lo_l_cor_w := Quaternion(Vector3(1.0, 0.0, 0.0), Vector3(-0.92, -0.24, -0.31).normalized()).normalized()
	var q_lo_l_cor := (q_up_l_cor.inverse() * q_lo_l_cor_w).normalized()
	var q_tw_l := Quaternion(Vector3.UP, deg_to_rad(130.0)).normalized()
	runtime.avoid_body_enabled = false
	runtime.arm_avoidance.reset()
	runtime.vmc_bone_overrides = {
		"leftUpperArm": q_up_l_cor,
		"leftLowerArm": q_lo_l_cor,
		"leftHand": q_tw_l,
	}
	runtime.step(0.016)
	var corset_ref: Vector3 = hum.get_bone_world_transform("chest").origin.lerp(hum.get_bone_world_transform("hips").origin, 0.25)
	var cor_wr_off: Vector3 = hum.get_bone_world_transform("leftHand").origin
	runtime.avoid_body_enabled = true
	runtime.arm_avoidance.reset()
	for _i in 24:
		runtime.step(0.016)
	var cor_wr_on: Vector3 = hum.get_bone_world_transform("leftHand").origin
	var l_sb_xf: Transform3D = skel.global_transform * skel.get_bone_global_pose(b_lsb)
	var l_h_xf: Transform3D = skel.global_transform * skel.get_bone_global_pose(b_lh)
	var aim_dot: float = l_sb_xf.basis.y.normalized().dot((l_h_xf.origin - l_sb_xf.origin).normalized())
	ok = _check("下部コルセット高さへの胸前寄せ+手首ひねり130°でも前方 (+Z) 回避 & SleeveBase aim追従 (corset_y=%.3f, wr_y=%.3f, off_z=%.3f -> on_z=%.3f, aim_dot=%.5f)" % [
		corset_ref.y, cor_wr_off.y, cor_wr_off.z, cor_wr_on.z, aim_dot],
		cor_wr_on.is_finite() and cor_wr_on.z > corset_ref.z + 0.09
		and (cor_wr_on.z - cor_wr_off.z) > 0.04 and absf(cor_wr_on.x - cor_wr_off.x) < 0.05
		and aim_dot > 0.999) and ok

	runtime.free()
	return ok


func _measure_sleeve_yield_metrics(vrm, side: String) -> Dictionary:
	var skel: Skeleton3D = vrm.humanoid.skeleton
	var frame: Dictionary = VrmArmAvoidanceScript._compute_torso_frame(vrm, vrm.humanoid, vrm.last_composed_bones)
	var root_inv: Transform3D = frame["root_inv"]
	var spine_pos: Vector3 = VrmArmAvoidanceScript._bone_local(vrm.humanoid, root_inv, "spine") if vrm.humanoid.has_bone("spine") else frame["hips_pos"].lerp(frame["chest_pos"], 0.5)
	var caps: Array = VrmArmAvoidanceScript._build_sleeve_torso_caps(
		frame["hips_pos"], spine_pos, frame["chest_pos"], frame["up_chest_pos"],
		frame["body_w"], frame["torso_fwd"], frame["torso_left"], frame["torso_up"]
	)
	var skel_to_rt: Transform3D = root_inv * VrmArmAvoidanceScript._safe_skel_world(skel)
	var el_p: Vector3 = VrmArmAvoidanceScript._bone_local(vrm.humanoid, root_inv, side + "LowerArm")
	var wr_p: Vector3 = VrmArmAvoidanceScript._bone_local(vrm.humanoid, root_inv, side + "Hand")
	var fa_vec: Vector3 = wr_p - el_p
	var fa_dir: Vector3 = fa_vec.normalized() if fa_vec.length() > 1e-4 else frame["torso_fwd"]
	var tip_p: Vector3 = wr_p + fa_dir * 0.08

	var max_pen := -999.0
	var min_arm := 999.0
	var max_off := 0.0
	var min_aim_dot := 1.0
	var finite_ok := true
	var checked_bones := 0

	for sc in vrm.spring_bone.springs:
		if sc == null or str(sc.owner_side) != side or sc.joints.is_empty():
			continue
		var chain_pts: Array[Vector3] = []
		var chain_rots: Array[Quaternion] = []
		var chain_hrs: Array[float] = []
		for ji in range(sc.joints.size()):
			var js = sc.joints[ji]
			var bi: int = int(js.node_ref.get("bone_idx", -1))
			if bi < 0:
				continue
			var xf: Transform3D = skel_to_rt * skel.get_bone_global_pose(bi)
			chain_pts.append(xf.origin)
			chain_rots.append(xf.basis.orthonormalized().get_rotation_quaternion())
			chain_hrs.append(maxf(float(js.hit_radius), 0.015))
			var off_v: Vector3 = vrm.arm_avoidance._sleeve_offsets.get(bi, Vector3.ZERO)
			max_off = maxf(max_off, off_v.length())
			if ji == sc.joints.size() - 1:
				var ch: PackedInt32Array = skel.get_bone_children(bi)
				if ch.size() == 1 and skel.get_bone_children(int(ch[0])).is_empty():
					var leaf_i: int = int(ch[0])
					var xfe: Transform3D = skel_to_rt * skel.get_bone_global_pose(leaf_i)
					chain_pts.append(xfe.origin)
					chain_rots.append(xfe.basis.orthonormalized().get_rotation_quaternion())
					chain_hrs.append(0.015)
					var off_e: Vector3 = vrm.arm_avoidance._sleeve_offsets.get(leaf_i, Vector3.ZERO)
					max_off = maxf(max_off, off_e.length())

		for k in range(chain_pts.size()):
			var p: Vector3 = chain_pts[k]
			if not p.is_finite():
				finite_ok = false
				continue
			checked_bones += 1
			var arm_d: float = p.distance_to(VrmArmAvoidanceScript._closest_pt_seg(p, el_p, tip_p))
			min_arm = minf(min_arm, arm_d)
			var hr: float = chain_hrs[k]
			for cap in caps:
				var c: Vector3 = VrmArmAvoidanceScript._closest_pt_seg(p, cap["p0"], cap["p1"])
				max_pen = maxf(max_pen, (float(cap["r"]) + hr) - p.distance_to(c))
			if k + 1 < chain_pts.size():
				var seg: Vector3 = chain_pts[k + 1] - p
				if seg.length_squared() > 1e-8:
					var y_ax: Vector3 = (chain_rots[k] * Vector3.UP).normalized()
					min_aim_dot = minf(min_aim_dot, y_ax.dot(seg.normalized()))

	return {
		"max_pen": max_pen,
		"min_arm": min_arm,
		"max_off": max_off,
		"min_aim_dot": min_aim_dot,
		"finite_ok": finite_ok,
		"checked_bones": checked_bones,
	}


func _run_soft_sleeve_yield_tests(root_node: Node3D) -> bool:
	var ok := true

	# 14a) 合成広袖モデル: 胸前ひねり姿勢での袖圧縮・体幹貫通解消・前腕距離 >= 0.034m・減衰・reset
	var runtime = VrmRuntimeScript.new()
	var gen_root := Node3D.new()
	runtime.add_child(gen_root)
	var skel := Skeleton3D.new()
	gen_root.add_child(skel)
	root_node.add_child(runtime)
	runtime.manual_step_only = true

	var add_b := func(bname: String, parent_idx: int, pos: Vector3, rot: Quaternion = Quaternion.IDENTITY) -> int:
		var bi := skel.add_bone(bname)
		if parent_idx >= 0:
			skel.set_bone_parent(bi, parent_idx)
		skel.set_bone_rest(bi, Transform3D(Basis(rot), pos))
		return bi

	var b_hips: int = add_b.call("J_Bip_C_Hips", -1, Vector3(0.0, 0.999, 0.004))
	var b_spine: int = add_b.call("J_Bip_C_Spine", b_hips, Vector3(0.0, 0.047, 0.006))
	var b_chest: int = add_b.call("J_Bip_C_Chest", b_spine, Vector3(0.0, 0.092, -0.014))
	var b_uchest: int = add_b.call("J_Bip_C_UpperChest", b_chest, Vector3(0.0, 0.104, -0.001))
	var b_head: int = add_b.call("J_Bip_C_Head", b_uchest, Vector3(0.0, 0.199, -0.025))
	var q_arm_l := Quaternion(Vector3.BACK, -PI * 0.5)
	var b_lua: int = add_b.call("J_Bip_L_UpperArm", b_uchest, Vector3(0.079, 0.098, -0.030), q_arm_l)
	var b_lla: int = add_b.call("J_Bip_L_LowerArm", b_lua, Vector3(0.0, 0.225, 0.0))
	var b_lh: int = add_b.call("J_Bip_L_Hand", b_lla, Vector3(0.0, 0.204, 0.0))
	var b_lsb: int = add_b.call("J_Sec_L_SleeveBase", b_lua, Vector3(0.0, 0.225, 0.0))
	var b_lb6_1: int = add_b.call("J_Sec_L_Bell6_1", b_lsb, Vector3(0.085, 0.026, 0.0))
	var b_lb6_2: int = add_b.call("J_Sec_L_Bell6_2", b_lb6_1, Vector3(0.0, 0.070, 0.0))
	var b_lb6_3: int = add_b.call("J_Sec_L_Bell6_3", b_lb6_2, Vector3(0.0, 0.070, 0.0))
	var b_lb6_e: int = add_b.call("J_Sec_L_Bell6_end", b_lb6_3, Vector3(0.0, 0.070, 0.0))
	var q_arm_r := Quaternion(Vector3.BACK, PI * 0.5)
	var b_rua: int = add_b.call("J_Bip_R_UpperArm", b_uchest, Vector3(-0.079, 0.098, -0.030), q_arm_r)
	var b_rla: int = add_b.call("J_Bip_R_LowerArm", b_rua, Vector3(0.0, 0.225, 0.0))
	var b_rh: int = add_b.call("J_Bip_R_Hand", b_rla, Vector3(0.0, 0.204, 0.0))
	skel.reset_bone_poses()

	var nm := {}
	var jn: Array = []
	for bi in range(skel.get_bone_count()):
		nm[bi] = {"type": "bone", "skeleton": skel, "bone_idx": bi}
		jn.append({"name": skel.get_bone_name(bi), "children": []})
	jn[b_lsb]["extensions"] = {
		"VRMC_node_constraint": {"constraint": {"aim": {"source": b_lh, "aimAxis": "PositiveY", "weight": 1.0}}}
	}
	var gltf_syn := {
		"nodes": jn,
		"extensions": {
			"VRMC_vrm": {
				"humanoid": {
					"humanBones": {
						"hips": {"node": b_hips},
						"spine": {"node": b_spine},
						"chest": {"node": b_chest},
						"upperChest": {"node": b_uchest},
						"head": {"node": b_head},
						"leftUpperArm": {"node": b_lua},
						"leftLowerArm": {"node": b_lla},
						"leftHand": {"node": b_lh},
						"rightUpperArm": {"node": b_rua},
						"rightLowerArm": {"node": b_rla},
						"rightHand": {"node": b_rh},
					}
				}
			},
			"VRMC_springBone": {
				"colliders": [],
				"colliderGroups": [],
				"springs": [
					{"name": "Sleeve_L6", "joints": [
						{"node": b_lb6_1, "hitRadius": 0.02, "stiffness": 2.0},
						{"node": b_lb6_2, "hitRadius": 0.02, "stiffness": 2.0},
						{"node": b_lb6_3, "hitRadius": 0.02, "stiffness": 2.0},
						{"node": b_lb6_e, "hitRadius": 0.0},
					]},
				],
			},
		},
	}
	var hum := VrmHumanoidScript.new()
	hum.setup(gen_root, gltf_syn, nm)
	var sb := VrmSpringBoneScript.new()
	sb.setup(gltf_syn, nm)
	var cons := VrmRuntimeScript.VrmConstraintsScript.new()
	cons.setup(gltf_syn, nm)
	runtime.initialize_subsystems("", "1.0", hum, null, null, null, cons, sb, [], [])

	var q_up_sol := Quaternion(0.0, -0.1054, -0.6601, 0.7437).normalized()
	var q_lo_sol := Quaternion(0.0, -0.7693, -0.1010, 0.6309).normalized()
	var q_lo_tw := (q_lo_sol * Quaternion(Vector3.RIGHT, deg_to_rad(63.0))).normalized()
	var q_hd_tw := Quaternion(Vector3.RIGHT, deg_to_rad(27.0)).normalized()

	runtime.avoid_body_enabled = false
	runtime.vmc_bone_overrides = {
		"leftUpperArm": q_up_sol,
		"leftLowerArm": q_lo_tw,
		"leftHand": q_hd_tw,
	}
	runtime.step(0.016)
	var syn_off: Dictionary = _measure_sleeve_yield_metrics(runtime, "left")

	runtime.avoid_body_enabled = true
	runtime.arm_avoidance.reset()
	runtime.spring_bone.reset_state()
	for _i in 35:
		runtime.step(0.016)
	var syn_on: Dictionary = _measure_sleeve_yield_metrics(runtime, "left")
	ok = _check("合成広袖モデル: apply_soft_sleeve_yield で体幹貫通が解消され前腕距離 >= 0.034m を保つ (pen: %.4f -> %.4f, min_arm=%.4f, aim=%.5f)" % [
		float(syn_off["max_pen"]), float(syn_on["max_pen"]), float(syn_on["min_arm"]), float(syn_on["min_aim_dot"])],
		bool(syn_on["finite_ok"]) and int(syn_on["checked_bones"]) == 4
		and float(syn_off["max_pen"]) > 0.05
		and float(syn_on["max_pen"]) <= 0.002
		and float(syn_on["min_arm"]) >= 0.034
		and float(syn_on["min_aim_dot"]) > 0.999) and ok

	runtime.avoid_body_enabled = false
	for _i in 60:
		runtime.step(0.016)
	var syn_decay: Dictionary = _measure_sleeve_yield_metrics(runtime, "left")
	ok = _check("合成広袖モデル: 無効化で _sleeve_offsets が 0 へ減衰する (max_off=%.5f)" % float(syn_decay["max_off"]),
		float(syn_decay["max_off"]) < 1e-3 and runtime.arm_avoidance._sleeve_offsets.is_empty()) and ok
	runtime.free()

	# 14b) 実モデル 常葉 紗奇.vrm (v27_final) での検証 (ローカル環境にファイルが存在する場合)
	var tokiwa_path := "d:/GoogleDrive/Documents/svgCollections/自分の写真やマーク/自画像/vroid/TokiwaSaki/Argon/常葉 紗奇.vrm"
	if FileAccess.file_exists(tokiwa_path):
		var tres: Dictionary = VrmLoaderScript.load_vrm(tokiwa_path)
		if not _check("常葉 紗奇.vrm (v27_final) を読み込める", bool(tres.get("ok", false))):
			return false
		var tvrm = tres["runtime"]
		root_node.add_child(tvrm)
		tvrm.manual_step_only = true
		var tskel: Skeleton3D = tvrm.humanoid.skeleton

		# solver.py 相当の胸前ひねり腕ポーズ (肘 [102, 1117, 3] mm 付近 + 左手胸前 +90° ひねり)
		tvrm.avoid_body_enabled = false
		tvrm.vmc_bone_overrides = {
			"leftUpperArm": q_up_sol,
			"leftLowerArm": q_lo_tw,
			"leftHand": q_hd_tw,
		}
		tvrm.step(0.016)
		var el_off_mm: Vector3 = tvrm.humanoid.get_bone_world_transform("leftLowerArm").origin * 1000.0
		var real_off: Dictionary = _measure_sleeve_yield_metrics(tvrm, "left")

		tvrm.avoid_body_enabled = true
		tvrm.arm_avoidance.reset()
		tvrm.spring_bone.reset_state()
		tvrm.step(0.016)
		tvrm.spring_bone.reset_state()
		for _i in 35:
			tvrm.step(0.016)
		var real_on: Dictionary = _measure_sleeve_yield_metrics(tvrm, "left")
		var b_lb1: int = tskel.find_bone("J_Sec_L_Bust1")
		var bust_delta: Vector3 = (tskel.get_bone_pose_position(b_lb1) - tskel.get_bone_rest(b_lb1).origin) if b_lb1 >= 0 else Vector3.ZERO

		ok = _check("実モデル (v27_final) 胸前ひねりポーズ (El=%s mm) で体幹貫通解消・全 Sleeve_* 前腕距離 >= 0.034m・Bust共存 (pen: %.4f -> %.4f, min_arm=%.4f, bust_z=%.4f, bones=%d)" % [
			str(el_off_mm.round()), float(real_off["max_pen"]), float(real_on["max_pen"]), float(real_on["min_arm"]), bust_delta.z, int(real_on["checked_bones"])],
			el_off_mm.distance_to(Vector3(102.0, 1117.0, 3.0)) < 10.0
			and bool(real_on["finite_ok"]) and int(real_on["checked_bones"]) >= 20
			and float(real_off["max_pen"]) > 0.05
			and float(real_on["max_pen"]) <= 0.002
			and float(real_on["min_arm"]) >= 0.034
			and float(real_on["min_aim_dot"]) > 0.999
			and bust_delta.z < -0.005) and ok

		# 無効化で減衰、reset() で即座にクリア
		tvrm.avoid_body_enabled = false
		for _i in 60:
			tvrm.step(0.016)
		var real_decay: Dictionary = _measure_sleeve_yield_metrics(tvrm, "left")

		tvrm.avoid_body_enabled = true
		tvrm.arm_avoidance.reset()
		for _i in 25:
			tvrm.step(0.016)
		var active_off: float = _measure_sleeve_yield_metrics(tvrm, "left")["max_off"]
		tvrm.arm_avoidance.reset()
		tvrm.avoid_body_enabled = false
		tvrm.step(0.016)
		var reset_off: float = _measure_sleeve_yield_metrics(tvrm, "left")["max_off"]
		ok = _check("実モデル: avoid_body_enabled=false で0へ減衰し reset() で即座にクリアされる (decay=%.5f, active=%.4f, reset=%.6f)" % [
			float(real_decay["max_off"]), active_off, reset_off],
			float(real_decay["max_off"]) < 1e-3 and active_off > 0.05 and reset_off < 1e-6
			and tvrm.arm_avoidance._sleeve_offsets.is_empty()) and ok

		# StandIdle (非トラッキング待機 & Aポーズ/55°下垂) で変位 0.000 を維持
		tvrm.avoid_body_enabled = true
		tvrm.vmc_bone_overrides.clear()
		tvrm.spring_bone.enabled = false
		tvrm.step(0.016)
		tvrm.spring_bone.enabled = true
		tvrm.spring_bone.reset_state()
		tvrm.arm_avoidance.reset()
		for _i in 20:
			tvrm.step(0.016)
		var idle_empty_off: float = _measure_sleeve_yield_metrics(tvrm, "left")["max_off"]

		tvrm.vmc_bone_overrides = {
			"leftUpperArm": Quaternion(Vector3.BACK, -deg_to_rad(55.0)),
			"rightUpperArm": Quaternion(Vector3.BACK, deg_to_rad(55.0)),
		}
		tvrm.spring_bone.enabled = false
		tvrm.step(0.016)
		tvrm.spring_bone.enabled = true
		tvrm.spring_bone.reset_state()
		tvrm.arm_avoidance.reset()
		for _i in 20:
			tvrm.step(0.016)
		var idle_low_l: float = _measure_sleeve_yield_metrics(tvrm, "left")["max_off"]
		var idle_low_r: float = _measure_sleeve_yield_metrics(tvrm, "right")["max_off"]
		ok = _check("実モデル: StandIdle / 腕下げ (-55°) で袖変位が 0.000 を維持 (empty=%.6f, L=%.6f, R=%.6f)" % [
			idle_empty_off, idle_low_l, idle_low_r],
			idle_empty_off < 1e-6 and idle_low_l < 1e-6 and idle_low_r < 1e-6
			and tvrm.arm_avoidance._sleeve_offsets.is_empty()) and ok

		tvrm.free()

	return ok
