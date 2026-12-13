class_name VrmHandClearance
extends RefCounted
## アニメーションの再生中に、手が体や服に埋まるのを直す (「手の位置を補正」)。
## 動きは関節の角度だけを写すので、体型や服の厚みが違うと、腰に当てた手などが中に入る。
## モデルの体と服の外側の形 (高さと向きごとの、中心からの距離) を基本の姿勢で測っておき、
## 手と前腕がその内側に入った分だけ外へ出す。指先は体の面に沿わせる。埋まっていない手は動かさない。

const Contact := preload("res://scripts/vrm/vrm_hand_contact.gd")
const BODY := ["hips", "spine", "chest", "upperChest", "leftUpperLeg", "rightUpperLeg"]
const SIDES := ["left", "right"]
const DIRS := 36          # 体のまわりを分ける数
const STEP := 0.02        # 高さの刻み (m)
const WRIST_PAD := 0.024  # 手首・手の甲・指先・前腕の太さの半分 (肩幅 0.26 m のとき)
const PALM_PAD := 0.016
const TIP_PAD := 0.010
const ARM_PAD := 0.030
const MAX_TURN := deg_to_rad(55.0)  # 指先を沿わせるために手首を曲げてよい角度
const RATE := 14.0

var _rows: Array = []     # 高さごとの PackedFloat32Array (DIRS 個の半径)
var _y0 := 0.0
var _axis_z := 0.0
var _k := 1.0
var _ready := false
var _contact := Contact.new()  # 手首を動かす計算を使う
var _push := {"left": Vector3.ZERO, "right": Vector3.ZERO}
var _turn := {"left": Quaternion.IDENTITY, "right": Quaternion.IDENTITY}


func reset() -> void:
	for s in SIDES:
		_push[s] = Vector3.ZERO
		_turn[s] = Quaternion.IDENTITY


## gain: 効き具合 (拍手・祈るのように両手を合わせる動きでは 0)
func apply(runtime: Node3D, humanoid, composed: Dictionary, dt: float, gain: float = 1.0) -> void:
	if humanoid == null or humanoid.skeleton == null or composed.is_empty():
		return
	if not _ready:
		_ready = true
		_measure(runtime, humanoid)
	if _rows.is_empty():
		return
	var inv := runtime.global_transform.affine_inverse()
	var low := _to_rest(humanoid, inv, "hips")
	var high := _to_rest(humanoid, inv, "upperChest" if humanoid.has_bone("upperChest") else "chest") if humanoid.has_bone("chest") else low
	var y_low: float = _rest_pos(humanoid, "hips").y
	var y_high: float = _rest_pos(humanoid, "chest").y if humanoid.has_bone("chest") else y_low + 0.2
	var alpha := 1.0 - exp(-dt * RATE) if dt > 0.0 else 1.0
	for s in SIDES:
		if not (humanoid.has_bone(s + "UpperArm") and humanoid.has_bone(s + "LowerArm") and humanoid.has_bone(s + "Hand")) or not composed.has(s + "UpperArm"):
			continue
		var el := Contact._pos(humanoid, inv, s + "LowerArm")
		var wr := Contact._pos(humanoid, inv, s + "Hand")
		var mid := Contact._pos(humanoid, inv, s + "MiddleProximal") if humanoid.has_bone(s + "MiddleProximal") else wr + (wr - el) * 0.3
		var tip := Contact._pos(humanoid, inv, s + "MiddleDistal") if humanoid.has_bone(s + "MiddleDistal") else wr + (mid - wr) * 1.8
		tip += (tip - mid) * 0.35
		var out := func(p: Vector3, pad: float) -> Vector3: return _clear(p, pad * _k, low, high, y_low, y_high, 1.0 if s == "left" else -1.0)

		# 手首: 前腕・手首・手の甲が外へ出る所まで動かす
		var push := Vector3.ZERO
		for _i in 3:
			push += out.call(wr + push, WRIST_PAD)
			push += out.call(el.lerp(wr, 0.7) + push * 0.7, ARM_PAD)
		var hand := tip - wr
		var turn := Quaternion.IDENTITY
		for _i in 3:
			var goal := hand.normalized() if hand.length_squared() > 1e-8 else Vector3.ZERO
			if goal == Vector3.ZERO:
				break
			var now := turn * hand
			var want: Vector3 = now + out.call(wr + push + now, TIP_PAD) + out.call(wr + push + now * 0.5, PALM_PAD)
			if want.distance_squared_to(now) < 1e-8 or want.normalized().dot(now.normalized()) < -0.99:
				break
			turn = (Quaternion(now.normalized(), want.normalized()) * turn).normalized()
		var ang := turn.get_angle()
		if ang > PI:
			turn = -turn
			ang = turn.get_angle()
		if ang > MAX_TURN:
			turn = Quaternion.IDENTITY.slerp(turn, MAX_TURN / ang)
		# 曲げきっても指の付け根や指先が残る分は、手ごと外へ出す
		push += out.call(wr + push + turn * (mid - wr), PALM_PAD)
		push += out.call(wr + push + turn * hand, TIP_PAD) * 0.7

		_push[s] = (_push[s] as Vector3).lerp(push * gain, alpha)
		_turn[s] = (_turn[s] as Quaternion).slerp(Quaternion.IDENTITY.slerp(turn, gain), alpha).normalized()
		if (_push[s] as Vector3).length() < 0.0005 and (_turn[s] as Quaternion).angle_to(Quaternion.IDENTITY) < 0.005:
			continue
		_contact._move_wrist(humanoid, inv, composed, s, wr + _push[s], _turn[s], Contact._side_axis(composed))


