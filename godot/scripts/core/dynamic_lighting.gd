class_name DynamicLighting
extends Node3D

## 動くライティング。YAML で書いた「ライトの並びと動き」を読み、毎フレーム光を動かす。
##   組み込み: res://presets/lighting/*.yaml
##   自分で足すもの: <プリセットのフォルダ>/lighting/*.yaml (同じ名前なら自分のものが優先)
## 位置はモデルを基準にする (x: 画面の右, y: 上, z: カメラ側。単位はメートル。足もとが y=0)。
## モデルを動かす・回すと、ライトも一緒についてくる。
## 書き方は README の「動くライティング」を参照。

signal changed

const BUILTIN_DIR := "res://presets/lighting"
const I18n := preload("res://scripts/core/i18n.gd")

## 「複製して編集」で写した YAML の頭に付ける、書き方の早見表 (# の行は読み飛ばされる)
const GUIDE := """# ===== 動くライティングの書き方 (早見表) ==========================================
# 保存すると、すぐに反映されます。書き間違いは、設定の「動くライティング」の欄に何行目かが出ます。
# # から後ろはメモ (読み飛ばされます)。字下げは半角スペース 2 つずつ。色は "#rrggbb" のように "" で囲む。
#
# 全体
#   name: 一覧に出る名前        description: 説明         order: 一覧の並び順 (小さいほど上)
#   bpm: 拍で動くもののテンポ (beats を使う動きの速さ。設定の「テンポ」でも変えられます)
#   base:     流している間のキー・フィル・リムなど (「ライト詳細」と同じ名前。例 key_energy: 0.3)
#   ambient:  環境光  color / energy / animate (color と energy を動かせる)
#
# lights: の下に、ライトを「- name: ...」で 1 つずつ並べる
#   type:     spot (スポット) / omni (電球のように四方へ) / directional (太陽。位置は向きだけに効く)
#   color:    色               energy: 狙った所での明るさ (1 でいつものキーライトくらい)
#   position: [x, y, z]  ライトの位置 (メートル)。x: 画面の右 / y: 上 / z: カメラの側。足もとが y=0
#   target:   [x, y, z]  狙う所。顔はだいたい [0, 1.3, 0]。モデルが動くと、ライトごとついていく
#   angle:    スポットの広がり (度)     softness: スポットの縁のぼかし (大きいほど柔らかい)
#   range:    光の届く距離 (m)          falloff: 離れたときの暗くなり方 (1 が普通)
#   shadow:   true で影を落とす (重くなるので 1〜2 個まで)
#   count:    同じライトを何個も出す    spread: [x, y, z] 狙う所を散らす幅    stagger: 動きのずらし方
#
# animate: の下に、動かしたいもの (energy / color / position / target / angle) と動き方を書く
#   例  energy:   {mode: pulse, beats: 1, min: 0.2, max: 1.5}
#   例  position: {mode: circle, seconds: 12, center: [0, 2, 0], radius: 2}   ← ライトがモデルの周りを回る
#   1 周の長さ: beats (拍) か seconds (秒)。phase: 0〜1 で始まりをずらす
#   mode:
#     sine    波のように min と max を行き来          pulse   拍の頭で光って消える (decay で消える速さ)
#     strobe  点滅 (duty は光っている割合)            flicker 炎のゆらぎ (rate で速さ、dropout で時々消える)
#     keys    values / colors を順になめらかに         cycle   values / colors を順に切り替え
#     rainbow 虹色に回る (color だけ)                   sweep   from と to の間を行き来
#     pass    from から to へ一方向に動いてくり返す (通り過ぎる光)
#     circle  center の周りを radius で回る (axis: y で水平に回る / z / x、reverse: true で逆回り)
#     wander  center の周りをふらふら (amount で揺れ幅)
# ===================================================================================

"""

var lighting_rig = null
var world_env: WorldEnvironment = null
var model_root: Node3D = null
var output_env_getter: Callable = Callable()  # 出力 (撮影・OBS) 側の Environment を返す
var user_dir := ""

var preset_id := ""          # いま流しているプリセット ("" なら止まっている)
var definition: Dictionary = {}  # 読んだ中身
var intensity := 1.0         # 全体の明るさの倍率
var speed := 1.0             # 動きの速さの倍率
var bpm := 0.0               # テンポ (0 ならプリセットの値)
var restore: Dictionary = {} # 始める前のライト設定 (止めたら戻す)
var last_error := ""

