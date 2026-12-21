extends Node3D

## Master coordinator connecting VrmBridge (WS/OSC/Platform), VRM 1.0 runtime,
## CameraRig, LightingRig, BackgroundManager, HotkeyManager, CaptureManager,
## ConfigManager, and the separate SettingsWindow.

signal state_changed
signal model_loaded(info: Dictionary)

const VrmLoaderScript := preload("res://scripts/vrm/vrm_loader.gd")
const VrmHumanoidScript := preload("res://scripts/vrm/vrm_humanoid.gd")
const VrmaLoaderScript := preload("res://scripts/vrm/vrma_loader.gd")
const AnimCategoryScript := preload("res://scripts/core/anim_category.gd")
const NpzMotionLoaderScript := preload("res://scripts/vrm/npz_motion_loader.gd")
const MotionDirectorScript := preload("res://scripts/core/motion_director.gd")
const LipSyncScript := preload("res://scripts/core/lip_sync.gd")
const VrmExpressionsScript := preload("res://scripts/vrm/vrm_expressions.gd")
const ProceduralIdleScript := preload("res://scripts/core/procedural_idle.gd")
const TrackingManagerScript := preload("res://scripts/core/tracking_manager.gd")
const VrmPropsScript := preload("res://scripts/vrm/vrm_props.gd")
const DynamicLightingScript := preload("res://scripts/core/dynamic_lighting.gd")
const FfmpegManagerScript := preload("res://scripts/core/ffmpeg_manager.gd")
const UpdateCheckerScript := preload("res://scripts/core/update_checker.gd")
const PostEffectsScript := preload("res://scripts/core/post_effects.gd")
const MotionRecorderScript := preload("res://scripts/core/motion_recorder.gd")
const VideoMotionManagerScript := preload("res://scripts/core/video_motion_manager.gd")
const VrmaWriterScript := preload("res://scripts/vrm/vrma_writer.gd")
const ConfigManagerScript := preload("res://scripts/core/config_manager.gd")
const BundledModelsScript := preload("res://scripts/core/bundled_models.gd")
const VmcInterpolatorScript := preload("res://scripts/core/vmc_interpolator.gd")
const UiThemeScript := preload("res://scripts/ui/ui_theme.gd")
const I18n := preload("res://scripts/core/i18n.gd")
const PostureLayerScript := preload("res://scripts/core/posture_layer.gd")

@onready var bridge: VrmBridge = $VrmBridge
@onready var main_bg_layer: CanvasLayer = $MainBgLayer
@onready var main_bg_rect: ColorRect = $MainBgLayer/MainBgRect
@onready var main_bg_image: TextureRect = $MainBgLayer/MainBgImage
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var key_light: DirectionalLight3D = $KeyLight
@onready var fill_light: DirectionalLight3D = $FillLight
@onready var rim_light: DirectionalLight3D = $RimLight
@onready var main_camera: Camera3D = $MainCamera
@onready var model_root: Node3D = $ModelRoot

@onready var camera_rig = $CameraRig
@onready var lighting_rig = $LightingRig
@onready var bg_manager = $BackgroundManager
@onready var hotkey_manager = $HotkeyManager
@onready var capture_manager = $CaptureManager

@onready var output_viewport: SubViewport = $OutputViewport
@onready var output_bg_rect: ColorRect = $OutputViewport/OutputBgLayer/OutputBgRect
@onready var output_bg_image: TextureRect = $OutputViewport/OutputBgLayer/OutputBgImage
@onready var output_camera: Camera3D = $OutputViewport/OutputCamera
@onready var settings_window: Window = get_node_or_null("SettingsWindow")

## うつしみらーMin (UtsushiMirrorMin): Linux の VM で動画を書き出すための軽い版。scenes/min_main.tscn で true にする。
## 設定画面・トラッキング・小物・OBS 連携・仮想カメラ・ショートカット・タスクトレイを使わず、MCP / CLI (WebSocket) だけで操作する。
@export var min_edition: bool = false
## Min で使えない外部命令 (トラッキング・小物・OBS 連携・仮想カメラ・VMC・ショートカット・ウィンドウの見た目)
const MIN_DISABLED_METHODS := {
	"tracking.start": true, "tracking.stop": true, "tracking.status": true, "tracking.set": true,
	"tracking.calibrate": true, "tracking.reset_calibration": true,
	"set_prop": true, "prop_action": true, "list_props": true,
	"set_spout": true, "set_vcam": true, "get_vcam_status": true,
	"get_vmc_settings": true, "set_vmc_settings": true, "set_hotkeys": true,
	"set_window": true, "restore_normal_window": true,
}

var current_vrm = null
var vrma_player
## 外部からの「しゃべる」「歩く」
var motion
var lip_sync
## 口の動きをどこから作るか: "off" (なし) / "audio" (音声から) / "text" (テキストから)
var lipsync_mode: String = "audio"
const LIPSYNC_MODES := ["off", "audio", "text"]
const LIPSYNC_MODE_NAMES := {"off": "なし", "audio": "音声から", "text": "テキストから"}
var procedural_idle
## 下半身の姿勢 (座る・立つ)
var posture
## 時間割で動画を作っている間 (capture_manager.render_sequence)。動き・口パク・姿勢は 1 コマずつ時間割が進める
var sequence_driving: bool = false
var recent_vrm_paths: Array[String] = []
## モデルごとの、表情のブロック (override の block) の強度 (モデルの絶対パス -> 0〜1)。無いモデルは 1 (仕様どおり)
var expr_block_by_model: Dictionary = {}
## 書き出した・読み込んだ設定ファイル (.umset) の場所。新しい順。
var recent_settings_paths: Array[String] = []
const RECENT_SETTINGS_MAX := 10
var ws_port: int = 19100
var osc_port: int = 39539
var vmc_recv_enabled: bool = true
var vmc_recv_bind_lan: bool = false
var vmc_recv_apply_root: bool = true
var vmc_recv_apply_bones: bool = true
var vmc_recv_apply_expressions: bool = true
var vmc_recv_apply_camera: bool = false
var vmc_send_enabled: bool = false
var vmc_send_host: String = "127.0.0.1"
var vmc_send_port: int = 39540
var vmc_send_fps: int = 60
var vmc_send_bones: bool = true
var vmc_send_expressions: bool = true
var vmc_send_camera: bool = false
var vmc_send_vrm0_names: bool = true
var _vmc_send_accum: float = 0.0
var _last_vmc_blend_apply_msec: int = 0
var _last_vmc_err: String = ""
var _last_animation: String = "for-test_a-pose"
## 手に持つ小物 {prop, hand}
var prop_settings: Dictionary = {"prop": "", "hand": "right", "scales": {}, "drink_color": "#a85a12",
	"pad_color": "#2b2e35", "phone_image": "", "stand_auto": true, "stand_height": 1.45}
var dynamic_lighting = null  # 動くライティング (YAML)
var _last_lookat_mode: String = "camera"
var _last_lookat_manual_target: Vector3 = Vector3(0.0, 1.4, 2.0)
var _last_first_person: bool = false
var _shutting_down: bool = false
var tracking = TrackingManagerScript.new()
var video_motion = VideoMotionManagerScript.new()
var motion_recorder = MotionRecorderScript.new()
var video_motion_path := ""   # 最後に動画から作った .vrma
var motion_record_path := ""  # 最後に記録した .vrma
var ffmpeg = FfmpegManagerScript.new()
var updater = UpdateCheckerScript.new()
var _manual_expr_overrides: Dictionary = {} # ename -> true (UI/hotkey で固定中の表情)

const VMC_AUTO_EMOTION_KEYS := {"happy": true, "angry": true, "surprised": true, "sad": true, "relaxed": true}
var post_effects = PostEffectsScript.new()
var _last_vmc_msec: int = 0
var _vmc_interp = VmcInterpolatorScript.new()
const SPRING_PRESETS := {
	"default": {"gravity_scale": 1.0, "stiffness_scale": 1.0, "drag_scale": 1.0, "inertia_scale": 1.0, "tip_flexibility": 0.0, "wind_turbulence": 0.35},
	"silky": {"gravity_scale": 1.10, "stiffness_scale": 0.55, "drag_scale": 0.45, "inertia_scale": 1.35, "tip_flexibility": 0.65, "wind_turbulence": 0.45},
	"heavy": {"gravity_scale": 1.90, "stiffness_scale": 0.70, "drag_scale": 1.35, "inertia_scale": 1.25, "tip_flexibility": 0.30, "wind_turbulence": 0.20},
	"fluffy": {"gravity_scale": 0.45, "stiffness_scale": 0.35, "drag_scale": 0.38, "inertia_scale": 1.50, "tip_flexibility": 0.80, "wind_turbulence": 0.60},
}

var _spring_enabled: bool = true
var _spring_gravity_scale: float = 1.0
var _spring_stiffness_scale: float = 1.0
var _spring_drag_scale: float = 1.0
var _spring_inertia_scale: float = 1.0
var _spring_tip_flexibility: float = 0.0
var _spring_wind_turbulence: float = 0.35
var _spring_floor_collision: bool = true
var _spring_preset: String = "default"
var _spring_wind: Vector3 = Vector3.ZERO
var _direct_bone_euler_deg: Dictionary = {}
var _cfg_settings_visible: bool = true
var language_mode: String = "auto"

var _overlay_layer: CanvasLayer = null
var _overlay_title_lbl: Label = null
var _overlay_sub_lbl: Label = null
var _overlay_guide_lbl: Label = null
var _overlay_btn_open: Button = null
var _overlay_bundled_lbl: Label = null
var _overlay_bundled_row: HBoxContainer = null
var _overlay_bundled_cards: Array[Dictionary] = []
var _overlay_btn_settings: Button = null
var _toast_layer: CanvasLayer = null
var _overlay_error_lbl: Label = null
var _context_menu: PopupMenu = null
var _ctx_file_menu: PopupMenu = null
var _ctx_bundled_menu: PopupMenu = null
var _ctx_bundled_paths: Array[String] = []
var _ctx_cam_menu: PopupMenu = null
var _ctx_expr_menu: PopupMenu = null
var _ctx_prop_menu: PopupMenu = null
var _ctx_anim_menu: PopupMenu = null
var _ctx_anim_names: Array[String] = []  # 右クリックの動きの小メニューの id → 名前
var _ctx_bg_menu: PopupMenu = null
var _main_dialog_vrm: FileDialog = null
var _main_dialog_vrma: FileDialog = null
var _main_dialog_bg_img: FileDialog = null
var _main_dialog_bg_video: FileDialog = null

const VMC_EXPR_ALIASES := {
	"Joy": "happy",
	"Sorrow": "sad",
	"Fun": "relaxed",
	"Angry": "angry",
	"Surprised": "surprised",
	"Neutral": "neutral",
	"A": "aa",
	"I": "ih",
	"U": "ou",
	"E": "ee",
	"O": "oh",
	"Blink": "blink",
	"Blink_L": "blinkLeft",
	"Blink_R": "blinkRight",
}
const VMC_EXPR_LOWER := {
	"joy": "happy",
	"happy": "happy",
	"sorrow": "sad",
	"sad": "sad",
	"fun": "relaxed",
	"relaxed": "relaxed",
	"angry": "angry",
	"surprised": "surprised",
	"surprise": "surprised",
	"neutral": "neutral",
	"a": "aa",
	"aa": "aa",
	"i": "ih",
	"ih": "ih",
	"u": "ou",
	"ou": "ou",
	"e": "ee",
	"ee": "ee",
	"o": "oh",
	"oh": "oh",
	"blink": "blink",
	"blink_l": "blinkLeft",
	"blinkl": "blinkLeft",
	"blinkleft": "blinkLeft",
	"blink_r": "blinkRight",
	"blinkr": "blinkRight",
	"blinkright": "blinkRight",
	"lookup": "lookUp",
	"lookdown": "lookDown",
	"lookleft": "lookLeft",
	"lookright": "lookRight",
}
const VRM0_EXPR_EXPORT_MAP := {
	"happy": "Joy",
	"sad": "Sorrow",
	"relaxed": "Fun",
	"angry": "Angry",
	"surprised": "Surprised",
	"neutral": "Neutral",
	"aa": "A",
	"ih": "I",
	"ou": "U",
	"ee": "E",
	"oh": "O",
	"blink": "Blink",
	"blinkLeft": "Blink_L",
	"blinkRight": "Blink_R",
	"lookUp": "LookUp",
	"lookDown": "LookDown",
	"lookLeft": "LookLeft",
	"lookRight": "LookRight",
}
static var _vmc_bone_map_lower: Dictionary = {}
static var _vrm_bone_to_vmc_map: Dictionary = {}


func _ready() -> void:
	if output_viewport != null and get_viewport() != null:
		output_viewport.world_3d = get_viewport().world_3d

	vrma_player = VrmaLoaderScript.VrmaPlayer.new()
	motion = MotionDirectorScript.new(self)
	lip_sync = LipSyncScript.new(self)
	procedural_idle = ProceduralIdleScript.new()
	posture = PostureLayerScript.new(self)
	posture.changed.connect(_emit_state_changed)
	_preload_bundled_animations()
	reload_animation_presets()
	if min_edition:
		_setup_min_edition()

	camera_rig.setup(main_camera, output_camera)
	lighting_rig.setup(key_light, fill_light, rim_light, world_env)
	if min_edition:
		set_render_perf(MIN_RENDER_PERF)
		# SubViewport にはプロジェクトの設定が効かないので、輪郭をなめらかにする処理をここで付ける
		set_render_perf({"antialias": OS.get_environment("UMMIN_AA") if OS.has_environment("UMMIN_AA") else "msaa4"})
	# Min ではメイン画面を誰も見ないので、効果は出力にだけ掛ける
	post_effects.attach(null if min_edition else self, output_viewport)
	bg_manager.setup(
		bridge,
		main_bg_layer,
		main_bg_rect,
		main_bg_image,
		world_env,
		output_viewport,
		output_bg_rect,
		output_bg_image,
		output_camera
	)
	dynamic_lighting = DynamicLightingScript.new()
	dynamic_lighting.name = "DynamicLighting"
	add_child(dynamic_lighting)
	dynamic_lighting.setup(lighting_rig, world_env, model_root, presets_dir("lighting"), func():
		return bg_manager.output_camera.environment if bg_manager.output_camera != null else null)
	dynamic_lighting.changed.connect(_emit_state_changed)
	dynamic_lighting.changed.connect(_apply_lite)
	hotkey_manager.setup(bridge)
	capture_manager.setup(bridge, output_viewport, bg_manager, camera_rig, lighting_rig)
	ffmpeg.setup(bridge)
	bg_manager.ffmpeg_path_fn = func() -> String: return str(ffmpeg.refresh().get("path", ""))
	updater.name = "UpdateChecker"
	add_child(updater)
	updater.setup(bridge)
	capture_manager.lip_sync = lip_sync
	capture_manager.tracking = tracking
	video_motion.tracking = tracking
	video_motion.finished.connect(_on_video_motion_finished)
	motion_recorder.finished.connect(_on_motion_recorded)

	hotkey_manager.hotkey_triggered.connect(_on_hotkey_action)
	camera_rig.camera_changed.connect(_emit_state_changed)
	camera_rig.right_clicked.connect(_on_main_right_clicked)
	lighting_rig.lighting_changed.connect(_on_lighting_changed)
	lighting_rig.wind_changed.connect(_on_wind_changed)
	bg_manager.background_changed.connect(_emit_state_changed)
	bg_manager.window_changed.connect(_emit_state_changed)
	bg_manager.background_changed.connect(post_effects.refresh_transparency)
	bg_manager.window_changed.connect(post_effects.refresh_transparency)
	capture_manager.capture_state_changed.connect(_emit_state_changed)

	if not min_edition:
		_build_main_file_dialogs()
		_build_main_overlay()
		_build_context_menu()

	# Load saved config before starting servers so ports/settings apply cleanly
	# 設定ファイル (.umset) を開いて起動したときは、前回のモデルを読まずに、そのファイルの設定を読み込む
	var cmd_settings: String = _cmdline_settings_path()
	var cfg_res: Dictionary = ConfigManagerScript.load_config(_default_config_path())
	if cfg_res.get("ok", false):
		var base_cfg: Dictionary = cfg_res["config"]
		if cmd_settings != "":
			base_cfg.erase("last_vrm_path")
		_apply_config_dict(base_cfg)
	if cmd_settings != "":
		_import_settings_and_notify(cmd_settings)

	var env_ws := OS.get_environment("VRMVIEWER_WS_PORT")
	if env_ws != "" and env_ws.is_valid_int():
		ws_port = int(env_ws)
	var env_osc := OS.get_environment("VRMVIEWER_OSC_PORT")
	if env_osc != "" and env_osc.is_valid_int():
		osc_port = int(env_osc)

	if min_edition:
		# Min は VMC (OSC) を受けも送りもしない
		vmc_recv_enabled = false
		vmc_send_enabled = false
	if bridge != null:
		var ok := bridge.start_servers(ws_port, osc_port)
		_apply_vmc_bridge_config(false)
		print("AppController ready, bridge servers=", ok)

	if settings_window != null and settings_window.has_method("bind_controller"):
		settings_window.bind_controller(self)
		settings_window.files_dropped.connect(_on_files_dropped)
		if OS.get_environment("VRMVIEWER_NO_SETTINGS") == "1" or DisplayServer.get_name() == "headless":
			settings_window.visible = false
		else:
			call_deferred("_startup_show_settings")

	if get_window() != null:
		get_window().files_dropped.connect(_on_files_dropped)

	_update_overlay_visibility()
	_refresh_window_title()
	_emit_state_changed()
	_load_initial_cmdline_model()
	if min_edition:
		return
	_build_tray_icon()
	call_deferred("_ensure_operable_window")
	updater.update_found.connect(func(_v, _u): _emit_state_changed())
	updater.call_deferred("check_on_startup")


## Min の起動時の準備: 窓には何も描かず (3D は出力用の画面だけで描く)、待っている間は CPU を使いすぎないようにする
## 描画と計算を軽くする設定 (GPU の無い PC 向け)。設定ファイルには書かない。
##   shadow_atlas / shadow_filter / shadow_split: lighting_rig.set_perf を参照
##   spring_hz: 揺れものの計算を 1 秒に何回刻むか (30〜240)
##   cast_shadows: 落ち影を描くか (Min だけ)。false のとき、MToon を軽い描き方 (unshaded で光を自前で計算) にする
var render_perf := {}
## Min (GPU の無い Linux) の既定。影の地図を 2 枚・2048 にし、揺れものは 1/60 秒で刻む。落ち影は描かない
const MIN_RENDER_PERF := {"shadow_atlas": 2048, "shadow_filter": "very_low", "shadow_split": "pssm2", "spring_hz": 60.0, "cast_shadows": false}


func set_render_perf(params: Dictionary) -> Dictionary:
	if params.has("spring_hz"):
		if params["spring_hz"] == null:
			render_perf.erase("spring_hz")
		else:
			render_perf["spring_hz"] = clampf(float(params["spring_hz"]), 30.0, 240.0)
	if params.has("cast_shadows"):
		if params["cast_shadows"] == null:
			render_perf.erase("cast_shadows")
		else:
			render_perf["cast_shadows"] = bool(params["cast_shadows"])
	if params.has("antialias"):
		var aa := str(params["antialias"])
		output_viewport.msaa_3d = Viewport.MSAA_4X if aa == "msaa4" else (Viewport.MSAA_2X if aa.begins_with("msaa2") else Viewport.MSAA_DISABLED)
		output_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA if aa.ends_with("smaa") else (
			Viewport.SCREEN_SPACE_AA_FXAA if aa == "fxaa" else Viewport.SCREEN_SPACE_AA_DISABLED)
		render_perf["antialias"] = aa
	_apply_spring_perf()
	_apply_lite()
	var out: Dictionary = lighting_rig.set_perf(params)
	if render_perf.has("spring_hz"):
		out["spring_hz"] = render_perf["spring_hz"]
	out["cast_shadows"] = not VrmMtoon.lite_mode
	out["lite_render"] = VrmMtoon.lite_mode
	return out


## 軽い描き方を使うか: Min で、落ち影を描かない指定のとき。動く照明 (点光源・スポット) を使っている間は、
## 自前の光の計算では出せないので普通の描き方にする
func _want_lite() -> bool:
	if not min_edition or bool(render_perf.get("cast_shadows", true)):
		return false
	return not (dynamic_lighting != null and dynamic_lighting.is_active())


func _apply_lite() -> void:
	var want := _want_lite()
	if VrmMtoon.lite_mode == want and lighting_rig.lite == want:
		return
	VrmMtoon.lite_mode = want
	VrmMtoon.swap_lite(model_root, want)
	lighting_rig.set_lite(want)


func _apply_spring_perf() -> void:
	if current_vrm != null and current_vrm.spring_bone != null:
		current_vrm.spring_bone.substep_hz = float(render_perf.get("spring_hz", 120.0))


