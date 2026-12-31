extends GdUnitTestSuite
## Probe for the whole-game watchdog: a hung activation counts one hang, two activations never false-alarm.

const GameSuite := preload("res://test/e2e/e2e_aofr_whole_regiments_game_test.gd")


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
	var s = _probe_suite()
	var fired := [0]
	s._on_hang = func() -> void: fired[0] += 1
	s._arm_watchdog("probe_hung", 1)
	await get_tree().create_timer(2.0).timeout
	assert_int(fired[0]).is_equal(1)
	assert_bool(s._hung).is_true()
	assert_bool(s._game_emitted).is_true()
	s._finished = true
	s.free()


func test_watchdog_two_activations_do_not_false_alarm() -> void:
	var s = _probe_suite()
	var fired := [0]
	s._on_hang = func() -> void: fired[0] += 1
	s._arm_watchdog("probe_first", 1)
	await get_tree().create_timer(0.2).timeout
	s._start_ms = Time.get_ticks_msec()
	s._last_activation = "seq=2 round=1 unit=Probe action=advances"
	s._arm_watchdog("probe_second", 3)
	await get_tree().create_timer(1.5).timeout
	assert_int(fired[0]).is_equal(0)
	s._finished = true
	await get_tree().create_timer(1.8).timeout
	assert_int(fired[0]).is_equal(0)
	assert_bool(s._hung).is_false()
	assert_int(s._watch_token).is_greater(1)
	s.free()
