class_name VrmProps
extends RefCounted

## 手に持つ小物 (マイク・スマホ・コントローラー・飲み物・スタンドマイク) と、手の動きの決まり。
##
## 座標はモデルの中 (VrmRuntime のローカル): +Y が上、+Z がモデルの前、+X がモデルの左 (= 正面から見て画面の右)。
## 手の向きは VRM の正規化された姿勢で考える: 左手は指が +X・手のひらが -Y・親指が +Z (右手は指が -X)。
##
## 小物の 3D モデル (assets/props/*.glb) の決まり: 上が +Y、前 (ラベル・画面・ボタンの面) が +Z、原点が持つ所。
## 小物ごとに「手のひらを当てる点 g・指の向き F・手のひらが向く向き N」を小物の座標で決めておき、
##   小物の置き場所 P から手首の位置と手の向きを出して、腕を 2-Bone IK で合わせる。
## トラッキング中は、手の位置から P を決めたうえで決まり (口は上・画面は目へ・マイクは口へ) に合わせて P を回す。
## トラッキングしていないときは、胸や口の前の決まった所で持つ。

const PROPS := {
	"mic": {"name": "マイク", "scene": "res://assets/props/mic.glb", "kind": "single", "grip": "cylinder", "r": 0.019, "gy": 0.0,
		"curl": 1.25, "thumb": [0.55, 0.55, 0.45], "aim": "mouth"},
	"phone": {"name": "スマホ (片手)", "scene": "res://assets/props/phone.glb", "kind": "single", "grip": "phone",
		"curl": 1.0, "curl_j": [0.0, 0.55, 0.45], "thumb": [0.1, 0.1, 0.05], "aim": "eyes"},
	"phone2": {"name": "スマホ (両手・横持ち)", "scene": "res://assets/props/phone.glb", "kind": "two", "grip": "phone2", "landscape": true,
		"curl": 0.75, "thumb": [0.45, 0.7, 0.6], "thumb_yaw": 0.25},
	"controller": {"name": "ゲームのコントローラー", "scene": "res://assets/props/controller.glb", "kind": "two", "grip": "pad",
		"curl": 0.9, "thumb": [0.35, 0.3, 0.25], "thumb_yaw": 1.2,
		"thumb_target": {"left": Vector2(-0.040, 0.004), "right": Vector2(0.030, -0.006)}},
	"coffee": {"name": "コーヒー", "scene": "res://assets/props/coffee.glb", "kind": "single", "grip": "cylinder", "r": 0.038, "gy": -0.005,
		"curl": 0.85, "curl_j": [0.95, 1.1, 0.45], "thumb": [1.1, 0.45, 0.45], "thumb_yaw": -2.4, "aim": "upright", "top": 0.076},
	"can": {"name": "缶", "scene": "res://assets/props/can.glb", "kind": "single", "grip": "cylinder", "r": 0.033, "gy": -0.005,
		"curl": 0.95, "curl_j": [0.95, 1.1, 0.45], "thumb": [1.1, 0.45, 0.45], "thumb_yaw": -2.4, "aim": "upright", "top": 0.064},
	"glass": {"name": "コップ", "scene": "res://assets/props/glass.glb", "kind": "single", "grip": "cylinder", "r": 0.036, "gy": -0.008,
		"curl": 0.9, "curl_j": [0.95, 1.1, 0.45], "thumb": [1.1, 0.45, 0.45], "thumb_yaw": -2.4, "aim": "upright", "top": 0.054},
	"stand_mic": {"name": "スタンドマイク", "scene": "res://assets/props/stand_mic.glb", "kind": "stand",
		"curl": 1.3, "thumb": [0.55, 0.55, 0.45]},
	"boom_mic": {"name": "アーム付きマイク", "scene": "res://assets/props/boom_mic.glb", "kind": "boom"},
}
const ORDER := ["mic", "stand_mic", "boom_mic", "phone", "phone2", "controller", "coffee", "can", "glass"]

var prop_id := ""
var hand := "right"  # 片手で持つものの手 ("right" / "left")
var weight := 0.0     # 0 (持っていない) 〜 1 (持っている)。持ち替えをなめらかにする
var _target_id := ""
var _node: Node3D = null
var _node_id := ""
var _action := ""
var _action_t := 0.0
var _smooth_p := {}   # 手からの小物の置き場所をなめらかにする
var _stand_base := Vector3.INF
var _boom_mouth := Vector3.INF
var _foot_rest_y := -1.0
var _pole_w := {"left": 0.0, "right": 0.0}
var _mouth_fwd := -1.0      # 頭の骨から口の点までの前への距離 (モデルの顔から測る)
var _shape := {}            # 今の小物の形 (指を面に沿わせるのに使う)
var _shape_id := ""
var _finger_rest := {}      # 指の骨の、立ったときの長さと向き
var _wrap_prev := {}        # 指の曲げをなめらかにする
static var _pad_grid := PackedFloat32Array()   # コントローラーの形の距離の表 (一度だけ作る)

## 見た目の設定 (設定画面から変える)
var scales := {}                        # 小物ごとの大きさ {id: 倍率}
var drink_color := Color("#a85a12")     # コップ・コーヒーの中身の色
var pad_color := Color("#2b2e35")       # コントローラーの色
var phone_image := ""                   # スマホの画面に映す画像 ("" なら組み込みの画面)
var stand_auto := true                  # スタンドマイクの高さをモデルの口に合わせる
var stand_height := 1.45                # 自分で決めるときの、マイクの高さ (床から, m)
var _look_key := ""                     # 材質を作り直す目印
var _phone_tex_cache := {}


## 見た目の設定をまとめて変える (app_controller の prop_settings をそのまま渡す)
func set_appearance(d: Dictionary) -> void:
	if typeof(d.get("scales", null)) == TYPE_DICTIONARY:
		scales = (d["scales"] as Dictionary).duplicate()
	if d.has("drink_color"):
		drink_color = Color(str(d["drink_color"]))
	if d.has("pad_color"):
		pad_color = Color(str(d["pad_color"]))
	if d.has("phone_image"):
		phone_image = str(d["phone_image"])
	if d.has("stand_auto"):
		stand_auto = bool(d["stand_auto"])
	if d.has("stand_height"):
		stand_height = clampf(float(d["stand_height"]), 0.4, 2.5)
	_look_key = ""


func get_scale(id: String = "") -> float:
	var pid := id if id != "" else prop_id
	return clampf(float(scales.get(pid, 1.0)), 0.3, 3.0)


## 小物を持たせる ("" で放す)
func set_prop(id: String, p_hand: String = "") -> bool:
	if id != "" and not PROPS.has(id):
		return false
	if p_hand in ["left", "right"]:
		hand = p_hand
	_target_id = id
	_smooth_p.clear()
	if id != "" and id != prop_id:
		prop_id = id
		weight = 0.0
		_stand_base = Vector3.INF
		_boom_mouth = Vector3.INF
		_thumb_sol.clear()
	return true


func is_active() -> bool:
	return prop_id != "" or weight > 0.0


## 動き: "drink" (飲む。飲み物のとき)
func start_action(name: String) -> bool:
	if prop_id == "" or not PROPS.has(prop_id):
		return false
	if name == "drink" and str(PROPS[prop_id].get("aim", "")) == "upright":
		_action = name
		_action_t = 0.0
		return true
	return false


func state() -> Dictionary:
	return {"prop": _target_id, "hand": hand, "action": _action}


func clear_node() -> void:
	if _node != null and is_instance_valid(_node):
		_node.queue_free()
	_node = null
	_node_id = ""


# ---------------------------------------------------------------------------
## 毎フレーム、トラッキング・アニメーション・めり込み回避のあとに呼ぶ。
## tracked: {"left": bool, "right": bool} その腕がトラッキングで動いているか
func apply(runtime: Node3D, humanoid, composed_bones: Dictionary, dt: float, tracked: Dictionary) -> void:
	if humanoid == null or humanoid.skeleton == null:
		return
	# 持ち替え・放すときの重み
	var goal := 1.0 if _target_id == prop_id and prop_id != "" else 0.0
	weight = move_toward(weight, goal, dt / 0.35)
	if weight <= 0.0 and _target_id != prop_id:
		prop_id = _target_id
		clear_node()
		if prop_id == "":
			return
	if prop_id == "" or not PROPS.has(prop_id):
		return
	var def: Dictionary = PROPS[prop_id]
	_ensure_node(runtime, def)
	if _action != "":
		_action_t += dt
		if _action_t > 3.2:
			_action = ""

	var ctx := _context(runtime, humanoid, composed_bones)
	var kind := str(def.kind)
	var w := _smoothstep(weight)
	if kind == "single":
		_apply_single(runtime, humanoid, composed_bones, dt, tracked, def, ctx, w)
	elif kind == "two":
		_apply_two(runtime, humanoid, composed_bones, dt, tracked, def, ctx, w)
	elif kind == "stand":
		_apply_stand(runtime, humanoid, composed_bones, dt, tracked, def, ctx, w)
	elif kind == "boom":
		_apply_boom(dt, ctx)
	if _node != null:
		_node.visible = weight > 0.02
		_update_look()


func _ensure_node(runtime: Node3D, def: Dictionary) -> void:
	if _node != null and is_instance_valid(_node) and _node_id == prop_id and _node.get_parent() == runtime:
		return
	clear_node()
	var sc = load(str(def.scene))
	if sc == null:
		return
	var inst: Node3D = (sc as PackedScene).instantiate()
	inst.name = "Prop"
	var holder := Node3D.new()
	holder.name = "Prop_" + prop_id
	if bool(def.get("landscape", false)):
		# スマホを横に: 上 (+Y) を右 (+X) へ
		inst.rotation = Vector3(0, 0, -PI / 2)
	holder.add_child(inst)
	runtime.add_child(holder)
	_node = holder
	_node_id = prop_id


