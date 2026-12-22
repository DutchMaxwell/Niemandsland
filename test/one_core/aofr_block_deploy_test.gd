extends GdUnitTestSuite
## The opponent deploys an AoF: Regiments unit as one block (spec RG-13): from PENDING_EPOCH_AOFR_BLOCK_DEPLOY every base
## stands inside its zone and the tray faces straight across the table; below it the tray keeps its yaw and the spot is
## searched for a loose unit. Real: the main scene, SoloController's deployment queue, NmlCore.deploy_place, the tray.
## Constructed: the unit and its zone.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const BLOCK_DEPLOY_EPOCH := 203
const HALF_BASE_M := 0.0125
const REDEPLOY_FACTION := "eternal_wardens"   # its book carries Re-Deployment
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


func _regiment(models: int, unit_name := "Block", base_mm := Vector2i(25, 25)) -> Regiment:
	var gu := ParityTable._make_unit(_main, {"player": 2, "name": unit_name, "models": models, "x_in": 0.0, "z_step_in": 1.0,
		"quality": 5, "defense": 5, "tough": 1, "game_system": "aofr", "faction_folder": "vampiric_undead", "rules": []}, {})
	gu.unit_properties.merge({"regiment_mode": true, "base_size_round": base_mm.x, "base_width_mm": base_mm.x, "base_depth_mm": base_mm.y}, true)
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


## Re-Deployment moves the opponent's block of ten 50 mm bases from the far end of the zone toward the marker beside
## another block: both stand whole in the zone, an inch apart, and keep the facing they stand in. Below the epoch the block
## is re-placed as a loose unit, 0.12" from the other.
func test_a_block_that_re_deploys_keeps_its_inch(timeout := 120000) -> void:
	for epoch: int in [BLOCK_DEPLOY_EPOCH, BLOCK_DEPLOY_EPOCH - 1]:
		AiActRecorder.rules_epoch = epoch
		var solo: SoloController = SoloHarness.start(_main, [2], 1)
		var mover := _regiment(10, "Mover %d" % epoch, Vector2i(50, 50))
		var other := _regiment(5, "Other %d" % epoch, Vector2i(40, 40))
		mover.game_unit.unit_properties.merge({"faction_folder": REDEPLOY_FACTION, "special_rules": ["Re-Deployment"]}, true)
		for reg: Regiment in [mover, other]:
			reg.tray.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(-0.7 if reg == mover else 0.45, reg.tray.global_position.y, 0.4572))
			solo._deploy_zone_of[reg.game_unit] = FAR_ZONE
		solo._deploy_objectives = [Vector2(0.60, 0.40)]
		solo._redeploy_done = false
		var out: Array = solo.redeployment_pass(2)
		assert_bool(out.any(func(r: Dictionary) -> bool: return r["unit"] == mover.game_unit)).override_failure_message("%d: %s" % [epoch, out]).is_true()
		var a := _ground(mover)
		var b := _ground(other)
		var gap_in := Vector2(maxf(maxf(b.position.x - a.end.x, a.position.x - b.end.x), 0.0),
			maxf(maxf(b.position.y - a.end.y, a.position.y - b.end.y), 0.0)).length() / 0.0254
		assert_float(absf(wrapf(mover.tray.global_rotation.y - PI, -PI, PI))).is_less(0.001)
		if epoch == BLOCK_DEPLOY_EPOCH:
			assert_float(gap_in).is_greater_equal(1.0)
			assert_bool(FAR_ZONE.grow(0.0001).encloses(a)).override_failure_message("%s" % a).is_true()
		else:
			assert_float(gap_in).is_equal_approx(0.12, 0.01)
		for reg: Regiment in [mover, other]:
			_main.opr_army_manager.regiments.erase(reg.game_unit.unit_id)
			_main.opr_army_manager.game_units.erase(reg.game_unit.unit_id)


## The ground (world x, z) a block's bases cover; its tray faces straight across.
func _ground(reg: Regiment) -> Rect2:
	var p: Dictionary = reg.game_unit.unit_properties
	var base := Vector2(float(p["base_width_mm"]), float(p["base_depth_mm"])) * 0.001
	var out := Rect2()
	for m: ModelInstance in reg.game_unit.get_alive_models():
		var r := Rect2(Vector2(m.node.global_position.x, m.node.global_position.z) - base * 0.5, base)
		out = r if out.size == Vector2.ZERO else out.merge(r)
	return out
