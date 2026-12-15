extends SceneTree

## 同梱 VRM モデル一覧・VRM-model_license.md 埋め込み・サムネイル読込・
## 初期画面サムネイル表示・フォルダ内 .umset の見た目＆口拘束のみ適用を検証する。

const BundledModelsScript := preload("res://scripts/core/bundled_models.gd")
const GlbReaderScript := preload("res://scripts/vrm/glb_reader.gd")

var _m: Node = null
var _f := 0
var _ok := true
var _tmp_cfg := ""


func _check(label: String, cond: bool, detail: String = "") -> void:
	print(("PASS " if cond else "FAIL ") + label + ((" :: " + detail) if (not cond and detail != "") else ""))
	_ok = _ok and cond


func _initialize() -> void:
	_tmp_cfg = OS.get_temp_dir().path_join("vrmviewer_test_bundled_%d.json" % OS.get_process_id())
	OS.set_environment("VRMVIEWER_CONFIG", _tmp_cfg)
	OS.set_environment("VRMVIEWER_NO_UPDATE_CHECK", "1")
	OS.set_environment("VRMVIEWER_NO_SETTINGS", "1")

	_m = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(_m)


func _process(_delta: float) -> bool:
	_f += 1
	if _f == 6:
		_run_checks()
		_cleanup()
		print("TEST_BUNDLED_MODELS_RESULT=" + ("PASS" if _ok else "FAIL"))
		quit(0 if _ok else 1)
		return true
	return false


func _run_checks() -> void:
	var lic_path := ProjectSettings.globalize_path("res://../VRM-model_license.md").simplify_path()
	var expected_license := FileAccess.get_file_as_string(lic_path)
	_check("VRM-model_license.md を読み込める", expected_license.length() > 100)

	var entries: Array[Dictionary] = BundledModelsScript.list_bundled_models()
	var ids: Array[String] = []
	for e in entries:
		ids.append(str(e.get("id", "")))
	_check("同梱モデルが 4 体見つかる", entries.size() == 4, str(ids))
	_check("同梱モデルの順序が一致する", ids == ["MikagamiEi", "MikagamiSho", "UzukiMira", "AsorGekki"], str(ids))

	for entry in entries:
		var eid := str(entry.get("id", ""))
		var vp := str(entry.get("vrm_path", ""))
		var glb: Dictionary = GlbReaderScript.read_glb(vp)
		_check("%s: GLB 読込成功" % eid, glb.get("ok", false))
		var meta: Dictionary = glb.get("json", {}).get("extensions", {}).get("VRMC_vrm", {}).get("meta", {})
		var embedded_lic := str(meta.get("extras", {}).get("licenseText", ""))
		_check("%s: VRM-model_license.md 本文が VRM に埋め込まれている" % eid, embedded_lic == expected_license)
		_check("%s: sidecar サムネイルを読める" % eid, BundledModelsScript.load_thumbnail_texture(entry) != null)
		_check("%s: VRM 埋め込み thumbnailImage を読める" % eid, BundledModelsScript.extract_vrm_thumbnail_texture(vp) != null)

	_check("初期画面のオーバーレイが表示されている", _m.current_vrm == null and _m._overlay_layer != null and _m._overlay_layer.visible)
	_check("初期画面に 4 つのサムネイルカードがある", _m._overlay_bundled_row != null and _m._overlay_bundled_row.get_child_count() == 4)

	# ウィンドウ設定と背景設定をあらかじめ非デフォルト値にしておき、同梱モデル読込で上書きされないことを確認
	_m.bg_manager.apply_window({"always_on_top": true})
	_m.bg_manager.apply_background({"mode": "chroma"})

	var ei_entry: Dictionary = entries[0]
	var gekki_entry: Dictionary = entries[3]

	var res_ei: Dictionary = _m.load_bundled_vrm(str(ei_entry.get("vrm_path", "")))
	_check("美鏡エイをロードできる", bool(res_ei.get("ok", false)))
	_check("ロード後に初期オーバーレイが閉じる", _m._overlay_layer != null and not _m._overlay_layer.visible)
	_check("美鏡エイの .umset ライト設定 (rim_energy≈2.05) が反映される", is_equal_approx(_m.lighting_rig.rim_energy, 2.05), str(_m.lighting_rig.rim_energy))
	_check("美鏡エイの .umset 画面効果 (kuwahara≈0.5) が反映される", is_equal_approx(float(_m.post_effects.to_dict().get("kuwahara", -1.0)), 0.5))
	_check("美鏡エイの .umset 口の拘束設定 (expr_block=0.0) が反映される", is_equal_approx(_m.get_expr_block_strength(), 0.0), str(_m.get_expr_block_strength()))
	_check("ウィンドウ設定 (always_on_top) が上書きされない", _m.bg_manager.win_always_on_top == true)
	_check("背景設定 (bg_mode=chroma) が上書きされない", _m.bg_manager.bg_mode == "chroma")

	var res_gekki: Dictionary = _m.load_bundled_vrm(str(gekki_entry.get("vrm_path", "")))
	_check("麻生 月季へ切り替えロードできる", bool(res_gekki.get("ok", false)))
	_check("麻生 月季の .umset ライト設定 (rim_energy≈0.5) が反映される", is_equal_approx(_m.lighting_rig.rim_energy, 0.5), str(_m.lighting_rig.rim_energy))
	_check("麻生 月季の .umset 画面効果 (kuwahara≈0.0) が反映される", is_equal_approx(float(_m.post_effects.to_dict().get("kuwahara", -1.0)), 0.0))
	_check("麻生 月季の .umset 口の拘束設定 (expr_block=0.0) が反映される", is_equal_approx(_m.get_expr_block_strength(), 0.0), str(_m.get_expr_block_strength()))
	_check("切り替え後もウィンドウ設定と背景設定が維持される", _m.bg_manager.win_always_on_top == true and _m.bg_manager.bg_mode == "chroma")


func _cleanup() -> void:
	if _m != null:
		_m.free()
	if _tmp_cfg != "" and FileAccess.file_exists(_tmp_cfg):
		DirAccess.remove_absolute(_tmp_cfg)
