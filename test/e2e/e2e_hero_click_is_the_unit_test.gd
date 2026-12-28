extends "res://test/support/real_clicks_suite.gd"
## GF / AoF Core Rules v3.6.1 p. 2, Hero: a joined Hero is part of its unit, so there is one activation for both, whether the
## squad still stands or not. Imported army lists, real clicks on the Hero's card and in the Hero's wheel.

const Lists := preload("res://test/support/takedown_game_table.gd")
const OwnerWire := preload("res://test/support/owner_resend_harness.gd")
const GF := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"
const AOF := "res://test/fixtures/card_list_aof_beastmen_1000.json"
const WOLVES := "res://test/fixtures/wolf_brothers_3000.json"

var _squad: GameUnit
var _hero: GameUnit
var _foe: GameUnit


## Seat `pid`'s units from the list at `path`, built from the file alone (no live book).
func _units_of(path: String, pid: int) -> Array:
	var am: OPRArmyManager = _t.main.opr_army_manager
	var client := OPRApiClient.new()
	var army := client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(path)))
	client.free()
	army.player_id = pid
	am.table_system = RulesRegistry.normalize_system(str(army.game_system_abbrev))
	am.armies[pid] = army
	await am.spawn_army(army)
	am.settle_spawn_drop()
	return am.get_game_units_for_player(pid)


## Both sides import `list`; the seat's squad `squad_name` stands with its Hero 8" from a foe on an open table in round 2.
func _table(label: String, list: String, squad_name: String) -> void:
	await _boot(label)
	var am: OPRArmyManager = _t.main.opr_army_manager
	am.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var mine := await _units_of(list, _local(label))
	var theirs := await _units_of(list, 3 - _local(label))
	am.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await _t.runner.simulate_frames(4)
	var card := _card()
	while card != null:
		await _click_control(card.ok_button)
		await _t.runner.simulate_frames(4)
		card = _card()
	am.current_round = 2
	if _base_seat(label) != "S":
		SoloHarness.turn_to(_t.main, _local(label))
	for u: GameUnit in mine:
		if u.get_name() == squad_name and not u.get_attached_heroes().is_empty():
			_squad = u
	_hero = _squad.get_attached_heroes()[0]
	_foe = Lists.multi_model(theirs, 3)
	E2EBoot.place_unit_at(_squad, Vector3(-6.0 * INCH, 0.0, 0.0))
	E2EBoot.place_unit_at(_hero, Vector3(-6.0 * INCH, 0.0, 2.0 * INCH))
	E2EBoot.place_unit_at(_foe, Vector3(2.0 * INCH, 0.0, 0.0))
	for h: GameUnit in _foe.get_attached_heroes():
		E2EBoot.place_unit_at(h, Vector3(2.0 * INCH, 0.0, 2.0 * INCH))
	for u: GameUnit in mine:
		if u != _squad and not u.is_attached():
			# Keep the spare beyond an Advance and a rifle shot so the reply cannot end the round.
			E2EBoot.place_unit_at(u, Vector3(-34.0 * INCH, 0.0, 20.0 * INCH))
			break
	await _t.runner.simulate_frames(4)


## The squad's own models fell in an earlier round.
func _squad_falls() -> void:
	var fell: Array[ModelInstance] = []
	for m: ModelInstance in _squad.models:
		m.is_alive = false
		m.wounds_current = 0
		fell.append(m)
	SoloHarness.remove_dead(_t.main, _squad, fell, int(_squad.unit_properties["player_id"]))
	await _t.runner.simulate_frames(4)


func _shown(unit: GameUnit) -> Array:
	_t.main.unit_dock.present_unit(unit)
	await get_tree().create_timer(0.35).timeout
	await _t.runner.simulate_frames(4)
	return _t.main.unit_dock.find_children("*", "Button", true, false).filter(
		func(b: Button) -> bool: return b.is_visible_in_tree() and not b.is_queued_for_deletion())


## A click on the button `text` of `unit`'s card.
func _press_unit(unit: GameUnit, text: String) -> void:
	for b: Button in await _shown(unit):
		if b.text == text:
			await _click_control(b)
			await _t.runner.simulate_frames(6)
			return
	assert_bool(false).override_failure_message("%s's card has no '%s'; log:\n%s" % [unit.get_name(), text, "\n".join(_t.lines)]).is_true()


