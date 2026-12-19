class_name CaptureManager
extends Node

## Manages PNG Screenshots (including base64 return for MCP), real-time FFmpeg recording,
## Spout2 (OBS), Virtual Camera (Discord/Zoom), and deterministic AI Timeline Sequencer.

signal capture_state_changed

const ConfigManagerScript := preload("res://scripts/core/config_manager.gd")
const I18n := preload("res://scripts/core/i18n.gd")

var bridge: Node
var output_viewport: SubViewport
var bg_manager
var camera_rig
var lighting_rig

var spout_enabled: bool = false
var spout_sender_name: String = "UtsushiMirror"
var vcam_enabled: bool = false
var recording_active: bool = false
var recording_format: String = "mp4"
var recording_fps: int = 60
var recording_path: String = ""
var screenshots_dir: String = "screenshots"
var recordings_dir: String = "recordings"

## 録画に、録画中に流したリップシンクの音を入れる (録画を止めた後に重ねる)
var record_lipsync_audio: bool = true
## リップシンク (lip_sync.gd)。app_controller が渡す
var lip_sync = null
## 録画と一緒に、トラッキングのワイヤー表示も別の動画 (<録画の名前>_wire.mp4) に書き出す
var record_wire: bool = false
## トラッキング (tracking_manager.gd)。app_controller が渡す
var tracking = null

var _record_elapsed: float = 0.0
var _frames_pushed: int = 0
var _audio_segs: Array = []  # {path, offset, start, end} (秒。start / end は録画の中の時間)
var _seg_open := {}
var _seg_session := -1
var _rec_lipsync_audio := true
var _wire_path := ""
var _sequencer_busy: bool = false
var _screenshot_busy: bool = false


func setup(p_bridge: Node, p_out_vp: SubViewport, p_bg_mgr, p_cam_rig, p_light_rig) -> void:
	bridge = p_bridge
	output_viewport = p_out_vp
	bg_manager = p_bg_mgr
	camera_rig = p_cam_rig
	lighting_rig = p_light_rig
	_refresh_viewport_update_mode()


func process_frame(delta: float) -> void:
	if _sequencer_busy or output_viewport == null:
		return
	var need_record := 0
	if recording_active and bridge != null:
		# 録画の時間を実際の時間に合わせる (遅れたら同じ絵を足して追いつく。音とずれないように)
		_record_elapsed += delta
		var due := int(_record_elapsed * float(recording_fps)) + 1 - _frames_pushed
		need_record = clampi(due, 0, 4)
		_track_lipsync()
	if not spout_enabled and not vcam_enabled and need_record == 0:
		return

	var tex := output_viewport.get_texture()
	if tex == null:
		return
	var img := tex.get_image()
	if img == null or img.is_empty():
		return
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)

	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()

	if spout_enabled and bridge != null:
		bridge.send_spout_frame(w, h, data)
	if vcam_enabled and bridge != null:
		bridge.send_vcam_frame(w, h, data)
	if need_record > 0 and bridge != null:
		for i in range(need_record):
			if not bridge.push_recording_frame(data, false):
				break
			_frames_pushed += 1


## 録画の中の今の時間 (秒)
func _video_time() -> float:
	return float(_frames_pushed) / maxf(float(recording_fps), 1.0)


## リップシンクの区間を覚える (始まり・切り替わり・終わり)
func _track_lipsync() -> void:
	if lip_sync == null or not _rec_lipsync_audio:
		return
	var on: bool = lip_sync.active
	if not _seg_open.is_empty() and (not on or lip_sync.session != _seg_session):
		_close_seg()
	if on and _seg_open.is_empty():
		_seg_session = lip_sync.session
		_seg_open = {"path": str(lip_sync.path), "offset": float(lip_sync._t), "start": _video_time()}


func _close_seg() -> void:
	if _seg_open.is_empty():
		return
	_seg_open["end"] = _video_time()
	_audio_segs.append(_seg_open)
	_seg_open = {}


func capture_screenshot(params: Dictionary) -> Dictionary:
	if output_viewport == null:
		return {"ok": false, "error": "Output viewport unavailable"}
	if _sequencer_busy or _screenshot_busy:
		return {"ok": false, "error": "Capture already in progress"}
	_screenshot_busy = true

	var saved_out: Dictionary = bg_manager.output_to_dict() if bg_manager != null else {}
	var override_needed := params.has("transparent") or params.has("width") or params.has("height")
	if override_needed and bg_manager != null:
		var temp_cfg := {}
		if params.get("transparent", null) != null:
			temp_cfg["background_mode"] = "transparent" if bool(params["transparent"]) else "match_main"
		if params.get("width", null) != null:
			temp_cfg["width"] = int(params["width"])
		if params.get("height", null) != null:
			temp_cfg["height"] = int(params["height"])
		bg_manager.apply_output_viewport(temp_cfg)

	output_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw

	var img := output_viewport.get_texture().get_image()
	if img == null or img.is_empty():
		if override_needed and bg_manager != null:
			bg_manager.apply_output_viewport(saved_out)
		_refresh_viewport_update_mode()
		_screenshot_busy = false
		return {"ok": false, "error": "Failed to read viewport image"}

	var out_path := str(params.get("output_path", ""))
	if out_path == "":
		var ts := Time.get_datetime_string_from_system(false, true).replace(":", "").replace("-", "").replace(" ", "_")
		out_path = screenshots_dir.path_join("vrm_" + ts + ".png")

	var abs_out := _resolve_output_path(out_path)
	DirAccess.make_dir_recursive_absolute(abs_out.get_base_dir())
	var err := img.save_png(abs_out)

	var result := {
		"ok": (err == OK),
		"path": abs_out,
		"width": img.get_width(),
		"height": img.get_height(),
	}
	if err != OK:
		result["error"] = "save_png failed: " + str(err)
	elif bool(params.get("return_base64", false)) and bridge != null:
		var png_bytes := img.save_png_to_buffer()
		result["base64_png"] = bridge.encode_png_base64(png_bytes)

	if override_needed and bg_manager != null:
		bg_manager.apply_output_viewport(saved_out)
	_refresh_viewport_update_mode()
	_screenshot_busy = false
	return result


