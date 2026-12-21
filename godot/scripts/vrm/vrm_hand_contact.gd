class_name VrmHandContact
extends RefCounted

## 拍手・祈るのように両手を合わせる動きで、モデルの体型によらず手のひらが合わさるようにする。
## 動きは関節の角度だけを写すので、肩幅や腕の長さ・手の厚みが違うと、手が離れたりめり込んだりする。
## そこで、
##   1. そのモデルで動きを一通りたどり、両手がいちばん近づく瞬間の、手首の間隔 (near) を測る
##   2. その瞬間の手の形で、手のひらと指の面が平らに向き合う手の傾き (tilt) と、
##      手のメッシュどうしがちょうど触れる手首の間隔 (touch) を測る
##   3. 毎フレーム、near が touch になるように、左右の手首を半分ずつ寄せて (離して)、手を傾ける
## 肘の張り方は、元の動きのまま。手が開いているほど弱く効かせ、腕を下ろした姿勢は変えない。

## 両手を合わせる動き (名前から性別と番号を除いたもの)
const CLIPS := ["cheer_clap", "pose_pray"]
const SIDES := ["left", "right"]
const TORSO := ["hips", "spine", "chest", "upperChest"]
const ARM := ["Shoulder", "UpperArm", "LowerArm", "Hand"]
const HAND_PARTS := [
	"Hand",
	"IndexProximal", "IndexIntermediate", "IndexDistal",
	"MiddleProximal", "MiddleIntermediate", "MiddleDistal",
	"RingProximal", "RingIntermediate", "RingDistal",
	"LittleProximal", "LittleIntermediate", "LittleDistal",
]
const SAMPLE_SEC := 0.05
const CELL := 0.008       # 手の面を比べるマス目 (m)
const PRESS := 0.002      # 肌がすき間なく合うように、わずかに押しつける量 (m)
const REF_ARM := 0.43     # 下の長さの基準にした腕の長さ (上腕 + 前腕, m)
const HOLD := 0.006       # 合わさる間隔からこれだけ離れるまでは、合わせたままにする (手の揺れを吸う)
const MAX_TILT := deg_to_rad(30.0)  # 手のひらを合わせるために、手を傾けてよい角度
const FADE := 0.28        # 合わさる間隔からこれだけ離れたら、元の動きのまま
const SINK_OK := 0.003    # 押しつけ (PRESS) に加えて、これだけのめり込みは許す (手の揺れで離し続けないように)

var _clip_cache := {}     # 動きの名前 -> {"near", "touch", "tilt"} (測れないときは空)
var _skin := {}           # "left" / "right" -> {骨の番号: PackedVector3Array (骨から見た頂点)}


static func is_contact_clip(clip_name: String) -> bool:
	var parts := clip_name.to_lower().split("_")
	return parts.size() >= 3 and CLIPS.has(parts[1] + "_" + parts[2])


