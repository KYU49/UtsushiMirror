class_name VrmRuntime
extends Node3D

## Runtime controller attached to a loaded VRM model root.
## Executes all VRM 1.0 subsystems in official specification order:
## 1. Reset pose -> Animation (.vrma) -> Procedural Idle -> Direct Bone / VMC overrides
## 2. NodeConstraints
## 3. LookAt
## 4. Expressions (+ overrides for Blink/LookAt/Mouth)
## 5. SpringBone 1.0 (+ deterministic MToon UV time)

const VrmHumanoidScript := preload("res://scripts/vrm/vrm_humanoid.gd")
const VrmFirstPersonScript := preload("res://scripts/vrm/vrm_firstperson.gd")
const VrmExpressionsScript := preload("res://scripts/vrm/vrm_expressions.gd")
const VrmLookAtScript := preload("res://scripts/vrm/vrm_lookat.gd")
const VrmConstraintsScript := preload("res://scripts/vrm/vrm_constraints.gd")
const VrmSpringBoneScript := preload("res://scripts/vrm/vrm_springbone.gd")
const VrmArmAvoidanceScript := preload("res://scripts/vrm/vrm_arm_avoidance.gd")
const VrmHandContactScript := preload("res://scripts/vrm/vrm_hand_contact.gd")
const VrmHandClearanceScript := preload("res://scripts/vrm/vrm_hand_clearance.gd")
const VrmTrackTouchScript := preload("res://scripts/vrm/vrm_track_touch.gd")
const VrmPropsScript := preload("res://scripts/vrm/vrm_props.gd")
const PostureLayerScript := preload("res://scripts/core/posture_layer.gd")

var model_path: String = ""
var vrm_version: String = "1.0"
var humanoid
var first_person
var expressions
var lookat
var constraints
var spring_bone
var arm_avoidance = VrmArmAvoidanceScript.new()
## 拍手・祈るで、体型によらず手のひらを合わせる
var hand_contact = VrmHandContactScript.new()
## アニメーションの再生中に、手が体や服に埋まるのを直す (animation_hand_fix がオンのとき)
var hand_clearance = VrmHandClearanceScript.new()
var animation_hand_fix: bool = false
## トラッキングで、本人が左右の指先や手のひらを合わせているところ ([[組の番号, 強さ], ...]) と、受け取った時刻
var track_touch = VrmTrackTouchScript.new()
var vmc_touch: Array = []
var vmc_touch_msec: int = -100000
## 手に持つ小物と、手の動きの決まり
var props = VrmPropsScript.new()
var materials: Array = []
var model_meshes: Array[MeshInstance3D] = []

# External / Layered pose & animation hooks
var animation_player = null # VrmaPlayer set in Milestone 3
var procedural_idle = null # ProceduralIdle set in Milestone 3
## 下半身の姿勢 (座る・立つ。core/posture_layer.gd)。普段のモーションの後に、腰と脚を上書きする
var posture_layer = null
var direct_bone_overrides: Dictionary = {} # human_bone -> Quaternion
## 直接指定の効き具合 (0-1)。無いボーンは 1。ポーズをなめらかに出し入れするときに使う
var direct_bone_weights: Dictionary = {} # human_bone -> float
var direct_hips_offset: Vector3 = Vector3.ZERO
var has_direct_hips_offset: bool = false
var vmc_bone_overrides: Dictionary = {} # human_bone -> Quaternion
var vmc_hips_offset: Vector3 = Vector3.ZERO
var has_vmc_hips_offset: bool = false
var vmc_root_rot: Quaternion = Quaternion.IDENTITY
var has_vmc_root_rot: bool = false
var avoid_body_enabled: bool = true
var hand_spring_collide_enabled: bool = true
var last_composed_bones: Dictionary = {}
var last_hips_delta: Vector3 = Vector3.ZERO
var last_effective_expressions: Dictionary = {}

var lookat_world_target: Vector3 = Vector3(0.0, 1.4, 2.0)
## トラッキング中に「カメラ目線」を選んだとき: 目の向きはトラッキングを使わず、LookAt の設定に関係なくカメラを見る
var force_camera_gaze: bool = false
var has_lookat_target: bool = true
var deterministic_time: float = 0.0
var manual_step_only: bool = false


func initialize_subsystems(
	p_path: String,
	p_version: String,
	p_humanoid,
	p_fp,
	p_expr,
	p_lookat,
	p_constraints,
	p_spring,
	p_materials: Array,
	p_meshes: Array[MeshInstance3D] = []
) -> void:
	model_path = p_path
	vrm_version = p_version
	humanoid = p_humanoid
	first_person = p_fp
	expressions = p_expr
	lookat = p_lookat
	constraints = p_constraints
	spring_bone = p_spring
	if spring_bone != null and spring_bone.has_method("set_humanoid"):
		spring_bone.set_humanoid(humanoid)
	materials = p_materials
	model_meshes = p_meshes if not p_meshes.is_empty() else collect_mesh_instances(self)