func start_recording(params: Dictionary) -> Dictionary:
	if bridge == null:
		return {"ok": false, "error": "VrmBridge unavailable"}
	if output_viewport == null:
		return {"ok": false, "error": "Output viewport unavailable"}
	if recording_active:
		return {"ok": false, "error": "Already recording"}

	if bg_manager != null and (params.get("width", null) != null or params.get("height", null) != null):
		var vp_ovr := {}
		if params.get("width", null) != null:
			vp_ovr["width"] = int(params["width"])
		if params.get("height", null) != null:
			vp_ovr["height"] = int(params["height"])
		bg_manager.apply_output_viewport(vp_ovr)

	recording_format = str(params.get("format", "mp4"))
	recording_fps = clampi(int(params.get("fps", 60)), 1, 120)
	var ext := "webm" if recording_format == "webm_alpha" else "mp4"
	var out_path := str(params.get("output_path", ""))
	if out_path == "":
		var ts := Time.get_datetime_string_from_system(false, true).replace(":", "").replace("-", "").replace(" ", "_")
		out_path = recordings_dir.path_join("vrm_" + ts + "." + ext)

	var abs_out := _resolve_output_path(out_path)
	DirAccess.make_dir_recursive_absolute(abs_out.get_base_dir())
	var w := output_viewport.size.x
	var h := output_viewport.size.y
	var res: Dictionary = bridge.start_recording(abs_out, w, h, recording_fps, recording_format, "", false)
	if res.get("ok", false):
		recording_active = true
		recording_path = abs_out
		_record_elapsed = 0.0
		_frames_pushed = 0
		_audio_segs.clear()
		_seg_open = {}
		_rec_lipsync_audio = bool(params.get("lipsync_audio", record_lipsync_audio))
		_wire_path = ""
		if bool(params.get("wire", record_wire)) and tracking != null:
			var wp := abs_out.get_basename() + "_wire.mp4"
			if tracking.start_wire(wp, recording_fps):
				_wire_path = wp
		res["wire_path"] = _wire_path
		_refresh_viewport_update_mode()
		capture_state_changed.emit()
	return res


func stop_recording() -> Dictionary:
	if bridge == null or not recording_active:
		return {"ok": false, "error": "Not currently recording"}
	_close_seg()
	recording_active = false
	if _wire_path != "" and tracking != null:
		tracking.stop_wire()
	var res: Dictionary = bridge.stop_recording()
	res["wire_path"] = _wire_path
	_wire_path = ""
	if res.get("ok", false):
		res["path"] = str(res.get("output_path", recording_path))
		if not _audio_segs.is_empty():
			var mx := _mux_lipsync_audio(str(res["path"]))
			res["lipsync_audio"] = mx.get("ok", false)
			if not mx.get("ok", false):
				res["audio_error"] = str(mx.get("error", ""))
	_audio_segs.clear()
	_refresh_viewport_update_mode()
	capture_state_changed.emit()
	return res


## 録画中に流したリップシンクの音を、録画したファイルに重ねる
func _mux_lipsync_audio(video: String) -> Dictionary:
	var paths := PackedStringArray()
	var times := PackedFloat64Array()
	var total := _video_time()
	for s in _audio_segs:
		var st := float(s["start"])
		var en := minf(float(s["end"]), total)
		if en - st < 0.02:
			continue
		paths.append(str(s["path"]))
		times.append_array([float(s["offset"]), st, en])
	if paths.is_empty():
		return {"ok": true}
	return bridge.mux_recording_audio(video, paths, times, recording_format)


func set_spout(params: Dictionary) -> Dictionary:
	if bridge == null:
		return {"ok": false, "error": "VrmBridge unavailable"}
	var en := bool(params.get("enabled", false))
	var sname := str(params.get("sender_name", spout_sender_name))
	if sname == "":
		sname = "UtsushiMirror"
	var res: Dictionary = bridge.set_spout_enabled(en, sname)
	spout_enabled = bool(res.get("enabled", false))
	spout_sender_name = sname
	_refresh_viewport_update_mode()
	capture_state_changed.emit()
	return res


func set_vcam(params: Dictionary) -> Dictionary:
	if bridge == null:
		return {"ok": false, "available": false, "error": "VrmBridge unavailable"}
	var en := bool(params.get("enabled", false))
	var w := output_viewport.size.x if output_viewport != null else 1280
	var h := output_viewport.size.y if output_viewport != null else 720
	var res: Dictionary = bridge.set_vcam_enabled(en, w, h)
	vcam_enabled = bool(res.get("active", false))
	_refresh_viewport_update_mode()
	capture_state_changed.emit()
	return res


func get_vcam_status() -> Dictionary:
	if bridge == null or not bridge.has_method("get_vcam_status_json"):
		return {
			"available": false,
			"active": false,
			"backend": "none",
			"requires_admin_registration": true,
			"is_admin": false,
			"message": "VrmBridge unavailable",
		}
	var parsed = JSON.parse_string(str(bridge.get_vcam_status_json()))
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	if parsed.has("message"):
		parsed["message"] = I18n.t(str(parsed["message"]))
	return parsed


## Min (GPU の無い PC) で、時間割に指定が無いときの速さの既定。
## 1.5 コアの VM で 30 分の動画がほぼ 30 分で書き出せるくらい (見た目の効果はそのまま、細かさとコマ数を落とす)
const MIN_RENDER_FPS := 15
const MIN_RENDER_SCALE := 0.5
const MIN_ENCODER_PRESET := "veryfast"


