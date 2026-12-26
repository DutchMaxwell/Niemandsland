extends GdUnitTestSuite
## Cyborg Assault (Machine Cults, GF / GFF 3.6.1) lends Hit & Run Shooter once: the owner of the unit that cast it on
## itself may drag it up to 3" after its shot, before End, and that step uses the spell up at the End. A step nobody takes keeps the
## spell until the round ends. Real: the main scene, the card's Activate and End, the table's cast, the shot, the player's drag
## with the mouse, the computer's reply, the round's end.

const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const LENT := "Hit & Run Shooter (spell)"
const CONSUMED := "\"Cyborg Assault\" on Seer is consumed"
const UNUSED := "\"Cyborg Assault\" on Seer expires with the round"
const SEATS := [["H", "gf"], ["S", "gff"], ["O", "gf"]]

var _t: SkirmishTable
var _seer: GameUnit
var _adept: GameUnit
var _foe: GameUnit
var _seat: String
var _sys: String


func after_test() -> void:
	if _t != null:
		print("LAST ", _t.lines.slice(-5))
		_t.teardown()
	_t = null


## The Seer has cast Cyborg Assault on itself and shot; the step after the shot is open. The Adept has not activated, so the round
## goes on.
func _shoot_with_the_spell(seat: String, sys: String, printed: Array = []) -> void:
	await _table(seat, sys, printed)
	await _start_caster(_seer)
	await _cast(_seer)
	await _t.shoot(_seer, _foe)
	assert_str(_said()).override_failure_message("the spell landed:\n" + _said()).contains("grants Hit & Run Shooter")
	assert_array(_saved()).override_failure_message("the spell is used up:\n" + _said()).has_size(1)


func _table(seat: String, sys: String, printed: Array) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_seat = seat
	_sys = sys
	_foe = _t.unit(sys, 2, "Guard", 5, 1, 12.0, 0.0, _rifle())
	_seer = _caster("Seer", 0.0, printed)
	_adept = _caster("Adept", 9.0, [])


func _rifle() -> Dictionary:
	return {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []}


func _caster(name: String, z_in: float, printed: Array) -> GameUnit:
	var gu := _t.unit(_sys, 1, name, 1, 9, 0.0, z_in, _rifle(), ["Caster(2)"] + printed)
	gu.unit_properties["faction_folder"] = "machine_cults"
	gu.casts_current = 0   # a caster with a token left is asked whether it helps the other's cast
	return gu


## The caster starts with the one token the spell costs.
func _start_caster(caster: GameUnit) -> void:
	caster.casts_current = 1
	assert_bool(await _t.start(caster)).override_failure_message("%s cannot start:\n%s" % [caster.get_name(), _said()]).is_true()


func _cast(caster: GameUnit) -> void:
	_t.main.seed_tray_rng(1)
	await SoloHarness.cast(_t.main, caster, SpellsRegistry.entry_for(_sys, "machine_cults", "Cyborg Assault"), [_seer])


func _enemy_activates() -> void:
	assert_bool(await _t.start(_foe)).override_failure_message("the enemy cannot start:\n" + _said()).is_true()
	await _t.end(_foe)


## The rest of the round: every unit that has not activated yet does, and the last one ends the round. Online the guest's
## units are the guest's to activate, so the host presses Next Round. `open` = the unit whose activation is under way.
func _next_round(open: GameUnit = null) -> void:
	var before: int = _t.main.opr_army_manager.current_round
	if _seat == "O":
		await ArrivalFacade.next_round(_t.main)
	else:
		for gu in [_foe, _adept]:
			if not gu.is_activated:
				assert_bool(gu == open or await _t.start(gu)).override_failure_message("%s cannot start:\n%s" % [gu.get_name(), _said()]).is_true()
				await _t.end(gu)
	await RoundHarness.ai_reply_played(_t.main)
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the round goes on:\n" + _said()).is_equal(before + 1)


func _said() -> String:
	return "\n".join(_t.lines)


func _lent() -> bool:
	return _seer.get_special_rules().has(LENT)


## A drag with the mouse; true when the Seer went there.
func _drag(z_in: float) -> bool:
	var node := (_seer.models[0] as ModelInstance).node
	var from: float = node.global_position.z
	await _t.walk(_seer, 0.0, z_in, CoreActivation.CAP_ADVANCE)
	return absf(node.global_position.z - from - z_in * SkirmishTable.INCH) < 0.2 * SkirmishTable.INCH