func _setup_min_edition() -> void:
	var vp := get_viewport()
	if vp != null:
		vp.disable_3d = true
	if DisplayServer.get_name() != "headless":
		Engine.max_fps = 60
	var lbl := Label.new()
	lbl.name = "MinInfo"
	lbl.position = Vector2(12, 8)
	lbl.add_theme_color_override("font_color", Color(0.85, 0.87, 0.9))
	var layer := CanvasLayer.new()
	layer.name = "MinInfoLayer"
	layer.layer = 10
	layer.add_child(lbl)
	add_child(layer)
	_min_info_lbl = lbl
	_refresh_min_info()


var _min_info_lbl: Label = null


func _refresh_min_info() -> void:
	if _min_info_lbl == null:
		return
	var model: String = current_vrm.model_path.get_file() if current_vrm != null else "-"
	_min_info_lbl.text = "UtsushiMirrorMin\nWebSocket: 127.0.0.1:%d\nmodel: %s\nposture: %s" % [ws_port, model, posture.state if posture != null else "-"]


## 設定 (前回の状態) を書く場所。Min は本体と分ける
func _default_config_path() -> String:
	if min_edition and OS.get_environment("VRMVIEWER_CONFIG") == "":
		return "user://utsushimirror_min_config.json"
	return ""


## 起動の引数で渡された設定ファイル (.umset) のパス。無ければ ""
func _cmdline_settings_path() -> String:
	var skip_next: bool = false
	for raw_arg in OS.get_cmdline_args():
		var arg: String = str(raw_arg)
		if skip_next:
			skip_next = false
			continue
		if arg in ["--path", "--script", "-s"]:
			skip_next = true
			continue
		if arg.begins_with("-") or not arg.to_lower().ends_with(".umset"):
			continue
		var resolved: String = _resolve_input_path(arg)
		if FileAccess.file_exists(resolved):
			return resolved
	return ""


## 設定ファイルを読み込み、結果を知らせる (開いて起動したとき・ドロップしたとき)
func _import_settings_and_notify(path: String) -> void:
	var r: Dictionary = import_settings(path)
	if r.get("ok", false):
		call_deferred("notify", I18n.t("設定を読み込みました: ") + path.get_file())
	else:
		call_deferred("notify", I18n.t("読み込み失敗: ") + str(r.get("error", "")), "", Callable(), 8.0)


func _load_initial_cmdline_model() -> void:
	var args: PackedStringArray = OS.get_cmdline_args()
	var skip_next: bool = false
	for raw_arg in args:
		var arg: String = str(raw_arg)
		if skip_next:
			skip_next = false
			continue
		if arg in ["--path", "--script", "-s"]:
			skip_next = true
			continue
		if arg.begins_with("-"):
			continue
		if arg.to_lower().ends_with(".vrm"):
			var resolved: String = _resolve_input_path(arg)
			if FileAccess.file_exists(resolved):
				call_deferred("load_vrm", resolved)
				break


func _on_files_dropped(files: PackedStringArray) -> void:
	for f in files:
		var path: String = str(f)
		var lower: String = path.to_lower()
		if lower.ends_with(".vrm"):
			load_vrm(path)
		elif lower.ends_with(".vrma") or lower.ends_with(".npz"):
			load_vrma_file(path, "", true)
		elif lower.ends_with(".umset"):
			_import_settings_and_notify.call_deferred(path)
		elif LipSyncScript.is_media_file(path):
			# ドロップの受け取り (Windows の OLE) をすぐに返し、解析は次のフレームで行う
			_start_dropped_lipsync.call_deferred(path)


func _start_dropped_lipsync(path: String) -> void:
	var r: Dictionary = start_lipsync({"path": path})
	if settings_window != null:
		if r.get("ok", false):
			settings_window.show_snackbar(I18n.tf("音声に口を合わせています: %s (%.1f 秒)", [path.get_file(), float(r.get("duration_sec", 0.0))]))
		else:
			settings_window.show_snackbar(I18n.t("リップシンクできません: ") + str(r.get("error", "")))


# ---------------------------------------------------------------- リップシンク
## 口の動きの元を選ぶ。選び直したら、動いている方を止めて口を閉じる
func set_lipsync_mode(mode: String) -> Dictionary:
	if not mode in LIPSYNC_MODES:
		return {"ok": false, "error": I18n.t("mode は off / audio / text のどれかです")}
	if mode != lipsync_mode:
		lip_sync.stop()
		motion.stop_talk()
		lipsync_mode = mode
		state_changed.emit()
	return {"ok": true, "mode": lipsync_mode}


func _lipsync_mode_error(want: String) -> Dictionary:
	return {"ok": false, "error": I18n.tf("口の動きが「%s」になっています。「%s」に切り替えると使えます (設定の表情・口パク → リップシンク、または vrm_set_lipsync_mode で mode=%s)", [
		I18n.t(LIPSYNC_MODE_NAMES[lipsync_mode]), I18n.t(LIPSYNC_MODE_NAMES[want]), want])}


## 音声・動画ファイルに口を合わせる (口の動きが「音声から」のときだけ)
func start_lipsync(params: Dictionary) -> Dictionary:
	if lipsync_mode != "audio":
		return _lipsync_mode_error("audio")
	return lip_sync.start(params)


## 文から口を動かす (口の動きが「テキストから」のときだけ)
func start_text_talk(params: Dictionary) -> Dictionary:
	if lipsync_mode != "text":
		return _lipsync_mode_error("text")
	return motion.start_talk(params)


func lipsync_state() -> Dictionary:
	var d: Dictionary = lip_sync.state() if lip_sync != null else {}
	d["mode"] = lipsync_mode
	d["talking"] = motion.talking if motion != null else false
	d["remaining_sec"] = snappedf(lip_sync.remaining_sec() if lip_sync != null and lip_sync.active else (motion.state().get("talk_remaining_sec", 0.0) if motion != null else 0.0), 0.01)
	return d


func _exit_tree() -> void:
	motion_recorder.stop()
	video_motion.cancel()
	tracking.stop(true)
	tracking.stop_install()
	if capture_manager != null and capture_manager.recording_active:
		capture_manager.stop_recording()
	if not _shutting_down:
		save_config()


func _process(delta: float) -> void:
	if min_edition:
		if bridge != null:
			_poll_rpc()
	else:
		if bridge != null:
			_poll_rpc()
			_poll_vmc()
			hotkey_manager.poll_global()
		_step_vmc_interpolation(delta)
		tracking.poll()
		video_motion.poll()
		motion_recorder.process(delta, current_vrm)
		ffmpeg.poll()

	if not sequence_driving:
		step_motion(delta)

	capture_manager.process_frame(delta)
	if not min_edition:
		_send_vmc(delta)


## 外からの動き (しゃべる・歩く)・リップシンクを dt 秒進める。時間割で動画を作るときは、時間割が 1 コマずつ呼ぶ
func step_motion(delta: float) -> void:
	if current_vrm != null:
		current_vrm.lookat_world_target = camera_rig.get_camera_world_position()
	motion.process(delta)
	lip_sync.process(delta)
	if current_vrm != null and current_vrm.expressions != null:
		current_vrm.expressions.mouth_locked = lip_sync.active or motion.talking


func _unhandled_input(event: InputEvent) -> void:
	if min_edition:
		return
	if hotkey_manager.handle_key_event(event):
		get_viewport().set_input_as_handled()
		return
	if camera_rig.handle_input(event):
		get_viewport().set_input_as_handled()


func _make_clip_loader(path: String, clip_name: String) -> Callable:
	return func():
		var loaded: Dictionary = _load_motion_clip(path, clip_name)
		if loaded.get("ok", false):
			return loaded["clip"]
		push_warning(I18n.tf("アニメーションを読めません: %s (%s)", [path, loaded.get("error", "")]))
		return null


func _preload_bundled_animations() -> void:
	var anim_dir: String = ConfigManagerScript.get_app_root_dir().path_join("assets/animations")
	if not DirAccess.dir_exists_absolute(anim_dir):
		push_warning("Bundled animations directory not found: " + anim_dir)
		return
	# 直下と、1 階層下のフォルダ (例: quaternius/) を登録だけしておく (再生時に遅延読み込み)
	var dirs: Array[String] = [anim_dir]
	for sub in DirAccess.get_directories_at(anim_dir):
		dirs.append(anim_dir.path_join(sub))
	for d in dirs:
		for fn in DirAccess.get_files_at(d):
			if fn.ends_with(".vrma"):
				var clip_name: String = fn.get_basename()
				_bundled_clip_paths[clip_name] = d.path_join(fn)
				vrma_player.register_lazy_clip(clip_name, _make_clip_loader(d.path_join(fn), clip_name))
	print("Registered %d bundled animations from %s" % [vrma_player.get_clip_names().size(), anim_dir])


# ---------------------------------------------------------------------------
# プリセットのフォルダ (ここに入れた .vrma / .npz / .umshader が一覧に出る)
# ---------------------------------------------------------------------------

## kind: "animations" | "shaders"。無ければ作る。
## 既定は %APPDATA%/UtsushiMirror/presets/<kind> (アプリを更新しても消えない)。VRMVIEWER_PRESETS_DIR で変えられる。
func presets_dir(kind: String) -> String:
	var base := OS.get_environment("VRMVIEWER_PRESETS_DIR")
	if base == "":
		base = ProjectSettings.globalize_path("user://presets")
	var d := base.path_join(kind)
	if not DirAccess.dir_exists_absolute(d):
		DirAccess.make_dir_recursive_absolute(d)
	return d


func open_presets_folder(kind: String) -> void:
	OS.shell_open(presets_dir(kind))


var _preset_clip_names: Array[String] = []
var _bundled_clip_paths := {}  # 同梱のモーション {名前: パス}


func get_preset_animation_names() -> Array[String]:
	return _preset_clip_names.duplicate()


## プリセットのフォルダに入れたモーションのファイル。同梱のものや、ほかの場所から開いたものは "" (= 削除できない)
func preset_animation_path(clip_name: String) -> String:
	if not clip_name in _preset_clip_names:
		return ""
	for ext in [".vrma", ".npz"]:
		for fn in DirAccess.get_files_at(presets_dir("animations")):
			if str(fn).get_basename() == clip_name and str(fn).to_lower().ends_with(ext):
				return presets_dir("animations").path_join(fn)
	return ""


## 追加したモーションをごみ箱へ移して、一覧から外す。同梱のものは削除しない
func delete_preset_animation(clip_name: String) -> Dictionary:
	var path := preset_animation_path(clip_name)
	if path == "":
		return {"ok": false, "error": I18n.t("このモーションは削除できません")}
	var err := OS.move_to_trash(path)
	if err != OK:
		return {"ok": false, "error": I18n.t("ごみ箱へ移せません: ") + error_string(err)}
	if vrma_player.current_name == clip_name:
		stop_animation_internal()
	if video_motion_path == path:
		video_motion_path = ""
	if motion_record_path == path:
		motion_record_path = ""
	vrma_player.erase_clip(clip_name)
	reload_animation_presets()
	if _bundled_clip_paths.has(clip_name) and not vrma_player.has_clip(clip_name):  # 同じ名前の同梱のものに戻す
		vrma_player.register_lazy_clip(clip_name, _make_clip_loader(_bundled_clip_paths[clip_name], clip_name))
		_emit_state_changed()
	return {"ok": true}


## プリセットのフォルダのアニメーション (.vrma / .npz) を読み直す。登録した数を返す。
func reload_animation_presets() -> int:
	for nm in _preset_clip_names:
		if vrma_player.current_name != nm:
			vrma_player.erase_clip(nm)
	_preset_clip_names.clear()
	var d := presets_dir("animations")
	var files := Array(DirAccess.get_files_at(d))
	files.sort()
	for fn in files:
		var low := str(fn).to_lower()
		if not (low.ends_with(".vrma") or low.ends_with(".npz")):
			continue
		var clip_name: String = str(fn).get_basename()
		vrma_player.register_lazy_clip(clip_name, _make_clip_loader(d.path_join(fn), clip_name))
		_preset_clip_names.append(clip_name)
	_emit_state_changed()
	return _preset_clip_names.size()


## プリセットのフォルダにある見た目・効果の設定の一覧 [{name, path}]
func list_shader_presets() -> Array:
	var out := []
	var d := presets_dir("shaders")
	var files := Array(DirAccess.get_files_at(d))
	files.sort()
	for fn in files:
		var low := str(fn).to_lower()
		if low.ends_with(".umshader") or low.ends_with(".json"):
			out.append({"name": str(fn).get_basename(), "path": d.path_join(fn)})
	return out


## 今の見た目・効果の設定を、プリセットのフォルダに「名前.umshader」で保存する
func save_shader_preset(preset_name: String) -> Dictionary:
	var nm := preset_name.strip_edges().validate_filename()
	if nm == "":
		return {"ok": false, "error": I18n.t("名前を入れてください")}
	return export_effects(presets_dir("shaders").path_join(nm + ".umshader"))


func apply_shader_preset(preset_name: String) -> Dictionary:
	for p in list_shader_presets():
		if p.name == preset_name:
			return import_effects(p.path)
	return {"ok": false, "error": I18n.t("プリセットがありません: ") + preset_name}


func _poll_rpc() -> void:
	var reqs: PackedStringArray = bridge.poll_rpc_requests()
	for line in reqs:
		var parsed = JSON.parse_string(line)
		if typeof(parsed) != TYPE_DICTIONARY:
			continue
		var client_id: int = int(parsed.get("client_id", 0))
		var id_json: String = JSON.stringify(parsed.get("id", null))
		var method: String = str(parsed.get("method", ""))
		var params: Dictionary = parsed.get("params", {}) if typeof(parsed.get("params", {})) == TYPE_DICTIONARY else {}
		_dispatch_rpc(client_id, id_json, method, params)


func _dispatch_rpc(client_id: int, id_json: String, method: String, params: Dictionary) -> void:
	if min_edition and MIN_DISABLED_METHODS.has(method):
		_reply_err(client_id, id_json, -32601, "UtsushiMirrorMin does not support: " + method)
		return
	if _dispatch_rpc_ext(client_id, id_json, method, params):
		return
	match method:
		"ping":
			_reply_ok(client_id, id_json, {"pong": true, "ws_port": ws_port, "osc_port": osc_port})
		"talk":
			var tres: Dictionary = start_text_talk(params)
			if tres.get("ok", false):
				_reply_ok(client_id, id_json, tres)
			else:
				_reply_err(client_id, id_json, -32602, str(tres.get("error", "talk failed")))
		"stop_talk":
			motion.stop_talk()
			_reply_ok(client_id, id_json, motion.state())
		"walk":
			if posture.is_seated():
				_reply_err(client_id, id_json, -32602, "Cannot walk while seated (call set_posture with posture=stand first)")
				return
			var wres: Dictionary = motion.start_walk(params)
			if wres.get("ok", false):
				_reply_ok(client_id, id_json, wres)
			else:
				_reply_err(client_id, id_json, -32602, str(wres.get("error", "walk failed")))
		"stop_walk":
			motion.stop_walk()
			_reply_ok(client_id, id_json, motion.state())
		"turn":
			var tres2: Dictionary = motion.start_turn(params)
			if tres2.get("ok", false):
				_reply_ok(client_id, id_json, tres2)
			else:
				_reply_err(client_id, id_json, -32602, str(tres2.get("error", "turn failed")))
		"set_model_transform":
			set_model_transform(params)
			_reply_ok(client_id, id_json, get_model_transform_dict())
		"get_motion_state":
			_reply_ok(client_id, id_json, motion.state())
		"lipsync":
			var lres: Dictionary = start_lipsync(params)
			if lres.get("ok", false):
				_reply_ok(client_id, id_json, lres)
			else:
				_reply_err(client_id, id_json, -32602, str(lres.get("error", "lipsync failed")))
		"stop_lipsync":
			lip_sync.stop()
			_reply_ok(client_id, id_json, lip_sync.state())
		"set_lipsync_mode":
			var mres: Dictionary = set_lipsync_mode(str(params.get("mode", "")))
			if mres.get("ok", false):
				_reply_ok(client_id, id_json, mres)
			else:
				_reply_err(client_id, id_json, -32602, str(mres.get("error", "")))
		"set_language":
			_reply_ok(client_id, id_json, set_language_mode(str(params.get("language", "auto"))))
		"reload_presets":
			_reply_ok(client_id, id_json, {"animations": reload_animation_presets(), "shaders": list_shader_presets()})
		"apply_shader_preset":
			var spr: Dictionary = apply_shader_preset(str(params.get("name", "")))
			if spr.get("ok", false):
				_reply_ok(client_id, id_json, spr)
			else:
				_reply_err(client_id, id_json, -32602, str(spr.get("error", "")))
		"set_prop":
			set_prop_options(params, false)
			var spr2: Dictionary = set_prop(str(params.get("prop", prop_settings.get("prop", ""))), str(params.get("hand", "")))
			if spr2.get("ok", false):
				_reply_ok(client_id, id_json, spr2)
			else:
				_reply_err(client_id, id_json, -32602, str(spr2.get("error", "")))
		"prop_action":
			var pa: Dictionary = prop_action(str(params.get("action", "")))
			if pa.get("ok", false):
				_reply_ok(client_id, id_json, pa)
			else:
				_reply_err(client_id, id_json, -32602, str(pa.get("error", "")))
		"list_props":
			_reply_ok(client_id, id_json, {"props": list_props()})
		"set_dynamic_lighting":
			var dlr: Dictionary = dynamic_lighting.apply_params(params)
			if dlr.get("ok", false):
				_reply_ok(client_id, id_json, dlr.get("state", {}))
			else:
				_reply_err(client_id, id_json, -32602, str(dlr.get("error", "")))
		"list_dynamic_lighting":
			_reply_ok(client_id, id_json, {"presets": dynamic_lighting.list_presets(), "state": dynamic_lighting.to_dict(), "folder": presets_dir("lighting")})
		"get_state":
			_reply_ok(client_id, id_json, get_full_state())
		"tracking.start":
			tracking.apply_settings(params)
			var tr: Dictionary = start_tracking()
			if tr.get("ok", false):
				_reply_ok(client_id, id_json, tracking.to_dict())
			else:
				_reply_err(client_id, id_json, -32010, str(tr.get("error", "tracking start failed")))
		"tracking.stop":
			stop_tracking()
			_reply_ok(client_id, id_json, tracking.to_dict())
		"tracking.status":
			_reply_ok(client_id, id_json, tracking.to_dict())
		"tracking.set":
			apply_tracking_settings(params)
			_reply_ok(client_id, id_json, tracking.to_dict())
		"tracking.calibrate":
			var cr: Dictionary = tracking.calibrate()
			if cr.get("ok", false):
				_reply_ok(client_id, id_json, cr)
			else:
				_reply_err(client_id, id_json, -32011, str(cr.get("error", "")))
		"tracking.reset_calibration":
			tracking.reset_calibration()
			_reply_ok(client_id, id_json, tracking.to_dict())
		"get_model_info":
			if current_vrm == null:
				_reply_err(client_id, id_json, -32001, "No VRM model loaded")
			else:
				_reply_ok(client_id, id_json, current_vrm.get_model_info())
		"load_vrm":
			var res := load_vrm(str(params.get("path", "")))
			if res.get("ok", false):
				_reply_ok(client_id, id_json, res)
			else:
				_reply_err(client_id, id_json, -32002, str(res.get("error", "load_vrm failed")))
		"unload_vrm":
			unload_vrm()
			_reply_ok(client_id, id_json, {"ok": true})
		"set_camera":
			camera_rig.apply_params(params)
			_reply_ok(client_id, id_json, camera_rig.to_dict())
		"apply_camera_preset":
			var h := _get_model_height()
			camera_rig.apply_preset(str(params.get("preset", "full_body")), h)
			_reply_ok(client_id, id_json, camera_rig.to_dict())
		"effects.set":
			apply_effects(params)
			_reply_ok(client_id, id_json, post_effects.to_dict())
		"effects.get":
			_reply_ok(client_id, id_json, post_effects.to_dict())
		"effects.presets":
			var plist: Array = []
			for k in PostEffectsScript.PRESETS.keys():
				plist.append({"id": k, "name": PostEffectsScript.PRESETS[k][0], "description": PostEffectsScript.PRESETS[k][1]})
			_reply_ok(client_id, id_json, {"presets": plist})
		"set_lighting", "apply_lighting_preset":
			lighting_rig.apply_params(params)
			_reply_ok(client_id, id_json, lighting_rig.to_dict())
		"load_vrma":
			var lres := load_vrma_file(str(params.get("path", "")), str(params.get("name", "")), bool(params.get("auto_play", false)))
			if lres.get("ok", false):
				_reply_ok(client_id, id_json, lres)
			else:
				_reply_err(client_id, id_json, -32003, str(lres.get("error", "load_vrma failed")))
		"play_animation":
			var ok_play := play_animation_internal(
				str(params.get("name", "")),
				bool(params.get("looping", true)),
				float(params.get("speed", 1.0)),
				float(params.get("blend_sec", 0.25))
			)
			if ok_play:
				_reply_ok(client_id, id_json, {"playing": true, "name": vrma_player.current_name})
			else:
				_reply_err(client_id, id_json, -32602, "Unknown animation: " + str(params.get("name", "")))
		"stop_animation":
			stop_animation_internal()
			_reply_ok(client_id, id_json, {"playing": false})
		"set_animation_params":
			set_animation_params(params)
			_reply_ok(client_id, id_json, _anim_state_dict())
		"set_idle_params":
			procedural_idle.apply_params(params)
			_emit_state_changed()
			_reply_ok(client_id, id_json, procedural_idle.get_params())
		"set_expression":
			set_expression_weight(str(params.get("name", "")), float(params.get("weight", 0.0)), float(params.get("transition_sec", 0.0)))
			_reply_ok(client_id, id_json, _expr_weights_dict())
		"set_expressions":
			set_expressions_weights(
				params.get("weights", {}),
				float(params.get("transition_sec", 0.0)),
				bool(params.get("reset_others", false))
			)
			_reply_ok(client_id, id_json, _expr_weights_dict())
		"reset_expressions":
			reset_expressions(float(params.get("transition_sec", 0.0)))
			_reply_ok(client_id, id_json, _expr_weights_dict())
		"set_lookat":
			set_lookat_params(params)
			_reply_ok(client_id, id_json, {"mode": _last_lookat_mode})
		"set_first_person":
			set_first_person_mode(bool(params.get("enabled", false)))
			_reply_ok(client_id, id_json, {"first_person": _last_first_person})
		"set_bones":
			set_bones_pose(params)
			_reply_ok(client_id, id_json, {"ok": true})
		"reset_bones":
			reset_bones_pose_smooth(float(params.get("transition_sec", 0.0)))
			_reply_ok(client_id, id_json, {"ok": true})
		"apply_pose_preset":
			var p_name: String = str(params.get("preset", "reset"))
			apply_pose_preset(p_name, float(params.get("transition_sec", 0.0)), bool(params.get("keep_animation", false)))
			_reply_ok(client_id, id_json, {"ok": true, "preset": p_name})
		"restore_normal_window":
			bg_manager.restore_normal_window()
			var rn_res: Dictionary = bg_manager.window_to_dict()
			rn_res["settings_visible"] = settings_window.visible if settings_window != null else false
			_reply_ok(client_id, id_json, rn_res)
		"set_background":
			bg_manager.apply_background(params)
			_reply_ok(client_id, id_json, bg_manager.bg_to_dict())
		"set_window":
			if params.has("settings_visible") and params["settings_visible"] != null:
				if bool(params["settings_visible"]):
					open_settings_window()
				else:
					close_settings_window()
			bg_manager.apply_window(params)
			var w_res: Dictionary = bg_manager.window_to_dict()
			w_res["settings_visible"] = settings_window.visible if settings_window != null else false
			_reply_ok(client_id, id_json, w_res)
		"set_output_viewport":
			bg_manager.apply_output_viewport(params)
			_reply_ok(client_id, id_json, bg_manager.output_to_dict())
		"capture_screenshot":
			_handle_capture_screenshot(client_id, id_json, params)
		"start_recording":
			var sres: Dictionary = capture_manager.start_recording(params)
			if sres.get("ok", false):
				_reply_ok(client_id, id_json, sres)
			else:
				_reply_err(client_id, id_json, -32004, str(sres.get("error", "start_recording failed")))
		"stop_recording":
			var stop_r: Dictionary = capture_manager.stop_recording()
			if stop_r.get("ok", false):
				_reply_ok(client_id, id_json, stop_r)
			else:
				_reply_err(client_id, id_json, -32004, str(stop_r.get("error", "stop_recording failed")))
		"render_sequence":
			_handle_render_sequence(client_id, id_json, params)
		"set_spout":
			var sp: Dictionary = capture_manager.set_spout(params)
			if sp.get("ok", false):
				_reply_ok(client_id, id_json, sp)
			else:
				_reply_err(client_id, id_json, -32005, str(sp.get("error", "set_spout failed")))
		"set_vcam":
			var vc: Dictionary = capture_manager.set_vcam(params)
			_reply_ok(client_id, id_json, vc)
		"get_vcam_status":
			_reply_ok(client_id, id_json, capture_manager.get_vcam_status())
		"get_vmc_settings":
			_reply_ok(client_id, id_json, get_vmc_state())
		"set_vmc_settings":
			var vr: Dictionary = apply_vmc_settings(params)
			if vr.get("ok", false):
				_reply_ok(client_id, id_json, vr.get("vmc", get_vmc_state()))
			else:
				_reply_err(client_id, id_json, -32012, str(vr.get("error", "set_vmc_settings failed")))
		"set_hotkeys":
			hotkey_manager.apply_params(params)
			_emit_state_changed()
			_reply_ok(client_id, id_json, hotkey_manager.to_dict())
		"save_config":
			var sc := save_config(str(params.get("path", "")))
			_reply_ok(client_id, id_json, sc)
		"load_config":
			var lc := reload_config(str(params.get("path", "")))
			_reply_ok(client_id, id_json, lc)
		"shutdown":
			_reply_ok(client_id, id_json, {"shutting_down": true})
			_shutting_down = true
			save_config()
			get_tree().call_deferred("quit", 0)
		_:
			_reply_err(client_id, id_json, -32601, "Method not found: " + method)


