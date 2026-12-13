extends SceneTree

const VmcInterpolatorScript := preload("res://scripts/core/vmc_interpolator.gd")

var _ok := true


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	_run_tests()
	print("TEST_VMC_INTERPOLATOR=", "PASS" if _ok else "FAIL")
	quit(0 if _ok else 1)


func _run_tests() -> void:
	# 1) 初回フレームは補間遅延なく即座に一致する
	var interp := VmcInterpolatorScript.new()
	var q_init := Quaternion(Vector3.UP, deg_to_rad(35.0)).normalized()
	var q_root0 := Quaternion(Vector3.RIGHT, deg_to_rad(12.0)).normalized()
	var hips0 := Vector3(0.15, -0.05, 0.2)
	interp.push_frame({"leftHand": q_init}, true, hips0, true, q_root0, 0.0)
	var st0: Dictionary = interp.step(1.0 / 60.0, true, 0.5)
	var got0: Quaternion = st0["bones"]["leftHand"]
	_check("初回フレームのボーン回転が即座に一致する", absf(got0.dot(q_init)) > 0.9999)
	_check("初回フレームのルート移動・回転が一致する",
		(st0["hips_offset"] as Vector3).distance_to(hips0) < 1e-5
		and absf((st0["root_rot"] as Quaternion).dot(q_root0)) > 0.9999)

	# 2) 15 Hz の手振り入力を 60 Hz で描画したとき、階段状の停止がなく滑らかに補間される
	var interp_w := VmcInterpolatorScript.new()
	var raw_steps_deg: Array[float] = []
	var ren_steps_deg: Array[float] = []
	var prev_raw := Quaternion.IDENTITY
	var prev_ren := Quaternion.IDENTITY
	var t_now := 0.0
	var dt60 := 1.0 / 60.0
	var prev_pkt_idx := -1
	var nonzero_subframes := 0
	for f in range(80):
		var pkt_idx := f / 4  # 60Hz / 4 = 15Hz ごとに新パケット到着
		if pkt_idx != prev_pkt_idx:
			prev_pkt_idx = pkt_idx
			var tp := float(pkt_idx) / 15.0
			var ang := deg_to_rad(40.0) * sin(TAU * 1.2 * tp)
			var q_raw := Quaternion(Vector3.FORWARD, ang).normalized()
			if pkt_idx > 0:
				raw_steps_deg.append(rad_to_deg(prev_raw.angle_to(q_raw)))
			prev_raw = q_raw
			interp_w.push_frame({"leftHand": q_raw}, false, Vector3.ZERO, false, Quaternion.IDENTITY, t_now)
		var st_w: Dictionary = interp_w.step(dt60, true, 0.5)
		var q_ren: Quaternion = st_w["bones"]["leftHand"]
		if f >= 16:
			var step_deg := rad_to_deg(prev_ren.angle_to(q_ren))
			ren_steps_deg.append(step_deg)
			if step_deg > 0.1:
				nonzero_subframes += 1
		prev_ren = q_ren
		t_now += dt60
	var max_raw := 0.0
	for v in raw_steps_deg:
		max_raw = maxf(max_raw, v)
	var max_ren := 0.0
	for v in ren_steps_deg:
		max_ren = maxf(max_ren, v)
	_check("15Hz入力の60Hz補間で最大フレームステップが大幅に平滑化される (raw=%.1f°, ren=%.1f°)" % [max_raw, max_ren],
		max_ren < max_raw * 0.45 and nonzero_subframes >= 55)

	# 3) 微細な 3° ステップ (15Hz 間隔) に対して 1 パケット区間 (4フレーム=66ms) 内に 75% 以上追従する
	var interp_s := VmcInterpolatorScript.new()
	for p in range(6):
		interp_s.push_frame({"leftHand": Quaternion.IDENTITY}, false, Vector3.ZERO, false, Quaternion.IDENTITY, float(p) / 15.0)
		for _k in range(4):
			interp_s.step(dt60, true, 0.5)
	var q_3 := Quaternion(Vector3.UP, deg_to_rad(3.0)).normalized()
	interp_s.push_frame({"leftHand": q_3}, false, Vector3.ZERO, false, Quaternion.IDENTITY, 6.0 / 15.0)
	var st_3: Dictionary = {}
	for _k in range(4):
		st_3 = interp_s.step(dt60, true, 0.5)
	var ang_3 := rad_to_deg(Quaternion.IDENTITY.angle_to(st_3["bones"]["leftHand"]))
	_check("微細 3° ステップへ 66ms 以内に 75%% 以上追従する (got=%.2f°)" % ang_3, ang_3 >= 2.25)

	# 4) 突発 110° ジャンプは 16.7ms ごとに角速度制限 (<20°/F) され NaN なく目標へ収束する
	var interp_j := VmcInterpolatorScript.new()
	for p in range(4):
		interp_j.push_frame({"leftHand": Quaternion.IDENTITY}, false, Vector3.ZERO, false, Quaternion.IDENTITY, float(p) / 15.0)
		for _k in range(4):
			interp_j.step(dt60, true, 0.5)
	var q_110 := Quaternion(Vector3.RIGHT, deg_to_rad(110.0)).normalized()
	interp_j.push_frame({"leftHand": q_110}, false, Vector3.ZERO, false, Quaternion.IDENTITY, 4.0 / 15.0)
	var prev_j := Quaternion.IDENTITY
	var max_j_step := 0.0
	var all_finite := true
	var q_last := Quaternion.IDENTITY
	for f in range(36):
		if f > 0 and f % 4 == 0:
			interp_j.push_frame({"leftHand": q_110}, false, Vector3.ZERO, false, Quaternion.IDENTITY, (4.0 + float(f) / 4.0) / 15.0)
		var st_j: Dictionary = interp_j.step(dt60, true, 0.5)
		q_last = st_j["bones"]["leftHand"]
		all_finite = all_finite and q_last.is_finite()
		max_j_step = maxf(max_j_step, rad_to_deg(prev_j.angle_to(q_last)))
		prev_j = q_last
	var final_err := rad_to_deg(q_last.angle_to(q_110))
	_check("突発 110° ジャンプは各描画フレーム <20° で滑らかに収束する (max_step=%.2f°, err=%.2f°)" % [max_j_step, final_err],
		all_finite and max_j_step < 20.0 and final_err < 1.0)