func render_sequence(seq: Dictionary, app_ctrl) -> Dictionary:
	if bridge == null or output_viewport == null:
		return {"ok": false, "error": "Bridge or OutputViewport unavailable"}
	if _sequencer_busy or recording_active:
		return {"ok": false, "error": "Recorder/sequencer already running"}

	_sequencer_busy = true
	var fps: int = clampi(int(seq.get("fps", 60)), 1, 120)
	var width: int = clampi(int(seq.get("width", 1280)), 64, 3840)
	var height: int = clampi(int(seq.get("height", 720)), 64, 2160)
	var transparent: bool = bool(seq.get("transparent", false))
	var fmt: String = str(seq.get("format", "mp4"))
	var out_path := _resolve_output_path(str(seq.get("output_path", "recordings/sequence.mp4")))
	DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
	var audio_path := str(seq.get("audio_path", ""))
	if audio_path != "":
		audio_path = _resolve_output_path(audio_path)
	var duration_sec: float = maxf(float(seq.get("duration_sec", 1.0)), 0.05)
	var reset_before: bool = bool(seq.get("reset_before_start", false))
	var tracks: Dictionary = seq.get("tracks", {})
	# 速さのための指定 (GPU の無い PC 向け)
	#   render_fps: 違う絵を描くのは 1 秒に何コマか (残りは同じ絵を繰り返す)。既定は fps (Min は 15)
	#   render_scale: 描く大きさの倍率 (0.25〜1)。小さく描いて、ffmpeg で width x height へ拡大する (既定 1、Min は 0.5。Min でも body_cache なら 1)
	#   encoder_preset / crf / encoder_threads: mp4 の圧縮の速さ・画質・スレッド数
	#   cast_shadows: 落ち影を描くか (Min だけ。既定 false = 軽い描き方)。書き出しの間だけ切り替え、終わったら戻す
	#   body_cache: 重ねる方式 (Min だけ。既定 false)。ループのモーションの間は 1 周分だけ描いて使い回し、口と目を重ねる
	var is_min: bool = bool(app_ctrl.get("min_edition"))
	var render_fps: int = clampi(int(seq.get("render_fps", mini(fps, MIN_RENDER_FPS) if is_min else fps)), 1, fps)
	# 重ねる方式では、描くのは前描きの間だけなので、既定でも等倍で描く (動画の配信に耐える画質にする)
	var scale_default: float = 1.0 if (not is_min or bool(seq.get("body_cache", false))) else MIN_RENDER_SCALE
	var render_scale: float = clampf(float(seq.get("render_scale", scale_default)), 0.25, 1.0)
	var rw: int = maxi(int(round(float(width) * render_scale / 2.0)) * 2, 64)
	var rh: int = maxi(int(round(float(height) * render_scale / 2.0)) * 2, 64)
	if bridge.has_method("set_recording_options"):
		var eo := {}
		for k in [["encoder_preset", "preset"], ["crf", "crf"], ["encoder_threads", "threads"]]:
			if seq.has(k[0]):
				eo[k[1]] = seq[k[0]]
		if is_min and not eo.has("preset"):
			eo["preset"] = MIN_ENCODER_PRESET
		if rw != width or rh != height:
			eo["out_width"] = width
			eo["out_height"] = height
		if render_fps != fps:
			eo["out_fps"] = fps
		bridge.set_recording_options(eo)

	var saved_out: Dictionary = bg_manager.output_to_dict() if bg_manager != null else {}
	if bg_manager != null:
		bg_manager.apply_output_viewport({
			"width": rw,
			"height": rh,
			"background_mode": "transparent" if transparent else "match_main",
		})

	var start_res: Dictionary = bridge.start_recording(out_path, rw, rh, render_fps, fmt, audio_path, true)
	if not start_res.get("ok", false):
		if bg_manager != null:
			bg_manager.apply_output_viewport(saved_out)
		_sequencer_busy = false
		_refresh_viewport_update_mode()
		return start_res

	var fx = app_ctrl.get("post_effects")
	if fx != null:
		fx.set_render_scale(float(rw) / float(width))
	var vrm = app_ctrl.current_vrm
	var prev_manual := false
	if vrm != null:
		prev_manual = vrm.manual_step_only
		vrm.manual_step_only = true
		if reset_before:
			vrm.direct_bone_overrides.clear()
			vrm.has_direct_hips_offset = false
			vrm.expressions.reset_all(0.0)
			if vrm.animation_player != null:
				vrm.animation_player.stop()

	var dt := 1.0 / float(render_fps)
	var total_frames := maxi(int(round(duration_sec * float(render_fps))), 1)
	# どこに時間が掛かったか (マイクロ秒): 動きの計算 / 描画 / 絵の取り出し / ffmpeg へ渡す
	var tm := {"step": 0, "render": 0, "read": 0, "push": 0}
	var t_all0 := Time.get_ticks_usec()
	# 書き出しの間は、1 秒あたりのコマ数の上限を外す (速く描けるときに待たない)
	var prev_max_fps := Engine.max_fps
	Engine.max_fps = 0
	var prev_cast = null
	if is_min and seq.has("cast_shadows") and app_ctrl.has_method("set_render_perf"):
		prev_cast = app_ctrl.render_perf.get("cast_shadows", null)
		app_ctrl.set_render_perf({"cast_shadows": bool(seq["cast_shadows"])})
	var used_lite: bool = VrmMtoon.lite_mode
	if vrm != null:
		vrm.prof_enabled = true
		for k in vrm.prof:
			vrm.prof[k] = 0
	var anim_cues: Array = tracks.get("animations", []).duplicate()
	anim_cues.sort_custom(func(a, b): return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0)))
	var next_cue := 0

	var cam_keys: Array = tracks.get("camera", []).duplicate()
	cam_keys.sort_custom(func(a, b): return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0)))

	var expr_keys: Array = tracks.get("expressions", []).duplicate()
	expr_keys.sort_custom(func(a, b): return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0)))

	var bone_keys: Array = tracks.get("bones", []).duplicate()
	bone_keys.sort_custom(func(a, b): return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0)))

	var lookat_keys: Array = tracks.get("lookat", []).duplicate()
	lookat_keys.sort_custom(func(a, b): return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0)))

	var light_keys: Array = tracks.get("lighting", []).duplicate()
	light_keys.sort_custom(func(a, b): return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0)))

	# 決まった時刻に呼ぶ命令 (外部命令の名前と引数)。posture / lipsync / talk は、よく使うものの短い書き方
	var cmd_cues: Array = _sequence_command_cues(tracks)
	var next_cmd := 0
	var cmd_errors: Array = []
	# 口パク・しゃべる・歩く・姿勢も、実際の時間ではなく 1 コマずつ進める (GPU の無い遅い PC でも、口と音がずれない)
	var can_step_motion: bool = app_ctrl.has_method("step_motion")
	var prev_driving: bool = bool(app_ctrl.sequence_driving) if can_step_motion else false
	if can_step_motion:
		app_ctrl.sequence_driving = true
	var lipsync_segs: Array = []
	var lip_open := {}
	var lip_session := -1
	var want_lip_audio: bool = audio_path == "" and bool(seq.get("lipsync_audio", record_lipsync_audio))

	# 重ねる方式の準備
	var bc := _BodyCache.new()
	var bc_note := ""
	if bool(seq.get("body_cache", false)):
		if not is_min:
			bc_note = "body_cache is only available in UtsushiMirrorMin"
		elif not ClassDB.class_exists("VrmFrameCache"):
			bc_note = "VrmFrameCache (vrm-gdext) is not available"
		elif app_ctrl.dynamic_lighting != null and app_ctrl.dynamic_lighting.is_active():
			bc_note = "not used while dynamic lighting is active"
		else:
			bc.enabled = true
			bc.width = rw
			bc.height = rh
			bc.fps = render_fps
			bc.dir = OS.get_user_data_dir().path_join("body_cache")
			DirAccess.make_dir_recursive_absolute(bc.dir)

	var ok_all := true
	for frame in range(total_frames):
		var t := float(frame) * dt
		var t0 := Time.get_ticks_usec()
		var barrier := false
		var bc_slot := -1

		while next_cmd < cmd_cues.size() and float(cmd_cues[next_cmd].get("time_sec", 0.0)) <= t + 1e-5:
			var cc: Dictionary = cmd_cues[next_cmd]
			var cr: Dictionary = app_ctrl.call_method_for_sequence(str(cc.get("method", "")), cc.get("params", {}))
			if not cr.get("ok", false):
				cmd_errors.append({"time_sec": snappedf(t, 0.001), "method": str(cc.get("method", "")), "error": str(cr.get("error", ""))})
			next_cmd += 1
			if not FACE_ONLY_METHODS.has(str(cc.get("method", ""))):
				barrier = true
			vrm = app_ctrl.current_vrm  # モデルを読み替えたとき
			if vrm != null:
				vrm.manual_step_only = true

		while next_cue < anim_cues.size() and float(anim_cues[next_cue].get("time_sec", 0.0)) <= t + 1e-5:
			var cue: Dictionary = anim_cues[next_cue]
			app_ctrl.play_animation_internal(
				str(cue.get("name", "")),
				bool(cue.get("looping", true)),
				float(cue.get("speed", 1.0)),
				float(cue.get("blend_sec", 0.2))
			)
			next_cue += 1

		if not cam_keys.is_empty() and camera_rig != null:
			camera_rig.apply_params(_eval_dict_track(cam_keys, t, ["yaw_deg", "pitch_deg", "distance", "fov_deg"], ["target"]))

		if not light_keys.is_empty() and lighting_rig != null:
			lighting_rig.apply_params(_eval_dict_track(light_keys, t, ["key_azimuth_deg", "key_elevation_deg", "key_energy", "ambient_energy"], []))

		if vrm != null:
			if not expr_keys.is_empty():
				var ew := _eval_map_track(expr_keys, "weights", t)
				vrm.expressions.set_weights(ew, 0.0, false)
			if not bone_keys.is_empty():
				var bm := _eval_bone_track(bone_keys, t)
				for bname in bm["bones"].keys():
					vrm.direct_bone_overrides[bname] = bm["bones"][bname]
				if bm["has_hips"]:
					vrm.direct_hips_offset = bm["hips"]
					vrm.has_direct_hips_offset = true
			if not lookat_keys.is_empty():
				var la := _eval_lookat_track(lookat_keys, t)
				vrm.lookat.mode = la["mode"]
				if la["has_target"]:
					vrm.lookat.manual_target = la["target"]
			if can_step_motion:
				app_ctrl.step_motion(dt)
			if camera_rig != null:
				vrm.lookat_world_target = camera_rig.get_camera_world_position()
			bc_slot = bc.decide(frame, barrier, app_ctrl, vrm) if bc.enabled else -1
			if bc_slot >= 0 and bc.fc.has_frame(bc_slot):
				vrm.step_face_only(dt)
			else:
				vrm.step(dt)

		# 流したリップシンクの区間を覚える (動画の中の時間)
		if want_lip_audio and lip_sync != null:
			var lon: bool = lip_sync.active
			if not lip_open.is_empty() and (not lon or lip_sync.session != lip_session):
				lip_open["end"] = t
				lipsync_segs.append(lip_open)
				lip_open = {}
			if lon and lip_open.is_empty():
				lip_session = lip_sync.session
				lip_open = {"path": str(lip_sync.path), "offset": float(lip_sync._t), "start": t}

		var t1 := Time.get_ticks_usec()
		tm["step"] += t1 - t0

		var data := PackedByteArray()
		if bc_slot >= 0 and bc.fc.has_frame(bc_slot):
			# 覚えた絵に口と目を重ねる (描かない)
			data = bc.fc.compose(bc_slot, _face_weights(vrm))
			bc.composed += 1
			if bc.composed % 30 == 0:
				await get_tree().process_frame
			var t2c := Time.get_ticks_usec()
			tm["compose"] = int(tm.get("compose", 0)) + (t2c - t1)
		elif bc_slot >= 0:
			# ループの 2 周目: 元の絵と、口・目の形ごとの絵を描いて覚え、合成した絵を出す
			var real_eff: Dictionary = vrm.last_effective_expressions.duplicate()
			var base_eff := real_eff.duplicate()
			for k in ["aa", "ih", "ou", "ee", "oh", "blink", "blinkLeft", "blinkRight"]:
				if base_eff.has(k):
					base_eff[k] = 0.0
			vrm.expressions.apply_effective(base_eff)
			var bimg: Image = await _render_rgba()
			if bimg == null:
				ok_all = false
				break
			bc.fc.set_base(bc_slot, bimg.get_data())
			for si in range(FACE_SLOTS.size()):
				var ename: String = FACE_SLOTS[si][0]
				if not vrm.expressions.expressions.has(ename):
					continue
				var veff := base_eff.duplicate()
				veff[ename] = float(FACE_SLOTS[si][1])
				vrm.expressions.apply_effective(veff)
				var vimg: Image = await _render_rgba()
				if vimg == null:
					ok_all = false
					break
				bc.fc.add_variant(bc_slot, si, vimg.get_data())
			if not ok_all:
				break
			vrm.expressions.apply_effective(real_eff)
			data = bc.fc.compose(bc_slot, _face_weights(vrm))
			bc.built += 1
			bc.after_build()
			tm["render"] += Time.get_ticks_usec() - t1
		else:
			output_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			var t2 := Time.get_ticks_usec()
			tm["render"] += t2 - t1

			var img := output_viewport.get_texture().get_image()
			if img == null or img.is_empty():
				ok_all = false
				break
			if img.get_format() != Image.FORMAT_RGBA8:
				img.convert(Image.FORMAT_RGBA8)
			data = img.get_data()
			tm["read"] += Time.get_ticks_usec() - t2
			bc.normal += 1
		var t3 := Time.get_ticks_usec()
		if not bridge.push_recording_frame(data, true):
			ok_all = false
			break
		tm["push"] += Time.get_ticks_usec() - t3

	var t_loop := Time.get_ticks_usec() - t_all0
	Engine.max_fps = prev_max_fps
	if is_min and seq.has("cast_shadows") and app_ctrl.has_method("set_render_perf"):
		app_ctrl.set_render_perf({"cast_shadows": prev_cast})
	if fx != null:
		fx.set_render_scale(1.0)
	var stop_res: Dictionary = bridge.stop_recording()
	var timing := {"frames_rendered": total_frames, "render_size": [rw, rh], "render_fps": render_fps,
		"render_mode": "lite" if used_lite else "standard",
		"body_cache": bc.report(bc_note),
		"loop_sec": snappedf(t_loop / 1e6, 0.01), "finish_sec": snappedf((Time.get_ticks_usec() - t_all0 - t_loop) / 1e6, 0.01)}
	for k in tm:
		timing[k + "_ms_per_frame"] = snappedf(float(tm[k]) / 1000.0 / float(maxi(total_frames, 1)), 0.01)
	if vrm != null and vrm.prof_enabled:
		for k in vrm.prof:
			timing["vrm_" + k + "_ms_per_frame"] = snappedf(float(vrm.prof[k]) / 1000.0 / float(maxi(total_frames, 1)), 0.01)
		vrm.prof_enabled = false
	stop_res["timing"] = timing
	if can_step_motion:
		app_ctrl.sequence_driving = prev_driving
	if vrm != null:
		vrm.manual_step_only = prev_manual
	if not lip_open.is_empty():
		lip_open["end"] = duration_sec
		lipsync_segs.append(lip_open)
	if ok_all and stop_res.get("ok", false) and not lipsync_segs.is_empty():
		var mpaths := PackedStringArray()
		var mtimes := PackedFloat64Array()
		for sg in lipsync_segs:
			var st := float(sg["start"])
			var en := minf(float(sg["end"]), duration_sec)
			if en - st < 0.02:
				continue
			mpaths.append(str(sg["path"]))
			mtimes.append_array([float(sg["offset"]), st, en])
		if not mpaths.is_empty():
			var mx: Dictionary = bridge.mux_recording_audio(str(stop_res.get("output_path", out_path)), mpaths, mtimes, fmt)
			stop_res["lipsync_audio"] = mx.get("ok", false)
			if not mx.get("ok", false):
				stop_res["audio_error"] = str(mx.get("error", ""))
	if not cmd_errors.is_empty():
		stop_res["command_errors"] = cmd_errors
	if bg_manager != null:
		bg_manager.apply_output_viewport(saved_out)
	_sequencer_busy = false
	_refresh_viewport_update_mode()

	if not ok_all:
		return {"ok": false, "error": "Failed during sequence frame capture"}
	return stop_res


