extends GdUnitTestSuite

const RollLog := preload("res://test/support/roll_log_facade.gd")
## The target of an attack leaves the table by another hand while the attacker's activation is open: it falls, its unit is deleted or it
## goes aboard a transport. Then it is neither shot nor charged from the core's older board, and the activation can still end.
## Real: main.tscn, Start, the attack doors, the wounds card, the frames of the other table.

const INCH := 0.0254
const GUEST := 2
const STOPS := "The table has changed."
const NOBODY := "Mine has left the table and attacks nobody."
const TEST := "Mine takes one Dangerous terrain test"

var _t: SkirmishTable
var _mine: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main) and _t.net != null:
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


## Mine with a 24" rifle, or a `blade`, and `rule` of a faction, at 0, the enemy's two models `at_in` inches away. This player is on turn and pressed Activate.
func _table(seat: String, at_in: float, sys := "gf", blade := false, rule := ["", "robot_legions"]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.seat_guest(20.0)
		_t.main.object_manager._network_manager = _t.net
	SoloHarness.instant(_t.main)
	_t.main.opr_army_manager.current_round = 2
	_mine = _t.unit(sys, 1, "Mine", 1, 3, 0.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []} if blade else {},
		[rule[0]] if rule[0] != "" else [])
	_mine.unit_properties["faction_folder"] = rule[1]
	_foe = _t.unit(sys, 2, "Foe", 2, 3, at_in, 0.0)
	for u: GameUnit in [_mine, _foe]:
		for m: ModelInstance in u.models:
			m.node.reparent(_t.main.object_manager)
	await _t.runner.simulate_frames(3)


func _start() -> void:
	assert_bool(await _t.start(_mine)).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_true()


func _frame(method: String, args: Array) -> void:
	_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": method, "a": args}, _t.net.table_number.wire()))


## The wounds card sets model `i` of `unit` to `left` wounds; 0 takes it off, more brings a fallen one back.
func _wounds(unit: GameUnit, i: int, left: int) -> void:
	var m: ModelInstance = unit.models[i]
	if _t.net != null:
		_frame("sync_model_wounds", [unit.unit_id, i, left, left > 0])
	elif left > 0 and not m.is_alive:
		_t.main.radial_menu_controller._revive_single_model(m, unit)
	else:
		m.wounds_current = left
		m.is_alive = left > 0
		_t.main.radial_menu_controller._on_wounds_changed(m, left)


func _gone(how: String, unit := _foe) -> void:
	match how:
		"dead":
			for i in unit.models.size():
				_wounds(unit, i, 0)
		"deleted": _t.main.radial_menu_controller._delete_unit({"game_unit": unit})
		"aboard": unit.unit_properties["embarked_in"] = "a transport"
	await _t.runner.simulate_frames(3)


func _session() -> Dictionary:
	return CoreActivation._sessions.get(_mine.unit_id, {})


## After a cast or a die the board stays as measured, but a target that has left the table is not attacked from it. End stays open.
func test_a_target_that_is_gone_is_not_attacked(seat: String, how: String, melee: bool, measured: String, test_parameters := [
	["S", "dead", false, "cast"], ["O", "dead", false, "cast"], ["H", "deleted", false, "cast"], ["H", "aboard", false, "cast"],
	["S", "dead", true, "cast"], ["O", "dead", true, "cast"], ["H", "deleted", true, "cast"], ["H", "aboard", true, "cast"],
	["H", "dead", false, "dice"], ["H", "aboard", true, "dice"], ["H", "dead", false, ""]]) -> void:
	await _table(seat, 10.0)
	await _start()
	if not measured.is_empty():
		_session()[measured] = true
	await _gone(how)
	await _t.main._run_human_attack(_mine, _foe, melee)
	await _t.runner.simulate_frames(3)
	assert_int(_t.count(STOPS)).override_failure_message("%s: %s" % [how, _t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_int(int(_mine.unit_properties.get("fought_round", -1))).is_equal(-1)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).override_failure_message("the activation closed").is_true()
	await _t.end(_mine)
	assert_int(_t.count("Mine activated")).override_failure_message("End was held up: %s" % [_t.lines]).is_equal(1)


## One volley at two units: when one of them is gone, nothing is thrown at either.
func test_a_volley_at_two_units_stops_when_one_is_gone() -> void:
	await _table("H", 10.0)
	var other := _t.unit("gf", 2, "Other", 1, 3, 10.0, 8.0)
	await _start()
	_session()["cast"] = true
	await _gone("dead")
	assert_bool(await CoreActivation.human_shoot_split(_t.main, _mine, other, _foe, ["Rifle"])).is_true()
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).is_true()


