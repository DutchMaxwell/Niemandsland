extends GdUnitTestSuite
## The last step of a player's charge, from where he put his models into base contact, is part of the charge
## (GF / AoF Advanced Rulebook v3.6.0 p. 9, Charge Moves): each model pays it from what its own drag left over.
## When no model can pay, the declared target is refused with the inches, nothing moves and the activation stays open.
## Real: the main scene, the card's Activate, the drag with the mouse, the click on the enemy, the rules core.

const EPOCH := 252
const INCH := 0.0254
const BASE_IN := 1.26   # the default round base: centre distance = gap + one base
const START := -10.0
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const REFUSED := "of the Charge is left"

var _t: SkirmishTable
var _unit: GameUnit
var _foe: GameUnit
var _limit: bool = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _limit
	if _t != null:
		_t.teardown()
	_t = null


## A walker (`rules`) and an enemy whose base stands `gap_in` before his, the activation open. The enemy is too tough to rout from one fight:
## without him the round would be over, and a new round opens every activation again.
func _table(seat: String, system: String, gap_in: float, rules := [], epoch := EPOCH, book := "robot_legions") -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	_unit = _t.unit(system, 1, "Walkers", 1, 6, START, 0.0, BLADE, rules)
	_unit.unit_properties["faction_folder"] = book
	_foe = _t.unit(system, 2, "Foe", 1, 12, START + gap_in + BASE_IN, 0.0)


func _start() -> void:
	assert_bool(await _t.start(_unit)).override_failure_message(_said()).is_true()


func _said() -> String:
	return "\n".join(_t.lines) + "\ntoast: " + _t.toast_text()


func _x(u: GameUnit) -> float:
	return ((u.models[0] as ModelInstance).node.global_position.x) / INCH - START


## The charge drag straight ahead, then the click on the enemy; the drag itself has to be allowed.
func _charge(inches: float) -> void:
	var was := _x(_unit)
	await _t.walk(_unit, inches, 0.0, CoreActivation.CAP_CHARGE)
	assert_float(_x(_unit) - was).override_failure_message("the drag: " + _said()).is_equal_approx(inches, 0.05)
	await _t.aim(_unit, _foe, true)