## 大きさと、色・画面の画像を小物に当てる (設定が変わったときだけ材質を作り直す)
func _update_look() -> void:
	var inst := _node.get_node_or_null("Prop") as Node3D
	if inst == null:
		return
	var sc := get_scale()
	if not str(PROPS.get(prop_id, {}).get("kind", "")) in ["stand", "boom"]:
		inst.scale = Vector3.ONE * sc
	var key := "%s|%s|%s|%s|%s" % [prop_id, drink_color.to_html(), pad_color.to_html(), phone_image, str(_node.get_instance_id())]
	if key == _look_key:
		return
	_look_key = key
	var landscape := bool(PROPS.get(prop_id, {}).get("landscape", false))
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		for i in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(i) as BaseMaterial3D
			if src == null:
				continue
			var nm := src.resource_name
			var out: BaseMaterial3D = null
			match nm:
				"pad_shell", "pad_back", "pad_trigger":
					out = src.duplicate() as BaseMaterial3D
					var mul := {"pad_shell": 1.0, "pad_back": 0.86, "pad_trigger": 0.8}[nm] as float
					out.albedo_color = Color(pad_color.r * mul, pad_color.g * mul, pad_color.b * mul, 1.0)
				"glass_drink", "coffee_hole":
					out = src.duplicate() as BaseMaterial3D
					out.albedo_color = Color(drink_color.r, drink_color.g, drink_color.b, 1.0)
				"phone_screen":
					var tex := _phone_texture(landscape)
					if tex != null:
						out = src.duplicate() as BaseMaterial3D
						out.emission_enabled = true
						out.emission_texture = tex
						out.albedo_texture = null
			m.set_surface_override_material(i, out)


