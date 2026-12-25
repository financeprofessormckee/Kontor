extends SceneTree

# Unit suites. Run: godot --headless --path kontor-prototype --script res://tests/run_all.gd

const TestHelpers = preload("res://tests/lib/test_helpers.gd")
const SUITES: Array = [
	"res://tests/unit/market_suite.gd",
	"res://tests/unit/world_suite.gd",
	"res://tests/unit/view_suite.gd",
	"res://tests/unit/house_suite.gd",
	"res://tests/unit/campaign_suite.gd",
	"res://tests/unit/chronicle_suite.gd",
	"res://tests/unit/save_suite.gd",
]


func _initialize() -> void:
	print("=== Kontor test runner ===")
	var passed: int = 0
	var failed: int = 0
	for path in SUITES:
		var r: Dictionary = load(path).new().run(TestHelpers.new())
		passed += int(r["passed_count"])
		failed += int(r["failed_count"])
	print("=== Result: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
