class_name VrmaWriter
extends RefCounted
## 動きを VRM Animation (.vrma, VRMC_vrm_animation 1.0) のファイルにする。
## 骨の基本の姿勢は T ポーズで、どの骨も回転なしなので、VRM 正規化空間の回転をそのまま書ける。
##
## data:
##   times: PackedFloat32Array (秒)
##   bones: {ボーン名: PackedFloat32Array (x, y, z, w の繰り返し)}
##   hips:  PackedFloat32Array (x, y, z の繰り返し。腰の高さを 1 とした移動)
##   expressions: {表情名: PackedFloat32Array}
##   gaze:  PackedFloat32Array (頭から見た目の向き。x, y, z, w の繰り返し。無ければ空)
##   rest:  {ボーン名: Vector3} (T ポーズでの位置。無ければ標準の体型)

const PRESETS := ["happy", "angry", "sad", "relaxed", "surprised", "neutral", "aa", "ih", "ou", "ee", "oh",
	"blink", "blinkLeft", "blinkRight"]
const PARENTS := {
	"hips": "", "spine": "hips", "chest": "spine", "upperChest": "chest", "neck": "upperChest", "head": "neck", "jaw": "head",
	"Shoulder": "upperChest", "UpperArm": "Shoulder", "LowerArm": "UpperArm", "Hand": "LowerArm",
	"UpperLeg": "hips", "LowerLeg": "UpperLeg", "Foot": "LowerLeg", "Toes": "Foot",
	"ThumbMetacarpal": "Hand", "ThumbProximal": "ThumbMetacarpal", "ThumbDistal": "ThumbProximal",
	"IndexProximal": "Hand", "IndexIntermediate": "IndexProximal", "IndexDistal": "IndexIntermediate",
	"MiddleProximal": "Hand", "MiddleIntermediate": "MiddleProximal", "MiddleDistal": "MiddleIntermediate",
	"RingProximal": "Hand", "RingIntermediate": "RingProximal", "RingDistal": "RingIntermediate",
	"LittleProximal": "Hand", "LittleIntermediate": "LittleProximal", "LittleDistal": "LittleIntermediate",
}


## 標準の体型 (身長およそ 1.6 m) の T ポーズの骨の位置
static func default_rest() -> Dictionary:
	var r := {
		"hips": Vector3(0, 0.92, 0), "spine": Vector3(0, 0.98, 0), "chest": Vector3(0, 1.09, 0), "upperChest": Vector3(0, 1.2, 0),
		"neck": Vector3(0, 1.34, 0), "head": Vector3(0, 1.42, 0.01),
		"leftShoulder": Vector3(0.025, 1.3, 0), "leftUpperArm": Vector3(0.12, 1.3, 0),
		"leftLowerArm": Vector3(0.36, 1.3, 0), "leftHand": Vector3(0.59, 1.3, 0),
		"leftUpperLeg": Vector3(0.08, 0.88, 0), "leftLowerLeg": Vector3(0.08, 0.48, 0),
		"leftFoot": Vector3(0.08, 0.08, -0.01), "leftToes": Vector3(0.08, 0.02, 0.1),
		"leftThumbMetacarpal": Vector3(0.61, 1.29, 0.025), "leftThumbProximal": Vector3(0.64, 1.28, 0.05), "leftThumbDistal": Vector3(0.665, 1.28, 0.07),
	}
	for f in [["Index", 0.025, 0.0], ["Middle", 0.005, 0.004], ["Ring", -0.013, 0.0], ["Little", -0.031, -0.008]]:
		r["left%sProximal" % f[0]] = Vector3(0.675 + f[2], 1.3, f[1])
		r["left%sIntermediate" % f[0]] = Vector3(0.71 + f[2], 1.3, f[1])
		r["left%sDistal" % f[0]] = Vector3(0.73 + f[2], 1.3, f[1])
	for k in r.keys():
		if str(k).begins_with("left"):
			var v: Vector3 = r[k]
			r["right" + str(k).substr(4)] = Vector3(-v.x, v.y, v.z)
	return r


static func parent_of(bone: String) -> String:
	if PARENTS.has(bone):
		return PARENTS[bone]
	for side in ["left", "right"]:
		if bone.begins_with(side):
			var p: String = PARENTS.get(bone.substr(side.length()), "")
			return p if p in ["", "hips", "upperChest"] else side + p
	return ""


