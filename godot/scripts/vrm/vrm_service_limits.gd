class_name VrmServiceLimits
extends RefCounted

## 有名サービスのアバターの上限の表と、VrmInspector が数えた値との照合。
## 数字はすべて公式の文書で確かめたもの (確認した日: 2026-12-23)。直すときは出典を読み直し、日付も直す。
##
## VRChat (PC / モバイル = Android・iOS・Quest) の Performance Rank:
##   https://creators.vrchat.com/avatars/avatar-performance-ranking-system/
##   モバイルの揺れもの・コンストレイントは、Poor の上限を超えると全部外される (同じページの Mobile Avatar Component Limits)
## cluster:
##   https://help.cluster.mu/hc/ja/articles/360029465811
##   VRM 1.0 はアップロード時の制限値がある。VRM 0.x には無く、表示のときに自動で削減される
## Vket Cloud (My Vket):
##   https://cloud.vket.com/faq (「アップロードするVRMデータに制限はありますか？」「アバターをアップロードできません。」)
##   50,000 ポリゴン以上はマイルームで表示されず、初期設定のワールドではダミーの表示になる
##
## 入れていないサービス:
##   VRoid Hub … 公式のヘルプ (https://vroid.pixiv.help/) に上限の記載がない
##   バーチャルキャスト … ポリゴン数に制限なしと明記 (https://wiki.virtualcast.jp/wiki/tips/faq/basic_rule_of_vrm_polygon)。
##     ほかの項目の上限は記載がない

const Inspector := preload("res://scripts/vrm/vrm_inspector.gd")

const CHECKED_ON := "2026-12-23"
const MB := 1024 * 1024
const RANKS := ["Excellent", "Good", "Medium", "Poor", "Very Poor"]

const SERVICES := [
	["vrc_pc", "VRChat PC"],
	["vrc_mobile", "VRChat モバイル"],
	["cluster", "cluster"],
	["vket", "Vket Cloud"],
]

## 項目 -> Excellent / Good / Medium / Poor の上限
const VRC_PC := {
	"triangles": [32000, 70000, 70000, 70000],
	"size": [Vector3(2.5, 2.5, 2.5), Vector3(4, 4, 4), Vector3(5, 6, 5), Vector3(5, 6, 5)],
	"skinned_meshes": [1, 2, 8, 16],
	"basic_meshes": [4, 8, 16, 24],
	"submeshes": [4, 8, 16, 32],
	"texture_bytes_pc": [40 * MB, 75 * MB, 110 * MB, 150 * MB],
	"bones": [75, 150, 256, 400],
	"springs": [4, 8, 16, 32],
	"spring_joints": [16, 64, 128, 256],
	"spring_colliders": [4, 8, 16, 32],
	"constraints": [100, 250, 300, 350],
}
const VRC_MOBILE := {
	"triangles": [7500, 10000, 15000, 20000],
	"size": [Vector3(2.5, 2.5, 2.5), Vector3(4, 4, 4), Vector3(5, 6, 5), Vector3(5, 6, 5)],
	"skinned_meshes": [1, 1, 2, 2],
	"basic_meshes": [1, 1, 2, 2],
	"submeshes": [1, 1, 2, 4],
	"texture_bytes_mobile": [10 * MB, 18 * MB, 25 * MB, 40 * MB],
	"bones": [75, 90, 150, 150],
	"springs": [0, 4, 6, 8],
	"spring_joints": [0, 16, 32, 64],
	"spring_colliders": [0, 4, 8, 16],
	"constraints": [30, 60, 120, 150],
}
const CLUSTER_V1 := {
	"triangles": 72000,
	"submeshes": 25,
	"materials": 25,
	"nodes": 1000,
	"spring_joints": 200,
	"spring_colliders": 500,
	"constraints": 50,
	"texture_max_side": 8192,
}
const CLUSTER_FILE_BYTES := 100 * MB
const CLUSTER_V0_TRIANGLES := 80000 # 画質「最高」で表示する上限。超えた分は削減される
const CLUSTER_PIXELS := 12000000 # 画質「最高」の合計画素数 (M = 1000 * 1000)。超えると縮小される
const VKET_FILE_BYTES := 30 * MB
const VKET_TRIANGLES := 50000

