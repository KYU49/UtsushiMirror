extends Window

## 読み込み中のモデルの情報ウィンドウ (利用条件・規模・サービスの上限との照合)。
## 「モデル」ページの、作者などを出している所をクリックすると開く。

const UiTheme := preload("res://scripts/ui/ui_theme.gd")
const UiWidgets := preload("res://scripts/ui/ui_widgets.gd")
const I18n := preload("res://scripts/core/i18n.gd")
const Inspector := preload("res://scripts/vrm/vrm_inspector.gd")
const Limits := preload("res://scripts/vrm/vrm_service_limits.gd")

const LEVEL_COLOR := {"ok": Color("#3ddc84"), "warn": Color("#ffc66d"), "over": Color("#ff7f88")}
const LEVEL_MARK := {"ok": "✓", "warn": "△", "over": "×"}
const NAME_WIDTH := 210

# meta の値 -> [表示, 色の種類]
const AVATAR_V1 := {
	"onlyAuthor": ["作者だけ", "over"],
	"onlySeparatelyLicensedPerson": ["作者が個別に許可した人だけ", "warn"],
	"everyone": ["誰でも", "ok"],
}
const COMMERCIAL_V1 := {
	"personalNonProfit": ["個人の非営利だけ", "warn"],
	"personalProfit": ["個人なら営利も可", "warn"],
	"corporation": ["法人も営利も可", "ok"],
}
const CREDIT_V1 := {"required": ["必要", "warn"], "unnecessary": ["不要", "ok"]}
const MODIFY_V1 := {
	"prohibited": ["禁止", "over"],
	"allowModification": ["可 (改変したものの再配布は禁止)", "warn"],
	"allowModificationRedistribution": ["可 (改変したものの再配布も可)", "ok"],
}
const AVATAR_V0 := {
	"OnlyAuthor": ["作者だけ", "over"],
	"ExplicitlyLicensedPerson": ["作者が個別に許可した人だけ", "warn"],
	"Everyone": ["誰でも", "ok"],
}
const ALLOW_V0 := {"Disallow": ["禁止", "over"], "Allow": ["許可", "ok"]}
const LICENSE_V0 := {
	"Redistribution_Prohibited": ["再配布禁止", "over"],
	"CC0": ["CC0 (著作権の放棄)", "ok"],
	"CC_BY": ["CC BY (作者名の表示が必要)", "warn"],
	"CC_BY_NC": ["CC BY-NC (作者名の表示が必要・非営利だけ)", "warn"],
	"CC_BY_SA": ["CC BY-SA (作者名の表示が必要・同じ条件で共有)", "warn"],
	"CC_BY_NC_SA": ["CC BY-NC-SA (作者名の表示が必要・非営利だけ・同じ条件で共有)", "warn"],
	"CC_BY_ND": ["CC BY-ND (作者名の表示が必要・改変したものの配布は禁止)", "warn"],
	"CC_BY_NC_ND": ["CC BY-NC-ND (作者名の表示が必要・非営利だけ・改変したものの配布は禁止)", "warn"],
	"Other": ["独自のライセンス", "warn"],
}

var shown_path := ""
var _page: VBoxContainer
var _scroll: ScrollContainer
## サービスの列の見出し。表を下へ流しても、どの列か分かるように上に残す
var _head: HBoxContainer
var _head_card: Control
var _sticky: PanelContainer


func _init() -> void:
	visible = false
	transient = true
	theme = UiTheme.get_theme()
	size = Vector2i(820, 800)
	min_size = Vector2i(700, 420)
	close_requested.connect(hide)
	window_input.connect(func(ev: InputEvent):
		if ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
			hide()
	)
	var bg := ColorRect.new()
	bg.color = UiTheme.BG_1
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_scroll)
	var mg := MarginContainer.new()
	mg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		mg.add_theme_constant_override("margin_" + side, 16)
	_scroll.add_child(mg)
	_page = VBoxContainer.new()
	_page.add_theme_constant_override("separation", 12)
	mg.add_child(_page)
	_sticky = PanelContainer.new()
	_sticky.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.BG_3, 0, UiTheme.LINE_HI, 1, 0, 6))
	_sticky.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sticky.visible = false
	add_child(_sticky)


func _process(_delta: float) -> void:
	if not visible or not is_instance_valid(_head):
		return
	var card := _head_card.get_global_rect()
	_sticky.visible = _head.global_position.y < 0.0 and card.end.y > _head.size.y * 2.0
	if _sticky.visible:
		_sticky.position = Vector2(card.position.x, 0.0)
		_sticky.size = Vector2(card.size.x, 0.0)


## ファイルを調べて中身を作る。戻り値は VrmInspector.inspect() の結果
func show_model(path: String) -> Dictionary:
	var info: Dictionary = Inspector.inspect(path)
	if info.get("ok", false):
		shown_path = path
		show_info(info)
	return info


func show_info(info: Dictionary) -> void:
	title = I18n.t("モデルの情報")
	for c in _page.get_children():
		_page.remove_child(c)
		c.queue_free()
	_scroll.scroll_vertical = 0
	var stats: Dictionary = info["stats"]
	var meta: Dictionary = info["meta"]
	if str(stats["vrm_version"]) == "1.0":
		_build_license_v1(meta)
	else:
		_build_license_v0(meta)
	_build_stats(stats)
	_build_limits(stats)