## スマホの画面の画像を、画面の縦横の比に合わせて切り抜く。横持ちのときは、上が画面の左になるよう回す
func _phone_texture(landscape: bool) -> Texture2D:
	if phone_image == "":
		return null
	var ck := phone_image + ("|L" if landscape else "|P")
	if _phone_tex_cache.has(ck):
		return _phone_tex_cache[ck]
	var img := Image.new()
	var err := ERR_FILE_NOT_FOUND
	if FileAccess.file_exists(phone_image):
		err = img.load(phone_image)
	if err != OK or img.is_empty():
		_phone_tex_cache[ck] = null
		return null
	img.convert(Image.FORMAT_RGBA8)
	if landscape:
		img.rotate_90(COUNTERCLOCKWISE)
	var aspect := 0.0665 / 0.1455  # 画面の幅 / 高さ
	var w := img.get_width()
	var h := img.get_height()
	if float(w) / h > aspect:
		var nw := int(round(h * aspect))
		img = img.get_region(Rect2i((w - nw) / 2, 0, nw, h))
	else:
		var nh := int(round(w / aspect))
		img = img.get_region(Rect2i(0, (h - nh) / 2, w, nh))
	if img.get_height() > 1400:
		img.resize(int(1400 * aspect), 1400, Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_phone_tex_cache[ck] = tex
	return tex


# ---------------------------------------------------------------------------
# 体の位置・向き

func _context(runtime: Node3D, humanoid, composed: Dictionary) -> Dictionary:
	var root_inv: Transform3D = runtime.global_transform.affine_inverse()
	var q_chest := Quaternion.IDENTITY
	for b in ["hips", "spine", "chest", "upperChest"]:
		if composed.has(b):
			q_chest = (q_chest * (composed[b] as Quaternion)).normalized()
	var q_head := q_chest
	for b in ["neck", "head"]:
		if composed.has(b):
			q_head = (q_head * (composed[b] as Quaternion)).normalized()
	var chest_name := "upperChest" if humanoid.has_bone("upperChest") else ("chest" if humanoid.has_bone("chest") else "spine")
	var chest := _pos(humanoid, root_inv, chest_name)
	var head := _pos(humanoid, root_inv, "head") if humanoid.has_bone("head") else chest + Vector3(0, 0.3, 0)
	var sh_w := 0.33
	if humanoid.has_bone("leftUpperArm") and humanoid.has_bone("rightUpperArm"):
		sh_w = clampf(_pos(humanoid, root_inv, "leftUpperArm").distance_to(_pos(humanoid, root_inv, "rightUpperArm")), 0.18, 0.55)
	var k := sh_w / 0.33
	var fwd: Vector3 = (q_chest * Vector3.FORWARD * -1.0).normalized()  # +Z
	var left: Vector3 = (q_chest * Vector3.RIGHT).normalized()           # +X
	var up: Vector3 = (q_chest * Vector3.UP).normalized()
	var h_fwd: Vector3 = (q_head * Vector3(0, 0, 1)).normalized()
	var h_up: Vector3 = (q_head * Vector3.UP).normalized()
	if _mouth_fwd < 0.0:
		_mouth_fwd = _measure_mouth_fwd(runtime, humanoid, k)
	var mouth := head + h_up * (0.035 * k) + h_fwd * _mouth_fwd
	var eyes := head + h_up * (0.085 * k) + h_fwd * (0.07 * k)
	return {"root_inv": root_inv, "q_chest": q_chest, "chest": chest, "head": head, "k": k,
		"fwd": fwd, "left": left, "up": up, "mouth": mouth, "eyes": eyes, "h_fwd": h_fwd}


## 頭の骨から「口の点」(唇の 4cm ほど内側) までの前への距離。モデルの顔の頂点から一度だけ測る
## (頭の骨の位置や顔の大きさはモデルでまちまちなので、決め打ちだとスタンドマイクが口に刺さる)
func _measure_mouth_fwd(runtime: Node3D, humanoid, k: float) -> float:
	var fallback := 0.085 * k
	var skel: Skeleton3D = humanoid.skeleton
	var hi: int = humanoid.get_bone_idx("head")
	if skel == null or hi < 0:
		return fallback
	var inv := runtime.global_transform.affine_inverse()
	var head: Vector3 = inv * (skel.global_transform * skel.get_bone_global_rest(hi).origin)
	var my := head.y + 0.035 * k
	var front := -1.0
	for mi in runtime.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or m.get_parent() != skel and not (m.get_parent() is Skeleton3D):
			continue
		var xf: Transform3D = inv * m.global_transform
		for si in m.mesh.get_surface_count():
			var verts = m.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			for v in verts:
				var p: Vector3 = xf * v
				if absf(p.x - head.x) < 0.008 and absf(p.y - my) < 0.008:
					var dz := p.z - head.z
					if dz > front and dz < 0.18 * k:
						front = dz
	if front < 0.05 * k:
		return fallback
	return clampf(front - 0.04 * k, 0.04 * k, 0.12 * k)


static func _pos(humanoid, root_inv: Transform3D, bone: String) -> Vector3:
	return root_inv * humanoid.get_bone_world_transform(bone).origin


## 骨の正規化された「モデルの中での回転」(親からの積)
static func _chain_rot(humanoid, composed: Dictionary, bone: String) -> Quaternion:
	var side := "left" if bone.begins_with("left") else "right"
	var chain := ["hips", "spine", "chest", "upperChest", side + "Shoulder", side + "UpperArm", side + "LowerArm", side + "Hand"]
	var q := Quaternion.IDENTITY
	for b in chain:
		if composed.has(b):
			q = (q * (composed[b] as Quaternion)).normalized()
		if b == bone:
			break
	return q


static func _sgn(side: String) -> float:
	return 1.0 if side == "left" else -1.0


## 手のひらの真ん中 (物に当たる所) の、手首からの位置 (手の正規化された向きで)
static func _palm_local(humanoid, root_inv: Transform3D, side: String) -> Vector3:
	var hand_p := _pos(humanoid, root_inv, side + "Hand")
	var mp := side + "MiddleProximal"
	var L := 0.085
	if humanoid.has_bone(mp):
		L = clampf(hand_p.distance_to(_pos(humanoid, root_inv, mp)), 0.04, 0.14)
	return Vector3(_sgn(side) * 0.55 * L, -0.24 * L, 0.0)


## 小物の座標での「指の向き F・手のひらの向き N」から、小物の中での手の向き (正規化) を作る
static func _hand_basis(side: String, F: Vector3, N: Vector3) -> Basis:
	var yh := -N.normalized()
	var xh := (F.normalized() * _sgn(side))
	xh = (xh - yh * xh.dot(yh)).normalized()
	var zh := xh.cross(yh).normalized()
	return Basis(xh, yh, zh)


## 握り方: {g: 手のひらを当てる点, b: 小物の中での手の向き}。大きさの倍率を掛けた位置で返す
func _grip(def: Dictionary, side: String) -> Dictionary:
	var gr := _grip_raw(def, side)
	if str(def.grip) != "pole":
		gr["g"] = (gr.g as Vector3) * get_scale()
	return gr


func _grip_raw(def: Dictionary, side: String) -> Dictionary:
	var f := _sgn(side)
	match str(def.grip):
		"cylinder":
			var r := float(def.get("r", 0.02))
			return {"g": Vector3(0, float(def.get("gy", 0.0)), -r), "b": _hand_basis(side, Vector3(f, 0, 0), Vector3(0, 0, 1))}
		"phone":
			# 手のひらは背面の、親指の側の縁の近く。指は背面を横切り、反対の縁に掛かる
			return {"g": Vector3(-f * 0.030, -0.028, -0.0062), "b": _hand_basis(side, Vector3(f * 0.85, 0.45, 0), Vector3(0, 0, 1))}
		"pad":
			# グリップの外側に手のひらを当て、指はグリップの後ろを回り込む。親指は前の面 (スティック・ボタンの所) へ
			return {"g": Vector3(-f * 0.069, -0.022, -0.008), "b": _hand_basis(side, Vector3(f * 0.6, 0.05, -0.8), Vector3(f * 0.78, 0.25, 0.58))}
		"phone2":
			return {"g": Vector3(-f * 0.060, -0.010, -0.010), "b": _hand_basis(side, Vector3(f * 0.35, 0.25, -1.0), Vector3(f * 0.8, 0.0, 0.55))}
		"pole":
			return {"g": Vector3(0, 0, -0.0125), "b": _hand_basis(side, Vector3(f, 0, 0), Vector3(0, 0, 1))}
	return {"g": Vector3.ZERO, "b": Basis.IDENTITY}


## 小物の置き場所 P から、手首の位置と手の向き
static func _hand_from_prop(P: Transform3D, grip: Dictionary, palm_local: Vector3) -> Dictionary:
	var qb: Basis = (P.basis * (grip.b as Basis)).orthonormalized()
	var palm: Vector3 = P * (grip.g as Vector3)
	return {"wrist": palm - qb * palm_local, "q": qb.get_rotation_quaternion()}


## 手の位置と向きから、小物の置き場所 P
static func _prop_from_hand(wrist: Vector3, q: Quaternion, grip: Dictionary, palm_local: Vector3) -> Transform3D:
	var hb := Basis(q)
	var pb: Basis = (hb * (grip.b as Basis).inverse()).orthonormalized()
	var palm: Vector3 = wrist + hb * palm_local
	return Transform3D(pb, palm - pb * (grip.g as Vector3))


## Y を a、Z をできるだけ z_hint に向けた向き
static func _basis_yz(a: Vector3, z_hint: Vector3) -> Basis:
	var y := a.normalized()
	var z := z_hint - y * z_hint.dot(y)
	if z.length_squared() < 1e-6:
		z = Vector3(0, 0, 1) - y * y.z
	z = z.normalized()
	return Basis(y.cross(z).normalized(), y, z)


## X を a、Z をできるだけ z_hint に向けた向き
static func _basis_xz(a: Vector3, z_hint: Vector3) -> Basis:
	var x := a.normalized()
	var z := z_hint - x * z_hint.dot(x)
	if z.length_squared() < 1e-6:
		z = Vector3(0, 0, 1)
	z = z.normalized()
	return Basis(x, z.cross(x).normalized(), z)


static func _arc(u: Vector3, v: Vector3) -> Quaternion:
	var a := u.normalized()
	var b := v.normalized()
	var d := a.dot(b)
	if d > 0.99999:
		return Quaternion.IDENTITY
	if d < -0.99999:
		var ax := a.cross(Vector3.UP)
		if ax.length_squared() < 1e-6:
			ax = a.cross(Vector3.RIGHT)
		return Quaternion(ax.normalized(), PI)
	return Quaternion(a.cross(b).normalized(), acos(clampf(d, -1.0, 1.0)))


static func _smoothstep(x: float) -> float:
	var t := clampf(x, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _ss(e0: float, e1: float, x: float) -> float:
	return _smoothstep((x - e0) / (e1 - e0))


## P を、点 pivot を中心に q だけ回す
static func _rotate_about(P: Transform3D, q: Quaternion, pivot: Vector3) -> Transform3D:
	var b := Basis(q)
	return Transform3D((b * P.basis).orthonormalized(), pivot + b * (P.origin - pivot))


# ---------------------------------------------------------------------------
# 片手で持つもの

func _apply_single(runtime: Node3D, humanoid, composed: Dictionary, dt: float, tracked: Dictionary, def: Dictionary, ctx: Dictionary, w: float) -> void:
	var side := hand
	if not (humanoid.has_bone(side + "UpperArm") and humanoid.has_bone(side + "LowerArm") and humanoid.has_bone(side + "Hand")):
		return
	var root_inv: Transform3D = ctx.root_inv
	var grip := _grip(def, side)
	var palm_local := _palm_local(humanoid, root_inv, side)
	var aim := str(def.get("aim", ""))
	var k: float = ctx.k
	var fwd: Vector3 = ctx.fwd
	var up: Vector3 = ctx.up
	var side_v: Vector3 = (ctx.left as Vector3) * _sgn(side)
	var mouth: Vector3 = ctx.mouth
	var P: Transform3D
	var is_tracked := bool(tracked.get(side, false))
	if is_tracked:
		# トラッキング: 今の手から小物の場所を出し、決まりに合わせて手のひらの点を中心に回す
		var wrist := _pos(humanoid, root_inv, side + "Hand")
		var q := _chain_rot(humanoid, composed, side + "Hand")
		P = _prop_from_hand(wrist, q, grip, palm_local)
		var pivot: Vector3 = P * (grip.g as Vector3)
		P = _constrain(P, pivot, aim, def, ctx, 1.0)
		if aim == "upright" and humanoid.has_bone("hips"):
			# 飲み物は腰より下へは下げない (手を下ろしても、おなかの前で止まる)
			P.origin.y = maxf(P.origin.y, _pos(humanoid, root_inv, "hips").y + DRINK_MIN_ABOVE_HIPS * k)
		P = _smooth_transform("single", P, dt, 16.0)
	else:
		P = _default_single(def, side, ctx)
		if _action == "drink":
			var s := _drink_curve(_action_t)
			var top := float(def.get("top", 0.07)) * get_scale()
			var sip_axis := (up * 0.62 - fwd * 0.78).normalized()
			var sip_origin: Vector3 = mouth + fwd * (0.02 * k) - sip_axis * (top + 0.005) + up * 0.0
			var sip := Transform3D(_basis_yz(sip_axis, fwd), sip_origin)
			P = _lerp_transform(P, sip, s)
	var hd := _hand_from_prop(P, grip, palm_local)
	_solve_arm(runtime, humanoid, composed, side, hd.wrist, hd.q, w, ctx)
	# 実際に届いた手に合わせて小物を置き、指をその面に沿わせる
	var wrist2 := _pos(humanoid, root_inv, side + "Hand")
	var q2 := _chain_rot(humanoid, composed, side + "Hand")
	var P2 := _prop_from_hand(wrist2, q2, grip, palm_local)
	_place(P2)
	# 手のひらや指の付け根が小物に沈んでいたら、小物を手から離す (手の形はモデルでまちまち)
	var push := _hand_push(humanoid, root_inv, composed, side, _node_sdf())
	if push != Vector3.ZERO:
		P2.origin -= push
		_place(P2)
	_grip_fingers(runtime, humanoid, composed, side, def, w, _node_sdf(), dt)


func _default_single(def: Dictionary, side: String, ctx: Dictionary) -> Transform3D:
	var k: float = ctx.k
	var fwd: Vector3 = ctx.fwd
	var up: Vector3 = ctx.up
	var side_v: Vector3 = (ctx.left as Vector3) * _sgn(side)
	var chest: Vector3 = ctx.chest
	var mouth: Vector3 = ctx.mouth
	var eyes: Vector3 = ctx.eyes
	match str(def.get("aim", "")):
		"mouth":
			var axis := (up * 0.72 - fwd * 0.69).normalized()
			var head_pt := mouth + fwd * (0.045 * k)
			var origin := head_pt - axis * (0.112 * get_scale())
			return Transform3D(_basis_yz(axis, fwd + side_v * 0.3), origin + side_v * (0.01 * k))
		"eyes":
			var o := chest + fwd * (0.27 * k) + up * (0.11 * k) + side_v * (0.06 * k)
			var to_eyes := (eyes - o).normalized()
			# 画面 (+Z) を目へ、上 (+Y) をだいたい上へ
			var y := up - to_eyes * up.dot(to_eyes)
			return Transform3D(Basis(y.cross(to_eyes).normalized(), y.normalized(), to_eyes), o)
		_:
			var o2 := chest + fwd * (0.24 * k) - up * (0.13 * k) + side_v * (0.12 * k)
			return Transform3D(_basis_yz(Vector3.UP, fwd), o2)


## トラッキング中の決まり
const DRINK_TILT_FAR := 0.35   # 飲み口と口がこれより離れていると、真上を向く
const DRINK_TILT_NEAR := 0.05  # ここまで近づくと、いちばん傾く
const DRINK_TILT_MAX := 65.0   # いちばん傾いたときの、縦からの角度 (度)
const DRINK_MIN_ABOVE_HIPS := 0.10  # 飲み物を下げられるいちばん下 (腰の骨からの高さ)
const PAD_MIN_ABOVE_KNEE := 0.07    # コントローラーを下げられるいちばん下 (膝の骨からの高さ。腿に沈まない)


func _constrain(P: Transform3D, pivot: Vector3, aim: String, def: Dictionary, ctx: Dictionary, amount: float) -> Transform3D:
	var mouth: Vector3 = ctx.mouth
	var fwd: Vector3 = ctx.fwd
	var k: float = ctx.k
	match aim:
		"upright":
			# 離れているときは飲み口を真上に。口へ近づけるほど、飲み口を口の方へ少しずつ傾ける
			# (35cm で傾きはじめ、口に付く所で 65 度まで)
			var top_pt: Vector3 = P * Vector3(0, float(def.get("top", 0.07)) * get_scale(), 0)
			var d := top_pt.distance_to(mouth)
			var near := _ss(DRINK_TILT_FAR * k, DRINK_TILT_NEAR * k, d)
			var to_face := mouth - top_pt
			to_face.y = 0.0
			to_face = to_face.normalized() if to_face.length_squared() > 1e-6 else -fwd
			var tilt := deg_to_rad(DRINK_TILT_MAX) * near
			var target := (Vector3.UP * cos(tilt) + to_face * sin(tilt)).normalized()
			return _rotate_about(P, Quaternion.IDENTITY.slerp(_arc(P.basis.y, target), amount), pivot)
		"mouth":
			var d2 := pivot.distance_to(mouth)
			var near2 := _ss(0.5 * k, 0.25 * k, d2) * 0.85
			var target2 := (mouth - pivot).normalized()
			var cur := P.basis.y
			# 遠くでは、マイクの先を少し上へ起こす (手を下ろしても先が下を向かない)
			var far_goal := (cur + Vector3.UP * 0.8).normalized()
			var goal := far_goal.slerp(target2, near2) if far_goal.dot(target2) > -0.95 else far_goal
			return _rotate_about(P, Quaternion.IDENTITY.slerp(_arc(cur, goal), amount), pivot)
		"eyes":
			var eyes: Vector3 = ctx.eyes
			var to_eyes := (eyes - P.origin).normalized()
			return _rotate_about(P, Quaternion.IDENTITY.slerp(_arc(P.basis.z, to_eyes), 0.8 * amount), pivot)
	return P


func _drink_curve(t: float) -> float:
	# 0.8 秒で口へ、1.4 秒そのまま、1.0 秒で戻す
	if t < 0.8:
		return _smoothstep(t / 0.8)
	if t < 2.2:
		return 1.0
	return 1.0 - _smoothstep((t - 2.2) / 1.0)


# ---------------------------------------------------------------------------
# 両手で持つもの (コントローラー・横持ちのスマホ)

func _apply_two(runtime: Node3D, humanoid, composed: Dictionary, dt: float, tracked: Dictionary, def: Dictionary, ctx: Dictionary, w: float) -> void:
	for s in ["left", "right"]:
		if not (humanoid.has_bone(s + "UpperArm") and humanoid.has_bone(s + "LowerArm") and humanoid.has_bone(s + "Hand")):
			return
	var root_inv: Transform3D = ctx.root_inv
	var k: float = ctx.k
	var fwd: Vector3 = ctx.fwd
	var up: Vector3 = ctx.up
	var eyes: Vector3 = ctx.eyes
	var gl := _grip(def, "left")
	var gr := _grip(def, "right")
	var pl := _palm_local(humanoid, root_inv, "left")
	var pr := _palm_local(humanoid, root_inv, "right")
	var right_dir := -(ctx.left as Vector3)
	var center: Vector3
	var x_axis: Vector3
	if bool(tracked.get("left", false)) or bool(tracked.get("right", false)):
		var palms := {}
		for s in ["left", "right"]:
			var wr := _pos(humanoid, root_inv, s + "Hand")
			var q := _chain_rot(humanoid, composed, s + "Hand")
			palms[s] = wr + Basis(q) * (pl if s == "left" else pr)
		# 片方しか動いていないときは、動いている手を基準に
		if bool(tracked.get("left", false)) and bool(tracked.get("right", false)):
			center = ((palms.left as Vector3) + (palms.right as Vector3)) * 0.5
			x_axis = (palms.right as Vector3) - (palms.left as Vector3)
		else:
			var s0 := "left" if bool(tracked.get("left", false)) else "right"
			var half: float = absf((gl.g as Vector3).x)
			center = (palms[s0] as Vector3) + right_dir * (half if s0 == "left" else -half)
			x_axis = right_dir
		if x_axis.length_squared() < 1e-6 or x_axis.normalized().dot(right_dir) < 0.2:
			x_axis = right_dir
	else:
		var tilt_down := 0.10 if str(def.grip) == "pad" else -0.03
		center = (ctx.chest as Vector3) + fwd * (0.31 * k) - up * (tilt_down * k)
		x_axis = right_dir
	if str(def.grip) == "pad":
		# コントローラーは膝より下へは下げない (座っていても腿に沈まない)
		var knee_y := -INF
		for b in ["leftLowerLeg", "rightLowerLeg"]:
			if humanoid.has_bone(b):
				knee_y = maxf(knee_y, _pos(humanoid, root_inv, b).y)
		if knee_y > -INF:
			center.y = maxf(center.y, knee_y + PAD_MIN_ABOVE_KNEE * k)
	var to_eyes := (eyes - center).normalized()
	var B := _basis_xz(x_axis, to_eyes)
	var mid := ((gl.g as Vector3) + (gr.g as Vector3)) * 0.5
	var P := Transform3D(B, center - B * mid)
	if bool(tracked.get("left", false)) or bool(tracked.get("right", false)):
		P = _smooth_transform("two", P, dt, 14.0)
	_place(P)
	var sdf := _node_sdf()
	for s in ["left", "right"]:
		var hd := _hand_from_prop(P, gl if s == "left" else gr, pl if s == "left" else pr)
		_solve_arm(runtime, humanoid, composed, s, hd.wrist, hd.q, w, ctx)
		# 手のひらや指の付け根が小物に沈んでいたら、手を外へ出し直す
		var push2 := _hand_push(humanoid, root_inv, composed, s, sdf)
		if push2 != Vector3.ZERO:
			_solve_arm(runtime, humanoid, composed, s, (hd.wrist as Vector3) + push2, hd.q, 1.0, ctx)
		_grip_fingers(runtime, humanoid, composed, s, def, w, sdf, dt)


# ---------------------------------------------------------------------------
# スタンドマイク (床に置く。台の底を足の高さにそろえ、マイクを口へ向ける。手が近づいたら棒・マイクをつかむ)

const MIC_TIP := 0.204    # スタンドのマイクの、支点から先 (網の上) までの長さ
const STAND_GAP := 0.10   # 口 (顔の中の点) とマイクの先の間。唇の 6cm ほど手前で止まる


func _apply_stand(runtime: Node3D, humanoid, composed: Dictionary, dt: float, tracked: Dictionary, def: Dictionary, ctx: Dictionary, w: float) -> void:
	var root_inv: Transform3D = ctx.root_inv
	var k: float = ctx.k
	var mouth: Vector3 = ctx.mouth
	var h_fwd: Vector3 = ctx.h_fwd
	var fwd_h := Vector3(h_fwd.x, 0.0, h_fwd.z)
	fwd_h = fwd_h.normalized() if fwd_h.length_squared() > 1e-4 else Vector3(0, 0, 1)
	var body_fwd := Vector3((ctx.fwd as Vector3).x, 0.0, (ctx.fwd as Vector3).z)
	body_fwd = body_fwd.normalized() if body_fwd.length_squared() > 1e-4 else Vector3(0, 0, 1)
	# 床の高さ = 足の骨の今の高さ - 立ったときの足の骨の高さ
	if _foot_rest_y < 0.0:
		_foot_rest_y = _rest_foot_height(humanoid, runtime)
	var floor_y := 0.0
	var feet: Array = []
	for b in ["leftFoot", "rightFoot"]:
		if humanoid.has_bone(b):
			feet.append(_pos(humanoid, root_inv, b))
	if not feet.is_empty():
		var lowest := 1e9
		var mid := Vector3.ZERO
		for p in feet:
			lowest = minf(lowest, (p as Vector3).y)
			mid += p
		floor_y = minf(lowest - _foot_rest_y, 0.0) if _foot_rest_y > 0.0 else 0.0
	# マイクの高さ: モデルの口に合わせる (自動) か、床からの高さを決める
	var sc := get_scale()
	var pivot_y := mouth.y - 0.12 * k if stand_auto else floor_y + stand_height - 0.07 * sc
	# 台の位置: マイクの先 (支点から MIC_TIP) が口の手前 STAND_GAP で止まる所
	var reach := MIC_TIP * sc + STAND_GAP * k
	var drop := mouth.y - pivot_y
	var horiz := sqrt(maxf(reach * reach - drop * drop, 0.0))
	horiz = maxf(horiz, 0.10 * k)
	var base_goal := Vector3(mouth.x, floor_y, mouth.z) + body_fwd * horiz
	if _stand_base == Vector3.INF:
		_stand_base = base_goal
	else:
		var a := 1.0 - exp(-dt * 4.0)
		_stand_base = _stand_base.lerp(base_goal, a)
		_stand_base.y = floor_y
	var pivot := Vector3(_stand_base.x, pivot_y, _stand_base.z)
	var mic_dir := (mouth - pivot).normalized()
	var pole_len := maxf(pivot.y - _stand_base.y, 0.3)
	if _node != null:
		_node.transform = Transform3D(Basis.looking_at(-body_fwd, Vector3.UP), _stand_base)
		var inst := _node.get_node_or_null("Prop")
		if inst != null:
			var pole := inst.get_node_or_null("Pole") as Node3D
			var head := inst.get_node_or_null("Head") as Node3D
			var base_n := inst.get_node_or_null("Base") as Node3D
			if base_n != null:
				base_n.scale = Vector3.ONE * sc
			if pole != null:
				pole.scale = Vector3(sc, pole_len, sc)
			if head != null:
				head.scale = Vector3.ONE * sc
				var inv_b := _node.transform.basis.inverse()
				head.position = Vector3(0, pole_len, 0)
				head.basis = (inv_b * _basis_yz(mic_dir, -body_fwd)).scaled(Vector3.ONE * sc)
	# 手: トラッキング中に棒やマイクに近づいたら、つかむ
	var pole_top := pivot
	var pole_low := Vector3(pivot.x, _stand_base.y + pole_len * 0.45, pivot.z)
	var mic_a := pivot + mic_dir * (0.03 * sc)
	var mic_b := pivot + mic_dir * (0.12 * sc)
	for s in ["left", "right"]:
		if not bool(tracked.get(s, false)) or not humanoid.has_bone(s + "Hand"):
			_pole_w[s] = 0.0
			continue
		var pl := _palm_local(humanoid, root_inv, s)
		var wr := _pos(humanoid, root_inv, s + "Hand")
		var q := _chain_rot(humanoid, composed, s + "Hand")
		var palm := wr + Basis(q) * pl
		var c_pole := _closest_seg(palm, pole_low, pole_top)
		var c_mic := _closest_seg(palm, mic_a, mic_b)
		var on_mic := palm.distance_to(c_mic) < palm.distance_to(c_pole)
		var c := c_mic if on_mic else c_pole
		var axis := mic_dir if on_mic else Vector3.UP
		var r := (0.019 if on_mic else 0.0105) * sc
		var d := palm.distance_to(c)
		# 近づくとつかみ (24cm から寄りはじめ 11cm でしっかり)、つかんだ後は 32cm まで放さない
		var far := 0.32 * k if float(_pole_w[s]) > 0.5 else 0.24 * k
		var goal_w := _ss(far, 0.11 * k, d)
		_pole_w[s] = lerpf(float(_pole_w[s]), goal_w, 1.0 - exp(-dt * 10.0))
		var pw: float = float(_pole_w[s]) * w
		if pw < 0.01:
			continue
		var toward := palm - c
		toward = toward - axis * toward.dot(axis)
		if toward.length_squared() < 1e-6:
			toward = -body_fwd
		# 棒の座標: Y が棒の向き、-Z が手の側
		var Bp := _basis_yz(axis, -toward.normalized())
		var grip := {"g": Vector3(0, 0, -r), "b": _hand_basis(s, Vector3(_sgn(s), 0, 0), Vector3(0, 0, 1))}
		var Pp := Transform3D(Bp, c)
		var hd := _hand_from_prop(Pp, grip, pl)
		_solve_arm(runtime, humanoid, composed, s, hd.wrist, hd.q, pw, ctx)
		# 指は、つかんだ棒 (またはマイクの柄) の円柱に沿わせる
		var inv_p := Pp.affine_inverse()
		var rr := r
		var cyl_sdf := func(p: Vector3) -> float:
			var l: Vector3 = inv_p * p
			return Vector2(l.x, l.z).length() - rr
		var push3 := _hand_push(humanoid, root_inv, composed, s, cyl_sdf)
		if push3 != Vector3.ZERO:
			_solve_arm(runtime, humanoid, composed, s, (hd.wrist as Vector3) + push3, hd.q, 1.0, ctx)
		_grip_fingers(runtime, humanoid, composed, s, def, pw, cyl_sdf, dt)


# ---------------------------------------------------------------------------
# アーム付きマイク (机に付けたアームの先のコンデンサーマイク)。手は使わない

const BOOM_POP := 0.082     # マイクの真ん中から、ポップガードの前の面まで (大きさ 1 のとき)
const BOOM_GAP := 0.12      # 口の点から、ポップガードまで (口の点は顔の 3〜4cm 内側)
const BOOM_DOWN := 18.0     # マイクを口より下に置く角度 (度)。顔が隠れにくいように
const BOOM_SIDE := 10.0     # アームの側へずらす角度 (度)
const BOOM_MOUNT := Vector3(0, -0.20, 0)  # マイクの中での、アームの先の位置
const BOOM_ARM1 := 0.46    # クランプ側の腕の長さ (大きさ 1 のとき)
const BOOM_ARM2 := 0.36    # マイク側の腕の長さ
const BOOM_BASE_SIDE := 0.26  # アームの付け根: マイクの受けから、アームの側へ
const BOOM_BASE_FWD := 0.30   # 手前へ
const BOOM_BASE_DOWN := 0.40  # 下へ


func _apply_boom(dt: float, ctx: Dictionary) -> void:
	if _node == null:
		return
	var k: float = ctx.k
	var sc := get_scale()
	# 口の位置はなめらかに追う (頭の小さな揺れでマイクが揺れないように)
	var mouth_now: Vector3 = ctx.mouth
	if _boom_mouth == Vector3.INF:
		_boom_mouth = mouth_now
	else:
		_boom_mouth = _boom_mouth.lerp(mouth_now, 1.0 - exp(-dt * 4.0))
	var mouth := _boom_mouth
	var fwd := Vector3((ctx.fwd as Vector3).x, 0.0, (ctx.fwd as Vector3).z)
	fwd = fwd.normalized() if fwd.length_squared() > 1e-4 else Vector3(0, 0, 1)
	var side_v := Vector3.UP.cross(fwd).normalized() * (1.0 if hand == "left" else -1.0)
	# 口から見たマイクの向き: 前から少し下・アームの側へ
	var dn := deg_to_rad(BOOM_DOWN)
	var sd := deg_to_rad(BOOM_SIDE)
	var dir := (fwd * cos(dn) * cos(sd) + side_v * cos(dn) * sin(sd) - Vector3.UP * sin(dn)).normalized()
	var mic_p := mouth + dir * (BOOM_GAP * k + BOOM_POP * sc)
	# マイクの前 (+Z) を口へ、上 (+Y) をだいたい上へ
	var mic_b := Basis.looking_at(dir, Vector3.UP)
	# アーム: 机のクランプからマイクの下の受けまで、肘を外・上へ出して曲げる
	var mount := mic_p + mic_b * (BOOM_MOUNT * sc)
	var L1 := BOOM_ARM1 * sc
	var L2 := BOOM_ARM2 * sc
	# 付け根は体の横よりも手前 (机の手前の縁) に置く。体の前をアームが横切って顔や胸を隠さないように
	var base := mount + side_v * (BOOM_BASE_SIDE * k) + fwd * (BOOM_BASE_FWD * k) - Vector3.UP * (BOOM_BASE_DOWN * k)
	var span := base.distance_to(mount)
	var span_max := (L1 + L2) * 0.97
	var span_min := absf(L1 - L2) * 1.05 + 0.01
	if span > span_max or span < span_min:
		span = clampf(span, span_min, span_max)
		base = mount + (base - mount).normalized() * span
	var n := (mount - base) / maxf(span, 1e-5)
	var pole := Vector3.UP + side_v * 0.35
	pole = pole - n * pole.dot(n)
	pole = pole.normalized() if pole.length_squared() > 1e-6 else side_v
	var cos_a := clampf((L1 * L1 + span * span - L2 * L2) / (2.0 * L1 * span), -1.0, 1.0)
	var elbow := base + (n * cos_a + pole * sqrt(1.0 - cos_a * cos_a)) * L1
	_node.transform = Transform3D.IDENTITY
	var inst := _node.get_node_or_null("Prop") as Node3D
	if inst == null:
		return
	inst.transform = Transform3D.IDENTITY
	var set_seg := func(nm: String, a: Vector3, b: Vector3) -> void:
		var nd := inst.get_node_or_null(nm) as Node3D
		if nd == null:
			return
		var v := b - a
		nd.transform = Transform3D(_basis_yz(v.normalized(), pole) * Basis.from_scale(Vector3(sc, v.length(), sc)), a)
	set_seg.call("Arm1", base, elbow)
	set_seg.call("Arm2", elbow, mount)
	var mic_n := inst.get_node_or_null("Mic") as Node3D
	if mic_n != null:
		mic_n.transform = Transform3D(mic_b * Basis.from_scale(Vector3.ONE * sc), mic_p)
	var clamp_n := inst.get_node_or_null("Clamp") as Node3D
	if clamp_n != null:
		# 机に留める金具は出さない (アームの付け根だけ)
		clamp_n.visible = false
	var elbow_n := inst.get_node_or_null("Elbow") as Node3D
	if elbow_n != null:
		# 関節の軸 (X) を、2 本の腕が作る面に垂直に
		var ax := (elbow - base).cross(mount - elbow)
		ax = ax.normalized() if ax.length_squared() > 1e-8 else side_v
		elbow_n.transform = Transform3D(Basis(ax, (mount - elbow).normalized().cross(ax).normalized(), (mount - elbow).normalized()).orthonormalized() * Basis.from_scale(Vector3.ONE * sc), elbow)


func _rest_foot_height(humanoid, runtime: Node3D) -> float:
	var skel: Skeleton3D = humanoid.skeleton
	var best := -1.0
	for b in ["leftFoot", "rightFoot"]:
		var i: int = humanoid.get_bone_idx(b)
		if i < 0:
			continue
		var p: Vector3 = runtime.global_transform.affine_inverse() * (skel.global_transform * skel.get_bone_global_rest(i).origin)
		best = p.y if best < 0.0 else minf(best, p.y)
	return best


static func _closest_seg(p: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-8), 0.0, 1.0)
	return a + ab * t


# ---------------------------------------------------------------------------
# 置く・なめらかにする

func _place(P: Transform3D) -> void:
	if _node == null:
		return
	_node.transform = P


func _smooth_transform(key: String, P: Transform3D, dt: float, speed: float) -> Transform3D:
	if not _smooth_p.has(key):
		_smooth_p[key] = P
		return P
	var prev: Transform3D = _smooth_p[key]
	var a := 1.0 - exp(-dt * speed) if dt > 0.0 else 1.0
	var out := _lerp_transform(prev, P, a)
	_smooth_p[key] = out
	return out


static func _lerp_transform(a: Transform3D, b: Transform3D, t: float) -> Transform3D:
	var qa := a.basis.orthonormalized().get_rotation_quaternion()
	var qb := b.basis.orthonormalized().get_rotation_quaternion()
	return Transform3D(Basis(qa.slerp(qb, t)), a.origin.lerp(b.origin, t))


# ---------------------------------------------------------------------------
# 腕の IK と指

## 肩から手首までを 2-Bone IK で wrist へ。手の向きを q_hand に。w で今の姿勢と混ぜる
func _solve_arm(runtime: Node3D, humanoid, composed: Dictionary, side: String, wrist_goal: Vector3, q_hand_goal: Quaternion, w: float, ctx: Dictionary) -> void:
	if w <= 0.001:
		return
	var root_inv: Transform3D = ctx.root_inv
	var up_name := side + "UpperArm"
	var lo_name := side + "LowerArm"
	var hd_name := side + "Hand"
	var sh := _pos(humanoid, root_inv, up_name)
	var el := _pos(humanoid, root_inv, lo_name)
	var wr := _pos(humanoid, root_inv, hd_name)
	var lu := sh.distance_to(el)
	var ll := el.distance_to(wr)
	if lu < 0.03 or ll < 0.03:
		return
	var q_parent := _chain_rot(humanoid, composed, side + "Shoulder") if humanoid.has_bone(side + "Shoulder") else _chain_rot(humanoid, composed, "upperChest")
	if not humanoid.has_bone(side + "Shoulder"):
		q_parent = Quaternion.IDENTITY
		for b in ["hips", "spine", "chest", "upperChest"]:
			if composed.has(b):
				q_parent = (q_parent * (composed[b] as Quaternion)).normalized()
	var q_up_w: Quaternion = (q_parent * (composed.get(up_name, Quaternion.IDENTITY) as Quaternion)).normalized()
	var q_lo_w: Quaternion = (q_up_w * (composed.get(lo_name, Quaternion.IDENTITY) as Quaternion)).normalized()
	var q_hd_w: Quaternion = (q_lo_w * (composed.get(hd_name, Quaternion.IDENTITY) as Quaternion)).normalized()

	var goal := wr.lerp(wrist_goal, w)
	var rel := goal - sh
	var dist := clampf(rel.length(), maxf(0.05, absf(lu - ll) + 0.01), (lu + ll) * 0.999)
	var n := rel.normalized() if rel.length_squared() > 1e-8 else (el - sh).normalized()
	# 肘の向き: 今の肘の向きを基にし、体の外・下へ少し寄せて、ねじれの反転を防ぐ
	var sign_v := _sgn(side)
	var pole := (el - sh) + (ctx.left as Vector3) * (sign_v * 0.15 * lu) - (ctx.up as Vector3) * (0.25 * lu)
	var b := pole - n * pole.dot(n)
	if b.length_squared() < 1e-6:
		b = Vector3(sign_v * 0.3, -1.0, -0.2) - n * n.dot(Vector3(sign_v * 0.3, -1.0, -0.2))
	b = b.normalized()
	var cos_a := clampf((lu * lu + dist * dist - ll * ll) / (2.0 * lu * dist), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var new_el := sh + n * (cos_a * lu) + b * (sin_a * lu)
	var new_wr := sh + n * dist
	var dq_u := _arc(el - sh, new_el - sh)
	var dq_l := _arc(wr - el, new_wr - new_el)
	var new_up_w := (dq_u * q_up_w).normalized()
	var new_lo_w := (dq_l * q_lo_w).normalized()
	var new_hd_w := q_hd_w.slerp(q_hand_goal, w).normalized()
	var up_local := (q_parent.inverse() * new_up_w).normalized()
	var lo_local := (new_up_w.inverse() * new_lo_w).normalized()
	var hd_local := (new_lo_w.inverse() * new_hd_w).normalized()
	composed[up_name] = up_local
	composed[lo_name] = lo_local
	composed[hd_name] = hd_local
	humanoid.set_normalized_bone_rotation(up_name, up_local)
	humanoid.set_normalized_bone_rotation(lo_name, lo_local)
	humanoid.set_normalized_bone_rotation(hd_name, hd_local)


const FINGERS := ["Index", "Middle", "Ring", "Little"]


## 握りの形に指を曲げる (トラッキングの指より優先)
func _apply_fingers(humanoid, composed: Dictionary, side: String, def: Dictionary, w: float) -> void:
	if w <= 0.001:
		return
	var f := _sgn(side)
	var a := float(def.get("curl", 1.0))
	var z_axis := Vector3(0, 0, 1)
	var spread := {"Index": 0.06, "Middle": 0.0, "Ring": -0.05, "Little": -0.11}
	for fn in FINGERS:
		var mult := {"Index": 0.92, "Middle": 1.0, "Ring": 1.04, "Little": 1.08}[fn] as float
		var cj: Array = def.get("curl_j", [0.95, 1.1, 0.75])
		var parts := [[side + fn + "Proximal", cj[0]], [side + fn + "Intermediate", cj[1]], [side + fn + "Distal", cj[2]]]
		for pi in parts.size():
			var bname: String = parts[pi][0]
			if not humanoid.has_bone(bname):
				continue
			var ang: float = a * float(parts[pi][1]) * mult
			var q := Quaternion(z_axis, -f * ang)
			if pi == 0:
				q = (Quaternion(Vector3.UP, f * float(spread[fn])) * q).normalized()
			var cur: Quaternion = composed.get(bname, Quaternion.IDENTITY)
			var out := cur.slerp(q, w).normalized()
			composed[bname] = out
			humanoid.set_normalized_bone_rotation(bname, out)
	# 親指: 手のひらの側へ曲げる (軸は親指の向きと手のひらの向きから)
	var th: Array = def.get("thumb", [0.4, 0.4, 0.3])
	var axis := Vector3(0.8, 0.0, -0.6 * f).normalized()
	var names := [side + "ThumbMetacarpal", side + "ThumbProximal", side + "ThumbDistal"]
	for i in names.size():
		var bname2: String = names[i]
		if not humanoid.has_bone(bname2):
			continue
		var q2 := Quaternion(axis, float(th[i]))
		if i == 0:
			# 付け根を手のひらの面の中で回す。負の値で指と反対へ開き、筒を親指と他の指で向かい合って挟む
			q2 = (Quaternion(Vector3.UP, f * float(def.get("thumb_yaw", 0.0))) * q2).normalized()
		var cur2: Quaternion = composed.get(bname2, Quaternion.IDENTITY)
		var out2 := cur2.slerp(q2, w).normalized()
		composed[bname2] = out2
		humanoid.set_normalized_bone_rotation(bname2, out2)


# ---------------------------------------------------------------------------
# 指を小物の面に沿わせる
#
# 指の関節を付け根から順に、その先 (まっすぐ伸ばしたまま) が小物の面に触れる所まで曲げる。
# 触れなければ、握りの形 (def の curl) まで曲げる。小物の形は距離関数 (面から外へ +、中へ -) で表す。
# こうすると、小物の太さや手の大きさが違っても、指が面にめり込まずに囲い込む。

const WRAP_RANGE := [[-0.15, 1.6], [0.0, 1.85], [0.0, 1.45]]   # 指の関節を曲げられる範囲 (付け根・中・先)
const THUMB_RANGE := [[-0.4, 1.5], [-0.15, 1.25], [0.0, 1.3]]  # 親指
const WRAP_STEP := 0.16


## 握りの形に指を合わせる。sdf があれば面に沿わせ、なければ決まった角度に曲げる
func _grip_fingers(runtime: Node3D, humanoid, composed: Dictionary, side: String, def: Dictionary, w: float, sdf: Callable, dt: float) -> void:
	if w <= 0.001:
		return
	if not sdf.is_valid():
		_apply_fingers(humanoid, composed, side, def, w)
		return
	var root_inv := runtime.global_transform.affine_inverse()
	var f := _sgn(side)
	var q_hand := _chain_rot(humanoid, composed, side + "Hand")
	var hand_len := 0.085
	if humanoid.has_bone(side + "MiddleProximal"):
		hand_len = clampf(_pos(humanoid, root_inv, side + "Hand").distance_to(_pos(humanoid, root_inv, side + "MiddleProximal")), 0.04, 0.14)
	var thick := 0.10 * hand_len   # 指の骨から皮膚の面まで
	var a := float(def.get("curl", 1.0))
	var cj: Array = def.get("curl_j", [0.95, 1.1, 0.75])
	var spread := {"Index": 0.06, "Middle": 0.0, "Ring": -0.05, "Little": -0.11}
	var mult := {"Index": 0.92, "Middle": 1.0, "Ring": 1.04, "Little": 1.08}
	var z_axis := Vector3(0, 0, 1)
	var smooth := 1.0 - exp(-dt * 20.0) if dt > 0.0 else 1.0
	for fn in FINGERS:
		var names := [side + fn + "Proximal", side + fn + "Intermediate", side + fn + "Distal"]
		var offs := _finger_offsets(runtime, humanoid, names, 0.8)
		if offs.is_empty():
			continue
		var pre := [Quaternion(Vector3.UP, f * float(spread[fn])), Quaternion.IDENTITY, Quaternion.IDENTITY]
		var m: float = mult[fn]
		var defaults := [a * float(cj[0]) * m, a * float(cj[1]) * m, a * float(cj[2]) * m]
		var angs := _wrap_chain(q_hand, _pos(humanoid, root_inv, names[0]), offs, pre, z_axis, -f, defaults, WRAP_RANGE, sdf, thick)
		for i in 3:
			var ang := _smooth_angle(names[i], angs[i], smooth)
			_set_finger(humanoid, composed, names[i], (pre[i] as Quaternion) * Quaternion(z_axis, -f * ang), w)
	# 親指: 付け根を手のひらの面の中で回して (thumb_yaw) 指と向かい合わせ、そこから手のひらの側へ曲げて面に沿わせる
	var tnames := [side + "ThumbMetacarpal", side + "ThumbProximal", side + "ThumbDistal"]
	var toffs := _finger_offsets(runtime, humanoid, tnames, 0.9)
	if toffs.is_empty():
		return
	var th: Array = def.get("thumb", [0.4, 0.4, 0.3])
	var t_axis := Vector3(0.8, 0.0, -0.6 * f).normalized()
	var yaw := float(def.get("thumb_yaw", 0.0))
	var tdef := [float(th[0]), float(th[1]), float(th[2])]
	var trange: Array = THUMB_RANGE
	var tp0 := _pos(humanoid, root_inv, tnames[0])
	if def.has("thumb_target") and _node != null:
		# 親指の先を、前の面の決まった所 (スティック・ボタンの所) へ向ける。付け根の開きと曲げを探し、先は面に沿わせる
		var sol := _aim_thumb(side, def, q_hand, tp0, toffs, t_axis, tdef, sdf, thick)
		yaw = sol.x
		tdef[0] = sol.y
		trange = [[sol.y, sol.y], THUMB_RANGE[1], THUMB_RANGE[2]]
	var tpre := [Quaternion(Vector3.UP, f * yaw), Quaternion.IDENTITY, Quaternion.IDENTITY]
	var tangs := _wrap_chain(q_hand, tp0, toffs, tpre, t_axis, 1.0, tdef, trange, sdf, thick)
	for i in 3:
		var ang2 := _smooth_angle(tnames[i], tangs[i], smooth)
		_set_finger(humanoid, composed, tnames[i], (tpre[i] as Quaternion) * Quaternion(t_axis, ang2), w)


## 手のひらの面と指の付け根の関節が、小物の面から外に出るための動き (手を動かす向き。沈んでいなければ 0)
func _hand_push(humanoid, root_inv: Transform3D, composed: Dictionary, side: String, sdf: Callable) -> Vector3:
	if not sdf.is_valid():
		return Vector3.ZERO
	var wr := _pos(humanoid, root_inv, side + "Hand")
	var hand_len := 0.085
	if humanoid.has_bone(side + "MiddleProximal"):
		hand_len = clampf(wr.distance_to(_pos(humanoid, root_inv, side + "MiddleProximal")), 0.04, 0.14)
	var thick := 0.10 * hand_len
	var q := _chain_rot(humanoid, composed, side + "Hand")
	# [点, 面から離したい距離]
	var pts := [[wr + Basis(q) * _palm_local(humanoid, root_inv, side), 0.002]]
	for fn in FINGERS:
		if humanoid.has_bone(side + fn + "Proximal"):
			var pp := _pos(humanoid, root_inv, side + fn + "Proximal")
			pts.append([pp, thick])
			if humanoid.has_bone(side + fn + "Intermediate"):
				# 付け根の骨の中ほど (前のフレームの曲げのまま)。骨が面の角をまたいで沈むのを防ぐ
				pts.append([pp.lerp(_pos(humanoid, root_inv, side + fn + "Intermediate"), 0.5), thick * 0.9])
	if humanoid.has_bone(side + "ThumbMetacarpal"):
		pts.append([_pos(humanoid, root_inv, side + "ThumbMetacarpal"), thick * 0.8])
	if humanoid.has_bone(side + "ThumbProximal"):
		pts.append([_pos(humanoid, root_inv, side + "ThumbProximal"), thick * 0.8])
	var push := Vector3.ZERO
	for _it in 8:
		var worst := 0.0
		var dir := Vector3.ZERO
		for e in pts:
			var p: Vector3 = (e[0] as Vector3) + push
			var d := float(sdf.call(p))
			var lack: float = float(e[1]) - d
			if lack > worst:
				var h := 0.002
				var g := Vector3(float(sdf.call(p + Vector3(h, 0, 0))) - float(sdf.call(p - Vector3(h, 0, 0))),
					float(sdf.call(p + Vector3(0, h, 0))) - float(sdf.call(p - Vector3(0, h, 0))),
					float(sdf.call(p + Vector3(0, 0, h))) - float(sdf.call(p - Vector3(0, 0, h))))
				if g.length_squared() > 1e-12:
					worst = lack
					dir = g.normalized()
		if worst < 0.0005:
			break
		push += dir * worst
	return push.limit_length(0.05)


var _thumb_sol := {}   # 親指の付け根の開きと曲げ (前の答えから少しずつ探す)


## 親指の付け根の開き (yaw) と曲げを、親指の先が def.thumb_target (小物の前の面の点) に近づくように選ぶ。
## 親指が面にめり込む向きは選ばない。前のフレームの答えの近くだけを探して、毎フレームの手間を抑える
func _aim_thumb(side: String, def: Dictionary, q_hand: Quaternion, p0: Vector3, offs: Array, axis: Vector3,
		tdef: Array, sdf: Callable, thick: float) -> Vector2:
	var f := _sgn(side)
	var tt: Vector2 = (def.thumb_target as Dictionary)[side]
	# 目当ての点: 小物の前 (+Z) から面まで下りて、皮膚の厚み分だけ手前
	var P := _node.transform
	var target := P * Vector3(tt.x, tt.y, 0.06)
	var step_v := P.basis * Vector3(0, 0, -0.002)
	for _i in 60:
		if float(sdf.call(target)) < thick:
			break
		target += step_v
	var cost := func(v: Vector2) -> float:
		var r := q_hand
		var p := p0
		var c := 0.0
		var angs := [v.y, float(tdef[1]), float(tdef[2])]
		for i in 3:
			var pre := Quaternion(Vector3.UP, f * v.x) if i == 0 else Quaternion.IDENTITY
			r = r * pre * Quaternion(axis, float(angs[i]))
			var q: Vector3 = p + r * (offs[i] as Vector3)
			for pt in [p.lerp(q, 0.5), q]:
				var lack := thick * 0.9 - float(sdf.call(pt))
				if lack > 0.0:
					c += lack * 20.0
			p = q
		return c + p.distance_to(target)
	var best: Vector2
	var best_c := INF
	if _thumb_sol.has(side):
		best = _thumb_sol[side]
		best_c = cost.call(best)
		for _round in 2:
			var cur := best
			for dy in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					var v := cur + Vector2(dx, dy) * 0.06
					v = Vector2(clampf(v.x, -1.5, 2.2), clampf(v.y, THUMB_RANGE[0][0], THUMB_RANGE[0][1]))
					var c := float(cost.call(v))
					if c < best_c:
						best_c = c
						best = v
	if best_c > 0.02:
		# 前の答えの近くに良い所がない (手が動いた・持ち始め): 全体を探し直す
		for ix in 19:
			for iy in 10:
				var v := Vector2(-1.5 + ix * 0.2, lerpf(THUMB_RANGE[0][0], THUMB_RANGE[0][1], iy / 9.0))
				var c := float(cost.call(v))
				if c < best_c:
					best_c = c
					best = v
	_thumb_sol[side] = best
	return best


func _smooth_angle(key: String, ang: float, a: float) -> float:
	var prev: float = float(_wrap_prev.get(key, ang))
	var out := lerpf(prev, ang, a)
	_wrap_prev[key] = out
	return out


func _set_finger(humanoid, composed: Dictionary, bname: String, q: Quaternion, w: float) -> void:
	var cur: Quaternion = composed.get(bname, Quaternion.IDENTITY)
	var out := cur.slerp(q.normalized(), w).normalized()
	composed[bname] = out
	humanoid.set_normalized_bone_rotation(bname, out)


## 指の 3 つの骨の、立った姿勢での「骨の根元から次の根元まで」(最後は指先までの見込み)。モデルの中の向きで
func _finger_offsets(runtime: Node3D, humanoid, names: Array, tip_ratio: float) -> Array:
	var skel: Skeleton3D = humanoid.skeleton
	var key := "%d|%s" % [skel.get_instance_id(), names[0]]
	if _finger_rest.has(key):
		return _finger_rest[key]
	var pts := []
	var xf := runtime.global_transform.affine_inverse() * skel.global_transform
	for n in names:
		var i: int = humanoid.get_bone_idx(n)
		if i < 0:
			_finger_rest[key] = []
			return []
		pts.append(xf * skel.get_bone_global_rest(i).origin)
	var o1: Vector3 = pts[1] - pts[0]
	var o2: Vector3 = pts[2] - pts[1]
	var out := [o1, o2, o2 * tip_ratio]
	_finger_rest[key] = out
	return out


## 指 1 本の 3 つの関節の曲げを、付け根から順に決める
static func _wrap_chain(q_hand: Quaternion, p0: Vector3, offs: Array, pre: Array, axis: Vector3, sgn: float,
		defaults: Array, ranges: Array, sdf: Callable, thick: float) -> Array:
	var angs := [0.0, 0.0, 0.0]
	for j in 3:
		var lo: float = ranges[j][0]
		var hi: float = ranges[j][1]
		var dflt := clampf(float(defaults[j]), lo, hi)
		angs[j] = lo
		var gap0 := _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick)
		if gap0 < 0.0:
			# どの角度でも、まっすぐ伸ばした先が面に掛かる: この関節の骨だけで見て、面から出る角度のうち
			# 握りの形にいちばん近いものにする (その先の関節はこのあと曲げて面に沿わせる)
			var best := lo
			var best_g := -INF
			var best_ok := INF
			var x := lo
			while x <= hi + 1e-4:
				angs[j] = x
				var g := _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick, true)
				if g >= 0.0 and absf(x - dflt) < best_ok:
					best_ok = absf(x - dflt)
					best = x
				elif best_ok == INF and g > best_g:
					best_g = g
					best = x
				x += WRAP_STEP
			angs[j] = best
			continue
		var ok := lo
		var hit := false
		var x2 := lo
		while x2 < hi - 1e-4:
			var nx := minf(x2 + WRAP_STEP, hi)
			angs[j] = nx
			if _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick) < 0.0:
				# 触れた: 間を詰める
				var bad := nx
				ok = x2
				for _i in 4:
					var mid := (ok + bad) * 0.5
					angs[j] = mid
					if _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick) < 0.0:
						bad = mid
					else:
						ok = mid
				hit = true
				break
			x2 = nx
		# 触れたらそこで止め、触れなければ握りの形まで曲げる
		angs[j] = ok if hit else dflt
	return angs