## 本体と Min で共通に足した外部命令 (設定画面のタブにある操作を、外からも行えるようにする)。扱ったら true
func _dispatch_rpc_ext(client_id: int, id_json: String, method: String, params: Dictionary) -> bool:
	match method:
		"set_posture":
			var pr: Dictionary = posture.apply(params)
			if pr.get("ok", false):
				_reply_ok(client_id, id_json, pr["posture"])
			else:
				_reply_err(client_id, id_json, -32602, str(pr.get("error", "")))
		"get_posture":
			_reply_ok(client_id, id_json, posture.to_dict())
		"set_render_perf":
			_reply_ok(client_id, id_json, set_render_perf(params))
		"list_bundled_models":
			_reply_ok(client_id, id_json, {"models": BundledModelsScript.list_bundled_models()})
		"load_bundled_vrm":
			var key := str(params.get("id", params.get("name", "")))
			var found := ""
			for m in BundledModelsScript.list_bundled_models():
				if key == str(m.get("id", "")) or key == str(m.get("name", "")) or key == str(m.get("name_en", "")):
					found = str(m.get("vrm_path", ""))
					break
			if found == "":
				_reply_err(client_id, id_json, -32602, "Unknown bundled model: " + key)
			else:
				var br := load_bundled_vrm(found)
				if br.get("ok", false):
					_reply_ok(client_id, id_json, br)
				else:
					_reply_err(client_id, id_json, -32002, str(br.get("error", "load failed")))
		"reset_model_transform":
			reset_model_transform()
			_reply_ok(client_id, id_json, get_model_transform_dict())
		"set_spring_bone":
			set_spring_bone_params(params)
			_emit_state_changed()
			_reply_ok(client_id, id_json, get_spring_bone_params_dict())
		"set_expr_block":
			if params.has("strength"):
				set_expr_block_strength(clampf(float(params["strength"]), 0.0, 1.0))
			_reply_ok(client_id, id_json, _expr_block_state())
		"set_lipsync_options":
			if params.has("mouth_open"):
				lip_sync.intensity = clampf(float(params["mouth_open"]), 0.0, 1.5)
			if params.has("emotion"):
				lip_sync.emotion = bool(params["emotion"])
			if params.has("play_audio"):
				lip_sync.play_audio = bool(params["play_audio"])
			if params.has("volume"):
				lip_sync.set_volume(float(params["volume"]))
			_emit_state_changed()
			_reply_ok(client_id, id_json, lipsync_state())
		"mirror_pose":
			mirror_bones_pose(bool(params.get("left_to_right", true)))
			_reply_ok(client_id, id_json, {"ok": true})
		"list_animations":
			_reply_ok(client_id, id_json, {"animations": vrma_player.get_clip_names(), "categories": _animation_categories(),
				"presets_folder": presets_dir("animations")})
		"delete_animation":
			var dr: Dictionary = delete_preset_animation(str(params.get("name", "")))
			if dr.get("ok", false):
				_reply_ok(client_id, id_json, dr)
			else:
				_reply_err(client_id, id_json, -32602, str(dr.get("error", "")))
		"camera_auto_frame":
			if current_vrm != null:
				camera_rig.auto_frame(current_vrm.get_approx_bounds())
			_reply_ok(client_id, id_json, camera_rig.to_dict())
		"list_shader_presets":
			_reply_ok(client_id, id_json, {"presets": list_shader_presets(), "folder": presets_dir("shaders")})
		"save_shader_preset":
			var ssr: Dictionary = save_shader_preset(str(params.get("name", "")))
			if ssr.get("ok", false):
				_reply_ok(client_id, id_json, ssr)
			else:
				_reply_err(client_id, id_json, -32602, str(ssr.get("error", "")))
		"export_effects", "import_effects", "export_settings", "import_settings":
			var path := str(params.get("path", ""))
			var er: Dictionary
			match method:
				"export_effects": er = export_effects(path)
				"import_effects": er = import_effects(path)
				"export_settings": er = export_settings(path)
				_: er = import_settings(path)
			if er.get("ok", false):
				_emit_state_changed()
				_reply_ok(client_id, id_json, er)
			else:
				_reply_err(client_id, id_json, -32602, str(er.get("error", method + " failed")))
		"set_capture_options":
			if params.has("record_lipsync_audio"):
				capture_manager.record_lipsync_audio = bool(params["record_lipsync_audio"])
			if params.has("screenshots_dir"):
				capture_manager.screenshots_dir = str(params["screenshots_dir"])
			if params.has("recordings_dir"):
				capture_manager.recordings_dir = str(params["recordings_dir"])
			_emit_state_changed()
			_reply_ok(client_id, id_json, capture_manager.to_dict())
		_:
			return false
	return true


func _handle_capture_screenshot(client_id: int, id_json: String, params: Dictionary) -> void:
	var res: Dictionary = await capture_manager.capture_screenshot(params)
	if res.get("ok", false):
		_reply_ok(client_id, id_json, res)
	else:
		_reply_err(client_id, id_json, -32004, str(res.get("error", "capture_screenshot failed")))


func _handle_render_sequence(client_id: int, id_json: String, params: Dictionary) -> void:
	var res: Dictionary = await capture_manager.render_sequence(params, self)
	if res.get("ok", false):
		_reply_ok(client_id, id_json, res)
	else:
		_reply_err(client_id, id_json, -32006, str(res.get("error", "render_sequence failed")))


## 時間割の中から外部命令を呼ぶ (返事を送らずに、結果を返す)。capture_manager.render_sequence が使う
const SEQUENCE_CLIENT := -7
var _seq_reply: Dictionary = {}
const SEQUENCE_FORBIDDEN := {"render_sequence": true, "capture_screenshot": true, "start_recording": true,
	"stop_recording": true, "shutdown": true}


func call_method_for_sequence(method: String, params: Dictionary) -> Dictionary:
	if SEQUENCE_FORBIDDEN.has(method):
		return {"ok": false, "error": "Not allowed inside a sequence: " + method}
	_seq_reply = {"ok": false, "error": "no reply"}
	_dispatch_rpc(SEQUENCE_CLIENT, "null", method, params)
	return _seq_reply


func _reply_ok(client_id: int, id_json: String, result_dict: Dictionary) -> void:
	if client_id == SEQUENCE_CLIENT:
		_seq_reply = {"ok": true, "result": result_dict}
		return
	if bridge != null:
		bridge.send_rpc_response(client_id, bridge.build_rpc_ok(id_json, JSON.stringify(result_dict)))


func _reply_err(client_id: int, id_json: String, code: int, msg: String) -> void:
	if client_id == SEQUENCE_CLIENT:
		_seq_reply = {"ok": false, "error": msg, "code": code}
		return
	if bridge != null:
		bridge.send_rpc_response(client_id, bridge.build_rpc_err(id_json, code, msg))


func _poll_vmc() -> void:
	if bridge == null:
		return
	if not vmc_recv_enabled:
		if _last_vmc_msec > 0:
			_last_vmc_msec = 0
			_reset_vrm_tracking_state()
		return
	var json_str := bridge.poll_vmc_frame()
	if json_str == "":
		# VMC が 1.5 秒途切れたら (トラッカー停止など) 上書きを解除して通常の動きに戻す
		if _last_vmc_msec > 0 and Time.get_ticks_msec() - _last_vmc_msec > 1500:
			_last_vmc_msec = 0
			_reset_vrm_tracking_state()
		return
	var frame = JSON.parse_string(json_str)
	if typeof(frame) != TYPE_DICTIONARY:
		return
	_last_vmc_msec = Time.get_ticks_msec()

	var cam_data = frame.get("camera", null)
	if vmc_recv_apply_camera and typeof(cam_data) == TYPE_DICTIONARY:
		var cpos: Array = cam_data.get("pos", [])
		var cquat: Array = cam_data.get("quat", [])
		if cpos.size() >= 3 and cquat.size() >= 4:
			var pos_g := Vector3(-float(cpos[0]), float(cpos[1]), float(cpos[2]))
			var q_u := Quaternion(float(cquat[0]), -float(cquat[1]), -float(cquat[2]), float(cquat[3])).normalized()
			var rot_g := (q_u * Quaternion(Vector3.UP, PI)).normalized()
			camera_rig.apply_world_transform(pos_g, rot_g, float(cam_data.get("fov_deg", camera_rig.fov_deg)))

	if current_vrm == null:
		return
	_sync_vrm_tracking_flags()

	var root_pose = frame.get("root", null)
	var applied_root_pos := false
	var has_hips := false
	var hips_vec := Vector3.ZERO
	var has_root_rot := false
	var root_q := Quaternion.IDENTITY
	if vmc_recv_apply_root and typeof(root_pose) == TYPE_DICTIONARY:
		var rpos: Array = root_pose.get("pos", [0.0, 0.0, 0.0])
		if rpos.size() >= 3:
			hips_vec = Vector3(-float(rpos[0]), float(rpos[1]), float(rpos[2]))
			has_hips = true
			applied_root_pos = true
		var rquat: Array = root_pose.get("quat", [0.0, 0.0, 0.0, 1.0])
		if rquat.size() >= 4:
			root_q = Quaternion(float(rquat[0]), -float(rquat[1]), -float(rquat[2]), float(rquat[3])).normalized()
			has_root_rot = true

	var bones: Dictionary = frame.get("bones", {})
	var track_running: bool = tracking != null and tracking.is_running()
	var parsed_bones := {}
	if vmc_recv_apply_bones:
		# Web カメラ動作中の「カメラ目線」設定のみアイトラッキングを抑制する
		var camera_gaze: bool = track_running and str(tracking.settings.get("gaze_mode", "track")) == "camera"
		current_vrm.force_camera_gaze = camera_gaze
		if camera_gaze:
			_vmc_interp.erase_bone("leftEye")
			_vmc_interp.erase_bone("rightEye")
			current_vrm.vmc_bone_overrides.erase("leftEye")
			current_vrm.vmc_bone_overrides.erase("rightEye")
		var touches := []
		for raw_name in bones.keys():
			if str(raw_name).begins_with("UM_Touch"):
				# トラッカーが送る、左右の手の触れ合い (骨の名前を借りている。位置 = 組の番号, 強さ)
				var tp: Array = (bones[raw_name] as Dictionary).get("pos", [])
				if tp.size() >= 2:
					touches.append([int(round(float(tp[0]))), float(tp[1])])
				continue
			var bname := _vmc_bone_to_vrm(str(raw_name))
			if camera_gaze and (bname == "leftEye" or bname == "rightEye"):
				continue
			var bdata: Dictionary = bones[raw_name]
			var q: Array = bdata.get("quat", [0.0, 0.0, 0.0, 1.0])
			if q.size() >= 4:
				# VMC は Unity 座標 (左手系) → VRM/Godot 座標へ (x, -y, -z, w)
				parsed_bones[bname] = Quaternion(float(q[0]), -float(q[1]), -float(q[2]), float(q[3])).normalized()
			if bname == "hips" and vmc_recv_apply_root and (not applied_root_pos or hips_vec.length_squared() < 1e-8) and bdata.has("pos"):
				var bp: Array = bdata.get("pos", [])
				if bp.size() >= 3:
					var bp_vec := Vector3(-float(bp[0]), float(bp[1]), float(bp[2]))
					if bp_vec.length_squared() > 1e-5:
						var rest_h: float = current_vrm.humanoid.hips_rest_height if current_vrm.humanoid != null else 0.9
						hips_vec = Vector3(bp_vec.x, bp_vec.y - rest_h, bp_vec.z)
						has_hips = true
		if not touches.is_empty():
			current_vrm.vmc_touch = touches
			current_vrm.vmc_touch_msec = Time.get_ticks_msec()
	else:
		_vmc_interp.clear_bones()
		current_vrm.vmc_bone_overrides.clear()
		current_vrm.force_camera_gaze = false

	_vmc_interp.push_frame(parsed_bones, has_hips, hips_vec, has_root_rot, root_q, Time.get_ticks_usec() * 1e-6)

	var blends: Dictionary = frame.get("blendshapes", {})
	if vmc_recv_apply_expressions and not blends.is_empty():
		var apply_now := bool(frame.get("blend_apply", false))
		if apply_now:
			_last_vmc_blend_apply_msec = Time.get_ticks_msec()
		elif bool(frame.get("blend_dirty", false)):
			if _last_vmc_blend_apply_msec == 0 or Time.get_ticks_msec() - _last_vmc_blend_apply_msec > 500:
				apply_now = true
		if apply_now:
			var gate_auto_emo: bool = track_running and not bool(tracking.settings.get("expressions", true))
			var mapped := {}
			for k in blends.keys():
				var ek := _vmc_expr_to_vrm(str(k), current_vrm)
				if gate_auto_emo and VMC_AUTO_EMOTION_KEYS.has(ek):
					continue
				if _manual_expr_overrides.has(ek):
					continue
				if current_vrm.expressions != null and current_vrm.expressions.mouth_locked and VrmExpressionsScript.MOUTH_SET.has(ek):
					continue  # リップシンクの間は、トラッキングの口を使わない
				mapped[ek] = float(blends[k])
			if not mapped.is_empty() and current_vrm.expressions != null:
				current_vrm.expressions.set_weights(mapped, 0.0, false)


func _send_vmc(delta: float) -> void:
	if not vmc_send_enabled or bridge == null or current_vrm == null:
		return
	var interval := 1.0 / clampf(float(vmc_send_fps), 5.0, 120.0)
	_vmc_send_accum += delta
	if _vmc_send_accum < interval:
		return
	_vmc_send_accum = fmod(_vmc_send_accum, interval)

	var bones_out := {}
	var payload := {
		"bones": bones_out,
		"blendshapes": {},
		"blend_apply": false,
		"seq": 0,
	}
	if vmc_send_bones:
		var hd: Vector3 = current_vrm.last_hips_delta
		payload["root"] = {
			"pos": [-hd.x, hd.y, hd.z],
			"quat": [0.0, 0.0, 0.0, 1.0],
		}
		var cb: Dictionary = current_vrm.last_composed_bones
		for bname in cb.keys():
			var q: Quaternion = cb[bname]
			bones_out[_vrm_bone_to_vmc(str(bname))] = {
				"pos": [0.0, 0.0, 0.0],
				"quat": [q.x, -q.y, -q.z, q.w],
			}
		if bones_out.is_empty():
			bones_out["Hips"] = {"pos": [0.0, 0.0, 0.0], "quat": [0.0, 0.0, 0.0, 1.0]}

	if vmc_send_expressions:
		var bl_out := {}
		var eff: Dictionary = current_vrm.last_effective_expressions
		for ek in eff.keys():
			bl_out[_vrm_expr_to_vmc(str(ek), vmc_send_vrm0_names)] = float(eff[ek])
		payload["blendshapes"] = bl_out
		payload["blend_apply"] = not bl_out.is_empty()

	if vmc_send_camera and main_camera != null:
		var cxf: Transform3D = main_camera.global_transform if main_camera.is_inside_tree() else main_camera.transform
		var cq_g := cxf.basis.orthonormalized().get_rotation_quaternion()
		var cq_u := (cq_g * Quaternion(Vector3.UP, PI)).normalized()
		payload["camera"] = {
			"pos": [-cxf.origin.x, cxf.origin.y, cxf.origin.z],
			"quat": [cq_u.x, -cq_u.y, -cq_u.z, cq_u.w],
			"fov_deg": main_camera.fov,
		}

	bridge.send_vmc_frame(JSON.stringify(payload))


static func _ensure_vmc_bone_maps() -> void:
	if not _vmc_bone_map_lower.is_empty():
		return
	for hb in VrmHumanoidScript.ALL_HUMAN_BONES:
		var pascal := hb.substr(0, 1).to_upper() + hb.substr(1)
		var vmc_name := pascal
		if pascal.ends_with("ThumbMetacarpal"):
			vmc_name = pascal.trim_suffix("ThumbMetacarpal") + "ThumbProximal"
		elif pascal.ends_with("ThumbProximal"):
			vmc_name = pascal.trim_suffix("ThumbProximal") + "ThumbIntermediate"
		_vrm_bone_to_vmc_map[hb] = vmc_name
		_vmc_bone_map_lower[vmc_name.to_lower()] = hb
	for hb in VrmHumanoidScript.ALL_HUMAN_BONES:
		var low := hb.to_lower()
		if not _vmc_bone_map_lower.has(low):
			_vmc_bone_map_lower[low] = hb


