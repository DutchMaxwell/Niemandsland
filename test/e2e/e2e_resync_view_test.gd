extends GdUnitTestSuite
## A guest that comes back gets the host's full state. A load then puts three things on screen that the state alone does
## not: the unit strip, the battle log's round and the carried relic (hidden at its spot). The re-sync must do the same.
## Drives the real state send and receive over main.tscn.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(id: String, unit_name: String) -> Dictionary:
	return {"id": id, "selectionId": id, "name": unit_name, "size": 3, "cost": 100, "quality": 4, "defense": 4,
		"rules": [], "weapons": [], "items": [], "loadout": [], "upgrades": [], "selectedUpgrades": []}


func test_a_restarted_guest_sees_what_a_load_would_show() -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var client := OPRApiClient.new()
	var army := client.build_army_offline({"id": "v", "name": "View", "gameSystem": "gf", "specialRules": [],
		"units": [_unit("a", "Carriers"), _unit("b", "Others")]})
	client.free()
	army.player_id = 1
	await ArmyImportFlow.accept(_main, army)
	am.settle_spawn_drop()
	await E2EBoot.settle(get_tree())
	am.advance_round()
	var carrier: GameUnit = am.get_game_units_for_player(1)[0]
	var spots: Array[Vector2] = [Vector2(-6, 2)]
	_main.map_layout_editor.mission_objectives = spots
	_main.terrain_overlay.update_objectives([Vector3(-6 * INCH, 0, 2 * INCH)])
	SoloController.mission_reset("end", {}, [{"carried_by": carrier.unit_id}])
	ArmyImportFlow.show_carried(_main)
	var real = _main.network_manager
	var net := SkirmishTable.WireNet.new()
	net.is_host = true
	net.army_manager = am
	_main.network_manager = net
	ArmyImportFlow.send_state(_main, 2)
	_main.network_manager = real
	var state: Dictionary = bytes_to_var(var_to_bytes(net.wire.back()["p"]["state"]))
	net.free()
	# the guest's table as a fresh start leaves it
	_main.object_manager.clear_all_objects(false)
	_main.unit_dock.rebuild()
	_main.battle_log.current_round = 1
	await _runner.simulate_frames(2)
	assert_int(_main.unit_dock._cards.size()).is_equal(0)
	await ArmyImportFlow.join(_main, state)
	await E2EBoot.settle(get_tree())
	assert_int(_main.unit_dock._cards.size()).override_failure_message("unit strip").is_equal(2)
	assert_int(_main.battle_log.current_round).override_failure_message("log round").is_equal(2)
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).override_failure_message("carried relic shown").is_false()