## 失敗したら理由の文字列、成功なら "" を返す
static func write(path: String, data: Dictionary) -> String:
	var times: PackedFloat32Array = data.get("times", PackedFloat32Array())
	var n := times.size()
	if n < 2:
		return "no frames"
	var rest: Dictionary = data.get("rest", {})
	if not rest.has("hips"):
		rest = default_rest()
	var bin := PackedByteArray()
	var views: Array = []
	var accs: Array = []
	var nodes: Array = []
	var samplers: Array = []
	var channels: Array = []

	var add_acc := func(v: PackedFloat32Array, type: String, count: int) -> int:
		views.append({"buffer": 0, "byteOffset": bin.size(), "byteLength": v.size() * 4})
		bin.append_array(v.to_byte_array())
		accs.append({"bufferView": views.size() - 1, "componentType": 5126, "count": count, "type": type})
		return accs.size() - 1

	var t_acc: int = add_acc.call(times, "SCALAR", n)
	accs[t_acc]["min"] = [times[0]]
	accs[t_acc]["max"] = [times[n - 1]]
	var add_track := func(node: int, prop: String, v: PackedFloat32Array, type: String) -> void:
		samplers.append({"input": t_acc, "output": add_acc.call(v, type, n), "interpolation": "LINEAR"})
		channels.append({"sampler": samplers.size() - 1, "target": {"node": node, "path": prop}})

	# 骨 (親が先に並ぶように置く)
	var human := {}
	var index := {}
	var pending: Array = rest.keys()
	while not pending.is_empty():
		var later: Array = []
		for b in pending:
			var p := parent_of(str(b))
			while p != "" and not rest.has(p):  # 体に無い骨は飛ばして、その上の骨につなぐ
				p = parent_of(p)
			if p != "" and not index.has(p):
				later.append(b)
				continue
			if p == "" and str(b) != "hips":
				continue  # 目など、動きに入れない骨
			var off: Vector3 = rest[b] - (rest[p] if p != "" else Vector3.ZERO)
			index[b] = nodes.size()
			nodes.append({"name": str(b), "translation": [off.x, off.y, off.z]})
			human[b] = {"node": index[b]}
			if p != "":
				var pn: Dictionary = nodes[index[p]]
				if not pn.has("children"):
					pn["children"] = []
				pn["children"].append(index[b])
		if later.size() == pending.size():
			return "bad skeleton"
		pending = later
	var roots: Array = [index["hips"]]

	var bones: Dictionary = data.get("bones", {})
	for b in bones:
		if index.has(b) and (bones[b] as PackedFloat32Array).size() == n * 4:
			add_track.call(index[b], "rotation", bones[b], "VEC4")
	var hips: PackedFloat32Array = data.get("hips", PackedFloat32Array())
	if hips.size() == n * 3:
		var base: Vector3 = rest["hips"]
		var moved := PackedFloat32Array()
		moved.resize(n * 3)
		for i in n:
			moved[i * 3] = base.x + hips[i * 3] * base.y
			moved[i * 3 + 1] = base.y + hips[i * 3 + 1] * base.y
			moved[i * 3 + 2] = base.z + hips[i * 3 + 2] * base.y
		add_track.call(index["hips"], "translation", moved, "VEC3")

	# 表情 (ノードの x の位置が強さ)
	var ext := {"specVersion": "1.0", "humanoid": {"humanBones": human}}
	var exprs: Dictionary = data.get("expressions", {})
	var groups := {"preset": {}, "custom": {}}
	for e in exprs:
		var w: PackedFloat32Array = exprs[e]
		if w.size() != n:
			continue
		var v := PackedFloat32Array()
		v.resize(n * 3)
		for i in n:
			v[i * 3] = clampf(w[i], 0.0, 1.0)
		var node := nodes.size()
		nodes.append({"name": "expression_" + str(e)})
		roots.append(node)
		add_track.call(node, "translation", v, "VEC3")
		groups["preset" if e in PRESETS else "custom"][e] = {"node": node}
	var used := {}
	for g in groups:
		if not groups[g].is_empty():
			used[g] = groups[g]
	if not used.is_empty():
		ext["expressions"] = used

	# 視線 (ノードの回転が、頭から見た目の向き)
	var gaze: PackedFloat32Array = data.get("gaze", PackedFloat32Array())
	if gaze.size() == n * 4:
		var node := nodes.size()
		nodes.append({"name": "lookAt"})
		roots.append(node)
		add_track.call(node, "rotation", gaze, "VEC4")
		ext["lookAt"] = {"node": node, "offsetFromHeadBone": [0.0, 0.06, 0.0]}

	var gltf := {
		"asset": {"version": "2.0", "generator": "UtsushiMirror"},
		"extensionsUsed": ["VRMC_vrm_animation"],
		"extensions": {"VRMC_vrm_animation": ext},
		"scene": 0, "scenes": [{"nodes": roots}], "nodes": nodes,
		"animations": [{"name": path.get_file().get_basename(), "samplers": samplers, "channels": channels}],
		"accessors": accs, "bufferViews": views, "buffers": [{"byteLength": bin.size()}],
	}
	var js := JSON.stringify(gltf).to_utf8_buffer()
	while js.size() % 4 != 0:
		js.append(0x20)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return error_string(FileAccess.get_open_error())
	f.store_32(0x46546C67)  # "glTF"
	f.store_32(2)
	f.store_32(12 + 8 + js.size() + 8 + bin.size())
	f.store_32(js.size())
	f.store_32(0x4E4F534A)  # "JSON"
	f.store_buffer(js)
	f.store_32(bin.size())
	f.store_32(0x004E4942)  # "BIN"
	f.store_buffer(bin)
	var err := f.get_error()
	f.close()
	if err != OK:
		DirAccess.remove_absolute(tmp)
		return error_string(err)
	err = DirAccess.rename_absolute(tmp, path)
	return "" if err == OK else error_string(err)


## フォルダ dir の中で、まだ使われていない <base>.vrma のパス
static func free_path(dir: String, base: String) -> String:
	base = base.validate_filename().strip_edges()
	if base == "":
		base = "motion"
	var p := dir.path_join(base + ".vrma")
	var i := 2
	while FileAccess.file_exists(p):
		p = dir.path_join("%s_%d.vrma" % [base, i])
		i += 1
	return p
