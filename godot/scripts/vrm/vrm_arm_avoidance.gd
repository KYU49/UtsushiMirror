class_name VrmArmAvoidance
extends RefCounted

## トラッキング中の腕・手・指先が体幹・胸・頭(+横髪)へめり込むのを 2-Bone IK で回避し、
## 胸ボーン (is_bust) があるモデルではソフト胸回避 (胸が柔らかく避け、胸郭コアのみ前方優先で腕を逃がす) と
## 手のひら〜指先・前腕の SpringBone 外部コライダー生成を行う。

const VrmSpringBoneScript := preload("res://scripts/vrm/vrm_springbone.gd")

var _smooth_push: Dictionary = {
	"left": Vector3.ZERO,
	"right": Vector3.ZERO,
}
var _smooth_ua_push: Dictionary = {
	"left": Vector3.ZERO,
	"right": Vector3.ZERO,
}
var _smooth_tip_push: Dictionary = {
	"left": Vector3.ZERO,
	"right": Vector3.ZERO,
}
var _bust_state: Dictionary = {} # bone_idx -> {"press": float, "in_w": float, "up_w": float}


func reset() -> void:
	_smooth_push["left"] = Vector3.ZERO
	_smooth_push["right"] = Vector3.ZERO
	_smooth_ua_push["left"] = Vector3.ZERO
	_smooth_ua_push["right"] = Vector3.ZERO
	_smooth_tip_push["left"] = Vector3.ZERO
	_smooth_tip_push["right"] = Vector3.ZERO
	_bust_state.clear()


