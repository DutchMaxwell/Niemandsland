extends GdUnitTestSuite
## A rule a spell lends once for a move or for morale (GF / GFF / AoF / AoFS 3.6.1): the next move it changes, or the die of the
## morale test it is for, uses it up. A shot, another kind of move and a passed test leave it with the unit. The table keeps
## and drops the record as the core says. Real: the main scene, the card's Activate and End, the table's cast, drag, shot and
## morale test.

const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const ADVANCE := CoreActivation.CAP_ADVANCE
const RUSH := CoreActivation.CAP_RUSH

var _t: SkirmishTable
var _seer: GameUnit
var _foe: GameUnit
var _sys: String
var _book: String
var _spell: String


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A caster of player 1 and an enemy 20" away. `seat`: "H" one table, "S" solo, "O" online as the host, "G" as the guest.
func _table(seat: String, sys: String, book: String, spell: String, rules: Array = [], tough := 9) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_sys = sys
	_book = book
	_spell = spell
	_seer = _t.unit(sys, 1, "Seer", 1, tough, -10.0, 0.0, {}, ["Caster(3)"] + rules)
	_foe = _t.unit(sys, 2, "Foe", 1, 9, 10.0, 0.0)
	_seer.unit_properties["faction_folder"] = book
	_seer.casts_current = 0


func _start_and_cast() -> void:
	_seer.casts_current = int(SpellsRegistry.entry_for(_sys, _book, _spell)["threshold"])   # none left to boost with
	assert_bool(await _t.start(_seer)).override_failure_message(_said()).is_true()
	await _cast()


func _cast() -> void:
	_face(6)
	await SoloHarness.cast(_t.main, _seer, SpellsRegistry.entry_for(_sys, _book, _spell), [_seer])
	assert_int(_records()).override_failure_message("the spell landed:\n" + _said()).is_equal(1)


