extends SceneTree
## Test runner: godot --headless --path apps/desktop -s res://addons/gdcore/tests/runner.gd
## Finds tests/test_*.gd, calls their test_* methods, exits with code 1 on failures.
## Pass a name filter after "--", e.g. -- world

const TESTS_DIR: String = "res://addons/gdcore/tests"


func _initialize() -> void:
	var filter: String = ""
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() > 0:
		filter = args[0]
	var passed := 0
	var failed := 0
	var files: PackedStringArray = DirAccess.get_files_at(TESTS_DIR)
	files.sort()
	for file: String in files:
		if not (file.begins_with("test_") and file.ends_with(".gd")) or file == "test_case.gd":
			continue
		if not filter.is_empty() and not file.contains(filter):
			continue
		var script: GDScript = load(TESTS_DIR.path_join(file)) as GDScript
		if script == null or not script.can_instantiate():
			print("FAIL %s: script does not compile" % file)
			failed += 1
			continue
		for method: Dictionary in script.get_script_method_list():
			var mname: String = method["name"]
			if not mname.begins_with("test_"):
				continue
			var t: TestCase = script.new() as TestCase
			t.before_each()
			t.call(mname)
			if t.failures.is_empty():
				passed += 1
			else:
				failed += 1
				print("FAIL %s::%s" % [file.get_basename(), mname])
				for f: String in t.failures:
					print("     ", f)
	print("Tests: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)