func apply(runtime: Node3D, humanoid, spring_bone, composed_bones: Dictionary, dt: float) -> void:
	if runtime == null or humanoid == null or composed_bones.is_empty():
		return
	var skel: Skeleton3D = humanoid.skeleton
	if skel == null:
		return

	var frame: Dictionary = _compute_torso_frame(runtime, humanoid, composed_bones)
	var root_inv: Transform3D = frame["root_inv"]
	var hips_pos: Vector3 = frame["hips_pos"]
	var chest_pos: Vector3 = frame["chest_pos"]
	var up_chest_pos: Vector3 = frame["up_chest_pos"]
	var bust_base: Vector3 = frame["bust_base"]
	var sh_w: float = frame["sh_w"]
	var body_w: float = frame["body_w"]
	var q_chest: Quaternion = frame["q_chest"]
	var torso_fwd: Vector3 = frame["torso_fwd"]
	var torso_left: Vector3 = frame["torso_left"]
	var torso_up: Vector3 = frame["torso_up"]

	var has_soft_bust: bool = _has_soft_bust(spring_bone)
	var torso_cap_p0: Vector3 = hips_pos + torso_up * (sh_w * 0.12)
	var torso_cap_p1: Vector3 = up_chest_pos + torso_up * (sh_w * 0.08)
	var torso_cap_r: float = clampf(body_w * 0.30, 0.065, 0.12) if has_soft_bust else clampf(sh_w * 0.38, 0.09, 0.19)
	var chest_core_fwd: Vector3 = torso_fwd * (body_w * (0.14 if has_soft_bust else 0.18))
	var chest_core_p0: Vector3 = chest_pos + chest_core_fwd
	var chest_core_p1: Vector3 = up_chest_pos + chest_core_fwd
	var chest_core_r: float = clampf(body_w * 0.28, 0.062, 0.11) if has_soft_bust else clampf(body_w * 0.34, 0.08, 0.14)

	var obstacles: Array = []
	# 1) 体幹コア カプセル + 胸部コア 縦カプセル + 頭部(+頬・横髪) スフィア
	obstacles.append({
		"type": "capsule",
		"p0": torso_cap_p0,
		"p1": torso_cap_p1,
		"r": torso_cap_r,
		"kind": "torso",
	})
	obstacles.append({
		"type": "capsule",
		"p0": chest_core_p0,
		"p1": chest_core_p1,
		"r": chest_core_r,
		"kind": "torso",
	})
	obstacles.append({
		"type": "sphere",
		"p0": frame["head_pos"] + torso_up * (sh_w * 0.15) - torso_fwd * (sh_w * 0.02),
		"p1": Vector3.ZERO,
		"r": clampf(sh_w * 0.40, 0.10, 0.18),
		"kind": "head",
	})

	# 2) モデル固有の SpringBone コライダー (体幹コア・首・頭) を統合 (広スカート・胸前方シールドは除外)
	_append_spring_body_obstacles(obstacles, skel, humanoid, spring_bone, root_inv, hips_pos, bust_base, body_w, torso_fwd, torso_left, has_soft_bust)

	var torso_obstacles: Array = []
	var head_obstacles: Array = []
	for obs in obstacles:
		if str(obs.get("kind", "")) == "torso":
			torso_obstacles.append(obs)
		else:
			head_obstacles.append(obs)

	var sleeve_pad: float = _measure_sleeve_pad(spring_bone, humanoid)
	var hand_pad: float = clampf(sh_w * 0.11, 0.030, 0.055)
	var fa_side_pad: float = hand_pad * 0.85
	var fa_front_pad: float = (clampf(body_w * 0.11, 0.024, 0.042) + sleeve_pad * 0.15) if has_soft_bust else (clampf(body_w * 0.16, 0.040, 0.068) + sleeve_pad)
	var ua_side_pad: float = clampf(sh_w * 0.06, 0.015, 0.032)
	var ua_front_pad: float = (clampf(body_w * 0.10, 0.022, 0.040) + sleeve_pad * 0.15) if has_soft_bust else (clampf(body_w * 0.15, 0.036, 0.065) + sleeve_pad * 0.85)
	var front_ref_span: float = maxf(body_w * 0.22, 0.05)
	var alpha: float = (1.0 - exp(-dt * 18.0)) if dt > 0.0 else 1.0

	for side in ["left", "right"]:
		var up_name: String = side + "UpperArm"
		var lo_name: String = side + "LowerArm"
		var hd_name: String = side + "Hand"
		var sh_name: String = side + "Shoulder"
		if not (humanoid.has_bone(up_name) and humanoid.has_bone(lo_name) and humanoid.has_bone(hd_name)):
			continue
		if not (composed_bones.has(up_name) or composed_bones.has(lo_name)):
			_smooth_push[side] = Vector3.ZERO
			_smooth_ua_push[side] = Vector3.ZERO
			_smooth_tip_push[side] = Vector3.ZERO
			continue

		var sign_v: float = 1.0 if side == "left" else -1.0
		var sh_pos: Vector3 = _bone_local(humanoid, root_inv, up_name)
		var el_pos: Vector3 = _bone_local(humanoid, root_inv, lo_name)
		var wr_pos: Vector3 = _bone_local(humanoid, root_inv, hd_name)
		var lu: float = sh_pos.distance_to(el_pos)
		var ll: float = el_pos.distance_to(wr_pos)
		if lu < 0.05 or ll < 0.05:
			continue

		var palm_tip: Vector3 = _arm_palm_tip(humanoid, root_inv, side, el_pos, wr_pos, sh_w, torso_fwd)

		var p_cur: Vector3 = _resolve_obstacles(wr_pos, hand_pad, obstacles, torso_fwd, torso_left, sign_v)
		var mid_fa: Vector3 = el_pos.lerp(wr_pos, 0.55)
		var mid_probe: Vector3 = mid_fa + p_cur * 0.55
		var mid_front: float = clampf((mid_probe - bust_base).dot(torso_fwd) / front_ref_span, 0.0, 1.0)
		var mid_fa_pad: float = lerpf(fa_side_pad, fa_front_pad, mid_front)
		var d_mid_torso: Vector3 = _resolve_obstacles(mid_probe, mid_fa_pad, torso_obstacles, torso_fwd, torso_left, sign_v)
		var d_mid_head: Vector3 = _resolve_obstacles(mid_probe, hand_pad * 0.85, head_obstacles, torso_fwd, torso_left, sign_v)
		var prox_fa: Vector3 = el_pos.lerp(wr_pos, 0.28)
		var prox_probe: Vector3 = prox_fa + p_cur * 0.28
		var prox_front: float = clampf((prox_probe - bust_base).dot(torso_fwd) / front_ref_span, 0.0, 1.0)
		var prox_fa_pad: float = lerpf(fa_side_pad, fa_front_pad, prox_front)
		var d_prox_torso: Vector3 = _resolve_obstacles(prox_probe, prox_fa_pad, torso_obstacles, torso_fwd, torso_left, sign_v)
		p_cur += (d_mid_torso + d_mid_head) * 1.15 + d_prox_torso * 0.45 * prox_front
		var tip_res: Vector3 = _resolve_obstacles(palm_tip + p_cur, hand_pad * 0.75, obstacles, torso_fwd, torso_left, sign_v)
		var raw_push: Vector3 = p_cur + tip_res * 0.5

		var prev_push: Vector3 = _smooth_push.get(side, Vector3.ZERO)
		var push: Vector3 = prev_push.lerp(raw_push, alpha)
		_smooth_push[side] = push

		# 二の腕 (上腕中間〜肘・近位前腕) の胸郭コアへの貫通抑制 (垂れ腕では側面パッドのみを使い開かない)
		var ua_mid: Vector3 = sh_pos.lerp(el_pos, 0.65)
		var ua_mid_front: float = clampf((ua_mid - bust_base).dot(torso_fwd) / front_ref_span, 0.0, 1.0)
		var ua_mid_pad: float = lerpf(ua_side_pad, ua_front_pad, ua_mid_front)
		var d_ua_mid: Vector3 = _resolve_upper_arm_obstacles(ua_mid, ua_mid_pad, torso_obstacles, torso_fwd, torso_left, sign_v)
		var el_from_mid: Vector3 = d_ua_mid * 0.95
		var el_probe: Vector3 = el_pos + el_from_mid
		var el_front: float = clampf((el_probe - bust_base).dot(torso_fwd) / front_ref_span, 0.0, 1.0)
		var ua_el_pad: float = lerpf(ua_side_pad, ua_front_pad, el_front)
		var d_ua_el: Vector3 = _resolve_upper_arm_obstacles(el_probe, ua_el_pad, torso_obstacles, torso_fwd, torso_left, sign_v)
		var prox_el_probe: Vector3 = prox_fa + el_from_mid * 0.72 + p_cur * 0.28
		var prox_el_front: float = clampf((prox_el_probe - bust_base).dot(torso_fwd) / front_ref_span, 0.0, 1.0)
		var d_prox_el: Vector3 = _resolve_obstacles(prox_el_probe, lerpf(fa_side_pad, fa_front_pad, prox_el_front), torso_obstacles, torso_fwd, torso_left, sign_v)
		var raw_ua_push: Vector3 = el_from_mid + d_ua_el * lerpf(0.55, 0.85, el_front) + d_prox_el * (0.65 * prox_el_front)
		var max_ua_push: float = lu * 0.55
		if raw_ua_push.length() > max_ua_push:
			raw_ua_push = raw_ua_push.normalized() * max_ua_push
		var prev_ua_push: Vector3 = _smooth_ua_push.get(side, Vector3.ZERO)
		var ua_push: Vector3 = prev_ua_push.lerp(raw_ua_push, alpha)
		_smooth_ua_push[side] = ua_push

		var cur_tip_vec: Vector3 = palm_tip - wr_pos
		var probe_wr: Vector3 = wr_pos + push
		var pre_tip_clear := Vector3.ZERO
		var prev_tip_clear: Vector3 = _smooth_tip_push.get(side, Vector3.ZERO)
		if cur_tip_vec.length_squared() > 1e-5:
			pre_tip_clear = _resolve_obstacles(probe_wr + cur_tip_vec, hand_pad * 0.75, obstacles, torso_fwd, torso_left, sign_v)
		if push.length_squared() < 1e-8 and ua_push.length_squared() < 1e-8 and pre_tip_clear.length_squared() < 1e-8 and prev_tip_clear.length_squared() < 1e-8:
			continue

		var q_parent: Quaternion = q_chest
		if composed_bones.has(sh_name):
			q_parent = (q_parent * (composed_bones[sh_name] as Quaternion)).normalized()
		var q_up_local: Quaternion = composed_bones.get(up_name, Quaternion.IDENTITY)
		var q_lo_local: Quaternion = composed_bones.get(lo_name, Quaternion.IDENTITY)
		var q_up_world: Quaternion = (q_parent * q_up_local).normalized()
		var q_lo_world: Quaternion = (q_up_world * q_lo_local).normalized()
		var has_hand_comp: bool = composed_bones.has(hd_name)
		var q_hd_world: Quaternion = (q_lo_world * (composed_bones.get(hd_name, Quaternion.IDENTITY) as Quaternion)).normalized()

		var el_shifted: Vector3 = el_pos
		var actual_el_delta := Vector3.ZERO
		if ua_push.length_squared() >= 1e-8:
			var desired_u: Vector3 = (el_pos + ua_push) - sh_pos
			if desired_u.length_squared() > 1e-8:
				el_shifted = sh_pos + desired_u.normalized() * lu
				actual_el_delta = el_shifted - el_pos

		var new_up_world: Quaternion = q_up_world
		var new_lo_world: Quaternion = q_lo_world
		var new_wr: Vector3 = wr_pos
		if push.length_squared() >= 1e-8 or actual_el_delta.length_squared() >= 1e-8:
			var max_reach: float = (lu + ll) * 0.995
			var min_reach: float = maxf(0.05, absf(lu - ll) + 0.01)
			var wr_shift: Vector3 = push
			if actual_el_delta.length_squared() >= 1e-8:
				var orig_dist: float = wr_pos.distance_to(sh_pos)
				var straight_t: float = clampf((orig_dist / (lu + ll) - 0.65) / 0.30, 0.0, 1.0)
				var carry: float = 0.45 if push.length_squared() >= 1e-6 else lerpf(0.45, 0.85, straight_t)
				wr_shift += actual_el_delta * carry
			var rel_target: Vector3 = (wr_pos + wr_shift) - sh_pos
			var dist: float = clampf(rel_target.length(), min_reach, max_reach)
			var cur_u: Vector3 = (el_pos - sh_pos).normalized()
			var cur_l: Vector3 = (wr_pos - el_pos).normalized()
			var n: Vector3 = rel_target.normalized() if rel_target.length_squared() > 1e-8 else cur_u

			# 元の肘の向き (上腕方向) を極ベクトルにして平面の不連続反転を防ぐ
			var cur_arm: Vector3 = el_shifted - sh_pos
			var b: Vector3 = cur_arm - n * cur_arm.dot(n)
			if b.length_squared() < 1e-6:
				var fb := Vector3(sign_v * 0.3, -1.0, -0.3)
				b = fb - n * fb.dot(n)
				if b.length_squared() < 1e-6:
					b = Vector3(0.0, 0.0, 1.0) - n * n.z
			b = b.normalized()

			var cos_a: float = clampf((lu * lu + dist * dist - ll * ll) / (2.0 * lu * dist), -1.0, 1.0)
			var sin_a: float = sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
			var new_el: Vector3 = sh_pos + n * (cos_a * lu) + b * (sin_a * lu)

			# 肘自体が胴体コアにめり込む場合はポールベクトルを外側へ少し逃がす
			var el_closest: Vector3 = _closest_pt_seg(new_el, torso_cap_p0, torso_cap_p1)
			var el_safe: float = torso_cap_r + hand_pad * 0.5
			if new_el.distance_to(el_closest) < el_safe:
				var pen_ratio := clampf((el_safe - new_el.distance_to(el_closest)) / el_safe, 0.0, 1.0)
				var out_nudge := (torso_left * sign_v - torso_fwd * 0.25).normalized()
				var b2 := (b + out_nudge * (pen_ratio * 0.9))
				b2 = b2 - n * b2.dot(n)
				if b2.length_squared() > 1e-6:
					b = b2.normalized()
					new_el = sh_pos + n * (cos_a * lu) + b * (sin_a * lu)

			new_wr = sh_pos + n * dist
			var tgt_u: Vector3 = (new_el - sh_pos).normalized()
			var tgt_l: Vector3 = (new_wr - new_el).normalized()
			var dq_u: Quaternion = _shortest_arc(cur_u, tgt_u)
			var dq_l: Quaternion = _shortest_arc(cur_l, tgt_l)

			new_up_world = (dq_u * q_up_world).normalized()
			new_lo_world = (dq_l * q_lo_world).normalized()
			var new_up_local: Quaternion = (q_parent.inverse() * new_up_world).normalized()
			var new_lo_local: Quaternion = (new_up_world.inverse() * new_lo_world).normalized()

			composed_bones[up_name] = new_up_local
			composed_bones[lo_name] = new_lo_local
			humanoid.set_normalized_bone_rotation(up_name, new_up_local)
			humanoid.set_normalized_bone_rotation(lo_name, new_lo_local)

		# 指先が依然として体幹/胸/頭に刺さる場合は、手首を外向き・前向きに沿わせて滑らかに逃がす (最大35°で過剰変形を防ぐ)
		var final_hd_world: Quaternion = q_hd_world
		var raw_tip_clear := Vector3.ZERO
		if cur_tip_vec.length_squared() > 1e-5:
			raw_tip_clear = _resolve_obstacles(new_wr + cur_tip_vec, hand_pad * 0.75, obstacles, torso_fwd, torso_left, sign_v)
		var tip_clear: Vector3 = prev_tip_clear.lerp(raw_tip_clear, alpha)
		_smooth_tip_push[side] = tip_clear
		if cur_tip_vec.length_squared() > 1e-5 and tip_clear.length_squared() > 1e-6:
			var desired_tip_vec: Vector3 = cur_tip_vec + tip_clear
			if desired_tip_vec.length_squared() > 1e-6:
				var dq_h: Quaternion = _shortest_arc(cur_tip_vec, desired_tip_vec)
				if dq_h.w < 0.0:
					dq_h = -dq_h
				var max_tip_ang: float = deg_to_rad(35.0)
				var tip_ang: float = dq_h.get_angle()
				if tip_ang > max_tip_ang:
					dq_h = Quaternion.IDENTITY.slerp(dq_h, max_tip_ang / tip_ang).normalized()
				final_hd_world = (dq_h * q_hd_world).normalized()
				has_hand_comp = true
		if has_hand_comp:
			var new_hd_local: Quaternion = (new_lo_world.inverse() * final_hd_world).normalized()
			composed_bones[hd_name] = new_hd_local
			humanoid.set_normalized_bone_rotation(hd_name, new_hd_local)


