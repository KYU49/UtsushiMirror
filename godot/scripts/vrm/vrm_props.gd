class_name VrmProps
extends RefCounted

## 手に持つ小物 (マイク・スマホ・コントローラー・飲み物・スタンドマイク) と、手の動きの決まり。
##
## 座標はモデルの中 (VrmRuntime のローカル): +Y が上、+Z がモデルの前、+X がモデルの左 (= 正面から見て画面の右)。
## 手の向きは VRM の正規化された姿勢で考える: 左手は指が +X・手のひらが -Y・親指が +Z (右手は指が -X)。
##
## 小物の 3D モデル (assets/props/*.glb) の決まり: 上が +Y、前 (ラベル・画面・ボタンの面) が +Z、原点が持つ所。
## 小物ごとに「手のひらを当てる点 g・指の向き F・手のひらが向く向き N」を小物の座標で決めておき、
##   小物の置き場所 P から手首の位置と手の向きを出して、腕を 2-Bone IK で合わせる。
## トラッキング中は、手の位置から P を決めたうえで決まり (口は上・画面は目へ・マイクは口へ) に合わせて P を回す。
## トラッキングしていないときは、胸や口の前の決まった所で持つ。

const PROPS := {
	"mic": {"name": "マイク", "scene": "res://assets/props/mic.glb", "kind": "single", "grip": "cylinder", "r": 0.019, "gy": 0.0,
		"curl": 1.25, "thumb": [0.55, 0.55, 0.45], "aim": "mouth"},
	"phone": {"name": "スマホ (片手)", "scene": "res://assets/props/phone.glb", "kind": "single", "grip": "phone",
		"curl": 0.4, "thumb": [0.1, 0.1, 0.05], "aim": "eyes"},
	"phone2": {"name": "スマホ (両手・横持ち)", "scene": "res://assets/props/phone.glb", "kind": "two", "grip": "phone2", "landscape": true,
		"curl": 0.75, "thumb": [0.25, 0.15, 0.1]},
	"controller": {"name": "ゲームのコントローラー", "scene": "res://assets/props/controller.glb", "kind": "two", "grip": "pad",
		"curl": 1.05, "thumb": [0.35, 0.15, 0.15]},
	"coffee": {"name": "コーヒー", "scene": "res://assets/props/coffee.glb", "kind": "single", "grip": "cylinder", "r": 0.038, "gy": -0.005,
		"curl": 0.85, "thumb": [0.4, 0.35, 0.3], "aim": "upright", "top": 0.076},
	"can": {"name": "缶", "scene": "res://assets/props/can.glb", "kind": "single", "grip": "cylinder", "r": 0.033, "gy": -0.005,
		"curl": 0.95, "thumb": [0.45, 0.4, 0.3], "aim": "upright", "top": 0.064},
	"glass": {"name": "コップ", "scene": "res://assets/props/glass.glb", "kind": "single", "grip": "cylinder", "r": 0.036, "gy": -0.008,
		"curl": 0.9, "thumb": [0.45, 0.35, 0.3], "aim": "upright", "top": 0.054},
	"stand_mic": {"name": "スタンドマイク", "scene": "res://assets/props/stand_mic.glb", "kind": "stand",
		"curl": 1.3, "thumb": [0.55, 0.55, 0.45]},
}
const ORDER := ["mic", "stand_mic", "phone", "phone2", "controller", "coffee", "can", "glass"]

var prop_id := ""
var hand := "right"  # 片手で持つものの手 ("right" / "left")
var weight := 0.0     # 0 (持っていない) 〜 1 (持っている)。持ち替えをなめらかにする
var _target_id := ""
var _node: Node3D = null
var _node_id := ""
var _action := ""
var _action_t := 0.0
var _smooth_p := {}   # 手からの小物の置き場所をなめらかにする
var _stand_base := Vector3.INF
var _foot_rest_y := -1.0
var _pole_w := {"left": 0.0, "right": 0.0}


## 小物を持たせる ("" で放す)
func set_prop(id: String, p_hand: String = "") -> bool:
	if id != "" and not PROPS.has(id):
		return false
	if p_hand in ["left", "right"]:
		hand = p_hand
	_target_id = id
	_smooth_p.clear()
	if id != "" and id != prop_id:
		prop_id = id
		weight = 0.0
		_stand_base = Vector3.INF
	return true


func is_active() -> bool:
	return prop_id != "" or weight > 0.0


## 動き: "drink" (飲む。飲み物のとき)
func start_action(name: String) -> bool:
	if prop_id == "" or not PROPS.has(prop_id):
		return false
	if name == "drink" and str(PROPS[prop_id].get("aim", "")) == "upright":
		_action = name
		_action_t = 0.0
		return true
	return false