static func _vmc_bone_to_vrm(raw: String) -> String:
	if raw.is_empty():
		return raw
	_ensure_vmc_bone_maps()
	var low := raw.to_lower()
	if _vmc_bone_map_lower.has(low):
		return str(_vmc_bone_map_lower[low])
	var n := raw.substr(0, 1).to_lower() + raw.substr(1)
	if n.ends_with("ThumbProximal"):
		return n.trim_suffix("ThumbProximal") + "ThumbMetacarpal"
	if n.ends_with("ThumbIntermediate"):
		return n.trim_suffix("ThumbIntermediate") + "ThumbProximal"
	return n


static func _vrm_bone_to_vmc(vrm_name: String) -> String:
	if vrm_name.is_empty():
		return vrm_name
	_ensure_vmc_bone_maps()
	if _vrm_bone_to_vmc_map.has(vrm_name):
		return str(_vrm_bone_to_vmc_map[vrm_name])
	return vrm_name.substr(0, 1).to_upper() + vrm_name.substr(1)


static func _vmc_expr_to_vrm(raw_key: String, vrm) -> String:
	if vrm != null and vrm.expressions != null and vrm.expressions.expressions.has(raw_key):
		return raw_key
	var low := raw_key.to_lower()
	if VMC_EXPR_LOWER.has(low):
		return str(VMC_EXPR_LOWER[low])
	if vrm != null and vrm.expressions != null:
		for ek in vrm.expressions.expressions.keys():
			if str(ek).to_lower() == low:
				return str(ek)
	return raw_key


static func _vrm_expr_to_vmc(vrm_name: String, use_vrm0: bool) -> String:
	if use_vrm0 and VRM0_EXPR_EXPORT_MAP.has(vrm_name):
		return str(VRM0_EXPR_EXPORT_MAP[vrm_name])
	return vrm_name


func _get_local_ipv4_list() -> Array[String]:
	var out: Array[String] = []
	for addr in IP.get_local_addresses():
		var s := str(addr)
		if "." in s and not s.begins_with("127.") and not s.begins_with("169.254.") and not out.has(s):
			out.append(s)
	out.sort()
	return out


func _apply_vmc_bridge_config(force_recv: bool = true) -> Dictionary:
	if bridge == null:
		return {"ok": false, "error": "bridge unavailable"}
	var ok := true
	var errs: Array[String] = []
	if force_recv or not vmc_recv_enabled or vmc_recv_bind_lan:
		var r_json := bridge.reconfigure_osc_receiver(vmc_recv_enabled, vmc_recv_bind_lan, osc_port)
		var r_parsed = JSON.parse_string(r_json)
		if typeof(r_parsed) == TYPE_DICTIONARY and not bool(r_parsed.get("ok", true)):
			ok = false
			errs.append(str(r_parsed.get("error", "receiver bind failed")))
	if force_recv or vmc_send_enabled:
		var s_json := bridge.configure_vmc_sender(vmc_send_enabled, vmc_send_host, vmc_send_port)
		var s_parsed = JSON.parse_string(s_json)
		if typeof(s_parsed) == TYPE_DICTIONARY and not bool(s_parsed.get("ok", true)):
			ok = false
			errs.append(str(s_parsed.get("error", "sender bind failed")))
	if not errs.is_empty():
		_last_vmc_err = "; ".join(errs)
	elif ok:
		_last_vmc_err = ""
	return {"ok": ok, "error": _last_vmc_err}


func apply_vmc_settings(d: Dictionary) -> Dictionary:
	var prev_rx_en := vmc_recv_enabled
	var prev_rx_lan := vmc_recv_bind_lan
	var prev_osc := osc_port
	var prev_tx_en := vmc_send_enabled
	var prev_tx_host := vmc_send_host
	var prev_tx_port := vmc_send_port
	var need_recv := false
	var need_send := false
	if d.has("recv_enabled"):
		vmc_recv_enabled = bool(d["recv_enabled"])
	if d.has("recv_bind_lan"):
		vmc_recv_bind_lan = bool(d["recv_bind_lan"])
	if d.has("recv_port") or d.has("osc_port"):
		osc_port = clampi(int(d.get("recv_port", d.get("osc_port", osc_port))), 1024, 65535)
	if vmc_recv_enabled != prev_rx_en or vmc_recv_bind_lan != prev_rx_lan or osc_port != prev_osc:
		need_recv = true
	if d.has("recv_apply_root"):
		vmc_recv_apply_root = bool(d["recv_apply_root"])
	if d.has("recv_apply_bones"):
		vmc_recv_apply_bones = bool(d["recv_apply_bones"])
	if d.has("recv_apply_expressions"):
		vmc_recv_apply_expressions = bool(d["recv_apply_expressions"])
	if d.has("recv_apply_camera"):
		vmc_recv_apply_camera = bool(d["recv_apply_camera"])

	if d.has("send_enabled"):
		vmc_send_enabled = bool(d["send_enabled"])
	if d.has("send_host"):
		vmc_send_host = str(d["send_host"]).strip_edges()
		if vmc_send_host == "":
			vmc_send_host = "127.0.0.1"
	if d.has("send_port"):
		vmc_send_port = clampi(int(d["send_port"]), 1024, 65535)
	if vmc_send_enabled != prev_tx_en or vmc_send_host != prev_tx_host or vmc_send_port != prev_tx_port:
		need_send = true
	if bool(d.get("force", false)):
		need_recv = true
		need_send = true
	if d.has("send_fps"):
		vmc_send_fps = clampi(int(d["send_fps"]), 10, 120)
	if d.has("send_bones"):
		vmc_send_bones = bool(d["send_bones"])
	if d.has("send_expressions"):
		vmc_send_expressions = bool(d["send_expressions"])
	if d.has("send_camera"):
		vmc_send_camera = bool(d["send_camera"])
	if d.has("send_vrm0_names"):
		vmc_send_vrm0_names = bool(d["send_vrm0_names"])

	var loopback_hosts := {"127.0.0.1": true, "localhost": true, "::1": true, "0.0.0.0": true}
	var host_l := vmc_send_host.to_lower()
	var is_local := loopback_hosts.has(host_l) or _get_local_ipv4_list().has(host_l)
	var guard_err := ""
	if vmc_send_enabled and vmc_recv_enabled and vmc_send_port == osc_port and is_local:
		vmc_send_enabled = false
		need_send = true
		guard_err = I18n.tf("送信先と受信ポートが同じ (:%d) ため自己ループ防止により送信をオフにしました", [osc_port])

	var res := {"ok": guard_err == "", "error": guard_err}
	if bridge != null and (need_recv or need_send):
		if need_recv:
			var rr := bridge.reconfigure_osc_receiver(vmc_recv_enabled, vmc_recv_bind_lan, osc_port)
			var rp = JSON.parse_string(rr)
			if typeof(rp) == TYPE_DICTIONARY and not bool(rp.get("ok", true)):
				res["ok"] = false
				res["error"] = str(rp.get("error", "OSC receive failed"))
		if need_send:
			var sr := bridge.configure_vmc_sender(vmc_send_enabled, vmc_send_host, vmc_send_port)
			var sp = JSON.parse_string(sr)
			if typeof(sp) == TYPE_DICTIONARY and not bool(sp.get("ok", true)):
				res["ok"] = false
				res["error"] = str(sp.get("error", "OSC send failed"))
	if not bool(res["ok"]):
		_last_vmc_err = str(res["error"])
	else:
		_last_vmc_err = ""
	if not vmc_recv_enabled:
		_reset_vrm_tracking_state()
	_emit_state_changed()
	res["vmc"] = get_vmc_state()
	return res


func get_vmc_state() -> Dictionary:
	var recv_st := {}
	var send_st := {}
	if bridge != null:
		var rp = JSON.parse_string(bridge.get_vmc_receiver_status())
		if typeof(rp) == TYPE_DICTIONARY:
			recv_st = rp
		var sp = JSON.parse_string(bridge.get_vmc_sender_status())
		if typeof(sp) == TYPE_DICTIONARY:
			send_st = sp
	return {
		"recv_enabled": vmc_recv_enabled,
		"recv_bind_lan": vmc_recv_bind_lan,
		"recv_port": osc_port,
		"recv_apply_root": vmc_recv_apply_root,
		"recv_apply_bones": vmc_recv_apply_bones,
		"recv_apply_expressions": vmc_recv_apply_expressions,
		"recv_apply_camera": vmc_recv_apply_camera,
		"send_enabled": vmc_send_enabled,
		"send_host": vmc_send_host,
		"send_port": vmc_send_port,
		"send_fps": vmc_send_fps,
		"send_bones": vmc_send_bones,
		"send_expressions": vmc_send_expressions,
		"send_camera": vmc_send_camera,
		"send_vrm0_names": vmc_send_vrm0_names,
		"local_ips": _get_local_ipv4_list(),
		"last_error": _last_vmc_err,
		"receiver": recv_st,
		"sender": send_st,
	}


static func _resolve_input_path(path: String) -> String:
	if path == "" or path.begins_with("res://") or path.begins_with("user://") or path.is_absolute_path():
		return path
	if FileAccess.file_exists(path):
		return path
	var rel: String = ConfigManagerScript.get_app_root_dir().path_join(path)
	if FileAccess.file_exists(rel):
		return rel
	return path


## keep_camera: 保存した設定からの読み込みでは、カメラを自動で合わせ直さない (保存したカメラ位置を使う)
## apply_folder_umset: 同梱モデルなど、同じフォルダの .umset から見た目・表現設定と口の拘束設定だけを読み込む
func load_vrm(path: String, keep_camera: bool = false, apply_folder_umset: bool = false) -> Dictionary:
	path = _resolve_input_path(path)
	var res: Dictionary = VrmLoaderScript.load_vrm(path, bridge)
	if not res.get("ok", false):
		if _overlay_error_lbl != null:
			_overlay_error_lbl.text = I18n.t("読み込みエラー: ") + str(res.get("error", "unknown error"))
			_overlay_error_lbl.visible = true
		return res
	if _overlay_error_lbl != null:
		_overlay_error_lbl.visible = false
	unload_vrm(false)  # 差し替え中は窓の状態を戻さない
	current_vrm = res["runtime"]
	model_root.add_child(current_vrm)
	current_vrm.animation_player = vrma_player
	current_vrm.procedural_idle = procedural_idle
	current_vrm.posture_layer = posture
	_apply_spring_perf()
	_apply_lite()
	current_vrm.animation_hand_fix = animation_hand_fix
	current_vrm.lookat.mode = _last_lookat_mode
	current_vrm.lookat.manual_target = _last_lookat_manual_target
	current_vrm.first_person.set_first_person_mode(_last_first_person)
	_apply_spring_bone_to_vrm()
	_sync_vrm_tracking_flags()
	if not min_edition:
		current_vrm.props.set_appearance(prop_settings)
		current_vrm.props.set_prop(str(prop_settings.get("prop", "")), str(prop_settings.get("hand", "right")))

	var abs_path: String = current_vrm.model_path
	if not recent_vrm_paths.has(abs_path):
		recent_vrm_paths.push_front(abs_path)
		if recent_vrm_paths.size() > 10:
			recent_vrm_paths.resize(10)

	if _last_animation != "" and not vrma_player.has_clip(_last_animation):
		_last_animation = "for-test_a-pose"  # 前に使っていた動きが無くなったとき (同梱の idle などを消した)
	if _last_animation != "" and vrma_player.has_clip(_last_animation):
		vrma_player.play(_last_animation, true, 1.0, 0.0)
	if not keep_camera:
		camera_rig.auto_frame(current_vrm.get_approx_bounds())

	if apply_folder_umset:
		_apply_folder_umset_appearance(abs_path)

	_apply_expr_block_strength()
	_notify_expr_block_if_needed()

	_update_overlay_visibility()
	_refresh_min_info()
	var info: Dictionary = current_vrm.get_model_info()
	model_loaded.emit(info)
	_emit_state_changed()
	return {"ok": true, "model_info": info}


func load_bundled_vrm(path: String) -> Dictionary:
	return load_vrm(path, false, true)


## 同梱 VRM と同じフォルダにある .umset から、見た目・ライト・揺れもの・口の拘束設定だけを反映する (ウィンドウ・背景・カメラ等は変えない)。
func _apply_folder_umset_appearance(vrm_path: String) -> bool:
	var umset_path: String = BundledModelsScript.find_folder_umset(vrm_path)
	if umset_path == "" or not FileAccess.file_exists(umset_path):
		return false
	var cfg = JSON.parse_string(FileAccess.get_file_as_string(umset_path))
	if typeof(cfg) != TYPE_DICTIONARY:
		return false
	var d: Dictionary = cfg
	if d.has("first_person") and current_vrm != null and current_vrm.first_person != null:
		set_first_person_mode(bool(d["first_person"]))
	if d.has("model_transform") and typeof(d["model_transform"]) == TYPE_DICTIONARY:
		set_model_transform(d["model_transform"])
	if d.has("lighting") and typeof(d["lighting"]) == TYPE_DICTIONARY:
		lighting_rig.apply_params(d["lighting"])
	if d.has("spring_bone") and typeof(d["spring_bone"]) == TYPE_DICTIONARY:
		set_spring_bone_params(d["spring_bone"])
	if typeof(d.get("dynamic_lighting", null)) == TYPE_DICTIONARY:
		var dl: Dictionary = d["dynamic_lighting"]
		if str(dl.get("preset", "")) != "":
			dynamic_lighting.apply_config(dl)
		elif dynamic_lighting.is_active():
			dynamic_lighting.forget()
	if d.has("effects") and typeof(d["effects"]) == TYPE_DICTIONARY:
		post_effects.load_dict(d["effects"])

	var vrm_file: String = vrm_path.replace("\\", "/").get_file()
	var last_vrm_file: String = str(d.get("last_vrm_path", "")).replace("\\", "/").get_file()
	for key in ["expr_block_by_model", "mouth_block_by_model"]:
		if d.has(key) and typeof(d[key]) == TYPE_DICTIONARY:
			var bm: Dictionary = d[key]
			var found_val: Variant = null
			if bm.has(vrm_path):
				found_val = bm[vrm_path]
			else:
				for k in bm.keys():
					var kf := str(k).replace("\\", "/").get_file()
					if kf == vrm_file:
						found_val = bm[k]
						break
				if found_val == null and last_vrm_file != "":
					for k in bm.keys():
						var kf := str(k).replace("\\", "/").get_file()
						if kf == last_vrm_file:
							found_val = bm[k]
							break
				if found_val == null and bm.size() == 1:
					var only_key = bm.keys()[0]
					found_val = bm[only_key]
			if found_val != null and current_vrm != null:
				expr_block_by_model[current_vrm.model_path] = clampf(float(found_val), 0.0, 1.0)
				break
	return true


## 今のモデルの、表情のブロック (override の block) の強度 (決めていなければ 1)
func get_expr_block_strength() -> float:
	if current_vrm == null:
		return 1.0
	return clampf(float(expr_block_by_model.get(current_vrm.model_path, 1.0)), 0.0, 1.0)


## 今のモデルの、表情のブロックの強度を決める (モデルごとに覚える)
func set_expr_block_strength(v: float) -> void:
	if current_vrm == null:
		return
	expr_block_by_model[current_vrm.model_path] = clampf(v, 0.0, 1.0)
	_apply_expr_block_strength()
	_emit_state_changed()


func _apply_expr_block_strength() -> void:
	if current_vrm != null and current_vrm.expressions != null:
		current_vrm.expressions.block_strength = get_expr_block_strength()


## {"names": block の付いた表情, "kinds": 止めるもの ("blink" / "lookat" / "mouth")}
func _get_expr_block_info() -> Dictionary:
	if current_vrm == null or current_vrm.expressions == null:
		return {"names": PackedStringArray(), "kinds": PackedStringArray()}
	return current_vrm.expressions.get_block_info()


const _BLOCK_KIND_NAMES := {"blink": "まばたき", "lookat": "視線", "mouth": "口"}


## 表情がまばたき・視線・口を止める (override の block) モデルを読み込んだとき、強度をまだ決めていなければ知らせる
func _notify_expr_block_if_needed() -> void:
	if current_vrm == null or expr_block_by_model.has(current_vrm.model_path):
		return
	var kinds: PackedStringArray = _get_expr_block_info()["kinds"]
	if kinds.is_empty():
		return
	var parts := PackedStringArray()
	for k in kinds:
		parts.append(I18n.t(_BLOCK_KIND_NAMES[k]))
	var model_path: String = current_vrm.model_path
	call_deferred("notify",
		I18n.tf("このモデルは、感情が出ているあいだ%sが止まります。", [I18n.t("・").join(parts)]),
		I18n.t("止めない"),
		func():
			if current_vrm != null and current_vrm.model_path == model_path:
				set_expr_block_strength(0.0),
		10.0)


func _expr_block_state() -> Dictionary:
	var info: Dictionary = _get_expr_block_info()
	return {"names": Array(info["names"]), "kinds": Array(info["kinds"]), "strength": get_expr_block_strength()}


func unload_vrm(restore_window_if_empty: bool = true) -> void:
	_direct_bone_euler_deg.clear()
	_vmc_interp.reset()
	if current_vrm != null:
		current_vrm.queue_free()
		current_vrm = null
	if restore_window_if_empty:
		_ensure_operable_window()
	_update_overlay_visibility()
	_refresh_window_title()
	_emit_state_changed()


## .vrma と .npz (SMPL 系のモーション) のどちらも、同じアニメーションのクリップとして読む
func _load_motion_clip(path: String, clip_name: String) -> Dictionary:
	if path.to_lower().ends_with(".npz"):
		return NpzMotionLoaderScript.load_npz(path, clip_name)
	return VrmaLoaderScript.load_vrma(path, bridge, clip_name)


func load_vrma_file(path: String, clip_name: String = "", auto_play: bool = false) -> Dictionary:
	path = _resolve_input_path(path)
	var res: Dictionary = _load_motion_clip(path, clip_name)
	if not res.get("ok", false):
		return res
	var clip = res["clip"]
	vrma_player.add_clip(clip.name, clip)
	if auto_play:
		vrma_player.play(clip.name, true, 1.0, 0.25)
		_last_animation = clip.name
	_emit_state_changed()
	return {"ok": true, "name": clip.name, "duration": clip.duration}


func play_animation_internal(anim_name: String, looping: bool = true, speed: float = 1.0, blend_sec: float = 0.25) -> bool:
	if anim_name == "" or anim_name == "none":
		stop_animation_internal()
		return true
	var ok: bool = vrma_player.play(anim_name, looping, speed, blend_sec)
	if ok:
		_last_animation = anim_name
		_emit_state_changed()
	return ok


func stop_animation_internal() -> void:
	vrma_player.stop()
	_last_animation = ""
	_emit_state_changed()


var animation_hand_fix := false  # 再生中に、手が体や服に埋まるのを直す


func set_animation_params(params: Dictionary) -> void:
	if params.get("speed", null) != null:
		vrma_player.speed = clampf(float(params["speed"]), 0.0, 5.0)
	if params.get("looping", null) != null:
		vrma_player.looping = bool(params["looping"])
	if params.get("paused", null) != null:
		vrma_player.paused = bool(params["paused"])
	if params.get("seek_sec", null) != null:
		vrma_player.seek(float(params["seek_sec"]))
	if params.get("hand_fix", null) != null:
		animation_hand_fix = bool(params["hand_fix"])
		if current_vrm != null:
			current_vrm.animation_hand_fix = animation_hand_fix
	_emit_state_changed()


func set_expression_weight(ename: String, weight: float, transition_sec: float = 0.0) -> void:
	if weight > 0.001:
		_manual_expr_overrides[ename] = true
	else:
		_manual_expr_overrides.erase(ename)
	if current_vrm == null:
		return
	current_vrm.expressions.set_weight(ename, weight, transition_sec)
	_emit_state_changed()


func set_expressions_weights(weights: Dictionary, transition_sec: float = 0.0, reset_others: bool = false) -> void:
	if reset_others:
		_manual_expr_overrides.clear()
	for k in weights.keys():
		var ek := str(k)
		if float(weights[k]) > 0.001:
			_manual_expr_overrides[ek] = true
		else:
			_manual_expr_overrides.erase(ek)
	if current_vrm == null:
		return
	current_vrm.expressions.set_weights(weights, transition_sec, reset_others)
	_emit_state_changed()


func reset_expressions(transition_sec: float = 0.0) -> void:
	_manual_expr_overrides.clear()
	if current_vrm == null:
		return
	current_vrm.expressions.reset_all(transition_sec)
	_emit_state_changed()


func set_lookat_params(params: Dictionary) -> void:
	if params.get("mode", null) != null:
		_last_lookat_mode = str(params["mode"])
	if typeof(params.get("target", null)) == TYPE_ARRAY and params["target"].size() >= 3:
		var t: Array = params["target"]
		_last_lookat_manual_target = Vector3(float(t[0]), float(t[1]), float(t[2]))
	if current_vrm != null:
		current_vrm.lookat.mode = _last_lookat_mode
		current_vrm.lookat.manual_target = _last_lookat_manual_target
	_emit_state_changed()


func set_first_person_mode(enabled: bool) -> void:
	_last_first_person = enabled
	if current_vrm != null:
		current_vrm.first_person.set_first_person_mode(enabled)
	_emit_state_changed()