## 関節 j から先の指と、面との隙間 (いちばん近い所。皮膚の厚み thick を引いたもの)
static func _chain_gap(q_hand: Quaternion, p0: Vector3, offs: Array, pre: Array, axis: Vector3, sgn: float,
		angs: Array, j: int, sdf: Callable, thick: float, only_j := false) -> float:
	var r := q_hand
	var p := p0
	var gap := INF
	for i in 3:
		r = r * (pre[i] as Quaternion) * Quaternion(axis, sgn * float(angs[i]))
		var q: Vector3 = p + r * (offs[i] as Vector3)
		if i == j or (i > j and not only_j):
			gap = minf(gap, minf(float(sdf.call(p.lerp(q, 0.5))), float(sdf.call(q))))
		p = q
	return gap - thick


## 今の小物の形の距離関数 (モデルの中の点 → 面までの距離 m)。形がなければ無効な Callable
func _node_sdf() -> Callable:
	if _node == null:
		return Callable()
	var inst := _node.get_node_or_null("Prop") as Node3D
	if inst == null:
		return Callable()
	if _shape_id != prop_id:
		_shape = _build_shape(PROPS.get(prop_id, {}), inst)
		_shape_id = prop_id
	if _shape.is_empty():
		return Callable()
	var sc := get_scale()
	# 小物の中の座標 (大きさ 1 のとき) へ。横持ちのスマホは inst が回っている
	var inst_xf := Transform3D(inst.transform.basis.orthonormalized() * Basis.from_scale(Vector3.ONE * sc), inst.transform.origin)
	var inv := (_node.transform * inst_xf).affine_inverse()
	var shp := _shape
	return func(p: Vector3) -> float: return _shape_sd(shp, inv * p) * sc