func state() -> Dictionary:
	return {"prop": _target_id, "hand": hand, "action": _action}


func clear_node() -> void:
	if _node != null and is_instance_valid(_node):
		_node.queue_free()
	_node = null
	_node_id = ""


# ---------------------------------------------------------------------------
## 毎フレーム、トラッキング・アニメーション・めり込み回避のあとに呼ぶ。
## tracked: {"left": bool, "right": bool} その腕がトラッキングで動いているか
func apply(runtime: Node3D, humanoid, composed_bones: Dictionary, dt: float, tracked: Dictionary) -> void:
	if humanoid == null or humanoid.skeleton == null:
		return
	# 持ち替え・放すときの重み
	var goal := 1.0 if _target_id == prop_id and prop_id != "" else 0.0
	weight = move_toward(weight, goal, dt / 0.35)
	if weight <= 0.0 and _target_id != prop_id:
		prop_id = _target_id
		clear_node()
		if prop_id == "":
			return
	if prop_id == "" or not PROPS.has(prop_id):
		return
	var def: Dictionary = PROPS[prop_id]
	_ensure_node(runtime, def)
	if _action != "":
		_action_t += dt
		if _action_t > 3.2:
			_action = ""

	var ctx := _context(runtime, humanoid, composed_bones)
	var kind := str(def.kind)
	var w := _smoothstep(weight)
	if kind == "single":
		_apply_single(runtime, humanoid, composed_bones, dt, tracked, def, ctx, w)
	elif kind == "two":
		_apply_two(runtime, humanoid, composed_bones, dt, tracked, def, ctx, w)
	elif kind == "stand":
		_apply_stand(runtime, humanoid, composed_bones, dt, tracked, def, ctx, w)
	if _node != null:
		_node.visible = weight > 0.02


func _ensure_node(runtime: Node3D, def: Dictionary) -> void:
	if _node != null and is_instance_valid(_node) and _node_id == prop_id and _node.get_parent() == runtime:
		return
	clear_node()
	var sc = load(str(def.scene))
	if sc == null:
		return
	var inst: Node3D = (sc as PackedScene).instantiate()
	inst.name = "Prop"
	var holder := Node3D.new()
	holder.name = "Prop_" + prop_id
	if bool(def.get("landscape", false)):
		# スマホを横に: 上 (+Y) を右 (+X) へ
		inst.rotation = Vector3(0, 0, -PI / 2)
	holder.add_child(inst)
	runtime.add_child(holder)
	_node = holder
	_node_id = prop_id


# ---------------------------------------------------------------------------
# 体の位置・向き

func _context(runtime: Node3D, humanoid, composed: Dictionary) -> Dictionary:
	var root_inv: Transform3D = runtime.global_transform.affine_inverse()
	var q_chest := Quaternion.IDENTITY
	for b in ["hips", "spine", "chest", "upperChest"]:
		if composed.has(b):
			q_chest = (q_chest * (composed[b] as Quaternion)).normalized()
	var q_head := q_chest
	for b in ["neck", "head"]:
		if composed.has(b):
			q_head = (q_head * (composed[b] as Quaternion)).normalized()
	var chest_name := "upperChest" if humanoid.has_bone("upperChest") else ("chest" if humanoid.has_bone("chest") else "spine")
	var chest := _pos(humanoid, root_inv, chest_name)
	var head := _pos(humanoid, root_inv, "head") if humanoid.has_bone("head") else chest + Vector3(0, 0.3, 0)
	var sh_w := 0.33
	if humanoid.has_bone("leftUpperArm") and humanoid.has_bone("rightUpperArm"):
		sh_w = clampf(_pos(humanoid, root_inv, "leftUpperArm").distance_to(_pos(humanoid, root_inv, "rightUpperArm")), 0.18, 0.55)
	var k := sh_w / 0.33
	var fwd: Vector3 = (q_chest * Vector3.FORWARD * -1.0).normalized()  # +Z
	var left: Vector3 = (q_chest * Vector3.RIGHT).normalized()           # +X
	var up: Vector3 = (q_chest * Vector3.UP).normalized()
	var h_fwd: Vector3 = (q_head * Vector3(0, 0, 1)).normalized()
	var h_up: Vector3 = (q_head * Vector3.UP).normalized()
	var mouth := head + h_up * (0.035 * k) + h_fwd * (0.085 * k)
	var eyes := head + h_up * (0.085 * k) + h_fwd * (0.07 * k)
	return {"root_inv": root_inv, "q_chest": q_chest, "chest": chest, "head": head, "k": k,
		"fwd": fwd, "left": left, "up": up, "mouth": mouth, "eyes": eyes, "h_fwd": h_fwd}


