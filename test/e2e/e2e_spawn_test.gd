extends GdUnitTestSuite

const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array


class Offers extends "res://scripts/main.gd":
	signal resume_offer
	var tape := []
	var toasts := []
	var hold_first := false
	var screen: Node

	# There is no scene to clean up here. The real host pause still interrupts the start.
	func _let_go() -> void:
		pass

	func run_start(carrier: GameUnit, start: Dictionary) -> bool:
		return await _run_start_rules(carrier, start)

	func offer(carrier: GameUnit) -> bool:
		return await _solo_try_spawn(carrier)

	func _show_toast(text: String) -> void:
		toasts.append(text)

	func _solo_create_rule_unit(carrier: GameUnit, anchor: ModelInstance, raw: String,
			reach_in: float, origin: String, pooled_casualty := false) -> bool:
		tape.append([opr_army_manager.current_round, carrier.models.find(anchor), raw, reach_in, origin])
		if screen != null and tape.size() == 1:
			return await ArrivalFacade.ask_spawn(screen, _start_cut(carrier))
		if hold_first and tape.size() == 1:
			await resume_offer
		return (not hold_first) and tape.size() == 2   # decline the first, place the second, decline the retry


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


func test_identical_bearers_offer_in_slot_order_and_only_the_decline_returns() -> void:
	var table: Offers = auto_free(Offers.new())
	table.opr_army_manager = _main.opr_army_manager
	table.opr_army_manager.current_round = 1
	var carrier := _carrier()
	var second := ModelInstance.from_dict(carrier.models[0].to_dict())
	second.unit = carrier
	second.node = carrier.models[0].node
	carrier.models.append(second)
	var raw := "Spawn(Hatchlings [3])"
	var a := "0:" + raw
	var b := "1:" + raw
	carrier.unit_properties["ambush_reserve"] = true
	assert_bool(await table.offer(carrier)).is_false()
	assert_array(table.tape).is_empty()
	assert_bool(carrier.unit_properties.has("spawn_offered_round")).is_false()
	carrier.unit_properties["ambush_reserve"] = false
	assert_bool(await table.offer(carrier)).is_true()
	assert_dict(carrier.unit_properties.spawn_offered_round).is_equal({a: 1, b: 1})
	assert_dict(carrier.unit_properties.spawn_spent).is_equal({b: true})
	var saved := GameUnit.from_dict(JSON.parse_string(JSON.stringify(carrier.to_dict())))
	carrier.unit_properties = saved.unit_properties
	assert_bool(await table.offer(carrier)).is_false()
	table.opr_army_manager.current_round = 2
	assert_bool(await table.offer(carrier)).is_false()
	assert_array(table.tape).is_equal([[1, 0, raw, 6.0, "spawn"], [1, 1, raw, 6.0, "spawn"], [2, 0, raw, 6.0, "spawn"]])
	assert_dict(carrier.unit_properties.spawn_offered_round).is_equal({a: 2, b: 1.0})   # JSON loads the untouched stamp as a float
	assert_dict(carrier.unit_properties.spawn_spent).is_equal({b: true})