## 時間割の tracks から、決まった時刻に呼ぶ命令の一覧を作る (時刻の順)
##   commands: [{time_sec, method, params}]  … どの外部命令でも呼べる (set_background, effects.set, set_posture など)
##   posture:  [{time_sec, posture: "sit"/"stand", instant, speed}]
##   lipsync:  [{time_sec, path, offset_sec, intensity, emotion}]  … 音声・動画ファイルに口を合わせる (音は動画に重ねる)
##   talk:     [{time_sec, text, duration_sec, speed, intensity}] … 文から口を動かす
static func _sequence_command_cues(tracks: Dictionary) -> Array:
	var cues: Array = []
	for c in tracks.get("commands", []):
		if typeof(c) == TYPE_DICTIONARY:
			var p = c.get("params", {})
			cues.append({"time_sec": float(c.get("time_sec", 0.0)), "method": str(c.get("method", "")),
				"params": p if typeof(p) == TYPE_DICTIONARY else {}})
	for c in tracks.get("posture", []):
		if typeof(c) == TYPE_DICTIONARY:
			cues.append({"time_sec": float(c.get("time_sec", 0.0)), "method": "set_posture", "params": c})
	for c in tracks.get("lipsync", []):
		if typeof(c) == TYPE_DICTIONARY:
			var lp: Dictionary = c.duplicate()
			lp["play_audio"] = false  # 音は書き出した後で動画に重ねる
			cues.append({"time_sec": float(c.get("time_sec", 0.0)), "method": "set_lipsync_mode", "params": {"mode": "audio"}})
			cues.append({"time_sec": float(c.get("time_sec", 0.0)), "method": "lipsync", "params": lp})
	for c in tracks.get("talk", []):
		if typeof(c) == TYPE_DICTIONARY:
			cues.append({"time_sec": float(c.get("time_sec", 0.0)), "method": "set_lipsync_mode", "params": {"mode": "text"}})
			cues.append({"time_sec": float(c.get("time_sec", 0.0)), "method": "talk", "params": c})
	# 同じ時刻は書いた順のまま (sort_custom は安定でないので、番号で並べる)
	for i in range(cues.size()):
		cues[i]["_i"] = i
	cues.sort_custom(func(a, b):
		var ta := float(a["time_sec"])
		var tb := float(b["time_sec"])
		return ta < tb or (is_equal_approx(ta, tb) and int(a["_i"]) < int(b["_i"])))
	return cues


