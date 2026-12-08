extends RefCounted
## 背景動画を Godot が再生できる形 (Ogg Theora の .ogv) にする。
## - mp4 などは FFmpeg で .ogv に変える (音は捨てる。幅は 1920 までに縮める)。
## - 「行って戻る」用には、前向きのあとに逆向きを続けた 1 本の .ogv を作り、それをループ再生する。
##   FFmpeg の reverse は動画を全部メモリに抱えるので、2 秒ずつに区切ってから区切りごとに逆にし、逆の順でつなぐ。
## 変換は別のプロセスで順に流し、poll() で進める (画面は止めない)。できたものはキャッシュに置いて使い回す。

signal finished(ok: bool, src: String, end_mode: String, out_path: String, error: String)

const ConfigManagerScript := preload("res://scripts/core/config_manager.gd")
const I18n := preload("res://scripts/core/i18n.gd")
const SEGMENT_SEC := 2
const SCALE_VF := "scale=w='min(1920,iw)':h=-2"

var busy_src := ""
var busy_mode := ""
var error_text := ""

var _ffmpeg := ""
var _steps: Array = []  # Callable の並び。呼ぶと ffmpeg の引数 (PackedStringArray) か、空 (何もしない) を返す
var _step_i := 0
var _pid := -1
var _work := ""
var _final := ""
var _tmp := ""


static func cache_dir() -> String:
	var base := ProjectSettings.globalize_path(ConfigManagerScript.resolve_path()).get_base_dir()
	return base.path_join("bg_video_cache")


static func _key(src: String) -> String:
	var size := 0
	var f := FileAccess.open(src, FileAccess.READ)
	if f != null:
		size = f.get_length()
		f.close()
	return ("%s|%d|%d" % [src, size, int(FileAccess.get_modified_time(src))]).md5_text().substr(0, 16)


static func is_native(src: String) -> bool:
	return src.get_extension().to_lower() == "ogv"


## 再生に使う .ogv。まだ無ければ "" (変換が要る)
static func ready_path(src: String, end_mode: String) -> String:
	if src == "" or not FileAccess.file_exists(src):
		return ""
	if end_mode == "pingpong":
		var pp := cache_dir().path_join(_key(src) + "_pingpong.ogv")
		return pp if FileAccess.file_exists(pp) else ""
	if is_native(src):
		return src
	var fwd := cache_dir().path_join(_key(src) + "_forward.ogv")
	return fwd if FileAccess.file_exists(fwd) else ""


func is_busy() -> bool:
	return _pid > 0 or not _steps.is_empty()


## 変換を始める。すでに同じものを作っていれば何もしない
func start(src: String, end_mode: String, ffmpeg_path: String) -> bool:
	if busy_src == src and busy_mode == end_mode and is_busy():
		return true
	cancel()
	error_text = ""
	if ffmpeg_path == "":
		error_text = I18n.t("FFmpeg が見つからないので変換できません (「配信・録画」タブで入れられます)")
		return false
	_ffmpeg = ffmpeg_path
	busy_src = src
	busy_mode = end_mode
	var dir := cache_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var key := _key(src)
	if end_mode == "pingpong":
		_final = dir.path_join(key + "_pingpong.ogv")
		_work = dir.path_join(key + "_work")
		_remove_dir(_work)
		DirAccess.make_dir_recursive_absolute(_work)
		_tmp = _work.path_join("out.ogv")
		_steps = [
			func() -> PackedStringArray:
				return PackedStringArray(["-hide_banner", "-loglevel", "error", "-y", "-i", src, "-an", "-sn", "-dn",
					"-vf", SCALE_VF, "-c:v", "libtheora", "-q:v", "7",
					"-force_key_frames", "expr:gte(t,n_forced*%d)" % SEGMENT_SEC,
					"-f", "segment", "-segment_time", str(SEGMENT_SEC), "-reset_timestamps", "1",
					_work.path_join("seg_%04d.ogv")]),
		]
		_steps.append(_add_reverse_steps)
	else:
		_final = dir.path_join(key + "_forward.ogv")
		_work = ""
		_tmp = dir.path_join(key + "_forward.tmp.ogv")
		_steps = [
			func() -> PackedStringArray:
				return PackedStringArray(["-hide_banner", "-loglevel", "error", "-y", "-i", src, "-an", "-sn", "-dn",
					"-vf", SCALE_VF, "-c:v", "libtheora", "-q:v", "7", "-f", "ogg", _tmp]),
		]
	_step_i = 0
	return _run_next()