## weights: 動きの名前 -> 効き具合 (VrmaPlayer.get_clip_weights)。gain: 全体の効き具合
func apply(runtime: Node3D, humanoid, player, composed: Dictionary, weights: Dictionary, gain: float) -> void:
	if gain <= 0.001 or humanoid == null or humanoid.skeleton == null:
		return
	var total := 0.0
	var near := 0.0
	var touch := 0.0
	var tilt := {"left": Quaternion.IDENTITY, "right": Quaternion.IDENTITY}  # 体の向きから見た、手の傾け方
	for cname in weights:
		var w: float = weights[cname]
		if w <= 0.001 or not is_contact_clip(cname):
			continue
		if not _clip_cache.has(cname):
			_clip_cache[cname] = _measure(runtime, humanoid, player.get_clip(cname), composed)
		var info: Dictionary = _clip_cache[cname]
		if info.is_empty():
			continue
		total += w
		near += w * float(info["near"])
		touch += w * float(info["touch"])
		for s in SIDES:
			tilt[s] = (tilt[s] as Quaternion).slerp(info["tilt"][s], w / total)
	if total <= 0.001:
		return
	near /= total
	touch /= total

	var inv := runtime.global_transform.affine_inverse()
	var axis := _side_axis(composed)
	var wl := _pos(humanoid, inv, "leftHand")
	var wr := _pos(humanoid, inv, "rightHand")
	var diff := wl - wr
	var now := diff.dot(axis)
	var k := _arm_len(humanoid, inv) / REF_ARM
	var open := now - near
	# ずれが大きいモデルでも手の開き閉じが逆転しないように、ずれに合わせて長くかけて戻す
	var fade := maxf(FADE * k, absf(near - touch) * 2.5)
	var f := 1.0 - smoothstep(0.0, 1.0, clampf(open / fade, 0.0, 1.0))
	var goal := touch + maxf(0.0, open - HOLD * k)
	var shift := axis * (goal - now) - (diff - axis * now)  # 左右だけでなく、上下・前後のずれもそろえる
	f *= minf(total, 1.0) * gain
	if f < 0.001:
		return
	shift *= 0.5 * f
	var torso := _torso(composed)
	for s in SIDES:
		var turn := torso * Quaternion.IDENTITY.slerp(tilt[s], f) * torso.inverse()
		_move_wrist(humanoid, inv, composed, s, (wl + shift) if s == "left" else (wr - shift), turn, axis)
	# 合わさる間隔 (touch) は合わさりきった瞬間の指の形で測っているので、近づく途中は指の曲がり方が違い、
	# 指どうしが入り込むことがある。今の手の形でめり込みを測り、深ければその分だけ離す
	if _skin.is_empty():
		return
	var sink := -_mesh_gap(humanoid, inv, axis) - PRESS - SINK_OK
	if sink > 0.0:
		for s in SIDES:
			var w := _pos(humanoid, inv, s + "Hand")
			_move_wrist(humanoid, inv, composed, s, w + axis * (sink * (0.5 if s == "left" else -0.5)), Quaternion.IDENTITY, axis)


## 今の姿勢で、左右の手の面の間の距離 (めり込んでいれば負)
func _mesh_gap(humanoid, inv: Transform3D, axis: Vector3) -> float:
	var u := axis.cross(Vector3.UP).normalized()
	var v := axis.cross(u)
	var low := {}
	var wl := _pos(humanoid, inv, "leftHand")
	for p in _hand_points(humanoid, inv, "left", wl):
		p += wl
		var c := Vector2i(roundi(p.dot(u) / CELL), roundi(p.dot(v) / CELL))
		low[c] = minf(low.get(c, INF), p.dot(axis))
	var gap := INF
	var wr := _pos(humanoid, inv, "rightHand")
	for p in _hand_points(humanoid, inv, "right", wr):
		p += wr
		var c := Vector2i(roundi(p.dot(u) / CELL), roundi(p.dot(v) / CELL))
		if low.has(c):
			gap = minf(gap, float(low[c]) - p.dot(axis))
	return gap if not is_inf(gap) else 1.0


## このモデルで動きをたどって near と touch を測る。終わったら骨を composed の姿勢に戻す
func _measure(runtime: Node3D, humanoid, clip, composed: Dictionary) -> Dictionary:
	if clip == null:
		return {}
	for s in SIDES:
		for p in ["UpperArm", "LowerArm", "Hand"]:
			if not humanoid.has_bone(s + p):
				return {}
	var inv := runtime.global_transform.affine_inverse()
	var best := INF
	var best_pose := {}
	var n := maxi(1, ceili(clip.duration / SAMPLE_SEC))
	for i in n + 1:
		var bones: Dictionary = clip.evaluate(minf(i * SAMPLE_SEC, clip.duration), humanoid.hips_rest_height)["bones"]
		_pose(humanoid, bones, false)
		var d := (_pos(humanoid, inv, "leftHand") - _pos(humanoid, inv, "rightHand")).dot(_side_axis(bones))
		if d < best:
			best = d
			best_pose = bones
	_pose(humanoid, best_pose, true)
	var fit := _fit_palms(runtime, humanoid, inv, best_pose)
	_pose(humanoid, composed, true)
	if fit.is_empty():
		return {}
	return {"near": best, "touch": float(fit["touch"]) - PRESS, "tilt": fit["tilt"]}


