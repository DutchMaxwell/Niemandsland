extends GdUnitTestSuite
## The LOS seam at the door (`EPOCH_119_RULE_SIGHT`): a rule gate that names line of sight asks the core's per-model sight on
## the live board. Before, the core read only a `los_pairs` matrix that no door capture sends, so the gate was open in the
## game: a vs-target Mark landed through a wall. (Surprise Attack's case, U-2, is in `core_surprise_door_test.gd`.)
## Real: the main scene, NmlCore, the door (`CoreActivation.capture` + `drive`), the board's sight volumes. Constructed: gf
## units in columns, a container wall placed as a free terrain piece (`sandbox_shapes_provider`, read by the overlay and the
## core's board alike).
## RED on main: behind the wall the Mark lands.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const INCH := 0.0254
const SIDE := {"quality": 3, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "rules": []}
const MORTAR := {"name": "Mortar", "range_in": 30, "attacks": 1, "count": 3, "rules": ["Indirect"]}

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
	CoreActivation._env = 1


func after_test() -> void:
	_wall_off()
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A container wall (a free terrain piece) centred at `c_in`, half extents `he_in`, in inches on the table's x / z.
func _wall(c_in: Vector2, he_in: Vector2) -> void:
	var o = _main.terrain_overlay
	var box := {"type": int(o.TerrainType.CONTAINER), "c": c_in * INCH, "he": he_in * INCH, "yaw": 0.0}
	o.sandbox_shapes_provider = func() -> Array: return [box]
	o._los_volumes_dirty = true


func _wall_off() -> void:
	if _main == null or _main.terrain_overlay == null:
		return
	_main.terrain_overlay.sandbox_shapes_provider = Callable()
	_main.terrain_overlay._los_volumes_dirty = true


func _unit(player: int, unit_name: String, x_in: float, models: int, rules: Array, faction: String, weapon: Dictionary) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": unit_name, "models": models, "x_in": x_in,
		"faction_folder": faction, "rules": rules}, true), weapon)


## (i) A player's Indirect volley at a foe 12" away, the shooter carrying the Furious Mark ("pick one enemy unit within 18" in
## line of sight"). Behind a wall the volley is still legal (Indirect), but the Mark has no target in sight.
func _mark_lands(wall: bool, seed_n: int) -> bool:
	if wall:
		_wall(Vector2(6.0, 1.2), Vector2(0.5, 5.0))
	var att := _unit(1, "Spotters", 0.0, 3, ["Furious Mark"], "rebel_guerrillas", MORTAR)
	var foe := _unit(2, "Foe", 12.0, 3, [], "rebel_guerrillas", {})
	_main.seed_tray_rng(seed_n)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, false)
	var landed := int(att.unit_properties.get("vs_mark_round", -1)) == int(_main.opr_army_manager.current_round)
	assert_str(str(r.get("step", ""))).override_failure_message("seed %d wall %s: %s" % [seed_n, wall, r]).is_equal("done")
	Harness._free_units(_main, [att, foe])
	CoreActivation.reset_all(_main)
	_wall_off()
	await _main.get_tree().process_frame
	return landed


@warning_ignore('unused_parameter')
func test_a_players_indirect_volley_marks_no_foe_it_cannot_see(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	for s in 3:
		assert_bool(await _mark_lands(false, s)).override_failure_message("seed %d: in the open the Mark lands" % s).is_true()
		assert_bool(await _mark_lands(true, s)).override_failure_message("seed %d: behind the wall the Mark lands" % s).is_false()
