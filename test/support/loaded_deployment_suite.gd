extends GdUnitTestSuite
## The table and the guided deployment against the computer that the loaded-deployment suites share.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/roll_off_facade.gd")
const Sides := preload("res://test/support/deployment_sides_facade.gd")
const CONTROLLER := "res://scripts/solo/solo_controller.gd"
const SAVE := "user://loaded_deployment_sides_test.nml"
const NEXT := "user://loaded_deployment_sides_next_test.nml"
const PRACTICE := "res://assets/tutorial/tutorial_army_p%d.json"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _system_before: String
var _net: Variant = null
var _real_net: Variant = null


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	SoloController.ai_deploy_edge = "pos_z"   # what the table before this one left behind
	_statics().set("deploy_sides", {"axis": "x", "flipped": true})
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_system_before = _main.opr_army_manager.table_system
	_real_net = _main.network_manager


func after_test() -> void:
	if is_instance_valid(_main):
		_main.network_manager = _real_net
		_main.opr_army_manager.table_system = _system_before
	SoloController.mission_reset("end", {})
	SoloController.ai_deploy_edge = ""
	_statics().set("deploy_sides", {})
	_net = null
	for path in [SAVE, NEXT]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The script as an object: its statics are reached by name, so this suite also runs on a build without the newest one.
func _statics() -> Object:
	return load(CONTROLLER)


func _save(path: String, edit: Callable = Callable()) -> void:
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	if edit.is_valid():
		var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		edit.call(state)
		var out := FileAccess.open(path, FileAccess.WRITE)
		out.store_string(JSON.stringify(state))
		out.close()


func _open(path: String) -> void:
	await SoloHarness.load_file(_main, path)
	await _runner.simulate_frames(4)


func _spawn_practice(pid: int) -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE % pid))
	army.player_id = pid
	am.armies[pid] = army
	await am.spawn_army(army)


## Every model of `unit` in a block of rows on the side `z_sign`, the units side by side.
func _stand(unit: GameUnit, column: int, z_sign: float) -> void:
	for i in unit.models.size():
		var model: ModelInstance = unit.models[i]
		model.node.global_position = Vector3(-0.66 + column * 0.4 + (i % 5) * 0.045, 0.0, z_sign * (0.42 + (i / 5) * 0.045))


## A guided deployment against the computer, started: the armies on the trays, the side picked.
func _start_the_guide(winner_is_ai: bool, mission := "", custom_zones := false) -> void:
	await _arm_the_table(custom_zones)
	await _pick_the_side(winner_is_ai, mission)


## Both practice armies on the trays, the computer playing the second.
func _arm_the_table(custom_zones := false) -> void:
	_main.table.setup_table(Vector2(6, 4))
	for pid in [1, 2]:
		await _spawn_practice(pid)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	SoloHarness.start(_main, [2], 1)
	SoloHarness.fast(_main)
	if custom_zones:
		_draw_triangles()


func _pick_the_side(winner_is_ai: bool, mission := "") -> void:
	var roll := Facade.new(_main)
	await roll.press_start_deployment()
	if not mission.is_empty():
		SoloController.mission_roles = {"attacker": 2, "defender": 1} if winner_is_ai else {"attacker": 1, "defender": 2}
		roll.arm_mission(mission)
	# a fixed seed: Start Deployment takes it from the clock, and the computer's placement must not meet the fixed spots
	Sides.fsm(_main).merge({"phase": "side", "winner_is_ai": winner_is_ai, "seed": 7}, true)
	await roll.begin_side(winner_is_ai)


## A triangle along each long edge as the player-drawn zones: its bounding rectangle holds ground the zone does not.
func _draw_triangles() -> void:
	var zones: Array = [-1.0, 1.0].map(func(side: float) -> Array[Vector3]:
		return [Vector3(-0.9, 0.0, side * 0.6), Vector3(0.9, 0.0, side * 0.6), Vector3(0.0, 0.0, side * 0.15)] as Array[Vector3])
	_main.terrain_overlay.set_custom_zones(zones[0], zones[1])
	_main.terrain_overlay.set_deployment_zones(2)


func _log_count(words: String) -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(words)).size()