func _build_shape(def: Dictionary, inst: Node3D) -> Dictionary:
	match str(def.get("grip", "")):
		"cylinder":
			return _lathe_shape(inst)
		"phone", "phone2":
			return {"type": "box", "half": Vector3(0.0715, 0.1505, 0.0082) * 0.5, "rad": 0.0038}
		"pad":
			_ensure_pad_grid()
			return {"type": "pad"}
	return {}


## 回転体 (マイク・コップ・缶) の形: 高さごとの半径を、モデルの頂点から作る
func _lathe_shape(inst: Node3D) -> Dictionary:
	var bins := {}
	var y_lo := INF
	var y_hi := -INF
	var inv := inst.global_transform.affine_inverse()
	var step := 0.002
	var r_max := 0.0
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		var xf: Transform3D = inv * m.global_transform
		for si in m.mesh.get_surface_count():
			for v in m.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]:
				var p: Vector3 = xf * v
				var b := int(floor(p.y / step))
				var r := Vector2(p.x, p.z).length()
				bins[b] = maxf(float(bins.get(b, 0.0)), r)
				y_lo = minf(y_lo, p.y)
				y_hi = maxf(y_hi, p.y)
				r_max = maxf(r_max, r)
	if bins.is_empty():
		return {}
	var b0 := int(floor(y_lo / step))
	var b1 := int(floor(y_hi / step))
	var radii := PackedFloat32Array()
	radii.resize(b1 - b0 + 1)
	# 細い段 (ふたの真ん中だけの段など) は穴とみなし、上下の段の間を直線で結ぶ
	var known := []
	for b in range(b0, b1 + 1):
		if float(bins.get(b, 0.0)) >= r_max * 0.45:
			known.append(b)
	for b in range(b0, b1 + 1):
		var lo_b := -1
		var hi_b := -1
		for kb in known:
			if kb <= b:
				lo_b = kb
			elif hi_b < 0:
				hi_b = kb
		var r2 := 0.0
		if lo_b >= 0 and hi_b >= 0 and hi_b != lo_b:
			r2 = lerpf(float(bins[lo_b]), float(bins[hi_b]), float(b - lo_b) / float(hi_b - lo_b))
		elif lo_b >= 0:
			r2 = float(bins[lo_b])
		elif hi_b >= 0:
			r2 = float(bins[hi_b])
		radii[b - b0] = r2
	return {"type": "lathe", "y0": b0 * step, "step": step, "radii": radii, "y_lo": y_lo, "y_hi": y_hi}