func _pose(humanoid, bones: Dictionary, with_fingers: bool) -> void:
	for b in TORSO:
		humanoid.set_normalized_bone_rotation(b, bones.get(b, Quaternion.IDENTITY))
	for s in SIDES:
		for p in ARM:
			humanoid.set_normalized_bone_rotation(s + p, bones.get(s + p, Quaternion.IDENTITY))
		if with_fingers:
			for p in HAND_PARTS:
				if p != "Hand":
					humanoid.set_normalized_bone_rotation(s + p, bones.get(s + p, Quaternion.IDENTITY))


## 今の姿勢で、手のひらが平らに向き合う傾け方 (tilt) と、そのとき触れ合う手首の間隔 (touch)
func _fit_palms(runtime: Node3D, humanoid, inv: Transform3D, bones: Dictionary) -> Dictionary:
	if _skin.is_empty():
		_skin = _collect_skin(runtime, humanoid)
	var axis := _side_axis(bones)
	var torso := _torso(bones)
	var u := axis.cross(Vector3.UP).normalized()
	var v := axis.cross(u)
	var tilt := {}
	var cells := {}
	for s in SIDES:
		var out := axis if s == "left" else -axis
		var wrist := _pos(humanoid, inv, s + "Hand")
		var pts := _hand_points(humanoid, inv, s, wrist)
		var q := _flatten(pts, out, _pos(humanoid, inv, s + "MiddleProximal") - wrist) if humanoid.has_bone(s + "MiddleProximal") else Quaternion.IDENTITY
		tilt[s] = (torso.inverse() * q * torso).normalized()
		# 手の面の高さ (マス目ごとに、相手の手にいちばん近い所)
		var top := {}
		for p in pts:
			p = q * p
			var c := Vector2i(roundi(p.dot(u) / CELL), roundi(p.dot(v) / CELL))
			top[c] = minf(top.get(c, INF), p.dot(out))
		cells[s] = top
	var gap := INF
	for c in cells["left"]:
		if cells["right"].has(c):
			gap = minf(gap, float(cells["left"][c]) + float(cells["right"][c]))
	return {"touch": -gap, "tilt": tilt} if not is_inf(gap) else {}


## 手のひらの付け根側と指先側・人差し指側と小指側が、同じ高さで相手に当たるように手を傾ける回転
static func _flatten(pts: PackedVector3Array, out: Vector3, to_knuckle: Vector3) -> Quaternion:
	var reach := to_knuckle.length()
	var total := Quaternion.IDENTITY
	for _i in 4:
		var fwd := total * to_knuckle
		fwd = (fwd - out * fwd.dot(out)).normalized()
		var across := out.cross(fwd)
		var heel: Array = []
		var tips: Array = []
		var edge_a: Array = []
		var edge_b: Array = []
		for p in pts:
			p = total * p
			var f := p.dot(fwd) / reach
			var a := p.dot(across) / reach
			if f < 0.95:
				heel.append(Vector2(p.dot(out), f * reach))
			elif f > 1.35:
				tips.append(Vector2(p.dot(out), f * reach))
			if f > 0.6 and f < 1.5:
				if a > 0.15:
					edge_a.append(Vector2(p.dot(out), a * reach))
				elif a < -0.15:
					edge_b.append(Vector2(p.dot(out), a * reach))
		var n := out - fwd * _slope(heel, tips) - across * _slope(edge_b, edge_a)
		total = (Quaternion(n.normalized(), out) * total).normalized()
	var angle := total.get_angle()
	return Quaternion.IDENTITY.slerp(total, MAX_TILT / angle) if angle > MAX_TILT else total


