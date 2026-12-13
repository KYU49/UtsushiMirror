extends RefCounted

## VMC 受信ボーン回転・ルート移動の描画フレーム補間器 (臨界減衰スプリング + 角速度上限)。
## 低 FPS (15 fps 等) のトラッキング入力を高 FPS の描画フレームへ滑らかにつなぎ、
## 微細な動きへの追従性を保ちつつ、突発ジャンプによるカクつきを抑える。

var _target_bones: Dictionary = {}
var _cur_bones: Dictionary = {}
var _vel_bones: Dictionary = {}

var _target_hips_offset: Vector3 = Vector3.ZERO
var _cur_hips_offset: Vector3 = Vector3.ZERO
var _vel_hips_offset: Vector3 = Vector3.ZERO
var _has_hips: bool = false
var _hips_init: bool = false

var _target_root_rot: Quaternion = Quaternion.IDENTITY
var _cur_root_rot: Quaternion = Quaternion.IDENTITY
var _vel_root_rot: Vector3 = Vector3.ZERO
var _has_root_rot: bool = false
var _root_init: bool = false

var _last_pkt_sec: float = -1.0
var _pkt_dt: float = 0.033


func reset() -> void:
	_target_bones.clear()
	_cur_bones.clear()
	_vel_bones.clear()
	_target_hips_offset = Vector3.ZERO
	_cur_hips_offset = Vector3.ZERO
	_vel_hips_offset = Vector3.ZERO
	_has_hips = false
	_hips_init = false
	_target_root_rot = Quaternion.IDENTITY
	_cur_root_rot = Quaternion.IDENTITY
	_vel_root_rot = Vector3.ZERO
	_has_root_rot = false
	_root_init = false
	_last_pkt_sec = -1.0
	_pkt_dt = 0.033


func clear_bones() -> void:
	_target_bones.clear()
	_cur_bones.clear()
	_vel_bones.clear()


func erase_bone(bname: String) -> void:
	_target_bones.erase(bname)
	_cur_bones.erase(bname)
	_vel_bones.erase(bname)


func has_active_state() -> bool:
	return not _target_bones.is_empty() or _has_hips or _has_root_rot


func get_current_state() -> Dictionary:
	return {
		"bones": _cur_bones,
		"has_hips": _has_hips,
		"hips_offset": _cur_hips_offset,
		"has_root_rot": _has_root_rot,
		"root_rot": _cur_root_rot,
	}


func push_frame(
	bones: Dictionary,
	has_hips: bool,
	hips_offset: Vector3,
	has_root_rot: bool,
	root_rot: Quaternion,
	now_sec: float
) -> void:
	if _last_pkt_sec >= 0.0:
		var dt_pkt := clampf(now_sec - _last_pkt_sec, 0.008, 0.15)
		_pkt_dt = lerpf(_pkt_dt, dt_pkt, 0.2)
	_last_pkt_sec = now_sec

	for raw_key in bones.keys():
		var bname := str(raw_key)
		var q: Quaternion = (bones[raw_key] as Quaternion).normalized()
		if not q.is_finite():
			continue
		_target_bones[bname] = q
		if not _cur_bones.has(bname):
			_cur_bones[bname] = q
			_vel_bones[bname] = Vector3.ZERO

	_has_hips = has_hips
	if has_hips:
		if hips_offset.is_finite():
			_target_hips_offset = hips_offset
			if not _hips_init:
				_cur_hips_offset = hips_offset
				_vel_hips_offset = Vector3.ZERO
				_hips_init = true
	else:
		_hips_init = false
		_cur_hips_offset = Vector3.ZERO
		_vel_hips_offset = Vector3.ZERO

	_has_root_rot = has_root_rot
	if has_root_rot:
		var rq := root_rot.normalized()
		if rq.is_finite():
			_target_root_rot = rq
			if not _root_init:
				_cur_root_rot = rq
				_vel_root_rot = Vector3.ZERO
				_root_init = true
	else:
		_root_init = false
		_cur_root_rot = Quaternion.IDENTITY
		_vel_root_rot = Vector3.ZERO


