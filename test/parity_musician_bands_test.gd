extends GdUnitTestSuite
## W-P1 parity — Musician reaches the LAB's move bands. The game grants +1"
## on every move band inside _act(); the sim's seven band reads used the raw
## bands and imagined carriers 1" short. sim_move_bands() is the one truth.

func _unit(id: String, pid: int, rules: Array) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = id
	u.unit_properties = {"player_id": pid, "name": id, "quality": 4, "defense": 4,
		"special_rules": rules}
	var m: ModelInstance = ModelInstance.new()
	m.unit = u
	m.is_alive = true
	m.node = auto_free(Node3D.new())
	add_child(m.node)
	u.models.append(m)
	return u


func test_sim_bands_carry_the_musician_inch_on_both_bands() -> void:
	var plain := _unit("Plain", 1, [])
	var brass := _unit("Brass", 1, ["Musician"])
	var pb: Dictionary = SoloController.sim_move_bands(plain)
	var bb: Dictionary = SoloController.sim_move_bands(brass)
	assert_float(float(bb["advance"])).is_equal_approx(float(pb["advance"]) + 1.0, 0.001)
	assert_float(float(bb["rush"])).is_equal_approx(float(pb["rush"]) + 1.0, 0.001)


## The snapshot the core reads carries the same bands: state_to_plain stamps `bands` from sim_move_bands, so the imagined
## carrier moves the extra inch in the Rust resolve (core/nml-core/src/tests/sim/band_parts.rs).
func test_the_plain_snapshot_carries_the_musician_inch_to_the_core() -> void:
	var brass := _unit("Brass", 1, ["Musician"])
	var plain := _unit("Plain", 1, [])
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Brass": brass, "Plain": plain}
	var units: Dictionary = BattleSim.state_to_plain(BattleSim.capture(army))["units"]
	var bb: Dictionary = (units["Brass"] as Dictionary)["bands"]
	var pb: Dictionary = (units["Plain"] as Dictionary)["bands"]
	assert_float(float(bb["rush"])).is_equal_approx(float(pb["rush"]) + 1.0, 0.001)
	assert_float(float(bb["advance"])).is_equal_approx(float(pb["advance"]) + 1.0, 0.001)

func test_capture_recorder_and_replay_apply_one_bonus_without_opening_a_board() -> void:
	var brass := _unit("Brass", 1, ["Musician"])
	brass.unit_properties["game_system"] = "aof"
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Brass": brass}
	var core := CoreActivation.rules_core()
	var handles := int(core.live_handles())
	var state := BattleSim.capture(army)
	var plain: Dictionary = BattleSim.state_to_plain(state)["units"]["Brass"]
	var profile: Dictionary = AiActRecorder._header_line(state, Callable())["profiles"]["Brass"]
	var replay := preload("res://tools/plain_state_replay.gd")._stand_in_unit(profile, plain)
	var raw := SoloController.move_bands_for_unit(brass, null)
	assert_bool(replay.unit_properties.has("spell_move_mod")).is_false()
	for bands in [plain.bands, profile.move_bands, SoloController.sim_move_bands(replay)]:
		for key in ["advance", "rush", "charge"]:
			assert_float(float(bands[key])).is_equal(float(raw[key]) + 1.0)
	assert_int(int(core.live_handles())).is_equal(handles)


func test_simulation_fold_keeps_raw_values_and_uses_the_unmodified_rush() -> void:
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("simulation_bands")).is_true()
	if not core.has_method("simulation_bands"):
		return
	var raw := {"advance": 5, "rush": 10.5, "trace": "kept"}
	var out: Dictionary = core.simulation_bands(raw, 0.25)
	assert_dict(out).is_equal({"advance": 5.25, "rush": 10.75, "charge": 10.75, "trace": "kept"})
	assert_dict(raw).is_equal({"advance": 5, "rush": 10.5, "trace": "kept"})
	for amount in [0.0, -0.5]:
		var same: Dictionary = core.simulation_bands(raw, amount)
		assert_dict(same).is_equal(raw)
		assert_int(typeof(same.advance)).is_equal(TYPE_INT)
		same.advance = 0
		assert_int(raw.advance).is_equal(5)
	assert_dict(core.simulation_bands({"charge": 0}, 1.0)).is_equal({"advance": 7.0, "rush": 13.0, "charge": 1.0})