func to_dict() -> Dictionary:
	return {
		"spout_enabled": spout_enabled,
		"spout_sender_name": spout_sender_name,
		"vcam_enabled": vcam_enabled,
		"recording_active": recording_active,
		"recording_path": recording_path,
		"screenshots_dir": screenshots_dir,
		"recordings_dir": recordings_dir,
		"record_lipsync_audio": record_lipsync_audio,
		"record_wire": record_wire,
	}


func _refresh_viewport_update_mode() -> void:
	if output_viewport == null:
		return
	if spout_enabled or vcam_enabled or recording_active:
		output_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	else:
		output_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


static func _resolve_output_path(p: String) -> String:
	if p.begins_with("res://") or p.begins_with("user://"):
		return ProjectSettings.globalize_path(p)
	if p.is_absolute_path():
		return p
	return ConfigManagerScript.get_app_root_dir().path_join(p)


static func _ease(t: float, easing: String) -> float:
	var x := clampf(t, 0.0, 1.0)
	match easing:
		"step":
			return 0.0 if x < 1.0 else 1.0
		"ease_in":
			return x * x
		"ease_out":
			return 1.0 - (1.0 - x) * (1.0 - x)
		"ease_in_out":
			return x * x * (3.0 - 2.0 * x)
		_:
			return x


static func _eval_dict_track(keys: Array, t: float, scalar_fields: Array, vec3_fields: Array) -> Dictionary:
	var n := keys.size()
	if n == 0:
		return {}
	if t <= float(keys[0].get("time_sec", 0.0)):
		return keys[0]
	if t >= float(keys[n - 1].get("time_sec", 0.0)):
		return keys[n - 1]
	var i := 0
	while i + 1 < n and float(keys[i + 1].get("time_sec", 0.0)) < t:
		i += 1
	var k0: Dictionary = keys[i]
	var k1: Dictionary = keys[i + 1]
	var t0 := float(k0.get("time_sec", 0.0))
	var t1 := float(k1.get("time_sec", 0.0))
	var alpha := _ease((t - t0) / maxf(t1 - t0, 1e-6), str(k1.get("easing", "linear")))
	var out := {}
	for f in scalar_fields:
		if k0.get(f, null) != null and k1.get(f, null) != null:
			out[f] = lerpf(float(k0[f]), float(k1[f]), alpha)
		elif k1.get(f, null) != null:
			out[f] = float(k1[f])
		elif k0.get(f, null) != null:
			out[f] = float(k0[f])
	for vf in vec3_fields:
		if typeof(k0.get(vf, null)) == TYPE_ARRAY and typeof(k1.get(vf, null)) == TYPE_ARRAY:
			var a: Array = k0[vf]
			var b: Array = k1[vf]
			out[vf] = [
				lerpf(float(a[0]), float(b[0]), alpha),
				lerpf(float(a[1]), float(b[1]), alpha),
				lerpf(float(a[2]), float(b[2]), alpha),
			]
	return out