## SpringBone 更新直後に呼び出し、腕・袖・手が胸付近へ近づいたときに胸側 (Bust1) を柔らかく凹ませ逃がす。
## トラッキング中 (avoid_body_enabled and not vmc_bone_overrides.is_empty()) のみ圧迫し、無効・非トラッキング時は滑らかに 0 へ戻す。
func apply_soft_bust_yield(runtime: Node3D, humanoid, spring_bone, composed_bones: Dictionary, dt: float) -> void:
	if runtime == null or humanoid == null or spring_bone == null:
		return
	var skel: Skeleton3D = humanoid.skeleton
	if skel == null or spring_bone.springs.is_empty():
		return
	if not _has_soft_bust(spring_bone):
		return

	var avoid_prop: Variant = runtime.get("avoid_body_enabled")
	var vmc_prop: Variant = runtime.get("vmc_bone_overrides")
	var active: bool = bool(avoid_prop) and typeof(vmc_prop) == TYPE_DICTIONARY and not (vmc_prop as Dictionary).is_empty()

	var frame: Dictionary = _compute_torso_frame(runtime, humanoid, composed_bones)
	var root_inv: Transform3D = frame["root_inv"]
	var bust_base: Vector3 = frame["bust_base"]
	var sh_w: float = frame["sh_w"]
	var body_w: float = frame["body_w"]
	var torso_fwd: Vector3 = frame["torso_fwd"]
	var torso_left: Vector3 = frame["torso_left"]
	var torso_up: Vector3 = frame["torso_up"]

	var skel_world: Transform3D = _safe_skel_world(skel)
	var skel_to_rt: Transform3D = root_inv * skel_world
	var ref_torso_idx: int = humanoid.get_bone_idx("upperChest")
	if ref_torso_idx < 0:
		ref_torso_idx = humanoid.get_bone_idx("chest")
	if ref_torso_idx < 0:
		ref_torso_idx = humanoid.get_bone_idx("hips")
	var torso_rest_rt: Vector3 = (skel_to_rt * skel.get_bone_global_rest(ref_torso_idx)).origin if ref_torso_idx >= 0 else bust_base

	var arm_segs: Array = []
	if active:
		var sleeve_pad: float = _measure_sleeve_pad(spring_bone, humanoid)
		var ua_r: float = clampf(body_w * 0.14, 0.030, 0.052) + sleeve_pad * 0.75
		var fa_r: float = clampf(body_w * 0.12, 0.026, 0.046) + sleeve_pad * 1.15
		var hand_r: float = clampf(body_w * 0.11, 0.024, 0.044)
		for side in ["left", "right"]:
			var up_name: String = side + "UpperArm"
			var lo_name: String = side + "LowerArm"
			var hd_name: String = side + "Hand"
			if not (humanoid.has_bone(up_name) and humanoid.has_bone(lo_name) and humanoid.has_bone(hd_name)):
				continue
			var sh_p: Vector3 = _bone_local(humanoid, root_inv, up_name)
			var el_p: Vector3 = _bone_local(humanoid, root_inv, lo_name)
			var wr_p: Vector3 = _bone_local(humanoid, root_inv, hd_name)
			var tip_p: Vector3 = _arm_palm_tip(humanoid, root_inv, side, el_p, wr_p, sh_w, torso_fwd)
			arm_segs.append({"p0": sh_p.lerp(el_p, 0.45), "p1": el_p, "r": ua_r})
			arm_segs.append({"p0": el_p, "p1": wr_p, "r": fa_r})
			arm_segs.append({"p0": wr_p, "p1": tip_p, "r": hand_r})
			if sleeve_pad > 0.01:
				arm_segs.append({
					"p0": el_p - torso_up * (sleeve_pad * 1.3),
					"p1": wr_p - torso_up * (sleeve_pad * 1.1),
					"r": fa_r * 1.15,
				})

	var max_back: float = clampf(body_w * 0.135, 0.028, 0.036)
	var max_in: float = clampf(body_w * 0.072, 0.014, 0.020)
	var max_up: float = clampf(body_w * 0.042, 0.008, 0.010)
	var dome_len: float = clampf(body_w * 0.17, 0.030, 0.048)

	for chain in spring_bone.springs:
		if chain == null or not bool(chain.is_bust) or chain.joints.is_empty():
			continue
		var js0 = chain.joints[0]
		if js0.node_ref.get("type", "") != "bone" or js0.node_ref.get("skeleton", null) != skel:
			continue
		var b_idx: int = int(js0.node_ref.get("bone_idx", -1))
		if b_idx < 0:
			continue

		var bust_side: float = _detect_bust_side(skel, b_idx, str(chain.name), torso_rest_rt, skel_to_rt)
		var bust_xf_rt: Transform3D = skel_to_rt * skel.get_bone_global_pose(b_idx)
		var bust_origin: Vector3 = bust_xf_rt.origin
		var ax_local: Vector3 = js0.bone_axis_local.normalized() if js0.bone_axis_local.length_squared() > 1e-8 else Vector3.UP
		var bone_fwd: Vector3 = (bust_xf_rt.basis.orthonormalized() * ax_local).normalized()
		if bone_fwd.dot(torso_fwd) < 0.25:
			bone_fwd = torso_fwd
		var bust_p0: Vector3 = bust_origin
		var bust_p1: Vector3 = bust_origin + bone_fwd * dome_len
		var bust_r: float = maxf(float(js0.hit_radius) * 1.4, clampf(body_w * 0.18, 0.036, 0.060))

		var target_press := 0.0
		var sum_w2 := 0.0
		var sum_in := 0.0
		var sum_up := 0.0
		if active:
			for seg in arm_segs:
				var pair: Array[Vector3] = _closest_pts_segs(seg["p0"], seg["p1"], bust_p0, bust_p1)
				var pt_arm: Vector3 = pair[0]
				var pt_bust: Vector3 = pair[1]
				# 垂れ腕での誤作動防止: 接触点が胸郭基準面・胸原点より後方にある場合は 0 へフェード
				var fwd_torso: float = (pt_arm - bust_base).dot(torso_fwd)
				var fwd_bust: float = (pt_arm - bust_origin).dot(torso_fwd)
				var front_gate: float = clampf((fwd_torso + 0.03) / 0.04, 0.0, 1.0) * clampf((fwd_bust + 0.035) / 0.04, 0.0, 1.0)
				if front_gate <= 0.0:
					continue
				var diff: Vector3 = pt_arm - pt_bust
				var dist: float = diff.length()
				var r_sum: float = bust_r + float(seg["r"])
				if dist < r_sum:
					var raw_pen: float = (r_sum - dist) * front_gate
					var soft_span: float = maxf(r_sum * 0.50, 0.030)
					var w: float = clampf(raw_pen / soft_span, 0.0, 1.0)
					if w > 0.0:
						target_press = maxf(target_press, w)
						var away: Vector3 = (-diff / dist) if dist > 1e-4 else -torso_fwd
						var in_proj: float = clampf(-away.dot(torso_left * bust_side), 0.0, 1.0)
						var in_seg: float = lerpf(0.35, 1.0, in_proj)
						var up_seg: float = clampf(away.dot(torso_up), -1.0, 0.0)
						var w2: float = w * w
						sum_w2 += w2
						sum_in += in_seg * w2
						sum_up += up_seg * w2

		var prev: Dictionary = _bust_state.get(b_idx, {"press": 0.0, "in_w": 0.0, "up_w": 0.0})
		var prev_press: float = float(prev.get("press", 0.0))
		var prev_in: float = float(prev.get("in_w", 0.0))
		var prev_up: float = float(prev.get("up_w", 0.0))
		var rate: float = 22.0 if target_press > prev_press else 10.0
		var alpha: float = (1.0 - exp(-dt * rate)) if dt > 0.0 else 1.0
		var press_w: float = lerpf(prev_press, target_press, alpha)
		var in_w: float = prev_in
		var up_w: float = prev_up
		if sum_w2 > 1e-8:
			in_w = lerpf(prev_in, sum_in / sum_w2, alpha)
			up_w = lerpf(prev_up, sum_up / sum_w2, alpha)
		up_w = clampf(up_w, -1.0, 0.0)
		if target_press <= 0.0 and press_w < 1e-4:
			press_w = 0.0
			in_w = 0.0
			up_w = 0.0
		_bust_state[b_idx] = {"press": press_w, "in_w": in_w, "up_w": up_w}

		if press_w <= 1e-5:
			continue

		var p_idx: int = skel.get_bone_parent(b_idx)
		var parent_xf_rt: Transform3D = (skel_to_rt * skel.get_bone_global_pose(p_idx)) if p_idx >= 0 else skel_to_rt
		var rest_xf: Transform3D = skel.get_bone_rest(b_idx)

		var world_offset_rt: Vector3 = (
			-torso_fwd * (max_back * press_w)
			- torso_left * (bust_side * max_in * in_w * press_w)
			+ torso_up * (max_up * up_w * press_w)
		)
		var local_offset: Vector3 = parent_xf_rt.basis.inverse() * world_offset_rt
		skel.set_bone_pose_position(b_idx, rest_xf.origin + local_offset)

		var rest_scale: Vector3 = rest_xf.basis.get_scale()
		var ax_sq := Vector3(ax_local.x * ax_local.x, ax_local.y * ax_local.y, ax_local.z * ax_local.z)
		var comp_scale := Vector3.ONE - ax_sq * ((1.0 - 0.83) * press_w)
		skel.set_bone_pose_scale(b_idx, rest_scale * comp_scale)

		# 穏やかな逃がし回転 (最大 8.5° 以内に厳格クランプし、素肌の衣装貫通を防ぐ)
		var cur_pose_rot: Quaternion = skel.get_bone_pose_rotation(b_idx).normalized()
		var parent_rot_rt: Quaternion = parent_xf_rt.basis.orthonormalized().get_rotation_quaternion()
		var cur_fwd_rt: Vector3 = ((parent_rot_rt * cur_pose_rot) * ax_local).normalized()
		var tilt_dir_rt: Vector3 = -torso_left * (bust_side * in_w * 0.85) + torso_up * (minf(up_w, 0.0) * 0.70)
		var desired_dir_rt: Vector3 = cur_fwd_rt + tilt_dir_rt * (0.20 * press_w)
		if desired_dir_rt.length_squared() > 1e-8:
			desired_dir_rt = desired_dir_rt.normalized()
			var dq_rt: Quaternion = _shortest_arc(cur_fwd_rt, desired_dir_rt)
			if dq_rt.w < 0.0:
				dq_rt = -dq_rt
			var max_rot_rad: float = deg_to_rad(8.5)
			var ang: float = dq_rt.get_angle()
			if ang > max_rot_rad and ang > 1e-5:
				dq_rt = Quaternion.IDENTITY.slerp(dq_rt, max_rot_rad / ang).normalized()
			var new_pose_rot: Quaternion = (parent_rot_rt.inverse() * dq_rt * parent_rot_rt * cur_pose_rot).normalized()
			skel.set_bone_pose_rotation(b_idx, new_pose_rot)