func _face(face: int) -> void:
	for s in range(1, 1000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if rng.randi_range(1, 6) == face:
			_t.main.seed_tray_rng(s)
			return


func _said() -> String:
	return "\n".join(_t.lines)


func _records() -> int:
	return (_t.main._solo_spell_mods.get(_seer.get_instance_id(), []) as Array).filter(
		func(r: Dictionary) -> bool: return str(r["spell"]) == _spell).size()


func _consumed() -> int:
	return _t.count("\"%s\" on Seer is consumed" % _spell)


func _drag(inches: float, cap: int) -> float:
	var node: Node3D = (_seer.models[0] as ModelInstance).node
	var from := node.global_position
	await _t.walk(_seer, 0.0, inches, cap)
	return node.global_position.distance_to(from) / SkirmishTable.INCH


func _reach(cap: int) -> float:
	return _t.cap_inches(_seer.models[0] as ModelInstance, cap)


## The enemy has its turn and the next round begins; the caster starts again.
func _next_round() -> void:
	assert_bool(await _t.start(_foe)).override_failure_message(_said()).is_true()
	await _t.end(_foe)
	await _t.main._do_next_round(1)
	assert_bool(await _t.start(_seer)).override_failure_message(_said()).is_true()


## The move the rule changes has its inches and uses it up at the End; the next one is back to the printed band.
@warning_ignore("unused_parameter")
func test_the_next_move_uses_the_lent_rule_up(seat: String, sys: String, book: String, spell: String, cap: int, inches: float, printed: float,
		test_parameters := [
		["H", "gf", "robot_legions", "Inspiring Bots", ADVANCE, 9.5, 6.0], ["H", "gff", "robot_legions", "Inspiring Bots", ADVANCE, 9.5, 6.0],
		["S", "gff", "robot_legions", "Inspiring Bots", ADVANCE, 9.5, 6.0], ["O", "gff", "robot_legions", "Inspiring Bots", ADVANCE, 9.5, 6.0],
		["G", "gff", "robot_legions", "Inspiring Bots", ADVANCE, 9.5, 6.0], ["H", "aof", "dragon_empire", "Spirit Wind", RUSH, 17.5, 12.0],
		["H", "aofs", "dragon_empire", "Spirit Wind", RUSH, 17.5, 12.0]]) -> void:
	await _table(seat, sys, book, spell)
	await _start_and_cast()
	assert_float(await _drag(inches, cap)).override_failure_message("the lent inches:\n" + _said()).is_equal_approx(inches, 0.2)
	await _t.end(_seer)
	assert_int(_records()).override_failure_message("still there after its move:\n" + _said()).is_equal(0)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(1)
	if seat == "H":
		await _next_round()
		assert_float(_reach(cap)).override_failure_message("the next move:\n" + _said()).is_equal_approx(printed, 0.01)


## Another kind of move, a shot without a move and the enemy's shot leave the rule with the unit.
@warning_ignore("unused_parameter")
func test_another_step_leaves_it(step: String, test_parameters := [["rush"], ["shot"], ["enemy shot"]]) -> void:
	await _table("H", "gff", "robot_legions", "Inspiring Bots")
	await _start_and_cast()
	if step == "rush":
		assert_float(await _drag(11.0, RUSH)).is_equal_approx(11.0, 0.2)
		await _t.end(_seer)
	else:
		await _t.shoot(_seer, _foe)
	if step == "enemy shot":
		assert_bool(await _t.start(_foe)).override_failure_message(_said()).is_true()
		await _t.shoot(_foe, _seer)
	assert_int(_records()).override_failure_message("used up by the " + step + ":\n" + _said()).is_equal(1)
	assert_int(_consumed()).is_equal(0)


## Cast after the move: that move did not have it, so it waits for the next one and one line says so.
@warning_ignore("unused_parameter")
func test_a_rule_lent_after_the_move_waits(seat: String, test_parameters := [["H"], ["S"], ["O"], ["G"]]) -> void:
	await _table(seat, "gff", "robot_legions", "Inspiring Bots")
	_seer.casts_current = 2
	assert_bool(await _t.start(_seer)).is_true()
	assert_float(await _drag(5.0, ADVANCE)).is_equal_approx(5.0, 0.2)
	await _cast()
	await _t.end(_seer)
	assert_int(_records()).override_failure_message("used up by the move before it:\n" + _said()).is_equal(1)
	assert_int(_t.count("Inspiring Bots on Seer: cast after the move, it counts for the next one")).override_failure_message(_said()).is_equal(1)
	if seat != "H":
		return
	await _next_round()
	assert_float(await _drag(9.5, ADVANCE)).override_failure_message(_said()).is_equal_approx(9.5, 0.2)
	await _t.end(_seer)
	assert_int(_records()).override_failure_message(_said()).is_equal(0)


## Leaving a transport is the unit's Advance. A rule cast after it waits for the next move though nobody walked since; one it
## carried goes with the exit.
@warning_ignore("unused_parameter")
func test_a_rule_cast_after_leaving_a_transport_waits(seat: String, sys: String, book: String, spell: String, carried: bool, test_parameters := [
		["H", "gf", "eternal_dynasty", "Spirit Power", false], ["S", "gff", "robot_legions", "Inspiring Bots", false],
		["O", "gff", "robot_legions", "Inspiring Bots", false], ["H", "gff", "robot_legions", "Inspiring Bots", true]]) -> void:
	await _table(seat, sys, book, spell, [], 3)
	var tray := Node3D.new()
	_t.main.add_child(tray)
	_t.main.opr_army_manager.army_trays[1] = tray
	var truck := _t.unit(sys, 1, "Truck", 1, 9, -13.0, 0.0, {}, ["Transport(11)"])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_seer, truck, true)).is_true()
	if carried:
		RoundSpellHelper.place_once_grant(_t.main, _seer, spell, "Rapid Advance")
		assert_int(_records()).is_equal(1)
	else:
		_seer.casts_current = int(SpellsRegistry.entry_for(sys, book, spell)["threshold"])
	assert_bool(await _t.start(_seer)).override_failure_message(_said()).is_true()
	_t.disembark(_seer)
	if not carried:
		await _cast()
	assert_object(_t.main.opr_army_manager.transport_of(_seer)).override_failure_message(_said()).is_null()
	await _t.end(_seer)
	assert_int(_records()).override_failure_message(_said()).is_equal(0 if carried else 1)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(1 if carried else 0)
	assert_int(_t.count("%s on Seer: cast after the move, it counts for the next one" % spell)).override_failure_message(_said()).is_equal(0 if carried else 1)