## 表に出す順。[項目, 見出し]
const ROWS := [
	["triangles", "ポリゴン数 (三角形)"],
	["file_bytes", "ファイルの大きさ"],
	["vrm_version", "VRM の版"],
	["size", "幅 × 高さ × 奥行き"],
	["skinned_meshes", "スキンメッシュの数"],
	["basic_meshes", "骨で動かないメッシュの数"],
	["submeshes", "描画の数"],
	["materials", "マテリアルの数"],
	["texture_bytes_pc", "テクスチャのメモリ (PC)"],
	["texture_bytes_mobile", "テクスチャのメモリ (モバイル)"],
	["texture_max_side", "テクスチャの最大の辺"],
	["texture_pixels", "テクスチャの合計画素数"],
	["texture_kinds", "テクスチャの形式"],
	["bones", "骨の数"],
	["missing_bones", "足りない必須の骨"],
	["nodes", "ノードの数"],
	["springs", "揺れものの列の数"],
	["spring_joints", "揺れものの骨の数"],
	["spring_colliders", "当たり判定の数"],
	["constraints", "コンストレイントの数"],
]


## 照合の結果。level は "ok" (収まる) / "warn" (使えるが注意) / "over" (超えている)。
## {services: [{id, name, level, over, warn, rank}], rows: [{key, label, value, cells: {サービス: {level, limit, note, tip}}}]}
static func evaluate(stats: Dictionary) -> Dictionary:
	var s := _with_derived(stats)
	var cells := {"vrc_pc": {}, "vrc_mobile": {}, "cluster": {}, "vket": {}}
	var ranks := {"vrc_pc": 0, "vrc_mobile": 0}
	for id: String in ["vrc_pc", "vrc_mobile"]:
		var table: Dictionary = VRC_PC if id == "vrc_pc" else VRC_MOBILE
		for k: String in table:
			if not s.has(k):
				continue
			var caps: Array = table[k]
			var r := rank_of(s[k], caps)
			ranks[id] = maxi(ranks[id], r)
			var tips := PackedStringArray()
			for i in 4:
				tips.append("%s: %s" % [RANKS[i], format_value(k, caps[i])])
			cells[id][k] = {
				"level": "over" if r == 4 else ("warn" if r == 3 else "ok"),
				"limit": format_value(k, caps[3]), "note": RANKS[r], "tip": "\n".join(tips),
			}

	var c: Dictionary = cells["cluster"]
	_cap(c, s, "file_bytes", CLUSTER_FILE_BYTES)
	_only(c, s, "texture_kinds", ["PNG", "JPEG"])
	c["missing_bones"] = {"level": "ok" if s["missing_bones"].is_empty() else "over", "limit": "0", "note": "", "tip": ""}
	if s.get("vrm_version", "") == "1.0":
		for k: String in CLUSTER_V1:
			_cap(c, s, k, CLUSTER_V1[k])
	else:
		_cap(c, s, "triangles", CLUSTER_V0_TRIANGLES, "warn", "自動で削減")
	_cap(c, s, "texture_pixels", CLUSTER_PIXELS, "warn", "自動で縮小")

	var v: Dictionary = cells["vket"]
	v["vrm_version"] = {"level": "ok" if s.get("vrm_version", "") == "0.x" else "over", "limit": "0.x", "note": "", "tip": ""}
	# 「30MB 未満」「50,000 ポリゴン以上は表示されない」なので、ちょうどの値も超えている扱い
	_cap(v, s, "file_bytes", VKET_FILE_BYTES, "over", "", true)
	_cap(v, s, "triangles", VKET_TRIANGLES, "warn", "表示されない所あり", true)
	_only(v, s, "texture_kinds", ["PNG"])

	var out_services: Array = []
	for sv: Array in SERVICES:
		var id: String = sv[0]
		var over := 0
		var warn := 0
		for cell: Dictionary in cells[id].values():
			over += int(cell["level"] == "over")
			warn += int(cell["level"] == "warn")
		out_services.append({
			"id": id, "name": sv[1], "over": over, "warn": warn,
			"level": "over" if over > 0 else ("warn" if warn > 0 else "ok"),
			"rank": RANKS[ranks[id]] if ranks.has(id) else "",
		})
	var out_rows: Array = []
	for row: Array in ROWS:
		var k: String = row[0]
		var rc := {}
		for id: String in cells:
			if cells[id].has(k):
				rc[id] = cells[id][k]
		if s.has(k) and not rc.is_empty():
			out_rows.append({"key": k, "label": row[1], "value": format_value(k, s[k]), "cells": rc})
	return {"services": out_services, "rows": out_rows}


