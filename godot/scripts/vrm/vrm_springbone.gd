class_name VrmSpringBone
extends RefCounted

## Official VRMC_springBone-1.0 + VRMC_springBone_extended_collider + VRMC_springBone_limit
## Time-step-invariant exponential Verlet integration solver with substep parent/collider
## interpolation, quadratic air drag, multi-pass collider resolution with surface slide,
## midpoint/floor collision, scale awareness, hierarchical chain sorting, and organic wind.

const REF_DT := 1.0 / 60.0
const FIXED_SUBSTEP := 1.0 / 120.0
const MAX_ACCUM_DT := 0.1
const MAX_SUBSTEPS := 6
const AIR_DRAG_QUAD := 0.22
const VIRTUAL_TAIL_LENGTH := 0.07

var colliders: Array = [] # Array[ColliderDef]
var extra_colliders: Array = [] # Array[ColliderDef] (ワールド空間 w_p0/w_p1 指定の外部コライダー)
var collider_groups: Array = [] # Array[Array[int]]
var springs: Array = [] # Array[SpringChain] (preserves VRM JSON definition order)
var _ordered_springs: Array = [] # Array[SpringChain] (sorted by bone depth for parent-before-child stepping)
var external_wind: Vector3 = Vector3.ZERO
var gravity_scale: float = 1.0
var stiffness_scale: float = 1.0
var drag_scale: float = 1.0
var inertia_scale: float = 1.0
var tip_flexibility: float = 0.0
var wind_turbulence: float = 0.35
var floor_collision_enabled: bool = false
var floor_y: float = 0.0
var enabled: bool = true

var _wind_time: float = 0.0
var _left_arm_bone_indices: Dictionary = {} # bone_idx -> true
var _right_arm_bone_indices: Dictionary = {} # bone_idx -> true
var _left_arm_gltf_nodes: Dictionary = {} # gltf_node_idx -> true
var _right_arm_gltf_nodes: Dictionary = {} # gltf_node_idx -> true
var _gltf_parent_map: Dictionary = {} # gltf_node_idx -> parent_gltf_node_idx
var _arm_skeleton: Skeleton3D = null


class ColliderDef:
	var node_ref: Dictionary
	var shape: String # "sphere" | "capsule" | "sphereInside" | "capsuleInside" | "plane"
	var offset: Vector3 = Vector3.ZERO
	var tail: Vector3 = Vector3.ZERO
	var radius: float = 0.05
	var normal: Vector3 = Vector3.UP
	var w_p0: Vector3 = Vector3.ZERO
	var w_p1: Vector3 = Vector3.ZERO
	var w_normal: Vector3 = Vector3.UP
	var w_radius: float = 0.0
	var prev_w_p0: Vector3 = Vector3.ZERO
	var prev_w_p1: Vector3 = Vector3.ZERO
	var prev_w_normal: Vector3 = Vector3.UP
	var cur_w_p0: Vector3 = Vector3.ZERO
	var cur_w_p1: Vector3 = Vector3.ZERO
	var cur_w_normal: Vector3 = Vector3.UP
	var has_prev_world: bool = false
	var source_side: String = "" # "" | "left" | "right"
	var source_bone_idx: int = -1


class JointState:
	var node_ref: Dictionary
	var parent_ref: Dictionary
	var has_parent: bool = false
	var gltf_node_idx: int = -1
	var rest_local_rot: Quaternion = Quaternion.IDENTITY
	var rest_local_pos: Vector3 = Vector3.ZERO
	var rest_local_scale: Vector3 = Vector3.ONE
	var hit_radius: float = 0.0
	var stiffness: float = 1.0
	var gravity_power: float = 0.0
	var gravity_dir: Vector3 = Vector3.DOWN
	var drag_force: float = 0.5
	var limit_type: String = "none" # "none" | "cone" | "hinge"
	var limit_offset: Quaternion = Quaternion.IDENTITY
	var limit_angle: float = PI
	var limit_angle_min: float = -PI
	var limit_angle_max: float = PI

	# Runtime Verlet state in center space
	var bone_axis_local: Vector3 = Vector3.DOWN
	var bone_length: float = 0.1
	var current_tail: Vector3 = Vector3.ZERO
	var prev_tail: Vector3 = Vector3.ZERO
	var vel_center: Vector3 = Vector3.ZERO
	var prev_head_center: Vector3 = Vector3.ZERO
	var has_prev_head: bool = false
	var last_local_rot: Quaternion = Quaternion.IDENTITY
	var has_last_local_rot: bool = false
	var initialized: bool = false


class SpringChain:
	var name: String = ""
	var has_center: bool = false
	var center_ref: Dictionary
	var joints: Array = [] # Array[JointState]
	var collider_indices: Array[int] = []
	var owner_side: String = "" # "" | "left" | "right"
	var is_bust: bool = false
	var depth: int = 0
	var wind_phase: float = 0.0
	var root_parent_is_spring: bool = false
	var prev_center_xf: Transform3D = Transform3D.IDENTITY
	var cur_center_xf: Transform3D = Transform3D.IDENTITY
	var prev_root_parent_xf: Transform3D = Transform3D.IDENTITY
	var cur_root_parent_xf: Transform3D = Transform3D.IDENTITY
	var has_prev_xf: bool = false
	var prev_center_vel: Vector3 = Vector3.ZERO
	var frame_center_accel: Vector3 = Vector3.ZERO
	var has_prev_center_kin: bool = false