## The free inches are for the start of an activation. Cast after it, the rule stays through this move, one line says so, and the
## next activation rolls two dice and uses it up.
func test_the_free_inches_cast_after_the_start_wait() -> void:
	await _table("H", "gf", "elven_jesters", "Shadow Dance", ["Rapid Blink"])
	await _start_and_cast()
	assert_int(_t.count("Shadow Dance on Seer: cast after the start of the activation, it counts for the next one")).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(5.0, ADVANCE)).override_failure_message(_said()).is_equal_approx(5.0, 0.2)
	await _t.end(_seer)
	assert_int(_records()).override_failure_message("used up by a move without it:\n" + _said()).is_equal(1)
	await _next_round()
	assert_int(_t.count("Enhanced Rapid Blink: Seer rolled")).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(5.0, ADVANCE)).override_failure_message(_said()).is_equal_approx(5.0, 0.2)
	await _t.end(_seer)
	assert_int(_records()).override_failure_message(_said()).is_equal(0)


## Swift lets a Slow unit walk its full band once; a unit that is not Slow keeps it.
@warning_ignore("unused_parameter")
func test_swift_waits_for_a_slow_unit(slow: bool, test_parameters := [[true], [false]]) -> void:
	await _table("H", "aof", "sky_city_dwarves", "Wind Rune", ["Slow"] if slow else [])
	await _start_and_cast()
	assert_float(await _drag(5.5, ADVANCE)).override_failure_message(_said()).is_equal_approx(5.5, 0.2)
	await _t.end(_seer)
	assert_int(_records()).override_failure_message(_said()).is_equal(0 if slow else 1)


## Fearless goes with its own die: a passed test keeps it, a failed one uses it up, whoever owns the unit.
@warning_ignore("unused_parameter")
func test_the_fearless_die_uses_it_up(seat: String, sys: String, book: String, spell: String, faces: Array, passes: bool, left: int,
		test_parameters := [
		["H", "gf", "dao_union", "Aura of Peace", [6], true, 1], ["H", "gf", "dao_union", "Aura of Peace", [1, 6], true, 0],
		["S", "gff", "dao_union", "Aura of Peace", [1, 1], false, 0], ["O", "aofs", "halflings", "Shortling Courage", [1, 6], true, 0],
		["H", "aof", "human_empire", "Aura of Heroism", [6], true, 0]]) -> void:
	await _table(seat, sys, book, spell, ["Hold the Line"] if book == "human_empire" else [])
	await _start_and_cast()
	await _t.end(_seer)
	assert_int(_records()).override_failure_message("before the test:\n" + _said()).is_equal(1)
	_faces(faces)
	assert_bool(await MoraleHarness.morale_test(_t.main, _seer, "You", false)).override_failure_message(_said()).is_equal(passes)
	assert_int(_records()).override_failure_message("after the test:\n" + _said()).is_equal(left)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(1 - left)


## No Retreat, given by the printed Buff rule: neither the unit's own shot nor a passed test uses it up. The dice it brings do.
func test_a_shot_leaves_no_retreat_for_the_next_failed_test() -> void:
	await _table("H", "gf", "human_defense_force", "No Retreat Buff")
	SoloHarness.record_spell_mod(_t.main, _seer, _spell, {"grants_rule": "No Retreat", "duration": "once"})
	assert_bool(await _t.start(_seer)).override_failure_message(_said()).is_true()
	await _t.shoot(_seer, _foe)
	assert_int(_records()).override_failure_message("used up by its shot:\n" + _said()).is_equal(1)
	_faces([6])
	assert_bool(await MoraleHarness.morale_test(_t.main, _seer, "You", false)).override_failure_message(_said()).is_true()
	assert_int(_records()).override_failure_message("used up by a passed test:\n" + _said()).is_equal(1)
	_faces([1, 6, 6])
	assert_bool(await MoraleHarness.morale_test(_t.main, _seer, "You", false)).override_failure_message(_said()).is_true()
	assert_int(_records()).override_failure_message("still there after its dice:\n" + _said()).is_equal(0)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(1)


