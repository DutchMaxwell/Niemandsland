extends GdUnitTestSuite
## The once-per-round stamps of a step the rules core takes itself (Hit & Run, the end-of-activation Dash) land on the table
## without a reported split, whatever moved the models. The core lands such a step DURING the activation (`land_step`, `moved_to`),
## so at the end no model is left to move; the stamps were written only behind that move, and every AI Dash and every step out of a
## melee read as a core/table split ("dash_round differs (table -1, core 1)"), although the core is the only writer on this path.
## And a glide of 0.1" or less is no move (`effective_kind`, `DROP_FLOOR_IN`, the floor of a player's own drag too), so it stamps none.
## Real: the main scene, NmlCore, the AI's one core call, its charge call and its glide. Constructed: units (ParityTable), both seats AI.

const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": []}
const EPOCH := 199   # Dash moved to the end of the activation at 198

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _lines: Array = []


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main)
	AiActRecorder.rules_epoch = EPOCH
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


func _said(start: String) -> bool:
	return _lines.any(func(l: String) -> bool: return l.begins_with(start))


func _unit(player: int, unit_name: String, x_in: float, faction: String, rules: Array, weapon: Dictionary, models := 1) -> GameUnit:
	return ParityTable._make_unit(_main, {"player": player, "name": unit_name, "models": models, "x_in": x_in, "z_step_in": 1.3,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gff", "faction_folder": faction, "rules": rules}, weapon)


func _stamp(gu: GameUnit, key: String) -> int:
	return int(gu.unit_properties.get(key, -1))


## A held unit shoots and then Dashes: the Dash and the move it makes are stamped, and nothing reads as a split.
func test_a_dash_lands_its_stamp_and_its_move() -> void:
	var dasher := _unit(2, "Custodian", 0.0, "custodian_brothers", ["Dash"], RIFLE)
	var foe := _unit(1, "Target", 12.0, "battle_brothers", [], RIFLE)
	var start: Vector3 = (dasher.models[0] as ModelInstance).node.global_position
	_main.seed_tray_rng(3)
	var splits := CoreActivation.stamp_splits
	await SoloHarness.ai_shoot_through_core(_main, {"unit": dasher, "target": foe, "moved": false,
		"action": AiDecision.Action.HOLD, "can_shoot": true})
	assert_bool(_said("Dash: Custodian rolled")).override_failure_message("the core dashed: %s" % str(_lines)).is_true()
	assert_float((dasher.models[0] as ModelInstance).node.global_position.distance_to(start) / INCH).is_greater(1.0)
	assert_int(_stamp(dasher, "dash_round")).is_equal(2)
	assert_int(_stamp(dasher, "moved_round")).is_equal(2)
	assert_int(CoreActivation.stamp_splits - splits).override_failure_message("the core is the Dash's only writer").is_equal(0)


## A table without a solo game (hot-seat, an online room, a sandbox) has no solo controller: the row lands all the same.
func test_a_table_without_a_solo_game_lands_the_stamps_too() -> void:
	var mover := _unit(1, "Mover", 0.0, "custodian_brothers", ["Dash"], RIFLE)
	var controller: SoloController = _main.solo_controller
	_main.solo_controller = null
	var splits := CoreActivation.stamp_splits
	for key in ["dash_round", "hit_and_run_round"]:
		mover.unit_properties.erase("moved_round")
		CoreActivation.land_delta(_main, [{"unit": mover.unit_id, "unknown": false, "shaken": false, "alive": 1,
			"stamps": {key: 2, "moved_round": 2}}], [], {})
		assert_int(_stamp(mover, key)).is_equal(2)
		assert_int(_stamp(mover, "moved_round")).override_failure_message(key).is_equal(2)
	_main.solo_controller = controller
	assert_int(CoreActivation.stamp_splits - splits).is_equal(0)


## A step out of the melee that finds no room is still the round's one step: the core stamps it although no model moved.
## The charged unit stands in a ring of its own side, so its Hit & Run step ends where it began.
func test_a_step_out_of_the_melee_without_room_lands_its_stamp() -> void:
	var charger := _unit(2, "Charger", 0.0, "wormhole_daemons_of_lust", [], BLADE)
	var charged := _unit(1, "Charged", 5.0, "wormhole_daemons_of_lust", ["Hit & Run Fighter"], BLADE)
	for u in [charger, charged]:   # nobody dies, so both sides stand after the melee
		((u as GameUnit).models[0] as ModelInstance).wounds_max = 9
		((u as GameUnit).models[0] as ModelInstance).wounds_current = 9
	var at: Vector3 = (charged.models[0] as ModelInstance).node.global_position
	for i in 5:
		var way := (i - 2) * PI / 4.0   # every way but the charger's, which stays open for the charge
		var wall := _unit(1, "Wall_%d" % i, 5.0, "wormhole_daemons_of_lust", [], BLADE)
		(wall.models[0] as ModelInstance).node.global_position = at + Vector3(cos(way), 0.0, sin(way)) * 1.35 * INCH
	_main.seed_tray_rng(3)
	var splits := CoreActivation.stamp_splits
	assert_bool(await SoloHarness.ai_charge(_main, charger, {"target": charged, "moved": true})).is_true()
	assert_bool(_said("Hit & Run Fighter: Charged steps up to")).override_failure_message(str(_lines)).is_true()
	assert_float((charged.models[0] as ModelInstance).node.global_position.distance_to(at) / INCH) \
		.override_failure_message("the setup: no room to step").is_less(0.05)
	assert_int(_stamp(charged, "hit_and_run_round")).is_equal(2)
	assert_int(CoreActivation.stamp_splits - splits).override_failure_message("the core is the step's only writer").is_equal(0)


## The round's last activation: the core, for its own look ahead, hands the next Second Wind out by itself and clears that
## carrier's Fatigue (`finish_activation`). On the table the round's loop hands it out (`spend_second_wind`), maybe to another unit
## or to none, so a carrier that fought stays Fatigued until then.
func test_the_cores_own_second_wind_does_not_clear_a_units_fatigue() -> void:
	var last := _unit(2, "Last", 0.0, "human_inquisition", [], RIFLE)
	var fought := _unit(2, "Fought", -6.0, "human_inquisition", ["Inquisitorial Agent"], RIFLE)
	var foe := _unit(1, "Target", 12.0, "battle_brothers", [], RIFLE)
	for u in [fought, foe]:
		(u as GameUnit).is_activated = true
	fought.is_fatigued = true
	_main.seed_tray_rng(3)
	var runs := CoreActivation.ai_runs
	await SoloHarness.ai_shoot_through_core(_main, {"unit": last, "target": foe, "moved": false,
		"action": AiDecision.Action.HOLD, "can_shoot": true})
	assert_int(CoreActivation.ai_runs - runs).is_equal(1)
	assert_bool(fought.is_fatigued).override_failure_message("nobody gave this unit its second activation").is_true()


## The table's own hand-out clears it.
func test_the_tables_second_wind_clears_the_fatigue() -> void:
	var fought := _unit(2, "Fought", -6.0, "human_inquisition", ["Inquisitorial Agent"], RIFLE)
	_unit(1, "Target", 12.0, "battle_brothers", [], RIFLE)
	fought.is_activated = true
	fought.is_fatigued = true
	assert_str(_main.solo_controller.spend_second_wind(fought)).is_equal("Inquisitorial Agent")
	assert_bool(fought.is_fatigued).is_false()


## The glide of an Advance of `inches`: does it stamp the round? (`_solo_animate_move` asks per published path.)
func _glide_moves(inches: float) -> bool:
	var mover := _unit(2, "Mover", 0.0, "battle_brothers", [], RIFLE)
	mover.unit_properties["moved_round"] = 1
	var m: ModelInstance = mover.models[0]
	var from: Vector3 = m.node.global_position
	var to := from + Vector3(0.0, 0.0, inches * INCH)
	await SoloHarness.glide(_main, [{"model": m, "path": [from, to], "end": to, "radius_m": 0.016}])
	return _stamp(mover, "moved_round") == 2


## The rules core reads an Advance or Rush that ends within 0.1" of its start as standing still; so does the glide's stamp.
func test_a_shuffle_within_the_cores_floor_is_no_move() -> void:
	assert_bool(await _glide_moves(0.057)).override_failure_message("0.057\": the core's reading is a Hold").is_false()
	assert_bool(await _glide_moves(0.2)).is_true()
	assert_bool(await _glide_moves(3.0)).is_true()


## A Rush that the core reads as Hold still allows shooting. Ask it with both placements, then glide the moving model.
func test_joined_glide_matches_the_core(epoch: int, host_in: float, hero_in: float, moves: bool,
		test_parameters := [[198, 0.057, 0.0, true], [199, 0.057, 0.0, false], [199, 0.0, 0.2, true]]) -> void:
	AiActRecorder.rules_epoch = epoch
	var mover := _unit(2, "Mover", 0.0, "battle_brothers", [], RIFLE)
	var lord := _unit(2, "Lord", -1.5, "battle_brothers", ["Hero"], BLADE)
	mover.unit_properties["game_system"] = "gf"
	lord.unit_properties["game_system"] = "gf"
	lord.unit_properties["attached_to"] = mover
	mover.unit_properties["attached_heroes"] = [lord]
	var host: ModelInstance = mover.models[0]
	var hero: ModelInstance = lord.models[0]
	var ends := [host.node.global_position + Vector3.BACK * host_in * INCH, hero.node.global_position + Vector3.BACK * hero_in * INCH]
	var h := CoreActivation.capture(_main)
	var core: Object = _main.solo_controller._core_node_ready()
	var verdict: Dictionary = core.rush_shot_refusal(h, mover.unit_id, AiDecision.Action.RUSH, [{"t": "placed", "positions": ends}])
	core.release(h)
	assert_bool(verdict.get("ok", false)).override_failure_message(str(verdict)).is_true()
	assert_str(verdict.reason).is_equal("Mover rushed this activation - it cannot shoot." if moves else "")
	var m := host if hero_in == 0.0 else hero
	var to: Vector3 = ends[0 if hero_in == 0.0 else 1]
	await SoloHarness.glide(_main, [{"model": m, "path": [m.node.global_position, to], "end": to, "radius_m": 0.016}])
	assert_bool(_stamp(m.unit, "moved_round") == 2).is_equal(not str(verdict.reason).is_empty())


## A unit takes a wound, places itself at the end of its activation (Ethereal, Dash), and one more roll follows: that
## answer repeats the wound's landing, whose place the model has left. The wound has landed, so the repeat is silent and
## lands nothing twice. RED when the place is looked up first: "no model of ... at ...". A landing that finds no model and
## has not landed is still reported.
func test_a_repeated_landing_is_silent_after_its_model_placed_itself() -> void:
	var unit := _unit(1, "Placed", 12.0, "custodian_brothers", [], RIFLE)
	(unit.models[0] as ModelInstance).wounds_max = 3
	(unit.models[0] as ModelInstance).wounds_current = 3
	var start := CoreActivation._start_models(_main)
	var m: ModelInstance = unit.models[0]
	var at := m.node.global_position
	var to := at + Vector3(0.1, 0.0, 0.0)
	var list: Array = [{"unit": unit.unit_id, "models": [{"at": at, "slot": 0, "wounds_left": 2, "dead": false}]},
		{"unit": unit.unit_id, "models": [], "moved_to": [to]}]
	var done := {}
	await CoreActivation.land_step(_main, unit, list, start, done)
	assert_int(m.wounds_current).override_failure_message("the wound did not land").is_equal(2)
	assert_float(Vector2(m.node.global_position.x - to.x, m.node.global_position.z - to.z).length()) \
		.override_failure_message("the unit did not place itself").is_less(0.001)
	m.wounds_current = 3   # a landing landed again would show
	await assert_error(func() -> void: await CoreActivation.land_step(_main, unit, list, start, done)).is_success()
	assert_int(m.wounds_current).override_failure_message("the repeat landed again").is_equal(3)
	await assert_error(func() -> void: await CoreActivation.land_step(_main, unit, list, start, {})) \
		.is_push_error("CoreActivation.land_step: no model of %s at %s" % [unit.unit_id, at])