static func _eval_map_track(keys: Array, field: String, t: float) -> Dictionary:
	var n := keys.size()
	if n == 0:
		return {}
	if t <= float(keys[0].get("time_sec", 0.0)):
		return keys[0].get(field, {})
	if t >= float(keys[n - 1].get("time_sec", 0.0)):
		return keys[n - 1].get(field, {})
	var i := 0
	while i + 1 < n and float(keys[i + 1].get("time_sec", 0.0)) < t:
		i += 1
	var k0: Dictionary = keys[i]
	var k1: Dictionary = keys[i + 1]
	var t0 := float(k0.get("time_sec", 0.0))
	var t1 := float(k1.get("time_sec", 0.0))
	var alpha := _ease((t - t0) / maxf(t1 - t0, 1e-6), str(k1.get("easing", "linear")))
	var m0: Dictionary = k0.get(field, {})
	var m1: Dictionary = k1.get(field, {})
	var out := {}
	for k in m0.keys():
		out[k] = lerpf(float(m0[k]), float(m1.get(k, 0.0)), alpha)
	for k in m1.keys():
		if not out.has(k):
			out[k] = lerpf(0.0, float(m1[k]), alpha)
	return out


static func _eval_bone_track(keys: Array, t: float) -> Dictionary:
	var n := keys.size()
	if n == 0:
		return {"bones": {}, "has_hips": false, "hips": Vector3.ZERO}
	var i := 0
	if t <= float(keys[0].get("time_sec", 0.0)):
		i = 0
	elif t >= float(keys[n - 1].get("time_sec", 0.0)):
		i = n - 1
	else:
		while i + 1 < n and float(keys[i + 1].get("time_sec", 0.0)) < t:
			i += 1
	var k0: Dictionary = keys[i]
	var k1: Dictionary = keys[mini(i + 1, n - 1)]
	var t0 := float(k0.get("time_sec", 0.0))
	var t1 := float(k1.get("time_sec", 0.0))
	var alpha := 0.0 if i == n - 1 or t <= t0 else _ease((t - t0) / maxf(t1 - t0, 1e-6), str(k1.get("easing", "linear")))
	var b0: Dictionary = k0.get("bones_euler_deg", {})
	var b1: Dictionary = k1.get("bones_euler_deg", {})
	var seen := {}
	for k in b0.keys():
		seen[k] = true
	for k in b1.keys():
		seen[k] = true
	var out_bones := {}
	for bname in seen.keys():
		var e0: Array = b0.get(bname, [0.0, 0.0, 0.0])
		var e1: Array = b1.get(bname, [0.0, 0.0, 0.0])
		var q0 := Quaternion.from_euler(Vector3(deg_to_rad(float(e0[0])), deg_to_rad(float(e0[1])), deg_to_rad(float(e0[2]))))
		var q1 := Quaternion.from_euler(Vector3(deg_to_rad(float(e1[0])), deg_to_rad(float(e1[1])), deg_to_rad(float(e1[2]))))
		if q0.dot(q1) < 0.0:
			q1 = -q1
		out_bones[str(bname)] = q0.slerp(q1, alpha).normalized()
	var has_hips := (k0.get("hips_position", null) != null or k1.get("hips_position", null) != null)
	var hips := Vector3.ZERO
	if has_hips:
		var h0: Array = k0.get("hips_position", [0.0, 0.0, 0.0]) if k0.get("hips_position", null) != null else [0.0, 0.0, 0.0]
		var h1: Array = k1.get("hips_position", h0) if k1.get("hips_position", null) != null else h0
		hips = Vector3(lerpf(float(h0[0]), float(h1[0]), alpha), lerpf(float(h0[1]), float(h1[1]), alpha), lerpf(float(h0[2]), float(h1[2]), alpha))
	return {"bones": out_bones, "has_hips": has_hips, "hips": hips}


static func _eval_lookat_track(keys: Array, t: float) -> Dictionary:
	var d := _eval_dict_track(keys, t, [], ["target"])
	var mode_str := str(keys[0].get("mode", "camera"))
	for k in keys:
		if float(k.get("time_sec", 0.0)) <= t:
			mode_str = str(k.get("mode", mode_str))
	var has_t := typeof(d.get("target", null)) == TYPE_ARRAY
	var tgt := Vector3.ZERO
	if has_t:
		var a: Array = d["target"]
		tgt = Vector3(float(a[0]), float(a[1]), float(a[2]))
	return {"mode": mode_str, "has_target": has_t, "target": tgt}


# ------------------------------------------------------------ 重ねる方式 (body_cache)

## 重ねる区間の中でも呼んでよい命令 (口と表情の元を動かすだけで、体・カメラ・光は変えない)
const FACE_ONLY_METHODS := {"talk": true, "lipsync": true, "set_lipsync_mode": true, "stop_talk": true, "stop_lipsync": true}
## 重ねる形: 口の あ・い・う・え・お と、目を閉じる形・半分閉じる形 (VrmFrameCache の slot の順)。[表情の名前, 効き]
const FACE_SLOTS: Array = [["aa", 1.0], ["ih", 1.0], ["ou", 1.0], ["ee", 1.0], ["oh", 1.0], ["blink", 1.0], ["blink", 0.5],
	["aa", 0.5], ["ih", 0.5], ["ou", 0.5], ["ee", 0.5], ["oh", 0.5]]
## 口の半開きの絵の番号 (FACE_SLOTS の中で、口の全開の番号 + この数)
const FACE_MOUTH_HALF_OFFSET := 7
## 口の形 (重みを足し合わせる) の数。残りの目は、絵を混ぜると二重に見えるので、開く・半分・閉じるのどれかに寄せる
const FACE_MOUTH_SLOTS := 5


