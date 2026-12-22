extends GdUnitTestSuite
## Pins the human move-through Strafing drop through its real caller: the main scene, a real drag drop's
## `attacked_unit_drag_refused` check, then `_on_units_dropped` -> `CoreActivation.human_strafing`. Covers a supported
## core-open drop (deferred to Fire / End, one strike), a denied crossed target (`table_struck`, table strike at
## the drop, no second strike at End), an absent session (free roll at the drop, no die), bent executed legs
## (not the straight chord) and the exact 0.1" threshold.

const SlicePin := preload("res://test/one_core/slice_pin.gd")
const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const StrafeFacade := preload("res://test/support/strafe_facade.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}
const STRAFE_GUN := {"name": "Strafe Gun", "range_in": 24, "attacks": 2, "count": 5, "rules": ["Crossing Strike"]}
const FREE_ROLL := "free roll: roll it in the dice tray and apply the wounds by hand"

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
	SoloHarness.fast(_main)
	StrafeFacade.pause_autosave(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _wire_models(u: GameUnit, base_id: int) -> void:
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta("network_id", base_id + i)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])


func _cleanup_units(units: Array) -> void:
	for u in units:
		var gu := u as GameUnit
		CoreActivation.close_session(_main, gu.unit_id)
		_main.opr_army_manager.game_units.erase(gu.unit_id)
		for m in gu.models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()


## One model's executed drop: the model ends at `to_in`, its executed path is `points_in` (table inches),
## and the move record has the shape the real caller receives.
func _move(att: GameUnit, to_in: Vector2, points_in: Array, inches: float) -> Array:
	var moves: Array = []
	var start: Vector2 = points_in[0] as Vector2
	var delta := to_in - start
	for m in att.get_alive_models():
		var from: Vector3 = (m as ModelInstance).node.global_position
		var offset := Vector2(from.x, from.z) * (1.0 / INCH) - start
		var end := to_in + offset
		(m as ModelInstance).node.global_position = Vector3(end.x * INCH, from.y, end.y * INCH)
		var path := PackedVector2Array()
		for p in points_in:
			var v := (p as Vector2) + offset
			path.append(Vector2(v.x * INCH, v.y * INCH))
		moves.append({"node": (m as ModelInstance).node, "inches": inches, "path": path,
			"from": from, "to": (m as ModelInstance).node.global_position})
	att.unit_properties["moved_round"] = _main.opr_army_manager.current_round
	return moves


## The real drop flow: the drag check that places the unit in its open session, then `_on_units_dropped`.
func _real_drop(att: GameUnit, moves: Array, dist_in: float) -> void:
	assert_bool(_main.attacked_unit_drag_refused(att, dist_in)).override_failure_message(
		"the drop was refused").is_false()
	await StrafeFacade.drop(_main, moves)


func _count(lines: Array, needle: String) -> int:
	return lines.filter(func(l: String) -> bool: return l.contains(needle)).size()