## 点が体の内側にあれば、外へ出すための移動を返す。点も移動も、今の姿勢のモデルの空間
func _clear(p: Vector3, pad: float, low: Transform3D, high: Transform3D, y_low: float, y_high: float, sx: float) -> Vector3:
	# 基本の姿勢での位置 (腰と胸の動きを、高さに応じて混ぜる)
	var a := low * p
	var t := smoothstep(y_low, y_high, a.y)
	var q := a.lerp(high * p, t)
	var h := Vector2(q.x, q.z - _axis_z)
	var r := _radius(q.y, h)
	if r <= 0.0:
		return Vector3.ZERO
	var depth := r + pad - h.length()
	if depth <= 0.0:
		return Vector3.ZERO
	# 表面の近くでは外向き、奥に入っているときはその手の側へ出す
	var f := clampf(h.length() / r, 0.0, 1.0)
	var d := (h.normalized() * f + Vector2(sx, 0.0) * (1.0 - f) * 0.8)
	if d.length_squared() < 1e-6:
		d = Vector2(sx, 0.0)
	d = d.normalized() * depth
	# 体の上と下の端では、急に効かないように弱める
	var edge := clampf((q.y - _y0) / 0.06, 0.0, 1.0) * clampf((_y0 + _rows.size() * STEP - q.y) / 0.06, 0.0, 1.0)
	var rot := low.basis.get_rotation_quaternion().slerp(high.basis.get_rotation_quaternion(), t)
	return rot.inverse() * Vector3(d.x, 0.0, d.y) * edge


func _radius(y: float, h: Vector2) -> float:
	var fy := (y - _y0) / STEP - 0.5
	if fy <= -0.5 or fy >= _rows.size() - 0.5:
		return 0.0
	fy = clampf(fy, 0.0, _rows.size() - 1.001)
	var i := int(fy)
	var fa := fposmod(atan2(h.y, h.x) / TAU * DIRS, DIRS)
	var j := int(fa) % DIRS
	var k := (j + 1) % DIRS
	var r0: PackedFloat32Array = _rows[i]
	var r1: PackedFloat32Array = _rows[mini(i + 1, _rows.size() - 1)]
	return lerpf(lerpf(r0[j], r0[k], fa - floorf(fa)), lerpf(r1[j], r1[k], fa - floorf(fa)), fy - i)


static func _rest_xf(humanoid, idx: int) -> Transform3D:
	return humanoid._transform_relative_to_root(humanoid.skeleton, humanoid.model_root) * humanoid.skeleton.get_bone_global_rest(idx)


static func _rest_pos(humanoid, bone: String) -> Vector3:
	return _rest_xf(humanoid, humanoid.get_bone_idx(bone)).origin


## 今の姿勢の空間 → 基本の姿勢の空間 (その骨に付いた点として)
static func _to_rest(humanoid, inv: Transform3D, bone: String) -> Transform3D:
	return (_rest_xf(humanoid, humanoid.get_bone_idx(bone)) * (inv * humanoid.get_bone_world_transform(bone)).affine_inverse()).orthonormalized()