## The step, then End.
func _step(z_in: float) -> bool:
	var moved := await _drag(z_in)
	await _end()
	return moved


## The Seer's End; the computer's reply comes only then.
func _end() -> void:
	assert_bool(_foe.is_activated and _seat == "S").override_failure_message("a reply before End:\n" + _said()).is_false()
	await _t.end(_seer)
	var roll_off := RollOffFacade.new(_t.main)
	for _i in 900:
		if _seat != "S" or (_foe.is_activated and not roll_off.ai_busy()):   # the whole reply, its dice included
			break
		await _t.main.get_tree().process_frame
	assert_bool(_seat != "S" or _foe.is_activated).override_failure_message("no reply:\n" + _said()).is_true()


## The records of the Seer as the save file holds them.
func _saved() -> Array:
	return JSON.parse_string(JSON.stringify(_seer.unit_properties.get(_t.main.SOLO_SPELL_RECORDS_KEY, [])))


## The last list of the Seer's records that went to the other player.
func _heard() -> Array:
	var sent := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.p is Dictionary and f.p.get("m") == "sync_spell_mods" and f.p.a[0] == _seer.unit_id)
	return sent.back().p.a[1]


func test_the_lent_step_is_the_owners_after_the_shot(seat: String, sys: String, test_parameters := SEATS) -> void:
	await _shoot_with_the_spell(seat, sys)
	var moved := await _step(2.5)
	assert_bool(moved).override_failure_message("the 2.5\" step was refused:\n" + _said()).is_true()
	assert_str(_said()).contains("Hit & Run Shooter: Seer steps up to 2.5\" after shooting")
	assert_str(_said()).override_failure_message("the step uses the spell up:\n" + _said()).contains(CONSUMED)
	assert_bool(_lent()).is_false()
	assert_bool(await _drag(1.0)).override_failure_message("one step only:\n" + _said()).is_false()
	await _next_round()
	assert_str(_said()).not_contains(UNUSED)


## The volley's dice have ended the card's Cancel, so an open step is never taken back with its volley.
func test_a_step_nobody_takes_ends_with_the_round(seat: String, sys: String, test_parameters := SEATS) -> void:
	await _shoot_with_the_spell(seat, sys)
	assert_bool(CoreActivation.can_cancel(_seer.unit_id)).is_false()
	await _end()
	if seat == "H":
		await _enemy_activates()
	assert_bool(_lent()).override_failure_message("another activation ended it:\n" + _said()).is_true()
	await _next_round()
	assert_str(_said()).override_failure_message("the round ends the offer:\n" + _said()).contains(UNUSED)
	assert_str(_said()).not_contains(CONSUMED)
	assert_bool(_lent()).is_false()


## A lent and a printed Hit & Run share the one move of the round, whichever of them made it.
func test_lent_and_printed_give_one_step_a_round() -> void:
	await _shoot_with_the_spell("H", "gf", ["Hit & Run Shooter"])
	assert_bool(await _step(2.5)).override_failure_message("the step was refused:\n" + _said()).is_true()
	assert_array(_saved()).is_empty()
	assert_bool(await _drag(1.0)).override_failure_message("the printed rule gives a second step:\n" + _said()).is_false()


func test_a_spell_after_the_printed_step_gives_no_second_one() -> void:
	await _table("H", "gf", ["Hit & Run Shooter"])
	assert_bool(await _t.start(_seer)).is_true()
	_t.main.seed_tray_rng(1)
	await _t.shoot(_seer, _foe)
	assert_bool(await _step(2.5)).override_failure_message("the printed step was refused:\n" + _said()).is_true()
	await _enemy_activates()
	await _start_caster(_adept)
	await _cast(_adept)
	assert_array(_saved()).override_failure_message("the spell landed:\n" + _said()).has_size(1)
	assert_bool(await _drag(1.0)).override_failure_message("the lent rule gives a second step:\n" + _said()).is_false()
	await _next_round(_adept)
	assert_array(_saved()).override_failure_message("never offered, so it stays:\n" + _said()).has_size(1)