## Next Round does not move on while the first of two Spawn bearers waits for its offer; after declining it the second
## bearer is still asked in the same round.
func test_next_round_waits_while_the_first_spawn_offer_is_open() -> void:
	var table: Offers = auto_free(Offers.new())
	table.opr_army_manager = _main.opr_army_manager
	table.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	table.opr_army_manager.current_round = 1
	table.hold_first = true
	var carrier := _carrier()
	var second := ModelInstance.from_dict(carrier.models[0].to_dict())
	second.unit = carrier
	second.node = carrier.models[0].node
	carrier.models.append(second)
	var raw := "Spawn(Hatchlings [3])"
	var mark := CoreActivation.begin_start_mark(table, carrier)
	assert_bool(mark.is_empty()).override_failure_message("the start mark is already running").is_false()
	var result := [null]
	var job := func() -> void:
		result[0] = await table.offer(carrier)
	job.call()
	assert_array(table.tape).override_failure_message("the first offer is not open yet").has_size(1)
	await table._do_next_round(1)
	assert_int(table.opr_army_manager.current_round).override_failure_message("the round moved on under the open spawn offer").is_equal(1)
	assert_array(table.toasts).override_failure_message("the hold does not name the unit").contains(["Finish the start of Carrier first."])
	table.resume_offer.emit()
	var until := Time.get_ticks_msec() + 2000
	while result[0] == null and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(result[0] is bool).override_failure_message("the offer loop did not finish").is_true()
	assert_array(table.tape).override_failure_message("the two bearers were not both asked in round 1: %s" % [table.tape]) \
		.is_equal([[1, 0, raw, 6.0, "spawn"], [1, 1, raw, 6.0, "spawn"]])
	assert_dict(carrier.unit_properties.get("spawn_offered_round", {})).override_failure_message("the second bearer was not offered in the same round") \
		.is_equal({"0:" + raw: 1, "1:" + raw: 1})
	assert_bool(CoreActivation.finish_start_mark(table, carrier, mark)).is_true()
	await table._do_next_round(1)
	assert_int(table.opr_army_manager.current_round).override_failure_message("Next Round is still held after the start").is_equal(2)