func build_hand_spring_colliders(humanoid) -> Array:
	if humanoid == null or humanoid.skeleton == null:
		return []
	var sh_w: float = 0.36
	if humanoid.has_bone("leftUpperArm") and humanoid.has_bone("rightUpperArm"):
		var lw: Vector3 = humanoid.get_bone_world_transform("leftUpperArm").origin
		var rw: Vector3 = humanoid.get_bone_world_transform("rightUpperArm").origin
		sh_w = clampf(lw.distance_to(rw), 0.18, 0.55)
	var hand_r: float = clampf(sh_w * 0.18, 0.05, 0.085)
	var fore_r: float = clampf(sh_w * 0.15, 0.04, 0.07)

	var out: Array = []
	for side in ["left", "right"]:
		var hd_name: String = side + "Hand"
		var lo_name: String = side + "LowerArm"
		var mid_dist: String = side + "MiddleDistal"
		var mid_prox: String = side + "MiddleProximal"
		if humanoid.has_bone(hd_name):
			var hand_pos: Vector3 = humanoid.get_bone_world_transform(hd_name).origin
			var tip_pos := hand_pos
			if humanoid.has_bone(mid_dist):
				tip_pos = humanoid.get_bone_world_transform(mid_dist).origin
			elif humanoid.has_bone(mid_prox):
				var mp_pos: Vector3 = humanoid.get_bone_world_transform(mid_prox).origin
				tip_pos = hand_pos + (mp_pos - hand_pos) * 1.9
			var col_h = VrmSpringBoneScript.ColliderDef.new()
			col_h.source_side = side
			col_h.source_bone_idx = humanoid.get_bone_idx(hd_name)
			if tip_pos.distance_to(hand_pos) > 0.01:
				col_h.shape = "capsule"
				col_h.w_p0 = hand_pos
				col_h.w_p1 = tip_pos
			else:
				col_h.shape = "sphere"
				col_h.w_p0 = hand_pos
			col_h.radius = hand_r
			out.append(col_h)
		if humanoid.has_bone(lo_name) and humanoid.has_bone(hd_name):
			var cap = VrmSpringBoneScript.ColliderDef.new()
			cap.source_side = side
			cap.source_bone_idx = humanoid.get_bone_idx(lo_name)
			cap.shape = "capsule"
			cap.w_p0 = humanoid.get_bone_world_transform(lo_name).origin
			cap.w_p1 = humanoid.get_bone_world_transform(hd_name).origin
			cap.radius = fore_r
			out.append(cap)
	return out