## The spell comes after the shot: it was not there for it, so it gives no step and waits for the next shot.
func test_a_spell_after_the_shot_waits_for_the_next_one() -> void:
	await _table("H", "gf", [])
	assert_bool(await _t.start(_seer)).is_true()
	_t.main.seed_tray_rng(1)
	await _t.shoot(_seer, _foe)
	await _enemy_activates()
	await _start_caster(_adept)
	await _cast(_adept)
	assert_array(_saved()).override_failure_message("the spell landed:\n" + _said()).has_size(1)
	assert_bool(await _drag(2.5)).override_failure_message("a step for a shot the spell was not there for:\n" + _said()).is_false()
	await _next_round(_adept)
	await _enemy_activates()
	assert_bool(await _t.start(_seer)).is_true()
	await _t.shoot(_seer, _foe)
	assert_bool(await _step(2.5)).override_failure_message("no step after the next shot:\n" + _said()).is_true()
	assert_array(_saved()).is_empty()


## The same spell again after the End: the step or the round takes the old one. The new one stays and gives the unit its step
## after the shot of the next round.
func test_the_same_spell_again_stays_when_the_offer_ends(drags: bool, test_parameters := [[true], [false]]) -> void:
	await _shoot_with_the_spell("H", "gf")
	if drags:
		assert_bool(await _step(2.5)).is_true()
		assert_array(_saved()).override_failure_message("after the step: %s\n%s" % [_saved(), _said()]).is_empty()
	else:
		await _end()
	await _enemy_activates()
	await _start_caster(_adept)
	await _cast(_adept)
	assert_array(_saved()).override_failure_message("the new spell: %s\n%s" % [_saved(), _said()]).has_size(1 if drags else 2)
	await _next_round(_adept)
	assert_array(_saved()).override_failure_message("one left: %s\n%s" % [_saved(), _said()]).has_size(1)
	assert_bool(_saved()[0].has("offered")).is_false()
	await _enemy_activates()
	assert_bool(await _t.start(_seer)).is_true()
	await _t.shoot(_seer, _foe)
	assert_bool(await _step(-2.0)).override_failure_message("no step from the new spell:\n" + _said()).is_true()
	assert_array(_saved()).is_empty()


func test_a_load_keeps_the_step_open() -> void:
	await _shoot_with_the_spell("H", "gf")
	var saved := _saved()
	assert_bool(saved.size() == 1 and bool(saved[0].get("offered", false))).override_failure_message("the save: %s" % [saved]).is_true()
	_seer.unit_properties[_t.main.SOLO_SPELL_RECORDS_KEY] = saved
	_t.main.solo_rehydrate_spell_state()
	assert_bool(await _step(2.5)).override_failure_message("after the load:\n" + _said()).is_true()
	assert_str(_said()).contains(CONSUMED)


## Online the player who owns the unit resolves its shot; the other player's table hears of the open step and of its end.
func test_the_other_player_hears_of_the_offer_and_of_its_end() -> void:
	await _shoot_with_the_spell("O", "gf")
	var heard := _heard()
	assert_bool(heard.size() == 1 and bool(heard[0].get("offered", false))).override_failure_message("sent: %s" % [heard]).is_true()
	assert_bool(await _step(2.5)).is_true()
	assert_array(_heard()).is_empty()