func setup(gltf_json: Dictionary, node_map: Dictionary) -> void:
	colliders.clear()
	collider_groups.clear()
	springs.clear()
	_ordered_springs.clear()
	_wind_time = 0.0
	_left_arm_bone_indices.clear()
	_right_arm_bone_indices.clear()
	_left_arm_gltf_nodes.clear()
	_right_arm_gltf_nodes.clear()
	_gltf_parent_map.clear()
	_arm_skeleton = null

	var jnodes_init: Array = gltf_json.get("nodes", [])
	for ni in range(jnodes_init.size()):
		var jn: Dictionary = jnodes_init[ni]
		for ch in jn.get("children", []):
			_gltf_parent_map[int(ch)] = ni

	var exts: Dictionary = gltf_json.get("extensions", {})
	var human_bones: Dictionary = exts.get("VRMC_vrm", {}).get("humanoid", {}).get("humanBones", {})
	for bname in ["leftUpperArm", "leftLowerArm", "leftHand"]:
		if human_bones.has(bname):
			var gi: int = int(human_bones[bname].get("node", -1))
			if gi >= 0:
				_left_arm_gltf_nodes[gi] = true
				if node_map.has(gi) and node_map[gi].get("type", "") == "bone":
					_left_arm_bone_indices[int(node_map[gi]["bone_idx"])] = true
					_arm_skeleton = node_map[gi]["skeleton"]
	for bname in ["rightUpperArm", "rightLowerArm", "rightHand"]:
		if human_bones.has(bname):
			var gi: int = int(human_bones[bname].get("node", -1))
			if gi >= 0:
				_right_arm_gltf_nodes[gi] = true
				if node_map.has(gi) and node_map[gi].get("type", "") == "bone":
					_right_arm_bone_indices[int(node_map[gi]["bone_idx"])] = true
					_arm_skeleton = node_map[gi]["skeleton"]

	if not exts.has("VRMC_springBone"):
		return
	var sb: Dictionary = exts["VRMC_springBone"]

	for raw_col in sb.get("colliders", []):
		var gnode: int = int(raw_col.get("node", -1))
		if not node_map.has(gnode):
			colliders.append(null)
			continue
		var cdef := ColliderDef.new()
		cdef.node_ref = node_map[gnode]
		var shape: Dictionary = raw_col.get("shape", {})
		var c_exts: Dictionary = raw_col.get("extensions", {})
		if c_exts.has("VRMC_springBone_extended_collider"):
			shape = c_exts["VRMC_springBone_extended_collider"].get("shape", shape)

		if shape.has("sphere"):
			var s: Dictionary = shape["sphere"]
			cdef.shape = "sphereInside" if bool(s.get("inside", false)) else "sphere"
			cdef.offset = _arr3(s.get("offset", [0, 0, 0]))
			cdef.radius = float(s.get("radius", 0.05))
		elif shape.has("capsule"):
			var cp: Dictionary = shape["capsule"]
			cdef.shape = "capsuleInside" if bool(cp.get("inside", false)) else "capsule"
			cdef.offset = _arr3(cp.get("offset", [0, 0, 0]))
			cdef.tail = _arr3(cp.get("tail", [0, 0, 0]))
			cdef.radius = float(cp.get("radius", 0.05))
		elif shape.has("sphereInside"):
			var si: Dictionary = shape["sphereInside"]
			cdef.shape = "sphereInside"
			cdef.offset = _arr3(si.get("offset", [0, 0, 0]))
			cdef.radius = float(si.get("radius", 0.05))
		elif shape.has("capsuleInside"):
			var ci: Dictionary = shape["capsuleInside"]
			cdef.shape = "capsuleInside"
			cdef.offset = _arr3(ci.get("offset", [0, 0, 0]))
			cdef.tail = _arr3(ci.get("tail", [0, 0, 0]))
			cdef.radius = float(ci.get("radius", 0.05))
		elif shape.has("plane"):
			var pl: Dictionary = shape["plane"]
			cdef.shape = "plane"
			cdef.offset = _arr3(pl.get("offset", [0, 0, 0]))
			var pl_n := _arr3(pl.get("normal", [0, 1, 0]))
			cdef.normal = pl_n.normalized() if pl_n.length_squared() > 1e-8 else Vector3.UP
		else:
			cdef.shape = "sphere"
			cdef.radius = 0.0
		colliders.append(cdef)

	for grp in sb.get("colliderGroups", []):
		var list: Array[int] = []
		for ci in grp.get("colliders", []):
			list.append(int(ci))
		collider_groups.append(list)

	var jnodes: Array = gltf_json.get("nodes", [])
	var spring_gltf_nodes: Dictionary = {}
	for raw_sp in sb.get("springs", []):
		var raw_joints: Array = raw_sp.get("joints", [])
		if raw_joints.is_empty():
			continue

		var chain := SpringChain.new()
		chain.name = str(raw_sp.get("name", "spring"))
		var center_node: int = int(raw_sp.get("center", -1))
		if center_node >= 0 and node_map.has(center_node):
			chain.has_center = true
			chain.center_ref = node_map[center_node]

		for cg_idx in raw_sp.get("colliderGroups", []):
			var g: int = int(cg_idx)
			if g >= 0 and g < collider_groups.size():
				for col_idx in collider_groups[g]:
					if col_idx >= 0 and col_idx < colliders.size() and colliders[col_idx] != null:
						if not chain.collider_indices.has(col_idx):
							chain.collider_indices.append(col_idx)

		if raw_joints.size() == 1:
			var rj_single: Dictionary = raw_joints[0]
			var gnode_s: int = int(rj_single.get("node", -1))
			if node_map.has(gnode_s):
				var js_single := _build_joint_state(rj_single, gnode_s, jnodes, node_map)
				var vlen: float = float(rj_single.get("virtualTailLength", VIRTUAL_TAIL_LENGTH))
				js_single.bone_length = maxf(vlen, 0.005)
				if js_single.rest_local_pos.length_squared() > 1e-8:
					js_single.bone_axis_local = js_single.rest_local_pos.normalized()
				else:
					js_single.bone_axis_local = Vector3.DOWN
				chain.joints.append(js_single)
				spring_gltf_nodes[gnode_s] = true
		else:
			for j_i in range(raw_joints.size() - 1):
				var rj: Dictionary = raw_joints[j_i]
				var next_rj: Dictionary = raw_joints[j_i + 1]
				var gnode: int = int(rj.get("node", -1))
				var next_gnode: int = int(next_rj.get("node", -1))
				if not node_map.has(gnode) or not node_map.has(next_gnode):
					continue

				var js := _build_joint_state(rj, gnode, jnodes, node_map)
				var next_rest_pos: Vector3 = _get_rest_local_pos(node_map[next_gnode])
				js.bone_length = maxf(next_rest_pos.length(), 0.001)
				js.bone_axis_local = (next_rest_pos / js.bone_length) if next_rest_pos.length_squared() > 1e-8 else Vector3.DOWN
				chain.joints.append(js)
				spring_gltf_nodes[gnode] = true

		if not chain.joints.is_empty():
			chain.depth = _compute_joint_depth(chain.joints[0])
			springs.append(chain)

	# Keep `springs` in original VRM JSON order for external index compatibility;
	# execute physics in parent-before-child order via `_ordered_springs`.
	_ordered_springs = springs.duplicate()
	_ordered_springs.sort_custom(func(a: SpringChain, b: SpringChain) -> bool:
		return a.depth < b.depth
	)

	for idx in range(springs.size()):
		var chain: SpringChain = springs[idx]
		chain.wind_phase = float(idx) * 1.61803398875 * TAU
		var js0: JointState = chain.joints[0]
		chain.root_parent_is_spring = _is_ref_in_spring_set(js0.parent_ref, js0.gltf_node_idx, spring_gltf_nodes)

	_classify_chains()
	reset_state()