func test_a_partner_advances_while_spawn_is_open(accepted: bool, test_parameters := [[true], [false]]) -> void:
	var table: Offers = auto_free(Offers.new())
	table.screen = _main
	table.opr_army_manager = _main.opr_army_manager
	table.opr_army_manager.current_round = 1
	var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
	net.army_manager = table.opr_army_manager
	table.network_manager = net
	var carrier := _carrier()
	var start := {}
	var done := []
	(func() -> void: done.append(await table.run_start(carrier, start))).call()
	var card := _main.get_children().filter(func(node): return node is PromptCard).front() as PromptCard
	assert_object(card).is_not_null()
	if card == null: return
	var ghosts := func() -> Array: return _main.get_children().filter(func(node): return node is PlacementGhost)
	if accepted:
		card.resolve(true)
		var ready := Time.get_ticks_msec() + 2000
		while ghosts.call().is_empty() and Time.get_ticks_msec() < ready:
			await get_tree().process_frame
		assert_array(ghosts.call()).has_size(1)
	net.sync_round_advance(false)
	assert_int(table.opr_army_manager.current_round).is_equal(2)
	var until := Time.get_ticks_msec() + 2000
	while (done.is_empty() or is_instance_valid(card) or not ghosts.call().is_empty()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(ghosts.call()).is_empty()
	assert_bool(is_instance_valid(card)).is_false()
	assert_array(done).is_equal([false])
	assert_bool(start.get("cut", false)).is_true()
	assert_bool(CoreActivation.start_running(table, carrier)).is_false()
	assert_array(_spawned()).is_empty()
	assert_dict(carrier.unit_properties.get("spawn_spent", {})).is_empty()
	var retry := {}
	await table.run_start(carrier, retry)
	assert_dict(retry).is_empty()
	assert_int(int(carrier.unit_properties.get("activation_started_round", -1))).is_equal(2)
	assert_array(table.tape).has_size(2)
	if is_instance_valid(card): card.resolve(false)
	for ghost in ghosts.call(): ghost.cancel()


func test_the_guest_loses_the_host_while_spawn_waits(pause: bool, test_parameters := [[true], [false]]) -> void:
	var table: Offers = auto_free(Offers.new())
	table.opr_army_manager = _main.opr_army_manager
	table.opr_army_manager.current_round = 1
	table.battle_log = _main.battle_log
	table.network_status_label = _main.network_status_label
	var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
	net.is_host = false
	net.army_manager = table.opr_army_manager
	table.network_manager = net
	table.hold_first = true
	var carrier := _carrier()
	var second := ModelInstance.from_dict(carrier.models[0].to_dict())
	second.unit = carrier
	second.node = carrier.models[0].node
	carrier.models.append(second)
	var start := {}
	var done := [false]
	var job := func() -> void:
		await table.run_start(carrier, start)
		done[0] = true
	job.call()
	assert_array(table.tape).has_size(1)
	var duplicate := {}
	await table.run_start(carrier, duplicate)
	assert_bool(duplicate.get("cut", false)).is_true()
	assert_bool(CoreActivation.start_running(table, carrier)).is_true()
	if pause:
		ArmyImportFlow.host_paused(table)
	else:
		net.active = false
	net.wire.clear()
	table.resume_offer.emit()
	assert_array(table.tape).has_size(1)
	assert_bool(done[0]).is_true()
	assert_bool(start.get("cut", false)).is_true()
	assert_bool(CoreActivation.start_running(table, carrier)).is_false()
	assert_bool(carrier.unit_properties.has("activation_started_round")).is_false()
	assert_array(net.wire).is_empty()
	assert_dict(carrier.unit_properties.spawn_offered_round).is_empty()
	net.active = true
	await table.run_start(carrier, {})
	assert_array(table.tape).has_size(3)
	assert_int(table.tape[1][1]).is_zero()


func test_failed_insertion_holds_only_this_round_and_success_survives_reload() -> void:
	var carrier := _carrier()
	var manager: OPRArmyManager = _main.opr_army_manager
	var scene := manager.object_manager
	var created := []
	manager.runtime_unit_created.connect(func(_unit: GameUnit, origin: String) -> void: created.append(origin))
	var key := "0:Spawn(Hatchlings [3])"
	var tape := []
	for round_number in [1, 1, 2, 3]:
		manager.current_round = round_number
		if tape.is_empty():
			manager.object_manager = null   # legal positions, but the scene cannot insert the unit
		await _main.begin_activation(carrier)
		manager.object_manager = scene
		tape.append([carrier.unit_properties.spawn_offered_round.duplicate(),
			carrier.unit_properties.spawn_spent.duplicate(), manager.get_all_game_units().size(), created.duplicate()])
		if round_number == 2:
			var restored := GameUnit.from_dict(JSON.parse_string(JSON.stringify(carrier.to_dict())))
			carrier.unit_properties = restored.unit_properties
	assert_array(tape).is_equal([
		[{key: 1}, {}, 1, []], [{key: 1}, {}, 1, []],
		[{key: 2}, {key: true}, 2, ["spawn"]], [{key: 2.0}, {key: true}, 2, ["spawn"]]])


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


func test_guest_spawn_offer_and_success_survive_rejoin(coop: bool, test_parameters := [[false], [true]]) -> void:
	var carrier := _carrier()
	var manager: OPRArmyManager = _main.opr_army_manager
	var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
	net.army_manager = manager
	var original: Node = _main.network_manager
	_main.network_manager = net
	if not coop:
		_main.solo_ai_slots = {}
		manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var key := "0:Spawn(Hatchlings [3])"
	var scene := manager.object_manager
	for round_no in [1, 2]:
		manager.current_round = round_no
		net.is_host = false
		manager.object_manager = null if round_no == 1 else scene
		await _main.begin_activation(carrier)
		manager.object_manager = scene
		assert_dict(carrier.unit_properties.spawn_offered_round).is_equal({key: round_no})
		assert_dict(carrier.unit_properties.spawn_spent).is_equal({} if round_no == 1 else {key: true})
		var sent := net.replay_on_host(carrier, ["spawn_offered_round", "spawn_spent"])
		assert_array(sent).contains(["spawn_offered_round"])
		if round_no == 2:
			assert_array(sent).contains(["spawn_spent"])
		var state: Dictionary = JSON.parse_string(JSON.stringify(_main.save_manager.serialize_game_state()))
		for row in state.game_units:
			if row.unit_id == carrier.unit_id:
				carrier.unit_properties = GameUnit.from_dict(row).unit_properties
		net.is_host = false
		manager.object_manager = null if round_no == 1 else scene
		await _main.begin_activation(carrier)
		manager.object_manager = scene
		assert_int(_spawned().size()).is_equal(round_no - 1)
	manager.current_round = 3
	await _main.begin_activation(carrier)
	assert_int(_spawned().size()).is_equal(1)
	_main.network_manager = original
