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
		"curl": 1.25, "thumb": [0.55, 0.90, 0.80], "aim": "mouth", "palm_at": Vector2(0.85, 0.16)},
	"phone": {"name": "スマホ (片手)", "scene": "res://assets/props/phone.glb", "kind": "single", "grip": "phone",
		"curl": 0.95, "curl_j": [0.35, 0.75, 0.65], "thumb": [0.25, 0.25, 0.2], "aim": "eyes",
		"palm_at": Vector2(0.75, 0.16), "slide": Vector3(1, 0, 0), "thumb_pad": true, "thumb_open": 75.0, "thumb_relax": [0.20, 0.15],
		"thumb_target": {"left": Vector2(-0.010, -0.006), "right": Vector2(0.010, -0.006)}},
	"phone2": {"name": "スマホ (両手・横持ち)", "scene": "res://assets/props/phone.glb", "kind": "two", "grip": "phone2", "landscape": true,
		"curl": 0.75, "thumb": [0.45, 0.7, 0.6],
		"thumb_target": {"left": Vector2(-0.045, 0.004), "right": Vector2(0.045, 0.004)}, "slide": Vector3(1, 0, 0),
		"thumb_open": 50.0, "thumb_twist": 80.0, "thumb_pad": true, "thumb_relax": [0.3, 0.2]},
	"controller": {"name": "ゲームのコントローラー", "scene": "res://assets/props/controller.glb", "kind": "two", "grip": "pad",
		"curl": 0.95, "curl_j": [0.85, 0.95, 0.55], "thumb": [0.45, 0.45, 0.35],
		"palm_at": Vector2(0.68, 0.18), "thumb_pad": true, "thumb_open": 68.0, "thumb_relax": [0.20, 0.15],
		"thumb_yaw": [-0.65, 0.70], "thumb_meta": [-0.20, 1.20], "thumb_roll": [-1.40, 0.60],
		"thumb_prox": [0.0, 0.95], "thumb_dist": [0.0, 1.05],
		"thumb_target": {"left": Vector2(-0.041, 0.005), "right": Vector2(0.036, 0.004)}},
	"coffee": {"name": "コーヒー", "scene": "res://assets/props/coffee.glb", "kind": "single", "grip": "cylinder", "r": 0.038, "gy": -0.005,
		"curl": 0.85, "curl_j": [0.92, 0.90, 0.72], "thumb": [0.9, 0.80, 0.72], "palm_at": Vector2(0.75, 0.16), "aim": "upright", "top": 0.076},
	"can": {"name": "缶", "scene": "res://assets/props/can.glb", "kind": "single", "grip": "cylinder", "r": 0.033, "gy": -0.005,
		"curl": 0.95, "curl_j": [0.92, 0.90, 0.72], "thumb": [0.9, 0.80, 0.72], "palm_at": Vector2(0.75, 0.16), "aim": "upright", "top": 0.064},
	"glass": {"name": "コップ", "scene": "res://assets/props/glass.glb", "kind": "single", "grip": "cylinder", "r": 0.036, "gy": -0.008,
		"curl": 0.9, "curl_j": [0.92, 0.90, 0.72], "thumb": [0.9, 0.80, 0.72], "palm_at": Vector2(0.75, 0.16), "aim": "upright", "top": 0.054},
	"stand_mic": {"name": "スタンドマイク", "scene": "res://assets/props/stand_mic.glb", "kind": "stand",
		"curl": 1.3, "thumb": [0.55, 0.90, 0.80], "palm_at": Vector2(0.88, 0.14)},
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
var _pole_grab := {"left": false, "right": false}
var _pole_mode := {"left": "pole", "right": "pole"}
var _mouth_fwd := -1.0      # 頭の骨から口の点までの前への距離 (モデルの顔から測る)
var _shape := {}            # 今の小物の形 (指を面に沿わせるのに使う)
var _shape_id := ""
var _finger_rest := {}      # 指の骨の、立ったときの長さと向き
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
		_pole_w = {"left": 0.0, "right": 0.0}
		_pole_grab = {"left": false, "right": false}
		_pole_mode = {"left": "pole", "right": "pole"}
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
	_boom_pts = []
	if _node != null and is_instance_valid(_node):
		_node.queue_free()
	_node = null
	_node_id = ""


# ---------------------------------------------------------------------------
## 毎フレーム、トラッキング・アニメーション・めり込み回避のあとに呼ぶ。
## tracked: {"left": bool, "right": bool} その腕がトラッキングで動いているか
func apply(runtime: Node3D, humanoid, composed_bones: Dictionary, dt: float, tracked: Dictionary) -> void:
	_pin.clear()
	if humanoid == null or humanoid.skeleton == null:
		return
	# 持ち替え・放すときの重み
	var goal := 1.0 if _target_id == prop_id and prop_id != "" else 0.0
	weight = move_toward(weight, goal, dt / 0.35)
	if weight <= 0.0 and _target_id != prop_id:
		prop_id = _target_id
		clear_node()
		if prop_id == "":
			_pole_w = {"left": 0.0, "right": 0.0}
			_pole_grab = {"left": false, "right": false}
			_pole_mode = {"left": "pole", "right": "pole"}
			return
	if prop_id == "" or not PROPS.has(prop_id):
		return
	var def: Dictionary = PROPS[prop_id]
	_ensure_node(runtime, def)
	if _node != null:
		_update_look()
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
		_apply_boom(dt, ctx, runtime, humanoid)
	if _node != null:
		_node.visible = weight > (0.25 if kind in ["single", "two"] else 0.02)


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
					out.albedo_color = drink_color
					if drink_color.a < 0.999:
						# 半透明・透明の飲み物。コップの壁より先に描いて、壁越しに透けて見えるようにする
						out.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
						out.render_priority = -1
					else:
						out.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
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
			var ty := 0.32 if r >= 0.03 else 0.0
			var F := Vector3(f, ty, 0.0).normalized()
			return {"g": Vector3(0, float(def.get("gy", 0.0)), -r), "b": _hand_basis(side, F, Vector3(0, 0, 1))}
		"phone":
			# 手のひらは背面の、親指の側の縁の近く。指は背面を横切り、反対の縁に掛かる
			return {"g": Vector3(-f * 0.026, -0.024, -0.0065), "b": _hand_basis(side, Vector3(f * 0.92, 0.22, 0.0), Vector3(0, 0, 1))}
		"pad":
			# グリップ下部のくびれ付近に手のひらを当て、中指・薬指・小指がグリップ下部へ回り込み、親指は前の面 (スティック・ボタン) へ届く
			var sc := get_scale()
			var gy := -0.024
			var gz := -0.011
			var F := Vector3(f * 0.62, -0.12, -0.78)
			var N := Vector3(f * 0.72, 0.22, 0.66)
			if sc < 1.0:
				var u := clampf((1.0 - sc) / 0.5, 0.0, 1.0)
				gy = lerpf(-0.024, -0.010, u)
				gz = lerpf(-0.011, -0.008, u)
			elif sc > 1.0:
				var u2 := clampf((sc - 1.0) / 0.6, 0.0, 1.0)
				gy = lerpf(-0.024, -0.010, u2)
				gz = lerpf(-0.011, 0.002, u2)
				F = Vector3(f * lerpf(0.62, 0.42, u2), lerpf(-0.12, -0.06, u2), lerpf(-0.78, -0.90, u2))
				N = Vector3(f * lerpf(0.72, 0.85, u2), lerpf(0.22, 0.14, u2), lerpf(0.66, 0.50, u2))
			return {"g": Vector3(-f * 0.075, gy, gz), "b": _hand_basis(side, F, N)}
		"phone2":
			# スマホは手の奥 (指の付け根の近く) まで入れ、指は背面に沿って曲げる。親指の付け根が画面より上に来て、親指が曲がる余裕ができる
			return {"g": Vector3(-f * 0.060, -0.010, 0.015), "b": _hand_basis(side, Vector3(f * 0.35, 0.25, -1.0), Vector3(f * 0.8, 0.0, 0.55))}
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
	var sol := _grip_for(runtime, humanoid, def, side)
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
		P = _hand_xf(humanoid, root_inv, composed, side) * (sol.hp as Transform3D)
		var pivot: Vector3 = P * (grip.g as Vector3)
		if aim == "upright":
			# まず垂直に起こした状態で口元への近さを測り、後方傾きと飲みやすい握り向きを決める
			P = _rotate_about(P, _arc(P.basis.y, Vector3.UP), pivot)
			var drink_near := _drink_near(P, def, ctx)
			var hf_h := _horiz_fwd(ctx)
			var tilt := deg_to_rad(DRINK_TILT_MAX) * drink_near
			var target := (Vector3.UP * cos(tilt) - hf_h * sin(tilt)).normalized()
			P = _rotate_about(P, _arc(P.basis.y, target), pivot)
			# 手は飲み物の周りで、指の向き (手首から指先) が前腕の向きに続くように回す。
			# 前腕が下を向いている (腕を下ろした) ときは体の前へ。口元で傾ける際は飲みやすい側面握りへ滑らかに寄せる
			var Hn := _hand_xf(humanoid, root_inv, composed, side)
			var ax := P.basis.y.normalized()
			var fa := Hn.origin - _pos(humanoid, root_inv, side + "LowerArm")
			var fh := fa - ax * fa.dot(ax)
			var fwd_p := fwd - ax * fwd.dot(ax)
			var a_fa := clampf(fh.length() / maxf(fa.length(), 1e-5) * 1.5 - 0.3, 0.0, 1.0)
			var want := (fh.normalized() * a_fa if fh.length_squared() > 1e-8 else Vector3.ZERO) + fwd_p.normalized() * (1.0 - a_fa)
			if drink_near > 0.001:
				var h_side := Vector3.UP.cross(hf_h).normalized() * _sgn(side)
				var z_hint_drink := (hf_h * 0.57 - h_side * 0.82).normalized()
				var z_d := z_hint_drink - ax * z_hint_drink.dot(ax)
				if z_d.length_squared() > 1e-6:
					var want_drink := (ax.cross(z_d.normalized()) * _sgn(side)).normalized()
					var wn := want.normalized() if want.length_squared() > 1e-6 else want_drink
					want = Quaternion(ax, wn.signed_angle_to(want_drink, ax) * drink_near) * wn
			var hb := (P * (sol.hp as Transform3D).affine_inverse()).basis
			var dist := hb * Vector3(_sgn(side), 0, 0)
			dist -= ax * dist.dot(ax)
			if want.length_squared() > 1e-6 and dist.length_squared() > 1e-6:
				P = _rotate_about(P, Quaternion(ax, dist.normalized().signed_angle_to(want.normalized(), ax)), pivot)
		else:
			P = _constrain(P, pivot, aim, def, ctx, 1.0)
		if aim == "upright" and humanoid.has_bone("hips"):
			# 飲み物は腰より下へは下げない (手を下ろしても、おなかの前で止まる)
			P.origin.y = maxf(P.origin.y, _pos(humanoid, root_inv, "hips").y + DRINK_MIN_ABOVE_HIPS * k)
			# 体 (服を含む) の前の面より前に置く
			P.origin = _in_front_of_body(runtime, humanoid, ctx, P.origin, float(def.get("r", 0.035)) * get_scale() + 0.03, 0.07)
		elif humanoid.has_bone("hips"):
			# マイク・スマホ等も、休めた手が体・衣装に刺さらないよう体の前へ逃がす
			P.origin = _in_front_of_body(runtime, humanoid, ctx, P.origin, 0.04 * get_scale(), 0.05)
		P = _clamp_reach_single(humanoid, P, sol, side, ctx)
		if aim == "upright" and humanoid.has_bone("hips"):
			P.origin.y = maxf(P.origin.y, _pos(humanoid, root_inv, "hips").y + DRINK_MIN_ABOVE_HIPS * k)
		P = _smooth_transform("single", P, dt, 16.0)
	else:
		P = _default_single(def, side, ctx)
		if aim == "upright" and humanoid.has_bone("hips") and _action != "drink":
			P.origin = _in_front_of_body(runtime, humanoid, ctx, P.origin, float(def.get("r", 0.035)) * get_scale() + 0.06, 0.08)
		if _action == "drink":
			var s := _drink_curve(_action_t)
			var top := float(def.get("top", 0.07)) * get_scale()
			var sip_axis := (up * 0.62 - fwd * 0.78).normalized()
			var sip_origin: Vector3 = mouth + fwd * (0.02 * k) - sip_axis * (top + 0.005) + up * 0.0
			var z_hint_drink := (fwd * 0.57 - side_v * 0.82).normalized()
			var sip := Transform3D(_basis_yz(sip_axis, z_hint_drink), sip_origin)
			P = _lerp_transform(P, sip, s)
	_reach_grip(runtime, humanoid, composed, side, P, sol, w, ctx)
	# 実際に届いた手に、覚えた握りのまま小物を置く
	_place(_hand_xf(humanoid, root_inv, composed, side) * (sol.hp as Transform3D))
	_pose_fingers(humanoid, composed, sol, _ss(0.05, 0.55, weight))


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
			var axis := (up * 0.78 - fwd * 0.62 - side_v * 0.12).normalized()
			var head_pt := mouth + fwd * (0.085 * k) - up * (0.022 * k) + side_v * (0.015 * k)
			var origin := head_pt - axis * (0.112 * get_scale())
			return Transform3D(_basis_yz(axis, fwd + side_v * 0.45), origin)
		"eyes":
			var o := chest + fwd * (0.27 * k) + up * (0.11 * k) + side_v * (0.06 * k)
			var to_eyes := (eyes - o).normalized()
			# 画面 (+Z) を目へ、上 (+Y) をだいたい上へ
			var y := up - to_eyes * up.dot(to_eyes)
			return Transform3D(Basis(y.cross(to_eyes).normalized(), y.normalized(), to_eyes), o)
		_:
			var o2 := chest + fwd * maxf(0.26 * k, 0.23) - up * (0.11 * k) + side_v * maxf(0.15 * k, 0.13)
			var z_hint := (fwd * 0.57 - side_v * 0.82).normalized()
			return Transform3D(_basis_yz(Vector3.UP, z_hint), o2)