static func _compute_torso_frame(runtime: Node3D, humanoid, composed_bones: Dictionary) -> Dictionary:
	var root_inv: Transform3D = runtime.global_transform.affine_inverse()
	var hips_pos: Vector3 = _bone_local(humanoid, root_inv, "hips") if humanoid.has_bone("hips") else Vector3(0.0, 0.9, 0.0)
	var chest_pos: Vector3 = _bone_local(humanoid, root_inv, "chest") if humanoid.has_bone("chest") else (hips_pos + Vector3(0.0, 0.35, 0.0))
	var up_chest_name := "upperChest" if humanoid.has_bone("upperChest") else ("chest" if humanoid.has_bone("chest") else ("spine" if humanoid.has_bone("spine") else ""))
	var up_chest_pos: Vector3 = _bone_local(humanoid, root_inv, up_chest_name) if up_chest_name != "" else chest_pos
	var head_pos: Vector3 = _bone_local(humanoid, root_inv, "head") if humanoid.has_bone("head") else (up_chest_pos + Vector3(0.0, 0.25, 0.0))

	var sh_w: float = 0.36
	if humanoid.has_bone("leftUpperArm") and humanoid.has_bone("rightUpperArm"):
		sh_w = clampf(_bone_local(humanoid, root_inv, "leftUpperArm").distance_to(_bone_local(humanoid, root_inv, "rightUpperArm")), 0.18, 0.55)
	var torso_h: float = hips_pos.distance_to(head_pos)
	var body_w: float = maxf(sh_w, clampf(torso_h * 0.54, 0.20, 0.48))

	var q_chest := Quaternion.IDENTITY
	for tb in ["hips", "spine", "chest", "upperChest"]:
		if composed_bones.has(tb):
			q_chest = (q_chest * (composed_bones[tb] as Quaternion)).normalized()
	return {
		"root_inv": root_inv,
		"hips_pos": hips_pos,
		"chest_pos": chest_pos,
		"up_chest_pos": up_chest_pos,
		"head_pos": head_pos,
		"bust_base": chest_pos.lerp(up_chest_pos, 0.65),
		"sh_w": sh_w,
		"body_w": body_w,
		"q_chest": q_chest,
		"torso_fwd": (q_chest * Vector3(0.0, 0.0, 1.0)).normalized(),
		"torso_left": (q_chest * Vector3(1.0, 0.0, 0.0)).normalized(),
		"torso_up": (q_chest * Vector3(0.0, 1.0, 0.0)).normalized(),
	}


