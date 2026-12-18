extends GdUnitTestSuite
## E2E - discoverability of Charge and Rush (acceptance run 0.3.16). A human drag that runs dry at the Advance distance gave
## no clue that a charge is a separate move: the player had to find Charge under Movement in the dice roller alone. Now the
## table says it once per drag when an enemy is within the unit's charge band, and the Controls sheet lists how Shoot,
## Fight, Cast and the move modes are reached. Display only: the drag allows exactly what it allowed before.
## Real: the main scene, its movement-cap readout handler, its toast and the HUD key list. Constructed: one-model units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const DragCapFacade := preload("res://test/support/drag_cap_facade.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _drag: DragCapFacade
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	_drag = DragCapFacade.new(_main)
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)   # pid 1 the human, pid 2 NACHTMAHR
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_drag = null
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, x_in: float) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [Vector3(x_in * INCH, 0.0, 0.0)])
	u.unit_properties["game_system"] = "gf"
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A drag of `mover` that ran dry at its Advance after `consumed_in` inches, in `mode`; returns the toast text ("" = none).
func _capped_drag(mover: GameUnit, mode: int, consumed_in: float, reason := "") -> String:
	_main.object_manager.select_objects([(mover.models[0] as ModelInstance).node])
	_main.object_manager.set_movement_cap(mode)
	var before: Variant = _drag.plain_toast()
	_drag.movement_capped(consumed_in, 6.0, true, reason)
	var toast: Variant = _drag.plain_toast()
	if toast == null or toast == before or not is_instance_valid(toast):
		return ""
	return str((toast as Label).text)


func test_a_drag_stopped_at_advance_near_an_enemy_says_how_to_charge() -> void:
	var raider := _unit(1, "Raider", 0.0)
	_unit(2, "Brute", 5.0)
	var text := _capped_drag(raider, ObjectManager.MovementCap.ADVANCE, 6.0)
	assert_str(text).contains("Brute")
	assert_str(text).contains("Charge")
	assert_str(text).not_contains("Rush")   # Rush cannot end in melee (GF/AoF Core Rules 3.6.1, Movement p.1)
	assert_str(text).contains("Movement")
	assert_str(text).contains("dice roller")


func test_the_hint_comes_once_per_drag_and_again_on_the_next_drag() -> void:
	var raider := _unit(1, "Raider", 0.0)
	_unit(2, "Brute", 5.0)
	assert_str(_capped_drag(raider, ObjectManager.MovementCap.ADVANCE, 6.0)).is_not_empty()
	assert_str(_capped_drag(raider, ObjectManager.MovementCap.ADVANCE, 6.0)).is_empty()
	_drag.drag_ended()
	assert_str(_capped_drag(raider, ObjectManager.MovementCap.ADVANCE, 6.0)).is_not_empty()


func test_no_hint_without_an_enemy_in_charge_reach() -> void:
	var raider := _unit(1, "Raider", 0.0)
	_unit(2, "Brute", 30.0)
	assert_str(_capped_drag(raider, ObjectManager.MovementCap.ADVANCE, 6.0)).is_empty()


func test_no_hint_when_the_move_already_is_a_charge_or_terrain_stopped_it() -> void:
	var raider := _unit(1, "Raider", 0.0)
	_unit(2, "Brute", 5.0)
	assert_str(_capped_drag(raider, ObjectManager.MovementCap.CHARGE, 6.0)).is_empty()
	_drag.drag_ended()
	assert_str(_capped_drag(raider, ObjectManager.MovementCap.ADVANCE, 6.0, "Difficult terrain")).is_empty()


func test_the_controls_sheet_lists_how_to_shoot_fight_and_charge() -> void:
	var rows: Array = ControlsOverlay.parse((_main.get_node("UI/HUD/InfoLabel") as Label).text)
	var actions: Array = rows.filter(func(r: Dictionary) -> bool: return ControlsOverlay.group_of(r["keys"]) == "Actions")
	var all := ""
	for r: Dictionary in actions:
		all += "%s: %s\n" % [r["keys"], r["text"]]
	for word: String in ["Shoot", "Fight", "Charge", "Rush", "Right Click", "Movement"]:
		assert_str(all).contains(word)