func _process(delta: float) -> void:
	if manual_step_only:
		return
	step(delta)


## 1 コマの処理の段階ごとの時間 (マイクロ秒)。prof_enabled のときだけ足していく (時間割の書き出しの計測用)
var prof_enabled := false
var prof := {"pose": 0, "lookat_expr": 0, "spring": 0}


## Deterministic single frame update following official VRM 1.0 execution order.
## 表情 (口・まばたき) だけを進める。姿勢・視線・揺れものは計算せず、モーションは時間だけ進める。
## 「重ねる方式」で、覚えた体の絵に口と目を重ねている間に使う
func step_face_only(dt: float) -> void:
	if humanoid == null:
		return
	deterministic_time += dt
	RenderingServer.global_shader_parameter_set("vv_time", deterministic_time)
	if animation_player != null and animation_player.has_method("advance_only"):
		animation_player.advance_only(dt)
	var blink := 0.0
	if procedural_idle != null and procedural_idle.has_method("sample_idle"):
		blink = float(procedural_idle.sample_idle(dt).get("blink_weight", 0.0))
	if expressions != null:
		var expr_res: Dictionary = expressions.update(dt, {}, blink)
		last_effective_expressions = expr_res.get("effective", {}).duplicate()


func step(dt: float) -> void:
	if humanoid == null:
		return
	var _pt0 := Time.get_ticks_usec() if prof_enabled else 0
	deterministic_time += dt

	# Update MToon UV animation uniform deterministically
	RenderingServer.global_shader_parameter_set("vv_time", deterministic_time)

	# 1. Reset pose and compose Animation -> Procedural Idle -> Direct Bone / VMC overrides
	humanoid.reset_to_rest_pose()

	var composed_bones: Dictionary = {} # human_bone -> Quaternion
	var hips_delta: Vector3 = Vector3.ZERO
	var anim_exprs: Dictionary = {}
	var anim_has_lookat := false
	var anim_lookat_target := Vector3.ZERO
	var anim_gaze = null # 動きに入っている目の向き (Quaternion)

	if animation_player != null and animation_player.has_method("sample_pose"):
		var anim_res: Dictionary = animation_player.sample_pose(dt, humanoid)
		var abones: Dictionary = anim_res.get("bones", {})
		for bname in abones.keys():
			composed_bones[bname] = abones[bname]
		hips_delta += anim_res.get("hips_delta", Vector3.ZERO)
		anim_exprs = anim_res.get("expressions", {})
		if anim_res.get("has_lookat", false):
			anim_has_lookat = true
			anim_lookat_target = anim_res.get("lookat_target", Vector3.ZERO)
		anim_gaze = anim_res.get("gaze", null)

	if posture_layer != null:
		var layer_res: Dictionary = posture_layer.sample_layer(dt, humanoid)
		if not layer_res.is_empty():
			var base_playing: bool = animation_player != null and animation_player.playing
			hips_delta = PostureLayerScript.merge_into(composed_bones, hips_delta, layer_res, base_playing)

	var idle_blink_weight := 0.0
	var idle_saccade := Vector3.ZERO
	if procedural_idle != null and procedural_idle.has_method("sample_idle"):
		var idle_res: Dictionary = procedural_idle.sample_idle(dt)
		var ibones: Dictionary = idle_res.get("bones", {})
		for bname in ibones.keys():
			var base_q: Quaternion = composed_bones.get(bname, Quaternion.IDENTITY)
			composed_bones[bname] = (base_q * ibones[bname]).normalized()
		hips_delta += idle_res.get("hips_delta", Vector3.ZERO)
		idle_blink_weight = float(idle_res.get("blink_weight", 0.0))
		idle_saccade = idle_res.get("saccade_offset", Vector3.ZERO)

	for bname in vmc_bone_overrides.keys():
		composed_bones[bname] = vmc_bone_overrides[bname]
	if has_vmc_root_rot:
		var base_hips: Quaternion = composed_bones.get("hips", Quaternion.IDENTITY)
		composed_bones["hips"] = (vmc_root_rot * base_hips).normalized()
	if has_vmc_hips_offset:
		hips_delta = vmc_hips_offset

	for bname in direct_bone_overrides.keys():
		var dq: Quaternion = direct_bone_overrides[bname]
		var dw: float = float(direct_bone_weights.get(bname, 1.0))
		if dw < 0.999:
			dq = (composed_bones.get(bname, Quaternion.IDENTITY) as Quaternion).slerp(dq, clampf(dw, 0.0, 1.0))
		composed_bones[bname] = dq
	if has_direct_hips_offset:
		hips_delta = direct_hips_offset

	for bname in composed_bones.keys():
		humanoid.set_normalized_bone_rotation(str(bname), composed_bones[bname])
	if hips_delta.length_squared() > 1e-10:
		humanoid.set_hips_translation_delta(hips_delta)

	if animation_player != null and animation_player.has_method("get_clip_weights"):
		hand_contact.apply(self, humanoid, animation_player, composed_bones, animation_player.get_clip_weights(), _hand_contact_gain())
	if animation_hand_fix and vmc_bone_overrides.is_empty() and animation_player != null and animation_player.playing:
		var clip_weights: Dictionary = animation_player.get_clip_weights()
		var clear_gain := 1.0
		for cname in clip_weights:
			if VrmHandContactScript.is_contact_clip(cname):
				clear_gain -= float(clip_weights[cname])
		hand_clearance.apply(self, humanoid, composed_bones, dt, clampf(clear_gain, 0.0, 1.0))
	else:
		hand_clearance.reset()

	if avoid_body_enabled and arm_avoidance != null and not vmc_bone_overrides.is_empty():
		arm_avoidance.apply(self, humanoid, spring_bone, composed_bones, dt)
	# トラッキングで触れ合っている手は、埋まり回避の後で寄せる (回避は左右の手を別々の向きへ押すので、先に寄せても崩れる)
	if not vmc_bone_overrides.is_empty() and Time.get_ticks_msec() - vmc_touch_msec < 400:
		track_touch.apply(self, humanoid, composed_bones, vmc_touch, dt)
	else:
		track_touch.reset()
	if props != null and props.is_active():
		var tracked := {
			"left": vmc_bone_overrides.has("leftLowerArm") or vmc_bone_overrides.has("leftHand"),
			"right": vmc_bone_overrides.has("rightLowerArm") or vmc_bone_overrides.has("rightHand"),
		}
		props.apply(self, humanoid, composed_bones, dt, tracked)
	last_hips_delta = hips_delta

	# 2. NodeConstraints
	if constraints != null:
		constraints.update()
		if props != null and props.is_active():
			props.pin_hands(self, humanoid, composed_bones)
	last_composed_bones = composed_bones.duplicate()

	var _pt1 := Time.get_ticks_usec() if prof_enabled else 0
	# 3. LookAt
	var lookat_exprs: Dictionary = {}
	var tracked_eyes := vmc_bone_overrides.has("leftEye") or vmc_bone_overrides.has("rightEye")
	if lookat != null and tracked_eyes:
		# Webカメラ等のトラッキングが目の向きを送っているときは、それを優先する
		lookat_exprs = lookat.apply_tracked_eyes(
			vmc_bone_overrides.get("leftEye", vmc_bone_overrides.get("rightEye", Quaternion.IDENTITY)),
			vmc_bone_overrides.get("rightEye", vmc_bone_overrides.get("leftEye", Quaternion.IDENTITY)))
	elif lookat != null and anim_gaze != null and lookat.mode == "camera" and not force_camera_gaze:
		lookat_exprs = _apply_anim_gaze(anim_gaze, 1.0)
	elif lookat != null:
		anim_gaze = null
		lookat_exprs = _apply_auto_lookat(anim_has_lookat, anim_lookat_target, idle_saccade, 1.0)

	# Merge any VRMA expression channels without clobbering manual expressions
	var mouth_locked: bool = expressions != null and expressions.mouth_locked
	for ename in anim_exprs.keys():
		if mouth_locked and VrmExpressionsScript.MOUTH_SET.has(ename):
			continue  # リップシンクの間は、アニメの口を使わない
		if not lookat_exprs.has(ename):
			lookat_exprs[ename] = anim_exprs[ename]

	# 4. Expressions (morphs, materialColorBinds, textureTransformBinds, overrides)
	if expressions != null:
		var expr_res: Dictionary = expressions.update(dt, lookat_exprs, idle_blink_weight)
		last_effective_expressions = expr_res.get("effective", {}).duplicate()
		# Re-apply bone LookAt attenuated if overrideLookAt blocked/blended eye bones
		var lookat_mul: float = float(expr_res.get("lookat_mul", 1.0))
		if lookat != null and lookat.lookat_type == "bone" and lookat_mul < 0.999 and not tracked_eyes:
			if anim_gaze != null:
				_apply_anim_gaze(anim_gaze, lookat_mul)
			else:
				_apply_auto_lookat(anim_has_lookat, anim_lookat_target, idle_saccade, lookat_mul)
	else:
		last_effective_expressions.clear()

	var _pt2 := Time.get_ticks_usec() if prof_enabled else 0
	# 5. SpringBone
	if spring_bone != null:
		spring_bone.floor_y = global_position.y
		if hand_spring_collide_enabled and arm_avoidance != null and not vmc_bone_overrides.is_empty():
			spring_bone.extra_colliders = arm_avoidance.build_hand_spring_colliders(humanoid)
		else:
			spring_bone.extra_colliders.clear()
		spring_bone.update(dt)
		if arm_avoidance != null:
			arm_avoidance.apply_soft_bust_yield(self, humanoid, spring_bone, composed_bones, dt)
			arm_avoidance.apply_soft_sleeve_yield(self, humanoid, spring_bone, composed_bones, dt)
	if prof_enabled:
		var _pt3 := Time.get_ticks_usec()
		prof["pose"] += _pt1 - _pt0
		prof["lookat_expr"] += _pt2 - _pt1
		prof["spring"] += _pt3 - _pt2


