class_name BundledModels
extends RefCounted

## 同梱 VRM モデル (assets/samples/) の検出・表示名・サムネイル・フォルダ内 .umset 参照。

const ConfigManagerScript := preload("res://scripts/core/config_manager.gd")
const GlbReaderScript := preload("res://scripts/vrm/glb_reader.gd")
const I18n := preload("res://scripts/core/i18n.gd")

static var _thumb_cache: Dictionary = {}  # key -> Texture2D


static func get_samples_dir() -> String:
	var candidates := [
		ConfigManagerScript.get_app_root_dir().path_join("assets/samples"),
		ProjectSettings.globalize_path("res://../assets/samples").simplify_path(),
	]
	for p in candidates:
		if DirAccess.dir_exists_absolute(p):
			return p
	return candidates[0]


static func list_bundled_models() -> Array[Dictionary]:
	var root := get_samples_dir()
	var out: Array[Dictionary] = []
	var seen_vrms := {}

	var manifest_path := root.path_join("models.json")
	if FileAccess.file_exists(manifest_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
		if typeof(parsed) == TYPE_ARRAY:
			for raw in parsed:
				if typeof(raw) != TYPE_DICTIONARY:
					continue
				var d: Dictionary = raw
				var vrm_rel := str(d.get("vrm", ""))
				if vrm_rel == "":
					continue
				var vrm_path := root.path_join(vrm_rel)
				if not FileAccess.file_exists(vrm_path):
					continue
				var umset_rel := str(d.get("umset", ""))
				var umset_path := root.path_join(umset_rel) if umset_rel != "" else ""
				if umset_path == "" or not FileAccess.file_exists(umset_path):
					umset_path = find_folder_umset(vrm_path)
				var thumb_rel := str(d.get("thumbnail", ""))
				var thumb_path := root.path_join(thumb_rel) if thumb_rel != "" else ""
				if thumb_path != "" and not FileAccess.file_exists(thumb_path):
					thumb_path = ""
				var entry := {
					"id": str(d.get("id", vrm_path.get_file().get_basename())),
					"name": str(d.get("name", vrm_path.get_file().get_basename())),
					"name_en": str(d.get("name_en", d.get("name", vrm_path.get_file().get_basename()))),
					"vrm_path": vrm_path,
					"umset_path": umset_path,
					"thumbnail_path": thumb_path,
				}
				seen_vrms[_norm_path(vrm_path)] = true
				out.append(entry)

	if DirAccess.dir_exists_absolute(root):
		var dirs := Array(DirAccess.get_directories_at(root))
		dirs.sort()
		for sub_raw in dirs:
			var sub := str(sub_raw)
			if sub == "thumbnails":
				continue
			var sdir := root.path_join(sub)
			var files := Array(DirAccess.get_files_at(sdir))
			files.sort()
			for fname_raw in files:
				var fname := str(fname_raw)
				if not fname.to_lower().ends_with(".vrm"):
					continue
				var vp := sdir.path_join(fname)
				if seen_vrms.has(_norm_path(vp)):
					continue
				var tp := _find_folder_thumbnail(sdir)
				var base := fname.get_basename()
				seen_vrms[_norm_path(vp)] = true
				out.append({
					"id": sub,
					"name": base,
					"name_en": base,
					"vrm_path": vp,
					"umset_path": find_folder_umset(vp),
					"thumbnail_path": tp,
				})
	return out


static func display_name(entry: Dictionary) -> String:
	if I18n.lang() == "en":
		var en := str(entry.get("name_en", ""))
		if en != "":
			return en
	var ja := str(entry.get("name", ""))
	return ja if ja != "" else str(entry.get("id", ""))


static func find_folder_umset(vrm_path: String) -> String:
	var dir := vrm_path.get_base_dir()
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		return ""
	var stem := vrm_path.get_file().get_basename()
	var exact := dir.path_join(stem + ".umset")
	if FileAccess.file_exists(exact):
		return exact
	var files := Array(DirAccess.get_files_at(dir))
	files.sort()
	for fname_raw in files:
		var fname := str(fname_raw)
		if fname.to_lower().ends_with(".umset"):
			return dir.path_join(fname)
	return ""


static func _find_folder_thumbnail(dir_path: String) -> String:
	for cand in ["thumbnail.png", "thumbnail.jpg", "thumbnail.jpeg"]:
		var p := dir_path.path_join(cand)
		if FileAccess.file_exists(p):
			return p
	return ""


static func load_thumbnail_texture(entry: Dictionary, bridge: Node = null) -> Texture2D:
	var tp := str(entry.get("thumbnail_path", ""))
	if tp != "" and FileAccess.file_exists(tp):
		var key := tp + ":" + str(FileAccess.get_modified_time(tp))
		if _thumb_cache.has(key):
			return _thumb_cache[key]
		var img := Image.load_from_file(tp)
		if img != null and not img.is_empty():
			var tex := ImageTexture.create_from_image(img)
			_thumb_cache[key] = tex
			return tex

	var vp := str(entry.get("vrm_path", ""))
	if vp != "" and FileAccess.file_exists(vp):
		return extract_vrm_thumbnail_texture(vp, bridge)
	return null


static func extract_vrm_thumbnail_texture(vrm_path: String, bridge: Node = null) -> Texture2D:
	var key := "glb:" + vrm_path + ":" + str(FileAccess.get_modified_time(vrm_path))
	if _thumb_cache.has(key):
		return _thumb_cache[key]
	var glb: Dictionary = GlbReaderScript.read_glb(vrm_path, bridge)
	if not glb.get("ok", false):
		return null
	var gltf: Dictionary = glb.get("json", {})
	var bin: PackedByteArray = glb.get("bin", PackedByteArray())
	var exts: Dictionary = gltf.get("extensions", {})
	var thumb_idx := -1
	if exts.has("VRMC_vrm") and typeof(exts["VRMC_vrm"]) == TYPE_DICTIONARY:
		var meta = exts["VRMC_vrm"].get("meta", {})
		if typeof(meta) == TYPE_DICTIONARY and meta.has("thumbnailImage"):
			thumb_idx = int(meta["thumbnailImage"])
	if thumb_idx < 0:
		return null
	var images: Array = gltf.get("images", [])
	var bvs: Array = gltf.get("bufferViews", [])
	if thumb_idx >= images.size():
		return null
	var img_d = images[thumb_idx]
	if typeof(img_d) != TYPE_DICTIONARY or not img_d.has("bufferView"):
		return null
	var bv_idx := int(img_d["bufferView"])
	if bv_idx < 0 or bv_idx >= bvs.size():
		return null
	var bv: Dictionary = bvs[bv_idx]
	var off := int(bv.get("byteOffset", 0))
	var length := int(bv.get("byteLength", 0))
	if length <= 0 or off + length > bin.size():
		return null
	var bytes := bin.slice(off, off + length)
	var img := Image.new()
	var mime := str(img_d.get("mimeType", "")).to_lower()
	var err := ERR_INVALID_DATA
	if mime == "image/jpeg" or (bytes.size() >= 2 and bytes[0] == 0xFF and bytes[1] == 0xD8):
		err = img.load_jpg_from_buffer(bytes)
	else:
		err = img.load_png_from_buffer(bytes)
	if err != OK or img.is_empty():
		return null
	var tex := ImageTexture.create_from_image(img)
	_thumb_cache[key] = tex
	return tex


static func _norm_path(p: String) -> String:
	return p.replace("\\", "/").to_lower()
