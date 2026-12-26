extends GdUnitTestSuite
## A player's move under Charge that makes no charge ends as a Rush (GF / AoF / GFF / AoFS Core Rules v3.6.1): the rules core
## is asked as for every other End, so the walked path's Dangerous terrain test is rolled and the unit's "when this unit
## activates" rules run. A charge whose board is captured anew (a unit Reanimation brought back this round) takes the test too.
## Real: the main scene, the terrain overlay, the card's Activate / End, the movement selector, the real drag, the charge.

const INCH := 0.0254
const TEST := "takes one Dangerous terrain test for the whole unit"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable
var _runner: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A runner of `tough` with an open activation at x = -11 in, a Dangerous cell at -7 in on its way, a friend beside it, an
## enemy at `foe_x`. `rule` is its special rule, known to the army `folder` of the game system `system`.
func _table(seat: String, tough := 3, foe_x := -2.0, system := "gff", folder := "", rule := "") -> void:
	_t = await SkirmishTable.boot(self, seat)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-7.0 * INCH, 0, 0))] = TerrainRules.TerrainType.DANGEROUS
	_foe = _t.unit(system, 2, "Near", 1, 12, foe_x, 0.0)
	_t.unit(system, 2, "Far", 1, 1, 10.0, 30.0)
	_runner = _t.unit(system, 1, "Runner", 1, tough, -11.0, 0.0, BLADE, [] if rule.is_empty() else [rule])
	_t.unit(system, 1, "Friend", 1, 3, -11.0, -5.0)
	if not folder.is_empty():
		_runner.unit_properties["faction_folder"] = folder
	assert_bool(await _t.start(_runner)).is_true()
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_CHARGE)


func _count(needle: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(needle)).size()


func _log() -> String:
	return "\n".join(_t.lines)


## The End went through once, with `tests` Dangerous terrain tests.
func _assert_ended(tests: int) -> void:
	assert_int(_count(TEST)).override_failure_message(_log()).is_equal(tests)
	assert_int(_count("Runner activated")).override_failure_message(_log()).is_equal(1)
	assert_bool(CoreActivation.session_open(_runner.unit_id)).is_false()


func test_an_end_with_the_selector_on_charge_takes_the_test(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat)
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	await _t.end(_runner)
	_assert_ended(1)


func test_an_end_on_clear_ground_rolls_nothing() -> void:
	await _table("H")
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_CHARGE)
	await _t.end(_runner)
	_assert_ended(0)


func test_a_runner_the_test_kills_ends_once() -> void:
	await _table("H", 1)
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	var seed_no := 1
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_no
	while rng.randi_range(1, 6) != 1:
		seed_no += 1
		rng.seed = seed_no
	_t.main.seed_tray_rng(seed_no)
	await _t.end(_runner)
	assert_bool(_runner.is_destroyed()).override_failure_message(_log()).is_true()
	_assert_ended(1)


## No drag, a drag the table refuses (farther than the charge goes), a drag without contact.
func test_the_activation_rules_run(drag_in: float, test_parameters := [[0.0], [25.0], [4.0]]) -> void:
	await _table("H", 3, 20.0, "gff", "wormhole_daemons_of_plague", "Precision Attacks Buff")
	if drag_in > 0.0:
		await _t.walk(_runner, 0.0, drag_in, CoreActivation.CAP_CHARGE)
	await _t.end(_runner)
	_assert_ended(0)
	assert_int(_count("by hand")).override_failure_message(_log()).is_equal(0)
	assert_int(_count("Precision Attacks Buff: Runner")).override_failure_message(_log()).is_greater(0)


## Instinctive with an enemy it could attack: the End is not refused, one line says the attack was declined.
func test_an_instinctive_unit_declines_in_one_line() -> void:
	await _table("H", 3, -2.0, "aofs", "goblins", "Instinctive")
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_CHARGE)
	await _t.end(_runner)
	_assert_ended(0)
	assert_int(_count("Instinctive")).override_failure_message(_log()).is_equal(1)


## Where a move under Charge stops: farther than a Rush goes (Rapid Charge, +4 in on a charge alone), in contact with an enemy,
## within 1 in of it. The core refuses only the first as a Rush, and only while the table enforces the move limit. Refused or
## `taken`: the test is rolled once and the unit is not held open.
func test_an_end_wherever_the_move_stops(walk_in: float, foe_x: float, enforced: bool, taken: bool, test_parameters := [
		[15.0, 20.0, true, false], [15.0, 20.0, false, true], [7.74, -2.0, true, true], [6.9, -2.0, true, true]]) -> void:
	var was := GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = enforced
	await _table("H", 3, foe_x, "aofs", "dark_elves", "Rapid Charge")
	await _t.walk(_runner, walk_in, 0.0, CoreActivation.CAP_CHARGE)
	assert_float((_runner.models[0] as ModelInstance).node.global_position.x / INCH).is_equal_approx(-11.0 + walk_in, 0.1)
	await _t.end(_runner)
	GraphicsSettings.enforce_movement_limit = was
	assert_bool(CoreActivation.resolved_by_core(_t.main, _runner)).override_failure_message(_log()).is_equal(taken)
	_assert_ended(1)


func test_a_charge_of_a_unit_reanimated_this_round_takes_the_test() -> void:
	await _table("H")
	_runner.unit_properties["reanimated_round"] = _t.main.opr_army_manager.current_round
	await _t.walk(_runner, 9.0 - 1.26, 0.0, CoreActivation.CAP_CHARGE)
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0])).is_true()   # a 1 on all three kills it before the charge
	SoloHarness.human_charge(_t.main, _runner, _foe)
	var until := Time.get_ticks_msec() + 20000
	while _count("Runner activated") == 0 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(_count("Runner charges Near")).override_failure_message(_log()).is_equal(1)
	_assert_ended(1)