var _time := 0.0
var _lights: Array = []      # [{node, def, base}]
var _ambient: Dictionary = {}
var _src_path := ""
var _src_mtime := 0
var _mtime_check := 0.0


func setup(p_rig, p_env: WorldEnvironment, p_model_root: Node3D, p_user_dir: String, p_output_env: Callable) -> void:
	lighting_rig = p_rig
	world_env = p_env
	model_root = p_model_root
	user_dir = p_user_dir
	output_env_getter = p_output_env


func is_active() -> bool:
	return preset_id != ""


# ------------------------------------------------------------ プリセット一覧

## [{id, name, description, builtin, path}]
func list_presets() -> Array:
	var by_id: Dictionary = {}
	for pair in [[BUILTIN_DIR, true], [user_dir, false]]:
		var dir_path: String = pair[0]
		if dir_path == "" or not DirAccess.dir_exists_absolute(dir_path):
			continue
		for f in DirAccess.get_files_at(dir_path):
			var ext := f.get_extension().to_lower()
			if ext != "yaml" and ext != "yml":
				continue
			var path := dir_path.path_join(f)
			var id := f.get_basename()
			var info := {"id": id, "name": id, "description": "", "builtin": pair[1], "path": path}
			var parsed = parse_yaml(FileAccess.get_file_as_string(path))
			if typeof(parsed) == TYPE_DICTIONARY:
				info["name"] = I18n.t(str(parsed.get("name", id)))
				info["description"] = I18n.t(str(parsed.get("description", "")))
				info["order"] = int(parsed.get("order", 100))
			else:
				info["description"] = I18n.t("読み込めません: ") + str(parsed)
			by_id[id] = info
	var out: Array = by_id.values()
	out.sort_custom(func(a, b):
		if a.builtin != b.builtin:
			return a.builtin
		if int(a.get("order", 100)) != int(b.get("order", 100)):
			return int(a.get("order", 100)) < int(b.get("order", 100))
		return str(a.id) < str(b.id))
	return out


func _find_path(id: String) -> String:
	for dir_path in [user_dir, BUILTIN_DIR]:
		if dir_path == "":
			continue
		for ext in ["yaml", "yml"]:
			var p: String = dir_path.path_join(id + "." + ext)
			if FileAccess.file_exists(p):
				return p
	return ""


# ------------------------------------------------------------ 始める・止める

## params: preset (id。"" で止める) / definition (YAML の文字列か辞書。preset の代わり) / intensity / speed / bpm
func apply_params(params: Dictionary) -> Dictionary:
	if params.has("intensity") and params["intensity"] != null:
		intensity = clampf(float(params["intensity"]), 0.0, 3.0)
	if params.has("speed") and params["speed"] != null:
		speed = clampf(float(params["speed"]), 0.0, 4.0)
	if params.has("bpm") and params["bpm"] != null:
		bpm = clampf(float(params["bpm"]), 0.0, 300.0)
	if params.has("definition") and params["definition"] != null:
		var d = params["definition"]
		if typeof(d) == TYPE_STRING:
			d = parse_yaml(str(d))
		if typeof(d) != TYPE_DICTIONARY:
			last_error = I18n.t("definition を読めません: ") + str(d)
			return {"ok": false, "error": last_error}
		_start("custom", d, "", bool(params.get("keep_bpm", false)))
	elif params.has("preset") and params["preset"] != null:
		var id := str(params["preset"])
		if id == "" or id == "none":
			stop()
		elif id != preset_id or bool(params.get("reload", false)):
			var path := _find_path(id)
			if path == "":
				last_error = I18n.t("プリセットがありません: ") + id
				return {"ok": false, "error": last_error}
			var r := _load_file(path)
			if not r.ok:
				return r
			_start(id, r.def, path, params.has("bpm"))
	changed.emit()
	return {"ok": true, "state": to_dict()}