## 両手を合わせる補正の効き具合。腕をトラッキングや直接の指定で動かしているとき・小物を持っているときは効かせない
func _hand_contact_gain() -> float:
	var gain := 1.0
	for s in ["left", "right"]:
		for p in ["Shoulder", "UpperArm", "LowerArm", "Hand"]:
			if vmc_bone_overrides.has(s + p):
				return 0.0
			if direct_bone_overrides.has(s + p):
				gain = minf(gain, 1.0 - clampf(float(direct_bone_weights.get(s + p, 1.0)), 0.0, 1.0))
	if props != null and props.is_active():
		gain *= 1.0 - clampf(props.weight, 0.0, 1.0)
	return gain


func get_model_info() -> Dictionary:
	return {
		"path": model_path,
		"vrm_version": vrm_version,
		"meta": first_person.meta if first_person else {},
		"human_bones": humanoid.get_bone_names() if humanoid else [],
		"expressions": expressions.get_expression_names() if expressions else [],
		"lookat": {
			"type": lookat.lookat_type if lookat else "bone",
			"mode": lookat.mode if lookat else "off",
		},
		"first_person": first_person.first_person_enabled if first_person else false,
		"constraints": constraints.get_summary() if constraints else [],
		"spring_bone": spring_bone.get_stats() if spring_bone else {},
	}


