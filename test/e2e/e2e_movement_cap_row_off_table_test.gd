extends GdUnitTestSuite
## The movement row does nothing on a table that has left the tree: no engine error from its unit check.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")


class TreeErrors extends Logger:
	var lines: Array[String] = []

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_editor_notify: bool, _kind: int, _trace: Array) -> void:
		var text := (code + " " + rationale).strip_edges()
		if text.contains("is_inside_tree"):
			lines.append(text)

	func _log_message(_message: String, _error: bool) -> void:
		pass


var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func test_the_movement_row_does_nothing_after_the_table_leaves_the_tree(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	var unit := _t.unit("gff", 1, "Squad", 2, 1, 0.0, 0.0)
	_t.main.object_manager.select_objects(unit.models.map(func(m: ModelInstance) -> Node3D: return m.node))
	assert_bool(await _t.start(unit)).override_failure_message("fixture: no open activation").is_true()
	await E2EBoot.settle(get_tree())
	var log := TreeErrors.new()
	OS.add_logger(log)
	var parent := _t.main.get_parent()
	parent.remove_child(_t.main)
	assert_bool(_t.main.is_inside_tree()).override_failure_message("fixture: the table did not leave the tree").is_false()
	await get_tree().process_frame
	OS.remove_logger(log)
	parent.add_child(_t.main)
	await E2EBoot.settle(get_tree())
	assert_int(log.lines.size()).override_failure_message("\n".join(log.lines)).is_equal(0)
