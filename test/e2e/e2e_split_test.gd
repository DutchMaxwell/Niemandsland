extends GdUnitTestSuite

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array


class Attempts extends "res://scripts/main.gd":
	var tape := []
	var parked_at_offer := []

	func split(unit: GameUnit, anchor: ModelInstance) -> void:
		await _solo_split_from_last_model(unit, anchor)

	func _solo_create_rule_unit(carrier: GameUnit, anchor: ModelInstance, raw: String,
			reach_in: float, origin: String, pooled_casualty := false) -> bool:
		parked_at_offer.append(anchor.node.get_meta("deleted", false))
		tape.append([carrier.get_name(), raw, reach_in, origin, anchor.node.global_position, pooled_casualty])
		return false   # declining the first entry must not hide a distinct second entry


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
	army.army_id = "split_fixture"
	army.game_system_abbrev = "gf"
	army.faction_folder = "daemons_of_change"
	manager.armies[2] = army
	manager.api_client._army_books[army.army_id] = {"units": [{"id": "hatchlings",
		"name": "Hatchlings", "size": 3, "quality": 5, "defense": 5, "specialRules": [],
		"equipment": [{"name": "Claws", "range": 0, "attacks": 1}]}]}
	var profile := OPRApiClient.OPRUnit.new()
	profile.name = "Carrier"
	profile.size = 2
	profile.quality = 4
	profile.defense = 4
	profile.game_system = "gf"
	profile.base_size_round = 25
	profile.special_rules.assign(["Split(Hatchlings [3])"])
	return manager.create_runtime_unit({"opr_unit": profile, "faction_folder": "daemons_of_change"},
		2, [Vector3.ZERO, Vector3(0.05, 0, 0)], "fixture")


func _spawned() -> Array:
	return _main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return str(u.unit_properties.get("origin", "")) == "split")


func _assert_split_at(anchor: Vector3, radius: float) -> void:
	var units := _spawned()
	assert_array(units).has_size(1)
	if units.is_empty():
		return
	var child := units[0] as GameUnit
	assert_int(child.get_alive_count()).is_equal(3)
	var points := PackedVector3Array()
	for model in child.models:
		points.append(model.node.global_position)
	var round_number: int = _main.opr_army_manager.current_round
	assert_that(ArrivalFacade.created_unit(child)).is_equal({"positions": points, "origin": "split",
		"origin_round": round_number, "activated": false, "arrived": round_number})
	assert_int(child.get_quality()).is_equal(5)
	for model in child.get_alive_models():
		var mi := model as ModelInstance
		var distance := mi.node.global_position.distance_to(anchor)
		assert_float(distance + SoloController.model_base_radius_m(mi)).is_less_equal(6.0 * INCH + radius + 0.0001)
		assert_float(distance).is_greater_equal(radius + SoloController.model_base_radius_m(mi))
	var text := ""
	for entry in _main.battle_log.entries():
		text += str(entry["text"]) + "\n"
	assert_str(text).contains("Split:")
	assert_str(text).contains("Hatchlings")


## One model dies through the seam every landing ends in (`_solo_remove_dead_models`, as `CoreActivation.land_step` parks
## the core's dead).
func _kill(carrier: GameUnit, mi: ModelInstance) -> void:
	mi.apply_damage(maxi(mi.wounds_current, 1))
	var died: Array[ModelInstance] = [mi]
	await SoloHarness.remove_dead(_main, carrier, died, 2)


func test_split_waits_for_last_casualty_and_uses_its_table_position_once() -> void:
	var carrier := _carrier()
	await _kill(carrier, carrier.get_alive_models()[1] as ModelInstance)
	assert_array(_spawned()).is_empty()
	var last := carrier.get_alive_models()[0] as ModelInstance
	var anchor := last.node.global_position
	var radius := SoloController.model_base_radius_m(last)
	await _kill(carrier, last)
	_assert_split_at(anchor, radius)


func test_joined_split_uses_the_final_loss_once_before_parking() -> void:
	var table: Attempts = auto_free(Attempts.new())
	table.opr_army_manager = _main.opr_army_manager
	var host := _carrier()
	var hero := Boot.make_unit(_main, 2, "Hero", [Vector3(0.1, 0, 0)])
	hero.unit_properties["special_rules"] = ["Hero"]
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	var casualties: Array[ModelInstance] = []
	for model in host.models:
		model.is_alive = false
		casualties.append(model)
	await SoloHarness.remove_dead(table, host, casualties, 2)
	assert_array(table.tape).is_empty()
	var last: ModelInstance = hero.models[0]
	var position := last.node.global_position
	last.is_alive = false
	var final: Array[ModelInstance] = [last]
	await SoloHarness.remove_dead(table, hero, final, 2)
	assert_array(table.tape).is_equal([["Carrier", "Split(Hatchlings [3])", 6.0, "split", position, false]])
	assert_array(table.parked_at_offer).is_equal([false])
	assert_bool(last.node.get_meta("deleted", false)).is_true()
	await SoloHarness.remove_dead(table, hero, final, 2)
	assert_array(table.tape).has_size(1)
	table.tape.clear()
	var missing: Array[ModelInstance] = [ModelInstance.new()]
	await SoloHarness.remove_dead(table, hero, missing, 2)
	assert_array(table.tape).is_empty()


func test_split_keeps_first_member_for_each_raw_entry_at_the_last_position() -> void:
	var table: Attempts = auto_free(Attempts.new())
	var host := _carrier()
	var hero := GameUnit.new()
	var first := "Split(Hatchlings [3])"
	var second := "Split(Brood [2])"
	hero.unit_properties = {"name": "Hero", "faction_folder": "daemons_of_change", "game_system": "gf",
		"special_rules": ["Hero", first, "Split Extra", second, second]}
	host.unit_properties["attached_heroes"] = [hero]
	var anchor := host.models[1] as ModelInstance
	var last := anchor.node.global_position
	for model in host.models:
		model.is_alive = false
	await table.split(host, ModelInstance.new())   # no standing node left to measure from
	assert_array(table.tape).is_empty()
	await table.split(host, anchor)
	assert_array(table.tape).is_equal([
		["Carrier", first, 6.0, "split", last, false], ["Hero", second, 6.0, "split", last, false]])


func test_split_registry_entries_expose_the_consumed_placement_limit() -> void:
	for system in ["gf", "gff", "aof", "aofr", "aofs"]:
		var faction: String = {"gf": "daemons_of_change", "gff": "wormhole_daemons_of_change",
			"aof": "daemons_of_change"}.get(system, "rift_daemons_of_change")
		assert_bool(RulesRegistry.has_primitive(system, faction, "Split")).is_true()
		assert_int(int(RulesRegistry.param(system, faction, "Split", "place_in", 0))).is_equal(6)
