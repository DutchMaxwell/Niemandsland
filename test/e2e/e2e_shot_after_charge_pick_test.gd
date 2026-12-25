extends GdUnitTestSuite
## Charge or Rush on the Movement selector is no action yet (GF / AoF core rules v3.6.1, actions). A unit that did not move in
## this activation shoots as after an Advance of zero inches (only Off declares Hold); one that moved with Charge picked and
## charged nobody has rushed; an Aircraft only advances. Once the unit has shot, the selector shows what it did. A game below epoch 199 keeps the old refusal.
## Real: the main scene, the selector's buttons, the mouse drag, the click on the target, the volley through the core.

const FIXTURE := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"
const INCH := 0.0254
const SAVE := "user://shot_after_charge_pick.nml"
const RUSHED := "Gun rushed this activation - it cannot shoot."
const OLD := "the rules core could not check this target (a charge names its target)"
const UNSEEN := "no model has line of sight (Indirect needs a declared Hold)"
const NO_RUSH := "Aircraft may only Advance."
const OFF := ObjectManager.MovementCap.OFF
const ADVANCE := ObjectManager.MovementCap.ADVANCE
const RUSH := ObjectManager.MovementCap.RUSH
const CHARGE := ObjectManager.MovementCap.CHARGE

var _t: SkirmishTable
var _gun: GameUnit
var _foe: GameUnit
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # the table of a test body is gone here, and its teardown puts nothing back


## Seat "G": this table is the online guest. The gun, three models, at x = -5 in; the enemy, which has had its turn, at x = 7 in.
func _table(seat: String, system: String, weapon := {}, rules: Array = [], models := 3) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	_t.need_epoch(199)
	SoloHarness.no_autosave(_t.main)
	if seat == "G":
		_t.net.is_host = false
	_gun = _t.unit(system, 1, "Gun", models, 3, -5.0, 0.0, weapon, rules)
	_foe = _t.unit(system, 2, "Foe", 1, 18, 7.0, 0.0)
	_foe.is_activated = true
	_t.unit(system, 1, "Spare", 1, 3, -28.0, -18.0)   # still to activate: the round goes on after the gun
	for u: GameUnit in [_gun, _foe]:
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")   # as spawned models are


func _log() -> String:
	return "\n".join(_t.lines)


func _shown() -> int:
	return int(_t.main.object_manager._movement_cap)


func _press(mode: int, selected := true, shown := mode) -> void:
	_t.main.object_manager._deselect_all()
	if selected:
		for m in _gun.get_alive_models():
			_t.main.object_manager._add_to_selection((m as ModelInstance).node)
	(_t.main._movement_cap_buttons[mode] as Button).pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_int(_shown()).is_equal(shown)


## The player presses `mode` before (or after) Activate.
func _starts_under(mode: int, before := true) -> void:
	if before:
		await _press(mode)
	assert_bool(await _t.start(_gun)).override_failure_message(_log()).is_true()
	if not before:
		await _press(mode)
	assert_int(_shown()).is_equal(mode)


## A shot with nothing after it ends the activation by itself; else the player presses End.
func _ends() -> void:
	if not _gun.is_activated:
		await _t.end(_gun)
	await _t.runner.simulate_frames(5)
	assert_bool(_gun.is_activated).override_failure_message(_log() + "\n" + _t.toast_text()).is_true()
	assert_bool(CoreActivation.session_open(_gun.unit_id)).is_false()


## The click on the enemy. The volleys rolled: the log names the weapon with each.
func _shots(weapon := "Rifle") -> int:
	var line := "Gun fires %s at Foe" % weapon
	var before := _t.count(line)
	await _t.aim(_gun, _foe)
	await _t.runner.simulate_frames(20)
	return _t.count(line) - before


@warning_ignore("unused_parameter")
func test_a_unit_that_did_not_move_shoots_whatever_is_picked(seat: String, system: String, mode: int, before: bool, test_parameters := [
		["H", "gf", CHARGE, true], ["H", "gff", CHARGE, false], ["S", "aof", CHARGE, true], ["O", "gf", CHARGE, true], ["G", "gff", CHARGE, false],
		["H", "aofs", CHARGE, true], ["H", "gf", RUSH, true]]) -> void:
	await _table(seat, system)
	await _starts_under(mode, before)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(1)
	assert_str(_log()).not_contains("charge names its target")
	assert_int(_shown()).override_failure_message("the selector after the shot").is_equal(ADVANCE)
	await _ends()


