class_name ProceduralIdle
extends RefCounted

## Layered natural idle animation generator:
## - Breathing (chest / upperChest / shoulders)
## - Automatic blinking (natural quick close, slightly slower open)
## - Eye saccades (subtle natural micro-movements)
## - Subtle standing weight shift (hips / spine)

var enabled: bool = true
var breathing: bool = true
var blink: bool = true
var saccade: bool = true
var sway: bool = true
var intensity: float = 1.0

var _time: float = 0.0
## 0 より大きいとき、呼吸と体の揺れを、この秒数でちょうど元へ戻る周期にそろえる (書き出しの重ねる方式が、1 周分の絵を
## つなぎ目なく使い回すため)。0 なら元の周期のまま
var _period: float = 0.0
## 周期や時刻を変えたとき、前の揺れからなめらかに移る (前の時刻・前の周期・残り秒)
var _old_time: float = 0.0
var _old_period: float = 0.0
var _relock_left: float = 0.0
const RELOCK_SEC := 1.0
var _blink_timer: float = 2.5
var _blink_progress: float = -1.0 # < 0 means open
var _saccade_timer: float = 1.2
var _saccade_cur: Vector3 = Vector3.ZERO
var _saccade_target: Vector3 = Vector3.ZERO
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.seed = 20261119


func apply_params(params: Dictionary) -> void:
	if params.has("enabled"):
		enabled = bool(params["enabled"])
	if params.has("breathing"):
		breathing = bool(params["breathing"])
	if params.has("blink"):
		blink = bool(params["blink"])
	if params.has("saccade"):
		saccade = bool(params["saccade"])
	if params.has("sway"):
		sway = bool(params["sway"])
	if params.has("intensity"):
		intensity = clampf(float(params["intensity"]), 0.0, 2.5)


func get_params() -> Dictionary:
	return {
		"enabled": enabled,
		"breathing": breathing,
		"blink": blink,
		"saccade": saccade,
		"sway": sway,
		"intensity": intensity,
	}


## 揺れの周期を period 秒にそろえ、時刻を time にする。instant でなければ、前の揺れから RELOCK_SEC 秒で移る
func lock_period(period: float, time: float, instant: bool) -> void:
	_old_time = _time
	_old_period = _period
	_relock_left = 0.0 if instant else RELOCK_SEC
	_period = period
	_time = time


func is_relocking() -> bool:
	return _relock_left > 0.0


## [呼吸, 横の揺れ, ひねり, 頭] の -1〜1 の値
static func _waves(t: float, period: float) -> Vector4:
	var w := [1.65, 0.72, 0.43, 0.53]
	if period > 0.0:
		for i in range(4):
			w[i] = maxf(1.0, round(w[i] * period / TAU)) * TAU / period
	return Vector4(sin(t * w[0]), sin(t * w[1]), cos(t * w[2]), sin(t * w[3]))


func sample_idle(dt: float) -> Dictionary:
	var bones: Dictionary = {}
	var hips_delta := Vector3.ZERO
	var blink_w := 0.0
	var saccade_off := Vector3.ZERO

	if not enabled or intensity <= 0.001:
		return {
			"bones": bones,
			"hips_delta": hips_delta,
			"blink_weight": 0.0,
			"saccade_offset": Vector3.ZERO,
		}

	_time += dt
	var k := intensity
	var wv := _waves(_time, _period)
	if _relock_left > 0.0:
		_old_time += dt
		_relock_left = maxf(_relock_left - dt, 0.0)
		wv = _waves(_old_time, _old_period).lerp(wv, smoothstep(0.0, 1.0, 1.0 - _relock_left / RELOCK_SEC))

	# 1. Breathing (~15 breaths/min = 0.25 Hz)
	if breathing:
		var b := wv.x
		bones["chest"] = Quaternion.from_euler(Vector3(deg_to_rad(1.6 * b * k), 0.0, 0.0))
		bones["upperChest"] = Quaternion.from_euler(Vector3(deg_to_rad(1.2 * b * k), 0.0, 0.0))
		# 肩はすくめない。左右の肩を鏡写しに回すと、後ろや前で手を組む動きで両手が左右へ離れたり寄ったりする

	# 2. Subtle standing sway
	if sway:
		var s1 := wv.y
		var s2 := wv.z
		hips_delta = Vector3(0.007 * s1 * k, 0.003 * s2 * k, 0.0)
		bones["hips"] = Quaternion.from_euler(Vector3(0.0, deg_to_rad(1.2 * s2 * k), deg_to_rad(0.9 * s1 * k)))
		bones["spine"] = Quaternion.from_euler(Vector3(deg_to_rad(0.8 * s2 * k), deg_to_rad(-0.9 * s2 * k), deg_to_rad(-0.6 * s1 * k)))
		bones["head"] = Quaternion.from_euler(Vector3(deg_to_rad(0.9 * wv.w * k), deg_to_rad(1.4 * s2 * k), 0.0))

	# 3. Natural blinking (70ms close, 120ms open)
	if blink:
		if _blink_progress < 0.0:
			_blink_timer -= dt
			if _blink_timer <= 0.0:
				_blink_progress = 0.0
		else:
			_blink_progress += dt
			var close_t := 0.075
			var open_t := 0.135
			if _blink_progress < close_t:
				blink_w = _blink_progress / close_t
			elif _blink_progress < close_t + open_t:
				blink_w = 1.0 - ((_blink_progress - close_t) / open_t)
			else:
				blink_w = 0.0
				_blink_progress = -1.0
				_blink_timer = _rng.randf_range(2.2, 5.4)

	# 4. Eye saccades
	if saccade:
		_saccade_timer -= dt
		if _saccade_timer <= 0.0:
			_saccade_timer = _rng.randf_range(0.6, 2.4)
			_saccade_target = Vector3(
				_rng.randf_range(-0.14, 0.14) * k,
				_rng.randf_range(-0.08, 0.08) * k,
				0.0
			)
		_saccade_cur = _saccade_cur.lerp(_saccade_target, clampf(dt * 10.0, 0.0, 1.0))
		saccade_off = _saccade_cur

	return {
		"bones": bones,
		"hips_delta": hips_delta,
		"blink_weight": clampf(blink_w, 0.0, 1.0),
		"saccade_offset": saccade_off,
	}
