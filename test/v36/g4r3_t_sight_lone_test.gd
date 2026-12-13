extends GdUnitTestSuite
## G4R3 F-T-SIGHT-LONE (PARITY_DIAG_1104 7.2, acts aof_038/25, aof_010/39, gf_012/20, aof_006/34): when
## every HOST model of a joined unit is dead and a hero still stands, the hero is the unit — the sight
## query and the per-weapon volley assignment must measure it by the HERO's own base radius. The table
## read the host's alive models only (radius 0), so a hero inside the base-edge reach was refused
## ("no volley - no target in range or sight") while the core, asked about the hero's real base, fired.
## Driven through the live AI shooting entry (`_run_ai_shooting`) with a real weapon profile. Below
## EPOCH_73_V36 the old host read stands: the epoch-72 control must stay green.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const HERO_BASE_MM := 40   # radius 0.020 m, the lone hero of the recording

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	# both seats AI, so the defender auto-rolls its saves (no dialog)
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## A 9" gun at Quality 2+ with many attacks, so a fired volley reliably reaches its save step.
func _gun() -> OPRApiClient.OPRWeapon:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 9
	w.attacks = 20
	return w


## The AI's shooter (seat 1, the AI side when both seats are AI): one model at the origin holding the 9" gun, built the way the live path reads it.
func _shooter() -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, "Gunners", [Vector3.ZERO])
	u.unit_properties["quality"] = 2
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = [_gun()]
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The opposing chain (seat 2): a host whose models are ALL dead and a living one-model hero (40 mm base, Defense
## 4+) attached to it. The centre gap is 9" + the shooter's radius + half the hero's radius, so the hero
## is in reach only when its own radius is read (a radius-0 read leaves it half a radius outside).
func _chain(shooter: GameUnit, host_alive: bool = false, hero_mm: int = HERO_BASE_MM) -> Dictionary:
	var shooter_r := SoloController.model_base_radius_m(shooter.models[0])
	var hero_r := float(hero_mm) / 2000.0
	var x := 9.0 * INCH + shooter_r + 0.5 * hero_r
	var host := E2EBoot.make_unit(_main, 2, "Host", [Vector3(x, 0.0, 0.0)])
	host.unit_properties["defense"] = 5
	for m in host.models:
		(m as ModelInstance).is_alive = host_alive
	var hero := E2EBoot.make_unit(_main, 2, "Captain", [Vector3(x, 0.0, 0.05)])
	hero.unit_properties["defense"] = 4
	hero.unit_properties["base_size_round"] = hero_mm
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	_main.opr_army_manager.game_units[host.unit_id] = host
	_main.opr_army_manager.game_units[hero.unit_id] = hero
	return {"host": host, "hero": hero}


func _activate(shooter: GameUnit) -> void:
	_main.seed_tray_rng(7)
	await _door_ai({"unit": shooter, "moved": false, "action": AiDecision.Action.HOLD})


# ===== the live volley assignment =====

## The game's own call: the core door takes the AI's volley (the board is captured first), as the lone-hero door suite does.
## The epoch is the live one: the table's epoch-73 gates are the core's from its own epochs on.
func _door_ai(report: Dictionary) -> void:
	AiActRecorder.rules_epoch = _epoch_before
	CoreActivation._env = 1
	var runs := CoreActivation.ai_runs
	_main._solo_core_ai_h = CoreActivation.capture(_main)
	await _main._run_ai_shooting(report)
	assert_int(CoreActivation.ai_runs).override_failure_message("the core did not take the volley (the table shot it)") \
		.is_equal(runs + 1)
	if _main._solo_core_ai_h != 0:
		_main.solo_controller._core_node_ready().release(_main._solo_core_ai_h)
	_main._solo_core_ai_h = 0


func test_the_ai_volley_assignment_reaches_a_lone_hero_by_its_own_base(timeout := 60000) -> void:
	var shooter := _shooter()
	_chain(shooter)
	await _activate(shooter)
	var text := _log_text()
	assert_str(text) \
		.override_failure_message("the lone hero is in reach by its own base, so the weapon gets it as target (log: %s)" % text.strip_edges()) \
		.not_contains("no volley")
	assert_str(text) \
		.override_failure_message("the volley fires at the hero's chain and the Captain saves on 4+ (log: %s)" % text.strip_edges()) \
		.contains("Captain saves on 4+")
	assert_str(text) \
		.override_failure_message("the volley names the book rule it applied (log: %s)" % text.strip_edges()) \
		.contains("Hero: Captain is the unit now")
	await E2EBoot.settle(get_tree())


# ===== the sight query (the count every gate and the assignment share) =====

func test_the_sight_query_counts_the_shooter_when_the_lone_hero_is_in_reach() -> void:
	var shooter := _shooter()
	var chain := _chain(shooter)
	assert_int(_main._solo_sighted_count(shooter, chain["host"], 9)) \
		.override_failure_message("the lone hero's own base (r 0.020 m) puts it in reach of the 9\" gun") \
		.is_equal(1)
	await E2EBoot.settle(get_tree())


func test_the_lone_hero_speaks_for_the_unit_radius_and_height() -> void:
	var shooter := _shooter()
	var chain := _chain(shooter, false, 60)
	assert_float(_main._solo_unit_base_radius_m(chain["host"])) \
		.override_failure_message("a dead host's chain reads the living hero's base radius, not 0") \
		.is_equal_approx(0.030, 0.0001)
	var want_h: float = ClassDB.instantiate("NmlSight").shaped_height_m(0.030, 0.0, 0.0, AiActRecorder.rules_epoch)
	assert_float(_main._solo_unit_los_height_m(chain["host"])) \
		.override_failure_message("the sight cylinder stands as tall as the hero's base table row") \
		.is_equal_approx(want_h, 0.0001)
	await E2EBoot.settle(get_tree())


# ===== controls: nothing else moves =====

func test_a_living_host_keeps_its_own_radius_even_with_a_wider_hero() -> void:
	var shooter := _shooter()
	var chain := _chain(shooter, true, 60)
	assert_float(_main._solo_unit_base_radius_m(chain["host"])) \
		.override_failure_message("a host with living models is read by those models only, as before") \
		.is_equal_approx(SeparationChecker.DEFAULT_BASE_RADIUS_M, 0.0001)
	await E2EBoot.settle(get_tree())


func test_a_volley_at_a_living_host_writes_no_hero_is_the_unit_line(timeout := 60000) -> void:
	var shooter := _shooter()
	_chain(shooter, true)
	await _activate(shooter)
	var text := _log_text()
	assert_str(text) \
		.override_failure_message("the host still holds models, so the volley must really fire (log: %s)" % text.strip_edges()) \
		.contains("Host saves on 5+")
	assert_str(text) \
		.override_failure_message("a living host means no lone hero, so the Hero rule writes no line (log: %s)" % text.strip_edges()) \
		.not_contains("is the unit now")
	await E2EBoot.settle(get_tree())


# ===== sight adapter audit: _solo_unit_los_height_m and SoloController._has_los =====

func _core_unit_shape_height(sight: Object, unit: GameUnit, epoch: int) -> float:
	sight.load_terrain({}, epoch)
	var rows := PackedFloat64Array()
	if unit != null:
		for m in unit.get_alive_models_with_attached():
			rows.append_array(SoloController.sight_row(m))
	return float(sight.unit_shape(rows)[1])


func test_solo_unit_los_height_reads_living_max_joined_hero_oval_and_floor_from_core() -> void:
	var sight: Object = ClassDB.instantiate("NmlSight")
	var epoch: int = AiActRecorder.rules_epoch
	var floor_h: float = _core_unit_shape_height(sight, null, epoch)
	var tall_h: float = float(sight.shaped_height_m(0.030, 0.0, 0.0, epoch))

	# Null and all-dead units fall back to the core's 32 mm floor via NmlSight.unit_shape([]).
	assert_float(SoloHarness.unit_los_height_m(_main, null)).is_equal_approx(floor_h, 0.0001)
	var empty_u := E2EBoot.make_unit(_main, 2, "DeadSquad", [Vector3.ZERO])
	(empty_u.models[0] as ModelInstance).is_alive = false
	assert_float(SoloHarness.unit_los_height_m(_main, empty_u)).is_equal_approx(_core_unit_shape_height(sight, empty_u, epoch), 0.0001)

	# Living max across mixed models: pinned directly against NmlSight.unit_shape(rows)[1].
	var mixed := E2EBoot.make_unit(_main, 2, "Mixed", [Vector3.ZERO, Vector3(0.05, 0.0, 0.0)])
	mixed.unit_properties["base_size_round"] = 32
	(mixed.models[1] as ModelInstance).properties["tough"] = 6
	var mixed_h: float = _core_unit_shape_height(sight, mixed, epoch)
	assert_float(mixed_h).is_greater(floor_h)
	assert_float(SoloHarness.unit_los_height_m(_main, mixed)).is_equal_approx(mixed_h, 0.0001)
	(mixed.models[1] as ModelInstance).is_alive = false
	assert_float(SoloHarness.unit_los_height_m(_main, mixed)).is_equal_approx(_core_unit_shape_height(sight, mixed, epoch), 0.0001)

	# Living host + taller joined hero: hero raises combined height while alive, not once dead.
	var shooter := _shooter()
	var chain := _chain(shooter, true, 60)
	var host: GameUnit = chain["host"]
	var hero: GameUnit = chain["hero"]
	assert_float(_core_unit_shape_height(sight, host, epoch)).is_equal_approx(tall_h, 0.0001)
	assert_float(SoloHarness.unit_los_height_m(_main, host)).is_equal_approx(_core_unit_shape_height(sight, host, epoch), 0.0001)
	(hero.models[0] as ModelInstance).is_alive = false
	assert_float(SoloHarness.unit_los_height_m(_main, host)).is_equal_approx(_core_unit_shape_height(sight, host, epoch), 0.0001)

	# Standalone unattached lone hero and oval-base unit read NmlSight.unit_shape directly.
	var lone := E2EBoot.make_unit(_main, 2, "LoneHero", [Vector3(0.2, 0.0, 0.0)])
	lone.unit_properties["base_size_round"] = 60
	assert_float(SoloHarness.unit_los_height_m(_main, lone)).is_equal_approx(_core_unit_shape_height(sight, lone, epoch), 0.0001)
	var oval := E2EBoot.make_unit(_main, 2, "Chariot", [Vector3(0.4, 0.0, 0.0)])
	oval.unit_properties["base_is_oval"] = true
	oval.unit_properties["base_width_mm"] = 105
	oval.unit_properties["base_depth_mm"] = 70
	var oval_h: float = _core_unit_shape_height(sight, oval, epoch)
	assert_float(SoloHarness.unit_los_height_m(_main, oval)).is_equal_approx(oval_h, 0.0001)
	# Epoch gate on NmlSight.unit_shape: below EPOCH_73_V36 an oval reads circumscribing radius (105 mm),
	# from EPOCH_73_V36 it reads the mean axis (87.5 mm).
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	var oval_h_72: float = _core_unit_shape_height(sight, oval, AiActRecorder.rules_epoch)
	assert_float(oval_h_72).is_greater(oval_h)
	assert_float(SoloHarness.unit_los_height_m(_main, oval)).is_equal_approx(oval_h_72, 0.0001)
	AiActRecorder.rules_epoch = epoch
	assert_float(SoloHarness.unit_los_height_m(_main, oval)).is_equal_approx(oval_h, 0.0001)
	await E2EBoot.settle(get_tree())


func test_solo_controller_has_los_is_pure_callback_dispatch() -> void:
	var sc: SoloController = auto_free(SoloController.new())
	var a := E2EBoot.make_unit(_main, 1, "UnitA", [Vector3(0.0, 0.0, 0.0)])
	var b := E2EBoot.make_unit(_main, 2, "UnitB", [Vector3(0.5, 0.0, 0.25)])

	# Missing checkers: defaults to clear sight (true).
	sc.unit_los_checker = Callable()
	sc.los_checker = Callable()
	assert_bool(sc._has_los(a, b)).is_true()

	# Coarse los_checker fallback when unit_los_checker is unwired.
	var coarse_args: Array = []
	var coarse_out := [false]
	sc.los_checker = func(p_from: Vector3, p_to: Vector3) -> bool:
		coarse_args.append([p_from, p_to])
		return bool(coarse_out[0])
	assert_bool(sc._has_los(a, b)).is_false()
	assert_int(coarse_args.size()).is_equal(1)
	if not coarse_args.is_empty():
		assert_vector(coarse_args[0][0] as Vector3).is_equal_approx(sc.unit_centre(a), Vector3(0.0001, 0.0001, 0.0001))
		assert_vector(coarse_args[0][1] as Vector3).is_equal_approx(sc.unit_centre(b), Vector3(0.0001, 0.0001, 0.0001))
	coarse_out[0] = true
	assert_bool(sc._has_los(a, b)).is_true()
	assert_int(coarse_args.size()).is_equal(2)

	# Contradictory callbacks (both directions): unit_los_checker wins and los_checker is never invoked.
	var unit_args: Array = []
	var unit_out := [false]
	sc.unit_los_checker = func(u_from: GameUnit, u_to: GameUnit) -> bool:
		unit_args.append([u_from, u_to])
		return bool(unit_out[0])
	coarse_out[0] = true
	assert_bool(sc._has_los(a, b)).is_false()
	assert_int(unit_args.size()).is_equal(1)
	if not unit_args.is_empty():
		assert_object(unit_args[0][0]).is_same(a)
		assert_object(unit_args[0][1]).is_same(b)
	assert_int(coarse_args.size()).override_failure_message("los_checker must not run when unit_los_checker is valid").is_equal(2)

	unit_out[0] = true
	coarse_out[0] = false
	assert_bool(sc._has_los(a, b)).is_true()
	assert_int(unit_args.size()).is_equal(2)
	assert_int(coarse_args.size()).override_failure_message("los_checker must not run when unit_los_checker is valid").is_equal(2)
	await E2EBoot.settle(get_tree())