# ---- 利用条件

func _license_card(model_name: String) -> VBoxContainer:
	var head := Label.new()
	head.theme_type_variation = "TitleLabel"
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.text = model_name if model_name != "" else I18n.t("名前なし")
	_page.add_child(head)
	return UiWidgets.card(_page, "利用条件")["body"]


func _build_license_v1(m: Dictionary) -> void:
	var b := _license_card(_text(m.get("name")))
	_info(b, "作者", m.get("authors"), true)
	_info(b, "モデルのバージョン", m.get("version"))
	_choice(b, "アバターとして使える人", m, "avatarPermission", AVATAR_V1, "onlyAuthor")
	_choice(b, "商用利用", m, "commercialUsage", COMMERCIAL_V1, "personalNonProfit")
	_choice(b, "作者名の表示", m, "creditNotation", CREDIT_V1, "required")
	_choice(b, "改変", m, "modification", MODIFY_V1, "prohibited")
	_flag(b, "再配布", m, "allowRedistribution")
	_flag(b, "暴力的な表現", m, "allowExcessivelyViolentUsage")
	_flag(b, "性的な表現", m, "allowExcessivelySexualUsage")
	_flag(b, "政治・宗教での利用", m, "allowPoliticalOrReligiousUsage")
	_flag(b, "反社会的・憎悪表現での利用", m, "allowAntisocialOrHateUsage")
	_info(b, "著作権", m.get("copyrightInformation"))
	_info(b, "連絡先", m.get("contactInformation"))
	_info(b, "参照元", m.get("references"))
	_info(b, "第三者のライセンス", m.get("thirdPartyLicenses"))
	_info(b, "ライセンスの URL", m.get("licenseUrl"))
	_info(b, "追加のライセンスの URL", m.get("otherLicenseUrl"))
	# 規格にはない項目だが、同梱モデルのように本文を丸ごと入れているモデルがある
	var ex: Variant = m.get("extras")
	var body := _text(ex.get("licenseText")) if ex is Dictionary else ""
	if body != "":
		var c: Dictionary = UiWidgets.card(_page, "ライセンスの本文", true, false)
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.text = body
		c["body"].add_child(l)


func _build_license_v0(m: Dictionary) -> void:
	var b := _license_card(_text(m.get("title")))
	_info(b, "作者", m.get("author"), true)
	_info(b, "モデルのバージョン", m.get("version"))
	_choice(b, "アバターとして使える人", m, "allowedUserName", AVATAR_V0)
	# 規格のつづりが Ussage。正しいつづりで書くツールもある
	_choice(b, "商用利用", m, "commercialUssageName", ALLOW_V0)
	_choice(b, "暴力的な表現", m, "violentUssageName", ALLOW_V0)
	_choice(b, "性的な表現", m, "sexualUssageName", ALLOW_V0)
	_choice(b, "再配布・改変", m, "licenseName", LICENSE_V0)
	_info(b, "連絡先", m.get("contactInformation"))
	_info(b, "参照元", m.get("reference"))
	_info(b, "そのほかの利用条件の URL", m.get("otherPermissionUrl"))
	_info(b, "追加のライセンスの URL", m.get("otherLicenseUrl"))


static func _text(v: Variant) -> String:
	if v is Array:
		var out := PackedStringArray()
		for x in v:
			if _text(x) != "":
				out.append(_text(x))
		return "\n".join(out)
	return "" if v == null or v is Dictionary else str(v).strip_edges()


## 空の項目は出さない (always のものだけ「指定なし」と出す)
func _info(parent: VBoxContainer, label: String, v: Variant, always: bool = false) -> void:
	var t := _text(v)
	if t == "":
		if always:
			_row(parent, label, I18n.t("指定なし"), UiTheme.TEXT_MUTED)
		return
	var l := _row(parent, label, t, UiTheme.TEXT)
	# 開くのは Web のリンクだけ (ファイルの中身は誰が書いたか分からないので、ほかの種類は開かない)
	if (t.begins_with("https://") or t.begins_with("http://")) and not t.contains("\n") and not t.contains(" "):
		UiWidgets.click_link(l, func() -> bool: return true, func(): OS.shell_open(t))


func _choice(parent: VBoxContainer, label: String, m: Dictionary, key: String, table: Dictionary, spec_default: String = "") -> void:
	var v := _text(m.get(key, m.get(key.replace("Ussage", "Usage"))))
	if v == "":
		if spec_default == "":
			_row(parent, label, I18n.t("指定なし"), UiTheme.TEXT_MUTED)
		else:
			# VRM 1.0 では、書いていない項目の意味が規格で決まっている
			var d: Array = table[spec_default]
			_row(parent, label, I18n.tf("%s (指定なし)", [I18n.t(d[0])]), LEVEL_COLOR[d[1]])
		return
	var e: Array = table.get(v, [v, "warn"])
	_row(parent, label, I18n.t(str(e[0])), LEVEL_COLOR[e[1]])


