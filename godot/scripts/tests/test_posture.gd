extends SceneTree
## 座る・立つ (posture_layer.gd) と、うつしみらーMin (scenes/min_main.tscn) の絞り込みを確かめる。
## 実行: godot --path godot -s res://scripts/tests/test_posture.gd
var _m: Node
var _f := 0
var _ok := true
var _stand_hips_y := 0.0
var _peace_arm := Quaternion.IDENTITY


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	var tmp := OS.get_temp_dir().path_join("utsushi_test_posture_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(tmp.path_join("presets"))
	OS.set_environment("VRMVIEWER_PRESETS_DIR", tmp.path_join("presets"))
	OS.set_environment("VRMVIEWER_CONFIG", tmp.path_join("config.json"))
	OS.set_environment("VRMVIEWER_WS_PORT", "19187")
	_m = load("res://scenes/min_main.tscn").instantiate()
	get_root().add_child(_m)


func _hips_y() -> float:
	return _m.current_vrm.humanoid.get_bone_world_transform("hips").origin.y


func _rpc(method: String, params: Dictionary = {}) -> Dictionary:
	return _m.call_method_for_sequence(method, params)


func _process(_d: float) -> bool:
	_f += 1
	if _f == 5:
		_check("Min として起動する", _m.min_edition and _m.settings_window == null)
		_check("Min ではトラッキングの命令を断る", not _rpc("tracking.start").get("ok", true))
		_check("Min では小物の命令を断る", not _rpc("set_prop", {"prop": "mic"}).get("ok", true))
		_check("Min ではウィンドウの命令を断る", not _rpc("set_window", {"always_on_top": true}).get("ok", true))
		var lr := _rpc("load_bundled_vrm", {"id": "MikagamiEi"})
		_check("同梱モデルを名前で読み込める", lr.get("ok", false) and _m.current_vrm != null)
		_check("状態に Min と書かれ、トラッキングは無い", _m.get_full_state().get("edition", "") == "min" and not _m.get_full_state().has("tracking"))
		_m.play_animation_internal("Idle_Loop", true, 1.0, 0.0)
	if _f == 40:
		_stand_hips_y = _hips_y()
		var r := _rpc("set_posture", {"posture": "sit"})
		_check("座る命令を受け付ける", r.get("ok", false) and str(r["result"].get("state", "")) == "sitting_down")
		_check("座っている途中は歩けない", not _rpc("walk", {}).get("ok", true))
	if _f == 260:
		_check("座る動きの後は「座って待つ」になる", _m.posture.state == "sit")
		print("hips y stand=", _stand_hips_y, " sit=", _hips_y())
		_check("座ると腰が下がる", _hips_y() < _stand_hips_y - 0.15)
		_m.play_animation_internal("female_pose_peaceshy_01", true, 1.0, 0.0)
	if _f == 300:
		# 座ったまま、上半身は普段のモーション (ピース) のまま
		var pose: Dictionary = _m.vrma_player._last_pose
		var bones: Dictionary = _m.current_vrm.last_composed_bones
		var arm_anim: Quaternion = pose.get("bones", {}).get("rightUpperArm", Quaternion.IDENTITY)
		var arm_now: Quaternion = bones.get("rightUpperArm", Quaternion.IDENTITY)
		_check("座ったまま、腕は普段のモーションのまま", arm_anim.angle_to(arm_now) < deg_to_rad(1.0))
		var leg_anim: Quaternion = pose.get("bones", {}).get("leftUpperLeg", Quaternion.IDENTITY)
		var leg_now: Quaternion = bones.get("leftUpperLeg", Quaternion.IDENTITY)
		_check("座ったまま、脚は座る動き", leg_anim.angle_to(leg_now) > deg_to_rad(30.0))
		_check("座っている間も、文から口を動かせる",
			_rpc("set_lipsync_mode", {"mode": "text"}).get("ok", false) and _rpc("talk", {"text": "こんにちは"}).get("ok", false))
	if _f == 320:
		var r2 := _rpc("set_posture", {"posture": "stand"})
		_check("立つ命令を受け付ける", r2.get("ok", false) and _m.posture.state == "standing_up")
	if _f == 600:
		_check("立ち上がった後は「立っている」", _m.posture.state == "stand" and _m.posture.weight <= 0.0)
		print("hips y after stand=", _hips_y())
		_check("立ち上がると腰が戻る", absf(_hips_y() - _stand_hips_y) < 0.08)
		_rpc("set_posture", {"posture": "sit", "instant": true})
		_check("instant ですぐ座れる", _m.posture.state == "sit")
		var cfg: Dictionary = _m.build_config_dict()
		_check("座っていることを設定に書く", str(cfg.get("posture", {}).get("posture", "")) == "sit")
		_rpc("set_posture", {"posture": "stand", "instant": true})
		_check("instant ですぐ立てる", _m.posture.state == "stand")
		_check("無い動きを指定すると断る", not _rpc("set_posture", {"posture": "sit", "sit_idle_clip": "no_such_clip"}).get("ok", true))
		# 繰り返し用の素材の「最後の 1 コマだけ最初の姿勢に戻る」所は捨てる (座り終わり・立ち終わりで一瞬戻らない)
		var enter = _m.vrma_player.get_clip("Sitting_Enter")
		_check("座る動きの終わりは座った姿のまま", enter != null and enter.evaluate(enter.duration, 0.9)["hips_delta"].y < -0.2)
		var exit_c = _m.vrma_player.get_clip("Sitting_Exit")
		_check("立ち上がる動きの終わりは立った姿のまま", exit_c != null and exit_c.evaluate(exit_c.duration, 0.9)["hips_delta"].y > -0.1)
		# 足を閉じて座る
		var seated: Dictionary = enter.evaluate(enter.duration, 0.9)["bones"]
		var closed: Dictionary = _m.posture.close_legs(seated)
		var kx_open: float = ((seated["leftUpperLeg"] as Quaternion) * Vector3.DOWN).x
		var kx_closed: float = ((closed["leftUpperLeg"] as Quaternion) * Vector3.DOWN).x
		_check("足を閉じると左の太ももが内へ向く", kx_closed < kx_open - 0.05)
		var standing := {"leftUpperLeg": Quaternion.IDENTITY, "rightUpperLeg": Quaternion.IDENTITY}
		_check("立っているときは足を閉じる処理で何も変わらない", (_m.posture.close_legs(standing)["leftUpperLeg"] as Quaternion).is_equal_approx(Quaternion.IDENTITY))
		var lr2: Dictionary = _rpc("set_posture", {"legs_closed": true})
		_check("legs_closed だけを送れる", lr2.get("ok", false) and bool(lr2["result"].get("legs_closed", false)) and _m.posture.state == "stand")
		_check("足を閉じることを設定に書く", bool(_m.build_config_dict().get("posture", {}).get("legs_closed", false)))
		print("RESULT ", "OK" if _ok else "NG")
		quit(0 if _ok else 1)
	return false