## トラッキング中の決まり
const DRINK_TILT_FAR := 0.35   # 飲み口と口がこれより離れていると、真上を向く
const DRINK_TILT_NEAR := 0.05  # ここまで近づくと、いちばん傾く
const DRINK_TILT_MAX := 58.0   # いちばん傾いたときの、縦からの角度 (度)
const DRINK_MIN_ABOVE_HIPS := 0.10  # 飲み物を下げられるいちばん下 (腰の骨からの高さ)
const PAD_MIN_ABOVE_HIPS := 0.12    # コントローラー・横持ちのスマホを下げられるいちばん下 (腰の骨からの高さ)


static func _horiz_fwd(ctx: Dictionary) -> Vector3:
	var hf: Vector3 = ctx.h_fwd
	var h := Vector3(hf.x, 0.0, hf.z)
	if h.length_squared() > 1e-6:
		return h.normalized()
	var cf: Vector3 = ctx.fwd
	var ch := Vector3(cf.x, 0.0, cf.z)
	return ch.normalized() if ch.length_squared() > 1e-6 else Vector3(0, 0, 1)


func _drink_near(P: Transform3D, def: Dictionary, ctx: Dictionary) -> float:
	var k: float = ctx.k
	var tk := lerpf(1.0, k, 0.35)
	var mouth: Vector3 = ctx.mouth
	var top_pt := P.origin + Vector3.UP * (float(def.get("top", 0.07)) * get_scale())
	var hf_h := _horiz_fwd(ctx)
	var head_left := Vector3.UP.cross(hf_h).normalized()
	var rel := top_pt - mouth
	var d := top_pt.distance_to(mouth)
	var fwd_d := rel.dot(hf_h)
	var lat_d := absf(rel.dot(head_left))
	var dist_ok := _ss(DRINK_TILT_FAR * tk, DRINK_TILT_NEAR * tk, d)
	var lat_ok := 1.0 - _ss(0.14 * tk, 0.26 * tk, lat_d)
	var fwd_ok := _ss(-0.04 * tk, 0.03 * tk, fwd_d)
	return dist_ok * lat_ok * fwd_ok


func _constrain(P: Transform3D, pivot: Vector3, aim: String, _def: Dictionary, ctx: Dictionary, amount: float) -> Transform3D:
	var mouth: Vector3 = ctx.mouth
	var k: float = ctx.k
	match aim:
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
	if humanoid.has_bone("hips"):
		# コントローラー・横持ちのスマホは、手を下ろしても腰より上・体の前に残す (足や服に埋まらない)
		center.y = maxf(center.y, _pos(humanoid, root_inv, "hips").y + PAD_MIN_ABOVE_HIPS * k)
		center = _in_front_of_body(runtime, humanoid, ctx, center, (0.07 if str(def.grip) == "pad" else 0.05) * get_scale(), 0.06)
	var to_eyes := (eyes - center).normalized()
	var B := _basis_xz(x_axis, to_eyes)
	var mid := ((gl.g as Vector3) + (gr.g as Vector3)) * 0.5
	var P := Transform3D(B, center - B * mid)
	var sols := {}
	for s in ["left", "right"]:
		sols[s] = _grip_for(runtime, humanoid, def, s)
	P = _clamp_reach_two(humanoid, P, sols, ctx)
	if humanoid.has_bone("hips"):
		P.origin.y = maxf(P.origin.y, _pos(humanoid, root_inv, "hips").y + PAD_MIN_ABOVE_HIPS * k)
	if bool(tracked.get("left", false)) or bool(tracked.get("right", false)):
		P = _smooth_transform("two", P, dt, 14.0)
	_place(P)
	var wf := _ss(0.05, 0.55, weight)
	for s in ["left", "right"]:
		var sol: Dictionary = sols[s]
		_reach_grip(runtime, humanoid, composed, s, P, sol, w, ctx)
		_pose_fingers(humanoid, composed, sol, wf)


# ---------------------------------------------------------------------------
# スタンドマイク (床に置く。台の底を足の高さにそろえ、マイクを口へ向ける。手が近づいたら棒・マイクをつかむ)

const MIC_TIP := 0.204    # スタンドのマイクの、支点から先 (網の上) までの長さ
const STAND_MIC_R := 0.021       # スタンドのマイクの柄の太さ (握る所の半径)
const STAND_MIC_GRIP_Y := 0.10   # マイクの支点から、柄を握る所まで
var _stand_shape := {}
var _stand_shape_node: Node3D = null


## スタンドのマイク部分 (Head) の形 (高さごとの太さ)。一度だけ作る
func _stand_head_shape() -> Dictionary:
	if _node == null:
		return {}
	var head := _node.get_node_or_null("Prop/Head") as Node3D
	if head == null:
		return {}
	if _stand_shape_node != head:
		_stand_shape = _lathe_shape(head)
		_stand_shape_node = head
	return _stand_shape