## Until `over`, 20 seconds at most.
func _until(what: String, over: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not over.call() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(over.call()).override_failure_message("%s: %s" % [what, _t.lines]).is_true()


## The lines that name the hits of an attack: "Mine fires Rifle at Foe — 1 hit".
func _attack_dice() -> int:
	return _t.lines.filter(func(l: String) -> bool: return (l.begins_with("Mine fires") or l.begins_with("Mine strikes")) and l.contains(" hit")).size()


## A throw outside instant mode rolls for 30 frames, time enough for the other player, then every die shows a six. Answers the throws made
## so far; laying the faces down says "started" too and is none. The throws with the numbers `ones` show ones.
func _sixes(ones := []) -> Array:
	var tray: DiceTray = _t.main.dice_roller_control
	var throws := [0]
	var laying := [false]
	tray.roll_started.connect(func() -> void:
		if laying[0]:
			return
		throws[0] += 1
		for _i in 30:
			await get_tree().process_frame
		if is_instance_valid(tray):
			laying[0] = true
			RollLog.lay(_t.main, range(tray.dice_count).map(func(_i: int) -> int: return 1 if throws[0] in ones else 6))
			laying[0] = false)
	return throws


## Nothing was thrown at the target and the refusal came once. `tests` = the Dangerous terrain tests by then.
func _assert_refused(tests := 0) -> void:
	await _t.runner.simulate_frames(5)
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_attack_dice()).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_int(int(_mine.unit_properties.get("fought_round", -1))).is_equal(-1)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).is_true()
	assert_bool(CoreActivation.ground_tested(_mine)).is_equal(tests > 0)


## The same, and End closes the activation.
func _assert_stopped(tests := 0) -> void:
	await _assert_refused(tests)
	SoloHarness.instant(_t.main)
	await _t.end(_mine)
	assert_int(_t.count("Mine activated")).override_failure_message("End was held up: %s" % [_t.lines]).is_equal(1)
	assert_int(_t.count(TEST)).override_failure_message("%s" % [_t.lines]).is_equal(tests)


func _attack(door: String, other: GameUnit) -> void:
	match door:
		"shot": SoloHarness.fire(_t.main, _mine, _foe)
		"split": CoreActivation.human_shoot_split(_t.main, _mine, other, _foe, ["Pistol"])
		"charge": SoloHarness.human_charge(_t.main, _mine, _foe)


