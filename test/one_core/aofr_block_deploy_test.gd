extends GdUnitTestSuite
## The opponent deploys an AoF: Regiments unit as one block (spec RG-13): from PENDING_EPOCH_AOFR_BLOCK_DEPLOY every base
## stands inside its zone and the tray faces straight across the table; below it the tray keeps its yaw and the spot is
## searched for a loose unit. Real: the main scene, SoloController's deployment queue, NmlCore.deploy_place, the tray.
## Constructed: the unit and its zone.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const BLOCK_DEPLOY_EPOCH := 203
const HALF_BASE_M := 0.0125
## The far side's 12" zone, its centre toward +z: facing across is PI.
const FAR_ZONE := Rect2(Vector2(-0.9144, 0.3048), Vector2(1.8288, 0.3048))

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _regiment(models: int) -> Regiment:
	var gu := ParityTable._make_unit(_main, {"player": 2, "name": "Block", "models": models, "x_in": 0.0, "z_step_in": 1.0,
		"quality": 5, "defense": 5, "tough": 1, "game_system": "aofr", "faction_folder": "vampiric_undead", "rules": []}, {})
	gu.unit_properties.merge({"regiment_mode": true, "base_size_round": 25, "base_width_mm": 25, "base_depth_mm": 25}, true)
	return _main.opr_army_manager.form_regiment(gu)


## The AI deploys one block of `models` at `epoch`, pulled to the zone's inner corner. Returns its tray.
func _deploy(models: int, epoch: int) -> RegimentTray:
	AiActRecorder.rules_epoch = epoch
	var solo: SoloController = SoloHarness.start(_main, [2], 1)
	var reg := _regiment(models)
	solo.deploy_begin(FAR_ZONE, [Vector2(0.9, 0.0)], Callable(), Callable(), 7)
	assert_object(solo.deploy_next_one()).is_same(reg.game_unit)
	return reg.tray


## How far (metres) the farthest corner of a member's square base stands outside the zone.
func _overhang(tray: RegimentTray, unit: GameUnit) -> float:
	var out := 0.0
	for m: ModelInstance in unit.get_alive_models():
		for corner in [Vector3(1, 0, 1), Vector3(1, 0, -1), Vector3(-1, 0, 1), Vector3(-1, 0, -1)]:
			var p: Vector3 = m.node.global_position + tray.global_basis * (corner * HALF_BASE_M)
			out = maxf(out, maxf(maxf(FAR_ZONE.position.x - p.x, p.x - FAR_ZONE.end.x), maxf(FAR_ZONE.position.y - p.z, p.z - FAR_ZONE.end.y)))
	return out


func test_a_block_of_twenty_stands_whole_in_its_zone_and_faces_across(timeout := 120000) -> void:
	var tray := _deploy(20, BLOCK_DEPLOY_EPOCH)
	var unit: GameUnit = (tray.get_meta("regiment") as Regiment).game_unit
	assert_float(absf(wrapf(tray.global_rotation.y - PI, -PI, PI))).override_failure_message("yaw %f" % tray.global_rotation.y).is_less(0.001)
	assert_float(_overhang(tray, unit)).is_less(0.0005)
	assert_vector(tray.facing_dir()).is_equal_approx(Vector3(0, 0, -1), Vector3.ONE * 0.001)


func test_below_the_epoch_the_tray_keeps_its_yaw(timeout := 120000) -> void:
	var tray := _deploy(20, BLOCK_DEPLOY_EPOCH - 1)
	assert_float(absf(wrapf(tray.global_rotation.y, -PI, PI))).is_less(0.001)