func _load_file(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	var d = parse_yaml(text)
	if typeof(d) != TYPE_DICTIONARY:
		last_error = I18n.tf("%s を読めません: %s", [path.get_file(), str(d)])
		return {"ok": false, "error": last_error}
	return {"ok": true, "def": d}


func _start(id: String, def: Dictionary, path: String, keep_bpm: bool) -> void:
	if not is_active():
		restore = lighting_rig.to_dict() if lighting_rig != null else {}
	elif lighting_rig != null and not restore.is_empty():
		lighting_rig.apply_params(_restorable(restore))
	_clear_lights()
	preset_id = id
	definition = def
	last_error = ""
	_src_path = path
	_src_mtime = FileAccess.get_modified_time(path) if path != "" else 0
	if not keep_bpm:
		bpm = float(def.get("bpm", 120.0))
	var base = def.get("base", {})
	if typeof(base) == TYPE_DICTIONARY and lighting_rig != null and not base.is_empty():
		lighting_rig.apply_params(base)
	var amb = def.get("ambient", {})
	_ambient = amb if typeof(amb) == TYPE_DICTIONARY else {}
	var list = def.get("lights", [])
	if typeof(list) == TYPE_ARRAY:
		for item in list:
			if typeof(item) == TYPE_DICTIONARY:
				_add_light(item)
	_update(0.0)


func stop() -> void:
	if not is_active():
		return
	_clear_lights()
	preset_id = ""
	definition = {}
	_ambient = {}
	_src_path = ""
	if lighting_rig != null and not restore.is_empty():
		lighting_rig.apply_params(_restorable(restore))
	elif lighting_rig != null:
		lighting_rig.apply_params({})
	restore = {}


## 元のライトへは戻さずに止める (設定ファイルを読み込んで、ライトが置き換わったとき)
func forget() -> void:
	_clear_lights()
	preset_id = ""
	definition = {}
	_ambient = {}
	_src_path = ""
	restore = {}
	changed.emit()


## 戻すときは、ライトの向き・色・環境光などだけを戻す (風や矢印の表示はそのまま)
func _restorable(d: Dictionary) -> Dictionary:
	var out := d.duplicate()
	out.erase("wind")
	out.erase("show_gizmo")
	out.erase("preset")
	return out


func duplicate_preset_to_user_dir(source_id: String = "") -> Dictionary:
	var id := source_id
	if id == "":
		id = preset_id
	if id == "" or id == "custom":
		id = "band"
	var src := _find_path(id)
	if src == "":
		return {"ok": false, "error": I18n.t("元となるプリセットが見つかりません: ") + id}
	if user_dir == "":
		return {"ok": false, "error": I18n.t("保存先フォルダが設定されていません")}
	DirAccess.make_dir_recursive_absolute(user_dir)
	var base := id + "_my"
	var n := 1
	while FileAccess.file_exists(user_dir.path_join(base + ".yaml")):
		n += 1
		base = "%s_my%d" % [id, n]
	var text := FileAccess.get_file_as_string(src)
	var parsed = parse_yaml(text)
	var old_name := str(parsed.get("name", id)) if typeof(parsed) == TYPE_DICTIONARY else id
	var lines := text.split("\n")
	for i in range(lines.size()):
		if lines[i].begins_with("name:"):
			lines[i] = "name: " + old_name + " (" + base + ")"
			break
	text = "\n".join(lines)
	if not text.contains("動くライティングの書き方"):
		text = GUIDE + text
	var dst_path := user_dir.path_join(base + ".yaml")
	var f := FileAccess.open(dst_path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": I18n.t("書き込めません: ") + user_dir}
	f.store_string(text)
	f.close()
	return {"ok": true, "id": base, "path": dst_path}


func reload() -> Dictionary:
	if not is_active() or _src_path == "":
		return {"ok": true, "state": to_dict()}
	return apply_params({"preset": preset_id, "reload": true, "bpm": bpm})


func to_dict() -> Dictionary:
	var d := {
		"preset": preset_id,
		"intensity": intensity,
		"speed": speed,
		"bpm": bpm,
		"error": last_error,
	}
	if preset_id != "":
		d["name"] = I18n.t(str(definition.get("name", preset_id)))
		d["description"] = I18n.t(str(definition.get("description", "")))
	return d


## 設定ファイルへ書く分 (始める前の設定も持っておき、次に起動して止めたときに戻せるようにする)
func to_config() -> Dictionary:
	var d := {"preset": preset_id, "intensity": intensity, "speed": speed, "bpm": bpm}
	if preset_id != "":
		d["restore"] = restore.duplicate()
		if preset_id == "custom":
			d["definition"] = definition.duplicate(true)
	return d


## 設定ファイルを読んだとき: いまの動きは (元へ戻さずに) 捨ててから、ファイルの中身で始め直す
func apply_config(cfg: Dictionary) -> void:
	forget()
	var id := str(cfg.get("preset", ""))
	var p := {"intensity": cfg.get("intensity", 1.0), "speed": cfg.get("speed", 1.0)}
	if id == "custom" and typeof(cfg.get("definition", null)) == TYPE_DICTIONARY:
		p["definition"] = cfg["definition"]
	else:
		p["preset"] = id
	if id != "":
		p["bpm"] = cfg.get("bpm", 0.0)
		p["keep_bpm"] = true
	var r := apply_params(p)
	if r.get("ok", false) and is_active() and typeof(cfg.get("restore", null)) == TYPE_DICTIONARY and not cfg["restore"].is_empty():
		restore = cfg["restore"].duplicate()


# ------------------------------------------------------------ ライトを作る

## count を 2 以上にすると、同じライトを何個も作って散らす (木漏れ日・ミラーボールの粒など)。
##   spread: [x, y, z] の範囲で、狙う所 (target) を 1 個ずつずらす
##   動きのずれ (phase) も 1 個ずつ変える (stagger: 1 周を何個に分けるか。既定は count)
func _add_light(d: Dictionary) -> void:
	var count := clampi(int(d.get("count", 1)), 1, 64)
	var spread := _to_vec3(d.get("spread", [0.0, 0.0, 0.0]))
	var stagger := maxf(float(d.get("stagger", count)), 1.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(str(d.get("name", "light"))) + _lights.size()
	for i in count:
		var off := Vector3.ZERO
		if count > 1:
			off = Vector3(rng.randf_range(-1.0, 1.0) * spread.x, rng.randf_range(-1.0, 1.0) * spread.y, rng.randf_range(-1.0, 1.0) * spread.z)
		_add_one_light(d, off, float(i) / stagger + (rng.randf() * 0.15 if count > 1 else 0.0))


func _add_one_light(d: Dictionary, target_offset: Vector3, phase_add: float) -> void:
	var type := str(d.get("type", "spot")).to_lower()
	var light: Light3D
	match type:
		"omni", "point":
			var o := OmniLight3D.new()
			o.omni_range = float(d.get("range", 4.0))
			o.omni_attenuation = float(d.get("falloff", 1.0))
			light = o
		"directional", "sun":
			light = DirectionalLight3D.new()
		_:
			var s := SpotLight3D.new()
			s.spot_range = float(d.get("range", 8.0))
			s.spot_angle = clampf(float(d.get("angle", 25.0)), 0.3, 89.0)
			s.spot_angle_attenuation = float(d.get("softness", 1.0))
			s.spot_attenuation = float(d.get("falloff", 1.0))
			light = s
			type = "spot"
	light.shadow_enabled = bool(d.get("shadow", false))
	light.light_specular = float(d.get("specular", 0.3))
	add_child(light)
	var base := {
		"type": type,
		"color": _to_color(d.get("color", "#ffffff")),
		"energy": float(d.get("energy", 1.0)),
		"position": _to_vec3(d.get("position", [0.0, 2.5, 2.0])),
		"target": _to_vec3(d.get("target", [0.0, 1.3, 0.0])),
		"angle": float(d.get("angle", 25.0)),
		"range": float(d.get("range", 8.0 if type == "spot" else 4.0)),
		"falloff": float(d.get("falloff", 1.0)),
	}
	var anim = d.get("animate", {})
	_lights.append({"node": light, "base": base, "animate": anim if typeof(anim) == TYPE_DICTIONARY else {},
		"offset": target_offset, "phase": phase_add})


func _clear_lights() -> void:
	for l in _lights:
		var n: Node = l.node
		if is_instance_valid(n):
			n.queue_free()
	_lights.clear()


# ------------------------------------------------------------ 毎フレーム

func _process(delta: float) -> void:
	if not is_active():
		return
	_update(delta)
	# 書いている YAML が保存されたら、自動で読み込み直す
	if _src_path != "" and not _src_path.begins_with("res://"):
		_mtime_check += delta
		if _mtime_check > 1.0:
			_mtime_check = 0.0
			var mt := FileAccess.get_modified_time(_src_path)
			if mt != _src_mtime:
				reload()


func _beat_sec() -> float:
	var b := bpm if bpm > 0.0 else float(definition.get("bpm", 120.0))
	return 60.0 / maxf(b, 1.0)


func _update(delta: float) -> void:
	_time += delta * speed
	# モデルの位置と向き (横回り) についていく
	if model_root != null:
		var mt := model_root.global_transform
		var yaw := model_root.global_rotation.y
		var sc := model_root.scale.x
		transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * sc), mt.origin)
	for l in _lights:
		var node: Light3D = l.node
		if not is_instance_valid(node):
			continue
		var base: Dictionary = l.base
		var anim: Dictionary = l.animate
		var ph: float = l.phase
		var col: Color = _anim_value(anim.get("color", null), base.color, ph)
		var energy: float = _anim_value(anim.get("energy", null), base.energy, ph)
		var pos: Vector3 = _anim_value(anim.get("position", null), base.position, ph)
		var tgt: Vector3 = _anim_value(anim.get("target", null), base.target, ph) + (l.offset as Vector3)
		node.light_color = col
		# energy は「狙った所 (target) での明るさ」。1 でいつものキーライトくらい。
		# 点光源・スポットは離れるほど暗くなるので、その分をここで補う
		var gain := 1.0
		if str(base.type) != "directional":
			var dist := maxf(pos.distance_to(tgt), 0.1)
			var rng := maxf(float(base.range), 0.1)
			var win := 1.0 - pow(minf(dist / rng, 1.0), 4.0)
			gain = pow(dist, float(base.falloff)) / maxf(win * win, 0.05)
		node.light_energy = maxf(energy, 0.0) * gain * intensity
		if node is SpotLight3D:
			(node as SpotLight3D).spot_angle = clampf(float(_anim_value(anim.get("angle", null), base.angle, ph)), 0.3, 89.0)
		node.position = pos
		var dir := tgt - pos
		if dir.length_squared() > 1e-6:
			var up := Vector3.UP if absf(dir.normalized().y) < 0.98 else Vector3.BACK
			node.basis = Basis.looking_at(dir, up)
	if not _ambient.is_empty() and lighting_rig != null:
		var a_col: Color = _anim_value(_ambient.get("animate", {}).get("color", null) if typeof(_ambient.get("animate", null)) == TYPE_DICTIONARY else null,
			_to_color(_ambient.get("color", "#" + lighting_rig.ambient_color.to_html(false))))
		var a_en: float = _anim_value(_ambient.get("animate", {}).get("energy", null) if typeof(_ambient.get("animate", null)) == TYPE_DICTIONARY else null,
			float(_ambient.get("energy", lighting_rig.ambient_energy)))
		_set_ambient(a_col, maxf(a_en, 0.0))


func _set_ambient(col: Color, energy: float) -> void:
	var extra_env: Environment = null
	if output_env_getter.is_valid():
		var e = output_env_getter.call()
		if e is Environment:
			extra_env = e
	if lighting_rig != null:
		lighting_rig.apply_ambient_override(col, energy, extra_env)
		return
	RenderingServer.global_shader_parameter_set("vv_ambient_color", Vector3(col.r, col.g, col.b))
	RenderingServer.global_shader_parameter_set("vv_ambient_energy", energy)
	for e in [world_env.environment if world_env != null else null, extra_env]:
		if e != null:
			(e as Environment).ambient_light_color = col
			(e as Environment).ambient_light_energy = energy


## 動きの指定 (辞書) から、今の値を出す。spec が無ければ base のまま。
## 共通: beats (拍数) か seconds (秒) で 1 周の長さ、phase (0〜1) でずらす。
func _anim_value(spec, base, phase_add: float = 0.0):
	if typeof(spec) != TYPE_DICTIONARY:
		return base
	var s: Dictionary = spec
	var period := 1.0
	if s.has("seconds"):
		period = maxf(float(s["seconds"]), 0.01)
	else:
		period = maxf(float(s.get("beats", 4.0)), 0.01) * _beat_sec()
	var u := _time / period + float(s.get("phase", 0.0)) + phase_add
	var frac := u - floorf(u)
	var mode := str(s.get("mode", "sine")).to_lower()
	match mode:
		"sine", "wave":
			return _lerp_any(_spec_val(s, "min", base, 0.0), _spec_val(s, "max", base, 1.0), 0.5 - 0.5 * cos(TAU * frac))
		"pulse":
			# 拍の頭でぱっと光って、すっと消える
			var k := exp(-float(s.get("decay", 6.0)) * frac)
			return _lerp_any(_spec_val(s, "min", base, 0.0), _spec_val(s, "max", base, 1.0), k)
		"strobe":
			var on := frac < float(s.get("duty", 0.15))
			return _spec_val(s, "max", base, 1.0) if on else _spec_val(s, "min", base, 0.0)
		"flicker":
			# 炎・こわれかけの電球のようなゆらぎ
			var spd := float(s.get("rate", 1.0))
			var t := _time * spd + (float(s.get("phase", 0.0)) + phase_add) * 17.0
			var n := 0.5 + 0.25 * sin(t * 7.1) + 0.15 * sin(t * 13.7 + 1.3) + 0.1 * sin(t * 23.3 + 2.9)
			var drop := float(s.get("dropout", 0.0))
			if drop > 0.0 and sin(t * 2.3 + 0.7) * sin(t * 3.7) > 1.0 - drop * 2.0:
				n = 0.0
			return _lerp_any(_spec_val(s, "min", base, 0.0), _spec_val(s, "max", base, 1.0), clampf(n, 0.0, 1.0))
		"keys", "cycle":
			var vals = s.get("values", s.get("colors", []))
			if typeof(vals) != TYPE_ARRAY or vals.is_empty():
				return base
			var arr: Array = vals
			var f := frac * arr.size()
			var i := int(floorf(f)) % arr.size()
			var j := (i + 1) % arr.size()
			var a = _conv(arr[i], base)
			if not bool(s.get("smooth", mode == "keys")):
				return a
			var w := f - floorf(f)
			w = w * w * (3.0 - 2.0 * w)
			return _lerp_any(a, _conv(arr[j], base), w)
		"rainbow":
			return Color.from_hsv(frac, float(s.get("saturation", 0.85)), float(s.get("value", 1.0)))
		"pass":
			# from から to へ一方向に動き、着いたら from に戻ってくり返す (通り過ぎる光)
			return _lerp_any(_spec_val(s, "from", base, 0.0), _spec_val(s, "to", base, 1.0), frac)
		"sweep":
			var a2 = _spec_val(s, "from", base, 0.0)
			var b2 = _spec_val(s, "to", base, 1.0)
			return _lerp_any(a2, b2, 0.5 - 0.5 * cos(TAU * frac))
		"circle":
			if typeof(base) != TYPE_VECTOR3:
				return base
			var c: Vector3 = _to_vec3(s.get("center", [base.x, base.y, base.z]))
			var r := float(s.get("radius", 1.0))
			var ang := TAU * frac * (-1.0 if bool(s.get("reverse", false)) else 1.0)
			match str(s.get("axis", "y")):
				"z":
					return c + Vector3(cos(ang), sin(ang), 0.0) * r
				"x":
					return c + Vector3(0.0, cos(ang), sin(ang)) * r
				_:
					return c + Vector3(cos(ang), 0.0, sin(ang)) * r
		"wander":
			if typeof(base) != TYPE_VECTOR3:
				return base
			var c2: Vector3 = _to_vec3(s.get("center", [base.x, base.y, base.z]))
			var amt = s.get("amount", 0.3)
			var av := _to_vec3(amt) if typeof(amt) == TYPE_ARRAY else Vector3.ONE * float(amt)
			var t2 := TAU * u
			return c2 + Vector3(
				av.x * (0.6 * sin(t2) + 0.4 * sin(t2 * 2.3 + 1.1)),
				av.y * (0.6 * sin(t2 * 1.3 + 0.5) + 0.4 * sin(t2 * 3.1 + 2.0)),
				av.z * (0.6 * sin(t2 * 0.7 + 2.2) + 0.4 * sin(t2 * 1.9 + 0.3)))
	return base


func _spec_val(s: Dictionary, key: String, base, fallback_scale: float):
	if s.has(key):
		return _conv(s[key], base)
	if typeof(base) == TYPE_FLOAT:
		return base * fallback_scale
	return base


func _conv(v, base):
	match typeof(base):
		TYPE_COLOR:
			return _to_color(v)
		TYPE_VECTOR3:
			return _to_vec3(v)
		_:
			return float(v)


func _lerp_any(a, b, w: float):
	match typeof(a):
		TYPE_COLOR:
			return (a as Color).lerp(b, w)
		TYPE_VECTOR3:
			return (a as Vector3).lerp(b, w)
		_:
			return lerpf(float(a), float(b), w)


static func _to_color(v) -> Color:
	if typeof(v) == TYPE_COLOR:
		return v
	if typeof(v) == TYPE_ARRAY and v.size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	var s := str(v).strip_edges()
	if s.is_valid_html_color():
		return Color(s)
	return Color.from_string(s, Color.WHITE)


static func _to_vec3(v) -> Vector3:
	if typeof(v) == TYPE_VECTOR3:
		return v
	if typeof(v) == TYPE_ARRAY and v.size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return Vector3.ZERO


# ------------------------------------------------------------ YAML (よく使う書き方だけ)
## 対応: 字下げによる入れ子、「key: value」、「- 項目」、[a, b] と {k: v} の一行書き、
##       数・true/false・null・"文字列"・'文字列'、# から行末までの注釈 (行頭か空白の後の # だけ)。
## 読めないときは、理由の文字列を返す。

static func parse_yaml(text: String):
	var lines: Array = []
	var ln := 0
	for raw in text.replace("\r\n", "\n").replace("\t", "  ").split("\n"):
		ln += 1
		var s := _strip_comment(raw)
		if s.strip_edges() == "" or s.strip_edges() == "---":
			continue
		var ind := s.length() - s.lstrip(" ").length()
		lines.append({"indent": ind, "text": s.strip_edges(), "line": ln})
	if lines.is_empty():
		return {}
	var st := {"i": 0, "lines": lines, "error": ""}
	var v = _parse_block(st, int(lines[0].indent))
	if st.error != "":
		return st.error
	if int(st.i) < lines.size():
		return I18n.tf("%d 行目の字下げが合いません", [int(lines[st.i].line)])
	return v


static func _strip_comment(s: String) -> String:
	var q := ""
	for i in s.length():
		var c := s[i]
		if q != "":
			if c == q:
				q = ""
		elif c == "\"" or c == "'":
			q = c
		elif c == "#" and (i == 0 or s[i - 1] == " "):
			return s.substr(0, i)
	return s


static func _parse_block(st: Dictionary, indent: int):
	var lines: Array = st.lines
	if int(st.i) >= lines.size():
		return null
	var first: Dictionary = lines[st.i]
	if first.text == "-" or str(first.text).begins_with("- "):
		return _parse_seq(st, indent)
	return _parse_map(st, indent)


static func _parse_seq(st: Dictionary, indent: int) -> Array:
	var out: Array = []
	var lines: Array = st.lines
	while int(st.i) < lines.size() and st.error == "":
		var l: Dictionary = lines[st.i]
		if int(l.indent) != indent or not (l.text == "-" or str(l.text).begins_with("- ")):
			break
		var rest := str(l.text).substr(1).strip_edges()
		if rest == "":
			st.i += 1
			if int(st.i) < lines.size() and int(lines[st.i].indent) > indent:
				out.append(_parse_block(st, int(lines[st.i].indent)))
			else:
				out.append(null)
		elif _split_key(rest).size() == 2 and not (rest.begins_with("{") or rest.begins_with("[") or rest.begins_with("\"") or rest.begins_with("'")):
			# 「- key: value」 → この行から始まる辞書 (字下げは「- 」の後ろの位置)
			var sub_indent := indent + (str(l.text).length() - rest.length())
			lines[st.i] = {"indent": sub_indent, "text": rest, "line": l.line}
			out.append(_parse_map(st, sub_indent))
		else:
			st.i += 1
			out.append(_parse_scalar(rest, st, int(l.line)))
	return out


static func _parse_map(st: Dictionary, indent: int) -> Dictionary:
	var out: Dictionary = {}
	var lines: Array = st.lines
	while int(st.i) < lines.size() and st.error == "":
		var l: Dictionary = lines[st.i]
		if int(l.indent) < indent:
			break
		if int(l.indent) > indent:
			st.error = I18n.tf("%d 行目の字下げが合いません", [int(l.line)])
			break
		if str(l.text).begins_with("- ") or l.text == "-":
			break
		var kv := _split_key(str(l.text))
		if kv.size() != 2:
			st.error = I18n.tf("%d 行目は「名前: 値」の形になっていません: %s", [int(l.line), str(l.text)])
			break
		var key := _unquote(str(kv[0]))
		var val := str(kv[1])
		st.i += 1
		if val == "":
			if int(st.i) < lines.size() and int(lines[st.i].indent) > indent:
				out[key] = _parse_block(st, int(lines[st.i].indent))
			elif int(st.i) < lines.size() and int(lines[st.i].indent) == indent and (str(lines[st.i].text).begins_with("- ") or lines[st.i].text == "-"):
				out[key] = _parse_seq(st, indent)
			else:
				out[key] = null
		else:
			out[key] = _parse_scalar(val, st, int(l.line))
	return out


## 「key: value」を key と value に分ける (引用符や括弧の中の : は見ない)
static func _split_key(s: String) -> Array:
	var q := ""
	var depth := 0
	for i in s.length():
		var c := s[i]
		if q != "":
			if c == q:
				q = ""
			continue
		match c:
			"\"", "'":
				q = c
			"[", "{":
				depth += 1
			"]", "}":
				depth -= 1
			":":
				if depth == 0 and (i == s.length() - 1 or s[i + 1] == " "):
					return [s.substr(0, i).strip_edges(), s.substr(i + 1).strip_edges()]
	return []


static func _unquote(s: String) -> String:
	if s.length() >= 2 and ((s.begins_with("\"") and s.ends_with("\"")) or (s.begins_with("'") and s.ends_with("'"))):
		return s.substr(1, s.length() - 2)
	return s


static func _parse_scalar(s: String, st: Dictionary, line: int):
	s = s.strip_edges()
	if s.begins_with("[") or s.begins_with("{"):
		var fs := {"s": s, "p": 0, "error": ""}
		var v = _flow_value(fs)
		if fs.error != "":
			st.error = I18n.tf("%d 行目: %s", [line, fs.error])
		return v
	return _plain(s)


static func _plain(s: String):
	s = s.strip_edges()
	if s.length() >= 2 and ((s.begins_with("\"") and s.ends_with("\"")) or (s.begins_with("'") and s.ends_with("'"))):
		return s.substr(1, s.length() - 2)
	match s.to_lower():
		"true", "yes", "on":
			return true
		"false", "no", "off":
			return false
		"null", "~", "":
			return null
	if s.is_valid_int():
		return float(s.to_int())
	if s.is_valid_float():
		return s.to_float()
	return s


static func _flow_value(fs: Dictionary):
	_flow_ws(fs)
	var s: String = fs.s
	if int(fs.p) >= s.length():
		fs.error = I18n.t("値がありません")
		return null
	var c := s[fs.p]
	if c == "[":
		fs.p += 1
		var arr: Array = []
		_flow_ws(fs)
		if int(fs.p) < s.length() and s[fs.p] == "]":
			fs.p += 1
			return arr
		while fs.error == "":
			arr.append(_flow_value(fs))
			_flow_ws(fs)
			if int(fs.p) >= s.length():
				fs.error = I18n.t("] が閉じていません")
				break
			if s[fs.p] == ",":
				fs.p += 1
			elif s[fs.p] == "]":
				fs.p += 1
				break
			else:
				fs.error = I18n.t("[ ] の中の区切りが読めません")
		return arr
	if c == "{":
		fs.p += 1
		var d: Dictionary = {}
		_flow_ws(fs)
		if int(fs.p) < s.length() and s[fs.p] == "}":
			fs.p += 1
			return d
		while fs.error == "":
			var k = _flow_token(fs, true)
			_flow_ws(fs)
			if int(fs.p) >= s.length() or s[fs.p] != ":":
				fs.error = I18n.t("{ } の中に「名前: 値」が必要です")
				break
			fs.p += 1
			d[str(k)] = _flow_value(fs)
			_flow_ws(fs)
			if int(fs.p) >= s.length():
				fs.error = I18n.t("} が閉じていません")
				break
			if s[fs.p] == ",":
				fs.p += 1
			elif s[fs.p] == "}":
				fs.p += 1
				break
			else:
				fs.error = I18n.t("{ } の中の区切りが読めません")
		return d
	return _flow_token(fs, false)


static func _flow_token(fs: Dictionary, is_key: bool):
	_flow_ws(fs)
	var s: String = fs.s
	var start: int = fs.p
	if int(fs.p) < s.length() and (s[fs.p] == "\"" or s[fs.p] == "'"):
		var q := s[fs.p]
		var end := s.find(q, int(fs.p) + 1)
		if end < 0:
			fs.error = I18n.t("引用符が閉じていません")
			return null
		fs.p = end + 1
		return s.substr(start + 1, end - start - 1)
	while int(fs.p) < s.length():
		var c := s[fs.p]
		if c == "," or c == "]" or c == "}" or (is_key and c == ":"):
			break
		fs.p += 1
	var tok := s.substr(start, int(fs.p) - start).strip_edges()
	return tok if is_key else _plain(tok)


static func _flow_ws(fs: Dictionary) -> void:
	var s: String = fs.s
	while int(fs.p) < s.length() and s[fs.p] == " ":
		fs.p += 1
