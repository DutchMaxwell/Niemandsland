extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 2, Hero: a joined Hero is part of the unit. When the unit's last own model falls inside its open
## activation the Hero alone is the unit: a click on it shows the card of the activation that is open, every button there and in
## the wheel works, and a spell aimed at the unit lands on the Hero.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const SHOCK := {"name": "Shock Speed", "threshold": 1, "range_in": 12, "target": {"side": "friendly", "count": 1, "kind": "unit"},
	"effect": {"kind": "buff", "modifier": {"advance_in": 2, "rush_in": 4}, "duration": "once"}, "status": "castable"}


## What the table reports when the core landed something it cannot explain.
class Splits extends Logger:
	var said: Array[String] = []

	func _log_error(_fn: String, _file: String, _line: int, code: String, reason: String, _notify: bool, _kind: int, _trace: Array) -> void:
		var text := reason if not reason.is_empty() else code
		if text.begins_with("CoreActivation.land_delta"):
			said.append(text)


var _t: SkirmishTable
var _squad: GameUnit
var _leader: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A squad of one model with its Hero and a foe, the squad's activation started by its card. `ground`: the squad stands in
## Dangerous terrain, so its next action owes the test. `tokens`: the Hero's, exactly a spell's price, so the table asks for no
## boost. `seat`: "H" one table, "S" against the computer, "O" the host, "G" the guest of an online room.
func _started(seat: String, ground: bool, tokens := 0, foe_x := 10.0, weapon := {}, faction := "human_defense_force", system := "gf") -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_squad = _t.unit(system, 1, "Squad", 1, 1, 0.0, 0.0, weapon)
	_leader = _t.unit(system, 1, "Leader", 1, 3, 0.0, 2.0, BLADE if weapon == BLADE else {}, ["Hero", "Caster(2)"])
	for u: GameUnit in [_squad, _leader]:
		u.unit_properties["faction_folder"] = faction
	_leader.casts_current = tokens
	if not weapon.is_empty():
		_squad.models[0].properties["weapons"] = [{"name": weapon["name"]}]   # as an import leaves it: the weapon's bearer
	EquipmentDistributor.attach_hero_to_unit(_leader, _squad)
	_foe = _t.unit(system, 2, "Foe", 1, 6, foe_x, 0.0, BLADE if weapon == BLADE else {})
	if ground:
		var o: Node3D = _t.main.terrain_overlay
		o.grid_cells[o.world_to_cell(_squad.models[0].node.global_position)] = TerrainRules.TerrainType.DANGEROUS
	assert_bool(await _t.start(_squad)).is_true()


## The Dangerous test fails: the squad's only model falls inside the open activation. `cast`: the test the spell's attempt rolls.
func _fall(cast := false) -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 6, 6, 6, 6, 6])).is_true()
	if cast:
		await _t.main._run_human_cast_core(_squad, _leader, SHOCK, [_squad])
	else:
		await CoreActivation.ground_test(_t.main, _squad)
	await _t.runner.simulate_frames(10)
	assert_int(_squad.get_alive_count()).override_failure_message("\n".join(_t.lines)).is_equal(0)
	assert_int(_leader.get_alive_count()).is_equal(1)


## The squad's Auto charge into the foe, whose player answers "Strike back"; it ends within the time limit or the case fails.
func _charge() -> void:
	var done := []
	(func() -> void:
		await SoloHarness.human_charge(_t.main, _squad, _foe, true)
		done.append(true)).call()
	var until := Time.get_ticks_msec() + 20000
	while done.is_empty() and Time.get_ticks_msec() < until:
		for c: Node in _t.main.get_children():
			if c is PromptCard and (c as PromptCard).title == "Strike back?" and not c.is_queued_for_deletion():
				(c as PromptCard).resolve(true)
		await get_tree().process_frame
	assert_bool(done.is_empty()).override_failure_message("the charge waits for an answer:\n" + "\n".join(_t.lines)).is_false()


