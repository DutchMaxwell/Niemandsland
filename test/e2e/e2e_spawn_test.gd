extends GdUnitTestSuite

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array


func before_test() -> void:
	Boot.arm_harness_mode()
	_roots = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _roots)
	_main = null
	_runner = null


func _carrier() -> GameUnit:
	var manager: OPRArmyManager = _main.opr_army_manager
	var army := OPRApiClient.OPRArmy.new()
	army.army_id = "spawn_fixture"
	army.game_system_abbrev = "gf"
	army.faction_folder = "alien_hives"
	manager.armies[2] = army
	manager.api_client._army_books[army.army_id] = {"units": [{"id": "hatchlings",
		"name": "Hatchlings", "size": 3, "quality": 5, "defense": 5, "specialRules": [],
		"equipment": [{"name": "Claws", "range": 0, "attacks": 1}]}]}
	var profile := OPRApiClient.OPRUnit.new()
	profile.name = "Carrier"
	profile.size = 1
	profile.quality = 4
	profile.defense = 4
	profile.game_system = "gf"
	profile.base_size_round = 25
	profile.special_rules.assign(["Spawn(Hatchlings [3])"])
	return manager.create_runtime_unit({"opr_unit": profile, "faction_folder": "alien_hives"},
		2, [Vector3.ZERO], "fixture")


func _spawned() -> Array:
	return _main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return str(u.unit_properties.get("origin", "")) == "spawn")


func test_spawn_activation_builds_the_book_profile_once_with_legal_bases_and_named_log() -> void:
	var carrier := _carrier()
	assert_object(carrier).is_not_null()
	await _main.begin_activation(carrier)
	var units := _spawned()
	assert_array(units).has_size(1)
	if units.is_empty():
		return
	var spawned := units[0] as GameUnit
	assert_int(spawned.get_alive_count()).is_equal(3)
	var points := PackedVector3Array()
	for model in spawned.models:
		points.append(model.node.global_position)
	var round_number: int = _main.opr_army_manager.current_round
	assert_that(ArrivalFacade.created_unit(spawned)).is_equal({"positions": points, "origin": "spawn",
		"origin_round": round_number, "activated": false, "arrived": round_number})
	assert_int(spawned.get_quality()).is_equal(5)
	assert_bool(spawned.is_activated).is_false()
	var bearer := carrier.models[0] as ModelInstance
	for model in spawned.get_alive_models():
		var mi := model as ModelInstance
		assert_float(mi.node.global_position.distance_to(bearer.node.global_position)
			+ SoloController.model_base_radius_m(mi)) \
			.is_less_equal(6.0 * INCH + SoloController.model_base_radius_m(bearer) + 0.0001)
		assert_float(mi.node.global_position.distance_to(bearer.node.global_position)) \
			.is_greater_equal(SoloController.model_base_radius_m(mi) + SoloController.model_base_radius_m(bearer))
	var text := ""
	for entry in _main.battle_log.entries():
		text += str(entry["text"]) + "\n"
	assert_str(text).contains("Spawn:")
	assert_str(text).contains("Hatchlings")
	await _main.begin_activation(carrier)
	_main.opr_army_manager.current_round += 1
	await _main.begin_activation(carrier)
	assert_array(_spawned()).has_size(1)


func test_spawn_registry_entries_expose_the_consumed_placement_and_use_limits() -> void:
	var contexts := {"gf": ["alien_hives", "ratmen_clans", "robot_legions", "daemons_of_lust"],
		"gff": ["wormhole_daemons_of_lust"],
		"aof": ["dwarves", "daemons_of_lust", "saurians", "vampiric_undead", "wood_elves"],
		"aofr": ["dwarves", "rift_daemons_of_lust", "saurians", "vampiric_undead", "wood_elves"],
		"aofs": ["rift_daemons_of_lust"]}
	for system in contexts:
		for faction in contexts[system]:
			assert_bool(RulesRegistry.has_primitive(system, faction, "Spawn")).is_true()
			assert_int(int(RulesRegistry.param(system, faction, "Spawn", "place_in", 0))).is_equal(6)
			assert_bool(bool(RulesRegistry.param(system, faction, "Spawn", "once_per_game", false))).is_true()


func test_spawn_uses_the_bearer_model_rule_without_a_unit_wide_grant() -> void:
	var carrier := _carrier()
	carrier.unit_properties["special_rules"] = []
	await _main.begin_activation(carrier)
	assert_array(_spawned()).has_size(1)


func test_a_full_spawn_circle_places_nothing_and_says_so() -> void:
	var carrier := _carrier()
	# Blanket the 6" circle (plus a margin) with enemy bases: no legal spot is left inside the reach.
	var wall: Array = []
	var x := -8.0 * INCH
	while x <= 8.0 * INCH:
		var z := -8.0 * INCH
		while z <= 8.0 * INCH:
			if Vector2(x, z).length() > 1.2 * INCH:
				wall.append(Vector3(x, 0.0, z))
			z += 0.9 * INCH
		x += 0.9 * INCH
	var block: GameUnit = _main.opr_army_manager.create_runtime_unit({"opr_unit": _wall_profile(wall.size()),
		"faction_folder": "alien_hives"}, 1, wall, "fixture")
	assert_object(block).is_not_null()
	await ArrivalFacade.try_reanimation(_main, carrier)
	assert_array(_spawned()).override_failure_message("a spawn landed outside its 6\" circle").is_empty()
	var text := ""
	for entry in _main.battle_log.entries():
		text += str(entry["text"]) + "\n"
	assert_that(ArrivalFacade.creation("spawn", true, 3, true, PackedVector3Array(), 1)).is_equal({})
	assert_str(text).contains("no legal placement")


func _wall_profile(n: int) -> OPRApiClient.OPRUnit:
	var p := OPRApiClient.OPRUnit.new()
	p.name = "Wall"
	p.size = n
	p.quality = 4
	p.defense = 4
	p.game_system = "gf"
	p.base_size_round = 25
	return p


func test_a_dead_spawn_anchor_cannot_commit_a_waiting_placement() -> void:
	var carrier := _carrier()
	var anchor := carrier.models[0] as ModelInstance
	anchor.is_alive = false
	var created := await ArrivalFacade.place_spawn(_main, carrier, anchor, "Spawn(Hatchlings [3])")
	assert_bool(created).is_false()
	assert_array(_main.opr_army_manager.get_all_game_units()).has_size(1)
	assert_array(_spawned()).is_empty()


func test_missing_profile_and_cancel_leave_no_new_unit() -> void:
	var carrier := _carrier()
	carrier.models[0].properties["special_rules"] = ["Spawn(Unknown [3])"]
	await _main.begin_activation(carrier)
	assert_array(_main.opr_army_manager.get_all_game_units()).has_size(1)
	var messages := ""
	for event in _main.battle_log.entries():
		messages += str(event["text"])
	assert_str(messages).contains("Unknown profile is unavailable")
	var points := PackedVector3Array([Vector3.RIGHT, Vector3.ZERO, Vector3.LEFT])
	assert_that(ArrivalFacade.creation("spawn", true, 0, true, points, 1)).is_equal({})
	assert_that(ArrivalFacade.creation("spawn", true, 3, false, points, 1)).is_equal({})
	assert_that(ArrivalFacade.creation("spawn", false, 3, true, points, 1)).is_equal({})