func set_bones_pose(params: Dictionary) -> void:
	if current_vrm == null:
		return
	var trans := float(params.get("transition_sec", 0.0))
	if trans > 0.0:
		_set_bones_pose_smooth(params, trans)
		return
	motion.cancel_blend()
	if bool(params.get("clear_others", false)):
		current_vrm.direct_bone_overrides.clear()
		_direct_bone_euler_deg.clear()
		current_vrm.has_direct_hips_offset = false
		current_vrm.direct_hips_offset = Vector3.ZERO
	var bones: Dictionary = params.get("bones", {})
	for bname in bones.keys():
		var sbname: String = str(bname)
		var spec: Dictionary = bones[bname]
		if typeof(spec.get("quat_xyzw", null)) == TYPE_ARRAY and spec["quat_xyzw"].size() >= 4:
			var q: Array = spec["quat_xyzw"]
			var quat := Quaternion(float(q[0]), float(q[1]), float(q[2]), float(q[3])).normalized()
			current_vrm.direct_bone_overrides[sbname] = quat
			var er := quat.get_euler()
			_direct_bone_euler_deg[sbname] = Vector3(rad_to_deg(er.x), rad_to_deg(er.y), rad_to_deg(er.z))
		elif typeof(spec.get("euler_deg", null)) == TYPE_ARRAY and spec["euler_deg"].size() >= 3:
			var e: Array = spec["euler_deg"]
			var ev := Vector3(float(e[0]), float(e[1]), float(e[2]))
			_direct_bone_euler_deg[sbname] = ev
			current_vrm.direct_bone_overrides[sbname] = Quaternion.from_euler(
				Vector3(deg_to_rad(ev.x), deg_to_rad(ev.y), deg_to_rad(ev.z))
			)
	if typeof(params.get("hips_position", null)) == TYPE_ARRAY and params["hips_position"].size() >= 3:
		var hp: Array = params["hips_position"]
		current_vrm.direct_hips_offset = Vector3(float(hp[0]), float(hp[1]), float(hp[2]))
		current_vrm.has_direct_hips_offset = true


## ボーンの指定を transition_sec 秒かけてなめらかに付ける
func _set_bones_pose_smooth(params: Dictionary, trans: float) -> void:
	var target := {}
	var bones: Dictionary = params.get("bones", {})
	for bname in bones.keys():
		var sb := str(bname)
		var spec: Dictionary = bones[bname]
		if typeof(spec.get("quat_xyzw", null)) == TYPE_ARRAY and spec["quat_xyzw"].size() >= 4:
			var q: Array = spec["quat_xyzw"]
			target[sb] = Quaternion(float(q[0]), float(q[1]), float(q[2]), float(q[3])).normalized()
		elif typeof(spec.get("euler_deg", null)) == TYPE_ARRAY and spec["euler_deg"].size() >= 3:
			var e: Array = spec["euler_deg"]
			target[sb] = Quaternion.from_euler(Vector3(deg_to_rad(float(e[0])), deg_to_rad(float(e[1])), deg_to_rad(float(e[2]))))
		if target.has(sb):
			var er: Vector3 = (target[sb] as Quaternion).get_euler()
			_direct_bone_euler_deg[sb] = Vector3(rad_to_deg(er.x), rad_to_deg(er.y), rad_to_deg(er.z))
	if typeof(params.get("hips_position", null)) == TYPE_ARRAY and params["hips_position"].size() >= 3:
		var hp: Array = params["hips_position"]
		current_vrm.direct_hips_offset = Vector3(float(hp[0]), float(hp[1]), float(hp[2]))
		current_vrm.has_direct_hips_offset = true
	motion.blend_bones(target, trans, bool(params.get("clear_others", false)))
	_emit_state_changed()


## ボーンの直接指定を transition_sec 秒かけて外し、アニメーションの姿勢へ戻す
func reset_bones_pose_smooth(trans: float) -> void:
	if current_vrm == null:
		return
	if trans <= 0.0:
		reset_bones_pose()
		return
	current_vrm.has_direct_hips_offset = false
	current_vrm.direct_hips_offset = Vector3.ZERO
	motion.blend_bones({}, trans, true)
	_emit_state_changed()


func reset_bones_pose() -> void:
	_direct_bone_euler_deg.clear()
	if motion != null:
		motion.cancel_blend()
	if current_vrm == null:
		return
	current_vrm.direct_bone_overrides.clear()
	current_vrm.has_direct_hips_offset = false
	current_vrm.direct_hips_offset = Vector3.ZERO
	_vmc_interp.reset()
	current_vrm.vmc_bone_overrides.clear()
	current_vrm.vmc_touch = []
	current_vrm.vmc_touch_msec = -100000
	current_vrm.track_touch.reset()
	current_vrm.force_camera_gaze = false
	current_vrm.has_vmc_hips_offset = false
	if current_vrm.spring_bone != null:
		current_vrm.spring_bone.reset_state()
	_emit_state_changed()


func save_config(custom_path: String = "") -> Dictionary:
	return ConfigManagerScript.save_config(build_config_dict(), custom_path if custom_path != "" else _default_config_path())


## 今の設定をすべて 1 つのファイルに書き出す (別の PC への移行・バックアップ用)。
const SETTINGS_FILE_KIND := "utsushimirror-settings"


func export_settings(path: String) -> Dictionary:
	if path.get_extension() == "":
		path += ".umset"
	var d := build_config_dict()
	d["kind"] = SETTINGS_FILE_KIND
	d.erase("recent_settings_paths")  # 履歴はこの PC だけのもの
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": error_string(FileAccess.get_open_error())}
	f.store_string(JSON.stringify(d, "	"))
	f.close()
	_remember_settings_path(path)
	return {"ok": true, "path": path}


## 最近書き出した・読み込んだ設定ファイルのうち、今もあるもの (新しい順)。
func get_recent_settings_paths() -> Array[String]:
	var out: Array[String] = []
	for p in recent_settings_paths:
		if FileAccess.file_exists(p):
			out.append(p)
	return out


func clear_recent_settings_paths() -> void:
	recent_settings_paths.clear()
	_persist_recent_settings()


func _norm_settings_path(path: String) -> String:
	return path.replace("\\", "/").simplify_path()


func _remember_settings_path(path: String) -> void:
	var p := _norm_settings_path(path)
	recent_settings_paths.erase(p)
	recent_settings_paths.push_front(p)
	if recent_settings_paths.size() > RECENT_SETTINGS_MAX:
		recent_settings_paths.resize(RECENT_SETTINGS_MAX)
	_persist_recent_settings()


## 履歴だけをいつもの設定ファイルに書き足す (ほかの設定は保存しない)。
func _persist_recent_settings() -> void:
	var res: Dictionary = ConfigManagerScript.load_config(_default_config_path())
	var cfg: Dictionary = res.get("config", {}) if res.get("ok", false) else {}
	cfg["recent_settings_paths"] = recent_settings_paths.duplicate()
	ConfigManagerScript.save_config(cfg, _default_config_path())


## 書き出した設定ファイル (または保存先の設定ファイルそのもの) を読み込んで反映する。
## 反映したあとは、ふだんの保存先にも保存する (次に起動したときもこの設定になる)。
func import_settings(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": I18n.t("ファイルがありません")}
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY:
		return {"ok": false, "error": I18n.t("設定ファイルとして読めません")}
	var kind := str(d.get("kind", ""))
	if kind != SETTINGS_FILE_KIND and not (kind == "" and d.has("version") and d.has("camera")):
		return {"ok": false, "error": I18n.t("うつしみらーの設定ファイルではありません")}
	# 同じモデルを読み込み直さない
	if current_vrm != null and str(d.get("last_vrm_path", "")) == current_vrm.model_path:
		d.erase("last_vrm_path")
	d.erase("recent_settings_paths")
	_apply_config_dict(d)
	_emit_state_changed()
	recent_settings_paths.erase(_norm_settings_path(path))
	recent_settings_paths.push_front(_norm_settings_path(path))
	if recent_settings_paths.size() > RECENT_SETTINGS_MAX:
		recent_settings_paths.resize(RECENT_SETTINGS_MAX)
	save_config()
	return {"ok": true}


func reload_config(custom_path: String = "") -> Dictionary:
	var res: Dictionary = ConfigManagerScript.load_config(custom_path if custom_path != "" else _default_config_path())
	if res.get("ok", false):
		_apply_config_dict(res["config"])
		_emit_state_changed()
	return res


func build_config_dict() -> Dictionary:
	var win_dict: Dictionary = bg_manager.window_to_dict()
	var sv: bool = settings_window.visible if settings_window != null else true
	if OS.get_environment("VRMVIEWER_NO_SETTINGS") == "1":
		sv = true
	win_dict["settings_visible"] = sv
	var out_dict: Dictionary = bg_manager.output_to_dict()
	out_dict["spout_enabled"] = capture_manager.spout_enabled
	out_dict["spout_sender_name"] = capture_manager.spout_sender_name
	out_dict["vcam_enabled"] = capture_manager.vcam_enabled
	out_dict["screenshots_dir"] = capture_manager.screenshots_dir
	out_dict["recordings_dir"] = capture_manager.recordings_dir
	out_dict["record_lipsync_audio"] = capture_manager.record_lipsync_audio
	return {
		"version": 1,
		"language": language_mode,
		"last_vrm_path": current_vrm.model_path if current_vrm != null else "",
		"recent_vrm_paths": recent_vrm_paths.duplicate(),
		"recent_settings_paths": recent_settings_paths.duplicate(),
		"last_animation": _last_animation,
		"first_person": _last_first_person,
		"lookat_mode": _last_lookat_mode,
		"lookat_target": [_last_lookat_manual_target.x, _last_lookat_manual_target.y, _last_lookat_manual_target.z],
		"model_transform": get_model_transform_dict(),
		"spring_bone": get_spring_bone_params_dict(),
		"camera": camera_rig.to_dict(),
		"lighting": lighting_rig.to_dict(),
		"effects": post_effects.to_dict(),
		"background": bg_manager.bg_to_dict(),
		"window": win_dict,
		"output": out_dict,
		"idle": procedural_idle.get_params(),
		"animation_hand_fix": animation_hand_fix,
		"hotkeys": hotkey_manager.to_dict(),
		"update": updater.to_dict(),
		"expr_block_by_model": expr_block_by_model.duplicate(),
		"api": {"ws_port": ws_port, "osc_port": osc_port},
		"vmc": {
			"recv_enabled": vmc_recv_enabled,
			"recv_bind_lan": vmc_recv_bind_lan,
			"recv_port": osc_port,
			"recv_apply_root": vmc_recv_apply_root,
			"recv_apply_bones": vmc_recv_apply_bones,
			"recv_apply_expressions": vmc_recv_apply_expressions,
			"recv_apply_camera": vmc_recv_apply_camera,
			"send_enabled": vmc_send_enabled,
			"send_host": vmc_send_host,
			"send_port": vmc_send_port,
			"send_fps": vmc_send_fps,
			"send_bones": vmc_send_bones,
			"send_expressions": vmc_send_expressions,
			"send_camera": vmc_send_camera,
			"send_vrm0_names": vmc_send_vrm0_names,
		},
		"tracking": tracking.settings.duplicate(),
		"prop": prop_settings.duplicate(),
		"dynamic_lighting": dynamic_lighting.to_config(),
		"lipsync": {"mode": lipsync_mode, "mouth_open": lip_sync.intensity, "emotion": lip_sync.emotion, "play_audio": lip_sync.play_audio, "volume": lip_sync.volume},
		"posture": posture.config_dict(),
	}


func get_full_state() -> Dictionary:
	var st := _get_full_state_all()
	if min_edition:
		for k in ["window", "vcam_status", "hotkeys", "update", "vmc", "tracking", "prop", "props_available"]:
			st.erase(k)
	return st


func _get_full_state_all() -> Dictionary:
	var win_dict: Dictionary = bg_manager.window_to_dict()
	win_dict["settings_visible"] = settings_window.visible if settings_window != null else false
	return {
		"language": language_mode,
		"effective_language": I18n.lang(),
		"model_loaded": current_vrm != null,
		"model_path": current_vrm.model_path if current_vrm != null else "",
		"model_name": current_vrm.first_person.meta.get("name", "") if current_vrm != null else "",
		"recent_vrm_paths": recent_vrm_paths.duplicate(),
		"model_transform": get_model_transform_dict(),
		"spring_bone": get_spring_bone_params_dict(),
		"available_animations": vrma_player.get_clip_names(),
		"animation_categories": _animation_categories(),
		"shader_presets": list_shader_presets().map(func(x): return x.name),
		"motion": motion.state() if motion != null else {},
		"lipsync": lipsync_state(),
		"animation": _anim_state_dict(),
		"idle": procedural_idle.get_params(),
		"expressions": _expr_weights_dict(),
		"lookat_mode": _last_lookat_mode,
		"lookat_target": [_last_lookat_manual_target.x, _last_lookat_manual_target.y, _last_lookat_manual_target.z],
		"first_person": _last_first_person,
		"camera": camera_rig.to_dict(),
		"lighting": lighting_rig.to_dict(),
		"effects": post_effects.to_dict(),
		"background": bg_manager.bg_to_dict(),
		"window": win_dict,
		"output_viewport": bg_manager.output_to_dict(),
		"capture": capture_manager.to_dict(),
		"vcam_status": capture_manager.get_vcam_status(),
		"hotkeys": hotkey_manager.to_dict(),
		"expr_block": _expr_block_state(),
		"update": {"check_on_start": updater.check_on_start, "current": updater.current_version, "latest": updater.latest_version, "url": updater.latest_url, "available": updater.has_update()},
		"api": {"ws_port": ws_port, "osc_port": osc_port, "running": bridge.is_servers_running() if bridge != null else false},
		"vmc": get_vmc_state(),
		"tracking": tracking.to_dict(),
		"prop": prop_state(),
		"props_available": list_props(),
		"dynamic_lighting": dynamic_lighting.to_dict(),
		"posture": posture.to_dict(),
		"edition": "min" if min_edition else "full",
	}


func _apply_config_dict(cfg: Dictionary) -> void:
	if cfg.has("language"):
		set_language_mode(str(cfg["language"]), false)
	if cfg.has("recent_vrm_paths") and typeof(cfg["recent_vrm_paths"]) == TYPE_ARRAY:
		recent_vrm_paths.clear()
		for p in cfg["recent_vrm_paths"]:
			recent_vrm_paths.append(str(p))
	if cfg.has("recent_settings_paths") and typeof(cfg["recent_settings_paths"]) == TYPE_ARRAY:
		recent_settings_paths.clear()
		for p in cfg["recent_settings_paths"]:
			recent_settings_paths.append(str(p))
	if cfg.has("last_animation"):
		_last_animation = str(cfg["last_animation"])
	if cfg.has("first_person"):
		_last_first_person = bool(cfg["first_person"])
	if cfg.has("lookat_mode"):
		_last_lookat_mode = str(cfg["lookat_mode"])
	if typeof(cfg.get("lookat_target", null)) == TYPE_ARRAY and cfg["lookat_target"].size() >= 3:
		var lt: Array = cfg["lookat_target"]
		_last_lookat_manual_target = Vector3(float(lt[0]), float(lt[1]), float(lt[2]))
	if cfg.has("model_transform") and typeof(cfg["model_transform"]) == TYPE_DICTIONARY:
		set_model_transform(cfg["model_transform"])
	if cfg.has("lighting") and typeof(cfg["lighting"]) == TYPE_DICTIONARY:
		lighting_rig.apply_params(cfg["lighting"])
	if cfg.has("spring_bone") and typeof(cfg["spring_bone"]) == TYPE_DICTIONARY:
		set_spring_bone_params(cfg["spring_bone"])
	if cfg.has("camera") and typeof(cfg["camera"]) == TYPE_DICTIONARY:
		camera_rig.apply_params(cfg["camera"])
	if typeof(cfg.get("dynamic_lighting", null)) == TYPE_DICTIONARY:
		dynamic_lighting.apply_config(cfg["dynamic_lighting"])
	elif dynamic_lighting.is_active():
		dynamic_lighting.forget()
	if typeof(cfg.get("prop", null)) == TYPE_DICTIONARY and not min_edition:
		set_prop_options(cfg["prop"], false)
		set_prop(str(cfg["prop"].get("prop", "")), str(cfg["prop"].get("hand", "right")), false)
	if cfg.has("effects") and typeof(cfg["effects"]) == TYPE_DICTIONARY:
		post_effects.load_dict(cfg["effects"])
	if cfg.has("background") and typeof(cfg["background"]) == TYPE_DICTIONARY:
		bg_manager.apply_background(cfg["background"])
	if cfg.has("window") and typeof(cfg["window"]) == TYPE_DICTIONARY and not min_edition:
		bg_manager.apply_window(cfg["window"])
		if cfg["window"].has("settings_visible"):
			_cfg_settings_visible = bool(cfg["window"]["settings_visible"])
			if settings_window != null:
				settings_window.visible = _cfg_settings_visible
	if cfg.has("output") and typeof(cfg["output"]) == TYPE_DICTIONARY:
		var out_d: Dictionary = cfg["output"]
		bg_manager.apply_output_viewport(out_d)
		if out_d.has("screenshots_dir"):
			capture_manager.screenshots_dir = str(out_d["screenshots_dir"])
		if out_d.has("recordings_dir"):
			capture_manager.recordings_dir = str(out_d["recordings_dir"])
		capture_manager.record_lipsync_audio = bool(out_d.get("record_lipsync_audio", capture_manager.record_lipsync_audio))
	if cfg.has("idle") and typeof(cfg["idle"]) == TYPE_DICTIONARY:
		procedural_idle.apply_params(cfg["idle"])
	if cfg.has("animation_hand_fix"):
		set_animation_params({"hand_fix": bool(cfg["animation_hand_fix"])})
	if cfg.has("hotkeys") and typeof(cfg["hotkeys"]) == TYPE_DICTIONARY and not min_edition:
		hotkey_manager.apply_params(cfg["hotkeys"])
	if cfg.has("update") and typeof(cfg["update"]) == TYPE_DICTIONARY and not min_edition:
		updater.apply_params(cfg["update"])
	# v0.6.6 は口だけで "mouth_block_by_model" に保存していた
	for key in ["mouth_block_by_model", "expr_block_by_model"]:
		if cfg.has(key) and typeof(cfg[key]) == TYPE_DICTIONARY:
			if key == "expr_block_by_model" or not cfg.has("expr_block_by_model"):
				expr_block_by_model.clear()
				for k in cfg[key].keys():
					expr_block_by_model[str(k)] = clampf(float(cfg[key][k]), 0.0, 1.0)
				_apply_expr_block_strength()
	if cfg.has("api") and typeof(cfg["api"]) == TYPE_DICTIONARY:
		ws_port = int(cfg["api"].get("ws_port", ws_port))
		osc_port = int(cfg["api"].get("osc_port", osc_port))
	if cfg.has("vmc") and typeof(cfg["vmc"]) == TYPE_DICTIONARY and not min_edition:
		apply_vmc_settings(cfg["vmc"])
	if cfg.has("lipsync") and typeof(cfg["lipsync"]) == TYPE_DICTIONARY:
		var ls: Dictionary = cfg["lipsync"]
		if str(ls.get("mode", "")) in LIPSYNC_MODES:
			set_lipsync_mode(str(ls["mode"]))
		# 最初の版は "intensity" (既定 1.0) で保存していた。既定を 0.5 に変えたので、その値は読まない
		lip_sync.intensity = clampf(float(ls.get("mouth_open", lip_sync.intensity)), 0.0, 1.5)
		lip_sync.emotion = bool(ls.get("emotion", lip_sync.emotion))
		lip_sync.play_audio = bool(ls.get("play_audio", lip_sync.play_audio))
		lip_sync.set_volume(float(ls.get("volume", lip_sync.volume)))
	if cfg.has("tracking") and typeof(cfg["tracking"]) == TYPE_DICTIONARY and not min_edition:
		tracking.apply_settings(cfg["tracking"])
	if typeof(cfg.get("posture", null)) == TYPE_DICTIONARY:
		var pc: Dictionary = cfg["posture"].duplicate()
		pc["instant"] = true
		posture.apply(pc)
	var last_vrm := str(cfg.get("last_vrm_path", ""))
	if last_vrm != "" and FileAccess.file_exists(last_vrm):
		load_vrm(last_vrm, cfg.has("camera") and typeof(cfg["camera"]) == TYPE_DICTIONARY)


func _on_hotkey_action(action: String) -> void:
	if action.begins_with("expr:"):
		var ename := action.substr(5)
		if current_vrm != null:
			var cur: float = float(current_vrm.expressions.target_weights.get(ename, 0.0))
			var next_w := 0.0 if cur > 0.5 else 1.0
			if ename == "neutral":
				reset_expressions(0.15)
			else:
				set_expressions_weights({ename: next_w}, 0.12, true)
	elif action == "action:screenshot":
		take_screenshot()
	elif action == "action:toggle_record":
		if capture_manager.recording_active:
			capture_manager.stop_recording()
		else:
			capture_manager.start_recording({})
	elif action == "action:toggle_click_through":
		bg_manager.apply_window({"click_through": not bg_manager.win_click_through})
	elif action == "action:toggle_settings":
		toggle_settings_window()


func _on_lighting_changed() -> void:
	if bg_manager != null:
		bg_manager.sync_output_environment()
	_emit_state_changed()


func _on_wind_changed(w: Vector3) -> void:
	_spring_wind = w
	_apply_spring_bone_to_vrm()


func _get_model_height() -> float:
	if current_vrm == null:
		return 1.6
	return maxf(current_vrm.get_approx_bounds().size.y, 0.6)


func get_model_height() -> float:
	return _get_model_height()


func _anim_state_dict() -> Dictionary:
	return {
		"playing": vrma_player.playing,
		"name": vrma_player.current_name,
		"looping": vrma_player.looping,
		"hand_fix": animation_hand_fix,
		"speed": vrma_player.speed,
		"paused": vrma_player.paused,
		"time_sec": vrma_player.time_sec,
		"duration": vrma_player.current_clip.duration if vrma_player.current_clip != null else 0.0,
	}


func _expr_weights_dict() -> Dictionary:
	if current_vrm == null:
		return {}
	return current_vrm.expressions.get_weights_snapshot()


func _emit_state_changed() -> void:
	state_changed.emit()
	_refresh_min_info()


# ---------------------------------------------------------------------------
# Main Window Guidance Overlay, Context Menu, File Dialogs & Settings Window
# ---------------------------------------------------------------------------

func set_language_mode(mode: String, emit: bool = true) -> Dictionary:
	var prev_lang := I18n.lang()
	language_mode = I18n.normalize_mode(mode)
	var new_lang := I18n.set_mode(language_mode)
	if new_lang != prev_lang:
		_refresh_ui_for_language()
	if emit:
		_emit_state_changed()
	return {"ok": true, "language": language_mode, "effective_language": new_lang}


func _refresh_window_title() -> void:
	if get_window() != null:
		get_window().title = "UtsushiMirrorMin" if min_edition else I18n.t("うつしみらー")


func _refresh_ui_for_language() -> void:
	_refresh_window_title()
	_refresh_file_dialog_filters()
	_refresh_overlay_texts()
	_populate_static_ctx_menus()
	_refresh_context_menu()
	_refresh_tray_texts()
	if settings_window != null and settings_window.has_method("rebuild_for_language"):
		settings_window.rebuild_for_language()


func _refresh_file_dialog_filters() -> void:
	if _main_dialog_vrma != null:
		_main_dialog_vrma.filters = PackedStringArray([
			I18n.t("*.vrma,*.npz ; アニメーション (VRMA / SMPL の npz)"),
			"*.vrma ; VRM Animation",
			I18n.t("*.npz ; SMPL 系のモーション (AMASS など)"),
		])
	if _main_dialog_bg_video != null:
		_main_dialog_bg_video.filters = PackedStringArray([
			I18n.t("*.mp4,*.webm,*.mov,*.mkv,*.avi,*.m4v,*.wmv,*.ogv ; 動画"),
			I18n.t("*.ogv ; Ogg Theora (変換なしで使えます)"),
		])


func _build_main_file_dialogs() -> void:
	var th := UiThemeScript.get_theme()

	_main_dialog_vrm = FileDialog.new()
	_main_dialog_vrm.use_native_dialog = true  # Windows 標準のファイル選択画面
	_main_dialog_vrm.theme = th
	_main_dialog_vrm.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_main_dialog_vrm.access = FileDialog.ACCESS_FILESYSTEM
	_main_dialog_vrm.filters = PackedStringArray(["*.vrm ; VRM Model"])
	_main_dialog_vrm.file_selected.connect(func(p: String): load_vrm(p))
	add_child(_main_dialog_vrm)

	_main_dialog_vrma = FileDialog.new()
	_main_dialog_vrma.use_native_dialog = true  # Windows 標準のファイル選択画面
	_main_dialog_vrma.theme = th
	_main_dialog_vrma.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_main_dialog_vrma.access = FileDialog.ACCESS_FILESYSTEM
	_main_dialog_vrma.file_selected.connect(func(p: String): load_vrma_file(p, "", true))
	add_child(_main_dialog_vrma)

	_main_dialog_bg_img = FileDialog.new()
	_main_dialog_bg_img.use_native_dialog = true  # Windows 標準のファイル選択画面
	_main_dialog_bg_img.theme = th
	_main_dialog_bg_img.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_main_dialog_bg_img.access = FileDialog.ACCESS_FILESYSTEM
	_main_dialog_bg_img.filters = PackedStringArray(["*.png,*.jpg,*.jpeg,*.webp ; Image"])
	_main_dialog_bg_img.file_selected.connect(func(p: String): bg_manager.apply_background({"mode": "image", "image_path": p}))
	add_child(_main_dialog_bg_img)

	_main_dialog_bg_video = FileDialog.new()
	_main_dialog_bg_video.use_native_dialog = true  # Windows 標準のファイル選択画面
	_main_dialog_bg_video.theme = th
	_main_dialog_bg_video.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_main_dialog_bg_video.access = FileDialog.ACCESS_FILESYSTEM
	_main_dialog_bg_video.file_selected.connect(func(p: String): bg_manager.apply_background({"mode": "video", "video_path": p}))
	add_child(_main_dialog_bg_video)
	_refresh_file_dialog_filters()


func open_vrm_file_dialog() -> void:
	if _main_dialog_vrm != null:
		# 前に開いた VRM と同じフォルダから始める
		var last := str(current_vrm.model_path) if current_vrm != null else (str(recent_vrm_paths[0]) if not recent_vrm_paths.is_empty() else "")
		if last != "" and DirAccess.dir_exists_absolute(last.get_base_dir()):
			_main_dialog_vrm.current_dir = last.get_base_dir()
		_main_dialog_vrm.popup_centered(Vector2i(760, 520))


func open_vrma_file_dialog() -> void:
	if _main_dialog_vrma != null:
		_main_dialog_vrma.popup_centered(Vector2i(760, 520))


func open_bg_image_dialog() -> void:
	if _main_dialog_bg_img != null:
		_main_dialog_bg_img.popup_centered(Vector2i(760, 520))


func open_bg_video_dialog() -> void:
	if _main_dialog_bg_video != null:
		_main_dialog_bg_video.popup_centered(Vector2i(760, 520))


func _build_main_overlay() -> void:
	_overlay_layer = CanvasLayer.new()
	_overlay_layer.layer = 10
	add_child(_overlay_layer)

	_toast_layer = CanvasLayer.new()
	_toast_layer.layer = 20
	add_child(_toast_layer)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.theme = UiThemeScript.get_theme()
	_overlay_layer.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(540, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.06, 0.07, 0.92)
	style.border_color = Color("#c8252e")
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(28)
	card.add_theme_stylebox_override("panel", style)
	card.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton:
			var mb := ev as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_RIGHT and not mb.pressed:
				_on_main_right_clicked(mb.position)
				card.accept_event()
	)
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	card.add_child(vb)

	_overlay_title_lbl = Label.new()
	_overlay_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_overlay_title_lbl.add_theme_font_size_override("font_size", 26)
	vb.add_child(_overlay_title_lbl)

	_overlay_sub_lbl = Label.new()
	_overlay_sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_overlay_sub_lbl.add_theme_font_size_override("font_size", 18)
	_overlay_sub_lbl.add_theme_color_override("font_color", Color("#ff8a90"))
	vb.add_child(_overlay_sub_lbl)

	_overlay_guide_lbl = Label.new()
	_overlay_guide_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overlay_guide_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.94, 1.0))
	vb.add_child(_overlay_guide_lbl)

	_overlay_bundled_lbl = Label.new()
	_overlay_bundled_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_overlay_bundled_lbl.add_theme_font_size_override("font_size", 14)
	_overlay_bundled_lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.96, 1.0))
	vb.add_child(_overlay_bundled_lbl)

	_overlay_bundled_row = HBoxContainer.new()
	_overlay_bundled_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_overlay_bundled_row.add_theme_constant_override("separation", 12)
	vb.add_child(_overlay_bundled_row)
	_rebuild_overlay_bundled_cards()

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", 10)
	vb.add_child(btn_row)

	_overlay_btn_open = Button.new()
	_overlay_btn_open.pressed.connect(open_vrm_file_dialog)
	btn_row.add_child(_overlay_btn_open)

	_overlay_btn_settings = Button.new()
	_overlay_btn_settings.pressed.connect(open_settings_window)
	btn_row.add_child(_overlay_btn_settings)

	_overlay_error_lbl = Label.new()
	_overlay_error_lbl.visible = false
	_overlay_error_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overlay_error_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_overlay_error_lbl.add_theme_color_override("font_color", Color("#ff7b7b"))
	vb.add_child(_overlay_error_lbl)
	_refresh_overlay_texts()