const STAND_OBLIQUE := 20.0   # 棒が手のひらを横切る斜めの角度 (度)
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
	# 手: トラッキング中に棒やマイクに近づいたら、棒は横だけスナップ (上下は自由)、マイクはマイクにスナップ
	var pole_top := Vector3(pivot.x, maxf(pivot.y - 0.025 * sc, _stand_base.y + 0.15), pivot.z)
	var pole_low := Vector3(pivot.x, minf(_stand_base.y + minf(pole_len * 0.25, 0.25 * k), pole_top.y), pivot.z)
	var mic_a := pivot + mic_dir * (0.03 * sc)
	var mic_b := pivot + mic_dir * (0.12 * sc)
	var c_mic_grip := pivot + mic_dir * (STAND_MIC_GRIP_Y * sc)
	var grab_d := 0.20 * k
	var rel_d := 0.28 * k
	var switch_hys := 0.035 * k
	for s in ["left", "right"]:
		if not bool(tracked.get(s, false)) or not humanoid.has_bone(s + "Hand"):
			_pole_w[s] = 0.0
			_pole_grab[s] = false
			continue
		var pl := _palm_local(humanoid, root_inv, s)
		var wr := _pos(humanoid, root_inv, s + "Hand")
		var q := _chain_rot(humanoid, composed, s + "Hand")
		var palm := wr + Basis(q) * pl
		var c_pole := _closest_seg(palm, pole_low, pole_top)
		var c_mic_seg := _closest_seg(palm, mic_a, mic_b)
		var d_pole_h := Vector2(palm.x - pivot.x, palm.z - pivot.z).length()
		var d_pole := palm.distance_to(c_pole)
		var d_mic := palm.distance_to(c_mic_seg)
		var d_mic_grip := palm.distance_to(c_mic_grip)
		var in_pole_y := palm.y >= pole_low.y - 0.12 * k and palm.y <= pivot.y + 0.08 * k
		if not bool(_pole_grab[s]):
			var want_mic := d_mic < d_pole
			if want_mic and d_mic < grab_d:
				_pole_grab[s] = true
				_pole_mode[s] = "mic"
			elif not want_mic and d_pole_h < grab_d and in_pole_y and d_pole < grab_d:
				_pole_grab[s] = true
				_pole_mode[s] = "pole"
		else:
			if str(_pole_mode[s]) == "pole":
				if palm.y > pivot.y + 0.01 * sc and d_mic + switch_hys < d_pole and d_mic < rel_d:
					_pole_mode[s] = "mic"
				elif d_pole_h > rel_d or palm.y < pole_low.y - 0.15 * k or palm.y > pivot.y + 0.15 * k:
					_pole_grab[s] = false
			else:
				if palm.y < pivot.y - 0.03 * sc and d_pole + switch_hys < d_mic and d_pole_h < rel_d and in_pole_y:
					_pole_mode[s] = "pole"
				elif minf(d_mic, d_mic_grip) > rel_d:
					_pole_grab[s] = false
		var goal_w := 1.0 if bool(_pole_grab[s]) else 0.0
		_pole_w[s] = lerpf(float(_pole_w[s]), goal_w, 1.0 - exp(-dt * 16.0))
		if goal_w > 0.5 and float(_pole_w[s]) > 0.995:
			_pole_w[s] = 1.0
		elif goal_w < 0.5 and float(_pole_w[s]) < 0.005:
			_pole_w[s] = 0.0
		var pw: float = float(_pole_w[s]) * w
		if pw < 0.01:
			continue
		var on_mic := str(_pole_mode[s]) == "mic"
		var c := c_mic_grip if on_mic else c_pole
		var axis := mic_dir if on_mic else Vector3.UP
		var r := (STAND_MIC_R if on_mic else 0.0105) * sc
		var toward := palm - c
		toward = toward - axis * toward.dot(axis)
		if toward.length_squared() < 1e-6:
			toward = -body_fwd
		# 棒の座標: Y が棒の向き、-Z が手の側。
		# 手は棒の周りで、指の向き (手首から指先) が今の前腕の向きに続くように回す (手首を無理に曲げない)
		var fa := wr - _pos(humanoid, root_inv, s + "LowerArm")
		var fa_p := fa - axis * fa.dot(axis)
		var Bp: Basis
		if fa_p.length_squared() > 1e-6:
			var xd := fa_p.normalized() * _sgn(s)
			Bp = Basis(xd, axis, xd.cross(axis).normalized())
		else:
			Bp = _basis_yz(axis, -toward.normalized())
		# 棒は手のひらを斜めに横切る (小指の付け根から人差し指の付け根へ): 指の向きを棒に沿って親指の側へ STAND_OBLIQUE 傾ける
		var ob := 0.0 if on_mic else deg_to_rad(STAND_OBLIQUE)
		var grip := {"g": Vector3(0, 0, -r), "b": _hand_basis(s, Vector3(_sgn(s) * cos(ob), sin(ob), 0), Vector3(0, 0, 1))}
		# 握りは棒 (またはマイクの柄) の円柱で一度だけ解く。親指は指と反対の横の面へ
		var rr := r
		var cyl := func(p: Vector3) -> float: return Vector2(p.x, p.z).length() - rr
		var key := "stand_%.4f_%.2f" % [r, ob]
		if on_mic:
			# マイクの柄は、モデルの実際の形 (高さごとの太さ) で握る。握る高さは柄の真ん中に決める
			var shp := _stand_head_shape()
			if not shp.is_empty():
				var gy := STAND_MIC_GRIP_Y
				cyl = func(p: Vector3) -> float: return _shape_sd(shp, Vector3(p.x / sc, p.y / sc + gy, p.z / sc)) * sc
				key = "stand_mic_lathe"
		var goal := _cyl_thumb_goal(r, 0.0, _sgn(s))
		var sol := _solve_grip(runtime, humanoid, def, s, grip, cyl, key, goal)
		_reach_grip(runtime, humanoid, composed, s, Transform3D(Bp, c), sol, pw, ctx)
		_pose_fingers(humanoid, composed, sol, pw)


# ---------------------------------------------------------------------------
# アーム付きマイク (机に付けたアームの先のコンデンサーマイク)。手は使わない

const BOOM_POP := 0.082     # マイクの真ん中から、ポップガードの前の面まで (大きさ 1 のとき)
const BOOM_GAP := 0.12      # 口の点から、ポップガードまで (口の点は顔の 3〜4cm 内側)
const BOOM_TILT := 20.0     # マイクを傾ける角度 (度)。上を顔の側へ、下の受けとケーブルを胸から離す
const BOOM_BASE_SCALE := 0.74  # 大きさ 1 のときの、作ったモデルに対する倍率 (ふつうの人の顔に合う大きさ)
const BOOM_SIDE := 10.0     # アームの側へずらす角度 (度)
const BOOM_MOUNT := Vector3(0, -0.20, 0)  # マイクの中での、アームの先の位置
const BOOM_ARM1 := 0.68    # クランプ側の腕の長さ (大きさ 1 のとき)
const BOOM_ARM2 := 0.38    # マイク側の腕の長さ
const BOOM_BASE_SIDE := 0.38  # アームの付け根: マイクの受けから、アームの側へ
const BOOM_BASE_FWD := 0.32   # 手前へ
const BOOM_BASE_DOWN := 0.64  # 下へ


## 体の前の面 (立った姿勢で、胸の骨から見た前への距離) を、横 2cm・縦 2cm ごとに頂点から一度だけ測る。
## 胸や服の大きさはモデルでまちまちなので、アーム付きマイクが体に刺さらないように使う
const FRONT_X0 := -0.32
const FRONT_Y0 := -0.70
const FRONT_STEP := 0.02
const FRONT_NX := 32
const FRONT_NY := 65
var _front := PackedFloat32Array()
var _front_key := -1
var _front_chest := Vector3.ZERO


func _ensure_front(runtime: Node3D, humanoid) -> void:
	var skel: Skeleton3D = humanoid.skeleton
	if _front_key == skel.get_instance_id():
		return
	_front_key = skel.get_instance_id()
	_front.resize(FRONT_NX * FRONT_NY)
	_front.fill(-1000.0)
	var inv := runtime.global_transform.affine_inverse()
	var chest_name := "upperChest" if humanoid.has_bone("upperChest") else ("chest" if humanoid.has_bone("chest") else "spine")
	_front_chest = inv * (skel.global_transform * skel.get_bone_global_rest(humanoid.get_bone_idx(chest_name)).origin)
	for mi in runtime.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		# 髪は除く (胸の前に垂れた髪は、マイクが前へ逃げる理由にしない)
		if m.mesh == null or not (m.get_parent() is Skeleton3D) or m.name.to_lower().contains("hair"):
			continue
		var xf: Transform3D = inv * m.global_transform
		for si in m.mesh.get_surface_count():
			var verts = m.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			for v in verts:
				var p: Vector3 = xf * v - _front_chest
				var ix := int(floor((p.x - FRONT_X0) / FRONT_STEP))
				var iy := int(floor((p.y - FRONT_Y0) / FRONT_STEP))
				if ix < 0 or iy < 0 or ix >= FRONT_NX or iy >= FRONT_NY:
					continue
				var i := iy * FRONT_NX + ix
				if p.z > _front[i]:
					_front[i] = p.z


## 立った姿勢の胸から見た点 rel の所の、体の前の面 (前への距離)。体がなければ -1000
func _front_at(rel: Vector3, rad: float) -> float:
	var best := -1000.0
	var n := int(ceil(rad / FRONT_STEP))
	var cx := int(floor((rel.x - FRONT_X0) / FRONT_STEP))
	var cy := int(floor((rel.y - FRONT_Y0) / FRONT_STEP))
	for iy in range(cy - n, cy + n + 1):
		for ix in range(cx - n, cx + n + 1):
			if ix >= 0 and iy >= 0 and ix < FRONT_NX and iy < FRONT_NY:
				best = maxf(best, _front[iy * FRONT_NX + ix])
	return best


## 胸の上部より下にある点 p を、胴 (横は ±18cm) の前の面より clear だけ前に出す。half_h: 点の上下の広がり
func _in_front_of_body(runtime: Node3D, humanoid, ctx: Dictionary, p: Vector3, clear: float, half_h: float) -> Vector3:
	_ensure_front(runtime, humanoid)
	var q: Quaternion = ctx.q_chest
	var chest: Vector3 = ctx.chest
	var rel: Vector3 = q.inverse() * (p - chest)
	if rel.y > 0.14:
		return p
	var fz := -1000.0
	var y := rel.y - half_h
	while y <= rel.y + half_h + 1e-4:
		var x := -0.18
		while x <= 0.18 + 1e-4:
			fz = maxf(fz, _front_at(Vector3(x, y, 0.0), 0.0))
			x += FRONT_STEP
		y += FRONT_STEP
	if fz < -999.0 or rel.z >= fz + clear:
		return p
	rel.z = fz + clear
	return chest + q * rel


var _boom_pts := []


## アーム付きマイクの形の点 (マイクの中の座標・大きさ 1)。頂点を 2cm ごとに 1 つ選ぶ。一度だけ作る
func _boom_points() -> Array:
	if not _boom_pts.is_empty() or _node == null:
		return _boom_pts
	var mic := _node.get_node_or_null("Prop/Mic") as Node3D
	if mic == null:
		return _boom_pts
	var inv := mic.global_transform.affine_inverse()
	var seen := {}
	var meshes := mic.find_children("*", "MeshInstance3D", true, false)
	if mic is MeshInstance3D:
		meshes.append(mic)
	for mi in meshes:
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		var xf: Transform3D = inv * m.global_transform
		for si in m.mesh.get_surface_count():
			for v in m.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]:
				var p: Vector3 = xf * v
				var key := Vector3i(int(floor(p.x / 0.02)), int(floor(p.y / 0.02)), int(floor(p.z / 0.02)))
				if not seen.has(key):
					seen[key] = true
					_boom_pts.append(p)
	return _boom_pts