func test_a_supported_core_drop_defers_its_strike_to_end_through_the_real_caller() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Flyer", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 3, "x_in": 3.0}), RIFLE)
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	foe.is_activated = true
	_wire_models(att, 1500)
	assert_bool(await _main.core_activation_start(att)).override_failure_message("no Start").is_true()
	assert_bool(CoreActivation.session_open(att.unit_id)).is_true()
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(7)
	var moves := _move(att, Vector2(6.0, 0.0), [Vector2(0.0, 0.0), Vector2(6.0, 0.0)], 6.0)
	await _real_drop(att, moves, 6.0)
	assert_bool(CoreActivation.table_struck(att)).override_failure_message("a plain target must stay the core's").is_false()
	assert_int(_count(lines, "passes over Target")).override_failure_message(
		"the supported core drop must not strike before Fire/End: %s" % str(lines)).is_equal(0)
	assert_int(_count(lines, FREE_ROLL)).is_equal(0)
	assert_bool(await CoreActivation.end(_main, att)).is_false()
	_main.battle_log.entry_added.disconnect(tap)
	assert_int(_count(lines, "passes over Target")).override_failure_message(
		"the supported core drop must strike exactly once at End: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, FREE_ROLL)).is_equal(0)
	_cleanup_units([att, foe, spare])


func test_a_denied_crossed_target_strikes_once_at_the_drop_and_not_again_at_end() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Jet", "models": 3, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "SpecialFoe", "models": 5, "x_in": 3.0}), {})
	SlicePin.deny(foe)
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	foe.is_activated = true
	_wire_models(att, 1600)
	assert_bool(await _main.core_activation_start(att)).override_failure_message("no Start").is_true()
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(7)
	var moves := _move(att, Vector2(6.0, 0.0), [Vector2(0.0, 0.0), Vector2(6.0, 0.0)], 6.0)
	await _real_drop(att, moves, 6.0)
	assert_bool(CoreActivation.table_struck(att)).override_failure_message(
		"a crossed target outside the core slice must hand the strike to the table").is_true()
	assert_int(_count(lines, "passes over SpecialFoe")).override_failure_message(
		"the denied drop must strike once at the drop: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, FREE_ROLL)).is_equal(1)
	assert_str("\n".join(PackedStringArray(lines))).contains("this move crossed an enemy the rules core cannot take")
	assert_bool(await CoreActivation.end(_main, att)).is_false()
	_main.battle_log.entry_added.disconnect(tap)
	assert_int(_count(lines, "passes over SpecialFoe")).override_failure_message(
		"the denied drop must not strike a second time at End: %s" % str(lines)).is_equal(1)
	_cleanup_units([att, foe, spare])


func test_a_denied_core_drop_routes_bent_executed_legs_to_the_receipt() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Bender", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "SpecialFoe", "models": 1, "x_in": 2.0}), {})
	SlicePin.deny(foe)
	(foe.models[0] as ModelInstance).node.global_position = Vector3(2.0 * INCH, 0.0, 1.5 * INCH)
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	foe.is_activated = true
	_wire_models(att, 1650)
	assert_bool(await _main.core_activation_start(att)).override_failure_message("no Start").is_true()
	assert_bool(CoreActivation.session_open(att.unit_id)).is_true()
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(7)
	# The straight chord (0,0) -> (4,0) misses the enemy at (2,1.5); the executed bent path runs through it.
	var moves := _move(att, Vector2(4.0, 0.0), [Vector2(0.0, 0.0), Vector2(2.0, 1.5), Vector2(4.0, 0.0)], 4.0)
	var node: Node3D = (att.models[0] as ModelInstance).node
	var om: ObjectManager = _main.object_manager
	om._selected_objects = [node]
	om._drag_start_positions[node] = Vector3(0.0, 0.0, 0.0)
	om._drag_anchor_position = Vector3(0.0, 0.0, 0.0)
	om._drag_path_points = PackedVector2Array([Vector2(0.0, 0.0), Vector2(2.0 * INCH, 1.5 * INCH), Vector2(4.0 * INCH, 0.0)])
	await _real_drop(att, moves, 4.0)
	assert_bool(CoreActivation.table_struck(att)).override_failure_message(
		"the bent crossed target must hand the strike to the table").is_true()
	var receipt: Dictionary = CoreActivation.strafe_receipt(att)
	assert_bool(receipt.is_empty()).override_failure_message(
		"the denied branch did not route to the stored receipt").is_false()
	assert_bool(bool(receipt.get("unsupported_target", false))).is_true()
	assert_bool(CoreActivation.can_cancel(att.unit_id)).override_failure_message(
		"the committed strike must close Cancel").is_false()
	assert_int(_count(lines, "passes over SpecialFoe")).override_failure_message(
		"the denied drop must strike once at the drop: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, FREE_ROLL)).is_equal(1)
	assert_str("\n".join(PackedStringArray(lines))).contains("this move crossed an enemy the rules core cannot take")
	assert_bool(await CoreActivation.end(_main, att)).is_false()
	_main.battle_log.entry_added.disconnect(tap)
	assert_int(_count(lines, "passes over SpecialFoe")).override_failure_message(
		"the denied drop must not strike a second time at End: %s" % str(lines)).is_equal(1)
	_cleanup_units([att, foe, spare])


func test_an_absent_session_strikes_at_the_drop_as_a_free_roll_with_no_die() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Ranger", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 3, "x_in": 3.0}), RIFLE)
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	assert_bool(CoreActivation.session_open(att.unit_id)).is_false()
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(7)
	var moves := _move(att, Vector2(6.0, 0.0), [Vector2(0.0, 0.0), Vector2(6.0, 0.0)], 6.0)
	await _real_drop(att, moves, 6.0)
	assert_int(_count(lines, "passes over Target")).override_failure_message(
		"an absent session must strike at the drop: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, FREE_ROLL)).is_equal(1)
	assert_int(_count(lines, "fires Strafe Gun at Target")).override_failure_message(
		"the table rolled the free-roll strike").is_equal(0)
	assert_bool(await CoreActivation.end(_main, att)).is_false()
	_main.battle_log.entry_added.disconnect(tap)
	assert_int(_count(lines, "passes over Target")).is_equal(1)
	_cleanup_units([att, foe, spare])


func test_bent_legs_that_miss_the_enemy_do_not_strike_even_when_the_chord_crosses() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Bender", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 1, "x_in": 5.0}), {})
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	# The straight chord (0,0) -> (10,0) crosses the enemy at (5,0); the executed bent path swings clear.
	var moves := _move(att, Vector2(10.0, 0.0), [Vector2(0.0, 0.0), Vector2(5.0, 5.0), Vector2(10.0, 0.0)], 10.0)
	await _real_drop(att, moves, 10.0)
	_main.battle_log.entry_added.disconnect(tap)
	assert_int(_count(lines, "passes over Target")).override_failure_message(
		"a bent path that misses must not use the straight chord: %s" % str(lines)).is_equal(0)
	assert_int(_count(lines, FREE_ROLL)).is_equal(0)
	_cleanup_units([att, foe, spare])


func test_bent_legs_that_cross_the_enemy_strike_even_when_the_chord_misses() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Bender", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 1, "x_in": 5.0}), {})
	(foe.models[0] as ModelInstance).node.global_position = Vector3(5.0 * INCH, 0.0, 4.0 * INCH)
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	# The straight chord (0,0) -> (10,0) misses the enemy at (5,4); the executed bent path runs through it.
	var moves := _move(att, Vector2(10.0, 0.0), [Vector2(0.0, 0.0), Vector2(5.0, 4.0), Vector2(10.0, 0.0)], 10.0)
	await _real_drop(att, moves, 10.0)
	_main.battle_log.entry_added.disconnect(tap)
	assert_int(_count(lines, "passes over Target")).override_failure_message(
		"a bent path that crosses must strike: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, FREE_ROLL)).is_equal(1)
	_cleanup_units([att, foe, spare])


func test_the_exact_tenth_of_an_inch_threshold_through_the_real_caller() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Shorty", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 1, "x_in": 0.05}), {})
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	var moves := _move(att, Vector2(0.1, 0.0), [Vector2(0.0, 0.0), Vector2(0.1, 0.0)], 0.1)
	await _real_drop(att, moves, 0.1)
	_main.battle_log.entry_added.disconnect(tap)
	assert_int(_count(lines, "passes over Target")).override_failure_message(
		"exactly 0.1 inch must stay closed: %s" % str(lines)).is_equal(0)
	assert_int(_count(lines, FREE_ROLL)).is_equal(0)
	_cleanup_units([att, foe, spare])

	var att2 := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Shorty2", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe2 := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target2", "models": 1, "x_in": 0.05}), {})
	var spare2 := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare2", "models": 1, "x_in": 40.0}), {})
	var lines2: Array = []
	var tap2 := func(e: Dictionary) -> void: lines2.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap2)
	var moves2 := _move(att2, Vector2(0.11, 0.0), [Vector2(0.0, 0.0), Vector2(0.11, 0.0)], 0.11)
	await _real_drop(att2, moves2, 0.11)
	_main.battle_log.entry_added.disconnect(tap2)
	assert_int(_count(lines2, "passes over Target2")).override_failure_message(
		"just over 0.1 inch must strike: %s" % str(lines2)).is_equal(1)
	assert_int(_count(lines2, FREE_ROLL)).is_equal(1)
	_cleanup_units([att2, foe2, spare2])
