class_name VrmInspector
extends RefCounted

## VRM ファイルを読み直して、モデルの規模 (ポリゴン数・骨の数など) と meta (利用条件) を集める。
## 読み込み済みのシーンではなく元の glTF を数えるので、アプリが足した小物などは混ざらない。
## 画像は中身を展開せず、見出しだけを読んで大きさを調べる。
## 値が取れない項目は、結果の辞書に入れない。

const REQUIRED_BONES_COMMON := [
	"hips", "spine", "head",
	"leftUpperArm", "leftLowerArm", "leftHand", "rightUpperArm", "rightLowerArm", "rightHand",
	"leftUpperLeg", "leftLowerLeg", "leftFoot", "rightUpperLeg", "rightLowerLeg", "rightFoot",
]


static func inspect(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "Failed to open file: " + path}
	var file_size := f.get_length()
	if file_size < 20 or f.get_32() != 0x46546C67:
		return {"ok": false, "error": "Invalid GLB: " + path}
	f.seek(12)
	var json_len := f.get_32()
	if f.get_32() != 0x4E4F534A or 20 + json_len > file_size:
		return {"ok": false, "error": "Missing or invalid JSON chunk"}
	var parsed: Variant = JSON.parse_string(f.get_buffer(json_len).get_string_from_utf8())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "error": "Failed to parse GLB JSON chunk"}
	# BIN の中身は、JSON の次の塊の見出し 8 バイトの後から
	var res := inspect_gltf(parsed, f, 20 + json_len + 8)
	res["stats"]["file_bytes"] = file_size
	res["ok"] = true
	return res


## f が null なら、BIN を読む項目 (画像の大きさなど) を省く
static func inspect_gltf(j: Dictionary, f: FileAccess = null, bin_start: int = 0) -> Dictionary:
	var exts: Dictionary = j.get("extensions", {})
	var is_v1 := exts.has("VRMC_vrm")
	var vrm: Dictionary = exts.get("VRMC_vrm", exts.get("VRM", {}))
	var meta: Dictionary = vrm.get("meta", {})
	var s := {"vrm_version": "1.0" if is_v1 else "0.x"}
	_count_meshes(j, s)
	_count_rig(j, s)
	if is_v1:
		_count_vrm1(j, vrm, s)
	else:
		_count_vrm0(j, vrm, s)
	_measure_bounds(j, f, bin_start, s)
	_measure_images(j, _thumbnail_image(j, meta, is_v1), f, bin_start, s)
	return {"stats": s, "meta": meta}


static func _count_meshes(j: Dictionary, s: Dictionary) -> void:
	var accs: Array = j.get("accessors", [])
	var meshes: Array = j.get("meshes", [])
	var tris := 0
	var verts := 0
	var prims := 0
	var skinned := 0
	var basic := 0
	var morphs := 0
	# 同じメッシュを 2 か所に置いていれば 2 回描くので、置いてある所ごとに数える
	for n: Dictionary in j.get("nodes", []):
		var mi := int(n.get("mesh", -1))
		if mi < 0 or mi >= meshes.size():
			continue
		var plist: Array = meshes[mi].get("primitives", [])
		var seen_pos := {}
		var mesh_morphs := 0
		for p: Dictionary in plist:
			prims += 1
			var pos := int(p.get("attributes", {}).get("POSITION", -1))
			var vc := int(accs[pos].get("count", 0)) if pos >= 0 and pos < accs.size() else 0
			# 頂点を分け合っている primitive は 1 回だけ数える
			if not seen_pos.has(pos):
				seen_pos[pos] = true
				verts += vc
			var ii := int(p.get("indices", -1))
			var ic := int(accs[ii].get("count", 0)) if ii >= 0 and ii < accs.size() else vc
			match int(p.get("mode", 4)):
				4:
					tris += ic / 3
				5, 6:
					tris += maxi(ic - 2, 0)
			mesh_morphs = maxi(mesh_morphs, p.get("targets", []).size())
		morphs += mesh_morphs
		# Unity では、表情の形を持つメッシュも Skinned Mesh Renderer になる
		if n.has("skin") or mesh_morphs > 0:
			skinned += 1
		else:
			basic += 1
	s["triangles"] = tris
	s["vertices"] = verts
	s["submeshes"] = prims
	s["skinned_meshes"] = skinned
	s["basic_meshes"] = basic
	s["meshes"] = skinned + basic
	s["blend_shapes"] = morphs
	s["materials"] = j.get("materials", []).size()


static func _count_rig(j: Dictionary, s: Dictionary) -> void:
	var nodes: Array = j.get("nodes", [])
	s["nodes"] = nodes.size()
	var joints := {}
	for sk: Dictionary in j.get("skins", []):
		for n in sk.get("joints", []):
			joints[int(n)] = true
	s["bones"] = joints.size()
	var cons := 0
	for n: Dictionary in nodes:
		if n.get("extensions", {}).has("VRMC_node_constraint"):
			cons += 1
	s["constraints"] = cons


