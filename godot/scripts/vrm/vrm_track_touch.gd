class_name VrmTrackTouch
extends RefCounted
## トラッキング中、本人が左右の指先や手のひらを合わせたら、キャラの手もそこで触れ合わせる。
## 腕は関節の角度だけを写すので、肩幅と腕の長さの釣り合いが本人と違うと、合わせた手が離れてしまう。
## トラッカーが送る「触れている点の組」(左の点, 右の点, 強さ) をもとに、その点どうしの隙間の分だけ、
## 左右の手首を半分ずつ寄せる (手の向きは変えない)。隙間が大きすぎるときは、見間違いとみなして寄せない。

const Contact := preload("res://scripts/vrm/vrm_hand_contact.gd")
const POINTS := ["Thumb", "Index", "Middle", "Ring", "Little", "palm"]
const PAD := {"tip": 0.012, "palm": 0.030}  # 触れたときに残す隙間 (指・手のひらの厚み)
const NEAR := 0.22   # この隙間までは全部寄せる (m)。人とモデルの体の比の違いで、触れていても 15 cm ほど離れることがある
const FAR := 0.32    # この隙間より離れていたら寄せない (m)
const RATE := 10.0   # 効き具合の追従の速さ

var _contact := Contact.new()
var _gain := {}       # 点の組 (左 * 6 + 右) -> 今の効き具合


func reset() -> void:
	_gain.clear()


## touches: [[組の番号, 強さ], ...]
func apply(runtime: Node3D, humanoid, composed: Dictionary, touches: Array, dt: float) -> void:
	var goal := {}
	for t in touches:
		if float(t[1]) > 0.0:
			goal[int(t[0])] = maxf(float(goal.get(int(t[0]), 0.0)), clampf(float(t[1]), 0.0, 1.0))
	var a := clampf(dt * RATE, 0.0, 1.0)
	for code in goal.keys():
		if not _gain.has(code):
			_gain[code] = 0.0
	var inv: Transform3D = runtime.global_transform.affine_inverse()
	for code in _gain.keys():
		_gain[code] = lerpf(float(_gain[code]), float(goal.get(code, 0.0)), a)
		if _gain[code] < 0.01 and not goal.has(code):
			_gain.erase(code)
	if _gain.is_empty():
		return
	# 腕の形によっては 1 回では手首が狙った所まで届かないので、測り直して最大 6 回寄せる。
	# 寄せる量は最初の隙間で決める (寄せた後の隙間で決め直すと、効き具合が回ごとに変わる)
	var weights := {}
	var axis := Contact._side_axis(composed)
	for it in 6:
		if not _pull_once(humanoid, inv, composed, axis, weights):
			break
	# 寄せた手の指どうしが、指の太さより近づいてめり込んでいたら、その分だけ左右の手を離す。
	# 手のひらを合わせると、人とモデルの指の形の違いで、触れ合いの組に入っていない指 (親指など) まで重なる
	var g := 0.0
	for code in _gain.keys():
		g = maxf(g, float(_gain[code]))
	for it in 4:
		if not _separate_once(humanoid, inv, composed, axis, g):
			break


## 左右の指の骨の線どうしが指の太さより近い所を探し、めり込みのいちばん深い分だけ手を離す。離したら true
func _separate_once(humanoid, inv: Transform3D, composed: Dictionary, axis: Vector3, gain: float) -> bool:
	var thick := _thickness(humanoid, inv)
	if thick <= 0.0 or gain <= 0.0:
		return false
	var segs_l := _finger_segs(humanoid, inv, "left")
	var segs_r := _finger_segs(humanoid, inv, "right")
	var push := Vector3.ZERO
	var deepest := 0.0
	for a in segs_l:
		for b in segs_r:
			var cp := Geometry3D.get_closest_points_between_segments(a[0], a[1], b[0], b[1])
			var gap: Vector3 = cp[0] - cp[1]  # 右から左へ
			var depth := thick - gap.length()
			if depth <= 0.0 or gap.length() < 1e-5:
				continue
			push += gap.normalized() * depth
			deepest = maxf(deepest, depth)
	if deepest < 0.001 or push.length() < 1e-6:
		return false
	var shift := push.normalized() * deepest * gain
	for s in ["left", "right"]:
		var move := shift * (0.5 if s == "left" else -0.5)
		var wr := Contact._pos(humanoid, inv, s + "Hand")
		_contact._move_wrist(humanoid, inv, composed, s, wr + move, Quaternion.IDENTITY, axis)
	return true