func _build_joint_state(rj: Dictionary, gnode: int, jnodes: Array, node_map: Dictionary) -> JointState:
	var js := JointState.new()
	js.node_ref = node_map[gnode]
	js.gltf_node_idx = gnode
	var parent_ref := _get_parent_ref(js.node_ref, jnodes, gnode, node_map)
	js.has_parent = not parent_ref.is_empty()
	js.parent_ref = parent_ref
	js.rest_local_rot = _get_rest_local_rot(js.node_ref)
	js.rest_local_pos = _get_rest_local_pos(js.node_ref)
	js.rest_local_scale = _get_rest_local_scale(js.node_ref)
	js.last_local_rot = js.rest_local_rot
	js.hit_radius = float(rj.get("hitRadius", 0.0))
	js.stiffness = float(rj.get("stiffness", 1.0))
	js.gravity_power = float(rj.get("gravityPower", 0.0))
	js.gravity_dir = _arr3(rj.get("gravityDir", [0.0, -1.0, 0.0]))
	if js.gravity_dir.length_squared() < 1e-6:
		js.gravity_dir = Vector3.DOWN
	else:
		js.gravity_dir = js.gravity_dir.normalized()
	js.drag_force = clampf(float(rj.get("dragForce", 0.5)), 0.0, 1.0)

	# Optional VRMC_springBone_limit extension
	var j_exts: Dictionary = rj.get("extensions", {})
	if j_exts.has("VRMC_springBone_limit"):
		var lim: Dictionary = j_exts["VRMC_springBone_limit"]
		if lim.has("cone"):
			var cone: Dictionary = lim["cone"]
			js.limit_type = "cone"
			js.limit_angle = float(cone.get("angle", PI))
			js.limit_offset = _arr_quat(cone.get("rotation", [0, 0, 0, 1]))
		elif lim.has("hinge"):
			var h: Dictionary = lim["hinge"]
			js.limit_type = "hinge"
			js.limit_angle_min = float(h.get("minAngle", -PI))
			js.limit_angle_max = float(h.get("maxAngle", PI))
			js.limit_offset = _arr_quat(h.get("rotation", [0, 0, 0, 1]))
	return js


func _is_ref_in_spring_set(parent_ref: Dictionary, child_gltf_idx: int, spring_gltf_nodes: Dictionary) -> bool:
	if _gltf_parent_map.has(child_gltf_idx):
		var p_gltf: int = int(_gltf_parent_map[child_gltf_idx])
		if spring_gltf_nodes.has(p_gltf):
			return true
	if parent_ref.is_empty():
		return false
	for sc: SpringChain in springs:
		for js: JointState in sc.joints:
			if _same_node_ref(js.node_ref, parent_ref):
				return true
	return false


func _compute_joint_depth(js: JointState) -> int:
	if js.node_ref.get("type", "") == "bone":
		var skel: Skeleton3D = js.node_ref["skeleton"]
		var cur: int = int(js.node_ref["bone_idx"])
		var d := 0
		while cur >= 0 and d < 256:
			cur = skel.get_bone_parent(cur)
			d += 1
		return d
	var cur_g: int = js.gltf_node_idx
	var d_g := 0
	while _gltf_parent_map.has(cur_g) and d_g < 256:
		cur_g = int(_gltf_parent_map[cur_g])
		d_g += 1
	return d_g


func set_humanoid(humanoid) -> void:
	if humanoid == null:
		return
	if humanoid.skeleton != null:
		_arm_skeleton = humanoid.skeleton
	var l_map: Dictionary = {}
	var r_map: Dictionary = {}
	for bname in ["leftUpperArm", "leftLowerArm", "leftHand"]:
		var idx: int = humanoid.get_bone_idx(bname)
		if idx >= 0:
			l_map[idx] = true
	for bname in ["rightUpperArm", "rightLowerArm", "rightHand"]:
		var idx: int = humanoid.get_bone_idx(bname)
		if idx >= 0:
			r_map[idx] = true
	if not l_map.is_empty():
		_left_arm_bone_indices = l_map
	if not r_map.is_empty():
		_right_arm_bone_indices = r_map
	_classify_chains()


func _classify_chains() -> void:
	for chain: SpringChain in springs:
		chain.owner_side = _detect_chain_arm_side(chain)
		chain.is_bust = _detect_chain_is_bust(chain)


func _classify_bone_side(skel: Skeleton3D, bone_idx: int) -> String:
	if skel == null or bone_idx < 0:
		return ""
	if _arm_skeleton != null and skel != _arm_skeleton:
		return ""
	var cur := bone_idx
	var guard := 0
	while cur >= 0 and guard < 256:
		if _left_arm_bone_indices.has(cur):
			return "left"
		if _right_arm_bone_indices.has(cur):
			return "right"
		cur = skel.get_bone_parent(cur)
		guard += 1
	return ""


func _detect_chain_arm_side(chain: SpringChain) -> String:
	if chain.joints.is_empty():
		return ""
	var js: JointState = chain.joints[0]
	var ref: Dictionary = js.node_ref
	if ref.get("type", "") == "bone":
		var side := _classify_bone_side(ref.get("skeleton", null) as Skeleton3D, int(ref.get("bone_idx", -1)))
		if side != "":
			return side
	var cur_g: int = js.gltf_node_idx
	var guard := 0
	while cur_g >= 0 and guard < 256:
		if _left_arm_gltf_nodes.has(cur_g):
			return "left"
		if _right_arm_gltf_nodes.has(cur_g):
			return "right"
		if not _gltf_parent_map.has(cur_g):
			break
		cur_g = int(_gltf_parent_map[cur_g])
		guard += 1
	return ""