## The whole unit walks 2" along its line, its Hero with it. Ctrl+Z takes that back until dice fall.
func _walk(moved: bool) -> void:
	if moved:
		await _t.walk(_squad, 0.0, -2.0, CoreActivation.CAP_ADVANCE, _squad.models + _leader.models)
		assert_bool(_undo_offered()).override_failure_message("the setup: the walk can be taken back").is_true()


func _undo_offered() -> bool:
	return _t.main.undo_manager.can_undo_for(_t.main.network_manager.get_my_peer_id())


## `how` takes the squad's only model inside the open activation: "ground" the Dangerous test a spell's attempt rolls, "hazard" its
## own Hazardous weapon, "backlash" the Hero's spell, "strike back" the foe. `moved`: the unit walked first.
func _take_last_model(how: String, seat: String, moved: bool) -> void:
	match how:
		"ground":
			await _started(seat, true, 1)
			await _walk(moved)
			await _fall(true)
		"hazard":
			await _started(seat, false, 0, 10.0, {"name": "Overcharged Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Hazardous"]})
			await _walk(moved)
			assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 1, 1])).is_true()
			await _t.shoot(_squad, _foe)
		"backlash":
			var surge: Dictionary = SpellsRegistry.entry_for("gf", "ratmen_clans", "Power Surge")
			await _started(seat, false, int(surge["threshold"]), 10.0, {}, "ratmen_clans")
			await _walk(moved)
			assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()
			await SoloHarness.cast(_t.main, _squad, surge, [_foe], _leader)
		"strike back":
			await _started(seat, false, 0, 3.0, BLADE)
			assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 6, 1, 6])).is_true()
			await _charge()
	await _t.runner.simulate_frames(20)
	assert_array([_squad.get_alive_count(), _leader.get_alive_count()]).override_failure_message("\n".join(_t.lines)).is_equal([0, 1])
	assert_bool(_undo_offered()).override_failure_message("dice have fallen, the walk stands").is_false()


## A click on the Hero: the card it brings up, and its big buttons.
func _card() -> Array:
	_t.main.object_manager.select_objects([_leader.models[0].node])
	await _t.runner.simulate_frames(4)
	return _t.main.unit_dock.find_children("*", "Button", true, false).filter(func(b: Button) -> bool:
		return b.text in ["Activate", "End activation", "Cancel"] and b.is_visible_in_tree() and not b.is_queued_for_deletion())


func _press(text: String) -> void:
	for b: Button in await _card():
		if b.text == text:
			b.pressed.emit()
			await _t.runner.simulate_frames(20)
			return
	fail("the Hero's card has no '%s'" % text)


func _texts(buttons: Array) -> Array:
	return buttons.map(func(b: Button) -> String: return b.text)


func test_the_heros_card_ends_the_open_activation(seat: String, system: String, test_parameters := [
		["H", "gf"], ["H", "aof"], ["S", "gf"], ["O", "gf"], ["G", "gf"], ["G", "aof"]]) -> void:
	await _started(seat, true, 0, 10.0, {}, "human_defense_force" if system == "gf" else "human_empire", system)
	await _fall()
	assert_array(_texts(await _card())).is_equal(["End activation"])
	await _press("End activation")
	assert_bool(CoreActivation.session_open(_squad.unit_id)).override_failure_message("\n".join(_t.lines)).is_false()
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.begins_with("Squad activated")).size()) \
		.override_failure_message("\n".join(_t.lines)).is_equal(1)   # the computer's turn may have ended the round since
	assert_int(_t.count("Finish Squad's activation first.")).is_equal(0)


func test_the_wheel_ends_it_too() -> void:
	await _started("H", true)
	await _fall()
	var item: Object = RadialMenu._activation_item(_leader, "A")
	assert_str(item.label).is_equal("End activation")
	await _t.main.radial_menu_controller._toggle_activation({"game_unit": _leader})
	assert_bool(CoreActivation.session_open(_squad.unit_id)).override_failure_message("\n".join(_t.lines)).is_false()
	assert_bool(_squad.is_activated).is_true()