func _rebuild_overlay_bundled_cards() -> void:
	if _overlay_bundled_row == null:
		return
	for ch in _overlay_bundled_row.get_children():
		ch.queue_free()
	_overlay_bundled_cards.clear()
	var entries: Array[Dictionary] = BundledModelsScript.list_bundled_models()
	if _overlay_bundled_lbl != null:
		_overlay_bundled_lbl.visible = not entries.is_empty()
	_overlay_bundled_row.visible = not entries.is_empty()
	for entry in entries:
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(124, 212)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var sb_n := StyleBoxFlat.new()
		sb_n.bg_color = Color(0.07, 0.082, 0.118, 0.95)
		sb_n.border_color = Color(0.22, 0.25, 0.34, 1.0)
		sb_n.set_border_width_all(1)
		sb_n.set_corner_radius_all(10)
		sb_n.set_content_margin_all(7)
		btn.add_theme_stylebox_override("normal", sb_n)
		var sb_h := sb_n.duplicate() as StyleBoxFlat
		sb_h.bg_color = Color(0.11, 0.125, 0.18, 1.0)
		sb_h.border_color = Color("#c8252e")
		sb_h.set_border_width_all(2)
		btn.add_theme_stylebox_override("hover", sb_h)
		btn.add_theme_stylebox_override("pressed", sb_h)
		btn.add_theme_stylebox_override("focus", sb_h)

		var cvb := VBoxContainer.new()
		cvb.set_anchors_preset(Control.PRESET_FULL_RECT)
		cvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cvb.add_theme_constant_override("separation", 6)
		btn.add_child(cvb)

		var frame_p := PanelContainer.new()
		frame_p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame_p.custom_minimum_size = Vector2(110, 174)
		frame_p.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var frame_sb := StyleBoxFlat.new()
		frame_sb.bg_color = Color(0.094, 0.11, 0.157, 1.0)
		frame_sb.set_corner_radius_all(6)
		frame_sb.set_content_margin_all(2)
		frame_p.add_theme_stylebox_override("panel", frame_sb)
		cvb.add_child(frame_p)

		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.texture = BundledModelsScript.load_thumbnail_texture(entry, bridge)
		frame_p.add_child(tr)

		var lbl := Label.new()
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 13)
		lbl.add_theme_color_override("font_color", Color(0.92, 0.94, 0.98, 1.0))
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cvb.add_child(lbl)

		var vp := str(entry.get("vrm_path", ""))
		btn.pressed.connect(func():
			load_bundled_vrm(vp)
		)
		_overlay_bundled_row.add_child(btn)
		_overlay_bundled_cards.append({"button": btn, "label": lbl, "entry": entry})


func _refresh_overlay_texts() -> void:
	if _overlay_title_lbl != null:
		_overlay_title_lbl.text = I18n.t("うつしみらー")
	if _overlay_sub_lbl != null:
		_overlay_sub_lbl.text = I18n.t("ここに .vrm ファイルをドラッグ＆ドロップして読み込み")
	if _overlay_guide_lbl != null:
		_overlay_guide_lbl.text = I18n.t(
			"• .vrm / .vrma ファイルをウィンドウへそのままドロップできます\n"
			+ "• カメラ操作: 左ドラッグ回転 / Shift+左または中ドラッグ平行移動 / ホイール拡大縮小\n"
			+ "• 右クリック: メニューを開く（設定ウィンドウの再表示・ポーズ・背景切替など）\n"
			+ "• F1〜F10: 表情切替 / F11: スクショ / F12: 録画 / Ctrl+Shift+S: 設定表示切替"
		)
	if _overlay_bundled_lbl != null:
		_overlay_bundled_lbl.text = I18n.t("同梱モデル（クリックで読み込み）")
	for card in _overlay_bundled_cards:
		var lbl: Label = card["label"]
		var btn: Button = card["button"]
		var entry: Dictionary = card["entry"]
		var dname: String = BundledModelsScript.display_name(entry)
		lbl.text = dname
		btn.tooltip_text = I18n.t("同梱モデルを読み込む: %s") % dname
	if _overlay_btn_open != null:
		_overlay_btn_open.text = I18n.t("VRM を開く...")
	if _overlay_btn_settings != null:
		_overlay_btn_settings.text = I18n.t("設定ウィンドウを開く")


func _update_overlay_visibility() -> void:
	if _overlay_layer != null:
		_overlay_layer.visible = (current_vrm == null)


func _build_context_menu() -> void:
	var th := UiThemeScript.get_theme()

	_context_menu = PopupMenu.new()
	_context_menu.theme = th
	_context_menu.id_pressed.connect(_on_context_menu_id)
	add_child(_context_menu)

	_ctx_file_menu = PopupMenu.new()
	_ctx_file_menu.theme = th
	_ctx_file_menu.id_pressed.connect(_on_context_menu_id)
	_context_menu.add_child(_ctx_file_menu)

	_ctx_bundled_menu = PopupMenu.new()
	_ctx_bundled_menu.theme = th
	_ctx_bundled_menu.id_pressed.connect(_on_ctx_bundled_id)
	_ctx_file_menu.add_child(_ctx_bundled_menu)

	_ctx_cam_menu = PopupMenu.new()
	_ctx_cam_menu.theme = th
	_ctx_cam_menu.id_pressed.connect(_on_ctx_cam_id)
	_context_menu.add_child(_ctx_cam_menu)

	_ctx_expr_menu = PopupMenu.new()
	_ctx_expr_menu.theme = th
	_ctx_expr_menu.id_pressed.connect(_on_ctx_expr_id)
	_context_menu.add_child(_ctx_expr_menu)

	_ctx_prop_menu = PopupMenu.new()
	_ctx_prop_menu.theme = th
	_ctx_prop_menu.id_pressed.connect(_on_ctx_prop_id)
	_context_menu.add_child(_ctx_prop_menu)

	_ctx_anim_menu = PopupMenu.new()
	_ctx_anim_menu.theme = th
	_ctx_anim_menu.id_pressed.connect(_on_ctx_anim_id)
	_context_menu.add_child(_ctx_anim_menu)

	_ctx_bg_menu = PopupMenu.new()
	_ctx_bg_menu.theme = th
	_ctx_bg_menu.id_pressed.connect(_on_ctx_bg_id)
	_context_menu.add_child(_ctx_bg_menu)
	_populate_static_ctx_menus()


func _populate_static_ctx_menus() -> void:
	if _ctx_cam_menu != null:
		_ctx_cam_menu.clear()
		var cam_labels := ["全身 (full_body)", "バストアップ (bust)", "顔アップ (face)", "背面 (back)", "左側面 (left)", "右側面 (right)", "俯瞰 (top_down)"]
		for i in range(cam_labels.size()):
			_ctx_cam_menu.add_item(I18n.t(cam_labels[i]), i)
		_ctx_cam_menu.add_separator()
		_ctx_cam_menu.add_item(I18n.t("オートフレーム"), 99)

	if _ctx_expr_menu != null:
		_ctx_expr_menu.clear()
		var expr_labels := ["通常", "笑顔", "怒り", "悲しみ", "リラックス", "驚き"]
		for i in range(expr_labels.size()):
			_ctx_expr_menu.add_item(I18n.t(expr_labels[i]), i)
		_ctx_expr_menu.add_separator()
		_ctx_expr_menu.add_item(I18n.t("表情をリセット"), 999)

	if _ctx_bg_menu != null:
		_ctx_bg_menu.clear()
		_ctx_bg_menu.add_item(I18n.t("単色 (Solid)"), 0)
		_ctx_bg_menu.add_item(I18n.t("クロマキー緑"), 1)
		_ctx_bg_menu.add_item(I18n.t("クロマキー青"), 2)
		_ctx_bg_menu.add_item(I18n.t("グラデーション"), 3)
		_ctx_bg_menu.add_item(I18n.t("デスクトップ透過 (マスコット)"), 4)
		_ctx_bg_menu.add_item(I18n.t("通常ウィンドウに戻す"), 5)
		_ctx_bg_menu.add_separator()
		_ctx_bg_menu.add_check_item(I18n.t("常に最前面"), 10)
		_ctx_bg_menu.add_check_item(I18n.t("クリックスルー (解除はタスクトレイから)"), 11)


func _refresh_context_menu() -> void:
	if _context_menu == null:
		return
	_context_menu.clear()

	var sw_vis: bool = settings_window != null and settings_window.visible
	_context_menu.add_item(I18n.t("設定ウィンドウを閉じる" if sw_vis else "設定ウィンドウを開く"), 1)
	var trk_label := I18n.t("▶ トラッキング開始")
	if tracking != null:
		if tracking.is_running():
			trk_label = I18n.t("■ トラッキング停止")
		elif not tracking.is_installed():
			trk_label = I18n.t("⬇ トラッキングをインストール...")
	_context_menu.add_item(trk_label, 20)
	_context_menu.add_separator()

	_ctx_file_menu.clear()
	_ctx_file_menu.add_item(I18n.t("VRM を開く..."), 2)
	_ctx_file_menu.add_item(I18n.t("VRMA モーションを開く..."), 3)
	_ctx_file_menu.add_separator()
	_ctx_bundled_menu.clear()
	_ctx_bundled_paths.clear()
	for entry in BundledModelsScript.list_bundled_models():
		var bid := _ctx_bundled_paths.size()
		_ctx_bundled_paths.append(str(entry.get("vrm_path", "")))
		_ctx_bundled_menu.add_item(BundledModelsScript.display_name(entry), bid)
	_ctx_file_menu.add_submenu_node_item(I18n.t("同梱モデル"), _ctx_bundled_menu, 4)
	_ctx_file_menu.add_item(I18n.t("モデルをアンロード"), 5)
	_ctx_file_menu.set_item_disabled(_ctx_file_menu.get_item_index(5), current_vrm == null)
	_context_menu.add_submenu_node_item(I18n.t("モデル・ファイル"), _ctx_file_menu, 13)
	_context_menu.add_separator()

	_context_menu.add_submenu_node_item(I18n.t("カメラ"), _ctx_cam_menu, 10)
	_context_menu.add_submenu_node_item(I18n.t("表情"), _ctx_expr_menu, 14)

	_ctx_prop_menu.clear()
	var cur_prop := str(prop_settings.get("prop", ""))
	_ctx_prop_menu.add_check_item(I18n.t("なし"), 0)
	_ctx_prop_menu.set_item_checked(_ctx_prop_menu.get_item_index(0), cur_prop == "")
	for i in range(VrmPropsScript.ORDER.size()):
		var pid: String = str(VrmPropsScript.ORDER[i])
		var pname: String = I18n.t(str(VrmPropsScript.PROPS[pid].name))
		_ctx_prop_menu.add_check_item(pname, i + 1)
		_ctx_prop_menu.set_item_checked(_ctx_prop_menu.get_item_index(i + 1), cur_prop == pid)
	_context_menu.add_submenu_node_item(I18n.t("小物"), _ctx_prop_menu, 15)

	_ctx_anim_menu.clear()
	for c in _ctx_anim_menu.get_children():
		if c is PopupMenu:
			_ctx_anim_menu.remove_child(c)
			c.queue_free()
	# カテゴリーごとの小メニューに分ける
	_ctx_anim_names.clear()
	for g in AnimCategoryScript.group(vrma_player.get_clip_names()):
		var sub := PopupMenu.new()
		sub.theme = _ctx_anim_menu.theme
		sub.id_pressed.connect(_on_ctx_anim_id)
		_ctx_anim_menu.add_child(sub)
		var any_playing := false
		# 女性・男性・共通に分ける (性別の無いものしか無いカテゴリーは見出しを付けない)
		var parts := {"female": [], "male": [], "": []}
		for nm in g[1]:
			parts[AnimCategoryScript.gender_of(str(nm))].append(str(nm))
		var has_gender: bool = not parts["female"].is_empty() or not parts["male"].is_empty()
		for key in ["female", "male", ""]:
			if parts[key].is_empty():
				continue
			if has_gender:
				sub.add_separator(I18n.t({"female": "女性", "male": "男性", "": "共通"}[key]))
			for nm in parts[key]:
				var id := _ctx_anim_names.size()
				_ctx_anim_names.append(nm)
				sub.add_check_item(AnimCategoryScript.display_name(nm), id)
				var on: bool = vrma_player.playing and vrma_player.current_name == nm
				sub.set_item_checked(sub.get_item_index(id), on)
				any_playing = any_playing or on
		_ctx_anim_menu.add_submenu_node_item(("● " if any_playing else "") + AnimCategoryScript.category_display_name(str(g[0])), sub)
	_ctx_anim_menu.add_separator()
	_ctx_anim_menu.add_item(I18n.t("停止 / リセット (Rest Pose)"), 999)
	_context_menu.add_submenu_node_item(I18n.t("モーション"), _ctx_anim_menu, 11)
	_context_menu.add_item(I18n.t("立ち上がる" if posture.is_seated() else "座る"), 16)
	_context_menu.set_item_disabled(_context_menu.get_item_index(16), current_vrm == null)

	_ctx_bg_menu.set_item_checked(_ctx_bg_menu.get_item_index(10), bg_manager.win_always_on_top)
	_ctx_bg_menu.set_item_checked(_ctx_bg_menu.get_item_index(11), bg_manager.win_click_through)
	_context_menu.add_submenu_node_item(I18n.t("背景・ウィンドウ"), _ctx_bg_menu, 12)
	_context_menu.add_separator()

	_context_menu.add_item(I18n.t("スクリーンショット撮影 (F11)"), 6)
	_context_menu.add_separator()
	_context_menu.add_item(I18n.t("終了"), 9)


