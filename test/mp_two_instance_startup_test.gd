extends GdUnitTestSuite
const HARNESS := "res://test/mp/mp_two_instance_harness.gd"


class FakeMain extends Node:
	var network_status_label := Label.new()

	func _init() -> void:
		add_child(network_status_label)


func test_harness_does_not_fail_on_a_wall_clock_before_the_session_can_be_ready() -> void:
	var harness: Node = auto_free(load(HARNESS).new())
	harness.set("_main", auto_free(FakeMain.new()))
	if harness.get("_started_ms") != null:
		harness.set("_started_ms", Time.get_ticks_msec() - 41000)
	harness.call("_process", 0.0)
	assert_bool(harness.get("_failed")).is_false()