## The wheel's Shoot on the Hero belongs to the open activation, not to a second one of the Hero; the core takes the shot, with and
## without a placement of the model that has fallen since.
func test_the_hero_still_shoots(how: String, moved: bool, test_parameters := [
		["ground", false], ["ground", true], ["backlash", false], ["backlash", true]]) -> void:
	await _take_last_model(how, "H", moved)
	await _t.aim(_leader, _foe)
	var why := "\n".join(_t.lines)
	assert_int(_t.count("Finish Squad's activation first.")).override_failure_message(why).is_equal(0)
	assert_int(_t.count("Squad fires at Foe")).override_failure_message(why).is_equal(1)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.begins_with("Leader fires Rifle at Foe"))).override_failure_message(why).is_true()
	assert_bool(CoreActivation.session_open(_squad.unit_id)).override_failure_message(why).is_false()
	assert_array([_squad.is_activated, _leader.is_activated]).is_equal([true, true])


## Whoever takes the last own model, the Dangerous test inside a cast, its own Hazardous weapon, the backlash of the Hero's spell
## or the strike back: an activation that is still open ends by the Hero's card and wheel, and no unit waits for it.
func test_it_ends_whoever_took_the_last_model(how: String, seat: String, stays_open: bool, moved: bool, test_parameters := [
		["ground", "H", true, false], ["ground", "H", true, true], ["ground", "G", true, true], ["hazard", "H", false, false],
		["hazard", "G", false, true], ["backlash", "H", true, false], ["backlash", "H", true, true], ["backlash", "G", true, true],
		["strike back", "H", false, false], ["strike back", "G", false, false]]) -> void:
	await _take_last_model(how, seat, moved)
	var why := "\n".join(_t.lines)
	assert_bool(CoreActivation.session_open(_squad.unit_id)).override_failure_message(why).is_equal(stays_open)
	if stays_open:
		assert_array(_texts(await _card())).is_equal(["End activation"])
		assert_str(RadialMenu._activation_item(_leader, "A").label).is_equal("End activation")
		await _press("End activation")
	assert_str(CoreActivation.open_unit_name(_t.main, null)).override_failure_message(why).is_empty()
	assert_array([_squad.is_activated, _leader.is_activated]).override_failure_message(why).is_equal([true, true])


## Before the first die the Hero's card takes the activation back, the squad's own card as well.
func test_the_heros_card_cancels_before_the_first_die() -> void:
	await _started("H", false)
	assert_array(_texts(await _card())).is_equal(["End activation", "Cancel"])
	await _press("Cancel")
	assert_bool(CoreActivation.session_open(_squad.unit_id)).is_false()
	assert_array([_squad.is_activated, _leader.is_activated]).is_equal([false, false])


## The core lands the spell on the Hero; so does the table: one line, one record, on the Hero.
func test_a_spell_on_the_unit_lands_on_the_hero() -> void:
	await _started("H", true, 1)
	var splits := Splits.new()
	OS.add_logger(splits)
	await _fall(true)
	OS.remove_logger(splits)
	assert_array(splits.said).is_empty()
	var why := "\n".join(_t.lines)
	assert_int(_t.count("Shock Speed takes effect on Leader")).override_failure_message(why).is_equal(1)
	assert_int(_t.count("Shock Speed takes effect on Squad")).override_failure_message(why).is_equal(0)
	assert_array([SoloHarness.spell_mods_of(_t.main, _leader).size(), SoloHarness.spell_mods_of(_t.main, _squad).size()]).is_equal([1, 0])
	await _press("End activation")
	assert_bool(CoreActivation.session_open(_squad.unit_id)).is_false()


## While the squad stands the spell stays the squad's, as it always was.
func test_a_spell_on_a_living_unit_stays_there() -> void:
	await _started("H", false, 1)
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6])).is_true()
	await _t.main._run_human_cast_core(_squad, _leader, SHOCK, [_squad])
	await _t.runner.simulate_frames(10)
	assert_int(_t.count("Shock Speed takes effect on Squad")).override_failure_message("\n".join(_t.lines)).is_equal(1)
	assert_array([SoloHarness.spell_mods_of(_t.main, _leader).size(), SoloHarness.spell_mods_of(_t.main, _squad).size()]).is_equal([0, 1])
