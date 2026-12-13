extends RefCounted
## 動画に映る人 (実写) の動きを取り出して .vrma にする。
## 動画の処理は別プロセス (tracker/video_motion.py) が行い、進み具合をファイルで受け取る。
## 動画はこの PC の中だけで処理する。

const I18n := preload("res://scripts/core/i18n.gd")
const VrmaWriterScript := preload("res://scripts/vrm/vrma_writer.gd")

## 終わった (path = 保存した .vrma。失敗や中止なら "" で、error に理由)
signal finished(path: String, error: String)

var tracking = null          # TrackingManager (Python の場所と表情の調整値を使う)
var source := ""
var stage := ""              # "" | "starting" | "model" | "detect" | "solve"
var progress := 0.0
var error_text := ""
var info := {}

var _pid := -1
var _dir := ""
var _out_dir := ""
var _started_msec := 0
var _next_msec := 0


func is_busy() -> bool:
	return _pid > 0


func script_path() -> String:
	return tracking._tracker_dir().path_join("video_motion.py")


func start(video: String, out_dir: String) -> Dictionary:
	if is_busy():
		return {"ok": false, "error": I18n.t("ほかの動画を処理しています")}
	error_text = ""
	info = {}
	if not tracking.is_installed():
		return _fail(I18n.t("トラッキング用のシステムが入っていません。設定画面の「トラッキング」ページからインストールしてください。"))
	if not FileAccess.file_exists(script_path()):
		return _fail(I18n.t("トラッカーが見つかりません: ") + script_path())
	if not FileAccess.file_exists(video):
		return _fail(I18n.t("動画が見つかりません: ") + video)
	_dir = tracking._data_dir().path_join("video_motion_work")
	_clean()
	DirAccess.make_dir_recursive_absolute(_dir)
	tracking._write_settings_file()
	var s: Dictionary = tracking.settings
	var args := PackedStringArray([script_path(), "--video", video, "--out", _dir.path_join("motion.json"),
		"--status", _dir.path_join("status.json"), "--settings-file", tracking.settings_file(),
		"--pose-model", str(s.video_model), "--smooth", str(float(s.video_smooth)), "--legs", str(s.video_legs)])
	if bool(s.video_mirror):
		args.append("--mirror")
	if not bool(s.video_move):
		args.append("--no-move")
	_pid = OS.create_process(tracking.find_python(), args, false)
	if _pid <= 0:
		return _fail(I18n.tf("Python を起動できません (%s)", [tracking.find_python()]))
	source = video
	_out_dir = out_dir
	stage = "starting"
	progress = 0.0
	_started_msec = Time.get_ticks_msec()
	return {"ok": true}


func _fail(msg: String) -> Dictionary:
	error_text = msg
	return {"ok": false, "error": msg}


func cancel() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
	_pid = -1
	stage = ""
	progress = 0.0
	_clean()


## 残りのおよその秒数 (まだ分からなければ -1)
func remaining_sec() -> float:
	if progress < 0.03 or stage != "detect":
		return -1.0
	return (Time.get_ticks_msec() - _started_msec) / 1000.0 * (1.0 - progress) / progress


## 毎フレーム呼ぶ
func poll() -> void:
	if _pid <= 0:
		return
	var now := Time.get_ticks_msec()
	var running := OS.is_process_running(_pid)
	if running and now < _next_msec:
		return
	_next_msec = now + 200
	var st = null
	if FileAccess.file_exists(_dir.path_join("status.json")):
		st = JSON.parse_string(FileAccess.get_file_as_string(_dir.path_join("status.json")))
	if typeof(st) == TYPE_DICTIONARY:
		stage = str(st.get("stage", stage))
		progress = float(st.get("progress", progress))
	if running:
		return
	_pid = -1
	var last := stage
	stage = ""
	var path := ""
	error_text = ""
	if last == "done":
		info = st.get("info", {})
		var res := _convert(_dir.path_join("motion.json"), _out_dir, source.get_file().get_basename())
		path = res[0]
		error_text = res[1]
	elif last == "error":
		error_text = I18n.t(str(st.get("error", "")))
	else:
		error_text = I18n.t("動画の処理が途中で終わりました")
	_clean()
	finished.emit(path, error_text)


func _clean() -> void:
	if _dir == "":
		return
	for f in ["motion.json", "motion.json.tmp", "status.json", "status.json.tmp"]:
		if FileAccess.file_exists(_dir.path_join(f)):
			DirAccess.remove_absolute(_dir.path_join(f))


static func _floats(v) -> PackedFloat32Array:
	return Marshalls.base64_to_raw(str(v)).to_float32_array()


## video_motion.py の結果 → .vrma。戻り値: [保存したパス, 失敗の理由]
static func _convert(json_path: String, out_dir: String, base: String) -> Array:
	var d = JSON.parse_string(FileAccess.get_file_as_string(json_path))
	if typeof(d) != TYPE_DICTIONARY or not d.has("times"):
		return ["", I18n.t("動画の処理の結果を読めません")]
	var data := {"times": _floats(d["times"]), "hips": _floats(d.get("hips", "")), "bones": {}, "expressions": {}}
	for k in d.get("bones", {}):
		data["bones"][k] = _floats(d["bones"][k])
	for k in d.get("expressions", {}):
		data["expressions"][k] = _floats(d["expressions"][k])
	if d.has("gaze"):
		data["gaze"] = _floats(d["gaze"])
	var path: String = VrmaWriterScript.free_path(out_dir, base)
	var err := VrmaWriterScript.write(path, data)
	return [path, ""] if err == "" else ["", err]