## 基本の姿勢で、体と服の外側の形を測る。腕・頭と、そこに付いた袖や髪は除く
func _measure(runtime: Node3D, humanoid) -> void:
	var skel: Skeleton3D = humanoid.skeleton
	for b in ["hips", "leftUpperArm", "rightUpperArm", "leftUpperLeg", "leftLowerLeg"]:
		if not humanoid.has_bone(b):
			return
	var part := {}
	for b in humanoid.get_bone_names():
		part[humanoid.get_bone_idx(b)] = b
	var on_body := {}  # 骨の番号 -> 体に付いているか
	for i in skel.get_bone_count():
		var p := i
		while p >= 0 and not part.has(p):
			p = skel.get_bone_parent(p)
		on_body[i] = p >= 0 and part[p] in BODY
	var span := _rest_pos(humanoid, "leftUpperArm").distance_to(_rest_pos(humanoid, "rightUpperArm"))
	_k = clampf(span / 0.26, 0.5, 1.6)
	var hip := _rest_pos(humanoid, "leftUpperLeg")
	_y0 = lerpf(hip.y, _rest_pos(humanoid, "leftLowerLeg").y, 0.45)
	var top := _rest_pos(humanoid, "leftUpperArm").y
	var count := ceili((top - _y0) / STEP)
	if count < 4:
		return
	var limit := span * 0.8  # これより外は、荷物やしっぽなどとみなして使わない
	_axis_z = _rest_pos(humanoid, "hips").z

	var pts: PackedVector3Array = []
	for m in runtime.model_meshes:
		if not is_instance_valid(m) or m.mesh == null or m.skin == null:
			continue
		var bind_xf := {}
		for bi in m.skin.get_bind_count():
			var b: int = m.skin.get_bind_bone(bi)
			if b < 0:
				b = skel.find_bone(m.skin.get_bind_name(bi))
			if on_body.get(b, false):
				bind_xf[bi] = _rest_xf(humanoid, b) * m.skin.get_bind_pose(bi)
		if bind_xf.is_empty():
			continue
		for si in m.mesh.get_surface_count():
			var arr: Array = m.mesh.surface_get_arrays(si)
			if arr[Mesh.ARRAY_VERTEX] == null or arr[Mesh.ARRAY_BONES] == null or arr[Mesh.ARRAY_WEIGHTS] == null:
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var bones := PackedInt32Array(arr[Mesh.ARRAY_BONES])
			var wts := PackedFloat32Array(arr[Mesh.ARRAY_WEIGHTS])
			if verts.is_empty():
				continue
			var per := wts.size() / verts.size()
			for vi in verts.size():
				var best := 0.0
				var bind := -1
				for j in per:
					if wts[vi * per + j] > best:
						best = wts[vi * per + j]
						bind = bones[vi * per + j]
				if bind_xf.has(bind):
					var p: Vector3 = bind_xf[bind] * verts[vi]
					if p.y > _y0 and p.y < _y0 + count * STEP:
						pts.append(p)
	if pts.size() < 100:
		return
	# 前後の真ん中を軸にする (腰の骨は、体の後ろ寄りにあることが多い)
	var zs: Array[float] = []
	for p in pts:
		if absf(p.x) < span * 0.25 and absf(p.z - _axis_z) < limit:
			zs.append(p.z)
	if zs.size() > 20:
		zs.sort()
		_axis_z = (zs[zs.size() / 20] + zs[zs.size() * 19 / 20]) * 0.5

	var rows: Array = []
	for i in count:
		var r := PackedFloat32Array()
		r.resize(DIRS)
		rows.append(r)
	for p in pts:
		var h := Vector2(p.x, p.z - _axis_z)
		var l := h.length()
		if l > limit:
			continue
		var i := clampi(int((p.y - _y0) / STEP), 0, count - 1)
		var j := int(roundf(fposmod(atan2(h.y, h.x) / TAU * DIRS, DIRS))) % DIRS
		rows[i][j] = maxf(rows[i][j], l)
	# 頂点の無いマスは、となりから埋めて、全体を少しならす
	for _n in 8:
		var next: Array = []
		for i in count:
			var r := PackedFloat32Array(rows[i])
			for j in DIRS:
				if r[j] <= 0.0:
					var sum := 0.0
					var c := 0
					for o in [rows[i][(j + 1) % DIRS], rows[i][(j + DIRS - 1) % DIRS], rows[maxi(i - 1, 0)][j], rows[mini(i + 1, count - 1)][j]]:
						if o > 0.0:
							sum += o
							c += 1
					if c > 0:
						r[j] = sum / c
			next.append(r)
		rows = next
	for _n in 2:
		var next: Array = []
		for i in count:
			var r := PackedFloat32Array(rows[i])
			for j in DIRS:
				r[j] = rows[i][j] * 0.4 + (rows[i][(j + 1) % DIRS] + rows[i][(j + DIRS - 1) % DIRS] + rows[maxi(i - 1, 0)][j] + rows[mini(i + 1, count - 1)][j]) * 0.15
			next.append(r)
		rows = next
	_rows = rows