func _flag(parent: VBoxContainer, label: String, m: Dictionary, key: String) -> void:
	var on: bool = m.get(key) is bool and m[key]
	var t := I18n.t("許可" if on else "禁止")
	_row(parent, label, t if m.has(key) else I18n.tf("%s (指定なし)", [t]), LEVEL_COLOR["ok" if on else "over"])


func _row(parent: VBoxContainer, label: String, value: String, col: Color) -> Label:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	parent.add_child(hb)
	var l := Label.new()
	l.theme_type_variation = "DimLabel"
	l.text = I18n.t(label)
	l.custom_minimum_size.x = NAME_WIDTH
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	hb.add_child(l)
	var v := Label.new()
	v.text = value
	v.add_theme_color_override("font_color", col)
	v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(v)
	return v


# ---- 規模

func _build_stats(s: Dictionary) -> void:
	var b: VBoxContainer = UiWidgets.card(_page, "モデルの規模")["body"]
	var n := func(label: String, key: String) -> void:
		if s.has(key):
			_row(b, label, Limits.format_value(key, s[key]), UiTheme.TEXT)
	n.call("VRM の版", "vrm_version")
	n.call("ファイルの大きさ", "file_bytes")
	if s.has("size"):
		_row(b, "身長", "%.2f m" % s["size"].y, UiTheme.TEXT)
	n.call("ポリゴン数 (三角形)", "triangles")
	n.call("頂点の数", "vertices")
	n.call("メッシュの数", "meshes")
	n.call("描画の数", "submeshes")
	n.call("マテリアルの数", "materials")
	n.call("テクスチャの枚数", "textures")
	n.call("いちばん大きいテクスチャ", "texture_max")
	if s.has("texture_pixels"):
		_row(b, "テクスチャのメモリの目安", Limits.format_value("bytes", int(s["texture_pixels"] * 4 * 4 / 3.0)), UiTheme.TEXT)
	n.call("骨の数", "bones")
	n.call("表情の数", "expressions")
	n.call("ブレンドシェイプの数", "blend_shapes")
	n.call("揺れものの列の数", "springs")
	n.call("揺れものの骨の数", "spring_joints")
	n.call("当たり判定の数", "spring_colliders")
	n.call("コンストレイントの数", "constraints")


# ---- 上限との照合

func _build_limits(s: Dictionary) -> void:
	var c: Dictionary = UiWidgets.card(_page, "サービスの上限")
	var b: VBoxContainer = c["body"]
	var res: Dictionary = Limits.evaluate(s)
	_head = _table_head(b, res)
	_head_card = c["card"]
	for old in _sticky.get_children():
		_sticky.remove_child(old)
		old.queue_free()
	# 表の列とそろうよう、カードの内側と同じ余白を付ける
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 16)
	pad.add_theme_constant_override("margin_right", 16)
	_sticky.add_child(pad)
	_table_head(pad, res)
	for r: Dictionary in res["rows"]:
		var sep := ColorRect.new()
		sep.color = UiTheme.LINE
		sep.custom_minimum_size.y = 1
		b.add_child(sep)
		var hb := _table_row(b)
		_cell(hb, I18n.t(str(r["label"])), UiTheme.TEXT_DIM, 1.75)
		_cell(hb, str(r["value"]), UiTheme.TEXT, 1.15)
		for sv: Array in Limits.SERVICES:
			var cell: Dictionary = r["cells"].get(sv[0], {})
			if cell.is_empty():
				_cell(hb, "", UiTheme.TEXT_MUTED, 1.0)
				continue
			var t := "%s %s" % [LEVEL_MARK[cell["level"]], cell["limit"]]
			if str(cell["note"]) != "":
				t += "\n" + I18n.t(str(cell["note"]))
			var l := _cell(hb, t, LEVEL_COLOR[cell["level"]], 1.0)
			if str(cell["tip"]) != "":
				l.tooltip_text = cell["tip"]
				l.mouse_filter = Control.MOUSE_FILTER_PASS


func _table_head(parent: Container, res: Dictionary) -> HBoxContainer:
	var head := _table_row(parent)
	_cell(head, "", UiTheme.TEXT, 1.75)
	_cell(head, I18n.t("このモデル"), UiTheme.TEXT_DIM, 1.15)
	for sv: Dictionary in res["services"]:
		var sum: String = sv["rank"]
		if sum == "":
			if sv["over"] > 0:
				sum = I18n.tf("%d 項目が超過", [sv["over"]])
			else:
				sum = I18n.t("上限内")
		var hl := _cell(head, I18n.t(str(sv["name"])) + "\n" + LEVEL_MARK[sv["level"]] + " " + sum, LEVEL_COLOR[sv["level"]], 1.0)
		hl.add_theme_font_override("font", UiTheme.get_theme().get_font("font", "SectionLabel"))
	return head


func _table_row(parent: Container) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	parent.add_child(hb)
	return hb


func _cell(hb: HBoxContainer, t: String, col: Color, ratio: float) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_stretch_ratio = ratio
	l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	l.add_theme_color_override("font_color", col)
	hb.add_child(l)
	return l