func _on_main_right_clicked(_local_pos: Vector2) -> void:
	if _context_menu == null:
		return
	_refresh_context_menu()
	var screen_pos: Vector2i = DisplayServer.mouse_get_position()
	_context_menu.reset_size()
	_context_menu.popup(Rect2i(screen_pos, Vector2i.ZERO))


func _on_context_menu_id(id: int) -> void:
	match id:
		16:
			posture.apply({"posture": "stand" if posture.is_seated() else "sit"})
		1:
			toggle_settings_window()
		2:
			open_vrm_file_dialog()
		3:
			open_vrma_file_dialog()
		4:
			var entries := BundledModelsScript.list_bundled_models()
			if not entries.is_empty():
				load_bundled_vrm(str(entries[0].get("vrm_path", "")))
		5:
			unload_vrm()
		6:
			take_screenshot()
		7:
			bg_manager.apply_window({"always_on_top": not bg_manager.win_always_on_top})
		8:
			bg_manager.apply_window({"click_through": not bg_manager.win_click_through})
		9:
			_shutting_down = true
			save_config()
			get_tree().call_deferred("quit", 0)
		20:
			if tracking != null:
				if tracking.is_running():
					stop_tracking()
				elif not tracking.is_installed():
					open_settings_window()
					if settings_window != null:
						settings_window._select_tab("Tracking")
						settings_window._show_tracking_install_dialog()
				else:
					var r: Dictionary = start_tracking()
					if not r.get("ok", false) and settings_window != null:
						settings_window.show_snackbar(I18n.t("トラッキング開始エラー: ") + str(r.get("error", "")))


func _on_ctx_bundled_id(id: int) -> void:
	if id >= 0 and id < _ctx_bundled_paths.size():
		load_bundled_vrm(_ctx_bundled_paths[id])


func _on_ctx_cam_id(id: int) -> void:
	var presets := ["full_body", "bust", "face", "back", "left", "right", "top_down"]
	if id >= 0 and id < presets.size():
		camera_rig.apply_preset(presets[id], _get_model_height())
	elif id == 99 and current_vrm != null:
		camera_rig.auto_frame(current_vrm.get_approx_bounds())


func _on_ctx_expr_id(id: int) -> void:
	if id == 999:
		reset_expressions(0.15)
		return
	var quick := ["neutral", "happy", "angry", "sad", "relaxed", "surprised"]
	if id >= 0 and id < quick.size():
		set_expressions_weights({quick[id]: 1.0}, 0.15, true)


func _on_ctx_prop_id(id: int) -> void:
	if id == 0:
		set_prop("")
	elif id >= 1 and id - 1 < VrmPropsScript.ORDER.size():
		set_prop(str(VrmPropsScript.ORDER[id - 1]))


## カテゴリー → 名前の並び (一覧と同じ順)
func _animation_categories() -> Dictionary:
	var out := {}
	for g in AnimCategoryScript.group(vrma_player.get_clip_names()):
		out[g[0]] = g[1]
	return out


func _on_ctx_anim_id(id: int) -> void:
	if id == 999:
		stop_animation_internal()
		reset_bones_pose()
		return
	if id >= 0 and id < _ctx_anim_names.size():
		play_animation_internal(_ctx_anim_names[id], true, 1.0, 0.25)


func _on_ctx_bg_id(id: int) -> void:
	match id:
		0:
			bg_manager.apply_background({"mode": "solid"})
		1:
			bg_manager.apply_background({"mode": "chroma_green"})
		2:
			bg_manager.apply_background({"mode": "chroma_blue"})
		3:
			bg_manager.apply_background({"mode": "gradient"})
		4:
			bg_manager.apply_background({"mode": "transparent_window"})
			bg_manager.apply_window({"transparent": true, "borderless": true, "always_on_top": true})
		5:
			bg_manager.restore_normal_window()
		10:
			bg_manager.apply_window({"always_on_top": not bg_manager.win_always_on_top})
		11:
			bg_manager.apply_window({"click_through": not bg_manager.win_click_through})


func _startup_show_settings() -> void:
	if settings_window == null or DisplayServer.get_name() == "headless":
		return
	_position_settings_window_beside_main()
	if _cfg_settings_visible or current_vrm == null:
		open_settings_window()
	else:
		settings_window.visible = false
		_emit_state_changed()


func open_settings_window() -> void:
	if settings_window == null:
		return
	_ensure_settings_window_on_screen()
	settings_window.visible = true
	settings_window.grab_focus()
	_emit_state_changed()


func close_settings_window() -> void:
	if settings_window == null:
		return
	settings_window.visible = false
	_emit_state_changed()


func toggle_settings_window() -> void:
	if settings_window == null:
		return
	if settings_window.visible:
		close_settings_window()
	else:
		open_settings_window()


func _position_settings_window_beside_main() -> void:
	if settings_window == null or DisplayServer.get_name() == "headless":
		return
	var usable: Rect2i = DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
	if usable.size.x <= 0 or usable.size.y <= 0:
		return
	var max_sz := Vector2i(maxi(420, usable.size.x - 40), maxi(500, usable.size.y - 40))
	settings_window.size = Vector2i(mini(settings_window.size.x, max_sz.x), mini(settings_window.size.y, max_sz.y))
	var main_pos: Vector2i = DisplayServer.window_get_position()
	var main_sz: Vector2i = DisplayServer.window_get_size()
	var sw_sz: Vector2i = settings_window.size
	var x: int = main_pos.x + main_sz.x + 12
	if x + sw_sz.x > usable.position.x + usable.size.x:
		var left_x: int = main_pos.x - sw_sz.x - 12
		if left_x >= usable.position.x:
			x = left_x
		else:
			x = usable.position.x + usable.size.x - sw_sz.x
	var y: int = clampi(main_pos.y, usable.position.y + 30, usable.position.y + usable.size.y - sw_sz.y)
	settings_window.position = Vector2i(x, y)


func _ensure_settings_window_on_screen() -> void:
	if settings_window == null or DisplayServer.get_name() == "headless":
		return
	var usable: Rect2i = DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
	if usable.size.x <= 0 or usable.size.y <= 0:
		return
	var pos: Vector2i = settings_window.position
	var sz: Vector2i = settings_window.size
	var clamped_x: int = clampi(pos.x, usable.position.x, usable.position.x + maxi(0, usable.size.x - sz.x))
	var clamped_y: int = clampi(pos.y, usable.position.y + 24, usable.position.y + maxi(24, usable.size.y - sz.y))
	if clamped_x != pos.x or clamped_y != pos.y:
		settings_window.position = Vector2i(clamped_x, clamped_y)


# ---------------------------------------------------------------------------
# Extended Runtime Controls (Model Transform, SpringBone, Bone Pose, Reset)
# ---------------------------------------------------------------------------

func set_model_transform(params: Dictionary) -> void:
	if model_root == null:
		return
	if typeof(params.get("position", null)) == TYPE_ARRAY and params["position"].size() >= 3:
		var p: Array = params["position"]
		model_root.position = Vector3(float(p[0]), float(p[1]), float(p[2]))
	if params.get("rotation_y_deg", null) != null:
		model_root.rotation_degrees.y = float(params["rotation_y_deg"])
	if params.get("scale", null) != null:
		var sc: float = clampf(float(params["scale"]), 0.1, 5.0)
		model_root.scale = Vector3(sc, sc, sc)
	_emit_state_changed()


func reset_model_transform() -> void:
	set_model_transform({"position": [0.0, 0.0, 0.0], "rotation_y_deg": 0.0, "scale": 1.0})


func get_model_transform_dict() -> Dictionary:
	if model_root == null:
		return {"position": [0.0, 0.0, 0.0], "rotation_y_deg": 0.0, "scale": 1.0}
	return {
		"position": [model_root.position.x, model_root.position.y, model_root.position.z],
		"rotation_y_deg": model_root.rotation_degrees.y,
		"scale": model_root.scale.x,
	}


func _apply_spring_bone_to_vrm() -> void:
	if current_vrm != null and current_vrm.spring_bone != null:
		current_vrm.spring_bone.enabled = _spring_enabled
		current_vrm.spring_bone.gravity_scale = _spring_gravity_scale
		current_vrm.spring_bone.stiffness_scale = _spring_stiffness_scale
		current_vrm.spring_bone.drag_scale = _spring_drag_scale
		current_vrm.spring_bone.inertia_scale = _spring_inertia_scale
		current_vrm.spring_bone.tip_flexibility = _spring_tip_flexibility
		current_vrm.spring_bone.wind_turbulence = _spring_wind_turbulence
		current_vrm.spring_bone.floor_collision_enabled = _spring_floor_collision
		current_vrm.spring_bone.external_wind = _spring_wind


func _detect_spring_preset() -> String:
	for pname in SPRING_PRESETS.keys():
		var p: Dictionary = SPRING_PRESETS[pname]
		if (
			absf(_spring_gravity_scale - float(p["gravity_scale"])) < 0.01
			and absf(_spring_stiffness_scale - float(p["stiffness_scale"])) < 0.01
			and absf(_spring_drag_scale - float(p["drag_scale"])) < 0.01
			and absf(_spring_inertia_scale - float(p["inertia_scale"])) < 0.01
			and absf(_spring_tip_flexibility - float(p["tip_flexibility"])) < 0.01
			and absf(_spring_wind_turbulence - float(p["wind_turbulence"])) < 0.01
		):
			return str(pname)
	return "custom"


func set_spring_bone_params(params: Dictionary) -> void:
	var preset_applied := false
	if params.has("preset") and params["preset"] != null:
		var pname := str(params["preset"])
		if SPRING_PRESETS.has(pname):
			var p: Dictionary = SPRING_PRESETS[pname]
			_spring_gravity_scale = float(p["gravity_scale"])
			_spring_stiffness_scale = float(p["stiffness_scale"])
			_spring_drag_scale = float(p["drag_scale"])
			_spring_inertia_scale = float(p["inertia_scale"])
			_spring_tip_flexibility = float(p["tip_flexibility"])
			_spring_wind_turbulence = float(p["wind_turbulence"])
			_spring_preset = pname
			preset_applied = true
	if params.has("enabled") and params["enabled"] != null:
		_spring_enabled = bool(params["enabled"])
	if params.has("gravity_scale") and params["gravity_scale"] != null:
		_spring_gravity_scale = clampf(float(params["gravity_scale"]), 0.0, 3.0)
		preset_applied = false
	if params.has("stiffness_scale") and params["stiffness_scale"] != null:
		_spring_stiffness_scale = clampf(float(params["stiffness_scale"]), 0.0, 3.0)
		preset_applied = false
	if params.has("drag_scale") and params["drag_scale"] != null:
		_spring_drag_scale = clampf(float(params["drag_scale"]), 0.05, 2.5)
		preset_applied = false
	if params.has("inertia_scale") and params["inertia_scale"] != null:
		_spring_inertia_scale = clampf(float(params["inertia_scale"]), 0.3, 2.5)
		preset_applied = false
	if params.has("tip_flexibility") and params["tip_flexibility"] != null:
		_spring_tip_flexibility = clampf(float(params["tip_flexibility"]), 0.0, 1.0)
		preset_applied = false
	if params.has("wind_turbulence") and params["wind_turbulence"] != null:
		_spring_wind_turbulence = clampf(float(params["wind_turbulence"]), 0.0, 1.0)
		preset_applied = false
	if params.has("floor_collision") and params["floor_collision"] != null:
		_spring_floor_collision = bool(params["floor_collision"])
	if params.has("wind") and typeof(params["wind"]) == TYPE_ARRAY and params["wind"].size() >= 3:
		var w: Array = params["wind"]
		_spring_wind = Vector3(float(w[0]), float(w[1]), float(w[2]))
		if lighting_rig != null:
			lighting_rig.wind = _spring_wind
	if not preset_applied:
		_spring_preset = _detect_spring_preset()
	_apply_spring_bone_to_vrm()
	_emit_state_changed()


func get_spring_bone_params_dict() -> Dictionary:
	return {
		"enabled": _spring_enabled,
		"preset": _spring_preset,
		"gravity_scale": _spring_gravity_scale,
		"stiffness_scale": _spring_stiffness_scale,
		"drag_scale": _spring_drag_scale,
		"inertia_scale": _spring_inertia_scale,
		"tip_flexibility": _spring_tip_flexibility,
		"wind_turbulence": _spring_wind_turbulence,
		"floor_collision": _spring_floor_collision,
		"wind": [_spring_wind.x, _spring_wind.y, _spring_wind.z],
	}


func set_single_bone_euler(bname: String, euler_deg: Vector3) -> void:
	_direct_bone_euler_deg[bname] = euler_deg
	if current_vrm != null:
		current_vrm.direct_bone_overrides[bname] = Quaternion.from_euler(
			Vector3(deg_to_rad(euler_deg.x), deg_to_rad(euler_deg.y), deg_to_rad(euler_deg.z))
		)
	_emit_state_changed()


func clear_single_bone_pose(bname: String) -> void:
	_direct_bone_euler_deg.erase(bname)
	if current_vrm != null:
		current_vrm.direct_bone_overrides.erase(bname)
	_emit_state_changed()


func get_direct_bones_euler_deg() -> Dictionary:
	return _direct_bone_euler_deg.duplicate()


func get_direct_hips_offset() -> Vector3:
	if current_vrm != null and current_vrm.has_direct_hips_offset:
		return current_vrm.direct_hips_offset
	return Vector3.ZERO


func set_direct_hips_offset(offset: Vector3, enabled: bool = true) -> void:
	if current_vrm == null:
		return
	current_vrm.direct_hips_offset = offset if enabled else Vector3.ZERO
	current_vrm.has_direct_hips_offset = enabled


func mirror_bones_pose(left_to_right: bool) -> void:
	var src_prefix: String = "left" if left_to_right else "right"
	var dst_prefix: String = "right" if left_to_right else "left"
	var keys := _direct_bone_euler_deg.keys().duplicate()
	for k in keys:
		var sk: String = str(k)
		if sk.begins_with(src_prefix):
			var dst_name: String = dst_prefix + sk.substr(src_prefix.length())
			var ev: Vector3 = _direct_bone_euler_deg[sk]
			var mirrored := Vector3(ev.x, -ev.y, -ev.z)
			_direct_bone_euler_deg[dst_name] = mirrored
			if current_vrm != null:
				current_vrm.direct_bone_overrides[dst_name] = Quaternion.from_euler(
					Vector3(deg_to_rad(mirrored.x), deg_to_rad(mirrored.y), deg_to_rad(mirrored.z))
				)
	_emit_state_changed()


static func _ax(axis: Vector3, deg: float) -> Quaternion:
	return Quaternion(axis, deg_to_rad(deg))


static func _quat_to_euler_deg(q: Quaternion) -> Array:
	var e: Vector3 = q.normalized().get_euler()
	return [rad_to_deg(e.x), rad_to_deg(e.y), rad_to_deg(e.z)]


## transition_sec > 0 なら、今の姿勢からなめらかに移す。
## keep_animation = true なら、再生中のアニメーションを止めずに、その上へポーズを重ねる。
## ---- 手に持つ小物
func list_props() -> Array:
	var out: Array = []
	for id in VrmPropsScript.ORDER:
		var d: Dictionary = VrmPropsScript.PROPS[id]
		out.append({"id": id, "name": str(d.name), "kind": str(d.kind), "drink": str(d.get("aim", "")) == "upright"})
	return out


func prop_state() -> Dictionary:
	var st: Dictionary = prop_settings.duplicate()
	if current_vrm != null and current_vrm.props != null:
		st["action"] = current_vrm.props.state().get("action", "")
	return st


## 小物を持たせる。prop = "" で放す。hand は片手で持つものの手 ("right" / "left"、空なら今のまま)
func set_prop(prop: String, hand: String = "", emit: bool = true) -> Dictionary:
	if prop != "" and not VrmPropsScript.PROPS.has(prop):
		return {"ok": false, "error": I18n.tf("小物がありません: %s (使えるもの: %s)", [prop, ", ".join(VrmPropsScript.ORDER)])}
	if hand != "" and not (hand in ["left", "right"]):
		return {"ok": false, "error": I18n.t("hand は left か right です")}
	prop_settings["prop"] = prop
	if hand != "":
		prop_settings["hand"] = hand
	if current_vrm != null and current_vrm.props != null:
		current_vrm.props.set_prop(prop, str(prop_settings.hand))
	if emit:
		_emit_state_changed()
	return {"ok": true, "prop": prop_state()}


## 小物の見た目の設定。
##   scale (今の小物の大きさ) / scales {id: 倍率} / drink_color / pad_color / phone_image (画像のパス。"" で元の画面)
##   stand_auto (スタンドマイクの高さをモデルに合わせる) / stand_height (自分で決めるときの、マイクの床からの高さ m)
func set_prop_options(params: Dictionary, emit: bool = true) -> Dictionary:
	if typeof(params.get("scales", null)) == TYPE_DICTIONARY:
		var sc := {}
		for k in params["scales"].keys():
			sc[str(k)] = clampf(float(params["scales"][k]), 0.3, 3.0)
		prop_settings["scales"] = sc
	if params.has("scale") and params["scale"] != null:
		var pid := str(params.get("prop", prop_settings.get("prop", "")))
		if pid != "":
			var sc2: Dictionary = (prop_settings.get("scales", {}) as Dictionary).duplicate()
			sc2[pid] = clampf(float(params["scale"]), 0.3, 3.0)
			prop_settings["scales"] = sc2
	for k in ["drink_color", "pad_color"]:
		if params.has(k) and params[k] != null:
			var pc := Color(str(params[k]))
			# 飲み物は透明度も残す (半透明・透明の飲み物)。不透明なら今までどおり 6 桁
			prop_settings[k] = "#" + pc.to_html(k == "drink_color" and pc.a < 0.999)
	if params.has("phone_image") and params["phone_image"] != null:
		prop_settings["phone_image"] = str(params["phone_image"])
	if params.has("stand_auto") and params["stand_auto"] != null:
		prop_settings["stand_auto"] = bool(params["stand_auto"])
	if params.has("stand_height") and params["stand_height"] != null:
		prop_settings["stand_height"] = clampf(float(params["stand_height"]), 0.4, 2.5)
	if current_vrm != null and current_vrm.props != null:
		current_vrm.props.set_appearance(prop_settings)
	if emit:
		_emit_state_changed()
	return {"ok": true, "prop": prop_state()}


## 小物の動き: "drink" (飲み物を口へ運んで飲む。トラッキングしていない手のとき)
func prop_action(action: String) -> Dictionary:
	if current_vrm == null or current_vrm.props == null:
		return {"ok": false, "error": I18n.t("モデルがありません")}
	if not current_vrm.props.start_action(action):
		return {"ok": false, "error": I18n.t("今の小物ではできない動きです: ") + action}
	return {"ok": true}