## The click on `target` with the worst dice for him: all `attacks` hit, no save holds, his morale fails. The activation is spent all the same.
## A Hero who steps up alone brings one of his squad's two models within reach, so two strike; where all step up, three.
func _worst_fight(by: GameUnit, target: GameUnit, attacks: int) -> void:
	for s in range(1, 100000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if range(2 * attacks + 1).all(func(k: int) -> bool: return (rng.randi_range(1, 6) >= 4) == (k < attacks)):
			_t.main.seed_tray_rng(s)
			break
	await _t.aim(by, target, true)
	assert_int(_t.count("%s takes %d wound" % [target.get_name(), attacks])).override_failure_message(_said()).is_equal(1)
	assert_bool(by.is_activated).override_failure_message(_said()).is_true()


func _expect(fights: bool, stood: float) -> void:
	var fought: bool = _said().contains("%s charges Foe" % _unit.get_name())
	assert_array([fought, _said().contains(REFUSED)]).override_failure_message(_said()).is_equal([fights, not fights])
	if not fights:
		assert_float(_x(_unit)).override_failure_message("a refused charge moves nobody: " + _said()).is_equal_approx(stood, 0.05)


@warning_ignore("unused_parameter")
func test_the_last_step_is_paid_out_of_the_twelve(seat: String, system: String, walked: float, gap: float, fights: bool,
		test_parameters := [
		["H", "gf", 12.0, 12.8, false], ["H", "gf", 11.0, 11.8, true], ["H", "aof", 12.0, 12.8, false],
		["S", "gf", 12.0, 12.8, false], ["S", "gf", 11.0, 11.8, true], ["O", "gf", 12.0, 12.8, false]]) -> void:
	await _table(seat, system, gap)
	await _start()
	await _charge(walked)
	_expect(fights, walked)


## One epoch below, the last step was free.
func test_one_epoch_below_the_last_step_was_free() -> void:
	await _table("H", "gf", 12.8, [], EPOCH - 1)
	await _start()
	await _charge(12.0)
	_expect(true, 12.0)


## Only Rapid Charge lets the walkers cover more than fifteen inches. Only the landing is near the patient.
func test_a_missed_charge_beyond_rush_mends_once_at_the_landing() -> void:
	GraphicsSettings.enforce_movement_limit = true
	await _table("H", "aof", 16.3, ["Rapid Charge Aura", "Mend"], EPOCH, "saurians")
	var patient: ModelInstance = _t.unit("aof", 1, "Patient", 1, 6, START + 15.5, 3.0).models[0]
	patient.wounds_current = 1
	await _start()
	await _charge(15.5)
	_expect(false, 15.5)
	await _t.end(_unit)
	assert_bool(_unit.is_activated).override_failure_message(_said()).is_true()
	assert_float(_x(_unit)).is_equal_approx(15.5, 0.05)
	assert_int(_t.count("Mend: Walkers heals")).override_failure_message(_said()).is_equal(1)
	assert_int(patient.wounds_current).is_greater(1)
	assert_bool(CoreActivation.resolved_by_core(_t.main, _unit)).is_true()


## Switch limits back on after overspending the rolled inches. Neither a Charge nor a Hold can pay for this move.
func test_end_leaves_an_illegal_charge_open_for_correction() -> void:
	await _table("H", "gf", 22.0, ["Bounding"])
	_unit.unit_properties["bounding_roll"] = {"round": _t.main.opr_army_manager.current_round, "in": 2.0, "rule": "Bounding"}
	await _start()
	GraphicsSettings.enforce_movement_limit = false
	await _t.walk(_unit, 17.0, 0.0, CoreActivation.CAP_CHARGE)
	assert_float(_x(_unit)).override_failure_message(_said()).is_equal_approx(17.0, 0.05)
	GraphicsSettings.enforce_movement_limit = true
	var before := _t.lines.size()
	await _t.end(_unit)
	assert_bool(_unit.is_activated).is_false()
	var reason := 'Walkers: a model moved 17.0" - the Charge allowance is 14.0".'
	assert_bool(_t.lines.slice(before).has(reason)).override_failure_message(_said()).is_true()
	assert_bool(_t.main.get_node("UI").get_children().any(func(n: Node) -> bool:
		return n is Label and n.is_visible_in_tree() and n.text == reason)).is_true()
	assert_bool(CoreActivation.session_open(_unit.unit_id)).override_failure_message(_said()).is_true()
	assert_bool(CoreActivation.resolved_by_core(_t.main, _unit)).is_false()


## After the refusal the player ends the move as the Rush it is.
func test_a_refused_charge_ends_as_a_rush() -> void:
	await _table("H", "gf", 12.8)
	await _start()
	await _charge(12.0)
	_expect(false, 12.0)
	await _t.end(_unit)
	assert_bool(_unit.is_activated).override_failure_message(_said()).is_true()


## After the refusal the player takes the drag back and names an enemy he can reach.
func test_a_refused_charge_may_be_drawn_again() -> void:
	await _table("H", "gf", 12.8)
	var near := _t.unit("gf", 2, "Near", 1, 6, START, 9.0 + BASE_IN)
	await _start()
	await _charge(12.0)
	_expect(false, 12.0)
	_t.main._undo()
	await _t.runner.simulate_frames(30)
	assert_float(_x(_unit)).override_failure_message("taken back: " + _said()).is_equal_approx(0.0, 0.05)
	await _t.walk(_unit, 0.0, 8.5, CoreActivation.CAP_CHARGE)
	await _worst_fight(_unit, near, 1)


## The way counts: ten inches ahead by a way of twelve leave too little for the last step.
func test_a_detour_is_paid_too() -> void:
	await _table("H", "gf", 10.7)
	await _start()
	await _t.walk(_unit, -1.0, 0.0, CoreActivation.CAP_CHARGE)
	await _charge(10.9)
	_expect(false, 9.9)


## Versatile Reach, picked for the charge, pays the last step after twelve inches of drag.
func test_versatile_reach_pays_the_last_step() -> void:
	await _table("H", "gf", 12.8, ["Versatile Reach"], EPOCH, "battle_brothers")
	await _start()
	await _charge(12.0)
	_expect(true, 12.0)


## The inches Bounding rolled at the start of the activation belong to the charge, the last step included: here two.
@warning_ignore("unused_parameter")
func test_the_rolled_inches_pay_the_last_step(walked: float, gap: float, fights: bool,
		test_parameters := [[13.0, 13.8, true], [13.5, 14.3, false]]) -> void:
	await _table("H", "gf", gap, ["Bounding"])
	_unit.unit_properties["bounding_roll"] = {"round": _t.main.opr_army_manager.current_round, "in": 2.0, "rule": "Bounding"}   # rolled already
	await _start()
	await _charge(walked)
	_expect(fights, walked)


## Difficult Terrain on the way holds the whole charge, the last step included, to 6 inches.
@warning_ignore("unused_parameter")
func test_difficult_terrain_holds_the_last_step(walked: float, gap: float, fights: bool,
		test_parameters := [[5.1, 5.9, true], [5.5, 6.3, false]]) -> void:
	await _table("H", "gf", gap)
	var ov: Node3D = _t.main.terrain_overlay
	for k in range(-2, 3):
		ov.grid_cells[ov.world_to_cell(Vector3((START + 3.0) * INCH, 0.0, 3.0 * k * INCH))] = ov.TerrainType.FOREST
	await _start()
	await _charge(walked)
	_expect(fights, walked)


## A joined Hero pays from his own distance: the Fast one steps up alone, his slower unit does not have to.
func test_a_fast_hero_pays_his_own_step() -> void:
	await _table("H", "gf", 13.6, ["Fast"])
	var squad := _t.unit("gf", 1, "Squad", 2, 3, START, 2.0, BLADE.merged({"count": 2}, true))
	EquipmentDistributor.attach_hero_to_unit(_unit, squad)
	assert_bool(await _t.start(squad)).override_failure_message(_said()).is_true()
	await _t.walk(squad, 12.0, 0.0, CoreActivation.CAP_CHARGE, squad.get_alive_models())
	await _t.walk(squad, 12.8, 0.0, CoreActivation.CAP_CHARGE, _unit.get_alive_models())
	assert_float(_x(_unit)).override_failure_message("the Hero's drag: " + _said()).is_equal_approx(12.8, 0.05)
	await _worst_fight(squad, _foe, 2)


## A Fast Hero in front of his slower unit, both drawn as far as they go, the enemy 0.8 inches before the Hero. With the movement limit on
## he steps up alone; with it off the last step is free for everybody, as the way was.
@warning_ignore("unused_parameter")
func test_the_switched_off_limit_frees_the_last_step(limit: bool, alone: float, test_parameters := [[true, 0.8], [false, 0.0]]) -> void:
	await _table("H", "gf", 13.6, ["Fast"])
	GraphicsSettings.enforce_movement_limit = limit
	var squad := await _joined()
	await _t.walk(squad, 12.0, 0.0, CoreActivation.CAP_CHARGE, squad.get_alive_models())
	await _t.walk(squad, 12.8, 0.0, CoreActivation.CAP_CHARGE, _unit.get_alive_models())
	var ahead := _x(_unit) - _x(squad)
	await _worst_fight(squad, _foe, 2 if limit else 3)
	var stepped := _x(_unit) - _x(squad) - ahead
	assert_float(stepped).override_failure_message("%.2f: %s" % [stepped, _said()]).is_equal_approx(alone, 0.05)


## The Hero stays where he is, 0.8 inches before the enemy, and his unit walks twelve inches to stand one inch further: he alone steps up.
func test_a_hero_nobody_moved_pays_the_step_himself() -> void:
	await _table("H", "gf", 0.8)
	var squad := await _joined()
	await _t.walk(squad, -5.4, 0.0, CoreActivation.CAP_CHARGE, squad.get_alive_models())
	await _t.walk(squad, 6.4, 0.0, CoreActivation.CAP_CHARGE, squad.get_alive_models())
	assert_float(_x(squad)).override_failure_message("the unit's drag: " + _said()).is_equal_approx(1.0, 0.05)
	await _worst_fight(squad, _foe, 3)
	assert_float(_x(_unit) - _x(squad)).override_failure_message(_said()).is_equal_approx(-0.2, 0.05)


## Versatile Reach is named once in the battle log, whether the drag or only the last step needs its inches.
@warning_ignore("unused_parameter")
func test_versatile_reach_is_named_once(walked: float, gap: float, test_parameters := [[12.0, 12.8], [12.5, 13.3]]) -> void:
	await _table("H", "gf", gap, ["Versatile Reach"], EPOCH, "battle_brothers")
	await _start()
	await _charge(walked)
	assert_int(_t.lines.filter(func(l: String) -> bool: return "Versatile Reach: Walkers picks +2" in l).size()) \
		.override_failure_message(_said()).is_equal(1)


## `_unit` joins a squad beside him as its Hero, and the squad's activation is open.
func _joined() -> GameUnit:
	var squad := _t.unit("gf", 1, "Squad", 2, 3, START, 2.0, BLADE.merged({"count": 2}, true))
	EquipmentDistributor.attach_hero_to_unit(_unit, squad)
	assert_bool(await _t.start(squad)).override_failure_message(_said()).is_true()
	return squad