static func _with_derived(stats: Dictionary) -> Dictionary:
	var s := stats.duplicate()
	# Unity での標準の圧縮を当てはめた目安。ミップマップの分 4/3 倍。
	#   PC: 透明ありは BC7 / DXT5 (1 画素 1 バイト)、透明なしは DXT1 (0.5 バイト)
	#   モバイル: ASTC 6x6 (36 画素で 16 バイト)
	if s.has("texture_pixels"):
		var px := float(s["texture_pixels"])
		var pa := float(s.get("texture_pixels_alpha", 0))
		s["texture_bytes_pc"] = int((pa + (px - pa) * 0.5) * 4.0 / 3.0)
		s["texture_bytes_mobile"] = int(px * 16.0 / 36.0 * 4.0 / 3.0)
	var need: Array = Inspector.REQUIRED_BONES_COMMON.duplicate()
	if s.get("vrm_version", "") == "0.x":
		need.append_array(["chest", "neck"])
	var have: Array = s.get("human_bones", [])
	s["missing_bones"] = need.filter(func(b: String) -> bool: return not have.has(b))
	return s


## 0 = Excellent … 4 = Very Poor。大きさ (Vector3) は、どれか 1 辺でも超えたら次のランク
static func rank_of(v: Variant, caps: Array) -> int:
	for i in caps.size():
		if v is Vector3:
			var cap: Vector3 = caps[i]
			if v.x <= cap.x and v.y <= cap.y and v.z <= cap.z:
				return i
		elif v <= caps[i]:
			return i
	return caps.size()


static func _cap(cells: Dictionary, s: Dictionary, k: String, cap: int, bad: String = "over", note: String = "", strict: bool = false) -> void:
	if not s.has(k):
		return
	var fits: bool = s[k] < cap if strict else s[k] <= cap
	cells[k] = {"level": "ok" if fits else bad, "limit": format_value(k, cap), "note": "" if fits else note, "tip": ""}


static func _only(cells: Dictionary, s: Dictionary, k: String, allowed: Array) -> void:
	if not s.has(k):
		return
	var fits: bool = s[k].all(func(x: String) -> bool: return allowed.has(x))
	cells[k] = {"level": "ok" if fits else "over", "limit": " / ".join(allowed), "note": "", "tip": ""}


static func format_value(k: String, v: Variant) -> String:
	if v is Vector3:
		return "%s × %s × %s m" % [_short(v.x), _short(v.y), _short(v.z)]
	if v is Vector2i:
		return "%s × %s" % [commas(v.x), commas(v.y)]
	if v is Array:
		return str(v.size()) if k == "missing_bones" else " / ".join(v)
	if k.contains("bytes"):
		return "%s MB" % _short(float(v) / MB)
	return commas(v) if v is int else str(v)


static func _short(x: float) -> String:
	return ("%.1f" % x).trim_suffix(".0")


static func commas(n: int) -> String:
	var t := str(absi(n))
	var i := t.length() - 3
	while i > 0:
		t = t.insert(i, ",")
		i -= 3
	return ("-" if n < 0 else "") + t