func _apply_boom(dt: float, ctx: Dictionary, runtime: Node3D = null, humanoid = null) -> void:
	if _node == null:
		return
	var k: float = ctx.k
	var sc := get_scale() * BOOM_BASE_SCALE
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
	# 口から見たマイクの向き: 前から少しアームの側へ (高さは口に合わせる)
	var sd := deg_to_rad(BOOM_SIDE)
	var dir := (fwd * cos(sd) + side_v * sin(sd)).normalized()
	var mic_p := mouth + dir * (BOOM_GAP * k + BOOM_POP * sc)
	# マイクの前 (+Z) を口へ、上 (+Y) をだいたい上へ
	var mic_b := Basis.looking_at(dir, Vector3.UP)
	# マイク全体を、上を顔の側へ・下 (受けとケーブル) を体から離す向きに傾ける
	mic_b = mic_b * Basis(Vector3.RIGHT, deg_to_rad(BOOM_TILT))
	# 傾けて下がったポップガード (マイクの前の網) の真ん中を、口の高さに戻す
	mic_p.y += mouth.y - (mic_p + mic_b * (Vector3(0, 0, BOOM_POP) * sc)).y
	# マイクの胴・受け・アームの付け根が体 (胸・服) に刺さるなら、刺さらない所まで前へ出す
	if humanoid != null and humanoid.skeleton != null:
		_ensure_front(runtime, humanoid)
		var q_inv := (ctx.q_chest as Quaternion).inverse()
		var chest_now: Vector3 = ctx.chest
		for _it in 3:
			var need := 0.0
			# マイクの形 (受け・ケーブルを含む) の点が、体の前の面より前にあるように
			for pl in _boom_points():
				var p: Vector3 = mic_p + mic_b * ((pl as Vector3) * sc)
				var rad := 0.02 * sc
				var rel: Vector3 = q_inv * (p - chest_now)
				var fz := _front_at(rel, rad)
				if fz > -999.0:
					need = maxf(need, fz + rad - rel.z)
			if need < 0.001:
				break
			mic_p += fwd * need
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
	# 肘の向き: 体幹基準の下・外・やや後ろの自然な向きに今の肘向きを少し混ぜ、初期Tポーズからの外張りや反転を防ぐ
	var sign_v := _sgn(side)
	var torso_pole: Vector3 = -(ctx.up as Vector3) * 0.85 + (ctx.left as Vector3) * (sign_v * 0.45) - (ctx.fwd as Vector3) * 0.25
	var cur_dir: Vector3 = (el - sh).normalized() if el.distance_squared_to(sh) > 1e-6 else torso_pole
	var pole := (torso_pole * 0.75 + cur_dir * 0.25).normalized()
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
	var hd_local := (new_lo_w.inverse() * new_hd_w).normalized()
	# 前腕の長軸に沿ったひねりの 60% を LowerArm へ逃がし、手首のねじれ集中を防ぐ
	var skel: Skeleton3D = humanoid.skeleton
	var fa_ax := Vector3(sign_v, 0.0, 0.0)
	var lo_idx: int = humanoid.get_bone_idx(lo_name)
	var hd_idx: int = humanoid.get_bone_idx(hd_name)
	if skel != null and lo_idx >= 0 and hd_idx >= 0:
		var rest_fa: Vector3 = (root_inv.basis * skel.global_transform.basis) * (skel.get_bone_global_rest(hd_idx).origin - skel.get_bone_global_rest(lo_idx).origin)
		if rest_fa.length_squared() > 1e-6:
			fa_ax = rest_fa.normalized()
	var proj := Vector3(hd_local.x, hd_local.y, hd_local.z).dot(fa_ax) * fa_ax
	var q_twist := Quaternion(proj.x, proj.y, proj.z, hd_local.w)
	if q_twist.length_squared() > 1e-8:
		q_twist = q_twist.normalized()
		if q_twist.w < 0.0:
			q_twist = -q_twist
		var share := Quaternion.IDENTITY.slerp(q_twist, 0.6)
		new_lo_w = (new_lo_w * share).normalized()
		hd_local = (new_lo_w.inverse() * new_hd_w).normalized()
	var up_local := (q_parent.inverse() * new_up_w).normalized()
	var lo_local := (new_up_w.inverse() * new_lo_w).normalized()
	composed[up_name] = up_local
	composed[lo_name] = lo_local
	composed[hd_name] = hd_local
	humanoid.set_normalized_bone_rotation(up_name, up_local)
	humanoid.set_normalized_bone_rotation(lo_name, lo_local)
	humanoid.set_normalized_bone_rotation(hd_name, hd_local)
	_pin[side] = new_hd_w


func _clamp_reach_single(humanoid, P: Transform3D, sol: Dictionary, side: String, ctx: Dictionary) -> Transform3D:
	var root_inv: Transform3D = ctx.root_inv
	var sh := _pos(humanoid, root_inv, side + "UpperArm")
	var el := _pos(humanoid, root_inv, side + "LowerArm")
	var wr := _pos(humanoid, root_inv, side + "Hand")
	var max_r := (sh.distance_to(el) + el.distance_to(wr)) * 0.985
	var wr_goal: Vector3 = (P * (sol.hp as Transform3D).affine_inverse()).origin
	var delta := wr_goal - sh
	if delta.length() <= max_r:
		return P
	var off := wr_goal - P.origin
	var new_wr: Vector3
	if absf(delta.y) <= max_r:
		var rem := sqrt(maxf(max_r * max_r - delta.y * delta.y, 0.0))
		var hz := Vector2(delta.x, delta.z)
		var hdir := hz.normalized() if hz.length_squared() > 1e-8 else Vector2(0.0, 1.0)
		new_wr = sh + Vector3(hdir.x * rem, delta.y, hdir.y * rem)
	else:
		new_wr = sh + delta.normalized() * max_r
	return Transform3D(P.basis, new_wr - off)


func _clamp_reach_two(humanoid, P: Transform3D, sols: Dictionary, ctx: Dictionary) -> Transform3D:
	var root_inv: Transform3D = ctx.root_inv
	var sh_pos := {}
	var max_r := {}
	var over := false
	for s in ["left", "right"]:
		var sh := _pos(humanoid, root_inv, s + "UpperArm")
		var el := _pos(humanoid, root_inv, s + "LowerArm")
		var wr := _pos(humanoid, root_inv, s + "Hand")
		var mr := (sh.distance_to(el) + el.distance_to(wr)) * 0.96
		sh_pos[s] = sh
		max_r[s] = mr
		var sol: Dictionary = sols[s]
		var wr_g: Vector3 = (P * (sol.hp as Transform3D).affine_inverse()).origin
		if sh.distance_to(wr_g) > mr:
			over = true
	if not over:
		return P
	var anchor: Vector3 = (((sh_pos.left as Vector3) + (sh_pos.right as Vector3)) * 0.5) + (ctx.fwd as Vector3) * (0.20 * float(ctx.k))
	anchor.y = P.origin.y
	var lo := 0.0
	var hi := 1.0
	var best_p := P
	for _bi in 8:
		var mid := (lo + hi) * 0.5
		var cand := Transform3D(P.basis, P.origin.lerp(anchor, mid))
		var ok := true
		for s in ["left", "right"]:
			var sol: Dictionary = sols[s]
			var wr_g: Vector3 = (cand * (sol.hp as Transform3D).affine_inverse()).origin
			if (sh_pos[s] as Vector3).distance_to(wr_g) > float(max_r[s]):
				ok = false
				break
		if ok:
			hi = mid
			best_p = cand
		else:
			lo = mid
	return best_p


const FINGERS := ["Index", "Middle", "Ring", "Little"]
const SPREAD := {"Index": 0.06, "Middle": 0.0, "Ring": -0.05, "Little": -0.11}
const CURL_MULT := {"Index": 0.92, "Middle": 1.0, "Ring": 1.04, "Little": 1.08}


# ---------------------------------------------------------------------------
# 握り (手の骨を小物の周りに固定する)
#
# 握りは「小物・手・モデル・大きさ」ごとに一度だけ解いて覚えておき、毎フレームはそれをそのまま使う:
#   - 手首を原点・手を正規化の向きに置いたときの、小物の置き場所 hp (手の中での小物の位置と向き)
#   - 指と親指の骨の回転 fq
# 毎フレームは「手 × hp」で小物を置き (両手のものは「小物 × hp の逆」へ手を動かし)、指は fq にするだけ。
# 手と小物の関係はいつも同じなので、手を動かしてもひねっても、小物が手の中でずれたり指が動き回ったりしない。
#
# 解き方 (一度だけ):
#   1. 4 本の指を、付け根から順に、その先が小物の面に触れるまで曲げる (触れなければ握りの形まで)
#   2. 親指は、付け根の向き (開き・曲げ・ひねり) を探して、指先を小物の決まった所 (反対側の面・画面・ボタン) に当てる。
#      付け根のひねりで親指の腹を小物へ向ける (実際の親指の対立の動き)。その先の 2 関節は面に触れるまで曲げる
#   3. 手のひら・指の付け根が小物に沈んでいたら、小物を手から離す。1〜3 を繰り返す

var _grip_cache := {}
var _pin := {}   # 腕を動かした手の、決めた向き (正規化)。制約 (前腕のひねりの骨など) の後で、手をこの向きに戻す

const WRAP_RANGE := [[-0.15, 1.45], [0.0, 1.55], [0.0, 1.15]]   # 指の関節を曲げられる範囲 (付け根・中・先)
const THUMB_RANGE := [[-0.4, 1.5], [-0.15, 1.25], [0.0, 1.3]]  # 親指 (付け根の曲げ・中・先)
const THUMB_YAW := [-1.6, 1.4]    # 親指の付け根の、手のひらの面の中での開き (+ で人差し指の側へ)
const THUMB_ROLL := [-1.4, 1.4]   # 親指の付け根のひねり
const WRAP_STEP := 0.16


## 手の、立った姿勢での形。手首を原点に、手の正規化の向き (= モデルの軸) で
func _hand_shape(runtime: Node3D, humanoid, side: String) -> Dictionary:
	var skel: Skeleton3D = humanoid.skeleton
	var xf := runtime.global_transform.affine_inverse() * skel.global_transform
	var wr: Vector3 = xf * skel.get_bone_global_rest(humanoid.get_bone_idx(side + "Hand")).origin
	var L := 0.085
	if humanoid.has_bone(side + "MiddleProximal"):
		L = clampf(wr.distance_to(xf * skel.get_bone_global_rest(humanoid.get_bone_idx(side + "MiddleProximal")).origin), 0.04, 0.14)
	var chains := {}
	for fn in FINGERS + ["Thumb"]:
		var names := [side + "ThumbMetacarpal", side + "ThumbProximal", side + "ThumbDistal"] if fn == "Thumb" \
			else [side + fn + "Proximal", side + fn + "Intermediate", side + fn + "Distal"]
		var offs := _finger_offsets(runtime, humanoid, names, 0.9 if fn == "Thumb" else 0.8)
		if offs.is_empty():
			continue
		var base: Vector3 = xf * skel.get_bone_global_rest(humanoid.get_bone_idx(names[0])).origin - wr
		chains[fn] = {"names": names, "base": base, "offs": offs}
	return {"L": L, "palm": Vector3(_sgn(side) * 0.55 * L, -0.24 * L, 0.0), "thick": 0.10 * L, "chains": chains}


## 指 1 本の 3 つの骨の太さ (骨の線から皮膚まで)。モデルの頂点から測る。測れなければ dflt
func _chain_thickness(humanoid, names: Array, dflt: float) -> Array:
	var skel: Skeleton3D = humanoid.skeleton
	var idx := []
	var seg := []
	for n in names:
		idx.append(humanoid.get_bone_idx(n))
	if -1 in idx:
		return [dflt, dflt, dflt]
	var ends := []
	for i in 3:
		ends.append(skel.get_bone_global_rest(idx[i]).origin)
	var tip: Vector3 = (ends[2] as Vector3) + ((ends[2] as Vector3) - (ends[1] as Vector3)) * 0.9
	seg = [[ends[0], ends[1]], [ends[1], ends[2]], [ends[2], tip]]
	var dists := [[], [], []]
	var sinv := skel.global_transform.affine_inverse()
	for mi in skel.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or m.skin == null:
			continue
		var bseg := PackedInt32Array()
		var any := false
		for bi in m.skin.get_bind_count():
			var bb := m.skin.get_bind_bone(bi)
			if bb < 0:
				bb = skel.find_bone(m.skin.get_bind_name(bi))
			var si2: int = idx.find(bb)
			bseg.append(si2)
			any = any or si2 >= 0
		if not any:
			continue
		var mx := sinv * m.global_transform
		for si in m.mesh.get_surface_count():
			var arr := m.mesh.surface_get_arrays(si)
			var verts = arr[Mesh.ARRAY_VERTEX]
			var bones = arr[Mesh.ARRAY_BONES]
			var wts = arr[Mesh.ARRAY_WEIGHTS]
			if verts == null or bones == null or wts == null or (verts as PackedVector3Array).is_empty():
				continue
			var nv: int = (verts as PackedVector3Array).size()
			var per: int = (wts as PackedFloat32Array).size() / nv
			if per <= 0:
				continue
			for vi in nv:
				var best := -1
				var bw := 0.0
				for k in per:
					var w: float = wts[vi * per + k]
					var bi: int = bones[vi * per + k]
					if w > bw and bi >= 0 and bi < bseg.size():
						bw = w
						best = bseg[bi]
				if best < 0 or bw < 0.5:
					continue
				var v: Vector3 = mx * (verts[vi] as Vector3)
				var a: Vector3 = seg[best][0]
				var ab: Vector3 = (seg[best][1] as Vector3) - a
				var t := clampf((v - a).dot(ab) / maxf(ab.length_squared(), 1e-10), 0.0, 1.0)
				if t <= 0.0 or t >= 1.0:
					continue   # 骨の横の所だけ (端は関節のふくらみ・爪の先)
				(dists[best] as Array).append(v.distance_to(a + ab * t))
	var out := []
	for i in 3:
		var ds: Array = dists[i]
		if ds.size() < 6:
			out.append(dflt)
			continue
		ds.sort()
		# 骨の線から皮膚までの、太い側 (腹の側) の厚み
		out.append(clampf(float(ds[int(ds.size() * 0.85)]), dflt * 0.7, dflt * 2.0))
	return out


