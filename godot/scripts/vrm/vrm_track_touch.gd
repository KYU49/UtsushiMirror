class_name VrmTrackTouch
extends RefCounted
## トラッキング中、本人が左右の指先や手のひらを合わせたら、キャラの手もそこで触れ合わせる。
## 腕は関節の角度だけを写すので、肩幅と腕の長さの釣り合いが本人と違うと、合わせた手が離れてしまう。
## トラッカーが送る「触れている点の組」(左の点, 右の点, 強さ) をもとに、その点どうしの隙間の分だけ、
## 左右の手首を半分ずつ寄せる (手の向きは変えない)。隙間が大きすぎるときは、見間違いとみなして寄せない。

const Contact := preload("res://scripts/vrm/vrm_hand_contact.gd")
const POINTS := ["Thumb", "Index", "Middle", "Ring", "Little", "palm"]
const PAD := {"tip": 0.012, "palm": 0.030}  # 触れたときに残す隙間 (指・手のひらの厚み)
const NEAR := 0.15   # この隙間までは全部寄せる (m)
const FAR := 0.25    # この隙間より離れていたら寄せない (m)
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
	var shift := Vector3.ZERO
	var total := 0.0
	for code in _gain.keys():
		_gain[code] = lerpf(float(_gain[code]), float(goal.get(code, 0.0)), a)
		if _gain[code] < 0.01 and not goal.has(code):
			_gain.erase(code)
			continue
		var li := int(code) / 6
		var ri := int(code) % 6
		var pl = _point(humanoid, inv, "left", li)
		var pr = _point(humanoid, inv, "right", ri)
		if pl == null or pr == null:
			continue
		var gap: Vector3 = pr - pl
		var dist := gap.length()
		var pad: float = PAD["palm"] if li == 5 else PAD["tip"]
		if dist <= pad or dist > FAR:
			continue
		var w: float = float(_gain[code]) * (1.0 - clampf((dist - NEAR) / (FAR - NEAR), 0.0, 1.0))
		shift += gap.normalized() * (dist - pad) * w
		total += w
	if total < 0.01:
		return
	shift /= maxf(total, 1.0)
	var axis := Contact._side_axis(composed)
	for s in ["left", "right"]:
		var move := shift * (0.5 if s == "left" else -0.5)
		var wr := Contact._pos(humanoid, inv, s + "Hand")
		_contact._move_wrist(humanoid, inv, composed, s, wr + move, Quaternion.IDENTITY, axis)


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