## 2 つの部分の、相手にいちばん近い所どうしを結ぶ傾き。点は (高さ, 位置)
static func _slope(from: Array, to: Array) -> float:
	if from.size() < 4 or to.size() < 4:
		return 0.0
	var a := _lowest(from)
	var b := _lowest(to)
	return (b.x - a.x) / (b.y - a.y) if absf(b.y - a.y) > 0.005 else 0.0


## 高さの低い方から 1 割の平均 (外れた頂点に引っぱられないように)
static func _lowest(pts: Array) -> Vector2:
	pts.sort()
	var n := maxi(1, pts.size() / 10)
	var sum := Vector2.ZERO
	for i in n:
		sum += pts[i]
	return sum / n


## 今の姿勢の、手首から見た手の頂点。袖口や腕輪など、手の骨に付いた手以外のものは除く
func _hand_points(humanoid, inv: Transform3D, side: String, wrist: Vector3) -> PackedVector3Array:
	var skel: Skeleton3D = humanoid.skeleton
	var hand_i: int = humanoid.get_bone_idx(side + "Hand")
	var parts: Dictionary = _skin[side]
	var has_frame: bool = humanoid.has_bone(side + "IndexProximal") and humanoid.has_bone(side + "LittleProximal") and humanoid.has_bone(side + "MiddleProximal")
	var fwd := Vector3.ZERO
	var across := Vector3.ZERO
	var normal := Vector3.ZERO
	var reach := 0.0
	var half := 0.0
	if has_frame:
		fwd = _pos(humanoid, inv, side + "MiddleProximal") - wrist
		reach = fwd.length()
		fwd = fwd.normalized()
		across = _pos(humanoid, inv, side + "IndexProximal") - _pos(humanoid, inv, side + "LittleProximal")
		half = across.length() * 0.5
		normal = fwd.cross(across).normalized()
		across = normal.cross(fwd)
	var out := PackedVector3Array()
	for b in parts:
		var xf: Transform3D = inv * skel.global_transform * skel.get_bone_global_pose(b)
		for p: Vector3 in parts[b]:
			var q := xf * p - wrist
			if b == hand_i and has_frame:
				var f := q.dot(fwd)
				if f < reach * 0.3 or absf(q.dot(normal)) > reach * 0.4 or absf(q.dot(across)) > half + reach * 0.35:
					continue
			out.append(q)
	return out


## 手と指 (親指のほか) にいちばん強く付いている頂点を、骨ごとに集める
static func _collect_skin(runtime: Node3D, humanoid) -> Dictionary:
	var skel: Skeleton3D = humanoid.skeleton
	var side_of := {}
	var out := {"left": {}, "right": {}}
	for s in SIDES:
		for p in HAND_PARTS:
			var i: int = humanoid.get_bone_idx(s + p)
			if i >= 0:
				side_of[i] = s
				out[s][i] = PackedVector3Array()
	for m in runtime.model_meshes:
		if not is_instance_valid(m) or m.mesh == null or m.skin == null:
			continue
		var bind_bone := {}
		for bi in m.skin.get_bind_count():
			var b: int = m.skin.get_bind_bone(bi)
			if b < 0:
				b = skel.find_bone(m.skin.get_bind_name(bi))
			if side_of.has(b):
				bind_bone[bi] = b
		if bind_bone.is_empty():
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
				var o := vi * per
				var best := 0.0
				var bind := -1
				for j in per:
					if wts[o + j] > best:
						best = wts[o + j]
						bind = bones[o + j]
				if bind_bone.has(bind):
					var b: int = bind_bone[bind]
					out[side_of[b]][b].append(m.skin.get_bind_pose(bind) * verts[vi])
	return out