## 親指の曲げの軸: 親指の骨の向きと手のひらの向きから (この軸で + に回すと、指先が手のひらの側へ動く)
static func _thumb_axis(offs: Array, side: String) -> Vector3:
	var d := (offs[0] as Vector3).normalized()
	var a := d.cross(Vector3.DOWN)
	if a.length_squared() < 1e-4:
		return Vector3(0.8, 0.0, -0.6 * _sgn(side)).normalized()
	return a.normalized()


## 親指の付け根の回転 (開き yaw・曲げ m・ひねり roll)
static func _thumb_root(side: String, d: Vector3, axis: Vector3, v: Vector3) -> Quaternion:
	return (Quaternion(Vector3.UP, _sgn(side) * v.x) * Quaternion(axis, v.y) * Quaternion(d, v.z)).normalized()


## 片手で持つもの・両手で持つものの握り (今の小物で)
func _grip_for(runtime: Node3D, humanoid, def: Dictionary, side: String) -> Dictionary:
	var sdf := _node_local_sdf()
	return _solve_grip(runtime, humanoid, def, side, _grip(def, side), sdf, prop_id, _thumb_goal(def, side, sdf))


## 親指の先を当てる所 (小物の中の座標)。{"p": 点} か、細い筒では {"ring": [半径, 高さ]} (筒を囲む輪の前半分のどこか)
func _thumb_goal(def: Dictionary, side: String, sdf: Callable) -> Dictionary:
	var f := _sgn(side)
	var sc := get_scale()
	if def.has("thumb_target"):
		# 前の面 (+Z) の決まった所: 前から面まで下りる
		var tt: Vector2 = (def.thumb_target as Dictionary)[side]
		var tx := float(tt.x) * sc
		var ty := float(tt.y) * sc
		if str(def.get("grip", "")) == "pad":
			if sc < 1.0:
				var min_x := 0.018
				if absf(tx) < min_x and tt.x != 0.0:
					tx = signf(tt.x) * min_x
				ty = clampf(ty, 0.003, 0.010)
			elif sc > 1.0:
				# 大型コントローラーでも親指が人間の届く範囲 (グリップから約 3.6cm) に収まるよう目標を抑える
				var grip_x := -f * 0.075 * sc
				var max_dx := 0.036
				if absf(tx - grip_x) > max_dx:
					tx = grip_x + signf(tx - grip_x) * max_dx
				ty = clampf(ty, -0.008, 0.012)
		var p := Vector3(tx, ty, 0.06 * sc)
		if sdf.is_valid():
			for _i in 80:
				if float(sdf.call(p)) < 0.0:
					break
				p.z -= 0.001 * sc
		return {"p": p, "front": true}
	return _cyl_thumb_goal(float(def.get("r", 0.02)) * sc, float(def.get("gy", 0.0)) * sc, f)


## 筒の親指の目当て。太い筒 (コップ・缶) は指と反対の横の面、少し前。
## 細い筒 (マイク・スタンドの棒) は指が一周して覆うので、筒を囲む輪 (指の上) の前半分のどこか。
## 親指の長さはモデルでまちまちなので、点に決めると長い親指は指を越えて突き出る
static func _cyl_thumb_goal(r: float, gy: float, f: float) -> Dictionary:
	if r < 0.015:
		return {"ring": Vector2(r, gy + 0.012)}
	if r < 0.025:
		# マイクの太さ: 指は半周ほどしか回らないので、親指は反対の側でマイクの面に腹を当てる (指の上には乗せない)
		return {"side": Vector2(r, gy + 0.012), "f": f}
	var a := deg_to_rad(26.0)
	return {"p": Vector3(-f * r * cos(a), gy + 0.012, r * sin(a))}


## 親指の先の位置 (小物の中の座標) が目当てからどれだけ離れているか。thick は皮膚の厚み
static func _goal_dist(goal: Dictionary, l: Vector3, thick: float) -> float:
	if goal.has("side"):
		var sd: Vector2 = goal.side
		var c2 := Vector2(Vector2(l.x, l.z).length() - (sd.x + thick), l.y - sd.y).length()
		# 指が回り込む側 (f の側) には置かない
		return c2 + 0.5 * maxf(0.0, float(goal.f) * l.x + sd.x * 0.2)
	if goal.has("ring"):
		var rg: Vector2 = goal.ring
		var R := rg.x + thick * 2.2   # 筒を握った指の上
		var c := Vector2(Vector2(l.x, l.z).length() - R, l.y - rg.y).length()
		return c + 0.5 * maxf(0.0, -l.z)   # 前半分 (手のひらと反対の側)
	var gp: Vector3 = goal.p
	var cp := l.distance_to(gp)
	if goal.get("front", false):
		# 親指の先は前の面 (画面・ボタン) の上。面より奥 (裏) へは回さない
		cp += 3.0 * maxf(0.0, gp.z + thick * 0.5 - l.z)
	return cp


## 握りを解く (覚えてあればそれを返す)。grip: {g, b}、sdf_local: 小物の中の座標での距離関数、goal: 親指の先を当てる所
func _solve_grip(runtime: Node3D, humanoid, def: Dictionary, side: String, grip: Dictionary, sdf_local: Callable, key: String, goal: Dictionary) -> Dictionary:
	var ck := "%s|%s|%d|%.4f" % [key, side, humanoid.skeleton.get_instance_id(), get_scale()]
	if _grip_cache.has(ck):
		return _grip_cache[ck]
	var hs := _hand_shape(runtime, humanoid, side)
	if def.has("palm_at"):
		# 握る所: 手首から指の付け根へ向かう長さの割合と、骨の線から手のひらの皮膚までの深さ (どちらも手の長さ L の割合)
		var pa: Vector2 = def.palm_at
		var pax := float(pa.x)
		if str(def.get("grip", "")) == "pad" and get_scale() < 1.0:
			pax = lerpf(0.80, pax, clampf((get_scale() - 0.5) / 0.5, 0.0, 1.0))
		hs.palm = Vector3(_sgn(side) * pax * float(hs.L), -pa.y * float(hs.L), 0.0)
	if def.get("fit", true):
		# 指と親指の太さをモデルから測る。測れない頂点は既定の太さにフォールバック
		var tthick: Array = [hs.thick, hs.thick, hs.thick]
		for fn in hs.chains:
			var th: Array = _chain_thickness(humanoid, hs.chains[fn].names, hs.thick)
			if fn == "Thumb":
				tthick = th
			else:
				hs.chains[fn]["thick"] = maxf(float(th[1]), float(th[2]))
		hs["thumb_thick"] = tthick
	if def.has("slide") or def.get("fit", true):
		# 手の皮膚の点 (薄い板が手を貫かないか・手のひらが沈まないか見る)
		hs["skin"] = _hand_skin(runtime, humanoid, side)
	var P := _prop_from_hand(Vector3.ZERO, Quaternion.IDENTITY, grip, hs.palm)
	var out := {"hp": P, "fq": {}}
	if not sdf_local.is_valid() or not (hs.chains as Dictionary).has("Thumb"):
		out.fq = _fixed_finger_q(def, side)
		_grip_cache[ck] = out
		return out
	# 小物を動かしても使えるように、逆の置き場所を入れ物に入れておく
	var st := {"inv": P.affine_inverse(), "slid": Vector3.ZERO}
	var sdf := func(p: Vector3) -> float: return float(sdf_local.call((st.inv as Transform3D) * p))
	var fingers := {}
	var thumb := {}
	var thumb_prev := {}
	for it in 6:
		fingers = _wrap_fingers(hs, def, side, sdf)
		var gthick: float = hs.thick
		# 板を滑らせた分だけ、親指の目当ても戻す (目当ては手に対して同じ所。滑らせると親指が届かなくなる)
		var goal_fn := func(p: Vector3) -> float: return _goal_dist(goal, (st.inv as Transform3D) * p + (st.slid as Vector3), gthick)
		# 親指の腹を向ける向き (画面・ボタン面なら奥へ、筒なら軸の中心方向へ)
		var pad_b: Basis = (st.inv as Transform3D).affine_inverse().basis
		var pad_to := Vector3.ZERO
		if def.get("thumb_pad", false):
			pad_to = -pad_b.z.normalized()
		elif goal.has("p") or goal.has("side"):
			pad_to = (pad_b * Vector3(_sgn(side), 0.0, -0.35)).normalized()
		thumb = _solve_thumb(hs, def, side, sdf, goal_fn, thumb_prev, fingers, pad_to)
		if def.has("slide") and it < 5 and _skin_inside(hs, thumb, sdf) > 0.0:
			# 薄い板の端が手 (手のひらと親指の付け根の間) を貫く: 手の皮膚が板から出るまで、板を手から外へ滑らせる
			var sdir: Vector3 = P.basis * ((def.slide as Vector3) * _sgn(side))
			var moved := 0.0
			while moved < 0.04:
				moved += 0.002
				st.inv = Transform3D(P.basis, P.origin + sdir * moved).affine_inverse()
				if _skin_inside(hs, thumb, sdf) <= 0.0:
					break
			P.origin += sdir * moved
			st.inv = P.affine_inverse()
			st.slid = (st.slid as Vector3) + (def.slide as Vector3) * _sgn(side) * moved
			thumb_prev = {}
			continue
		if it == 5:
			break
		var push := _grip_push(hs, side, fingers, thumb, sdf)
		if push.length() < 0.0005:
			break
		P.origin -= push
		st.inv = P.affine_inverse()
		thumb_prev = {} if (push.length() > 0.002 or float(thumb.get("cost", 1.0)) > 0.08) else thumb
	var fq := {}
	var f := _sgn(side)
	for fn in fingers:
		var ch: Dictionary = hs.chains[fn]
		var angs: Array = fingers[fn]
		for i in 3:
			var pre := Quaternion(Vector3.UP, f * float(SPREAD[fn])) if i == 0 else Quaternion.IDENTITY
			fq[ch.names[i]] = (pre * Quaternion(Vector3(0, 0, 1), -f * float(angs[i]))).normalized()
	var tch: Dictionary = hs.chains.Thumb
	fq[tch.names[0]] = thumb.root
	fq[tch.names[1]] = Quaternion(thumb.axis, float(thumb.angs[1]))
	fq[tch.names[2]] = Quaternion(thumb.axis, float(thumb.angs[2]))
	out = {"hp": P, "fq": fq, "thumb_cost": float(thumb.cost), "thumb_v": thumb.v}
	_grip_cache[ck] = out
	return out