static func _is_bust_label(raw_name: String) -> bool:
	var s := raw_name.to_lower()
	if s == "":
		return false
	for acc in ["ribbon", "tie", "scarf", "collar", "brooch", "charm", "neck", "hair", "skirt", "sleeve", "bell", "リボン", "ネクタイ", "襟"]:
		if s.contains(acc):
			return false
	for kw in ["bust", "breast", "mune", "oppai", "boob", "胸"]:
		if s.contains(kw):
			return true
	return false


func _detect_chain_is_bust(chain: SpringChain) -> bool:
	if chain.owner_side != "":
		return false
	if _is_bust_label(chain.name):
		return true
	for js: JointState in chain.joints:
		var ref: Dictionary = js.node_ref
		if ref.get("type", "") == "bone":
			var skel: Skeleton3D = ref.get("skeleton", null)
			var b_idx: int = int(ref.get("bone_idx", -1))
			if skel != null and b_idx >= 0 and _is_bust_label(skel.get_bone_name(b_idx)):
				return true
		elif ref.get("type", "") == "node":
			var n: Node = ref.get("node", null)
			if is_instance_valid(n) and _is_bust_label(n.name):
				return true
	return false


func _should_apply_extra_collider(chain: SpringChain, cdef: ColliderDef) -> bool:
	if cdef == null or chain.is_bust:
		return false
	var ex_side := cdef.source_side
	if ex_side == "" and cdef.source_bone_idx >= 0 and _arm_skeleton != null:
		ex_side = _classify_bone_side(_arm_skeleton, cdef.source_bone_idx)
	if chain.owner_side != "" and ex_side != "" and chain.owner_side == ex_side:
		return false
	return true


func _apply_collider_to_tail(cdef: ColliderDef, tail_world: Vector3, head_world: Vector3, hit_radius: float, bone_length: float) -> Vector3:
	var pushed := _resolve_collider(cdef, tail_world, hit_radius)
	if pushed != tail_world:
		var d_w := pushed - head_world
		if d_w.length_squared() > 1e-10:
			return head_world + d_w.normalized() * bone_length
	return tail_world


func reset_state() -> void:
	_wind_time = 0.0
	for i in range(colliders.size()):
		var cdef: ColliderDef = colliders[i]
		if cdef != null:
			cdef.has_prev_world = false
			cdef.w_radius = cdef.radius
	for chain: SpringChain in springs:
		chain.has_prev_xf = false
		chain.prev_center_vel = Vector3.ZERO
		chain.frame_center_accel = Vector3.ZERO
		chain.has_prev_center_kin = false
		var center_inv := _get_center_transform(chain).affine_inverse()
		for js: JointState in chain.joints:
			var world_xf := _get_world_transform(js.node_ref)
			var tail_world := world_xf * (js.bone_axis_local * js.bone_length)
			var tail_center := center_inv * tail_world
			js.current_tail = tail_center
			js.prev_tail = tail_center
			js.vel_center = Vector3.ZERO
			js.prev_head_center = Vector3.ZERO
			js.has_prev_head = false
			js.last_local_rot = js.rest_local_rot
			js.has_last_local_rot = false
			js.initialized = true


func _apply_cached_rotations() -> void:
	for chain: SpringChain in springs:
		for js: JointState in chain.joints:
			if js.has_last_local_rot:
				_set_local_rot(js.node_ref, js.last_local_rot)


func update(dt: float) -> void:
	if not enabled or springs.is_empty():
		return
	var clamped_dt := clampf(dt, 0.0, MAX_ACCUM_DT)
	if clamped_dt <= 1e-6:
		_apply_cached_rotations()
		return

	_capture_frame_colliders()
	_capture_frame_chains(clamped_dt)

	var substeps := clampi(int(ceil(clamped_dt / FIXED_SUBSTEP)), 1, MAX_SUBSTEPS)
	var sub_dt := clamped_dt / float(substeps)

	for s in range(substeps):
		var t := float(s + 1) / float(substeps)
		_wind_time += sub_dt
		_interpolate_colliders(t)
		_step_once(sub_dt, t, s == substeps - 1)

	_commit_frame_state()


func _capture_frame_colliders() -> void:
	for i in range(colliders.size()):
		var cdef: ColliderDef = colliders[i]
		if cdef == null:
			continue
		var c_xf := _get_world_transform(cdef.node_ref)
		var col_scale := maxf(_uniform_scale(c_xf.basis), 1e-4)
		cdef.w_radius = cdef.radius * col_scale
		cdef.cur_w_p0 = c_xf * cdef.offset
		if cdef.shape == "capsule" or cdef.shape == "capsuleInside":
			cdef.cur_w_p1 = c_xf * cdef.tail
		elif cdef.shape == "plane":
			var n := c_xf.basis.orthonormalized() * cdef.normal
			cdef.cur_w_normal = n.normalized() if n.length_squared() > 1e-8 else Vector3.UP
		if not cdef.has_prev_world:
			cdef.prev_w_p0 = cdef.cur_w_p0
			cdef.prev_w_p1 = cdef.cur_w_p1
			cdef.prev_w_normal = cdef.cur_w_normal
			cdef.has_prev_world = true


func _interpolate_colliders(t: float) -> void:
	for i in range(colliders.size()):
		var cdef: ColliderDef = colliders[i]
		if cdef == null:
			continue
		if t >= 0.9999:
			cdef.w_p0 = cdef.cur_w_p0
			cdef.w_p1 = cdef.cur_w_p1
			cdef.w_normal = cdef.cur_w_normal
		else:
			cdef.w_p0 = cdef.prev_w_p0.lerp(cdef.cur_w_p0, t)
			if cdef.shape == "capsule" or cdef.shape == "capsuleInside":
				cdef.w_p1 = cdef.prev_w_p1.lerp(cdef.cur_w_p1, t)
			elif cdef.shape == "plane":
				var n := cdef.prev_w_normal.lerp(cdef.cur_w_normal, t)
				cdef.w_normal = n.normalized() if n.length_squared() > 1e-8 else cdef.cur_w_normal