static func _count_vrm1(j: Dictionary, vrm: Dictionary, s: Dictionary) -> void:
	var ex: Dictionary = vrm.get("expressions", {})
	s["expressions"] = ex.get("preset", {}).size() + ex.get("custom", {}).size()
	s["human_bones"] = vrm.get("humanoid", {}).get("humanBones", {}).keys()
	var sb: Dictionary = j.get("extensions", {}).get("VRMC_springBone", {})
	var springs: Array = sb.get("springs", [])
	var jc := 0
	for sp: Dictionary in springs:
		jc += sp.get("joints", []).size()
	s["springs"] = springs.size()
	s["spring_joints"] = jc
	s["spring_colliders"] = sb.get("colliders", []).size()


static func _count_vrm0(j: Dictionary, vrm: Dictionary, s: Dictionary) -> void:
	s["expressions"] = vrm.get("blendShapeMaster", {}).get("blendShapeGroups", []).size()
	var hb: Array = []
	for b: Dictionary in vrm.get("humanoid", {}).get("humanBones", []):
		if int(b.get("node", -1)) >= 0:
			hb.append(str(b.get("bone", "")))
	s["human_bones"] = hb
	# VRM 0.x は根元の骨だけが書いてあり、その子孫が全部揺れる
	var nodes: Array = j.get("nodes", [])
	var sa: Dictionary = vrm.get("secondaryAnimation", {})
	var roots := {}
	for g: Dictionary in sa.get("boneGroups", []):
		for r in g.get("bones", []):
			roots[int(r)] = true
	var moving := {}
	var todo: Array = roots.keys()
	while not todo.is_empty():
		var ni: int = todo.pop_back()
		if moving.has(ni) or ni < 0 or ni >= nodes.size():
			continue
		moving[ni] = true
		for c in nodes[ni].get("children", []):
			todo.append(int(c))
	var cols := 0
	for g: Dictionary in sa.get("colliderGroups", []):
		cols += g.get("colliders", []).size()
	s["springs"] = roots.size()
	s["spring_joints"] = moving.size()
	s["spring_colliders"] = cols


# ---- 大きさ

static func _node_local(n: Dictionary) -> Transform3D:
	var m: Array = n.get("matrix", [])
	if m.size() == 16:
		return Transform3D(
			Basis(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]), Vector3(m[8], m[9], m[10])),
			Vector3(m[12], m[13], m[14]))
	var t: Array = n.get("translation", [0, 0, 0])
	var r: Array = n.get("rotation", [0, 0, 0, 1])
	var sc: Array = n.get("scale", [1, 1, 1])
	var b := Basis(Quaternion(r[0], r[1], r[2], r[3]).normalized()) * Basis.from_scale(Vector3(sc[0], sc[1], sc[2]))
	return Transform3D(b, Vector3(t[0], t[1], t[2]))


static func _world_transforms(nodes: Array) -> Array[Transform3D]:
	var parent := {}
	for i in nodes.size():
		for c in nodes[i].get("children", []):
			parent[int(c)] = i
	var out: Array[Transform3D] = []
	for i in nodes.size():
		var xf := _node_local(nodes[i])
		var p: int = parent.get(i, -1)
		var guard := nodes.size()
		while p >= 0 and guard > 0:
			xf = _node_local(nodes[p]) * xf
			p = parent.get(p, -1)
			guard -= 1
		out.append(xf)
	return out


## 初期姿勢でのモデル全体の箱。スキンの付いたメッシュは、骨に付いた置き場所 (骨の位置 × 逆バインド行列) で置く
static func _measure_bounds(j: Dictionary, f: FileAccess, bin_start: int, s: Dictionary) -> void:
	var nodes: Array = j.get("nodes", [])
	var meshes: Array = j.get("meshes", [])
	var accs: Array = j.get("accessors", [])
	var skins: Array = j.get("skins", [])
	var world := _world_transforms(nodes)
	var box := AABB()
	var has_box := false
	for i in nodes.size():
		var mi := int(nodes[i].get("mesh", -1))
		if mi < 0 or mi >= meshes.size():
			continue
		var xf := world[i]
		var si := int(nodes[i].get("skin", -1))
		if si >= 0 and si < skins.size():
			var js: Array = skins[si].get("joints", [])
			if not js.is_empty() and int(js[0]) < world.size():
				xf = world[int(js[0])] * _first_inverse_bind(j, skins[si], f, bin_start)
		for p: Dictionary in meshes[mi].get("primitives", []):
			var pos := int(p.get("attributes", {}).get("POSITION", -1))
			if pos < 0 or pos >= accs.size():
				continue
			var lo: Array = accs[pos].get("min", [])
			var hi: Array = accs[pos].get("max", [])
			if lo.size() < 3 or hi.size() < 3:
				continue
			var a := Vector3(lo[0], lo[1], lo[2])
			var b := xf * AABB(a, Vector3(hi[0], hi[1], hi[2]) - a)
			box = box.merge(b) if has_box else b
			has_box = true
	if has_box:
		s["size"] = box.size