static func _pos(humanoid, root_inv: Transform3D, bone: String) -> Vector3:
	return root_inv * humanoid.get_bone_world_transform(bone).origin


## 骨の正規化された「モデルの中での回転」(親からの積)
static func _chain_rot(humanoid, composed: Dictionary, bone: String) -> Quaternion:
	var side := "left" if bone.begins_with("left") else "right"
	var chain := ["hips", "spine", "chest", "upperChest", side + "Shoulder", side + "UpperArm", side + "LowerArm", side + "Hand"]
	var q := Quaternion.IDENTITY
	for b in chain:
		if composed.has(b):
			q = (q * (composed[b] as Quaternion)).normalized()
		if b == bone:
			break
	return q


static func _sgn(side: String) -> float:
	return 1.0 if side == "left" else -1.0


## 手のひらの真ん中 (物に当たる所) の、手首からの位置 (手の正規化された向きで)
static func _palm_local(humanoid, root_inv: Transform3D, side: String) -> Vector3:
	var hand_p := _pos(humanoid, root_inv, side + "Hand")
	var mp := side + "MiddleProximal"
	var L := 0.085
	if humanoid.has_bone(mp):
		L = clampf(hand_p.distance_to(_pos(humanoid, root_inv, mp)), 0.04, 0.14)
	return Vector3(_sgn(side) * 0.55 * L, -0.24 * L, 0.0)


## 小物の座標での「指の向き F・手のひらの向き N」から、小物の中での手の向き (正規化) を作る
static func _hand_basis(side: String, F: Vector3, N: Vector3) -> Basis:
	var yh := -N.normalized()
	var xh := (F.normalized() * _sgn(side))
	xh = (xh - yh * xh.dot(yh)).normalized()
	var zh := xh.cross(yh).normalized()
	return Basis(xh, yh, zh)


## 握り方: {g: 手のひらを当てる点, b: 小物の中での手の向き}
func _grip(def: Dictionary, side: String) -> Dictionary:
	var f := _sgn(side)
	match str(def.grip):
		"cylinder":
			var r := float(def.get("r", 0.02))
			return {"g": Vector3(0, float(def.get("gy", 0.0)), -r), "b": _hand_basis(side, Vector3(f, 0, 0), Vector3(0, 0, 1))}
		"phone":
			return {"g": Vector3(-f * 0.008, -0.028, -0.0062), "b": _hand_basis(side, Vector3(f * 0.85, 0.45, 0), Vector3(0, 0, 1))}
		"pad":
			return {"g": Vector3(-f * 0.064, -0.030, -0.012), "b": _hand_basis(side, Vector3(f * 0.25, -0.3, -1.0), Vector3(f * 0.85, 0.35, 0.0))}
		"phone2":
			return {"g": Vector3(-f * 0.060, -0.010, -0.010), "b": _hand_basis(side, Vector3(f * 0.35, 0.25, -1.0), Vector3(f * 0.8, 0.0, 0.55))}
		"pole":
			return {"g": Vector3(0, 0, -0.0125), "b": _hand_basis(side, Vector3(f, 0, 0), Vector3(0, 0, 1))}
	return {"g": Vector3.ZERO, "b": Basis.IDENTITY}


## 小物の置き場所 P から、手首の位置と手の向き
static func _hand_from_prop(P: Transform3D, grip: Dictionary, palm_local: Vector3) -> Dictionary:
	var qb: Basis = (P.basis * (grip.b as Basis)).orthonormalized()
	var palm: Vector3 = P * (grip.g as Vector3)
	return {"wrist": palm - qb * palm_local, "q": qb.get_rotation_quaternion()}


## 手の位置と向きから、小物の置き場所 P
static func _prop_from_hand(wrist: Vector3, q: Quaternion, grip: Dictionary, palm_local: Vector3) -> Transform3D:
	var hb := Basis(q)
	var pb: Basis = (hb * (grip.b as Basis).inverse()).orthonormalized()
	var palm: Vector3 = wrist + hb * palm_local
	return Transform3D(pb, palm - pb * (grip.g as Vector3))


## Y を a、Z をできるだけ z_hint に向けた向き
static func _basis_yz(a: Vector3, z_hint: Vector3) -> Basis:
	var y := a.normalized()
	var z := z_hint - y * z_hint.dot(y)
	if z.length_squared() < 1e-6:
		z = Vector3(0, 0, 1) - y * y.z
	z = z.normalized()
	return Basis(y.cross(z).normalized(), y, z)


