extends TestCase
## Interface languages: languages.yaml, the merged translations of
## assets/locales and the language setting of Data.

const LANGS: Array[String] = ["en", "ru", "es", "de", "it", "fr", "ja", "ko", "zh", "vi"]


func test_all_languages_listed() -> void:
	var gd: GameData = TestHelpers.data()
	var ids: Array[String] = []
	for l: Variant in gd.languages():
		ids.append(str((l as Dictionary)["id"]))
		check(str((l as Dictionary)["name"]) != "", "language %s has its own name" % ids[-1])
	check_eq(ids, LANGS, "the ten interface languages, English first")
	check(gd.has_language("ja") and not gd.has_language("xx"), "has_language")


func test_every_language_has_ui_texts() -> void:
	var gd: GameData = TestHelpers.data()
	for lang: String in LANGS:
		check(gd.ui("menu_new_game", lang) != "", "%s: menu text" % lang)
		check(gd.ui("set_language_auto", lang).contains("%s"), "%s: placeholder kept" % lang)
		check(GameData.text_of(gd.find("units", "settlers"), "name", lang) != "", "%s: unit name" % lang)
	check(gd.ui("menu_new_game", "de") != gd.ui("menu_new_game", "en"), "German is translated")
	check(gd.ui("menu_new_game", "ja") != gd.ui("menu_new_game", "en"), "Japanese is translated")
	check_eq(gd.ui("menu_new_game", "xx"), gd.ui("menu_new_game", "en"), "unknown language falls back to English")


func test_language_setting_resolves() -> void:
	if Data.data.languages().is_empty():
		Data.data = TestHelpers.data()  # headless tests start before Data loads
	check_eq(Data.resolve_language("de"), "de", "explicit language")
	check_eq(Data.resolve_language("xx"), "en", "unknown language -> English")
	var sys: String = Data.resolve_language(Data.AUTO_LANGUAGE)
	check(sys == Data.system_language() and Data.data.has_language(sys), "auto follows the system or English")
