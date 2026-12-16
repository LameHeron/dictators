class_name TestCase
extends RefCounted
## Base class for tests. runner.gd calls every test_* method.

var failures: PackedStringArray = PackedStringArray()


func before_each() -> void:
	pass


func check(cond: bool, message: String) -> void:
	if not cond:
		failures.append(message)


func check_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	if typeof(actual) != typeof(expected) or actual != expected:
		failures.append("%s: expected %s, got %s" % [message, var_to_str(expected), var_to_str(actual)])
