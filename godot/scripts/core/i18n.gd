extends RefCounted

## Bilingual runtime localization helper (Japanese / English).
## Uses Japanese source text as keys so Japanese mode has zero lookup overhead
## and preserves compatibility with existing Japanese-asserting tests.

const I18nEn := preload("res://scripts/core/i18n_en.gd")
const I18nHelpEn := preload("res://scripts/core/i18n_help_en.gd")
const UiHelpScript := preload("res://scripts/ui/ui_help.gd")

static var _mode: String = "auto"  # "auto" | "ja" | "en"
static var _lang: String = ""      # "" until resolved -> "ja" | "en"


## Detects effective UI language from explicit locale, VRMVIEWER_LANG env var, or OS locale.
## Japanese OS locale -> "ja"; any non-Japanese OS locale -> "en".
static func detect_system_lang(override_locale: String = "") -> String:
	if override_locale == "":
		var env_lang := OS.get_environment("VRMVIEWER_LANG").strip_edges().to_lower().replace("-", "_")
		if env_lang == "ja" or env_lang.begins_with("ja_"):
			return "ja"
		if env_lang == "en" or env_lang.begins_with("en_"):
			return "en"
	var loc := override_locale.strip_edges() if override_locale != "" else OS.get_locale()
	var norm := loc.strip_edges().to_lower().replace("-", "_")
	if norm == "ja" or norm.begins_with("ja_"):
		return "ja"
	if override_locale == "" and OS.get_locale_language().to_lower() == "ja":
		return "ja"
	return "en"


static func normalize_mode(mode: String) -> String:
	var m := mode.strip_edges().to_lower()
	if m in ["auto", "ja", "en"]:
		return m
	return "auto"


static func get_mode() -> String:
	return _mode


## Sets language mode ("auto" / "ja" / "en") and returns the effective language ("ja" | "en").
static func set_mode(mode: String) -> String:
	_mode = normalize_mode(mode)
	_lang = detect_system_lang() if _mode == "auto" else _mode
	return _lang


static func lang() -> String:
	if _lang == "":
		_lang = detect_system_lang() if _mode == "auto" else _mode
	return _lang


static func is_en() -> bool:
	return lang() == "en"


static func t(ja_text: String) -> String:
	if ja_text == "" or lang() == "ja":
		return ja_text
	return str(I18nEn.STRINGS.get(ja_text, ja_text))


static func tf(ja_fmt: String, args: Array) -> String:
	var tmpl: String = t(ja_fmt)
	if args.is_empty():
		return tmpl
	return tmpl % args


static func help(ja_key: String, ja_fallback: String = "") -> String:
	var ja_val: String = str(UiHelpScript.HELP.get(ja_key, ja_fallback))
	if lang() == "ja":
		return ja_val
	return str(I18nHelpEn.HELP.get(ja_key, ja_val))