func _capture_frame_chains(frame_dt: float) -> void:
	for chain: SpringChain in _ordered_springs:
		chain.cur_center_xf = _get_center_transform(chain)
		var js0: JointState = chain.joints[0]
		chain.cur_root_parent_xf = _get_parent_world_transform(js0)
		chain.frame_center_accel = Vector3.ZERO
		if not chain.has_prev_xf:
			chain.prev_center_xf = chain.cur_center_xf
			chain.prev_root_parent_xf = chain.cur_root_parent_xf
			chain.has_prev_xf = true
			chain.prev_center_vel = Vector3.ZERO
			chain.has_prev_center_kin = false
		else:
			var root_scale := maxf(_uniform_scale(chain.cur_root_parent_xf.basis), 1e-4)
			var jump_threshold := 0.35 * root_scale
			var root_jump := chain.cur_root_parent_xf.origin.distance_to(chain.prev_root_parent_xf.origin)
			if root_jump > jump_threshold:
				var damp := clampf(jump_threshold / root_jump, 0.0, 0.5)
				chain.prev_center_xf = chain.cur_center_xf
				chain.prev_root_parent_xf = chain.cur_root_parent_xf
				chain.prev_center_vel = Vector3.ZERO
				chain.has_prev_center_kin = false
				for js: JointState in chain.joints:
					js.vel_center *= damp
					js.prev_tail = js.current_tail
					js.has_prev_head = false
			elif chain.has_center and frame_dt > 1e-5:
				var c_vel := (chain.cur_center_xf.origin - chain.prev_center_xf.origin) / frame_dt
				if chain.has_prev_center_kin:
					var c_acc := (c_vel - chain.prev_center_vel) / frame_dt
					if c_acc.length() > 12.0:
						c_acc = c_acc.normalized() * 12.0
					chain.frame_center_accel = c_acc
				chain.prev_center_vel = c_vel
				chain.has_prev_center_kin = true


func _commit_frame_state() -> void:
	for i in range(colliders.size()):
		var cdef: ColliderDef = colliders[i]
		if cdef == null:
			continue
		cdef.prev_w_p0 = cdef.cur_w_p0
		cdef.prev_w_p1 = cdef.cur_w_p1
		cdef.prev_w_normal = cdef.cur_w_normal
		cdef.has_prev_world = true
	for chain: SpringChain in _ordered_springs:
		chain.prev_center_xf = chain.cur_center_xf
		chain.prev_root_parent_xf = chain.cur_root_parent_xf
		chain.has_prev_xf = true


