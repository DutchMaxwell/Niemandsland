extends GdUnitTestSuite
## Tests the WarAmbience scheduling/maths and the fire-crackle emitter cap.


func _ambience() -> WarAmbience:
	var ambience := WarAmbience.new()
	add_child(ambience)
	return auto_free(ambience)


func test_interval_bounds_are_sane() -> void:
	assert_float(WarAmbience.WAR_SFX_MIN_INTERVAL_S).is_greater(0.0)
	assert_float(WarAmbience.WAR_SFX_MAX_INTERVAL_S).is_greater(WarAmbience.WAR_SFX_MIN_INTERVAL_S)
	# The first shot after enabling must come quickly (audible toggle feedback).
	assert_float(WarAmbience.WAR_SFX_FIRST_DELAY_MAX_S).is_less_equal(8.0)


func test_enabling_schedules_quickly_and_fires_a_sound() -> void:
	var ambience := _ambience()
	ambience.set_war_sounds_enabled(true)
	assert_float(ambience._timer.wait_time).is_between(
			WarAmbience.WAR_SFX_FIRST_DELAY_MIN_S, WarAmbience.WAR_SFX_FIRST_DELAY_MAX_S)

	# Trigger the due-callback directly: a stream must be playing afterwards and the
	# next shot must be scheduled in the regular interval window.
	ambience._on_war_sfx_due()
	assert_bool(ambience._war_player.playing).is_true()
	assert_object(ambience._war_player.stream).is_not_null()
	assert_float(ambience._war_player.volume_db).is_between(
			WarAmbience.WAR_SFX_VOLUME_DB_MIN, WarAmbience.WAR_SFX_VOLUME_DB_MAX)
	assert_float(ambience._timer.wait_time).is_between(
			WarAmbience.WAR_SFX_MIN_INTERVAL_S, WarAmbience.WAR_SFX_MAX_INTERVAL_S)


func test_thunder_volume_falls_with_distance_delay() -> void:
	var previous := 100.0
	for delay in [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]:
		var volume: float = WarAmbience.thunder_volume_db(delay)
		assert_float(volume).is_less(previous)
		previous = volume


func test_fire_crackle_emitters_are_capped() -> void:
	var ambience := _ambience()
	var positions: Array = []
	for i in 7:
		positions.append(Vector3(float(i), 0.0, 0.0))
	ambience.update_fire_crackle(positions)

	for i in WarAmbience.MAX_FIRE_CRACKLE_EMITTERS:
		assert_bool(ambience._crackle_players[i].playing).is_true()
		assert_float(ambience._crackle_players[i].position.x).is_equal_approx(float(i), 0.001)
	assert_int(ambience._crackle_players.size()).is_equal(WarAmbience.MAX_FIRE_CRACKLE_EMITTERS)


func test_crackle_stops_when_fires_clear() -> void:
	var ambience := _ambience()
	ambience.update_fire_crackle([Vector3.ZERO, Vector3.ONE])
	ambience.update_fire_crackle([])
	for crackle in ambience._crackle_players:
		assert_bool(crackle.playing).is_false()


## Never asks for the recordings: where they are cached already, they replace the synthesised sounds
## at once.
class WithoutRecordings extends WarAmbience:
	func _fetch_recordings() -> void:
		pass


## The menu and every table have a WarAmbience of their own; the fallback sounds are made once for
## all of them.
func test_two_ambiences_share_the_synthesised_sounds() -> void:
	var first: WarAmbience = auto_free(WithoutRecordings.new())
	var second: WarAmbience = auto_free(WithoutRecordings.new())
	add_child(first)
	add_child(second)
	assert_object(second._rain_player.stream).is_same(first._rain_player.stream)
	for i in WarAmbience.MAX_FIRE_CRACKLE_EMITTERS:
		assert_object(second._crackle_players[i].stream).is_same(first._crackle_players[0].stream)
	for streams: Array in [[first._artillery_streams, second._artillery_streams],
			[first._mg_streams, second._mg_streams], [first._thunder_streams, second._thunder_streams]]:
		assert_int(streams[0].size()).is_greater(0)
		for i in streams[0].size():
			assert_object(streams[1][i]).is_same(streams[0][i])
	assert_object(first._artillery_streams[0]).is_not_same(first._artillery_streams[1])