static func _shape_sd(shp: Dictionary, p: Vector3) -> float:
	match str(shp.get("type", "")):
		"lathe":
			var radii: PackedFloat32Array = shp.radii
			var fi := clampf((p.y - float(shp.y0)) / float(shp.step) - 0.5, 0.0, float(radii.size() - 1))
			var i0 := int(fi)
			var i1 := mini(i0 + 1, radii.size() - 1)
			var r := lerpf(radii[i0], radii[i1], fi - i0)
			var d_r := Vector2(p.x, p.z).length() - r
			var d_y := maxf(float(shp.y_lo) - p.y, p.y - float(shp.y_hi))
			return minf(maxf(d_r, d_y), 0.0) + Vector2(maxf(d_r, 0.0), maxf(d_y, 0.0)).length()
		"box":
			return _round_box(p, Vector3.ZERO, shp.half, float(shp.rad))
		"pad":
			return _pad_sd(p)
	return INF


# ---- コントローラーの形 (tools/props/controller_sdf.py の本体の形と同じ式。くぼみ・トリガーは省く)

const PAD_LO := Vector3(-0.095, -0.085, -0.05)
const PAD_HI := Vector3(0.095, 0.062, 0.034)
const PAD_STEP := 0.004


static func _pad_dims() -> Vector3i:
	var n := ((PAD_HI - PAD_LO) / PAD_STEP).ceil() + Vector3.ONE
	return Vector3i(int(n.x), int(n.y), int(n.z))