## X を a、Z をできるだけ z_hint に向けた向き
static func _basis_xz(a: Vector3, z_hint: Vector3) -> Basis:
	var x := a.normalized()
	var z := z_hint - x * z_hint.dot(x)
	if z.length_squared() < 1e-6:
		z = Vector3(0, 0, 1)
	z = z.normalized()
	return Basis(x, z.cross(x).normalized(), z)


static func _arc(u: Vector3, v: Vector3) -> Quaternion:
	var a := u.normalized()
	var b := v.normalized()
	var d := a.dot(b)
	if d > 0.99999:
		return Quaternion.IDENTITY
	if d < -0.99999:
		var ax := a.cross(Vector3.UP)
		if ax.length_squared() < 1e-6:
			ax = a.cross(Vector3.RIGHT)
		return Quaternion(ax.normalized(), PI)
	return Quaternion(a.cross(b).normalized(), acos(clampf(d, -1.0, 1.0)))


static func _smoothstep(x: float) -> float:
	var t := clampf(x, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _ss(e0: float, e1: float, x: float) -> float:
	return _smoothstep((x - e0) / (e1 - e0))


## P を、点 pivot を中心に q だけ回す
static func _rotate_about(P: Transform3D, q: Quaternion, pivot: Vector3) -> Transform3D:
	var b := Basis(q)
	return Transform3D((b * P.basis).orthonormalized(), pivot + b * (P.origin - pivot))


# ---------------------------------------------------------------------------
# 片手で持つもの

func _apply_single(runtime: Node3D, humanoid, composed: Dictionary, dt: float, tracked: Dictionary, def: Dictionary, ctx: Dictionary, w: float) -> void:
	var side := hand
	if not (humanoid.has_bone(side + "UpperArm") and humanoid.has_bone(side + "LowerArm") and humanoid.has_bone(side + "Hand")):
		return
	var root_inv: Transform3D = ctx.root_inv
	var grip := _grip(def, side)
	var palm_local := _palm_local(humanoid, root_inv, side)
	var aim := str(def.get("aim", ""))
	var k: float = ctx.k
	var fwd: Vector3 = ctx.fwd
	var up: Vector3 = ctx.up
	var side_v: Vector3 = (ctx.left as Vector3) * _sgn(side)
	var mouth: Vector3 = ctx.mouth
	var P: Transform3D
	var is_tracked := bool(tracked.get(side, false))
	if is_tracked:
		# トラッキング: 今の手から小物の場所を出し、決まりに合わせて手のひらの点を中心に回す
		var wrist := _pos(humanoid, root_inv, side + "Hand")
		var q := _chain_rot(humanoid, composed, side + "Hand")
		P = _prop_from_hand(wrist, q, grip, palm_local)
		var pivot: Vector3 = P * (grip.g as Vector3)
		P = _constrain(P, pivot, aim, def, ctx, 1.0)
		P = _smooth_transform("single", P, dt, 16.0)
	else:
		P = _default_single(def, side, ctx)
		if _action == "drink":
			var s := _drink_curve(_action_t)
			var top := float(def.get("top", 0.07))
			var sip_axis := (up * 0.62 - fwd * 0.78).normalized()
			var sip_origin: Vector3 = mouth + fwd * (0.02 * k) - sip_axis * (top + 0.005) + up * 0.0
			var sip := Transform3D(_basis_yz(sip_axis, fwd), sip_origin)
			P = _lerp_transform(P, sip, s)
	var hd := _hand_from_prop(P, grip, palm_local)
	_solve_arm(runtime, humanoid, composed, side, hd.wrist, hd.q, w, ctx)
	_apply_fingers(humanoid, composed, side, def, w)
	# 実際に届いた手に合わせて小物を置く
	var wrist2 := _pos(humanoid, root_inv, side + "Hand")
	var q2 := _chain_rot(humanoid, composed, side + "Hand")
	var P2 := _prop_from_hand(wrist2, q2, grip, palm_local)
	_place(P2)


func _default_single(def: Dictionary, side: String, ctx: Dictionary) -> Transform3D:
	var k: float = ctx.k
	var fwd: Vector3 = ctx.fwd
	var up: Vector3 = ctx.up
	var side_v: Vector3 = (ctx.left as Vector3) * _sgn(side)
	var chest: Vector3 = ctx.chest
	var mouth: Vector3 = ctx.mouth
	var eyes: Vector3 = ctx.eyes
	match str(def.get("aim", "")):
		"mouth":
			var axis := (up * 0.72 - fwd * 0.69).normalized()
			var head_pt := mouth + fwd * (0.045 * k)
			var origin := head_pt - axis * 0.112
			return Transform3D(_basis_yz(axis, fwd + side_v * 0.3), origin + side_v * (0.01 * k))
		"eyes":
			var o := chest + fwd * (0.27 * k) + up * (0.11 * k) + side_v * (0.06 * k)
			var to_eyes := (eyes - o).normalized()
			# 画面 (+Z) を目へ、上 (+Y) をだいたい上へ
			var y := up - to_eyes * up.dot(to_eyes)
			return Transform3D(Basis(y.cross(to_eyes).normalized(), y.normalized(), to_eyes), o)
		_:
			var o2 := chest + fwd * (0.24 * k) - up * (0.13 * k) + side_v * (0.12 * k)
			return Transform3D(_basis_yz(Vector3.UP, fwd), o2)


## トラッキング中の決まり
func _constrain(P: Transform3D, pivot: Vector3, aim: String, def: Dictionary, ctx: Dictionary, amount: float) -> Transform3D:
	var mouth: Vector3 = ctx.mouth
	var fwd: Vector3 = ctx.fwd
	var k: float = ctx.k
	match aim:
		"upright":
			# 口の近く以外では、飲み口を真上に。口の近くでは顔の方へ傾ける (飲む)
			var top_pt: Vector3 = P * Vector3(0, float(def.get("top", 0.07)), 0)
			var d := top_pt.distance_to(mouth)
			var near := _ss(0.22 * k, 0.09 * k, d)
			var to_face := mouth - top_pt
			to_face.y = 0.0
			to_face = to_face.normalized() if to_face.length_squared() > 1e-6 else -fwd
			var target := Vector3.UP.lerp((Vector3.UP * 0.62 + to_face * 0.78).normalized(), near).normalized()
			return _rotate_about(P, Quaternion.IDENTITY.slerp(_arc(P.basis.y, target), amount), pivot)
		"mouth":
			var d2 := pivot.distance_to(mouth)
			var near2 := _ss(0.5 * k, 0.25 * k, d2) * 0.85
			var target2 := (mouth - pivot).normalized()
			var cur := P.basis.y
			# 遠くでは、マイクの先を少し上へ起こす (手を下ろしても先が下を向かない)
			var far_goal := (cur + Vector3.UP * 0.8).normalized()
			var goal := far_goal.slerp(target2, near2) if far_goal.dot(target2) > -0.95 else far_goal
			return _rotate_about(P, Quaternion.IDENTITY.slerp(_arc(cur, goal), amount), pivot)
		"eyes":
			var eyes: Vector3 = ctx.eyes
			var to_eyes := (eyes - P.origin).normalized()
			return _rotate_about(P, Quaternion.IDENTITY.slerp(_arc(P.basis.z, to_eyes), 0.8 * amount), pivot)
	return P


func _drink_curve(t: float) -> float:
	# 0.8 秒で口へ、1.4 秒そのまま、1.0 秒で戻す
	if t < 0.8:
		return _smoothstep(t / 0.8)
	if t < 2.2:
		return 1.0
	return 1.0 - _smoothstep((t - 2.2) / 1.0)


# ---------------------------------------------------------------------------
# 両手で持つもの (コントローラー・横持ちのスマホ)

func _apply_two(runtime: Node3D, humanoid, composed: Dictionary, dt: float, tracked: Dictionary, def: Dictionary, ctx: Dictionary, w: float) -> void:
	for s in ["left", "right"]:
		if not (humanoid.has_bone(s + "UpperArm") and humanoid.has_bone(s + "LowerArm") and humanoid.has_bone(s + "Hand")):
			return
	var root_inv: Transform3D = ctx.root_inv
	var k: float = ctx.k
	var fwd: Vector3 = ctx.fwd
	var up: Vector3 = ctx.up
	var eyes: Vector3 = ctx.eyes
	var gl := _grip(def, "left")
	var gr := _grip(def, "right")
	var pl := _palm_local(humanoid, root_inv, "left")
	var pr := _palm_local(humanoid, root_inv, "right")
	var right_dir := -(ctx.left as Vector3)
	var center: Vector3
	var x_axis: Vector3
	if bool(tracked.get("left", false)) or bool(tracked.get("right", false)):
		var palms := {}
		for s in ["left", "right"]:
			var wr := _pos(humanoid, root_inv, s + "Hand")
			var q := _chain_rot(humanoid, composed, s + "Hand")
			palms[s] = wr + Basis(q) * (pl if s == "left" else pr)
		# 片方しか動いていないときは、動いている手を基準に
		if bool(tracked.get("left", false)) and bool(tracked.get("right", false)):
			center = ((palms.left as Vector3) + (palms.right as Vector3)) * 0.5
			x_axis = (palms.right as Vector3) - (palms.left as Vector3)
		else:
			var s0 := "left" if bool(tracked.get("left", false)) else "right"
			var half: float = absf((gl.g as Vector3).x)
			center = (palms[s0] as Vector3) + right_dir * (half if s0 == "left" else -half)
			x_axis = right_dir
		if x_axis.length_squared() < 1e-6 or x_axis.normalized().dot(right_dir) < 0.2:
			x_axis = right_dir
	else:
		var tilt_down := 0.10 if str(def.grip) == "pad" else -0.03
		center = (ctx.chest as Vector3) + fwd * (0.31 * k) - up * (tilt_down * k)
		x_axis = right_dir
	var to_eyes := (eyes - center).normalized()
	var B := _basis_xz(x_axis, to_eyes)
	var mid := ((gl.g as Vector3) + (gr.g as Vector3)) * 0.5
	var P := Transform3D(B, center - B * mid)
	if bool(tracked.get("left", false)) or bool(tracked.get("right", false)):
		P = _smooth_transform("two", P, dt, 14.0)
	for s in ["left", "right"]:
		var hd := _hand_from_prop(P, gl if s == "left" else gr, pl if s == "left" else pr)
		_solve_arm(runtime, humanoid, composed, s, hd.wrist, hd.q, w, ctx)
		_apply_fingers(humanoid, composed, s, def, w)
	_place(P)


# ---------------------------------------------------------------------------
# スタンドマイク (床に置く。台の底を足の高さにそろえ、マイクを口へ向ける。手が近づいたら棒・マイクをつかむ)

func _apply_stand(runtime: Node3D, humanoid, composed: Dictionary, dt: float, tracked: Dictionary, def: Dictionary, ctx: Dictionary, w: float) -> void:
	var root_inv: Transform3D = ctx.root_inv
	var k: float = ctx.k
	var mouth: Vector3 = ctx.mouth
	var h_fwd: Vector3 = ctx.h_fwd
	var fwd_h := Vector3(h_fwd.x, 0.0, h_fwd.z)
	fwd_h = fwd_h.normalized() if fwd_h.length_squared() > 1e-4 else Vector3(0, 0, 1)
	var body_fwd := Vector3((ctx.fwd as Vector3).x, 0.0, (ctx.fwd as Vector3).z)
	body_fwd = body_fwd.normalized() if body_fwd.length_squared() > 1e-4 else Vector3(0, 0, 1)
	# 床の高さ = 足の骨の今の高さ - 立ったときの足の骨の高さ
	if _foot_rest_y < 0.0:
		_foot_rest_y = _rest_foot_height(humanoid, runtime)
	var floor_y := 0.0
	var feet: Array = []
	for b in ["leftFoot", "rightFoot"]:
		if humanoid.has_bone(b):
			feet.append(_pos(humanoid, root_inv, b))
	if not feet.is_empty():
		var lowest := 1e9
		var mid := Vector3.ZERO
		for p in feet:
			lowest = minf(lowest, (p as Vector3).y)
			mid += p
		floor_y = minf(lowest - _foot_rest_y, 0.0) if _foot_rest_y > 0.0 else 0.0
	var base_goal := Vector3(mouth.x, floor_y, mouth.z) + body_fwd * (0.26 * k)
	if _stand_base == Vector3.INF:
		_stand_base = base_goal
	else:
		var a := 1.0 - exp(-dt * 4.0)
		_stand_base = _stand_base.lerp(base_goal, a)
		_stand_base.y = floor_y
	var pivot := Vector3(_stand_base.x, mouth.y - 0.12 * k, _stand_base.z)
	var mic_dir := (mouth - pivot).normalized()
	var pole_len := maxf(pivot.y - _stand_base.y, 0.3)
	if _node != null:
		_node.transform = Transform3D(Basis.looking_at(-body_fwd, Vector3.UP), _stand_base)
		var inst := _node.get_node_or_null("Prop")
		if inst != null:
			var pole := inst.get_node_or_null("Pole") as Node3D
			var head := inst.get_node_or_null("Head") as Node3D
			if pole != null:
				pole.scale = Vector3(1, pole_len, 1)
			if head != null:
				var inv_b := _node.transform.basis.inverse()
				head.position = Vector3(0, pole_len, 0)
				head.basis = inv_b * _basis_yz(mic_dir, -body_fwd)
	# 手: トラッキング中に棒やマイクに近づいたら、つかむ
	var pole_top := pivot
	var pole_low := Vector3(pivot.x, _stand_base.y + pole_len * 0.45, pivot.z)
	var mic_a := pivot + mic_dir * 0.03
	var mic_b := pivot + mic_dir * 0.12
	for s in ["left", "right"]:
		if not bool(tracked.get(s, false)) or not humanoid.has_bone(s + "Hand"):
			_pole_w[s] = 0.0
			continue
		var pl := _palm_local(humanoid, root_inv, s)
		var wr := _pos(humanoid, root_inv, s + "Hand")
		var q := _chain_rot(humanoid, composed, s + "Hand")
		var palm := wr + Basis(q) * pl
		var c_pole := _closest_seg(palm, pole_low, pole_top)
		var c_mic := _closest_seg(palm, mic_a, mic_b)
		var on_mic := palm.distance_to(c_mic) < palm.distance_to(c_pole)
		var c := c_mic if on_mic else c_pole
		var axis := mic_dir if on_mic else Vector3.UP
		var r := 0.019 if on_mic else 0.0105
		var d := palm.distance_to(c)
		var goal_w := _ss(0.16 * k, 0.07 * k, d)
		_pole_w[s] = lerpf(float(_pole_w[s]), goal_w, 1.0 - exp(-dt * 10.0))
		var pw: float = float(_pole_w[s]) * w
		if pw < 0.01:
			continue
		var toward := palm - c
		toward = toward - axis * toward.dot(axis)
		if toward.length_squared() < 1e-6:
			toward = -body_fwd
		# 棒の座標: Y が棒の向き、-Z が手の側
		var Bp := _basis_yz(axis, -toward.normalized())
		var grip := {"g": Vector3(0, 0, -r), "b": _hand_basis(s, Vector3(_sgn(s), 0, 0), Vector3(0, 0, 1))}
		var Pp := Transform3D(Bp, c)
		var hd := _hand_from_prop(Pp, grip, pl)
		_solve_arm(runtime, humanoid, composed, s, hd.wrist, hd.q, pw, ctx)
		_apply_fingers(humanoid, composed, s, def, pw)


func _rest_foot_height(humanoid, runtime: Node3D) -> float:
	var skel: Skeleton3D = humanoid.skeleton
	var best := -1.0
	for b in ["leftFoot", "rightFoot"]:
		var i: int = humanoid.get_bone_idx(b)
		if i < 0:
			continue
		var p: Vector3 = runtime.global_transform.affine_inverse() * (skel.global_transform * skel.get_bone_global_rest(i).origin)
		best = p.y if best < 0.0 else minf(best, p.y)
	return best


static func _closest_seg(p: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-8), 0.0, 1.0)
	return a + ab * t