static func _has_soft_bust(spring_bone) -> bool:
	if spring_bone == null:
		return false
	for sc in spring_bone.springs:
		if sc != null and bool(sc.is_bust):
			return true
	return false


static func _append_spring_body_obstacles(
	obstacles: Array,
	skel: Skeleton3D,
	humanoid,
	spring_bone,
	root_inv: Transform3D,
	hips_pos: Vector3,
	bust_base: Vector3,
	body_w: float,
	torso_fwd: Vector3,
	torso_left: Vector3,
	has_soft_bust: bool
) -> void:
	if spring_bone == null or spring_bone.colliders.is_empty():
		return
	var body_bone_kinds: Dictionary = {}
	for hb in ["hips", "spine", "chest", "upperChest"]:
		var b_i: int = humanoid.get_bone_idx(hb)
		if b_i >= 0:
			body_bone_kinds[b_i] = "torso"
	for hb in ["neck", "head"]:
		var b_i: int = humanoid.get_bone_idx(hb)
		if b_i >= 0:
			body_bone_kinds[b_i] = "head"
	var hips_idx: int = humanoid.get_bone_idx("hips")
	var skel_world: Transform3D = _safe_skel_world(skel)
	var skel_to_rt: Transform3D = root_inv * skel_world

	for cdef in spring_bone.colliders:
		if cdef == null or cdef.node_ref.get("skeleton") != skel:
			continue
		var b_i: int = int(cdef.node_ref.get("bone_idx", -1))
		if not body_bone_kinds.has(b_i):
			continue
		if cdef.shape != "sphere" and cdef.shape != "capsule":
			continue
		var xf_local: Transform3D = skel_to_rt * skel.get_bone_global_pose(b_i)
		var p0_l: Vector3 = xf_local * cdef.offset
		var p1_l: Vector3 = xf_local * cdef.tail if cdef.shape == "capsule" else Vector3.ZERO
		var r_c: float = clampf(cdef.radius, 0.02, 0.35)
		if body_bone_kinds[b_i] == "torso":
			var lat_span: float = absf((p1_l - p0_l).dot(torso_left)) if cdef.shape == "capsule" else 0.0
			var max_fwd: float = maxf((p0_l - bust_base).dot(torso_fwd), (p1_l - bust_base).dot(torso_fwd)) if cdef.shape == "capsule" else (p0_l - bust_base).dot(torso_fwd)
			var out_lat: float = maxf(absf((p0_l - hips_pos).dot(torso_left)), absf((p1_l - hips_pos).dot(torso_left))) if cdef.shape == "capsule" else absf((p0_l - hips_pos).dot(torso_left))
			# 背中〜肩幅を横にまたぐ髪用バー (HairBody) は垂れ腕を押し出さないよう除外する
			if cdef.shape == "capsule" and lat_span > body_w * 0.75 and max_fwd < 0.03:
				continue
			# hips の広スカート用カプセル・外側張り出しコライダーは垂れ腕を押し出さないよう除外する
			if b_i == hips_idx:
				if (cdef.shape == "capsule" and (lat_span > body_w * 0.45 or out_lat + r_c > body_w * 0.55)) or out_lat > body_w * 0.50:
					continue
			# ソフト胸モデルではソフト胸領域へ張り出す衣装・袖シールド (SleeveChestShield / SleeveBody 等) を除外する
			if has_soft_bust:
				if max_fwd > body_w * 0.25 or (max_fwd > body_w * 0.14 and max_fwd + r_c > body_w * 0.48):
					continue
				if cdef.shape == "capsule" and out_lat > body_w * 0.12 and out_lat + r_c > body_w * 0.45:
					continue
		obstacles.append({
			"type": cdef.shape,
			"p0": p0_l,
			"p1": p1_l,
			"r": r_c,
			"kind": body_bone_kinds[b_i],
		})


