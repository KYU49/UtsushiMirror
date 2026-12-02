extends Node
## 新しい版が出ていないかを、起動したときに 1 回だけ GitHub のリリースに問い合わせる。
## 知らせるだけで、入れ替えはしない。送るのは最新のリリースを読む要求だけで、利用者の情報は送らない。
## つながらないとき・読めないときは何もしない。

signal update_found(latest: String, url: String)

const LATEST_API := "https://api.github.com/repos/KYU49/UtsushiMirror/releases/latest"
const RELEASES_URL := "https://github.com/KYU49/UtsushiMirror/releases/latest"

## 起動時に確かめるか (設定に保存する)
var check_on_start := true
var current_version := ""
var latest_version := ""
var latest_url := ""
var _http: HTTPRequest = null
var _checked := false


func setup(bridge) -> void:
	if bridge != null and bridge.has_method("app_version"):
		current_version = str(bridge.app_version())


func to_dict() -> Dictionary:
	return {"check_on_start": check_on_start}


func apply_params(d: Dictionary) -> void:
	check_on_start = bool(d.get("check_on_start", check_on_start))


func has_update() -> bool:
	return latest_version != "" and is_newer(latest_version, current_version)


## 起動時の確認。設定で切っているとき・画面のない試験のとき・もう確かめたときは何もしない
func check_on_startup() -> void:
	if not check_on_start or _checked or current_version == "":
		return
	if DisplayServer.get_name() == "headless" or OS.get_environment("VRMVIEWER_NO_UPDATE_CHECK") == "1":
		return
	check_now()


func check_now() -> void:
	if _http != null:
		return
	_checked = true
	_http = HTTPRequest.new()
	_http.timeout = 10.0
	add_child(_http)
	_http.request_completed.connect(_on_completed)
	var headers := PackedStringArray([
		"Accept: application/vnd.github+json",
		"User-Agent: UtsushiMirror/%s" % current_version,
	])
	if _http.request(LATEST_API, headers) != OK:
		_finish()


func _on_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_finish()
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return
	var tag := str(data.get("tag_name", ""))
	if tag == "" or bool(data.get("draft", false)) or bool(data.get("prerelease", false)):
		return
	latest_version = tag.trim_prefix("v")
	var url := str(data.get("html_url", ""))
	latest_url = url if url.begins_with("https://github.com/KYU49/UtsushiMirror/") else RELEASES_URL
	if has_update():
		update_found.emit(latest_version, latest_url)


func _finish() -> void:
	if _http != null:
		_http.queue_free()
		_http = null


## a が b より新しい版か ("0.6.10" > "0.6.9")。数でない所は 0 とみなす
static func is_newer(a: String, b: String) -> bool:
	var pa := a.trim_prefix("v").split(".")
	var pb := b.trim_prefix("v").split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := int(pa[i]) if i < pa.size() and pa[i].is_valid_int() else 0
		var y := int(pb[i]) if i < pb.size() and pb[i].is_valid_int() else 0
		if x != y:
			return x > y
	return false
