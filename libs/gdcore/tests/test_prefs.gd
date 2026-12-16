extends TestCase

const PATH: String = "user://test_prefs.cfg"


func test_roundtrip_keeps_other_sections() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("ui", "language", "en")
	cfg.save(PATH)
	var old_grid: bool = Prefs.show_grid
	var old_music: float = Prefs.music_volume
	var old_autosave: int = Prefs.autosave_every
	Prefs.show_grid = true
	Prefs.music_volume = 0.25
	Prefs.autosave_every = 5
	Prefs.save(PATH)
	Prefs.show_grid = false
	Prefs.music_volume = 1.0
	Prefs.autosave_every = 1
	Prefs.load_file(PATH)
	check_eq(Prefs.show_grid, true, "grid restored")
	check(is_equal_approx(Prefs.music_volume, 0.25), "music volume restored")
	check_eq(Prefs.autosave_every, 5, "autosave restored")
	var back := ConfigFile.new()
	back.load(PATH)
	check_eq(str(back.get_value("ui", "language", "")), "en", "language key kept")
	Prefs.show_grid = old_grid
	Prefs.music_volume = old_music
	Prefs.autosave_every = old_autosave
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))


func test_autosave_due() -> void:
	var old: int = Prefs.autosave_every
	Prefs.autosave_every = 5
	check(Prefs.autosave_due(10) and not Prefs.autosave_due(11), "every 5 turns")
	Prefs.autosave_every = 0
	check(not Prefs.autosave_due(10), "off")
	Prefs.autosave_every = old


func test_every_field_has_getter() -> void:
	for name: String in Prefs.FIELDS:
		check(Prefs.get_value(name) != null, "getter for %s" % name)