func _step_once(dt: float, interp_t: float, _is_last_step: bool) -> void:
	for chain: SpringChain in _ordered_springs:
		var center_xf := chain.cur_center_xf if interp_t >= 0.9999 else _lerp_transform(chain.prev_center_xf, chain.cur_center_xf, interp_t)
		var center_inv := center_xf.affine_inverse()
		var center_scale := maxf(_uniform_scale(center_xf.basis), 1e-4)
		var center_inv_basis := center_inv.basis.orthonormalized()
		var center_inv_rot := center_inv_basis.get_rotation_quaternion()

		var chain_has_extra := false
		if not extra_colliders.is_empty() and not chain.is_bust:
			for ec in extra_colliders:
				if _should_apply_extra_collider(chain, ec as ColliderDef):
					chain_has_extra = true
					break

		var root_interp_xf := chain.cur_root_parent_xf if (chain.root_parent_is_spring or interp_t >= 0.9999) else _lerp_transform(chain.prev_root_parent_xf, chain.cur_root_parent_xf, interp_t)
		var prev_joint_world_xf := Transform3D.IDENTITY
		var joint_count := chain.joints.size()
		var eff_tip_flex := clampf(tip_flexibility, 0.0, 1.0) * (0.25 if chain.is_bust else 1.0)
		var eff_inertia := 1.0 + (clampf(inertia_scale, 0.3, 2.5) - 1.0) * (0.40 if chain.is_bust else 1.0)
		var center_inertia_world := Vector3.ZERO
		if chain.has_center and absf(eff_inertia - 1.0) > 1e-4:
			center_inertia_world = -chain.frame_center_accel * clampf((eff_inertia - 1.0) * 0.08, -0.05, 0.12)

		for j_idx in range(joint_count):
			var js: JointState = chain.joints[j_idx]
			var u := float(j_idx) / float(joint_count - 1) if joint_count > 1 else 0.5
			var stiff_grad := lerpf(1.0, 1.0 - 0.65 * eff_tip_flex, u)
			var drag_grad := lerpf(1.0, 1.0 - 0.45 * eff_tip_flex, u)
			var grav_grad := lerpf(1.0 - 0.15 * eff_tip_flex, 1.0 + 0.30 * eff_tip_flex, u)

			var parent_world_xf: Transform3D
			if j_idx == 0:
				parent_world_xf = _get_parent_world_transform(js) if chain.root_parent_is_spring else root_interp_xf
			else:
				var prev_js: JointState = chain.joints[j_idx - 1]
				if js.has_parent and _same_node_ref(js.parent_ref, prev_js.node_ref):
					parent_world_xf = prev_joint_world_xf
				else:
					parent_world_xf = _get_parent_world_transform(js)

			var bone_scale := maxf(_uniform_scale(parent_world_xf.basis), 1e-4)
			var scaled_len := js.bone_length * bone_scale
			var scaled_len_center := scaled_len / center_scale
			var scaled_hit_r := js.hit_radius * bone_scale

			var head_world := parent_world_xf * js.rest_local_pos
			var head_center := center_inv * head_world

			if not js.initialized:
				var init_tail_world := _get_world_transform(js.node_ref) * (js.bone_axis_local * js.bone_length)
				js.current_tail = center_inv * init_tail_world
				js.prev_tail = js.current_tail
				js.vel_center = Vector3.ZERO
				js.prev_head_center = head_center
				js.has_prev_head = true
				js.initialized = true

			var parent_rot_world := parent_world_xf.basis.orthonormalized().get_rotation_quaternion()
			var rest_rot_world := (parent_rot_world * js.rest_local_rot).normalized()
			var world_bone_axis := (rest_rot_world * js.bone_axis_local).normalized()
			var center_bone_axis := (center_inv_basis * world_bone_axis).normalized()

			# Soft-remap extreme per-model authored constants only when scaling down or flexing tips;
			# at default (scales=1.0, tip_flexibility=0.0) this matches the exact authored values.
			var base_stiff := js.stiffness if stiffness_scale >= 0.999 else lerpf(minf(js.stiffness, 1.2), js.stiffness, clampf(stiffness_scale, 0.0, 1.0))
			var eff_stiff := base_stiff * stiffness_scale * stiff_grad
			var base_drag := js.drag_force if drag_scale >= 0.999 else lerpf(minf(js.drag_force, 0.55), js.drag_force, clampf(drag_scale, 0.0, 1.0))
			var drag_min := 0.015 if (drag_scale < 0.999 or eff_tip_flex > 0.001) else 0.0
			var drag_eff := clampf(base_drag * drag_scale * drag_grad, drag_min, 1.0)
			var base_grav := js.gravity_power
			if not chain.is_bust and gravity_scale > 1.05 and base_grav < 0.15:
				base_grav = maxf(base_grav, 0.12 * clampf((gravity_scale - 1.0) / 0.8, 0.0, 1.0))
			var eff_grav := base_grav * gravity_scale * grav_grad

			# Analytical exponential-decay Verlet integration (invariant to substep dt, matches VRM 1.0 60Hz behavior)
			var r := 0.0 if drag_eff >= 0.9999 else pow(1.0 - drag_eff, dt / REF_DT)
			var force_to_vel: float
			if drag_eff < 1e-4:
				force_to_vel = dt / REF_DT
			elif drag_eff >= 0.9999:
				force_to_vel = 1.0
			else:
				force_to_vel = (1.0 - r) / drag_eff

			var wind_world := _sample_wind(head_world, chain.wind_phase, _wind_time)
			var force_scale := bone_scale / center_scale
			var stiffness_vec := center_bone_axis * (eff_stiff * force_scale)
			var ext_world := (js.gravity_dir * eff_grav + wind_world + center_inertia_world) * bone_scale
			var ext_center := (center_inv_basis * ext_world) / center_scale
			var f_center := stiffness_vec + ext_center

			var speed := js.vel_center.length()
			var quad_damp := 1.0 / (1.0 + AIR_DRAG_QUAD * speed * dt)
			var v_next := js.vel_center * (r * quad_damp) + f_center * force_to_vel
			var max_speed := maxf(scaled_len_center * 28.0, 3.0 / center_scale)
			if js.has_prev_head and absf(eff_inertia - 1.0) > 1e-4 and drag_eff < 0.9999:
				var head_vel := (head_center - js.prev_head_center) / dt
				var inertia_dv := -head_vel * ((eff_inertia - 1.0) * 0.70)
				var max_dv := max_speed * 0.55
				var dv_len := inertia_dv.length()
				if dv_len > max_dv:
					inertia_dv *= (max_dv / dv_len)
				v_next += inertia_dv
			js.prev_head_center = head_center
			js.has_prev_head = true
			var v_len := v_next.length()
			if v_len > max_speed:
				v_next *= (max_speed / v_len)

			var next_tail := js.current_tail + v_next * dt

			# Length constraint
			var dir := next_tail - head_center
			if dir.length_squared() < 1e-10:
				dir = center_bone_axis
			else:
				dir = dir.normalized()
			next_tail = head_center + dir * scaled_len_center

			var pre_col_tail := next_tail
			var had_collision := false

			# World-space colliders:
			# 1) extra_colliders (手・前腕) -> 2) VRM固有コライダー中間点補助 -> 3) VRM固有コライダー2パス(体幹・頭最優先) -> 4) 床
			var need_floor := floor_collision_enabled and not chain.is_bust
			if chain_has_extra or not chain.collider_indices.is_empty() or need_floor:
				var tail_world := center_xf * next_tail
				var tail_before := tail_world

				if chain_has_extra:
					for ec in extra_colliders:
						var cdef_ex: ColliderDef = ec
						if not _should_apply_extra_collider(chain, cdef_ex):
							continue
						tail_world = _apply_collider_to_tail(cdef_ex, tail_world, head_world, scaled_hit_r, scaled_len)

				# Midpoint check prevents long bones from slicing through shoulders/thighs
				if scaled_len >= 0.05 and not chain.collider_indices.is_empty():
					var mid_world := head_world.lerp(tail_world, 0.5)
					var mid_pushed := mid_world
					var mid_hit_r := scaled_hit_r * 0.7
					for col_idx in chain.collider_indices:
						var cdef_mid: ColliderDef = colliders[col_idx]
						if cdef_mid == null or cdef_mid.shape == "plane" or cdef_mid.shape == "sphereInside" or cdef_mid.shape == "capsuleInside":
							continue
						mid_pushed = _resolve_collider(cdef_mid, mid_pushed, mid_hit_r)
					if mid_pushed.distance_squared_to(mid_world) > 1e-10:
						var d_mid := mid_pushed - head_world
						if d_mid.length_squared() > 1e-10:
							tail_world = head_world + d_mid.normalized() * scaled_len

				# Multi-pass VRM collider resolution (up to 3 passes, exits early if converged; final priority)
				if not chain.collider_indices.is_empty():
					for _pass in range(3):
						var pass_hit := false
						for col_idx in chain.collider_indices:
							var cdef: ColliderDef = colliders[col_idx]
							if cdef == null:
								continue
							var next_tw := _apply_collider_to_tail(cdef, tail_world, head_world, scaled_hit_r, scaled_len)
							if next_tw.distance_squared_to(tail_world) > 1e-10:
								tail_world = next_tw
								pass_hit = true
						if not pass_hit:
							break

				if need_floor:
					var min_y := floor_y + scaled_hit_r
					if tail_world.y < min_y:
						var dy := head_world.y - min_y
						var h_vec := Vector3(tail_world.x - head_world.x, 0.0, tail_world.z - head_world.z)
						if h_vec.length_squared() < 1e-8:
							var axis_h := Vector3(world_bone_axis.x, 0.0, world_bone_axis.z)
							h_vec = axis_h if axis_h.length_squared() > 1e-8 else Vector3(0.0, 0.0, 1.0)
						var h_dir := h_vec.normalized()
						if dy >= 0.0 and dy < scaled_len:
							var horiz_r := sqrt(maxf(0.0, scaled_len * scaled_len - dy * dy))
							tail_world = Vector3(head_world.x, min_y, head_world.z) + h_dir * horiz_r
						elif dy < 0.0:
							tail_world = head_world + h_dir * scaled_len

				if tail_world.distance_squared_to(tail_before) > 1e-10:
					had_collision = true
				next_tail = center_inv * tail_world

			# Optional joint angle limit (cone / hinge)
			if js.limit_type != "none":
				next_tail = _apply_joint_limit(js, head_center, next_tail, center_inv_rot, rest_rot_world, scaled_len_center)

			# Velocity update with surface-slide damping on collision
			var actual_vel := (next_tail - js.current_tail) / dt
			if had_collision and drag_eff < 0.9999:
				var push_vec := next_tail - pre_col_tail
				if push_vec.length_squared() > 1e-12:
					var n_col := push_vec.normalized()
					var v_n := actual_vel.dot(n_col)
					var v_t := actual_vel - n_col * v_n
					actual_vel = v_t * 0.88 + n_col * (v_n * 0.25 if v_n > 0.0 else v_n)
			js.vel_center = Vector3.ZERO if drag_eff >= 0.9999 else actual_vel
			js.prev_tail = js.current_tail
			js.current_tail = next_tail

			# Apply bone local rotation so bone_axis_local points from head -> next_tail
			var final_tail_world := center_xf * next_tail
			var target_dir_world := (final_tail_world - head_world)
			if target_dir_world.length_squared() < 1e-10:
				target_dir_world = world_bone_axis
			else:
				target_dir_world = target_dir_world.normalized()
			var delta_world := _shortest_arc(world_bone_axis, target_dir_world)
			var target_world_rot := (delta_world * rest_rot_world).normalized()
			var local_rot := (parent_rot_world.inverse() * target_world_rot).normalized()
			js.last_local_rot = local_rot
			js.has_last_local_rot = true
			_set_local_rot(js.node_ref, local_rot)

			var cur_basis := Basis(target_world_rot).scaled(Vector3(bone_scale, bone_scale, bone_scale) * js.rest_local_scale)
			prev_joint_world_xf = Transform3D(cur_basis, head_world)