## 重ねる方式の状態。体の絵に影響するもの (モデル・設定・モーション・ポーズ・口以外の表情・カメラ・光) が
## 同じなら同じ「状態」として、覚えた絵を使い回す。1 周分そろったら、ディスクに書いて次の書き出しでも使う
class _BodyCache:
	const VrmExpressionsScript := preload("res://scripts/vrm/vrm_expressions.gd")
	## 覚えた絵の形式を変えたら上げる (古いファイルを使わないように)
	const BODY_CACHE_VERSION := 2
	## ループするモーションは、この長さに近い回数分を 1 周として覚える (待機の小さな揺れのつなぎ目を目立たなくする)
	const BODY_CACHE_TARGET_SEC := 15.0
	## モーションを流していない (止めたポーズ) ときの 1 周。待機の揺れのつなぎ目が一番小さくなる長さ
	const BODY_CACHE_STATIC_SEC := 15.2
	## メモリに置いておく状態の数と、ディスクに残す合計の大きさ (古いものから消す)
	const BODY_CACHE_MEM_ENTRIES := 3
	const BODY_CACHE_DISK_MAX_BYTES := 4294967296

	var enabled := false
	var width := 0
	var height := 0
	var fps := 15
	var dir := ""
	var static_sig := ""
	var entries: Dictionary = {}  # 状態 → VrmFrameCache
	var order: Array = []  # メモリの状態を使った順 (古い → 新しい)
	var saved: Dictionary = {}  # ディスクに書いた状態
	var cur_sig := ""
	var since_frame := 0
	var cycle_frames := 1
	var cycles := 1
	var cycle := 0
	var last_t := 0.0
	var fc = null  # 今の状態の VrmFrameCache
	var composed := 0
	var built := 0
	var normal := 0
	var segments := 0
	var disk_hits := 0
	var disk_saved := 0
	var log: Array = []
	var model_hashes: Dictionary = {}
	var builds: Dictionary = {}  # 状態ごとに描いて覚えたコマの数

	## このコマで使う覚えた絵の番号 (0..)。使わないときは -1。
	## 番号はモーションの位置 (止めたポーズなら待機の揺れの時刻) から決めるので、同じ状態に戻ったときや、
	## 次の書き出しでも、体の絵が飛ばない。まだ覚えていない番号なら、呼んだ側が描いて覚える
	func decide(frame: int, barrier: bool, app_ctrl, vrm) -> int:
		if barrier or static_sig == "":
			static_sig = _static_sig(app_ctrl, vrm)
		var dyn := _dyn_sig(app_ctrl, vrm)
		var sig := "" if dyn == "" else static_sig + "|" + dyn
		var p = app_ctrl.vrma_player
		var looping := dyn.begins_with("loop:")
		if sig != cur_sig:
			cur_sig = sig
			since_frame = frame
			cycle = 0
			fc = null
			if sig != "":
				segments += 1
				_plan(p, looping)
				fc = _find_entry(sig, cycle_frames * cycles)
				if log.size() < 40:
					log.append({"frame": frame, "frames": cycle_frames * cycles, "id": _path(sig).get_file().left(8),
						"found": fc != null, "state": dyn.left(60)})
		if sig == "":
			return -1
		if fc == null:
			# 初めての状態: 移り変わりの途中の状態で覚えた絵を押し出さないよう、1 周続いてから作る
			if frame - since_frame < cycle_frames * cycles:
				if looping:
					_track_cycle(p)
				return -1
			fc = _new_entry(sig, cycle_frames * cycles)
			since_frame = frame - cycle_frames * cycles
		var idx := 0
		if looping:
			_track_cycle(p)
			idx = (cycle % cycles) * cycle_frames + mini(int(round(last_t / p.speed * float(fps))), cycle_frames - 1)
		else:
			var it := 0.0
			if vrm.procedural_idle != null:
				it = float(vrm.procedural_idle._time)
			idx = int(round(fposmod(it, BODY_CACHE_STATIC_SEC) * float(fps))) % cycle_frames
		if fc.has_frame(idx):
			return idx
		# まだ覚えていない: 入ってから 1 周は普通に描いて揺れものを落ち着かせ、その後に描いて覚える
		if frame - since_frame < cycle_frames * cycles:
			return -1
		return idx

	func _track_cycle(p) -> void:
		var t: float = p.time_sec
		if t < last_t - 0.0001:
			cycle += 1
		last_t = t

	## 1 周の長さを決める。ループのモーションは 1 回分のコマ数 × 回数 (合わせて BODY_CACHE_TARGET_SEC に近く)
	func _plan(p, looping: bool) -> void:
		cycles = 1
		if looping:
			var one: float = maxf(p.current_clip.duration, 0.01) / p.speed
			cycle_frames = maxi(int(round(one * float(fps))), 1)
			cycles = maxi(1, int(round(BODY_CACHE_TARGET_SEC / one)))
			last_t = p.time_sec
		else:
			cycle_frames = maxi(int(round(BODY_CACHE_STATIC_SEC * float(fps))), 1)

	## 描いて覚えた後。1 周分そろったらディスクに書く
	func after_build() -> void:
		if fc == null or saved.has(cur_sig):
			return
		var n: int = fc.count()
		builds[cur_sig] = int(builds.get(cur_sig, 0)) + 1
		if fc.frames_present() < n:
			# モーションの長さがコマの整数倍でないと、当たらない番号が少し残ることがある。
			# 1 周より多く描いても欠けが少しだけなら、隣のコマで埋めてそろったことにする
			if int(builds[cur_sig]) < n + n / 4 or fc.frames_present() < n - maxi(2, n / 20):
				return
			fc.fill_missing()
		saved[cur_sig] = true
		if fc.save(_path(cur_sig)):
			disk_saved += 1
			_trim_disk()

	func _path(sig: String) -> String:
		return dir.path_join(sig.sha256_text().left(40) + ".umbc")

	## メモリかディスクにある状態なら返す (ディスクのものは 1 周分そろっている)
	func _find_entry(sig: String, n: int):
		if entries.has(sig):
			_touch(sig)
			return entries[sig]
		var path := _path(sig)
		if not FileAccess.file_exists(path):
			return null
		var c = ClassDB.instantiate("VrmFrameCache")
		if not (c.load(path, width, height) and c.count() == n and c.frames_present() == n):
			return null
		disk_hits += 1
		saved[sig] = true
		_keep(sig, c)
		return c

	func _new_entry(sig: String, n: int):
		var c = ClassDB.instantiate("VrmFrameCache")
		c.reset(width, height, n)
		_keep(sig, c)
		return c

	func _touch(sig: String) -> void:
		order.erase(sig)
		order.append(sig)

	func _keep(sig: String, c) -> void:
		entries[sig] = c
		_touch(sig)
		while order.size() > BODY_CACHE_MEM_ENTRIES:
			var old: String = order.pop_front()
			if old == cur_sig:
				order.append(old)
				continue
			entries.erase(old)

	func _static_sig(app_ctrl, vrm) -> String:
		var cfg: Dictionary = app_ctrl.build_config_dict()
		var parts := {}
		for k in ["model_transform", "spring_bone", "effects", "background", "output", "idle", "animation_hand_fix",
				"posture", "expr_block_by_model", "first_person", "prop"]:
			parts[k] = cfg.get(k, null)
		# モデルは中身で見分ける (同じファイルを写したり、場所を変えたりしても同じモデル)
		var mp: String = vrm.model_path if vrm != null else ""
		if mp != "" and not model_hashes.has(mp):
			model_hashes[mp] = FileAccess.get_sha256(mp)
		parts["model"] = model_hashes.get(mp, mp)
		parts["perf"] = app_ctrl.render_perf
		parts["lite"] = VrmMtoon.lite_mode
		parts["frame"] = [width, height, fps]
		parts["v"] = [BODY_CACHE_VERSION, Engine.get_version_info().get("string", "")]
		return JSON.stringify(parts, "", true)

	## コマごとに変わりうるもの。重ねてはいけない (普通に描く) ときは ""
	func _dyn_sig(app_ctrl, vrm) -> String:
		if vrm == null or vrm.expressions == null:
			return ""
		var out := PackedStringArray()
		var p = app_ctrl.vrma_player
		if p != null and p.current_clip != null and p.playing:
			if p._blend_duration > 0.001 and not p._prev_pose.is_empty():
				return ""  # 前のモーションからのつなぎの途中
			var dur: float = p.current_clip.duration
			if p.looping and not p.paused and p.speed > 0.001:
				out.append("loop:%s:%.3f:%.3f" % [p.current_clip.name, dur, p.speed])
			elif p.paused or (not p.looping and p.time_sec >= dur - 0.0001):
				out.append("hold:%s:%.3f" % [p.current_clip.name, p.time_sec])
			else:
				return ""  # ループしないモーションの途中
		else:
			out.append("still")
		if app_ctrl.posture != null:
			var st := str(app_ctrl.posture.state)
			if st != "stand" and st != "sit":
				return ""  # 座る・立つの途中
			out.append(st)
		var bones: Array = vrm.direct_bone_overrides.keys()
		bones.sort()
		for b in bones:
			var q: Quaternion = vrm.direct_bone_overrides[b]
			out.append("%s:%.3f,%.3f,%.3f,%.3f:%.2f" % [b, q.x, q.y, q.z, q.w, float(vrm.direct_bone_weights.get(b, 1.0))])
		if vrm.has_direct_hips_offset:
			out.append("hips:%.3f,%.3f,%.3f" % [vrm.direct_hips_offset.x, vrm.direct_hips_offset.y, vrm.direct_hips_offset.z])
		var names: Array = vrm.expressions.current_weights.keys()
		names.sort()
		for e in names:
			if VrmExpressionsScript.MOUTH_SET.has(e) or VrmExpressionsScript.BLINK_SET.has(e) or VrmExpressionsScript.LOOKAT_SET.has(e):
				continue
			var w := float(vrm.expressions.current_weights[e])
			if w > 0.01:
				out.append("%s=%.2f" % [e, w])
		if vrm.lookat != null:
			out.append("look:%s:%.2f,%.2f,%.2f" % [vrm.lookat.mode, vrm.lookat.manual_target.x, vrm.lookat.manual_target.y, vrm.lookat.manual_target.z])
		out.append(JSON.stringify(app_ctrl.camera_rig.to_dict(), "", true))
		out.append(JSON.stringify(app_ctrl.lighting_rig.to_dict(), "", true))
		return "|".join(out)

	## ディスクの覚えた絵が大きくなりすぎたら、使っていない古いものから消す
	func _trim_disk() -> void:
		var files: Array = []
		var total := 0
		for fn in DirAccess.get_files_at(dir):
			if not fn.ends_with(".umbc"):
				continue
			var path := dir.path_join(fn)
			var f := FileAccess.open(path, FileAccess.READ)
			var sz := 0
			if f != null:
				sz = f.get_length()
				f.close()
			total += sz
			files.append([FileAccess.get_modified_time(path), path, sz])
		files.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
		while total > BODY_CACHE_DISK_MAX_BYTES and files.size() > 1:
			var old: Array = files.pop_front()
			DirAccess.remove_absolute(str(old[1]))
			total -= int(old[2])

	func report(note: String) -> Dictionary:
		var d := {"enabled": enabled, "frames_composed": composed, "frames_built": built, "frames_drawn": normal,
			"segments": segments, "loaded_from_disk": disk_hits, "saved_to_disk": disk_saved}
		var mem := 0
		for k in entries:
			mem += int(entries[k].memory_bytes())
		d["memory_mb"] = snappedf(float(mem) / 1048576.0, 0.1)
		if dir != "":
			d["dir"] = dir
		if OS.get_environment("UMMIN_BODY_CACHE_LOG") == "1":
			var ents := []
			for k in entries:
				ents.append([_path(k).get_file().left(8), entries[k].count(), entries[k].frames_present(), saved.has(k)])
			d["entries"] = ents
			d["log"] = log
			d["static_sig"] = static_sig
		if note != "":
			d["note"] = note
		return d