static func _first_inverse_bind(j: Dictionary, skin: Dictionary, f: FileAccess, bin_start: int) -> Transform3D:
	var accs: Array = j.get("accessors", [])
	var views: Array = j.get("bufferViews", [])
	var ai := int(skin.get("inverseBindMatrices", -1))
	if f == null or ai < 0 or ai >= accs.size():
		return Transform3D.IDENTITY
	var vi := int(accs[ai].get("bufferView", -1))
	if vi < 0 or vi >= views.size():
		return Transform3D.IDENTITY
	f.seek(bin_start + int(views[vi].get("byteOffset", 0)) + int(accs[ai].get("byteOffset", 0)))
	var m := f.get_buffer(64).to_float32_array()
	if m.size() < 16:
		return Transform3D.IDENTITY
	return Transform3D(
		Basis(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]), Vector3(m[8], m[9], m[10])),
		Vector3(m[12], m[13], m[14]))


# ---- 画像

## サムネイルはモデルの見た目に使わないので、テクスチャに数えない
static func _thumbnail_image(j: Dictionary, meta: Dictionary, is_v1: bool) -> int:
	if is_v1:
		return _index(meta.get("thumbnailImage"))
	var ti := _index(meta.get("texture"))
	var texs: Array = j.get("textures", [])
	return int(texs[ti].get("source", -1)) if ti >= 0 and ti < texs.size() else -1


static func _index(v: Variant) -> int:
	return int(v) if v is float or v is int else -1


static func _measure_images(j: Dictionary, thumb: int, f: FileAccess, bin_start: int, s: Dictionary) -> void:
	var images: Array = j.get("images", [])
	var views: Array = j.get("bufferViews", [])
	var count := 0
	var unknown := 0
	var pixels := 0
	var pixels_alpha := 0
	var biggest := Vector2i.ZERO
	var side := 0
	var kinds := {}
	for i in images.size():
		if i == thumb:
			continue
		count += 1
		var vi := int(images[i].get("bufferView", -1))
		var info := {}
		if f != null and vi >= 0 and vi < views.size():
			info = _image_header(f, bin_start + int(views[vi].get("byteOffset", 0)), int(views[vi].get("byteLength", 0)))
		if info.is_empty():
			unknown += 1
			continue
		var sz: Vector2i = info["size"]
		kinds[info["kind"]] = true
		pixels += sz.x * sz.y
		if info["alpha"]:
			pixels_alpha += sz.x * sz.y
		side = maxi(side, maxi(sz.x, sz.y))
		if sz.x * sz.y > biggest.x * biggest.y:
			biggest = sz
	s["textures"] = count
	# 1 枚でも調べられない画像があれば、合計は実際より小さくなるので出さない
	if unknown > 0:
		return
	s["texture_pixels"] = pixels
	s["texture_pixels_alpha"] = pixels_alpha
	if count > 0:
		s["texture_max"] = biggest
		s["texture_max_side"] = side
		var k := kinds.keys()
		k.sort()
		s["texture_kinds"] = k


## PNG・JPEG の見出しから {kind, size, alpha} を読む。それ以外は空
static func _image_header(f: FileAccess, start: int, length: int) -> Dictionary:
	f.seek(start)
	f.big_endian = true
	var out := {}
	var head := f.get_32()
	if head == 0x89504E47:
		f.seek(start + 16)
		var w := f.get_32()
		var h := f.get_32()
		f.get_8()
		out = {"kind": "PNG", "size": Vector2i(w, h), "alpha": f.get_8() in [4, 6]}
	elif (head >> 16) == 0xFFD8:
		var pos := start + 2
		while pos + 9 < start + length:
			f.seek(pos)
			if f.get_8() != 0xFF:
				break
			var marker := f.get_8()
			if marker == 0xFF: # 詰め物
				pos += 1
				continue
			var seg := f.get_16()
			# SOF (C0-CF のうち、表の定義の C4・C8・CC を除く) に大きさが入っている
			if marker >= 0xC0 and marker <= 0xCF and not marker in [0xC4, 0xC8, 0xCC]:
				f.get_8()
				var h := f.get_16()
				var w := f.get_16()
				out = {"kind": "JPEG", "size": Vector2i(w, h), "alpha": false}
				break
			pos += 2 + seg
	f.big_endian = false
	return out