func _sample_wind(head_world: Vector3, chain_phase: float, t: float) -> Vector3:
	var w_sq := external_wind.length_squared()
	if w_sq < 1e-8:
		return Vector3.ZERO
	var turb := clampf(wind_turbulence, 0.0, 1.0)
	if turb <= 1e-4:
		return external_wind

	var sp := head_world.x * 2.1 + head_world.y * 1.4 + head_world.z * 1.9 + chain_phase
	var gust := sin(t * 1.7 + sp * 0.35) * 0.6 + sin(t * 3.1 + sp * 0.75 + 1.2) * 0.4
	var ripple := sin(t * 5.3 + sp * 1.4 + 2.4)
	var mag_mul := maxf(0.2, 1.0 + turb * (0.38 * gust + 0.16 * ripple))

	var w_mag := sqrt(w_sq)
	var w_dir := external_wind / w_mag
	var ref_up := Vector3.UP if absf(w_dir.y) < 0.92 else Vector3.RIGHT
	var side_a := w_dir.cross(ref_up).normalized()
	var side_b := w_dir.cross(side_a).normalized()
	var sway_a := sin(t * 2.3 + sp * 0.9) * 0.65 + sin(t * 4.7 + sp * 1.7) * 0.35
	var sway_b := cos(t * 1.9 + sp * 1.1 + 0.7) * 0.65 + sin(t * 3.9 + sp * 1.5) * 0.35
	return external_wind * mag_mul + (side_a * sway_a + side_b * sway_b) * (w_mag * turb * 0.28)


func _resolve_collider(cdef: ColliderDef, tail_world: Vector3, hit_radius: float) -> Vector3:
	var col_r := cdef.w_radius if cdef.w_radius > 0.0 else cdef.radius
	match cdef.shape:
		"sphere":
			var center := cdef.w_p0
			var r := col_r + hit_radius
			var d := tail_world - center
			var dist := d.length()
			if dist < r and dist > 1e-6:
				return center + (d / dist) * r
			elif dist <= 1e-6 and r > 0.0:
				return center + Vector3.UP * r
		"sphereInside":
			var center := cdef.w_p0
			var r := maxf(col_r - hit_radius, 0.0)
			var d := tail_world - center
			var dist := d.length()
			if dist > r and dist > 1e-6:
				return center + (d / dist) * r
		"capsule":
			var closest := _closest_point_segment(tail_world, cdef.w_p0, cdef.w_p1)
			var r := col_r + hit_radius
			var d := tail_world - closest
			var dist := d.length()
			if dist < r and dist > 1e-6:
				return closest + (d / dist) * r
			elif dist <= 1e-6 and r > 0.0:
				return closest + Vector3.UP * r
		"capsuleInside":
			var closest := _closest_point_segment(tail_world, cdef.w_p0, cdef.w_p1)
			var r := maxf(col_r - hit_radius, 0.0)
			var d := tail_world - closest
			var dist := d.length()
			if dist > r and dist > 1e-6:
				return closest + (d / dist) * r
		"plane":
			var p := cdef.w_p0
			var n := cdef.w_normal
			var signed_dist := (tail_world - p).dot(n)
			if signed_dist < hit_radius:
				return tail_world + n * (hit_radius - signed_dist)
	return tail_world


func _apply_joint_limit(
	js: JointState,
	head_center: Vector3,
	tail_center: Vector3,
	center_inv_rot: Quaternion,
	rest_rot_world: Quaternion,
	bone_len_center: float
) -> Vector3:
	var dir_raw := tail_center - head_center
	if dir_raw.length_squared() < 1e-10:
		return tail_center
	var dir_center := dir_raw.normalized()
	var limit_frame_world := (rest_rot_world * js.limit_offset).normalized()
	var limit_frame_center := (center_inv_rot * limit_frame_world).normalized()
	var ref_dir := (limit_frame_center * js.bone_axis_local).normalized()

	if js.limit_type == "cone":
		var dot_v := clampf(ref_dir.dot(dir_center), -1.0, 1.0)
		var ang := acos(dot_v)
		if ang > js.limit_angle and ang > 1e-5:
			var axis := ref_dir.cross(dir_center)
			if axis.length_squared() < 1e-8:
				axis = Vector3.UP
			else:
				axis = axis.normalized()
			var clamped_dir := Quaternion(axis, js.limit_angle) * ref_dir
			return head_center + clamped_dir.normalized() * bone_len_center
	elif js.limit_type == "hinge":
		var dir_local := (limit_frame_center.inverse() * dir_center).normalized()
		# Hinge rotates in X-Y plane around Z axis of limit frame
		var xy_base := Vector2(js.bone_axis_local.x, js.bone_axis_local.y)
		if xy_base.length_squared() < 1e-6:
			return tail_center
		var base_ang := atan2(xy_base.y, xy_base.x)
		var cur_ang := atan2(dir_local.y, dir_local.x) if (dir_local.x * dir_local.x + dir_local.y * dir_local.y) >= 1e-8 else base_ang
		var rel_ang := wrapf(cur_ang - base_ang, -PI, PI)
		var clamped := clampf(rel_ang, js.limit_angle_min, js.limit_angle_max)
		var target_local := Vector3(cos(base_ang + clamped), sin(base_ang + clamped), 0.0).normalized()
		var target_center := (limit_frame_center * target_local).normalized()
		return head_center + target_center * bone_len_center
	return tail_center