## 今の口と目の効き (FACE_SLOTS の順)
func _face_weights(vrm) -> PackedFloat32Array:
	var w := PackedFloat32Array()
	w.resize(FACE_SLOTS.size())
	if vrm == null:
		return w
	var eff: Dictionary = vrm.last_effective_expressions
	# 口は、閉じた・半開き・全開の 3 枚の間をつなぐ (全開の絵を薄く重ねると、口が透けて見えるため)
	for i in range(FACE_MOUTH_SLOTS):
		var m := clampf(float(eff.get(FACE_SLOTS[i][0], 0.0)), 0.0, 1.0)
		if m <= 0.5:
			w[i + FACE_MOUTH_HALF_OFFSET] = m / 0.5
		else:
			var a := (m - 0.5) / 0.5
			w[i + FACE_MOUTH_HALF_OFFSET] = 1.0 - a
			w[i] = a
	var b := float(eff.get("blink", 0.0))
	if b >= 0.75:
		w[5] = 1.0
	elif b >= 0.25:
		w[6] = 1.0
	return w


## 出力の画面を 1 回描いて、RGBA8 の絵を返す (失敗したら null)
func _render_rgba() -> Image:
	output_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var img := output_viewport.get_texture().get_image()
	if img == null or img.is_empty():
		return null
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img