func _texts(unit: GameUnit) -> Array:
	return (await _shown(unit)).map(func(b: Button) -> String: return b.text)


func _said() -> String:
	return "log:\n" + "\n".join(_t.lines)


func _assert_open(open: bool) -> void:
	assert_bool(CoreActivation.session_open(_squad.unit_id)).override_failure_message("the unit's activation; " + _said()).is_equal(open)
	assert_bool(CoreActivation.session_open(_hero.unit_id)).override_failure_message("one of the Hero's own; " + _said()).is_false()


func _assert_spent(spent: bool) -> void:
	assert_array([_squad.is_activated, _hero.is_activated]).override_failure_message(_said()).is_equal([spent, spent])


## The other side's units that have acted: the reply to one ended activation is one.
func _replies() -> int:
	var pid := int(_foe.unit_properties["player_id"])
	return _t.main.opr_army_manager.get_game_units_for_player(pid).filter(
		func(u: GameUnit) -> bool: return u.is_activated and not u.is_attached()).size()


func test_a_hero_alone_attacks_as_its_unit(label: String, list: String, squad_name: String, test_parameters := [
		["H1", GF, "Prosecution Sisters"], ["H1", AOF, "Hapari Harpies"], ["S1", GF, "Prosecution Sisters"], ["OG2", GF, "Prosecution Sisters"]]) -> void:
	await _table(label, list, squad_name)
	await _squad_falls()
	await _press_unit(_hero, "Activate")
	_assert_open(true)
	await _t.walk(_hero, 1.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_bool(await _right_click_model(_hero.models[0].node)).override_failure_message("no wheel; " + _said()).is_true()
	assert_bool(await _pick("solo_shoot")).override_failure_message("no Shoot; " + _said()).is_true()
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("Shoot asks for no target; " + _said()).is_same(_squad)
	if SoloHarness.targeting_unit(_t.main) == null:
		return
	OwnerWire.new(_t.main).set_timeout(1.0)   # online the other player does not answer here: the table rolls the saves itself
	assert_bool(await SoloHarness.click_target(_t.main, _foe)).is_true()
	assert_bool(await _wait_until(func() -> bool: return _squad.unit_properties.get("shot_round") == 2, 8000)).override_failure_message(
		"no shot; " + _said()).is_true()
	# The attack is the activation's last action: it ends by itself, for the unit.
	assert_bool(await _wait_until(func() -> bool: return _squad.is_activated, 8000)).override_failure_message(
		"the shot ends the activation; " + _said()).is_true()
	_assert_open(false)
	_assert_spent(true)
	if label == "S1":
		await _wait_until(func() -> bool: return _replies() > 0, 15000)
		await _t.runner.simulate_frames(30)
		assert_int(_replies()).override_failure_message("the computer replies once; " + _said()).is_equal(1)
	elif label == "H1":
		assert_int(_t.main._hotseat_side_on_turn()).override_failure_message(_said()).is_equal(2)


## The whole round of a Hero whose unit fell, from its own card: one activation, no second one in this round, the round closes
## after the last foe, and in the next round the Hero acts again: the fallen unit's own mark stands in nobody's way.
@warning_ignore("unused_parameter")
func test_a_hero_alone_closes_the_round_and_acts_in_the_next(label: String, test_parameters := [["H1"], ["O1"], ["OG2"]]) -> void:
	await _table(label, GF, "Prosecution Sisters")
	SoloHarness.no_autosave(_t.main)
	await _squad_falls()
	var am: OPRArmyManager = _t.main.opr_army_manager
	for u: GameUnit in am.get_all_game_units():
		if not u.is_attached() and u != _squad and u != _foe:
			u.activate(2)
	await _press_unit(_hero, "Activate")
	_assert_open(true)
	await _press_unit(_hero, "End activation")
	_assert_open(false)
	_assert_spent(true)
	assert_int(am.current_round).override_failure_message("the foe has not acted; " + _said()).is_equal(2)
	SoloHarness.turn_to(_t.main, _local(label))
	assert_array(await _texts(_hero)).not_contains(["Activate"])
	await _t.main.radial_menu_controller.card_start_activation(_hero)
	_assert_open(false)
	SoloHarness.turn_to(_t.main, 3 - _local(label))
	if label == "H1":
		await _press_unit(_foe, "Activate")
		await _press_unit(_foe, "End activation")
	elif label == "O1":
		_guest.sync_unit_activation(_foe.unit_id, true, 2)
	else:   # the host is told of the unit, and it is the host that closes the round
		var facts := _guest.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" and str(f["p"]["m"]) == "sync_unit_activation")
		assert_array(facts.map(func(f: Dictionary) -> Array: return f["p"]["a"].slice(0, 2))).is_equal([[_squad.unit_id, true]])
		_guest.sync_round_advance()
	await _wait_until(func() -> bool: return am.current_round == 3, 8000)
	assert_int(am.current_round).override_failure_message("the round closes; " + _said()).is_equal(3)
	_assert_spent(false)
	SoloHarness.turn_to(_t.main, _local(label))
	await _press_unit(_hero, "Activate")
	_assert_open(true)


func test_a_living_unit_and_its_hero_have_one_activation(label: String, test_parameters := [["H1"], ["S1"], ["OG2"]]) -> void:
	await _table(label, GF, "Prosecution Sisters")
	if _base_seat(label) == "S":   # no reply turn: the computer's volley would sometimes kill the unit this case goes on with
		_t.main.seed_tray_rng(7)   # seeded too: a luck red (10 Rifle dice and a Flamer, 1.40 %)
		for u: GameUnit in _t.main.opr_army_manager.get_game_units_for_player(3 - _local(label)):
			u.activate(2)
	await _press_unit(_hero, "Activate")
	_assert_open(true)
	await _press_unit(_hero, "End activation")
	_assert_open(false)
	_assert_spent(true)
	assert_array(await _texts(_squad)).not_contains(["Activate"])
	SoloHarness.turn_to(_t.main, _local(label))
	await _press_unit(_hero, "Activated")
	_assert_spent(false)


func test_the_hero_boards_with_its_unit() -> void:
	await _table("H1", WOLVES, "Wolf Veteran Assault Brothers")
	var am: OPRArmyManager = _t.main.opr_army_manager
	var pod: GameUnit = am.get_game_units_for_player(1).filter(func(u: GameUnit) -> bool: return u.get_name().begins_with("Wolf Drop Pod"))[0]
	E2EBoot.place_unit_at(pod, Vector3(-2.8 * INCH, 0.0, 1.5 * INCH))
	await _press_unit(_hero, "Activate")
	assert_bool(await _right_click_model(_hero.models[0].node)).is_true()
	assert_bool(await _pick("embark_0")).override_failure_message(_said()).is_true()
	assert_object(am.transport_of(_squad)).override_failure_message("the squad stays outside; " + _said()).is_same(pod)
	assert_object(am.ride_of(_hero)).is_same(pod)
	_assert_open(false)
	_assert_spent(true)
	assert_int(_t.main._hotseat_side_on_turn()).override_failure_message(_said()).is_equal(2)


## After a fall the unit's others must stand within 1" of the model that fell. The Hero's card has the unit's button for it.
func test_place_for_me_on_the_heros_card_is_the_units() -> void:
	await _table("H1", GF, "Prosecution Sisters")
	await _press_unit(_hero, "Activate")
	_assert_open(true)
	var fell: ModelInstance = _squad.models[0]
	var far: ModelInstance = _squad.models[4]
	far.node.global_position = fell.node.global_position + Vector3(0.0, 0.0, -6.0 * INCH)
	CoreActivation._sessions[_squad.unit_id]["fall_replace"] = fell
	await _press_unit(_hero, "Place for me")
	assert_float(far.node.global_position.distance_to(fell.node.global_position) / INCH).override_failure_message(_said()).is_less(3.0)


## The Advance ring drawn around `unit`'s first model.
func _ring(unit: GameUnit) -> String:
	for root: Node3D in _t.main.movement_range_controller.get_children():
		if not root.is_queued_for_deletion() and root.global_position.is_equal_approx(unit.models[0].node.global_position):
			return (root.get_node("AdvanceLabel") as Label3D).text
	return "no ring"


## A pull at the Hero before the start says "Activate first"; the start from its card takes that notice away, not the clock.
func test_the_notice_on_the_hero_goes_with_the_start() -> void:
	await _table("H1", GF, "Prosecution Sisters")
	await _shown(_hero)
	_t.main.core_drag_refused(_hero, true)
	var shown := _t.main.get_node("UI").get_children().filter(func(n: Node) -> bool:
		return n is Label and n.is_visible_in_tree() and n.text == "Activate %s first." % _hero.get_name())
	assert_int(shown.size()).is_equal(1)
	await _press_unit(_hero, "Activate")
	_assert_open(true)
	assert_bool(shown.any(func(n: Variant) -> bool: return is_instance_valid(n) and n.is_visible_in_tree())).is_false()


## GF Orc Marauders / AoF Orcs v3.6.1, Speed Feat Aura: the squad and its joined Hero both have the feat. One unit, one use.
func test_the_speed_feat_is_one_use_from_both_wheels(from_hero: bool, test_parameters := [[true], [false]]) -> void:
	await _table("H1", GF, "Prosecution Sisters")
	for u: GameUnit in [_squad, _hero]:   # as the import of such a list leaves them
		u.unit_properties["faction_folder"] = "orc_marauders"
		u.unit_properties["special_rules"] = [] + u.get_special_rules() + ["Speed Feat"]
	await _press_unit(_hero, "Activate")
	_assert_open(true)
	_t.main.movement_range_controller.toggle(_nodes(_hero))   # his ring is up before the click
	assert_str(_ring(_hero)).is_equal("Advance 6\"")
	var order: Array = [_hero, _squad] if from_hero else [_squad, _hero]
	assert_bool(await _right_click_model(order[0].models[0].node)).is_true()
	assert_bool(await _pick("solo_speed_feat")).override_failure_message("no Speed Feat on the first wheel; " + _said()).is_true()
	assert_str(_ring(_hero)).override_failure_message("the ring on the Hero did not grow at once").is_equal("Advance 8\"")
	assert_bool(await _right_click_model(order[1].models[0].node)).is_true()
	assert_bool(await _pick("solo_speed_feat")).override_failure_message("the second wheel offers it again; " + _said()).is_false()
	assert_int(_t.count("Speed Feat: ")).override_failure_message(_said()).is_equal(1)


func test_marks_by_hand_are_the_units(label: String, alone: bool, test_parameters := [["H1", false], ["H1", true], ["OG2", false]]) -> void:
	await _table(label, GF, "Prosecution Sisters")
	if alone:
		await _squad_falls()
	for on: bool in [true, false]:
		await _press_unit(_hero, "Fatigued")
		await _press_unit(_hero, "Shaken")
		assert_array([_squad.is_fatigued, _hero.is_fatigued, _squad.is_shaken, _hero.is_shaken]).override_failure_message(_said()).is_equal([on, on, on, on])


func test_a_rush_declared_on_the_hero_is_the_units(both: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H1", GF, "Prosecution Sisters")
	_t.main.object_manager.select_objects(_nodes(_hero) + (_nodes(_squad) if both else []))
	SoloHarness.movement_cap(_t.main, ObjectManager.MovementCap.RUSH)
	await _press_unit(_squad, "Activate")
	_assert_open(true)
	assert_int(_t.main.object_manager._movement_cap).is_equal(ObjectManager.MovementCap.RUSH)


## The move selector works for the unit whose Hero is selected: no Off while it may move, and another mode after a move asks first
## and puts the unit back.
func test_the_move_selector_with_the_hero_selected_is_the_units() -> void:
	await _table("H1", GF, "Prosecution Sisters")
	await _press_unit(_hero, "Activate")
	await _t.walk(_squad, 1.0, 0.0, CoreActivation.CAP_ADVANCE)
	var moved: Vector3 = _squad.models[0].node.global_position
	_t.main.object_manager.select_objects(_nodes(_hero))
	await _t.runner.simulate_frames(2)
	assert_bool((_t.main._movement_cap_buttons[ObjectManager.MovementCap.OFF] as Button).visible).override_failure_message("Off is shown").is_false()
	SoloHarness.movement_cap(_t.main, ObjectManager.MovementCap.RUSH)
	var card := await _wait_card("Change movement mode?", 3000)
	assert_object(card).override_failure_message("the switch does not ask; " + _said()).is_not_null()
	if card == null:
		return
	await _click_control(card.ok_button)
	await _t.runner.simulate_frames(4)
	assert_float(moved.x - _squad.models[0].node.global_position.x).override_failure_message(_said()).is_equal_approx(1.0 * INCH, 0.1 * INCH)
	assert_int(_t.main.object_manager._movement_cap).is_equal(ObjectManager.MovementCap.RUSH)
