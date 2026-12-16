extends GdUnitTestSuite
## Real automatic hotseat handovers, including the final round. No manual round advance.

var _table: SkirmishTable


func after_test() -> void:
	if _table != null:
		_table.teardown()
	_table = null


func test_last_activation_is_recorded_before_round_settlement_and_game_over(timeout := 180000) -> void:
	_table = await SkirmishTable.boot(self, "H")
	var opener := _table.unit("gf", 1, "Opener", 1, 1, -12.0, 0.0)
	var rear := _table.unit("gf", 2, "Rear", 1, 1, 12.0, 0.0)
	_table.main.terrain_overlay.update_objectives([Vector3(-12.0 * 0.0254, 0, 0)], [0])
	for round_no in range(1, 5):
		for unit in [opener, rear]:
			assert_bool(await _table.start(unit)).is_true()
			await _table.end(unit)
			await _table.runner.simulate_frames(4)
		var entries: Array = _table.main.battle_log.entries()
		var ends := entries.filter(func(e: Dictionary) -> bool: return str(e.text).begins_with("Rear activated by P2"))
		assert_int(ends.size()).is_equal(round_no)
		assert_int(int(ends.back().round)).is_equal(round_no)
		var boundary := "Round %d begins" % (round_no + 1) if round_no < 4 else "=== GAME OVER"
		var index := entries.find_custom(func(e: Dictionary) -> bool: return str(e.text).begins_with(boundary))
		assert_int(entries.find(ends.back())).is_less(index)