## 4 本の指を面に沿わせた曲げ {指: [付け根, 中, 先]}
func _wrap_fingers(hs: Dictionary, def: Dictionary, side: String, sdf: Callable) -> Dictionary:
	var f := _sgn(side)
	var a := float(def.get("curl", 1.0))
	var cj: Array = def.get("curl_j", [0.95, 1.1, 0.75])
	if str(def.get("grip", "")) == "pad" and get_scale() < 1.0:
		var u := clampf((1.0 - get_scale()) / 0.5, 0.0, 1.0)
		a = lerpf(a, 1.45, u)
		cj = [lerpf(float(cj[0]), 1.05, u), lerpf(float(cj[1]), 1.15, u), lerpf(float(cj[2]), 0.75, u)]
	var out := {}
	for fn in FINGERS:
		if not (hs.chains as Dictionary).has(fn):
			continue
		var ch: Dictionary = hs.chains[fn]
		var m: float = CURL_MULT[fn]
		var pre := [Quaternion(Vector3.UP, f * float(SPREAD[fn])), Quaternion.IDENTITY, Quaternion.IDENTITY]
		var dflt := [a * float(cj[0]) * m, a * float(cj[1]) * m, a * float(cj[2]) * m]
		var fth: float = float(ch.get("thick", hs.thick))
		if str(def.get("wrap", "couple")) == "couple":
			out[fn] = _close_chain(Quaternion.IDENTITY, ch.base, ch.offs, pre, Vector3(0, 0, 1), -f, dflt, WRAP_RANGE, sdf, fth)
		else:
			out[fn] = _wrap_chain(Quaternion.IDENTITY, ch.base, ch.offs, pre, Vector3(0, 0, 1), -f, dflt, WRAP_RANGE, sdf, fth)
	return out


## 親指: 付け根の向きを探し、先の 2 関節は面に触れるまで曲げる。prev があればその近くだけを細かく探す
func _solve_thumb(hs: Dictionary, def: Dictionary, side: String, sdf_obj: Callable, goal: Callable, prev: Dictionary, fingers: Dictionary, pad_to := Vector3.ZERO) -> Dictionary:
	# 親指は小物だけでなく、人差し指・中指の上にも乗る (細い筒では指の上から握る)
	var segs := []
	var f0 := _sgn(side)
	for fn in ["Index", "Middle"]:
		if not fingers.has(fn):
			continue
		var fch: Dictionary = hs.chains[fn]
		var fr := Quaternion.IDENTITY
		var fp: Vector3 = fch.base
		for i in 3:
			var pre := Quaternion(Vector3.UP, f0 * float(SPREAD[fn])) if i == 0 else Quaternion.IDENTITY
			fr = fr * pre * Quaternion(Vector3(0, 0, 1), -f0 * float((fingers[fn] as Array)[i]))
			var fq2: Vector3 = fp + fr * (fch.offs[i] as Vector3)
			segs.append([fp, fq2])
			fp = fq2
	var fthick: float = hs.thick
	var sdf := func(p: Vector3) -> float:
		var d := float(sdf_obj.call(p))
		for sg in segs:
			var a: Vector3 = sg[0]
			var ab: Vector3 = (sg[1] as Vector3) - a
			var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-10), 0.0, 1.0)
			d = minf(d, p.distance_to(a + ab * t) - fthick)
		return d
	var ch: Dictionary = hs.chains.Thumb
	var offs: Array = ch.offs
	var p0: Vector3 = ch.base
	var d := (offs[0] as Vector3).normalized()
	var axis := _thumb_axis(offs, side)
	# 先の 2 関節の曲げの軸。thumb_twist (度) は、付け根の曲げの軸から親指の骨のまわりに回す角度。
	# 親指は他の指より 90° 近くひねれていて、立った姿勢では爪がほぼ横を向く。先の 2 関節は爪と反対の腹の側へ
	# 曲がるので、既定 ~78° 回して全小物で自然に腹側へ曲げる
	var faxis := (Quaternion(d, _sgn(side) * deg_to_rad(float(def.get("thumb_twist", 78.0)))) * axis).normalized()
	var th: Array = def.get("thumb", [0.4, 0.4, 0.3])
	var thick: float = hs.thick
	var fdir := Vector3(_sgn(side), 0, 0)
	var tyaw: Array = def.get("thumb_yaw", THUMB_YAW)
	var tmeta: Array = def.get("thumb_meta", THUMB_RANGE[0])
	var troll: Array = def.get("thumb_roll", THUMB_ROLL)
	var tprox: Array = def.get("thumb_prox", THUMB_RANGE[1])
	var tdist: Array = def.get("thumb_dist", THUMB_RANGE[2])
	var ranges := [[0.0, 0.0], tprox, tdist]
	var dflt := [0.0, float(th[1]), float(th[2])]
	# 測った親指の太さ。ないときは決まった太さを使う
	var fit: bool = hs.has("thumb_thick")
	var tth: Array = hs.get("thumb_thick", [thick * 0.85, thick * 0.85, thick * 0.85])
	# 親指の付け根 (第 1 骨) は手のひらの筋肉を含むため、実測値が大きく出やすい。押し出し (thick * 0.8) と矛盾しないよう抑える
	var eth: Array = [minf(float(tth[0]), thick * 1.1), float(tth[1]), float(tth[2])]
	var wthick: float = (float(eth[1]) + float(eth[2])) * 0.5 if fit else thick
	var lack_w := 120.0 if fit else 40.0
	var open_max := deg_to_rad(float(def.get("thumb_open", 125.0)))
	var pad_w := 0.3 if bool(def.get("thumb_pad", false)) else 0.15
	var idx_dir := (hs.chains.Index.base as Vector3).normalized() if (hs.chains as Dictionary).has("Index") else Vector3(_sgn(side), 0, 0)
	var use_close := not bool(def.get("thumb_pad", false))
	var is_pad := str(def.get("grip", "")) == "pad"
	var eval := func(v: Vector3) -> Array:
		var root := _thumb_root(side, d, axis, v)
		var pre := [root, Quaternion.IDENTITY, Quaternion.IDENTITY]
		var angs := _close_chain(Quaternion.IDENTITY, p0, offs, pre, faxis, 1.0, dflt, ranges, sdf, wthick, eth) if use_close else _wrap_chain(Quaternion.IDENTITY, p0, offs, pre, faxis, 1.0, dflt, ranges, sdf, wthick, eth)
		var r := Quaternion.IDENTITY
		var p := p0
		var c := 0.0
		for i in 3:
			r = r * (pre[i] as Quaternion) * Quaternion(faxis, float(angs[i]))
			var q: Vector3 = p + r * (offs[i] as Vector3)
			for pt in [p.lerp(q, 0.5), q]:
				var lack := float(eth[i]) - float(sdf.call(pt))
				if lack > 0.0:
					c += lack * lack_w
			p = q
		# 親指の付け根は手首の側へは向かない (人差し指の側か、それと直角まで)
		var dm := root * d
		var back := -0.25 - dm.dot(fdir)
		if back > 0.0:
			c += back * 0.3
		if open_max > 0.0:
			# 人の手の範囲: 親指の付け根の骨は、人差し指の向きから open_max より開かない。手の甲の側へは反らない
			var over := dm.angle_to(idx_dir) - open_max
			if over > 0.0:
				c += over * 2.0
			var rise := dm.y - d.y - 0.17
			if rise > 0.0:
				c += rise * 2.0
		if pad_to != Vector3.ZERO:
			# 親指の先の骨の腹 (曲げると先が動く向き) を pad_to へ向ける。爪は反対を向く
			var pad := (r * faxis).cross(r * (offs[2] as Vector3)).normalized()
			c += pad_w * (1.0 - pad.dot(pad_to))
		var reg := 0.012 * (v.x * v.x) + 0.003 * absf(v.z) if is_pad else 0.004 * (absf(v.x) + absf(v.z))
		c += float(goal.call(p)) + reg
		return [c, angs, root]
	var best := Vector3(clampf(0.0, float(tyaw[0]), float(tyaw[1])), clampf(float(th[0]), float(tmeta[0]), float(tmeta[1])), clampf(0.0, float(troll[0]), float(troll[1])))
	var best_r: Array = eval.call(best)
	var step := Vector3(0.48, 0.38, 0.56)
	if prev.has("v"):
		var pv: Vector3 = prev.v
		best = Vector3(clampf(pv.x, float(tyaw[0]), float(tyaw[1])), clampf(pv.y, float(tmeta[0]), float(tmeta[1])), clampf(pv.z, float(troll[0]), float(troll[1])))
		best_r = eval.call(best)
		step *= 0.35
	else:
		var ny := int(round((float(tyaw[1]) - float(tyaw[0])) / step.x))
		var nm := int(round((float(tmeta[1]) - float(tmeta[0])) / step.y))
		var nr := int(round((float(troll[1]) - float(troll[0])) / step.z))
		for iy in ny + 1:
			for im in nm + 1:
				for ir in nr + 1:
					var v := Vector3(clampf(float(tyaw[0]) + iy * step.x, float(tyaw[0]), float(tyaw[1])),
						clampf(float(tmeta[0]) + im * step.y, float(tmeta[0]), float(tmeta[1])),
						clampf(float(troll[0]) + ir * step.z, float(troll[0]), float(troll[1])))
					var rr: Array = eval.call(v)
					if float(rr[0]) < float(best_r[0]):
						best_r = rr
						best = v
	# 細かく詰める
	for _round in 4:
		step *= 0.5
		var cur := best
		for dx in [-1, 0, 1]:
			for dy in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					var v := cur + Vector3(dx * step.x, dy * step.y, dz * step.z)
					v = Vector3(clampf(v.x, float(tyaw[0]), float(tyaw[1])), clampf(v.y, float(tmeta[0]), float(tmeta[1])), clampf(v.z, float(troll[0]), float(troll[1])))
					var rr: Array = eval.call(v)
					if float(rr[0]) < float(best_r[0]):
						best_r = rr
						best = v
	var root_q: Quaternion = best_r[2]
	var angs_out: Array = (best_r[1] as Array).duplicate()
	if def.has("thumb_relax"):
		# 自然な手では親指は伸び切らず、わずかに曲がる: 衝突判定後に曲げるため、面に沈むなら曲げ量を縮小して貫通を防ぐ
		var rx: Array = def.thumb_relax
		var l1 := (offs[0] as Vector3).length()
		var l2 := (offs[1] as Vector3).length()
		var l3 := (offs[2] as Vector3).length()
		var d1 := float(rx[0])
		var d2 := float(rx[1])
		var check_relax := func(s_rx: float) -> Array:
			var a1 := clampf(float(angs_out[1]) + d1 * s_rx, float(ranges[1][0]), float(ranges[1][1]))
			var a2 := clampf(float(angs_out[2]) + d2 * s_rx, float(ranges[2][0]), float(ranges[2][1]))
			var lift := (d1 * s_rx * (l2 + l3) + d2 * s_rx * l3) / maxf(l1 + l2 + l3, 1e-5) * 0.5
			var rq := (root_q * Quaternion(faxis, -lift)).normalized()
			var r_chk := rq
			var p_chk: Vector3 = p0 + r_chk * (offs[0] as Vector3)
			var ok_rx := true
			var ta := [0.0, a1, a2]
			for j in range(1, 3):
				r_chk = r_chk * Quaternion(faxis, ta[j])
				var q_chk: Vector3 = p_chk + r_chk * (offs[j] as Vector3)
				for pt in [p_chk.lerp(q_chk, 0.5), q_chk]:
					if float(sdf.call(pt)) < float(tth[j]):
						ok_rx = false
						break
				if not ok_rx:
					break
				p_chk = q_chk
			return [ok_rx, rq, a1, a2]
		var lo_s := 0.0
		var hi_s := 1.0
		var best_rx: Array = check_relax.call(1.0)
		if not bool(best_rx[0]):
			best_rx = [true, root_q, angs_out[1], angs_out[2]]
			for _bi in 5:
				var mid_s := (lo_s + hi_s) * 0.5
				var tr: Array = check_relax.call(mid_s)
				if bool(tr[0]):
					lo_s = mid_s
					best_rx = tr
				else:
					hi_s = mid_s
		root_q = best_rx[1]
		angs_out[1] = float(best_rx[2])
		angs_out[2] = float(best_rx[3])
	return {"v": best, "root": root_q, "angs": angs_out, "axis": faxis, "cost": best_r[0]}