static func _ensure_pad_grid() -> void:
	if not _pad_grid.is_empty():
		return
	var n := _pad_dims()
	var g := PackedFloat32Array()
	g.resize(n.x * n.y * n.z)
	for iz in n.z:
		for iy in n.y:
			for ix in n.x:
				g[(iz * n.y + iy) * n.x + ix] = _pad_body(PAD_LO + Vector3(ix, iy, iz) * PAD_STEP)
	_pad_grid = g


static func _pad_sd(p: Vector3) -> float:
	var outside := _round_box(p, (PAD_LO + PAD_HI) * 0.5, (PAD_HI - PAD_LO) * 0.5, 0.0)
	if outside > -PAD_STEP:
		return maxf(outside, 0.0) + PAD_STEP
	var n := _pad_dims()
	var u := (p - PAD_LO) / PAD_STEP
	var ix := clampi(int(u.x), 0, n.x - 2)
	var iy := clampi(int(u.y), 0, n.y - 2)
	var iz := clampi(int(u.z), 0, n.z - 2)
	var fx := u.x - ix
	var fy := u.y - iy
	var fz := u.z - iz
	var g := _pad_grid
	var i000 := (iz * n.y + iy) * n.x + ix
	var i010 := i000 + n.x
	var i001 := i000 + n.x * n.y
	var i011 := i001 + n.x
	var c00 := lerpf(g[i000], g[i000 + 1], fx)
	var c10 := lerpf(g[i010], g[i010 + 1], fx)
	var c01 := lerpf(g[i001], g[i001 + 1], fx)
	var c11 := lerpf(g[i011], g[i011 + 1], fx)
	return lerpf(lerpf(c00, c10, fy), lerpf(c01, c11, fy), fz)


