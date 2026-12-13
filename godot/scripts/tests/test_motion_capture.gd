extends SceneTree
## 動きの記録 (motion_recorder.gd) と .vrma の書き出し (vrma_writer.gd) を確かめる。
## 記録 → 書き出し → 読み込み で、同じ姿勢・移動・表情・視線に戻るか。
## 実行: godot --headless --path godot -s res://scripts/tests/test_motion_capture.gd
const L := preload("res://scripts/vrm/vrm_loader.gd")
const V := preload("res://scripts/vrm/vrma_loader.gd")
const W := preload("res://scripts/vrm/vrma_writer.gd")
const R := preload("res://scripts/core/motion_recorder.gd")
const VM := preload("res://scripts/core/video_motion_manager.gd")
var _ok := true
var _dir := ""
var _saved := ""
var _count := 0


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_dir = OS.get_cache_dir().path_join("um_test_motion_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(_dir)
	_test_record()
	_test_convert()
	await _test_video_finish_opens_pose_and_tops_added()
	for f in DirAccess.get_files_at(_dir):
		DirAccess.remove_absolute(_dir.path_join(f))
	DirAccess.remove_absolute(_dir)
	print("TEST_MOTION_CAPTURE_RESULT=", "PASS" if _ok else "FAIL")
	quit(0 if _ok else 1)


func _load(model: String):
	var rt = L.load_vrm(ProjectSettings.globalize_path("res://../assets/samples/" + model + ".vrm"), null).runtime
	rt.manual_step_only = true
	get_root().add_child(rt)
	return rt


## トラッキングのように、骨・腰・目・表情を時刻 t の値にする
func _drive(rt, t: float) -> void:
	rt.vmc_bone_overrides = {
		"hips": Quaternion(Vector3.UP, t * 4.0),  # 1 回転以上 (符号の反転をまたぐ)
		"leftUpperArm": Quaternion(Vector3(0.2, 0.3, -1).normalized(), 0.5 + sin(t * 3.0)),
		"rightIndexProximal": Quaternion(Vector3.BACK, 0.8 * absf(sin(t * 2.0))),
		"leftEye": Quaternion(Vector3.UP, 0.2 * sin(t)), "rightEye": Quaternion(Vector3.UP, 0.2 * sin(t)),
	}
	rt.vmc_hips_offset = Vector3(0.1 * t, -0.05 * t, 0.2 * t)
	rt.has_vmc_hips_offset = true
	rt.expressions.set_weight("aa", clampf(t / 2.0, 0.0, 1.0))
	rt.step(0.0)


func _record(rt, delay: float, length: float, sec: float, stop_at_end: bool):
	var rec = R.new()
	_saved = ""
	_count = 0
	rec.finished.connect(func(p: String, e: String):
		_saved = p
		_count += 1
		if e != "":
			print("error ", e))
	rec.start(delay, length, func() -> String: return W.free_path(_dir, "記録 テスト"))
	var dt := 1.0 / 60.0
	for i in int(round(sec / dt)):
		_drive(rt, maxf(0.0, i * dt - delay))
		rec.process(dt, rt)
	if stop_at_end:
		rec.stop()
	return rec


func _test_record() -> void:
	for model in ["Seed-san", "VRM1_Constraint_Twist_Sample"]:
		var rt = _load(model)
		_record(rt, 0.0, 0.0, 2.0, true)
		_check(model + ": 止めたら保存される", _saved != "" and FileAccess.file_exists(_saved))
		var clip = V.load_vrma(_saved).get("clip")
		_check(model + ": 読み込める (%.2f 秒)" % (clip.duration if clip != null else 0.0), clip != null and absf(clip.duration - 2.0) < 0.05)
		if clip == null:
			continue
		var worst := 0.0
		var hips_err := 0.0
		var pl = V.VrmaPlayer.new()
		pl.add_clip("x", clip)
		for k in 20:
			var t := k * 0.1
			_drive(rt, t)
			var want: Dictionary = rt.last_composed_bones.duplicate()
			var got: Dictionary = clip.evaluate(t, rt.humanoid.hips_rest_height)
			for b in want:
				if b in ["leftEye", "rightEye"]:
					continue
				worst = maxf(worst, rad_to_deg((want[b] as Quaternion).angle_to(got["bones"].get(b, Quaternion.IDENTITY))))
			hips_err = maxf(hips_err, (got["hips_delta"] as Vector3).distance_to(rt.last_hips_delta))
		_check(model + ": 骨の回転が同じ (最大のずれ %.2f 度)" % worst, worst < 0.6)
		_check(model + ": 腰の移動が同じ (最大のずれ %.2f mm)" % (hips_err * 1000.0), hips_err < 0.003)
		var mid: Dictionary = clip.evaluate(1.0, 1.0)
		_check(model + ": 口の動きが残る (%.2f)" % float(mid["expressions"].get("aa", -1.0)), absf(float(mid["expressions"].get("aa", -1.0)) - 0.5) < 0.03)
		# 再生: 視線が目に届く
		rt.vmc_bone_overrides = {}
		rt.has_vmc_hips_offset = false
		rt.animation_player = pl
		pl.play("x", false, 1.0, 0.0)
		pl.time_sec = 1.5
		rt.step(0.0)
		_check(model + ": 視線が残る (%.1f 度)" % rt.lookat._last_yaw_deg, absf(rt.lookat._last_yaw_deg - rad_to_deg(0.2 * sin(1.5))) < 1.0)
		_record(rt, 0.5, 1.0, 3.0, false)
		clip = V.load_vrma(_saved).get("clip") if _saved != "" else null
		_check(model + ": 待ってから、決めた長さで自動で止まる (%.2f 秒)" % (clip.duration if clip != null else -1.0), _count == 1 and clip != null and absf(clip.duration - 1.0) < 0.05)
		_record(rt, 5.0, 0.0, 1.0, true)
		_check(model + ": 待ち時間に止めたら保存しない", _count == 1 and _saved == "")
		rt.free()
	_check("同じ名前があれば番号を足す", W.free_path(_dir, "記録 テスト").get_file() != "記録 テスト.vrma")


## video_motion.py の結果の形から .vrma にする
func _test_convert() -> void:
	var b64 := func(a: Array) -> String: return Marshalls.raw_to_base64(PackedFloat32Array(a).to_byte_array())
	var q := Quaternion(Vector3.BACK, 1.0)
	var d := {"times": b64.call([0.0, 0.5, 1.0]), "hips": b64.call([0, 0, 0, 0, 0.1, 0, 0, 0, 0]),
		"bones": {"rightUpperArm": b64.call([0, 0, 0, 1, q.x, q.y, q.z, q.w, 0, 0, 0, 1])},
		"expressions": {"happy": b64.call([0, 1, 0])}}
	var src := _dir.path_join("m.json")
	var f := FileAccess.open(src, FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()
	var res: Array = VM._convert(src, _dir, "踊り: テスト?")
	_check("動画の結果を .vrma にできる", res[0] != "" and FileAccess.file_exists(res[0]))
	var clip = V.load_vrma(res[0]).get("clip")
	var e: Dictionary = clip.evaluate(0.5, 0.8)
	_check("動画の結果の回転・移動・表情", (e["bones"]["rightUpperArm"] as Quaternion).angle_to(q) < 0.01
		and absf(e["hips_delta"].y - 0.08) < 0.002 and float(e["expressions"]["happy"]) > 0.99)
	_check("壊れた結果は理由を返す", VM._convert(_dir.path_join("none.json"), _dir, "x")[1] != "")


func _test_video_finish_opens_pose_and_tops_added() -> void:
	var tmp_cfg := _dir.path_join("cfg.json")
	var tmp_presets := _dir.path_join("presets")
	var anim_dir := tmp_presets.path_join("animations")
	DirAccess.make_dir_recursive_absolute(anim_dir)
	OS.set_environment("VRMVIEWER_CONFIG", tmp_cfg)
	OS.set_environment("VRMVIEWER_PRESETS_DIR", tmp_presets)
	OS.set_environment("VRMVIEWER_NO_UPDATE_CHECK", "1")
	OS.set_environment("VRMVIEWER_NO_SETTINGS", "1")

	var b64 := func(a: Array) -> String: return Marshalls.raw_to_base64(PackedFloat32Array(a).to_byte_array())
	var src := _dir.path_join("m_ui.json")
	var f := FileAccess.open(src, FileAccess.WRITE)
	f.store_string(JSON.stringify({
		"times": b64.call([0.0, 0.5]),
		"hips": b64.call([0, 0, 0, 0, 0, 0]),
		"bones": {"spine": b64.call([0, 0, 0, 1, 0, 0, 0, 1])},
		"expressions": {},
	}))
	f.close()
	var conv: Array = VM._convert(src, anim_dir, "video_test_clip")
	var vrma_path: String = conv[0]
	var clip_name := vrma_path.get_file().get_basename()

	var m: Node = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(m)
	await process_frame
	await process_frame

	var sw = m.settings_window
	sw._select_tab("Pose")
	sw._tab_anim._search_edit.text = "zzzz_no_match"
	sw._select_tab("Tracking")
	_check("完了前はトラッキングタブにいる", sw._active_tab_id == "Tracking")

	m._on_video_motion_finished(vrma_path, "")
	await process_frame

	var ta = sw._tab_anim
	var first_hdr := ""
	if ta._clip_list_vb.get_child_count() > 0:
		var hdr = ta._clip_list_vb.get_child(0)
		if hdr.get_child_count() > 0 and hdr.get_child(0) is Label:
			first_hdr = (hdr.get_child(0) as Label).text
	_check("動画変換完了でポーズタブへ切り替わる", sw._active_tab_id == "Pose")
	_check("生成された VRMA が再生状態になる", m.vrma_player.playing and m.vrma_player.current_name == clip_name)
	_check("生成された VRMA が検索を解除してリストに表示される", ta._clip_btns.has(clip_name))
	_check("追加カテゴリーがリストの一番上にある", first_hdr.begins_with("追加"))

	m.queue_free()
	await process_frame
	for af in DirAccess.get_files_at(anim_dir):
		DirAccess.remove_absolute(anim_dir.path_join(af))
	if DirAccess.dir_exists_absolute(anim_dir):
		DirAccess.remove_absolute(anim_dir)
	if DirAccess.dir_exists_absolute(tmp_presets):
		DirAccess.remove_absolute(tmp_presets)