## 手のひら・指の付け根が小物の面から外に出るための、手の動き (小物はこの逆へ動かす)
func _grip_push(hs: Dictionary, side: String, fingers: Dictionary, thumb: Dictionary, sdf: Callable) -> Vector3:
	var thick: float = hs.thick
	var f := _sgn(side)
	# [点, 面から離したい距離]
	var pts := [[hs.palm as Vector3, 0.002]]
	for fn in fingers:
		var ch: Dictionary = hs.chains[fn]
		var r := Quaternion(Vector3.UP, f * float(SPREAD[fn])) * Quaternion(Vector3(0, 0, 1), -f * float((fingers[fn] as Array)[0]))
		var p0: Vector3 = ch.base
		var p1: Vector3 = p0 + r * (ch.offs[0] as Vector3)
		pts.append([p0, thick])
		pts.append([p0.lerp(p1, 0.5), thick * 0.9])
	if (hs.chains as Dictionary).has("Thumb"):
		var tch: Dictionary = hs.chains.Thumb
		var t0: Vector3 = tch.base
		var t1: Vector3 = t0 + (thumb.root as Quaternion) * (tch.offs[0] as Vector3)
		pts.append([t0, thick * 0.8])
		pts.append([t0.lerp(t1, 0.5), thick * 0.8])
		pts.append([t1, thick * 0.8])
	# 手の皮膚 (手のひら・手の甲・縁・親指の付け根のふくらみ): モデルの面から
	var has_t: bool = (hs.chains as Dictionary).has("Thumb") and thumb.has("root")
	var tb: Vector3 = (hs.chains.Thumb as Dictionary).base if has_t else Vector3.ZERO
	var tq: Quaternion = thumb.root if has_t else Quaternion.IDENTITY
	for e in hs.get("skin", []):
		var v: Vector3 = e[0]
		var wt: float = float(e[1]) if has_t else 0.0
		# 親指の付け根の骨の重みの分だけ、親指と一緒に回す
		pts.append([v.lerp(tb + tq * (v - tb), wt), 0.0015])
	var push := Vector3.ZERO
	for _it in 8:
		var worst := 0.0
		var dir := Vector3.ZERO
		for e in pts:
			var p: Vector3 = (e[0] as Vector3) + push
			var lack: float = float(e[1]) - float(sdf.call(p))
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


var _skin_cache := {}


## 手の皮膚の点が小物に入っている深さの合計 (親指の付け根の分は親指の向きで動かす)
static func _skin_inside(hs: Dictionary, thumb: Dictionary, sdf: Callable) -> float:
	var has_t: bool = (hs.chains as Dictionary).has("Thumb") and thumb.has("root")
	var tb: Vector3 = (hs.chains.Thumb as Dictionary).base if has_t else Vector3.ZERO
	var tq: Quaternion = thumb.root if has_t else Quaternion.IDENTITY
	var sum := 0.0
	for e in hs.get("skin", []):
		var v: Vector3 = e[0]
		var d := float(sdf.call(v.lerp(tb + tq * (v - tb), float(e[1]) if has_t else 0.0)))
		if d < -0.0005:
			sum -= d
	return sum


## 手の皮膚の点 (立った姿勢。手首を原点に、モデルの軸で)。手の骨と親指の付け根の骨 (親指の付け根のふくらみ・
## 親指と人差し指の間) で動く所。[点, 親指の付け根の骨の重み] の並び。頂点だけでなく面の辺の上も取る
## (薄い板が頂点の間を抜けないように)。4mm の升ごとに 1 点に間引く
func _hand_skin(runtime: Node3D, humanoid, side: String) -> Array:
	var skel: Skeleton3D = humanoid.skeleton
	var key := "%d|%s" % [skel.get_instance_id(), side]
	if _skin_cache.has(key):
		return _skin_cache[key]
	var out := []
	var hand_i: int = humanoid.get_bone_idx(side + "Hand")
	var th_i: int = humanoid.get_bone_idx(side + "ThumbMetacarpal")
	if hand_i < 0:
		_skin_cache[key] = out
		return out
	var inv := runtime.global_transform.affine_inverse()
	var wr: Vector3 = inv * (skel.global_transform * skel.get_bone_global_rest(hand_i).origin)
	var seen := {}
	for mi in skel.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or m.skin == null:
			continue
		var bkind := PackedByteArray()   # 0: ほか / 1: 手 / 2: 親指の付け根
		bkind.resize(m.skin.get_bind_count())
		var any := false
		for bi in m.skin.get_bind_count():
			var bb := m.skin.get_bind_bone(bi)
			if bb < 0:
				bb = skel.find_bone(m.skin.get_bind_name(bi))
			bkind[bi] = 1 if bb == hand_i else (2 if bb == th_i and th_i >= 0 else 0)
			any = any or bkind[bi] != 0
		if not any:
			continue
		var xf: Transform3D = inv * m.global_transform
		for si in m.mesh.get_surface_count():
			var arr := m.mesh.surface_get_arrays(si)
			var verts = arr[Mesh.ARRAY_VERTEX]
			var bones = arr[Mesh.ARRAY_BONES]
			var wts = arr[Mesh.ARRAY_WEIGHTS]
			if verts == null or bones == null or wts == null or (verts as PackedVector3Array).is_empty():
				continue
			var nv: int = (verts as PackedVector3Array).size()
			var per: int = (wts as PackedFloat32Array).size() / nv
			if per <= 0:
				continue
			var kind := PackedFloat32Array()   # 親指の付け根の重みの割合 (-1: 手にも親指の付け根にも付いていない)
			kind.resize(nv)
			var pos := PackedVector3Array()
			pos.resize(nv)
			for vi in nv:
				var w1 := 0.0
				var w2 := 0.0
				for k in per:
					var bi: int = bones[vi * per + k]
					if bi >= 0 and bi < bkind.size():
						if bkind[bi] == 1:
							w1 += float(wts[vi * per + k])
						elif bkind[bi] == 2:
							w2 += float(wts[vi * per + k])
				kind[vi] = w2 / (w1 + w2) if w1 + w2 >= 0.7 else -1.0
				pos[vi] = xf * (verts[vi] as Vector3) - wr
			var cand := []
			for vi in nv:
				if kind[vi] >= 0.0:
					cand.append([pos[vi], kind[vi]])
			var ind = arr[Mesh.ARRAY_INDEX]
			if ind != null:
				for ti in range(0, (ind as PackedInt32Array).size() - 2, 3):
					for e in 3:
						var ia: int = ind[ti + e]
						var ib: int = ind[ti + (e + 1) % 3]
						if kind[ia] < 0.0 or kind[ib] < 0.0:
							continue
						var pa: Vector3 = pos[ia]
						var pb: Vector3 = pos[ib]
						var n := int(ceil(pa.distance_to(pb) / 0.008))
						for j in range(1, n):
							cand.append([pa.lerp(pb, float(j) / n), lerpf(kind[ia], kind[ib], float(j) / n)])
			for c in cand:
				var p: Vector3 = c[0]
				if p.length() > 0.16:
					continue
				var cell := Vector3i(floori(p.x / 0.008), floori(p.y / 0.008), floori(p.z / 0.008))
				if seen.has(cell):
					continue
				seen[cell] = true
				out.append([p, float(c[1])])
	_skin_cache[key] = out
	return out


## 小物の形がないときの、決まった角度の握り
func _fixed_finger_q(def: Dictionary, side: String) -> Dictionary:
	var f := _sgn(side)
	var a := float(def.get("curl", 1.0))
	var cj: Array = def.get("curl_j", [0.95, 1.1, 0.75])
	var out := {}
	for fn in FINGERS:
		var names := [side + fn + "Proximal", side + fn + "Intermediate", side + fn + "Distal"]
		for i in 3:
			var q := Quaternion(Vector3(0, 0, 1), -f * a * float(cj[i]) * float(CURL_MULT[fn]))
			if i == 0:
				q = Quaternion(Vector3.UP, f * float(SPREAD[fn])) * q
			out[names[i]] = q.normalized()
	var th: Array = def.get("thumb", [0.4, 0.4, 0.3])
	var axis := Vector3(0.8, 0.0, -0.6 * f).normalized()
	var tn := [side + "ThumbMetacarpal", side + "ThumbProximal", side + "ThumbDistal"]
	for i in 3:
		out[tn[i]] = Quaternion(axis, float(th[i]))
	return out


