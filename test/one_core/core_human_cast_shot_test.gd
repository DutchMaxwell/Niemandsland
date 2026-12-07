extends GdUnitTestSuite
## Control of the old "shot after a cast" pair: a human unit that resolved NO spell this activation has its volley
## taken by the core. The pair itself (`cast_this_activation` refusals for the single shot and a split) went with the
## deleted table cast and its `refuses_after_cast` (one-core-cast D4/D5); the cast's own door is
## `core_human_cast_door_test`.
## Real: the main scene, NmlCore, the human session ("Activate"), the human shot door.
## Constructed: plain gf units and their positions.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	CoreActivation._env = 1
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A plain gf unit of 5 models at `x_in`.
func _unit(pid: int, uname: String, x_in: float) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": uname, "models": 5, "x_in": x_in}, true), RIFLE)
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta("network_id", 700 + pid * 100 + i)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	return u


func _free(units: Array) -> void:
	for u in units:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()


## The unit's Start with Advance declared on the selector.
func _started(att: GameUnit) -> void:
	CoreActivation.last_target = null
	assert_bool(CoreActivation.open_session(_main, att)).override_failure_message("no session").is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)


## Control: the same door takes the same volley when this activation resolved no spell.
@warning_ignore('unused_parameter')
func test_a_shot_without_a_cast_is_taken(timeout := 120000) -> void:
	var att := _unit(1, "Rifles", 0.0)
	var foe := _unit(2, "Raiders", 12.0)
	_started(att)
	var throws := [0]
	var taken: bool = await CoreActivation.human_shoot(_main, att, foe, func(_k: String, _i: int) -> void: throws[0] += 1)
	assert_bool(taken).override_failure_message("a plain volley was left to the table").is_true()
	assert_bool(CoreActivation.last_target == foe).override_failure_message("the core did not resolve the volley").is_true()
	CoreActivation.close_session(_main, att.unit_id)
	_free([att, foe])