## The other player takes the target off while the dice of the attacker's Dangerous terrain test roll, which come before its attack. The
## test is taken, once, and nobody is attacked.
func test_a_target_that_goes_during_the_ground_test_is_not_attacked(seat: String, door: String, test_parameters := [
	["H", "shot"], ["H", "split"], ["H", "charge"], ["O", "charge"]]) -> void:
	await _table(seat, 10.0, "gf", door == "charge")
	var other: GameUnit = _t.unit("gf", 2, "Other", 1, 3, 10.0, 8.0) if door == "split" else null
	if door == "split":
		_second_gun()
	SoloHarness.instant(_t.main, false)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(4.5 * INCH, 0.0, -1.5 * INCH) if door == "charge" else Vector3(1.5 * INCH, 0.0, 1.5 * INCH))] = TerrainRules.TerrainType.DANGEROUS
	await _start()
	if door == "charge":
		await _t.walk(_mine, 10.0 - 1.26, 0.0, CoreActivation.CAP_CHARGE)
	else:
		await _t.walk(_mine, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	_sixes()
	_attack(door, other)
	await _until("fixture: no test rolls", func() -> bool: return _t.count(TEST) == 1)
	await _gone("dead")
	await _until("no refusal", func() -> bool: return _t.count(STOPS) > 0 or _attack_dice() > 0)
	await _assert_stopped(1)


func _second_gun() -> void:
	var opr := _mine.source_data as OPRApiClient.OPRUnit
	var gun := OPRApiClient.OPRWeapon.new()
	gun.name = "Pistol"
	gun.range_value = 24
	gun.attacks = 1
	opr.weapons.append(gun)


## A table where Mine's attack is declared and its stage card waits. Before the die of a breath no card is shown: there the throw before it
## is still on the tray. Answers the throws, as `_sixes`.
func _on_its_card(door: String) -> Array:
	var breath := door == "breath"
	await _table("H", {"charge": 1.5, "breath": 5.0}.get(door, 10.0), "gf", door == "charge", ["Breath Attack", "alien_hives"] if breath else ["", "robot_legions"])
	var other: GameUnit = _t.unit("gf", 2, "Other", 1, 3, 10.0, 8.0) if door == "split" else null
	if door == "split":
		_second_gun()
	SoloHarness.instant(_t.main, false)
	await _start()
	if door == "charge":
		await _t.walk(_mine, 0.24, 0.0, CoreActivation.CAP_CHARGE)
	var stage: CombatStage = _t.main.combat_stage
	_t.main._solo_tray_busy = breath
	stage.force_for_tests = not breath
	if not breath:
		stage.toggle_pause()
	var throws := _sixes()
	assert_bool(CoreActivation.can_cancel(_mine.unit_id)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	_attack("shot" if breath else door, other)
	await _t.runner.simulate_frames(60)
	assert_bool(_attacking()).override_failure_message("fixture: the card does not wait: %s" % [_t.lines]).is_true()
	assert_int(throws[0]).override_failure_message("fixture: the card does not wait: %s" % [_t.lines]).is_equal(0)
	return throws


## The card closes, or the tray is free, and the attack goes on until it stops or its first die has been thrown.
func _card_goes_on() -> void:
	var stage: CombatStage = _t.main.combat_stage
	_t.main._solo_tray_busy = false
	if stage.force_for_tests:
		stage.toggle_pause()
		stage.skip()
	await _until("the attack neither stops nor strikes", func() -> bool: return not _attacking() or _attack_dice() > 0)
	stage.force_for_tests = false
	await _t.runner.simulate_frames(5)


func _attacking() -> bool:
	return CoreActivation._shooting != null or CoreActivation._charging != null


## The attack is declared on the stage card and the players still read it when the target goes. No die was thrown, so the activation can
## still be cancelled, as before the declaration.
func test_a_target_that_goes_during_the_declaration_is_not_attacked(door: String, cancel: bool, test_parameters := [
	["shot", false], ["split", false], ["charge", false], ["shot", true], ["charge", true]]) -> void:
	var throws := await _on_its_card(door)
	await _gone("dead")
	await _card_goes_on()
	assert_int(throws[0]).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_bool(CoreActivation.can_cancel(_mine.unit_id)).override_failure_message("no Cancel any more: %s" % [_t.lines]).is_true()
	if not cancel:
		await _assert_stopped()
		return
	await _assert_refused()
	CoreActivation.cancel(_t.main, _mine)
	await _t.runner.simulate_frames(5)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).is_false()
	assert_bool(_mine.is_activated).is_false()
	assert_float(_mine.models[0].node.global_position.x).override_failure_message("not back at its start").is_equal_approx(0.0, 0.001)


## The attacker's last model is taken off, before the attack from the board of its last cast or while the card is up. Nobody attacks: one
## line says so, with its name.
func test_an_attacker_that_has_gone_attacks_nobody(door: String, on_the_card: bool, test_parameters := [
	["shot", false], ["charge", false], ["shot", true], ["charge", true]]) -> void:
	var throws := [0]
	if on_the_card:
		throws = await _on_its_card(door)
		await _gone("dead", _mine)
		await _card_goes_on()
	else:
		await _table("H", 1.5 if door == "charge" else 10.0, "gf", door == "charge")
		await _start()
		_session()["cast"] = true
		await _gone("dead", _mine)
		if door == "charge":
			await CoreActivation.human_charge(_t.main, _mine, _foe)
		else:
			await CoreActivation.human_shoot(_t.main, _mine, _foe)
	assert_int(_t.count(NOBODY)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(throws[0]).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(_attack_dice()).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_int(int(_mine.unit_properties.get("fought_round", -1))).is_equal(-1)
	assert_int(_foe.models[0].wounds_current).is_equal(3)
	assert_bool(_attacking()).is_false()


## The attacker presses Cancel while its card is up: no die is thrown, also none of a rule that comes before the attack, the unit stands at
## its start, and the log has Cancel's own line alone.
func test_an_attack_that_is_cancelled_on_its_card_throws_nothing(door: String, test_parameters := [["shot"], ["charge"], ["breath"]]) -> void:
	var throws := await _on_its_card(door)
	CoreActivation.cancel(_t.main, _mine)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).override_failure_message("fixture: no Cancel: %s" % [_t.lines]).is_false()
	await _card_goes_on()
	assert_int(throws[0]).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(_t.count(STOPS) + _t.count("Mine's action is cut short")).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_bool(_mine.is_activated).is_false()
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_int(int(_mine.unit_properties.get("fought_round", -1))).is_equal(-1)
	assert_float(_mine.models[0].node.global_position.x).override_failure_message("not back at its start").is_equal_approx(0.0, 0.001)
	assert_bool(_attacking()).is_false()


## The first die of the attack waits until the throw before it has left the tray, and the target goes meanwhile.
func test_a_target_that_goes_while_the_tray_is_taken_is_not_attacked(door: String, test_parameters := [["shot"], ["charge"]]) -> void:
	await _table("H", 1.5 if door == "charge" else 10.0, "gf", door == "charge")
	SoloHarness.instant(_t.main, false)
	await _start()
	if door == "charge":
		await _t.walk(_mine, 0.24, 0.0, CoreActivation.CAP_CHARGE)
	_t.main._solo_tray_busy = true
	var throws := _sixes()
	_attack(door, null)
	await _t.runner.simulate_frames(120)
	assert_int(throws[0]).override_failure_message("fixture: the throw does not wait: %s" % [_t.lines]).is_equal(0)
	assert_bool(_attacking()).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	await _gone("dead")
	_t.main._solo_tray_busy = false
	await _until("the attack neither stops nor strikes", func() -> bool: return not _attacking() or _attack_dice() > 0)
	assert_int(throws[0]).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_bool(CoreActivation.can_cancel(_mine.unit_id)).override_failure_message("no Cancel any more: %s" % [_t.lines]).is_true()
	await _assert_stopped()


## The charged unit strikes first and its player is just coming back, so the strike waits for their seat. The unit goes meanwhile: they are
## not asked for its dice.
func test_a_target_that_goes_while_its_players_seat_is_waited_for_is_not_attacked() -> void:
	await _table("O", 1.5, "gf", true)
	((_foe.source_data as OPRApiClient.OPRUnit).weapons[0] as OPRApiClient.OPRWeapon).range_value = 0
	((_foe.source_data as OPRApiClient.OPRUnit).weapons[0] as OPRApiClient.OPRWeapon).special_rules.assign(["Counter"])
	await _start()
	await _t.walk(_mine, 0.24, 0.0, CoreActivation.CAP_CHARGE)
	var asked := func() -> Array: return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll").map(func(f: Dictionary) -> Dictionary: return f.p)
	_attack("charge", null)
	await _until("fixture: they are not asked whether the unit strikes", func() -> bool: return not asked.call().is_empty())
	_t.answer_owner(int(asked.call()[0].req), [asked.call()[0].get("ask", {}).get("choice", {}).get("options", [""])[0]])
	_t.net.peer_to_slot.erase(GUEST)
	await _t.runner.simulate_frames(30)
	assert_int(asked.call().size()).override_failure_message("fixture: nobody waits for the seat: %s" % [asked.call()]).is_equal(1)
	assert_bool(_attacking()).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	await _gone("deleted")
	_t.net.peer_to_slot[GUEST] = 2
	await _until("the attack neither stops nor asks", func() -> bool: return not _attacking() or asked.call().size() > 1)
	assert_int(asked.call().size()).override_failure_message("the guest is asked for dice: %s" % [asked.call()]).is_equal(1)
	await _assert_stopped()


## The charger's rule heals a friend before the first blow, and the target goes while that die rolls. It is no blow: the friend is healed,
## once, nobody is struck, and the activation goes on. It ends, or charges the `next` enemy, also after a spell, when the core reads a new board.
func test_a_target_that_goes_during_a_healing_die_is_not_attacked(next: String, test_parameters := [["none"], ["enemy"], ["enemy after a spell"]]) -> void:
	await _table("H", 1.5, "aof", true, ["Mend", "saurians"])
	var friend: ModelInstance = _t.unit("aof", 1, "Friend", 1, 6, -2.0, 0.0).models[0]
	friend.wounds_current = 1
	var other := _t.unit("aof", 2, "Other", 1, 3, 0.24, -1.5)
	SoloHarness.instant(_t.main, false)
	await _start()
	await _t.walk(_mine, 0.24, 0.0, CoreActivation.CAP_CHARGE)
	var throws := _sixes()
	_attack("charge", null)
	await _until("fixture: no healing die rolls", func() -> bool: return throws[0] == 1)
	assert_int(friend.wounds_current).override_failure_message("fixture: %s" % [_t.lines]).is_equal(1)
	await _gone("dead")
	await _until("no refusal", func() -> bool: return _t.count(STOPS) > 0 or _attack_dice() > 0)
	if next == "none":
		await _assert_stopped()
	else:
		await _assert_refused()
		_session()["cast"] = next == "enemy after a spell"
		SoloHarness.instant(_t.main)
		await SoloHarness.human_charge(_t.main, _mine, other)
		assert_int(_attack_dice()).override_failure_message("the next charge does not strike: %s" % [_t.lines]).is_greater(0)
	assert_int(_t.count("Mend: Mine heals")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(friend.wounds_current).override_failure_message("%s" % [_t.lines]).is_equal(4)
	# the healing die alone is thrown at 1+
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.ends_with("(1+)")).size()).override_failure_message("%s" % [_t.lines]).is_equal(1)


