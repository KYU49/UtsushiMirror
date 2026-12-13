extends RefCounted
## 画面のモデルの動き (トラッキングなど) を、始めてから止めるまで記録して .vrma にする。
## 記録するのは、体への埋まりを避けたあとの、見えているとおりの姿勢・腰の移動・表情・視線。

const VrmaWriterScript := preload("res://scripts/vrm/vrma_writer.gd")
const MAX_FPS := 60.0
const MAX_SEC := 1800.0
const EYES := ["leftEye", "rightEye"]

## 終わった (path = 保存したファイル。失敗なら "" で、error に理由)
signal finished(path: String, error: String)

var state := ""          # "" | "waiting" | "recording"
var elapsed := 0.0       # 記録した秒数
var wait_left := 0.0
var length := 0.0        # この秒数で自動で止める (0 = 止めるまで)

var _path_fn: Callable   # 保存先を返す関数
var _rt = null
var _last := -1.0
var _times := PackedFloat32Array()
var _bones := {}
var _hips := PackedFloat32Array()
var _exprs := {}
var _gaze := PackedFloat32Array()
var _gaze_seen := false
var _prev_q := {}


func is_active() -> bool:
	return state != ""


func start(delay_sec: float, length_sec: float, path_fn: Callable) -> void:
	_path_fn = path_fn
	wait_left = maxf(0.0, delay_sec)
	length = maxf(0.0, length_sec)
	elapsed = 0.0
	_last = -1.0
	_rt = null
	_times.clear()
	_bones.clear()
	_hips.clear()
	_exprs.clear()
	_gaze.clear()
	_gaze_seen = false
	_prev_q.clear()
	state = "waiting" if wait_left > 0.0 else "recording"


## 毎フレーム呼ぶ。rt は今のモデル (VrmRuntime)
func process(dt: float, rt) -> void:
	if state == "waiting":
		wait_left -= dt
		if wait_left <= 0.0:
			wait_left = 0.0
			state = "recording"
		return
	if state != "recording":
		return
	if _rt != null and rt != _rt:  # モデルが変わったら、そこまでを保存する
		stop()
		return
	if rt == null or rt.humanoid == null:
		return
	_rt = rt
	if _times.size() > 0:
		elapsed += dt
	if _last < 0.0 or elapsed - _last >= 1.0 / MAX_FPS - 0.002:
		_last = elapsed
		_sample(rt)
	if (length > 0.0 and elapsed >= length) or elapsed >= MAX_SEC:
		stop()


func _sample(rt) -> void:
	var n := _times.size()
	_times.append(elapsed)
	var composed: Dictionary = rt.last_composed_bones
	for b in composed:
		if b in EYES:
			continue
		if not _bones.has(b):
			_bones[b] = _identities(n)  # 途中から動いた骨: それまでは基本の姿勢
	for b in _bones:
		var q: Quaternion = composed.get(b, Quaternion.IDENTITY)
		if (_prev_q.get(b, Quaternion.IDENTITY) as Quaternion).dot(q) < 0.0:
			q = -q  # 隣のフレームと符号をそろえる
		_prev_q[b] = q
		_bones[b].append_array([q.x, q.y, q.z, q.w])  # 変数に受けると配列の写しができて遅くなる
	var h: Vector3 = rt.last_hips_delta / maxf(rt.humanoid.hips_rest_height, 0.05)
	_hips.append_array([h.x, h.y, h.z])
	if rt.expressions != null:
		var cur: Dictionary = rt.expressions.current_weights
		for e in cur:
			if str(e).begins_with("look"):
				continue
			var w := float(cur[e])
			if not _exprs.has(e):
				if w <= 0.001:
					continue
				var z := PackedFloat32Array()
				z.resize(n)
				_exprs[e] = z
			_exprs[e].append(w)
	var gq := Quaternion.IDENTITY
	if composed.has("leftEye") or composed.has("rightEye"):
		_gaze_seen = true
		var l: Quaternion = composed.get("leftEye", composed.get("rightEye"))
		var r: Quaternion = composed.get("rightEye", composed.get("leftEye"))
		gq = l.slerp(r, 0.5).normalized()
		if gq.w < 0.0:
			gq = -gq
	_gaze.append_array([gq.x, gq.y, gq.z, gq.w])


static func _identities(n: int) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(n * 4)
	for i in n:
		a[i * 4 + 3] = 1.0
	return a


## 記録を終えて保存する。待ち時間のあいだに止めたときは、何も保存しない
func stop() -> void:
	if state == "":
		return
	var was := state
	state = ""
	var rt = _rt
	_rt = null
	if was == "waiting" or _times.size() < 2:
		finished.emit("", "")
		return
	var data := {"times": _times, "bones": _bones, "hips": _hips, "expressions": _exprs}
	if _gaze_seen:
		data["gaze"] = _gaze
	if is_instance_valid(rt) and rt.humanoid != null:
		data["rest"] = rest_positions(rt.humanoid)
	var path: String = _path_fn.call()
	var err := VrmaWriterScript.write(path, data)
	finished.emit(path if err == "" else "", err)


## モデルの T ポーズでの骨の位置 (モデルの空間)
static func rest_positions(humanoid) -> Dictionary:
	var out := {}
	var skel: Skeleton3D = humanoid.skeleton
	if skel == null:
		return out
	var xf: Transform3D = humanoid._transform_relative_to_root(skel, humanoid.model_root)
	for b in humanoid.get_bone_names():
		if not b in EYES:
			out[b] = xf * skel.get_bone_global_rest(humanoid.get_bone_idx(b)).origin
	return out