## 肘の張り方を保ったまま手首を goal へ動かし、手の向きを turn だけ回す
func _move_wrist(humanoid, inv: Transform3D, composed: Dictionary, side: String, goal: Vector3, turn: Quaternion, axis: Vector3) -> void:
	var sh := _pos(humanoid, inv, side + "UpperArm")
	var el := _pos(humanoid, inv, side + "LowerArm")
	var wr := _pos(humanoid, inv, side + "Hand")
	var lu := sh.distance_to(el)
	var ll := el.distance_to(wr)
	if lu < 0.01 or ll < 0.01:
		return
	var rel := goal - sh
	var reach := (lu + ll) * 0.995
	if rel.length() > reach:
		# 腕が短くて届かないときは、合わせる位置を体の方へ引き寄せる (左右の位置は変えない)
		var lat := axis * rel.dot(axis)
		var flat := rel - lat
		rel = lat.limit_length(reach * 0.98)
		rel += flat.normalized() * sqrt(maxf(0.0, reach * reach - rel.length_squared()))
	var dist := clampf(rel.length(), absf(lu - ll) + 0.005, reach)
	var n := rel.normalized()
	var old_n := (wr - sh).normalized()
	var bend := (el - sh) - old_n * (el - sh).dot(old_n)
	bend = Quaternion(old_n, n) * bend if old_n.dot(n) > -0.999 else bend
	bend -= n * bend.dot(n)
	if bend.length_squared() < 1e-8:
		bend = Vector3.DOWN - n * Vector3.DOWN.dot(n)
	var ca := clampf((lu * lu + dist * dist - ll * ll) / (2.0 * lu * dist), -1.0, 1.0)
	var new_el := sh + n * (ca * lu) + bend.normalized() * (sqrt(1.0 - ca * ca) * lu)
	var new_wr := sh + n * dist

	var q_par := _chain(composed, side, "Shoulder")
	var q_up := q_par * _q(composed, side + "UpperArm")
	var q_lo := q_up * _q(composed, side + "LowerArm")
	var q_hd := q_lo * _q(composed, side + "Hand")
	var n_up := Quaternion((el - sh).normalized(), (new_el - sh).normalized()) * q_up
	var n_lo := Quaternion((wr - el).normalized(), (new_wr - new_el).normalized()) * q_lo
	_set_bone(humanoid, composed, side + "UpperArm", q_par.inverse() * n_up)
	_set_bone(humanoid, composed, side + "LowerArm", n_up.inverse() * n_lo)
	_set_bone(humanoid, composed, side + "Hand", n_lo.inverse() * turn * q_hd)


static func _set_bone(humanoid, composed: Dictionary, bone: String, q: Quaternion) -> void:
	composed[bone] = q.normalized()
	humanoid.set_normalized_bone_rotation(bone, composed[bone])


static func _q(bones: Dictionary, bone: String) -> Quaternion:
	return bones.get(bone, Quaternion.IDENTITY)


static func _chain(bones: Dictionary, side: String, last: String) -> Quaternion:
	var q := Quaternion.IDENTITY
	for b in TORSO:
		q *= _q(bones, b)
	for p in ARM:
		q *= _q(bones, side + p)
		if p == last:
			break
	return q.normalized()


static func _torso(bones: Dictionary) -> Quaternion:
	var q := Quaternion.IDENTITY
	for b in TORSO:
		q *= _q(bones, b)
	return q.normalized()


## 体の左向き (右手から左手への向き)
static func _side_axis(bones: Dictionary) -> Vector3:
	return (_torso(bones) * Vector3.RIGHT).normalized()


static func _pos(humanoid, inv: Transform3D, bone: String) -> Vector3:
	return inv * humanoid.get_bone_world_transform(bone).origin


static func _arm_len(humanoid, inv: Transform3D) -> float:
	var el := _pos(humanoid, inv, "leftLowerArm")
	return _pos(humanoid, inv, "leftUpperArm").distance_to(el) + el.distance_to(_pos(humanoid, inv, "leftHand"))