## Steadfast goes with the recovery die of a Shaken unit at the start of a round, whatever it shows. A unit that is not Shaken
## rolls none and keeps the rule, and so does one that is shot at.
@warning_ignore("unused_parameter")
func test_the_recovery_die_uses_steadfast_up(seat: String, sys: String, book: String, spell: String, shaken: bool, test_parameters := [
		["H", "aof", "saurians", "Fateful Guidance", true], ["S", "gff", "mega_corps", "Stimulant Shock", true],
		["O", "aofs", "duchies_of_vinci", "Mesmer Oils", true], ["H", "gff", "mega_corps", "Stimulant Shock", false]]) -> void:
	await _table(seat, sys, book, spell)
	await _start_and_cast()
	await _t.end(_seer)
	if seat == "H":   # else the table plays on by itself: the enemy's turn and the start of round 2
		assert_bool(await _t.start(_foe)).override_failure_message(_said()).is_true()
		await _t.shoot(_foe, _seer)
	assert_int(_records()).override_failure_message("used up before the die:\n" + _said()).is_equal(1)
	_seer.is_shaken = shaken
	if seat == "S":
		await ArrivalFacade.round_start(_t.main, 2)
	else:
		await ArrivalFacade.hotseat_start_round(_t.main, 1)
	var rolled := _t.count("Steadfast: Seer recovers from Shaken (4+)") + _t.count("Steadfast: Seer stays Shaken")
	assert_int(rolled).override_failure_message(_said()).is_equal(1 if shaken else 0)
	assert_int(_records()).override_failure_message("after the round start:\n" + _said()).is_equal(0 if shaken else 1)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(1 if shaken else 0)


## A joined Hero shares its unit's rules (GF and AoF): the unit's recovery die and its Fearless die use a record on the Hero up as well.
@warning_ignore("unused_parameter")
func test_the_units_die_uses_the_heros_rule_up(sys: String, book: String, spell: String, rule: String, test_parameters := [
		["aof", "saurians", "Fateful Guidance", "Steadfast"], ["aof", "halflings", "Shortling Courage", "Fearless"], ["gf", "dao_union", "Aura of Peace", "Fearless"]]) -> void:
	await _table("H", sys, book, spell)
	var squad := _t.unit(sys, 1, "Squad", 3, 1, -10.0, 1.5)
	squad.unit_properties["faction_folder"] = book
	EquipmentDistributor.attach_hero_to_unit(_seer, squad)
	RoundSpellHelper.place_once_grant(_t.main, _seer, spell, rule)
	assert_int(_records()).is_equal(1)
	if rule == "Steadfast":
		squad.is_shaken = true
		_seer.is_shaken = true
		await ArrivalFacade.hotseat_start_round(_t.main, 1)
	else:
		_faces([1, 6])
		assert_bool(await MoraleHarness.morale_test(_t.main, squad, "You", false)).override_failure_message(_said()).is_true()
	assert_int(_records()).override_failure_message(_said()).is_equal(0)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(1)


## Teleport is a placement the player may leave out: the placement uses the rule up, Skip leaves it with the unit.
@warning_ignore("unused_parameter")
func test_only_the_placement_uses_teleport_up(sys: String, skip: bool, test_parameters := [["gf", false], ["gff", true]]) -> void:
	await _table("H", sys, "soul_snatcher_cults", "Bio-Displacer")
	await _start_and_cast()
	_t.main.object_manager.set_movement_cap(ADVANCE)
	var asked := []
	_answer_landing.call_deferred(skip, asked)
	await _t.end(_seer)
	assert_int(asked.size()).override_failure_message("no landing was offered:\n" + _said()).is_equal(1)
	assert_bool(_seer.unit_properties.has("teleport_to")).override_failure_message(_said()).is_equal(not skip)
	assert_int(_records()).override_failure_message(_said()).is_equal(1 if skip else 0)


## A caster lends itself Teleport in a second round: the placement is offered again, the one of the first round does not count any
## more. One table plays both rounds; solo and online begin with the note the first round leaves on the unit.
@warning_ignore("unused_parameter")
func test_a_placement_lent_again_is_offered_again(seat: String, sys: String, book: String, spell: String, test_parameters := [
		["H", "gf", "soul_snatcher_cults", "Bio-Displacer"], ["H", "aof", "vampiric_undead", "Dance of Death"],
		["S", "gff", "soul_snatcher_cults", "Bio-Displacer"], ["O", "gf", "soul_snatcher_cults", "Bio-Displacer"]]) -> void:
	await _table(seat, sys, book, spell)
	if seat == "H":
		await _start_and_cast()
		await _end_with_a_landing()
		assert_bool(await _t.start(_foe)).override_failure_message(_said()).is_true()
		await _t.end(_foe)
		await _t.main._do_next_round(1)
	else:
		_seer.unit_properties["teleport_used_this_activation"] = true
	await _start_and_cast()
	await _end_with_a_landing()