func cancel() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
	_pid = -1
	_steps.clear()
	_step_i = 0
	if _work != "":
		_remove_dir(_work)
	_work = ""
	busy_src = ""
	busy_mode = ""


## 毎フレーム呼ぶ
func poll() -> void:
	if _pid <= 0:
		return
	if OS.is_process_running(_pid):
		return
	var code := OS.get_process_exit_code(_pid)
	_pid = -1
	if code != 0:
		_fail(I18n.tf("動画を変換できませんでした (FFmpeg の終了コード %d)", [code]))
		return
	_run_next()


## 区切りができたあとに、逆向きにする手順とつなぐ手順を足す
func _add_reverse_steps() -> PackedStringArray:
	var segs: Array[String] = []
	for f in DirAccess.get_files_at(_work):
		if f.begins_with("seg_") and f.ends_with(".ogv"):
			segs.append(f)
	segs.sort()
	if segs.is_empty():
		return PackedStringArray()
	var lines := PackedStringArray()
	for s in segs:
		lines.append("file '%s'" % s)
	for i in range(segs.size() - 1, -1, -1):
		var s: String = segs[i]
		var r := "rev_" + s.substr(4)
		lines.append("file '%s'" % r)
		var inp := _work.path_join(s)
		var outp := _work.path_join(r)
		_steps.append(func() -> PackedStringArray:
			return PackedStringArray(["-hide_banner", "-loglevel", "error", "-y", "-i", inp, "-an",
				"-vf", "reverse", "-c:v", "libtheora", "-q:v", "7", outp]))
	var list_path := _work.path_join("list.txt")
	var lf := FileAccess.open(list_path, FileAccess.WRITE)
	if lf != null:
		lf.store_string("\n".join(lines) + "\n")
		lf.close()
	_steps.append(func() -> PackedStringArray:
		return PackedStringArray(["-hide_banner", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0",
			"-i", list_path, "-c", "copy", _tmp]))
	return PackedStringArray()


func _run_next() -> bool:
	while _step_i < _steps.size():
		var step: Callable = _steps[_step_i]
		_step_i += 1
		var args: PackedStringArray = step.call()
		if args.is_empty():
			continue
		_pid = OS.create_process(_ffmpeg, args, false)
		if _pid <= 0:
			_pid = -1
			_fail(I18n.t("FFmpeg を起動できませんでした"))
			return false
		return true
	_finish()
	return true


func _finish() -> void:
	var src := busy_src
	var mode := busy_mode
	_steps.clear()
	if not FileAccess.file_exists(_tmp):
		_fail(I18n.t("動画を変換できませんでした"))
		return
	if FileAccess.file_exists(_final):
		DirAccess.remove_absolute(_final)
	DirAccess.rename_absolute(_tmp, _final)
	if _work != "":
		_remove_dir(_work)
	_work = ""
	_prune(_final.get_file())
	busy_src = ""
	busy_mode = ""
	finished.emit(true, src, mode, _final, "")


func _fail(msg: String) -> void:
	var src := busy_src
	var mode := busy_mode
	error_text = msg
	cancel()
	if _tmp != "" and FileAccess.file_exists(_tmp):
		DirAccess.remove_absolute(_tmp)
	finished.emit(false, src, mode, "", msg)


## キャッシュには今の動画の分 (前向きと行って戻るの 2 つ) だけを残す
func _prune(keep_file: String) -> void:
	var dir := cache_dir()
	var key := keep_file.substr(0, 16)
	for f in DirAccess.get_files_at(dir):
		if not f.begins_with(key):
			DirAccess.remove_absolute(dir.path_join(f))


static func _remove_dir(path: String) -> void:
	if path == "" or not DirAccess.dir_exists_absolute(path):
		return
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
