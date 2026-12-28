extends GdUnitTestSuite
## Probe for the whole-game watchdog. Run only by hand with NML_WATCHDOG_PROBE=hung|healthy.

const GameSuite := preload("res://test/e2e/e2e_aofr_whole_regiments_game_test.gd")
signal never_comes


func _probe_suite():
	var s = GameSuite.new()
	s._tree = get_tree()
	s._main = null
	s._seed = 361004
	s._finished = false
	s._start_ms = Time.get_ticks_msec()
	s._last_activation = "seq=1 round=1 unit=Probe action=advances"
	return s


func test_watchdog_fires_when_the_next_step_never_returns() -> void:
	if OS.get_environment("NML_WATCHDOG_PROBE") != "hung":
		return
	var s = _probe_suite()
	s._arm_watchdog("probe_hung", 1)
	await never_comes


func test_watchdog_two_activations_do_not_false_alarm() -> void:
	if OS.get_environment("NML_WATCHDOG_PROBE") != "healthy":
		return
	var s = _probe_suite()
	s._arm_watchdog("probe_first", 1)
	await get_tree().create_timer(0.2).timeout
	s._start_ms = Time.get_ticks_msec()
	s._last_activation = "seq=2 round=1 unit=Probe action=advances"
	s._arm_watchdog("probe_second", 1)
	await get_tree().create_timer(0.9).timeout
	s._finished = true
	await get_tree().create_timer(0.3).timeout
	assert_int(s._watch_token).is_greater(1)
	s.free()