func get_stats() -> Dictionary:
	return {
		"colliders": colliders.size(),
		"springs": springs.size(),
		"enabled": enabled,
		"wind": [external_wind.x, external_wind.y, external_wind.z],
		"drag_scale": drag_scale,
		"inertia_scale": inertia_scale,
		"tip_flexibility": tip_flexibility,
		"wind_turbulence": wind_turbulence,
		"floor_collision": floor_collision_enabled,
	}


static func _uniform_scale(b: Basis) -> float:
	var sx := b.x.length()
	var sy := b.y.length()
	var sz := b.z.length()
	return (sx + sy + sz) / 3.0


static func _lerp_transform(a: Transform3D, b: Transform3D, t: float) -> Transform3D:
	var origin := a.origin.lerp(b.origin, t)
	var qa := a.basis.orthonormalized().get_rotation_quaternion()
	var qb := b.basis.orthonormalized().get_rotation_quaternion()
	var q := qa.slerp(qb, t).normalized()
	var sa := a.basis.get_scale()
	var sb := b.basis.get_scale()
	var sc := sa.lerp(sb, t)
	return Transform3D(Basis(q).scaled(sc), origin)


static func _same_node_ref(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	if a.get("type", "") != b.get("type", ""):
		return false
	if a.get("type", "") == "bone":
		return a.get("skeleton", null) == b.get("skeleton", null) and int(a.get("bone_idx", -1)) == int(b.get("bone_idx", -2))
	return a.get("node", null) == b.get("node", null)


static func _closest_point_segment(p: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var ab := b - a
	var denom := ab.length_squared()
	if denom < 1e-10:
		return a
	var t := clampf((p - a).dot(ab) / denom, 0.0, 1.0)
	return a + ab * t


static func _shortest_arc(from_v: Vector3, to_v: Vector3) -> Quaternion:
	var d := clampf(from_v.dot(to_v), -1.0, 1.0)
	if d > 0.999999:
		return Quaternion.IDENTITY
	if d < -0.999999:
		var ortho := from_v.cross(Vector3.UP)
		if ortho.length_squared() < 1e-6:
			ortho = from_v.cross(Vector3.RIGHT)
		return Quaternion(ortho.normalized(), PI)
	return Quaternion(from_v.cross(to_v).normalized(), acos(d))


func _get_center_transform(chain: SpringChain) -> Transform3D:
	if chain.has_center:
		return _get_world_transform(chain.center_ref)
	return Transform3D.IDENTITY


func _get_parent_world_transform(js: JointState) -> Transform3D:
	if js.has_parent:
		return _get_world_transform(js.parent_ref)
	if js.node_ref["type"] == "bone":
		var skel: Skeleton3D = js.node_ref["skeleton"]
		return _safe_global_transform(skel)
	var n: Node3D = js.node_ref["node"]
	var p := n.get_parent()
	if p is Node3D:
		return _safe_global_transform(p as Node3D)
	return Transform3D.IDENTITY


static func _get_parent_ref(ref: Dictionary, _jnodes: Array, _gnode: int, _node_map: Dictionary) -> Dictionary:
	if ref["type"] == "bone":
		var skel: Skeleton3D = ref["skeleton"]
		var p_idx: int = skel.get_bone_parent(ref["bone_idx"])
		if p_idx >= 0:
			return {"type": "bone", "skeleton": skel, "bone_idx": p_idx}
		return {}
	return {}


static func _safe_global_transform(n: Node3D) -> Transform3D:
	if not is_instance_valid(n):
		return Transform3D.IDENTITY
	if n.is_inside_tree():
		return n.global_transform
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur is Node3D:
		xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


static func _get_world_transform(ref: Dictionary) -> Transform3D:
	if ref.is_empty():
		return Transform3D.IDENTITY
	if ref["type"] == "bone":
		var skel: Skeleton3D = ref["skeleton"]
		return _safe_global_transform(skel) * skel.get_bone_global_pose(ref["bone_idx"])
	var n: Node3D = ref["node"]
	return _safe_global_transform(n)


static func _get_rest_local_rot(ref: Dictionary) -> Quaternion:
	if ref["type"] == "bone":
		var skel: Skeleton3D = ref["skeleton"]
		return skel.get_bone_rest(ref["bone_idx"]).basis.orthonormalized().get_rotation_quaternion()
	var xf: Transform3D = ref["rest_local"]
	return xf.basis.orthonormalized().get_rotation_quaternion()


static func _get_rest_local_pos(ref: Dictionary) -> Vector3:
	if ref["type"] == "bone":
		var skel: Skeleton3D = ref["skeleton"]
		return skel.get_bone_rest(ref["bone_idx"]).origin
	var xf: Transform3D = ref["rest_local"]
	return xf.origin


static func _get_rest_local_scale(ref: Dictionary) -> Vector3:
	if ref["type"] == "bone":
		var skel: Skeleton3D = ref["skeleton"]
		return skel.get_bone_rest(ref["bone_idx"]).basis.get_scale()
	var xf: Transform3D = ref["rest_local"]
	return xf.basis.get_scale()


static func _set_local_rot(ref: Dictionary, q: Quaternion) -> void:
	if ref["type"] == "bone":
		var skel: Skeleton3D = ref["skeleton"]
		skel.set_bone_pose_rotation(ref["bone_idx"], q.normalized())
	else:
		var n: Node3D = ref["node"]
		var sc := n.transform.basis.get_scale()
		n.transform = Transform3D(Basis(q.normalized()).scaled(sc), n.transform.origin)


static func _arr3(a: Variant) -> Vector3:
	if typeof(a) == TYPE_ARRAY and a.size() >= 3:
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO


static func _arr_quat(a: Variant) -> Quaternion:
	if typeof(a) == TYPE_ARRAY and a.size() >= 4:
		return Quaternion(float(a[0]), float(a[1]), float(a[2]), float(a[3])).normalized()
	return Quaternion.IDENTITY