func _end_with_a_landing() -> void:
	_t.main.object_manager.set_movement_cap(ADVANCE)
	var asked := []
	_answer_landing.call_deferred(false, asked)
	await _t.end(_seer)
	assert_int(asked.size()).override_failure_message("no landing was offered:\n" + _said()).is_equal(1)
	assert_int(_records()).override_failure_message(_said()).is_equal(0)


func _answer_landing(skip: bool, asked: Array) -> void:
	var ghost := _t.main.get_node_or_null("TeleportLanding") as PlacementGhost
	if ghost == null:
		return
	asked.append(ghost)
	if skip:
		assert_bool(SoloHarness.press_deploy_ui_button(_t.main, "Skip")).is_true()
		return
	var at: Vector2 = _t.main.get_viewport().get_camera_3d().unproject_position((_seer.models[0] as ModelInstance).node.global_position + Vector3.LEFT * 2.0 * SkirmishTable.INCH)
	var motion := InputEventMouseMotion.new()
	motion.position = at
	_t.main.get_viewport().push_input(motion, true)
	var click := InputEventMouseButton.new()
	click.position = at
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_t.main.get_viewport().push_input(click, true)


func _faces(want: Array) -> void:
	for s in 10000:
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if want.all(func(w: int) -> bool: return rng.randi_range(1, 6) == w):
			_t.main.seed_tray_rng(s)
			return
	fail("no seed for faces %s" % str(want))


## AoFS Orcs 3.6.1, Speed Debuff. The peer and the save mirror keep the separate penalties until a real move.
@warning_ignore("unused_parameter")
func test_speed_debuff_on_a_lone_model(seat: String, printed: String, cap: int, usual: float, penalty: int,
		test_parameters := [["H", "Swift", ADVANCE, 6.0, -2], ["O", "Slow", RUSH, 8.0, -4], ["G", "Swift", RUSH, 12.0, -4]]) -> void:
	await _table(seat, "aofs", "orcs", "Speed Debuff", [printed])
	RoundSpellHelper.record_utility_spell(_t.main, _seer, _spell, {"move_mod": -2, "rush_in": -4})
	if seat != "H":
		var wire: Array = SoloHarness.spell_mods_of(_t.main, _seer).duplicate(true)
		SoloHarness.receive_spell_records(_t.main, _seer, JSON.parse_string(JSON.stringify(wire)))
	_t.main.solo_rehydrate_spell_state()
	assert_int(_records()).is_equal(1)
	assert_bool(await _t.start(_seer)).override_failure_message(_said()).is_true()
	if seat == "H":
		await _t.shoot(_seer, _foe)
		assert_int(_records()).override_failure_message(_said()).is_equal(1)
		await _next_round()
	assert_float(_reach(cap)).override_failure_message(_said()).is_equal_approx(usual + penalty, 0.01)
	assert_float(await _drag(usual, cap)).override_failure_message(_said()).is_equal_approx(usual + penalty, 0.2)
	await _t.end(_seer)
	_t.main.solo_rehydrate_spell_state()
	assert_int(_records()).override_failure_message(_said()).is_equal(0)
	assert_int(_t.count("Speed Debuff: Seer moves %d\"" % penalty)).override_failure_message(_said()).is_equal(1)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(0)
	if seat == "H":
		await _next_round()
		assert_float(_reach(cap)).is_equal_approx(usual, 0.01)


func _give_speed(inches: int) -> void:
	RoundSpellHelper.record_utility_spell(_t.main, _seer, _spell, {"move_mod": inches, "rush_in": 2 * inches})
	_t.main.solo_rehydrate_spell_state()
	assert_int(_records()).is_equal(1)


func _still_due() -> void:
	assert_int(_records()).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("Speed Debuff: Seer moves")).override_failure_message(_said()).is_equal(0)