## 指の太さの目安: 人差し指と中指の付け根の間隔 (指の幅) の 0.7 倍
static func _thickness(humanoid, inv: Transform3D) -> float:
	if not humanoid.has_bone("leftIndexProximal") or not humanoid.has_bone("leftMiddleProximal"):
		return 0.0
	return Contact._pos(humanoid, inv, "leftIndexProximal").distance_to(Contact._pos(humanoid, inv, "leftMiddleProximal")) * 0.7


## 指の骨の線 (付け根から、先の骨を半分ほど伸ばした所まで) の一覧: [[始点, 終点], ...]。
## 指先の端までは含めない (指先どうしを突き合わせた形を、めり込みとみなさないため)
static func _finger_segs(humanoid, inv: Transform3D, side: String) -> Array:
	var out := []
	for i in 5:
		var f: String = side + POINTS[i]
		var names := ["Metacarpal", "Proximal", "Distal"] if i == 0 else ["Proximal", "Intermediate", "Distal"]
		var pts := []
		for nm in names:
			if humanoid.has_bone(f + nm):
				pts.append(Contact._pos(humanoid, inv, f + nm))
		if pts.size() < 2:
			continue
		pts.append(pts[-1] + (pts[-1] - pts[-2]) * 0.4)
		for k in range(pts.size() - 1):
			out.append([pts[k], pts[k + 1]])
	return out


func _pull_once(humanoid, inv: Transform3D, composed: Dictionary, axis: Vector3, weights: Dictionary) -> bool:
	var shift := Vector3.ZERO
	var total := 0.0
	var left_gap := 0.0
	for code in _gain.keys():
		var li := int(code) / 6
		var ri := int(code) % 6
		var pl = _point(humanoid, inv, "left", li)
		var pr = _point(humanoid, inv, "right", ri)
		if pl == null or pr == null:
			continue
		var gap: Vector3 = pr - pl
		var dist := gap.length()
		var pad: float = PAD["palm"] if li == 5 else PAD["tip"]
		if not weights.has(code):
			# [効き具合, 目指す隙間]。目指す隙間は最初の隙間から、効き具合の分だけ寄せた所
			var w0: float = 0.0 if dist > FAR else float(_gain[code]) * (1.0 - clampf((dist - NEAR) / (FAR - NEAR), 0.0, 1.0))
			weights[code] = [w0, dist - maxf(0.0, dist - pad) * w0]
		var w: float = weights[code][0]
		var goal_d: float = weights[code][1]
		if dist <= goal_d or w <= 0.0:
			continue
		shift += gap.normalized() * (dist - goal_d) * w
		total += w
		left_gap = maxf(left_gap, dist - goal_d)
	if total < 0.01 or left_gap < 0.002:
		return false
	shift /= total
	for s in ["left", "right"]:
		var move := shift * (0.5 if s == "left" else -0.5)
		var wr := Contact._pos(humanoid, inv, s + "Hand")
		_contact._move_wrist(humanoid, inv, composed, s, wr + move, Quaternion.IDENTITY, axis)
	return true


## 触れ合いを見る点のモデル内の位置 (指先は先端の骨をもう少し伸ばした所、手のひらは手首と中指の付け根の間)
static func _point(humanoid, inv: Transform3D, side: String, i: int):
	if i == 5:
		if not humanoid.has_bone(side + "MiddleProximal"):
			return null
		return (Contact._pos(humanoid, inv, side + "Hand") + Contact._pos(humanoid, inv, side + "MiddleProximal")) * 0.5
	var f: String = side + POINTS[i]
	var prev := f + ("Proximal" if i == 0 else "Intermediate")
	if not humanoid.has_bone(f + "Distal") or not humanoid.has_bone(prev):
		return null
	var d := Contact._pos(humanoid, inv, f + "Distal")
	return d + (d - Contact._pos(humanoid, inv, prev)) * 0.8