# ---------------------------------------------------------------------------
# 置く・なめらかにする

func _place(P: Transform3D) -> void:
	if _node == null:
		return
	_node.transform = P


func _smooth_transform(key: String, P: Transform3D, dt: float, speed: float) -> Transform3D:
	if not _smooth_p.has(key):
		_smooth_p[key] = P
		return P
	var prev: Transform3D = _smooth_p[key]
	var a := 1.0 - exp(-dt * speed) if dt > 0.0 else 1.0
	var out := _lerp_transform(prev, P, a)
	_smooth_p[key] = out
	return out


static func _lerp_transform(a: Transform3D, b: Transform3D, t: float) -> Transform3D:
	var qa := a.basis.orthonormalized().get_rotation_quaternion()
	var qb := b.basis.orthonormalized().get_rotation_quaternion()
	return Transform3D(Basis(qa.slerp(qb, t)), a.origin.lerp(b.origin, t))


# ---------------------------------------------------------------------------
# 腕の IK と指

## 肩から手首までを 2-Bone IK で wrist へ。手の向きを q_hand に。w で今の姿勢と混ぜる
func _solve_arm(runtime: Node3D, humanoid, composed: Dictionary, side: String, wrist_goal: Vector3, q_hand_goal: Quaternion, w: float, ctx: Dictionary) -> void:
	if w <= 0.001:
		return
	var root_inv: Transform3D = ctx.root_inv
	var up_name := side + "UpperArm"
	var lo_name := side + "LowerArm"
	var hd_name := side + "Hand"
	var sh := _pos(humanoid, root_inv, up_name)
	var el := _pos(humanoid, root_inv, lo_name)
	var wr := _pos(humanoid, root_inv, hd_name)
	var lu := sh.distance_to(el)
	var ll := el.distance_to(wr)
	if lu < 0.03 or ll < 0.03:
		return
	var q_parent := _chain_rot(humanoid, composed, side + "Shoulder") if humanoid.has_bone(side + "Shoulder") else _chain_rot(humanoid, composed, "upperChest")
	if not humanoid.has_bone(side + "Shoulder"):
		q_parent = Quaternion.IDENTITY
		for b in ["hips", "spine", "chest", "upperChest"]:
			if composed.has(b):
				q_parent = (q_parent * (composed[b] as Quaternion)).normalized()
	var q_up_w: Quaternion = (q_parent * (composed.get(up_name, Quaternion.IDENTITY) as Quaternion)).normalized()
	var q_lo_w: Quaternion = (q_up_w * (composed.get(lo_name, Quaternion.IDENTITY) as Quaternion)).normalized()
	var q_hd_w: Quaternion = (q_lo_w * (composed.get(hd_name, Quaternion.IDENTITY) as Quaternion)).normalized()

	var goal := wr.lerp(wrist_goal, w)
	var rel := goal - sh
	var dist := clampf(rel.length(), maxf(0.05, absf(lu - ll) + 0.01), (lu + ll) * 0.999)
	var n := rel.normalized() if rel.length_squared() > 1e-8 else (el - sh).normalized()
	# 肘の向き: 今の肘の向きを基にし、体の外・下へ少し寄せて、ねじれの反転を防ぐ
	var sign_v := _sgn(side)
	var pole := (el - sh) + (ctx.left as Vector3) * (sign_v * 0.15 * lu) - (ctx.up as Vector3) * (0.25 * lu)
	var b := pole - n * pole.dot(n)
	if b.length_squared() < 1e-6:
		b = Vector3(sign_v * 0.3, -1.0, -0.2) - n * n.dot(Vector3(sign_v * 0.3, -1.0, -0.2))
	b = b.normalized()
	var cos_a := clampf((lu * lu + dist * dist - ll * ll) / (2.0 * lu * dist), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var new_el := sh + n * (cos_a * lu) + b * (sin_a * lu)
	var new_wr := sh + n * dist
	var dq_u := _arc(el - sh, new_el - sh)
	var dq_l := _arc(wr - el, new_wr - new_el)
	var new_up_w := (dq_u * q_up_w).normalized()
	var new_lo_w := (dq_l * q_lo_w).normalized()
	var new_hd_w := q_hd_w.slerp(q_hand_goal, w).normalized()
	var up_local := (q_parent.inverse() * new_up_w).normalized()
	var lo_local := (new_up_w.inverse() * new_lo_w).normalized()
	var hd_local := (new_lo_w.inverse() * new_hd_w).normalized()
	composed[up_name] = up_local
	composed[lo_name] = lo_local
	composed[hd_name] = hd_local
	humanoid.set_normalized_bone_rotation(up_name, up_local)
	humanoid.set_normalized_bone_rotation(lo_name, lo_local)
	humanoid.set_normalized_bone_rotation(hd_name, hd_local)


const FINGERS := ["Index", "Middle", "Ring", "Little"]


## 握りの形に指を曲げる (トラッキングの指より優先)
func _apply_fingers(humanoid, composed: Dictionary, side: String, def: Dictionary, w: float) -> void:
	if w <= 0.001:
		return
	var f := _sgn(side)
	var a := float(def.get("curl", 1.0))
	var z_axis := Vector3(0, 0, 1)
	var spread := {"Index": 0.06, "Middle": 0.0, "Ring": -0.05, "Little": -0.11}
	for fn in FINGERS:
		var mult := {"Index": 0.92, "Middle": 1.0, "Ring": 1.04, "Little": 1.08}[fn] as float
		var parts := [[side + fn + "Proximal", 0.95], [side + fn + "Intermediate", 1.1], [side + fn + "Distal", 0.75]]
		for pi in parts.size():
			var bname: String = parts[pi][0]
			if not humanoid.has_bone(bname):
				continue
			var ang: float = a * float(parts[pi][1]) * mult
			var q := Quaternion(z_axis, -f * ang)
			if pi == 0:
				q = (Quaternion(Vector3.UP, f * float(spread[fn])) * q).normalized()
			var cur: Quaternion = composed.get(bname, Quaternion.IDENTITY)
			var out := cur.slerp(q, w).normalized()
			composed[bname] = out
			humanoid.set_normalized_bone_rotation(bname, out)
	# 親指: 手のひらの側へ曲げる (軸は親指の向きと手のひらの向きから)
	var th: Array = def.get("thumb", [0.4, 0.4, 0.3])
	var axis := Vector3(0.8, 0.0, -0.6 * f).normalized()
	var names := [side + "ThumbMetacarpal", side + "ThumbProximal", side + "ThumbDistal"]
	for i in names.size():
		var bname2: String = names[i]
		if not humanoid.has_bone(bname2):
			continue
		var q2 := Quaternion(axis, float(th[i]))
		var cur2: Quaternion = composed.get(bname2, Quaternion.IDENTITY)
		var out2 := cur2.slerp(q2, w).normalized()
		composed[bname2] = out2
		humanoid.set_normalized_bone_rotation(bname2, out2)
