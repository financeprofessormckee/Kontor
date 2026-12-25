extends RefCounted

# Minimal assertion recorder shared by the unit suites (pattern from Galt Valley's harness).

var _cases: Array = []
var _suite_name: String = ""


func begin(suite_name: String) -> void:
	_suite_name = suite_name
	_cases.clear()


func end() -> Dictionary:
	var failed: int = _cases.filter(func(c): return not c["passed"]).size()
	return {"suite": _suite_name, "passed_count": _cases.size() - failed, "failed_count": failed}


func _record(label: String, passed: bool, message: String = "") -> void:
	_cases.append({"name": label, "passed": passed})
	if passed:
		print("  PASS  [", _suite_name, "] ", label)
	else:
		print("  FAIL  [", _suite_name, "] ", label, "  ", message)


func assert_true(label: String, cond: bool, message: String = "expected true") -> void:
	_record(label, cond, message)


func assert_eq(label: String, expected, actual) -> void:
	_record(label, expected == actual, "expected=%s actual=%s" % [str(expected), str(actual)])


func assert_close(label: String, expected: float, actual: float, tol: float = 1e-6) -> void:
	_record(label, absf(expected - actual) <= tol, "expected=%f actual=%f tol=%s" % [expected, actual, str(tol)])