func apply_pose_preset(preset_name: String, transition_sec: float = 0.0, keep_animation: bool = false) -> void:
	if not keep_animation:
		stop_animation_internal()
	if transition_sec <= 0.0:
		reset_bones_pose()
	if current_vrm == null or preset_name == "t_pose" or preset_name == "reset":
		if transition_sec > 0.0:
			reset_bones_pose_smooth(transition_sec)
		_emit_state_changed()
		return

	var bones := {}
	var hips_pos := Vector3.ZERO
	match preset_name:
		"a_pose":
			bones = {
				"leftUpperArm": [0, 0, -45],
				"rightUpperArm": [0, 0, 45],
				"leftThumbProximal": [0, 15, 0],
				"rightThumbProximal": [0, -15, 0],
			}
		"attention":
			bones = {
				"leftUpperArm": [0, 0, -72],
				"rightUpperArm": [0, 0, 72],
				"leftLowerArm": [0, -8, -4],
				"rightLowerArm": [0, 8, 4],
			}
		"wave":
			# Friendly side wave beside right cheek/shoulder (clear of face), palm facing camera
			var r_ua: Quaternion = _ax(Vector3.UP, 14.0) * _ax(Vector3.BACK, 34.0) * _ax(Vector3.RIGHT, -82.0)
			var r_la: Quaternion = _ax(Vector3.BACK, 6.0) * _ax(Vector3.UP, 102.0)
			bones = {
				"spine": [0, -3, -3],
				"chest": [0, -3, -2],
				"head": [-2, 6, 6],
				"leftUpperArm": [0, 0, -56],
				"leftLowerArm": [0, -14, -6],
				"rightShoulder": [0, 0, 4],
				"rightUpperArm": _quat_to_euler_deg(r_ua),
				"rightLowerArm": _quat_to_euler_deg(r_la),
				"rightHand": [0, 0, -10],
			}
		"peace":
			# Clean V-sign beside right cheek using Z-axis finger curl & natural thumb tuck
			var r_ua_p: Quaternion = _ax(Vector3.UP, 24.0) * _ax(Vector3.BACK, 42.0) * _ax(Vector3.RIGHT, -76.0)
			var r_la_p: Quaternion = _ax(Vector3.BACK, 6.0) * _ax(Vector3.UP, 112.0)
			bones = {
				"spine": [0, 4, 2],
				"head": [-2, -8, -6],
				"leftUpperArm": [0, 0, -56],
				"leftLowerArm": [0, -16, -6],
				"rightUpperArm": _quat_to_euler_deg(r_ua_p),
				"rightLowerArm": _quat_to_euler_deg(r_la_p),
				"rightHand": [0, 12, -4],
				"rightIndexProximal": [0, 10, 0],
				"rightMiddleProximal": [0, -10, 0],
				"rightThumbMetacarpal": [-8, -46, 18],
				"rightThumbProximal": [-6, -34, 26],
				"rightThumbDistal": [0, -16, 34],
				"rightRingProximal": [0, 0, 80],
				"rightRingIntermediate": [0, 0, 95],
				"rightRingDistal": [0, 0, 75],
				"rightLittleProximal": [0, 0, 80],
				"rightLittleIntermediate": [0, 0, 95],
				"rightLittleDistal": [0, 0, 75],
			}
		"sit":
			hips_pos = Vector3(0.0, -0.38, -0.08)
			bones = {
				"hips": [-5, 0, 0],
				"spine": [4, 0, 0],
				"chest": [3, 0, 0],
				"leftUpperLeg": [-85, 6, 4],
				"rightUpperLeg": [-85, -6, -4],
				"leftLowerLeg": [88, 0, 0],
				"rightLowerLeg": [88, 0, 0],
				"leftFoot": [-5, 0, 0],
				"rightFoot": [-5, 0, 0],
				"leftUpperArm": [18, -20, -52],
				"rightUpperArm": [18, 20, 52],
				"leftLowerArm": [0, -48, -15],
				"rightLowerArm": [0, 48, 15],
			}
		"hands_on_hips":
			# Lower upper arms around +Z (-46/+46) and roll +X (+58) so bent elbows rest hands on waist sides
			var l_ua_h: Quaternion = _ax(Vector3.UP, -4.0) * _ax(Vector3.BACK, -46.0) * _ax(Vector3.RIGHT, 58.0)
			var r_ua_h: Quaternion = _ax(Vector3.UP, 4.0) * _ax(Vector3.BACK, 46.0) * _ax(Vector3.RIGHT, 58.0)
			bones = {
				"spine": [-2, 0, 0],
				"head": [2, 0, 0],
				"leftUpperArm": _quat_to_euler_deg(l_ua_h),
				"rightUpperArm": _quat_to_euler_deg(r_ua_h),
				"leftLowerArm": [0, -114, 0],
				"rightLowerArm": [0, 114, 0],
				"leftHand": [0, 12, -26],
				"rightHand": [0, -12, 26],
			}

	var spec_bones := {}
	for k in bones.keys():
		spec_bones[k] = {"euler_deg": bones[k]}
	var pose_params: Dictionary = {"bones": spec_bones}
	if transition_sec > 0.0:
		pose_params["transition_sec"] = transition_sec
		pose_params["clear_others"] = true
	if hips_pos.length_squared() > 1e-8:
		pose_params["hips_position"] = [hips_pos.x, hips_pos.y, hips_pos.z]
	set_bones_pose(pose_params)
	_emit_state_changed()


func reset_all_settings() -> void:
	reset_model_transform()
	dynamic_lighting.apply_params({"preset": "", "intensity": 1.0, "speed": 1.0})
	lighting_rig.reset_to_defaults()
	post_effects.apply_preset("none")
	post_effects.reset_shade()
	set_spring_bone_params({"enabled": true, "preset": "default", "floor_collision": true, "wind": [0.0, 0.0, 0.0]})
	if current_vrm != null:
		camera_rig.auto_frame(current_vrm.get_approx_bounds())
	else:
		camera_rig.apply_preset("full_body", 1.6)
	camera_rig.apply_params({"fov_deg": 35.0, "orthographic": false})
	bg_manager.restore_normal_window()
	bg_manager.apply_background({"color": "#1e222b", "gradient_bottom": "#0f1218"})
	bg_manager.apply_output_viewport({"width": 1280, "height": 720, "background_mode": "transparent", "color": "#00ff00"})
	procedural_idle.apply_params({"enabled": true, "breathing": true, "blink": true, "saccade": true, "sway": true, "intensity": 1.0})
	set_first_person_mode(false)
	set_lookat_params({"mode": "camera", "target": [0.0, 1.4, 2.0]})
	reset_expressions(0.1)
	reset_bones_pose()
	_emit_state_changed()


# ---------------------------------------------------------------------------
# Webカメラトラッキング (別プロセス → VMC)
# ---------------------------------------------------------------------------

func start_tracking() -> Dictionary:
	if not tracking.is_installed():
		return tracking.start(osc_port)
	if not vmc_recv_enabled:
		apply_vmc_settings({"recv_enabled": true})
	if bridge == null or not bridge.is_servers_running():
		return {"ok": false, "error": I18n.t("OSC/VMC 受信サーバーが動いていません")}
	_clear_vmc_pose()
	var r: Dictionary = tracking.start(osc_port)
	state_changed.emit()
	return r


## トラッキング設定を変える。モード・カメラ等を変えたときは動作中なら再起動する。
func apply_tracking_settings(d: Dictionary) -> void:
	if tracking.apply_settings(d):
		stop_tracking()
		start_tracking()
	else:
		_sync_vrm_tracking_flags()
		state_changed.emit()


func _sync_vrm_tracking_flags() -> void:
	if current_vrm == null or tracking == null:
		return
	current_vrm.avoid_body_enabled = bool(tracking.settings.get("avoid_body", true))
	current_vrm.hand_spring_collide_enabled = bool(tracking.settings.get("hand_spring_collide", true))


func _step_vmc_interpolation(delta: float) -> void:
	if current_vrm == null or not vmc_recv_enabled or not _vmc_interp.has_active_state():
		return
	var track_running: bool = tracking != null and tracking.is_running()
	var smooth_on := true
	var resp := 0.5
	if track_running:
		smooth_on = float(tracking.settings.get("smooth", 0.85)) > 0.0
		resp = float(tracking.settings.get("responsiveness", 0.5))
	var st: Dictionary = _vmc_interp.step(delta, smooth_on, resp)
	if vmc_recv_apply_bones:
		var interp_bones: Dictionary = st.get("bones", {})
		for bname in interp_bones.keys():
			current_vrm.vmc_bone_overrides[bname] = interp_bones[bname]
	if vmc_recv_apply_root:
		if bool(st.get("has_hips", false)):
			current_vrm.vmc_hips_offset = st["hips_offset"]
			current_vrm.has_vmc_hips_offset = true
		else:
			current_vrm.has_vmc_hips_offset = false
		if bool(st.get("has_root_rot", false)):
			current_vrm.vmc_root_rot = st["root_rot"]
			current_vrm.has_vmc_root_rot = true
		else:
			current_vrm.has_vmc_root_rot = false
	else:
		current_vrm.has_vmc_hips_offset = false
		current_vrm.has_vmc_root_rot = false


func _reset_vrm_tracking_state() -> void:
	_last_vmc_blend_apply_msec = 0
	_vmc_interp.reset()
	if current_vrm == null:
		return
	current_vrm.vmc_bone_overrides.clear()
	current_vrm.vmc_touch = []
	current_vrm.vmc_touch_msec = -100000
	current_vrm.track_touch.reset()
	current_vrm.force_camera_gaze = false
	current_vrm.has_vmc_hips_offset = false
	current_vrm.vmc_root_rot = Quaternion.IDENTITY
	current_vrm.has_vmc_root_rot = false
	if current_vrm.arm_avoidance != null:
		current_vrm.arm_avoidance.reset()
	if current_vrm.spring_bone != null:
		current_vrm.spring_bone.extra_colliders.clear()


func _clear_vmc_pose() -> void:
	_reset_vrm_tracking_state()


func stop_tracking() -> void:
	tracking.stop()
	_reset_vrm_tracking_state()
	state_changed.emit()


## 動画に映る人の動きを取り出して、プリセットのフォルダに .vrma で保存する (終わったら再生する)
func start_video_motion(path: String) -> Dictionary:
	video_motion_path = ""
	return video_motion.start(path, presets_dir("animations"))


func _on_video_motion_finished(path: String, error: String) -> void:
	video_motion_path = path
	if path != "":
		var clip_name: String = path.get_file().get_basename()
		reload_animation_presets()
		play_animation_internal(clip_name, true)
		if settings_window != null:
			settings_window.open_pose_animation(clip_name)
		_notify_saved(path)
	elif error != "" and settings_window != null:
		settings_window.show_snackbar(I18n.t("動画から動きを取り込めません: ") + error)


## 動きの記録を始める。記録中なら止めて保存する
func toggle_motion_record() -> Dictionary:
	if motion_recorder.is_active():
		motion_recorder.stop()
		return {"ok": true}
	if current_vrm == null:
		return {"ok": false, "error": I18n.t("先に VRM モデルを読み込んでください")}
	motion_record_path = ""
	var s: Dictionary = tracking.settings
	motion_recorder.start(float(s.rec_delay), float(s.rec_length), func() -> String:
		return VrmaWriterScript.free_path(presets_dir("animations"), "motion_" + Time.get_datetime_string_from_system().replace("-", "").replace(":", "").replace("T", "_")))
	return {"ok": true}


func _on_motion_recorded(path: String, error: String) -> void:
	motion_record_path = path
	if path != "":
		if not _shutting_down:
			reload_animation_presets()
			_notify_saved(path)
	elif error != "" and settings_window != null:
		settings_window.show_snackbar(I18n.t("動きを保存できません: ") + error)


func _notify_saved(path: String) -> void:
	if settings_window != null:
		settings_window.show_snackbar(I18n.t("保存しました: ") + path.get_file())


# ---------------------------------------------------------------------------
# 操作不能の防止 (モデル未表示時の窓状態の解除・タスクトレイ)
# ---------------------------------------------------------------------------

## モデルが表示されていないのに透過・枠なし・クリックスルー・最前面だと、
## 画面に何も見えず操作もできなくなるので、通常のウィンドウへ戻す。
func _ensure_operable_window() -> void:
	if current_vrm != null:
		return
	var bm = bg_manager
	if bm.win_transparent or bm.win_borderless or bm.win_click_through or bm.win_always_on_top or bm.bg_mode == "transparent_window":
		bm.restore_normal_window()
		print("No VRM shown: window restored to normal (transparent/borderless/click-through off)")
		if settings_window != null and settings_window.has_method("show_snackbar"):
			settings_window.show_snackbar(I18n.t("モデルが表示されていないため、透過・枠なし・クリックスルー・最前面を解除しました。"), "", Callable(), 8.0)


var _tray: StatusIndicator = null
var _tray_menu: PopupMenu = null


## タスクトレイ (通知領域) のアイコン。クリックスルー中でもここから設定を開ける。
func _build_tray_icon() -> void:
	if DisplayServer.get_name() == "headless" or not DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		return
	_tray_menu = PopupMenu.new()
	_tray_menu.theme = UiThemeScript.get_theme()
	_tray_menu.id_pressed.connect(_on_tray_menu)
	add_child(_tray_menu)

	_tray = StatusIndicator.new()
	_tray.icon = _make_tray_texture()
	_tray.pressed.connect(func(button: int, _pos: Vector2i):
		if button == MOUSE_BUTTON_LEFT:
			open_settings_window()
	)
	add_child(_tray)
	_tray.menu = _tray.get_path_to(_tray_menu)  # ツリーに入れてから設定する
	_refresh_tray_texts()


func _refresh_tray_texts() -> void:
	if _tray_menu != null:
		_tray_menu.clear()
		_tray_menu.add_item(I18n.t("設定ウィンドウを開く  (Ctrl+Shift+S)"), 0)
		_tray_menu.add_item(I18n.t("クリックスルーを解除"), 1)
		_tray_menu.add_item(I18n.t("通常のウィンドウに戻す"), 2)
		_tray_menu.add_separator()
		_tray_menu.add_item(I18n.t("終了"), 9)
	if _tray != null:
		_tray.tooltip = I18n.t("うつしみらー — クリックで設定ウィンドウ / 右クリックでメニュー")


func _on_tray_menu(id: int) -> void:
	match id:
		0:
			open_settings_window()
		1:
			bg_manager.apply_window({"click_through": false})
		2:
			bg_manager.restore_normal_window()
			open_settings_window()
		9:
			get_tree().quit()


static func _make_tray_texture() -> ImageTexture:
	# アプリのアイコン (res://icon.png) を縮めて使う。読めないときは下の手描きの図にする
	var tex := load("res://icon.png") as Texture2D
	if tex != null:
		var icon_img := tex.get_image()
		if icon_img != null:
			icon_img = icon_img.duplicate()
			if icon_img.is_compressed():
				icon_img.decompress()
			icon_img.resize(32, 32, Image.INTERPOLATE_LANCZOS)
			return ImageTexture.create_from_image(icon_img)
	var n := 32
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var red := Color("#c8252e")
	for y in n:
		for x in n:
			var c := Color(0, 0, 0, 0)
			var cx := clampf(x + 0.5, 6.0, n - 6.0)
			var cy := clampf(y + 0.5, 6.0, n - 6.0)
			if Vector2(x + 0.5 - cx, y + 0.5 - cy).length() <= 6.0:
				c = Color("#15171c")
				# 中央に赤い人型 (頭と体)
				if Vector2(x + 0.5 - 16, y + 0.5 - 10).length() <= 4.2:
					c = red
				elif y >= 15 and y <= 26 and absf(x + 0.5 - 16) <= 3.0 + (y - 15) * 0.45:
					c = red
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------------------
# 通知 (メイン画面のトースト + 設定ウィンドウのスナックバー)
# ---------------------------------------------------------------------------

var _toast: PanelContainer = null
var _toast_lbl: Label = null
var _toast_btn: Button = null
var _toast_action: Callable
var _toast_timer: Timer = null


## 利用者に知らせる。設定ウィンドウが開いていればそちらのスナックバーにも出す。
## メイン画面のトーストは画面 (ウィンドウ) にだけ出て、撮影・録画・OBS 出力には写らない。
func notify(message: String, action_text: String = "", action: Callable = Callable(), seconds: float = 6.0) -> void:
	print("[notify] ", message)
	if settings_window != null and settings_window.visible and settings_window.has_method("show_snackbar"):
		settings_window.show_snackbar(message, action_text, action, seconds)
	_show_main_toast(message, action_text, action, seconds)


func _show_main_toast(message: String, action_text: String, action: Callable, seconds: float) -> void:
	if _toast_layer == null or DisplayServer.get_name() == "headless":
		return
	if _toast == null:
		var holder := MarginContainer.new()
		holder.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		holder.offset_top = -96
		holder.add_theme_constant_override("margin_left", 24)
		holder.add_theme_constant_override("margin_right", 24)
		holder.add_theme_constant_override("margin_bottom", 20)
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.theme = UiThemeScript.get_theme()
		_toast_layer.add_child(holder)
		var toast_res: Dictionary = preload("res://scripts/ui/ui_widgets.gd").make_toast_panel()
		_toast = toast_res["panel"]
		_toast.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_toast.size_flags_vertical = Control.SIZE_SHRINK_END
		holder.add_child(_toast)
		var hb: HBoxContainer = toast_res["hbox"]
		hb.add_theme_constant_override("separation", 12)
		_toast_lbl = Label.new()
		_toast_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		hb.add_child(_toast_lbl)
		_toast_btn = Button.new()
		_toast_btn.theme_type_variation = "AccentButton"
		_toast_btn.pressed.connect(func():
			_toast.visible = false
			if _toast_action.is_valid():
				_toast_action.call()
		)
		hb.add_child(_toast_btn)
		_toast_timer = Timer.new()
		_toast_timer.one_shot = true
		_toast_timer.timeout.connect(func(): _toast.visible = false)
		add_child(_toast_timer)
	_toast_lbl.text = message
	_toast_btn.text = action_text
	_toast_btn.visible = action_text != ""
	_toast_action = action
	_toast.visible = true
	_toast_timer.start(maxf(seconds, 1.0))


## スクリーンショットを撮り、保存先を知らせる (F11・右クリックメニュー・設定画面から共通)。
func take_screenshot() -> Dictionary:
	var r: Dictionary = await capture_manager.capture_screenshot({})
	if r.get("ok", false):
		var path := str(r.get("path", ""))
		last_screenshot_path = path
		notify(I18n.tf("📷 スクリーンショットを保存しました: %s", [path.get_file()]), I18n.t("フォルダを開く"),
			func(): OS.shell_show_in_file_manager(path), 6.0)
	else:
		notify(I18n.tf("スクリーンショットに失敗しました: %s", [str(r.get("error", ""))]), "", Callable(), 8.0)
	_emit_state_changed()
	return r


var last_screenshot_path: String = ""


func get_screenshots_dir() -> String:
	return capture_manager._resolve_output_path(capture_manager.screenshots_dir)


func get_capture_dir(sub: String) -> String:
	if capture_manager == null:
		return ""
	var raw: String = capture_manager.recordings_dir if sub == "recordings" else capture_manager.screenshots_dir
	return str(capture_manager._resolve_output_path(raw))


# ---------------------------------------------------------------------------
# 画面効果 (ポストエフェクト) とモデルの陰影
# ---------------------------------------------------------------------------

## {"style": "cinema", "strength": 0.8, "vignette": 0.3, "shade_shift": 0.1, ...}
func apply_effects(d: Dictionary) -> void:
	post_effects.apply_params(d)
	state_changed.emit()


## 見た目・効果ページの設定 (画面効果・露出・トーンマップ・Bloom・モデルの陰影) だけをファイルへ書き出す (互換のため shadow も読む)。
const EFFECTS_FILE_KIND := "utsushimirror-shader"
const EFFECTS_SHADOW_KEYS := ["shadows_enabled", "shadow_opacity", "shadow_softness", "shadow_blur", "shadow_quality",
	"shadow_bias", "shadow_normal_bias", "shadow_distance"]
const EFFECTS_ENV_KEYS := ["bloom_enabled", "bloom_intensity", "exposure", "tonemap"]


func effects_file_dict() -> Dictionary:
	var lt: Dictionary = lighting_rig.to_dict()
	var shadow := {}
	for k in EFFECTS_SHADOW_KEYS:
		if lt.has(k):
			shadow[k] = lt[k]
	var env := {}
	for k in EFFECTS_ENV_KEYS:
		if lt.has(k):
			env[k] = lt[k]
	return {"kind": EFFECTS_FILE_KIND, "version": 1, "effects": post_effects.to_dict(), "shadow": shadow, "env": env}


func export_effects(path: String) -> Dictionary:
	if path.get_extension() == "":
		path += ".umshader"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": error_string(FileAccess.get_open_error())}
	f.store_string(JSON.stringify(effects_file_dict(), "	"))
	f.close()
	return {"ok": true, "path": path}


## 見た目・効果の設定ファイル (.umshader) か、設定ファイル (.umset) の見た目・効果の部分だけを読み込む。
func import_effects(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": I18n.t("ファイルがありません")}
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "error": I18n.t("見た目・効果の設定ファイルではありません")}
	var kind := str(data.get("kind", ""))
	if kind == SETTINGS_FILE_KIND or (kind == "" and data.has("version") and data.has("camera")):
		# 設定ファイル (.umset) からは、見た目・効果の部分 (画面効果と露出・Bloom 等) だけを取り出す
		var lt = data.get("lighting", {})
		var lt_d: Dictionary = lt if typeof(lt) == TYPE_DICTIONARY else {}
		data = {"effects": data.get("effects"), "shadow": lt_d, "env": lt_d}
	elif kind != EFFECTS_FILE_KIND:
		return {"ok": false, "error": I18n.t("見た目・効果の設定ファイルではありません")}
	if typeof(data.get("effects")) == TYPE_DICTIONARY:
		post_effects.load_dict(data["effects"])
	var lt_patch := {}
	if typeof(data.get("shadow")) == TYPE_DICTIONARY:
		for k in EFFECTS_SHADOW_KEYS:
			if data["shadow"].has(k):
				lt_patch[k] = data["shadow"][k]
	if typeof(data.get("env")) == TYPE_DICTIONARY:
		for k in EFFECTS_ENV_KEYS:
			if data["env"].has(k):
				lt_patch[k] = data["env"][k]
	if not lt_patch.is_empty():
		lighting_rig.apply_params(lt_patch)
	state_changed.emit()
	return {"ok": true}