static func _arm_palm_tip(humanoid, root_inv: Transform3D, side: String, el_pos: Vector3, wr_pos: Vector3, sh_w: float, torso_fwd: Vector3) -> Vector3:
	var mid_dist: String = side + "MiddleDistal"
	var mid_prox: String = side + "MiddleProximal"
	if humanoid.has_bone(mid_dist):
		return _bone_local(humanoid, root_inv, mid_dist)
	if humanoid.has_bone(mid_prox):
		var mp_pos: Vector3 = _bone_local(humanoid, root_inv, mid_prox)
		return wr_pos + (mp_pos - wr_pos) * 1.9
	var fa_dir := (wr_pos - el_pos).normalized() if wr_pos.distance_to(el_pos) > 1e-4 else torso_fwd
	return wr_pos + fa_dir * (sh_w * 0.34)


static func _detect_bust_side(skel: Skeleton3D, b_idx: int, chain_name: String, torso_rest_rt: Vector3, skel_to_rt: Transform3D) -> float:
	var bust_rest_rt: Vector3 = (skel_to_rt * skel.get_bone_global_rest(b_idx)).origin
	var rel_x: float = bust_rest_rt.x - torso_rest_rt.x
	if absf(rel_x) > 0.005:
		return 1.0 if rel_x > 0.0 else -1.0
	for raw_label in [skel.get_bone_name(b_idx), chain_name]:
		var s: String = raw_label.to_lower()
		if s.contains("_l_") or s.contains("_l") or s.contains(".l") or s.contains("left"):
			return 1.0
		if s.contains("_r_") or s.contains("_r") or s.contains(".r") or s.contains("right"):
			return -1.0
	return 1.0


static func _safe_skel_world(skel: Skeleton3D) -> Transform3D:
	if not is_instance_valid(skel):
		return Transform3D.IDENTITY
	if skel.is_inside_tree():
		return skel.global_transform
	var xf := Transform3D.IDENTITY
	var cur: Node = skel
	while cur is Node3D:
		xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


static func _measure_sleeve_pad(spring_bone, humanoid) -> float:
	if spring_bone == null or humanoid == null or humanoid.skeleton == null:
		return 0.0
	var skel: Skeleton3D = humanoid.skeleton
	var arm_child_dir: Dictionary = {}
	for pair in [
		["leftUpperArm", "leftLowerArm"],
		["leftLowerArm", "leftHand"],
		["rightUpperArm", "rightLowerArm"],
		["rightLowerArm", "rightHand"],
	]:
		var p_idx: int = humanoid.get_bone_idx(pair[0])
		var c_idx: int = humanoid.get_bone_idx(pair[1])
		if p_idx >= 0 and c_idx >= 0:
			var axis: Vector3 = skel.get_bone_rest(c_idx).origin
			if axis.length_squared() > 1e-6:
				arm_child_dir[p_idx] = axis.normalized()
	if arm_child_dir.is_empty():
		return 0.0
	var max_r: float = 0.0
	for chain in spring_bone.springs:
		if chain.owner_side == "" or chain.joints.is_empty():
			continue
		var js0 = chain.joints[0]
		if not js0.has_parent or js0.parent_ref.get("type", "") != "bone":
			continue
		if js0.parent_ref.get("skeleton", null) != skel:
			continue
		var p_idx: int = int(js0.parent_ref.get("bone_idx", -1))
		if not arm_child_dir.has(p_idx):
			continue
		var axis: Vector3 = arm_child_dir[p_idx]
		var pos: Vector3 = js0.rest_local_pos
		var perp_r: float = (pos - axis * pos.dot(axis)).length()
		if perp_r > max_r:
			max_r = perp_r
	return clampf((max_r - 0.035) * 0.65, 0.0, 0.035)