func step(dt: float, smooth_enabled: bool, responsiveness: float) -> Dictionary:
	var dt_c := clampf(dt, 0.0, 0.1)
	if not smooth_enabled or dt_c <= 0.0:
		for bname in _target_bones.keys():
			_cur_bones[bname] = _target_bones[bname]
			_vel_bones[bname] = Vector3.ZERO
		if _has_hips:
			_cur_hips_offset = _target_hips_offset
			_vel_hips_offset = Vector3.ZERO
		if _has_root_rot:
			_cur_root_rot = _target_root_rot
			_vel_root_rot = Vector3.ZERO
		return get_current_state()

	var t_ref := clampf(_pkt_dt, 0.016, 0.10)
	var resp := clampf(responsiveness, 0.0, 1.0)
	var resp_mul := lerpf(0.85, 1.35, resp)
	var w_base := (3.4 / t_ref) * resp_mul
	var max_v_body := lerpf(8.5, 16.0, resp)

	for raw_key in _target_bones.keys():
		var bname := str(raw_key)
		var q_tgt: Quaternion = _target_bones[bname]
		var q_cur: Quaternion = _cur_bones.get(bname, q_tgt)
		var v0: Vector3 = _vel_bones.get(bname, Vector3.ZERO)
		var is_eye: bool = (bname == "leftEye" or bname == "rightEye")
		var res_q := _step_quat(q_cur, v0, q_tgt, dt_c, is_eye, t_ref, w_base, resp_mul, max_v_body)
		_cur_bones[bname] = res_q[0]
		_vel_bones[bname] = res_q[1]

	if _has_root_rot:
		var res_r := _step_quat(_cur_root_rot, _vel_root_rot, _target_root_rot, dt_c, false, t_ref, w_base, resp_mul, max_v_body)
		_cur_root_rot = res_r[0]
		_vel_root_rot = res_r[1]

	if _has_hips:
		var x0 := _cur_hips_offset - _target_hips_offset
		var v0_h := _vel_hips_offset
		var e_w := exp(-w_base * dt_c)
		var c2 := v0_h + w_base * x0
		var x1 := (x0 + c2 * dt_c) * e_w
		var v1_h := (v0_h - w_base * c2 * dt_c) * e_w
		if x1.is_finite() and v1_h.is_finite():
			_cur_hips_offset = _target_hips_offset + x1
			_vel_hips_offset = v1_h

	return get_current_state()


static func _step_quat(
	q_cur: Quaternion,
	v0: Vector3,
	q_tgt: Quaternion,
	dt: float,
	is_eye: bool,
	t_ref: float,
	w_base: float,
	resp_mul: float,
	max_v_body: float
) -> Array:
	var dq := q_tgt * q_cur.inverse()
	if dq.w < 0.0:
		dq = -dq
	var v_vec := Vector3(dq.x, dq.y, dq.z)
	var v_norm := v_vec.length()
	var theta := 2.0 * atan2(v_norm, maxf(0.0, dq.w))
	if theta < 1e-6 and v0.length_squared() < 1e-10:
		return [q_tgt, Vector3.ZERO]

	var err := (v_vec / v_norm) * theta if v_norm > 1e-9 else Vector3.ZERO
	var w: float
	var max_v: float
	if is_eye:
		w = 4.5 / minf(t_ref, 0.04)
		max_v = 40.0
	else:
		var jump_t := clampf((theta - deg_to_rad(22.0)) / deg_to_rad(55.0), 0.0, 1.0)
		w = lerpf(w_base, minf(w_base, 26.0 * resp_mul), jump_t)
		max_v = max_v_body

	var v0_len := v0.length()
	if v0_len > max_v:
		v0 = v0 * (max_v / v0_len)

	var x0 := -err
	var e_w := exp(-w * dt)
	var c2 := v0 + w * x0
	var x1 := (x0 + c2 * dt) * e_w
	var v1 := (v0 - w * c2 * dt) * e_w
	var v1_len := v1.length()
	if v1_len > max_v:
		v1 = v1 * (max_v / v1_len)

	var d_rot := x1 - x0
	var d_ang := d_rot.length()
	var max_step := max_v * dt
	if d_ang > max_step and d_ang > 1e-9:
		d_rot = d_rot * (max_step / d_ang)
		d_ang = max_step

	var q_next := q_cur
	if d_ang > 1e-7:
		q_next = (Quaternion(d_rot / d_ang, d_ang) * q_cur).normalized()
	if not q_next.is_finite() or not v1.is_finite():
		return [q_cur, Vector3.ZERO]
	return [q_next, v1]