func _hold_shoot_step_and_end() -> void:
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_OFF)
	assert_int(CoreActivation.human_shot_mode(_t.main, _seer)).is_equal(AiDecision.Action.HOLD)
	# Drive the shot separately so the step lands before the table ends the activation.
	assert_bool(await CoreActivation.human_shoot(_t.main, _seer, _foe)).is_true()
	assert_bool(CoreActivation.hit_and_run(_t.main.solo_controller, _seer, true)).override_failure_message(_said()).is_true()
	assert_int(_seer.unit_properties.get("hit_and_run_round", -1)).override_failure_message(_said()).is_equal(1)
	assert_int(_seer.unit_properties.get("moved_round", -1)).is_equal(1)
	assert_bool(_seer.is_activated).override_failure_message(_said()).is_false()
	await _t.end(_seer)
	assert_bool(_seer.is_activated).override_failure_message(_said()).is_true()


func test_shock_speed_stays_after_hold_and_hit_and_run() -> void:
	await _table("H", "gff", "machine_cults", "Shock Speed", ["Hit & Run Shooter"])
	_give_speed(2)
	assert_bool(await _t.start(_seer)).is_true()
	assert_float(_reach(ADVANCE)).is_equal_approx(8.0, 0.01)
	await _hold_shoot_step_and_end()
	assert_int(_records()).override_failure_message(_said()).is_equal(1)
	assert_int(_consumed()).is_equal(0)
	await _next_round()
	assert_float(_reach(ADVANCE)).override_failure_message(_said()).is_equal_approx(8.0, 0.01)
	assert_float(await _drag(8.0, ADVANCE)).is_equal_approx(8.0, 0.2)
	await _t.end(_seer)
	assert_int(_records()).is_equal(0)
	assert_int(_consumed()).is_equal(1)


func test_speed_debuff_stays_after_hold_and_hit_and_run() -> void:
	await _table("H", "gff", "machine_cults", "Speed Debuff", ["Hit & Run Shooter"])
	_give_speed(-2)
	assert_bool(await _t.start(_seer)).is_true()
	await _hold_shoot_step_and_end()
	_still_due()
	await _next_round()
	assert_float(_reach(ADVANCE)).override_failure_message(_said()).is_equal_approx(4.0, 0.01)
	assert_float(await _drag(6.0, ADVANCE)).is_equal_approx(4.0, 0.2)
	await _t.end(_seer)
	assert_int(_records()).override_failure_message(_said()).is_equal(0)
	assert_int(_t.count("Speed Debuff: Seer moves -2\"")).override_failure_message(_said()).is_equal(1)


@warning_ignore("unused_parameter")
func test_second_wind_holds_without_spending_speed(spell: String, inches: int,
		test_parameters := [["Speed Debuff", -2], ["Shock Speed", 2]]) -> void:
	await _table("H", "gff", "human_inquisition", spell, ["Inquisitorial Agent"])
	_t.unit("gff", 1, "Waiting", 1, 3, -16.0, 10.0)
	_foe.is_activated = true
	assert_bool(await _t.start(_seer)).is_true()
	assert_float(await _drag(3.0, ADVANCE)).is_equal_approx(3.0, 0.2)
	await _t.end(_seer)
	_give_speed(inches)
	_t.main.solo_begin_second_wind(_seer)
	await _t.runner.simulate_frames(3)
	for card in _t.main.find_children("*", "CanvasLayer", true, false):
		if card is PromptCard and not card.is_queued_for_deletion():
			card.resolve(true)
			break
	await _t.runner.simulate_frames(10)
	assert_bool(_seer.is_activated).override_failure_message(_said()).is_false()
	assert_bool(await _t.start(_seer)).is_true()
	await _t.end(_seer)
	assert_bool(_seer.is_activated).is_true()
	_still_due()
	assert_int(_consumed()).is_equal(0)


func test_shock_speed_is_spent_on_a_rush() -> void:
	await _table("H", "gff", "human_defense_force", "Shock Speed")
	await _start_and_cast()
	assert_float(await _drag(16.0, RUSH)).override_failure_message(_said()).is_equal_approx(16.0, 0.2)
	await _t.end(_seer)
	assert_int(_records()).override_failure_message(_said()).is_equal(0)
	assert_int(_consumed()).override_failure_message(_said()).is_equal(1)