static func _bone_local(humanoid, root_inv: Transform3D, human_name: String) -> Vector3:
	return root_inv * humanoid.get_bone_world_transform(human_name).origin


static func _push_out_sphere(p: Vector3, d_vec: Vector3, dist_sq: float, r_safe: float, push_dir: Vector3) -> Vector3:
	if push_dir.length_squared() <= 1e-8:
		return p
	var u: Vector3 = push_dir.normalized()
	var b_q: float = d_vec.dot(u)
	var c_q: float = dist_sq - r_safe * r_safe
	var step_t: float = -b_q + sqrt(maxf(0.0, b_q * b_q - c_q))
	return p + u * step_t


static func _resolve_obstacles(pt: Vector3, pad: float, obstacles: Array, torso_fwd: Vector3, torso_left: Vector3, sign_v: float) -> Vector3:
	var p := pt
	for _pass in 2:
		for obs in obstacles:
			var c: Vector3 = obs["p0"] if obs["type"] == "sphere" else _closest_pt_seg(p, obs["p0"], obs["p1"])
			var r_safe: float = float(obs["r"]) + pad
			var d_vec := p - c
			var dist_sq := d_vec.length_squared()
			if dist_sq < r_safe * r_safe:
				var dist := sqrt(dist_sq)
				var push_dir := (d_vec / dist) if dist > 1e-5 else torso_fwd
				var fwd_dot := push_dir.dot(torso_fwd)
				var front_w := clampf((fwd_dot - 0.35) / 0.45, 0.0, 1.0)
				if obs["kind"] == "torso":
					var d_fwd: float = d_vec.dot(torso_fwd)
					var front_t: float = clampf((d_fwd + 0.02) / 0.03, 0.0, 1.0)
					if front_t > 0.0:
						push_dir = push_dir.lerp(torso_fwd, 0.65 * front_t)
						if fwd_dot < 0.85:
							push_dir += torso_fwd * ((0.85 - fwd_dot) * front_t)
					if front_t < 1.0:
						var side_w: float = 1.0 - front_t
						if fwd_dot < 0.35:
							push_dir += torso_fwd * ((0.45 - fwd_dot) * side_w)
						push_dir += torso_left * (sign_v * 0.25 * (1.0 - front_w) * side_w)
				else:
					if fwd_dot < 0.20:
						push_dir += torso_fwd * (0.30 - fwd_dot)
					push_dir += torso_left * (sign_v * 0.30 * (1.0 - front_w))
				p = _push_out_sphere(p, d_vec, dist_sq, r_safe, push_dir)
	return p - pt


static func _resolve_upper_arm_obstacles(pt: Vector3, pad: float, torso_obstacles: Array, torso_fwd: Vector3, torso_left: Vector3, sign_v: float) -> Vector3:
	var p: Vector3 = pt
	var out_lat: Vector3 = torso_left * sign_v
	for _pass in 2:
		for obs in torso_obstacles:
			var c: Vector3 = obs["p0"] if obs["type"] == "sphere" else _closest_pt_seg(p, obs["p0"], obs["p1"])
			var r_safe: float = float(obs["r"]) + pad
			var d_vec: Vector3 = p - c
			var dist_sq: float = d_vec.length_squared()
			if dist_sq < r_safe * r_safe:
				var dist: float = sqrt(dist_sq)
				var push_dir: Vector3 = (d_vec / dist) if dist > 1e-5 else out_lat
				var d_fwd: float = d_vec.dot(torso_fwd)
				var front_t: float = clampf((d_fwd + 0.02) / 0.03, 0.0, 1.0)
				if front_t > 0.0:
					var fwd_dot: float = push_dir.dot(torso_fwd)
					push_dir = push_dir.lerp(torso_fwd, 0.65 * front_t)
					if fwd_dot < 0.85:
						push_dir += torso_fwd * ((0.85 - fwd_dot) * front_t)
				if front_t < 1.0:
					var side_w: float = 1.0 - front_t
					var lat_dot: float = push_dir.dot(out_lat)
					if lat_dot < 0.30:
						push_dir += out_lat * ((0.40 - lat_dot) * side_w)
				p = _push_out_sphere(p, d_vec, dist_sq, r_safe, push_dir)
	return p - pt


static func _closest_pt_seg(p: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 1e-10:
		return a
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return a + ab * t


static func _closest_pts_segs(a0: Vector3, a1: Vector3, b0: Vector3, b1: Vector3) -> Array[Vector3]:
	var d1: Vector3 = a1 - a0
	var d2: Vector3 = b1 - b0
	var r: Vector3 = a0 - b0
	var a: float = d1.length_squared()
	var e: float = d2.length_squared()
	var f: float = d2.dot(r)
	var s := 0.0
	var t := 0.0
	if a <= 1e-10 and e <= 1e-10:
		return [a0, b0]
	if a <= 1e-10:
		t = clampf(f / e, 0.0, 1.0)
	else:
		var c: float = d1.dot(r)
		if e <= 1e-10:
			s = clampf(-c / a, 0.0, 1.0)
		else:
			var b: float = d1.dot(d2)
			var denom: float = a * e - b * b
			if denom > 1e-10:
				s = clampf((b * f - c * e) / denom, 0.0, 1.0)
			t = (b * s + f) / e
			if t < 0.0:
				t = 0.0
				s = clampf(-c / a, 0.0, 1.0)
			elif t > 1.0:
				t = 1.0
				s = clampf((b - c) / a, 0.0, 1.0)
	return [a0 + d1 * s, b0 + d2 * t]


static func _shortest_arc(u: Vector3, v: Vector3) -> Quaternion:
	var nu := u.normalized()
	var nv := v.normalized()
	var d := nu.dot(nv)
	if d > 0.999999:
		return Quaternion.IDENTITY
	if d < -0.999999:
		var ortho := Vector3.RIGHT.cross(nu)
		if ortho.length_squared() < 1e-6:
			ortho = Vector3.UP.cross(nu)
		return Quaternion(ortho.normalized(), PI)
	var c := nu.cross(nv)
	return Quaternion(c.x, c.y, c.z, 1.0 + d).normalized()