## The shooter's rule moves an enemy before the shot, and the target goes while the player still drags that enemy. Where it was put stands:
## the shot at it afterwards asks for no second place and wounds it there.
func test_an_enemy_moved_before_a_stopped_shot_is_moved_once() -> void:
	await _table("H", 22.0, "gf", false, ["Mind Control", "jackals"])
	var other := _t.unit("gf", 2, "Other", 1, 3, 10.0, 8.0)
	var node: Node3D = other.models[0].node
	SoloHarness.instant(_t.main, false)
	await _start()
	var throws := _sixes([1, 3])
	_attack("shot", null)
	await _until("fixture: no enemy to move", func() -> bool: return not CoreActivation.push_pick.is_empty())
	await _gone("dead")
	var from := node.global_position
	node.global_position += Vector3(0.0, 0.0, 4.0 * INCH)
	await SoloHarness.drop(_t.main, [{"node": node, "inches": 4.0, "from_raw": from, "path": PackedVector2Array([
		Vector2(from.x, from.z), Vector2(from.x, from.z + 4.0 * INCH)])}])
	await _until("no refusal", func() -> bool: return _t.count(STOPS) > 0 or _attack_dice() > 0)
	await _assert_refused()
	assert_float(node.global_position.z / INCH).override_failure_message("fixture: %s" % [_t.lines]).is_equal_approx(12.0, 0.05)
	SoloHarness.auto_saves(_t.main)
	SoloHarness.fire(_t.main, _mine, other)
	await _until("the shot does not land", func() -> bool: return _mine.is_activated or not CoreActivation.push_pick.is_empty())
	assert_bool(CoreActivation.skip_push_pick()).override_failure_message("asked for a second place: %s" % [_t.lines]).is_false()
	assert_float(node.global_position.z / INCH).override_failure_message("%s" % [_t.lines]).is_equal_approx(12.0, 0.05)
	assert_int(_t.count("Mind Control: Other fails the morale test")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(throws[0]).override_failure_message("%s" % [_t.lines]).is_equal(3)
	assert_bool(other.is_shaken).is_true()
	assert_int(other.models[0].wounds_current).override_failure_message("the wound was lost: %s" % [_t.lines]).is_equal(2)


## A model jumps down on its way to the shot, and the target goes while the dice of the jump roll: they stand, and End does not ask again.
## Nor does a shot at the `next` enemy, which lands. If that one's first model is taken `off` under the new saves, the wound on it goes with
## it, and one line says so, the jump counted again or not.
func test_a_jump_before_a_stopped_shot_is_rolled_once(next: bool, off: bool, test_parameters := [[false, false], [true, false], [true, true]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	SoloHarness.generated_board(_t.main, 7, "")
	var l := SkirmishTable.ledge(7, 6.0)
	_mine = _t.unit("gff", 1, "Mine", 1, 6, 0.0, 0.0)
	_foe = _t.unit("gff", 2, "Foe", 1, 3, 0.0, 0.0)
	_mine.models[0].node.global_position = l[0]
	_foe.models[0].node.global_position = l[1] + Vector3(3.0 * INCH, 0.0, 0.0)
	var other := _t.unit("gff", 2, "Other", 2, 12, 0.0, 0.0)
	for i in 2:
		other.models[i].node.global_position = l[1] + Vector3(3.0 * INCH, 0.0, [1.3, -1.3][i] * INCH)
	other.models[0].wounds_current = 11   # the wounded one takes the next wound
	SoloHarness.instant(_t.main, false)
	await _start()
	assert_bool(await _t.drop(_mine.models[0], l[1], 3.0)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	var throws := _sixes([3])
	SoloHarness.fire(_t.main, _mine, _foe)
	await _until("fixture: no jump rolls", func() -> bool: return throws[0] == 1)
	await _gone("dead")
	await _until("no refusal", func() -> bool: return _t.count(STOPS) > 0 or _attack_dice() > 0)
	assert_int(_t.count("Jump: Mine model")).override_failure_message("fixture: %s" % [_t.lines]).is_equal(1)
	if next:
		await _assert_refused()
		SoloHarness.auto_saves(_t.main)
		SoloHarness.fire(_t.main, _mine, other)
		await _until("fixture: no saves roll", func() -> bool: return throws[0] == 3)
		if off:
			_wounds(other, 0, 0)
		await _until("the shot does not land", func() -> bool:
			SoloHarness.wound_pick(_t.main, other, 0)
			return _mine.is_activated)
		assert_int(throws[0]).override_failure_message("%s" % [_t.lines]).is_equal(3)
		assert_array(other.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)) \
			.override_failure_message("%s" % [_t.lines]).is_equal([0 if off else 10, 12])
		assert_int(_t.count("Other: a model left the table under the dice")).override_failure_message("%s" % [_t.lines]).is_equal(1 if off else 0)
	else:
		await _assert_stopped()
		assert_int(throws[0]).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_t.count("Jump: Mine model")).override_failure_message("%s" % [_t.lines]).is_equal(1)


## A block of one rank, by the rules that move it as one body.
func _block(unit: GameUnit) -> void:
	_t.need_epoch(201)
	unit.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	_t.main.opr_army_manager.form_regiment(unit)


## The target is deleted while dice of the attack are out: throw 1 hits, throw 2 is the saves, online asked of its player, 3 and 4 the same for
## the second target of a split volley. The attack ends, nobody comes back, the wounds go with the unit and `Other` takes its own.
func test_a_target_deleted_under_the_dice_ends_the_attack(seat: String, door: String, block: bool, throw: int, test_parameters := [
	["H", "shot", true, 1], ["H", "shot", true, 2], ["O", "shot", true, 1], ["O", "shot", true, 2], ["S", "shot", false, 2],
	["H", "split", true, 4], ["O", "split", true, 2], ["O", "split", true, 4], ["H", "split", false, 2],
	["H", "charge", true, 2], ["O", "charge", true, 2], ["H", "charge", false, 2]]) -> void:
	var sys := "aofr" if block else "gf"
	await _table(seat, 1.5 if door == "charge" else 10.0, sys, door == "charge")
	var other: GameUnit = _t.unit(sys, 2, "Other", 1, 3, 10.0, 8.0) if door == "split" else null
	if door == "split":
		_second_gun()
	if block:
		_block(_mine)
		_block(_foe)
	SoloHarness.instant(_t.main, false)
	await _start()
	if door == "charge" and not block:
		await _t.walk(_mine, 0.24, 0.0, CoreActivation.CAP_CHARGE)
	var throws := _sixes([] if seat == "O" else [2, 4])   # every save fails
	_attack(door, other)
	var answered := [0]
	var play := func() -> void:   # the other player's dice show ones, and Mine steps back by itself after a melee
		if answered[0] < _asked().size():
			var ask: Dictionary = _asked()[answered[0]].p
			answered[0] += 1
			_t.answer_owner(int(ask.req), range(int(ask.count)).map(func(_i: int) -> int: return 1))
		CoreActivation.finish_replace_pick(false)
	await _until("fixture: throw %d is not out" % throw, func() -> bool:
		if throws[0] + _asked().size() >= throw:
			return true
		play.call()
		return false)
	assert_bool(_attacking()).override_failure_message("fixture: the attack is over: %s" % [_t.lines]).is_true()
	if seat == "O":
		_frame("sync_unit_delete", [_foe.unit_id])
	else:
		await _gone("deleted")
	assert_int(_foe.get_alive_count()).override_failure_message("fixture: the unit is still there").is_equal(0)
	await _until("the attack hangs", func() -> bool:
		play.call()
		return not _attacking())
	await _t.runner.simulate_frames(5)
	if door == "split":
		await _t.end(_mine)
	assert_int(_t.count("Mine activated")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_foe.get_alive_count()).override_failure_message("a model came back: %s" % [_t.lines]).is_equal(0)
	assert_int(_t.count("Foe: a model left the table under the dice")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	if other != null:
		assert_int(other.models[0].wounds_current).override_failure_message("%s" % [_t.lines]).is_equal(2)


## What the other player was asked to roll so far.
func _asked() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll") if _t.net != null else []


## The same at the table of the unit's player: the card for its saves stays, its answer goes out, and so does the one to the next question.
func test_who_deletes_a_unit_still_answers_for_it(block: bool, test_parameters := [[false], [true]]) -> void:
	await _table("O", 10.0, "aofr" if block else "gf")
	if block:
		_block(_mine)
	SoloHarness.instant(_t.main, false)
	SoloHarness.auto_saves(_t.main, false)
	_sixes()
	var question := {"rs": "guest", "unit": _mine.unit_id, "count": 1, "target": 4}
	var answers := func() -> int: return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result").size()
	SoloHarness.owner_request_roll(_t.main, question.merged({"req": 7, "kind": "save", "purpose": "Mine saves",
			"ask": {"weapon": "Rifle", "defense": 4, "ap": 0, "striker": "Foe"}}), GUEST)
	await _until("fixture: no card for the saves", func() -> bool: return _cards().size() == 1)
	await _gone("deleted", _mine)
	assert_int(_mine.get_alive_count()).override_failure_message("fixture: the unit is still there").is_equal(0)
	assert_int(_cards().size()).override_failure_message("the card closed").is_equal(1)
	_cards()[0].resolve(true)
	await _until("the saves were not answered", func() -> bool: return answers.call() == 1)
	SoloHarness.owner_request_roll(_t.main, question.merged({"req": 8, "kind": "morale", "purpose": "Mine tests morale"}), GUEST)
	await _until("the morale test was not answered", func() -> bool: return answers.call() == 2)


func _cards() -> Array:
	return _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())