## 制約 (前腕のひねりの骨など) が動いた後で、腕を動かした手を決めた向きに戻す (手の中で小物がずれないように)
func pin_hands(runtime: Node3D, humanoid, composed: Dictionary = {}) -> void:
	if _pin.is_empty() or humanoid == null or humanoid.skeleton == null:
		return
	var skel: Skeleton3D = humanoid.skeleton
	var M := (runtime.global_transform.affine_inverse() * skel.global_transform).basis.orthonormalized()
	for side in _pin:
		var idx: int = humanoid.get_bone_idx(side + "Hand")
		var par := skel.get_bone_parent(idx)
		if idx < 0 or par < 0:
			continue
		var want: Basis = M.inverse() * Basis(_pin[side] as Quaternion) * M * skel.get_bone_global_rest(idx).basis.orthonormalized()
		var local := skel.get_bone_global_pose(par).basis.orthonormalized().inverse() * want
		skel.set_bone_pose_rotation(idx, local.orthonormalized().get_rotation_quaternion())
		if not composed.is_empty():
			var par_w := _chain_rot(humanoid, composed, side + "LowerArm")
			composed[side + "Hand"] = (par_w.inverse() * (_pin[side] as Quaternion)).normalized()
	if _node != null and prop_id != "" and PROPS.has(prop_id) and str(PROPS[prop_id].get("kind", "")) == "single" and _pin.has(hand):
		var def: Dictionary = PROPS[prop_id]
		var sol := _grip_for(runtime, humanoid, def, hand)
		var root_inv := runtime.global_transform.affine_inverse()
		var wr := _pos(humanoid, root_inv, hand + "Hand")
		var q_hd: Quaternion = _pin[hand]
		_place(Transform3D(Basis(q_hd), wr) * (sol.hp as Transform3D))


## 覚えた握りの形に指を合わせる (トラッキングの指より優先)
func _pose_fingers(humanoid, composed: Dictionary, sol: Dictionary, w: float) -> void:
	if w <= 0.001:
		return
	var fq: Dictionary = sol.fq
	for bname in fq:
		if humanoid.has_bone(bname):
			_set_finger(humanoid, composed, bname, fq[bname], w)


## 覚えた握りに合わせて腕を動かす: 小物の置き場所 P から手首の位置と向きを出す
func _reach_grip(runtime: Node3D, humanoid, composed: Dictionary, side: String, P: Transform3D, sol: Dictionary, w: float, ctx: Dictionary) -> void:
	var H := P * (sol.hp as Transform3D).affine_inverse()
	_solve_arm(runtime, humanoid, composed, side, H.origin, H.basis.orthonormalized().get_rotation_quaternion(), w, ctx)


## 今の手 (骨の位置と向き)
func _hand_xf(humanoid, root_inv: Transform3D, composed: Dictionary, side: String) -> Transform3D:
	return Transform3D(Basis(_chain_rot(humanoid, composed, side + "Hand")), _pos(humanoid, root_inv, side + "Hand"))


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
		defaults: Array, ranges: Array, sdf: Callable, thick: float, thicks: Array = []) -> Array:
	var angs := [0.0, 0.0, 0.0]
	for j in 3:
		var lo: float = ranges[j][0]
		var hi: float = ranges[j][1]
		var dflt := clampf(float(defaults[j]), lo, hi)
		angs[j] = lo
		var gap0 := _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick, false, thicks)
		if gap0 < 0.0:
			# どの角度でも、まっすぐ伸ばした先が面に掛かる: この関節の骨だけで見て、面から出る角度のうち
			# 握りの形にいちばん近いものにする (その先の関節はこのあと曲げて面に沿わせる)
			var best := lo
			var best_g := -INF
			var best_ok := INF
			var x := lo
			while x <= hi + 1e-4:
				angs[j] = x
				var g := _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick, true, thicks)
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
			if _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick, false, thicks) < 0.0:
				# 触れた: 間を詰める
				var bad := nx
				ok = x2
				for _i in 4:
					var mid := (ok + bad) * 0.5
					angs[j] = mid
					if _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick, false, thicks) < 0.0:
						bad = mid
					else:
						ok = mid
				hit = true
				break
			x2 = nx
		# 触れたらそこで止め、触れなければ握りの形まで曲げる
		angs[j] = ok if hit else dflt
	return angs


## 指 1 本を、3 つの関節を一緒に (握りの形 shape の比で) 曲げて閉じる。ある骨が面に触れたら、
## その骨より付け根の関節はそこで止め、先の関節だけ曲げ続ける。指の腹が付け根から順に面に沿う
## (付け根から一つずつ触れるまで曲げると、まっすぐな指がてこのように倒れ、付け根だけ曲がって先が伸びる)
static func _close_chain(q_hand: Quaternion, p0: Vector3, offs: Array, pre: Array, axis: Vector3, sgn: float,
		shape: Array, ranges: Array, sdf: Callable, thick: float, thicks: Array = []) -> Array:
	var angs := [float(ranges[0][0]), float(ranges[1][0]), float(ranges[2][0])]
	for j in 3:
		angs[j] = clampf(0.0, float(ranges[j][0]), float(ranges[j][1]))
	var free := 1 if (float(ranges[0][0]) == 0.0 and float(ranges[0][1]) == 0.0) else 0
	for j in range(free, 3):
		if _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, j, sdf, thick, true, thicks) < 0.0:
			# 伸ばしたままで面に掛かる: 付け根から順の決め方にまかせる
			return _wrap_chain(q_hand, p0, offs, pre, axis, sgn, shape, ranges, sdf, thick, thicks)
	var rate := []
	var total := 0.0
	for j in 3:
		rate.append(0.0 if j < free else maxf(0.05, float(shape[j])))
		total += float(rate[j])
	var t := 0.0
	var dt := 0.05 / maxf(total / float(3 - free), 0.05)
	var t_max := 1.0
	while free < 3 and t < t_max - 1e-5:
		var nt := minf(t + dt, t_max)
		var prev := angs.duplicate()
		var moved := false
		for j in range(free, 3):
			var na := clampf(float(rate[j]) * nt, float(ranges[j][0]), float(ranges[j][1]))
			if na != float(angs[j]):
				moved = true
			angs[j] = na
		if not moved:
			break
		var hit := -1
		for k in range(free, 3):
			if _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, k, sdf, thick, true, thicks) < 0.0:
				hit = k
				break
		if hit < 0:
			t = nt
			continue
		# 触れた: この一歩の中で、触れる直前まで詰める
		var lo_t := t
		var hi_t := nt
		for _i in 5:
			var mid := (lo_t + hi_t) * 0.5
			for j in range(free, 3):
				angs[j] = clampf(float(rate[j]) * mid, float(ranges[j][0]), float(ranges[j][1]))
			if _chain_gap(q_hand, p0, offs, pre, axis, sgn, angs, hit, sdf, thick, true, thicks) < 0.0:
				hi_t = mid
			else:
				lo_t = mid
		for j in range(free, 3):
			angs[j] = clampf(float(rate[j]) * lo_t, float(ranges[j][0]), float(ranges[j][1])) if lo_t > t else float(prev[j])
		t = lo_t
		free = hit + 1
		# 一度触れたら、残りの関節は握りの形を越えても過度に巻き込まない範囲で面に沿わせる
		t_max = 1.35
	return angs


## 関節 j から先の指と、面との隙間 (いちばん近い所。皮膚の厚み thick を引いたもの)
static func _chain_gap(q_hand: Quaternion, p0: Vector3, offs: Array, pre: Array, axis: Vector3, sgn: float,
		angs: Array, j: int, sdf: Callable, thick: float, only_j := false, thicks: Array = []) -> float:
	var r := q_hand
	var p := p0
	var gap := INF
	for i in 3:
		r = r * (pre[i] as Quaternion) * Quaternion(axis, sgn * float(angs[i]))
		var q: Vector3 = p + r * (offs[i] as Vector3)
		if i == j or (i > j and not only_j):
			var th_i: float = float(thicks[i]) if thicks.size() > i else thick
			gap = minf(gap, minf(float(sdf.call(p.lerp(q, 0.5))), float(sdf.call(q))) - th_i)
		p = q
	return gap


## 今の小物の形の距離関数 (モデルの中の点 → 面までの距離 m)。形がなければ無効な Callable
func _node_sdf() -> Callable:
	var loc := _node_local_sdf()
	if not loc.is_valid():
		return Callable()
	var inv := _node.transform.affine_inverse()
	return func(p: Vector3) -> float: return float(loc.call(inv * p))


## 今の小物の形の距離関数 (小物の中の座標で)
func _node_local_sdf() -> Callable:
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
	var inv := inst_xf.affine_inverse()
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
	var meshes := inst.find_children("*", "MeshInstance3D", true, false)
	if inst is MeshInstance3D:
		meshes.append(inst)
	for mi in meshes:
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

const PAD_LO := Vector3(-0.096, -0.088, -0.056)
const PAD_HI := Vector3(0.096, 0.064, 0.040)
const PAD_STEP := 0.008


static func _pad_dims() -> Vector3i:
	var n := ((PAD_HI - PAD_LO) / PAD_STEP).round() + Vector3.ONE
	return Vector3i(int(n.x), int(n.y), int(n.z))


static func _ensure_pad_grid() -> void:
	if not _pad_grid.is_empty():
		return
	var n := _pad_dims()
	var g := PackedFloat32Array()
	g.resize(n.x * n.y * n.z)
	var half_x := (n.x - 1) / 2
	for iz in n.z:
		for iy in n.y:
			for ix in range(half_x, n.x):
				var val := _pad_body(PAD_LO + Vector3(ix, iy, iz) * PAD_STEP)
				var row := (iz * n.y + iy) * n.x
				g[row + ix] = val
				g[row + (n.x - 1 - ix)] = val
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
	var d := _round_box(p, Vector3(0.0, 0.007, -0.002), Vector3(0.032, 0.020, 0.015), 0.013)
	d = _smin(d, _ellipsoid(p, Vector3(0.0, 0.013, -0.003), Vector3(0.048, 0.021, 0.019)), 0.014)
	for s in [-1.0, 1.0]:
		d = _smin(d, _ellipsoid(p, Vector3(s * 0.0405, 0.009, -0.0035), Vector3(0.0365, 0.0295, 0.0205)), 0.016)
	for s in [-1.0, 1.0]:
		var g := _round_cone(Vector3(p.x, p.y, p.z * 1.06), Vector3(s * 0.0435, -0.004, -0.0095), Vector3(s * 0.0595, -0.051, -0.021), 0.0245, 0.0185)
		d = _smin(d, g, 0.020)
	d = _smax(d, -_ellipsoid(p, Vector3(0.0, -0.043, -0.004), Vector3(0.032, 0.031, 0.07)), 0.013)
	var x := p.x
	var y := p.y
	var face := p.z - (0.0162 - 1.15 * x * x - 1.0 * (y - 0.012) * (y - 0.012) + 0.9 * pow(maxf(-0.018 - y, 0.0), 1.5) * 6.0)
	d = _smax(d, face, 0.006)
	var back := -(p.z + 0.0205 + 0.85 * x * x + 1.05 * (y - 0.012) * (y - 0.012) + 0.55 * maxf(-0.004 - y, 0.0))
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