static func _pad_body(p: Vector3) -> float:
	var d := _round_box(p, Vector3(0.0, 0.010, -0.002), Vector3(0.034, 0.024, 0.0165), 0.012)
	for s in [-1.0, 1.0]:
		d = _smin(d, _ellipsoid(p, Vector3(s * 0.041, 0.0095, -0.0035), Vector3(0.0365, 0.0300, 0.0215)), 0.016)
	for s in [-1.0, 1.0]:
		var g := _round_cone(Vector3(p.x, p.y, p.z * 1.05), Vector3(s * 0.044, -0.004, -0.010), Vector3(s * 0.0600, -0.050, -0.022), 0.0250, 0.0205)
		d = _smin(d, g, 0.020)
	d = _smax(d, -_ellipsoid(p, Vector3(0.0, -0.043, -0.004), Vector3(0.031, 0.030, 0.07)), 0.012)
	var x := p.x
	var y := p.y
	var face := p.z - (0.0165 - 1.15 * x * x - 1.0 * (y - 0.012) * (y - 0.012) + 0.9 * pow(maxf(-0.018 - y, 0.0), 1.5) * 6.0)
	d = _smax(d, face, 0.006)
	var back := -(p.z + 0.0215 + 0.9 * x * x + 1.1 * (y - 0.012) * (y - 0.012) + 0.55 * maxf(-0.004 - y, 0.0))
	return _smax(d, back, 0.016)


static func _smin(a: float, b: float, k: float) -> float:
	var h := clampf(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
	return b * (1.0 - h) + a * h - k * h * (1.0 - h)


static func _smax(a: float, b: float, k: float) -> float:
	return -_smin(-a, -b, k)


static func _ellipsoid(p: Vector3, c: Vector3, r: Vector3) -> float:
	var q := (p - c) / r
	var k0 := q.length()
	var k1 := (q / r).length()
	return k0 * (k0 - 1.0) / maxf(k1, 1e-9)


static func _round_box(p: Vector3, c: Vector3, half: Vector3, rad: float) -> float:
	var q := (p - c).abs() - half + Vector3.ONE * rad
	return Vector3(maxf(q.x, 0.0), maxf(q.y, 0.0), maxf(q.z, 0.0)).length() + minf(maxf(q.x, maxf(q.y, q.z)), 0.0) - rad


static func _round_cone(p: Vector3, a: Vector3, b: Vector3, r1: float, r2: float) -> float:
	var ba := b - a
	var l2 := ba.dot(ba)
	var rr := r1 - r2
	var a2 := l2 - rr * rr
	var il2 := 1.0 / l2
	var pa := p - a
	var y := pa.dot(ba)
	var z := y - l2
	var v := pa * l2 - ba * y
	var x2 := v.dot(v)
	var y2 := y * y * l2
	var z2 := z * z * l2
	var k := signf(rr) * rr * rr * x2
	if signf(z) * a2 * z2 > k:
		return sqrt(x2 + z2) * il2 - r2
	if signf(y) * a2 * y2 < k:
		return sqrt(x2 + y2) * il2 - r1
	return (sqrt(maxf(x2 * a2 * il2, 0.0)) + y * rr) * il2 - r1