func _apply_auto_lookat(anim_has_lookat: bool, anim_lookat_target: Vector3, idle_saccade: Vector3, mul: float) -> Dictionary:
	lookat.saccade_offset = idle_saccade
	if force_camera_gaze:
		return lookat.compute_and_apply(humanoid, lookat_world_target, true, mul, "camera")
	var tgt := lookat_world_target
	var active := has_lookat_target
	if lookat.mode == "manual":
		tgt = lookat.manual_target
		active = true
	elif anim_has_lookat and lookat.mode != "off":
		tgt = anim_lookat_target
		active = true
	return lookat.compute_and_apply(humanoid, tgt, active, mul)


## 動きに入っている目の向き (頭から見た回転) を、目のボーンか表情に反映する。白目にならない範囲に収める
func _apply_anim_gaze(gaze: Quaternion, mul: float) -> Dictionary:
	var d := gaze * Vector3.BACK
	var yaw := clampf(atan2(d.x, d.z), -deg_to_rad(30.0), deg_to_rad(30.0)) * mul
	var pitch := clampf(asin(clampf(d.y, -1.0, 1.0)), -deg_to_rad(20.0), deg_to_rad(20.0)) * mul
	var q := Quaternion.from_euler(Vector3(-pitch, yaw, 0.0))
	if lookat.lookat_type == "bone":
		humanoid.set_normalized_bone_rotation("leftEye", q)
		humanoid.set_normalized_bone_rotation("rightEye", q)
	return lookat.apply_tracked_eyes(q, q)


func get_approx_bounds() -> AABB:
	var aabb := AABB(Vector3(-0.35, 0.0, -0.35), Vector3(0.7, 1.65, 0.7))
	var first := true
	var meshes: Array[MeshInstance3D] = model_meshes if not model_meshes.is_empty() else collect_mesh_instances(self)
	for mi in meshes:
		if not is_instance_valid(mi) or mi.mesh == null or not mi.visible:
			continue
		var m_aabb := mi.global_transform * mi.get_aabb()
		if first:
			aabb = m_aabb
			first = false
		else:
			aabb = aabb.merge(m_aabb)
	return aabb


static func collect_mesh_instances(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		out.append_array(collect_mesh_instances(c))
	return out