## The guest's Seer has its step open, and the guest plays on or leaves: the round ends the offer on the host's table.
func test_the_guests_open_step_ends_with_the_round(leaves: bool, test_parameters := [[false], [true]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_seat = "O"
	_seer = _t.unit("gf", 2, "Seer", 1, 9, 0.0, 0.0, _rifle())
	_t.net.remote_spell_mods_updated.emit(_seer, [{"spell": "Cyborg Assault", "grants_rule": "Hit & Run Shooter",
		"duration": "once", "scope": "", "beneficiary": "", "offered": true}])
	_t.seat_guest(5.0)
	if leaves:
		_t.guest_leaves()
	assert_bool(_lent()).is_true()
	assert_bool(bool(_saved()[0].get("offered", false))).override_failure_message("a save there: %s" % [_saved()]).is_true()
	await _next_round()
	assert_bool(_lent()).override_failure_message("the step is still open:\n" + _said()).is_false()


## This machine is the guest: its own Seer casts, shoots and takes the step here, and the host hears of it.
func test_the_guest_takes_its_own_lent_step() -> void:
	await _table("O", "gf", [])
	_t.net.is_host = false
	await _start_caster(_seer)
	await _cast(_seer)
	await _t.shoot(_seer, _foe)
	assert_array(_saved()).override_failure_message("the spell is used up:\n" + _said()).has_size(1)
	assert_bool(bool(_saved()[0].get("offered", false))).override_failure_message("no open step: %s\n%s" % [_saved(), _said()]).is_true()
	assert_bool(await _step(2.5)).override_failure_message("the guest's step was refused:\n" + _said()).is_true()
	assert_str(_said()).contains(CONSUMED)
	assert_array(_heard()).override_failure_message("the host is not told that the step is used").is_empty()


## The Seer leads a squad and casts on itself. Its record lends the rule to the whole unit, so the squad's step uses it up there.
@warning_ignore("unused_parameter")
func test_the_squads_step_uses_the_heros_spell_up(seat: String, sys: String, test_parameters := [["H", "gf"], ["S", "gf"], ["O", "gf"]]) -> void:
	await _table(seat, sys, [])
	var squad := _t.unit(sys, 1, "Squad", 1, 3, 0.0, -1.5, _rifle())
	squad.unit_properties["faction_folder"] = "machine_cults"
	EquipmentDistributor.attach_hero_to_unit(_seer, squad)
	_seer.casts_current = 1
	assert_bool(await _t.start(squad)).override_failure_message("the squad cannot start:\n" + _said()).is_true()
	_t.main.seed_tray_rng(1)
	await SoloHarness.cast(_t.main, squad, SpellsRegistry.entry_for(sys, "machine_cults", "Cyborg Assault"), [_seer], _seer)
	assert_array(_saved()).override_failure_message("the spell landed on the Hero:\n" + _said()).has_size(1)
	await _t.shoot(squad, _foe)
	assert_array(_saved()).override_failure_message("used up before the step:\n" + _said()).has_size(1)
	var node := (squad.models[0] as ModelInstance).node
	var from: float = node.global_position.z
	await _t.walk(squad, 0.0, -2.0, CoreActivation.CAP_ADVANCE)
	assert_float((node.global_position.z - from) / SkirmishTable.INCH).override_failure_message("the step was refused:\n" + _said()).is_equal_approx(-2.0, 0.2)
	await _t.end(squad)
	assert_str(_said()).override_failure_message("the step uses the spell up:\n" + _said()).contains(CONSUMED)
	assert_array(_saved()).override_failure_message(_said()).is_empty()
	assert_bool(_lent()).is_false()


## The other side: a shot at the squad meets the rule that a spell lends its Hero (Chivalrous Kingdoms, AoF 3.6.1), and uses it up.
func test_a_shot_at_the_squad_uses_the_heros_spell_up(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "aof", [])
	var hero := _t.unit("aof", 2, "Prior", 1, 6, 12.0, 6.5, _rifle())
	EquipmentDistributor.attach_hero_to_unit(hero, _foe)
	RoundSpellHelper.place_once_grant(_t.main, hero, "Protection of the Huntress", "Fortified")
	var held := func() -> Array: return hero.unit_properties.get(_t.main.SOLO_SPELL_RECORDS_KEY, [])
	assert_array(held.call()).has_size(1)
	await _start_caster(_seer)
	await _t.shoot(_seer, _foe)
	assert_int(_t.count("\"Protection of the Huntress\" on Prior is consumed (applies once)")).override_failure_message(_said()).is_equal(1)
	assert_array(held.call()).override_failure_message(_said()).is_empty()


## More range on a Hero without a gun (Battle Rune, Dwarf Guilds, GF 3.6.1): its squad shoots 4 inches past its rifles, and that uses it up.
func test_the_squads_shot_uses_the_heros_range_spell_up(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", [])
	var squad := _t.unit("gf", 1, "Squad", 3, 1, 0.0, -9.0, _rifle())
	var hero := _t.unit("gf", 1, "Thane", 1, 3, 0.0, -11.0, {"name": "Axe", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var far := _t.unit("gf", 2, "Far", 5, 1, -29.0, -9.0, _rifle())
	RoundSpellHelper.place_once_range(_t.main, hero, "Battle Rune", 6)
	var held := func() -> Array: return hero.unit_properties.get(_t.main.SOLO_SPELL_RECORDS_KEY, [])
	assert_array(held.call()).has_size(1)
	assert_bool(await _t.start(squad)).override_failure_message(_said()).is_true()
	await _t.shoot(squad, far)
	assert_int(_t.count("Squad fires Rifle at Far")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("\"Battle Rune\" on Thane is consumed (applies once)")).override_failure_message(_said()).is_equal(1)
	assert_array(held.call()).override_failure_message(_said()).is_empty()