## The drop is refused, for no landing within the allowance is free (as in e2e_settled_drop_test), and the unit is put back: nobody moved.
func test_a_drag_that_was_put_back_is_no_move(mode: int, test_parameters := [[CHARGE], [RUSH]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(199)
	SoloHarness.no_autosave(_t.main)
	var strict: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	_gun = _t.unit("gf", 1, "Gun", 10, 3, -10.0, 0.0)
	for i in 10:
		(_gun.models[i] as ModelInstance).node.global_position.z = (i - 4.5) * 1.8 * INCH
	_t.unit("gf", 1, "Spare", 1, 3, -28.0, -18.0)
	_foe = _t.unit("gf", 2, "Foe", 1, 18, 2.35 - 0.096 / INCH, 8.1)
	_foe.unit_properties["base_size_round"] = 160
	var crowd := _t.unit("gf", 2, "Crowd", 89, 3, 10.0, 0.0)
	for i in 89:
		(crowd.models[i] as ModelInstance).node.global_position = Vector3(8.0 + (i % 9) * 1.6, 0.0, -8.0 + floori(i / 9.0) * 1.6) * INCH
	for m: ModelInstance in _gun.models + _foe.models:
		m.node.add_to_group("miniature")
	await _starts_under(mode)
	await _t.walk(_gun, 11.95, 0.0, mode)
	GraphicsSettings.enforce_movement_limit = strict
	assert_str(_log()).contains("Drop refused.")
	assert_float((_gun.models[0] as ModelInstance).node.global_position.x / INCH).override_failure_message("put back").is_equal_approx(-10.0, 0.01)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(1)
	assert_int(_shown()).is_equal(ADVANCE)


## A unit of an imported list.
func test_an_imported_unit() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(199)
	assert_bool(_t.main.set_table_system("gf", "P1")).is_true()
	await _t.import_list(FIXTURE, 1)
	await _t.runner.simulate_frames(4)
	var all: Array = _t.main.opr_army_manager.game_units.values()
	_gun = all.filter(func(g: GameUnit) -> bool: return g.get_name() == "Prosecution Sisters")[0]
	for g: GameUnit in all:
		var mine: bool = g == _gun or g.get_attached_to() == _gun
		for j in g.models.size():
			(g.models[j] as ModelInstance).node.global_position = Vector3((-5.0 if mine else -30.0) * INCH, 0.0,
				(j * 1.6 - (2.0 if mine and g != _gun else 0.0) + (0.0 if mine else 3.0 * all.find(g))) * INCH)
	_foe = _t.unit("gf", 2, "Foe", 1, 18, 7.0, 0.0)
	await _starts_under(CHARGE)
	await _t.aim(_gun, _foe)
	await _t.runner.simulate_frames(20)
	assert_int(_t.count("%s fires " % _gun.get_name())).override_failure_message(_log()).is_greater(0)
	assert_int(_shown()).is_equal(ADVANCE)


## Only Off declares Hold: an Indirect gun that did not move fires at an enemy it does not see under Off alone. The refusal is the
## sentence an Advance gives.
func test_an_indirect_gun_needs_the_declared_hold(system: String, mode: int, test_parameters := [["gf", CHARGE], ["gff", CHARGE],
		["gf", RUSH], ["gff", RUSH], ["gf", ADVANCE], ["gff", ADVANCE], ["gf", OFF], ["gff", OFF]]) -> void:
	await _table("H", system, {"name": "Mortar", "range_in": 36, "attacks": 6, "count": 1, "rules": ["Indirect"]}, [], 1)
	var overlay: Node3D = _t.main.terrain_overlay
	for z in range(-6, 7):
		overlay.grid_cells[overlay.world_to_cell(Vector3(2.0 * INCH, 0.0, z * INCH))] = overlay.TerrainType.CONTAINER
	await _starts_under(mode)
	assert_int(await _shots("Mortar")).override_failure_message(_log()).is_equal(1 if mode == OFF else 0)
	var said := _log() + "\n" + _t.toast_text()
	assert_bool(said.contains(UNSEEN)).override_failure_message(said).is_equal(mode != OFF)
	assert_str(said).not_contains("charge names its target")


## Moved with Charge picked and nobody charged: a Rush. The unit reads the sentence a Rush gives, and Quick Shot still shoots.
func test_a_unit_that_moved_under_charge_has_rushed(mode: int, rules: Array, fires: int, test_parameters := [
		[CHARGE, [], 0], [RUSH, [], 0], [CHARGE, ["Quick Shot"], 1], [ADVANCE, [], 1]]) -> void:
	await _table("H", "gf", {}, rules)
	_gun.unit_properties["faction_folder"] = "goblin_reclaimers"   # an army whose book has Quick Shot
	await _starts_under(mode)
	await _t.walk(_gun, 0.0, 4.0, mode)
	var stands: Vector3 = (_gun.models[0] as ModelInstance).node.global_position
	assert_float(stands.z / INCH).override_failure_message("the move: " + _log()).is_equal_approx(4.0, 0.1)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(fires)
	assert_float((_gun.models[0] as ModelInstance).node.global_position.distance_to(stands)).override_failure_message("it keeps its spot").is_less(0.003)
	assert_bool(_log().contains(RUSHED) or _t.toast_shows(RUSHED)).override_failure_message(_t.toast_text() + "\n" + _log()).is_equal(fires == 0)
	assert_str(_log()).not_contains("charge names its target")
	if fires == 1:
		assert_int(_shown()).is_equal(RUSH if mode == CHARGE else ADVANCE)


## The refused shot leaves the unit where it stands and free to end.
func test_a_unit_that_rushed_ends_where_it_stands(mode: int, test_parameters := [[CHARGE], [RUSH]]) -> void:
	await _table("H", "gf")
	await _starts_under(mode)
	await _t.walk(_gun, 0.0, 9.0, mode)
	assert_int(await _shots()).is_equal(0)
	await _ends()
	assert_float((_gun.models[0] as ModelInstance).node.global_position.z / INCH).is_equal_approx(9.0, 0.2)


## After its exit from a transport the unit has advanced: it shoots, whatever is picked, and an Indirect gun does not hold.
func test_a_unit_that_left_a_transport(mode: int, test_parameters := [[CHARGE], [RUSH]]) -> void:
	await _table("H", "gf")
	_gun.unit_properties["exit_move_round"] = 1
	await _starts_under(mode)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(1)


func _aircraft() -> void:
	await _table("H", "gf", {"name": "Rifle", "range_in": 36, "attacks": 2, "count": 1, "rules": []}, ["Aircraft"], 1)
	(_gun.models[0] as ModelInstance).node.global_position = Vector3(-20.0 * INCH, 0.0, 6.0 * INCH)


## An Aircraft has one move action. The selector refuses Rush and Charge for it, before its Start and after, with the core's sentence.
func test_the_selector_of_an_aircraft_stays_on_advance(mode: int, before: bool, test_parameters := [
		[CHARGE, true], [RUSH, true], [CHARGE, false], [RUSH, false]]) -> void:
	await _aircraft()
	if before:
		await _press(ADVANCE)
		await _press(mode, true, ADVANCE)
	assert_bool(await _t.start(_gun)).override_failure_message(_log()).is_true()
	if not before:
		await _press(mode, true, ADVANCE)
	assert_bool(_t.toast_shows(NO_RUSH)).override_failure_message(_t.toast_text()).is_true()
	assert_int(_shown()).is_equal(ADVANCE)


## Only for a unit the table acts with: the opponent's Aircraft under the cursor stops nobody's Rush, and in a game by hand the
## selector is a ruler.
func test_the_selector_of_another_aircraft_is_free(by_hand: bool, test_parameters := [[false], [true]]) -> void:
	if by_hand:
		await _aircraft()
		_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	else:
		await _table("S", "gf")
		_foe.unit_properties["special_rules"] = ["Aircraft"]
		_gun = _foe
	await _press(RUSH)
	assert_bool(_t.toast_shows(NO_RUSH)).is_false()


## Rush or Charge pressed while nothing is selected, before the flight or after it: the Aircraft still flies its whole Advance,
## shoots after it, or ends without a shot.
func test_an_aircraft_advances(mode: int, late: bool, shoots: bool, test_parameters := [[CHARGE, false, true], [RUSH, false, true],
		[CHARGE, false, false], [RUSH, false, false], [CHARGE, true, true], [RUSH, true, true],
		[CHARGE, true, false], [RUSH, true, false], [ADVANCE, false, true]]) -> void:
	await _aircraft()
	assert_bool(await _t.start(_gun)).override_failure_message(_log()).is_true()
	if not late:
		await _press(mode, false)
	await _t.walk(_gun, 31.0, 0.0, ADVANCE if late else mode)
	assert_float((_gun.models[0] as ModelInstance).node.global_position.x / INCH).override_failure_message("the flight: " + _log()).is_equal_approx(11.0, 0.6)
	if late:
		await _press(mode, false)
	if shoots:
		assert_int(await _shots()).override_failure_message(_log()).is_equal(1)
	await _ends()
	assert_bool(CoreActivation.resolved_by_core(_t.main, _gun)).override_failure_message("the core took the End:\n" + _log()).is_true()


## Both groups of a split fire, and the step a rule gives after the shot.
func test_a_split_fire() -> void:
	await _table("H", "gf", {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []}, [], 1)
	var cannon := OPRApiClient.OPRWeapon.new()
	cannon.name = "Cannon"
	cannon.range_value = 24
	cannon.attacks = 2
	cannon.count = 1
	(_gun.source_data as OPRApiClient.OPRUnit).weapons.append(cannon)
	var other := _t.unit("gf", 2, "Other", 1, 18, 7.0, 8.0)
	await _starts_under(CHARGE)
	_t.main._solo_target_mode = {"unit": _gun, "melee": false, "split_first": _foe, "split_b_names": ["Cannon"], "split_rest_names": ["Rifle"], "split_visuals": []}
	_t.main._solo_split_declare_second(other)
	await _t.main._solo_split_commit()
	assert_str(_log()).contains("Gun fires Rifle at Foe").contains("Gun fires Cannon at Other").not_contains("charge names its target")
	assert_int(_shown()).is_equal(ADVANCE)


func test_the_step_after_the_shot(mode: int, test_parameters := [[CHARGE], [ADVANCE]]) -> void:
	await _table("H", "gf", {}, ["Hit & Run Shooter"])
	_gun.unit_properties["faction_folder"] = "machine_cults"
	await _starts_under(mode)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(1)
	assert_bool(CoreActivation.last_move_open(_gun)).override_failure_message(_log()).is_true()
	await _t.walk(_gun, 0.0, 2.0, _shown())
	await _ends()


## A second activation of the round (Second Wind): the walk of the first one is no move of this one.
func test_a_second_activation() -> void:
	await _table("H", "gf", {}, ["Inquisitorial Agent"])
	_gun.unit_properties["faction_folder"] = "human_inquisition"
	_t.main.child_entered_tree.connect(func(n: Node) -> void: if n is PromptCard: n.call_deferred("resolve", true))
	await _starts_under(ADVANCE)
	await _t.walk(_gun, 0.0, 3.0, ADVANCE)
	await _ends()
	await _t.runner.simulate_frames(60)
	_t.main.solo_begin_second_wind(_gun)
	await _t.runner.simulate_frames(60)
	assert_bool(_gun.is_activated).override_failure_message("no second activation:\n" + _log()).is_false()
	await _starts_under(CHARGE)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(1)
	assert_int(_shown()).is_equal(ADVANCE)


## A file saved after the shot: the loaded unit does not stand under Charge and can end.
func test_a_game_saved_after_the_shot() -> void:
	await _table("H", "gf")
	await _starts_under(CHARGE)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(1)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # as spawned models stand: only these are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(10)
	_gun = _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Gun")[0]
	assert_int(_shown()).is_equal(ADVANCE)
	assert_bool(_gun.is_activated).override_failure_message(_log()).is_true()


## Cancel after the press and before any die: the unit is free again, and the next start under Charge shoots all the same.
func test_a_cancelled_start() -> void:
	await _table("H", "gf")
	await _starts_under(CHARGE)
	_t.main.core_activation_cancel(_gun)
	await _t.runner.simulate_frames(5)
	assert_bool(_gun.is_activated).is_false()
	await _starts_under(CHARGE)
	assert_int(await _shots()).override_failure_message(_log()).is_equal(1)


func test_a_recorded_game_keeps_the_refusal() -> void:
	await _table("H", "gf")
	AiActRecorder.rules_epoch = 198
	await _starts_under(CHARGE)
	assert_int(await _shots()).is_equal(0)
	assert_str(_log() + _t.toast_text()).contains(OLD)


func test_a_recorded_game_keeps_the_rush_of_an_aircraft_on_the_selector() -> void:
	await _aircraft()
	AiActRecorder.rules_epoch = 198
	assert_bool(await _t.start(_gun)).override_failure_message(_log()).is_true()
	await _press(RUSH)
