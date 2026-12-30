extends GdUnitTestSuite
## An attack puts its losses on the wounds its board has. A wound that a hand changes meanwhile was lost, came back or landed on another
## figure. So the press is refused, for every unit, with one sentence, at every table that knows of the attack, and goes again after it.
## Real: main.tscn, Start, the shot, the wounds card and its keys, the menu's verbs, Delete and Ctrl+Z, the other table's frames.

const Hand := preload("res://test/support/hand_wounds_facade.gd")
const WAIT := "Wounds can be changed by hand once this attack is done."
const TOUGH := 18   # the hits never bring the unit to half: no morale test follows
const GUEST := 2

var t: SkirmishTable
var shooter: GameUnit
var foe: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()
	t = null


## This player's shooter with two guns and the other player's `foe` of `models` models. "O" with `host` false: a guest shoots at the host's unit.
func _table(seat: String, models := 3, tough := TOUGH, block := false, host := true, apart := 14.0) -> void:
	t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		t.seat_guest(20.0)
		t.net.is_host = host
		if not host:
			t.net.peer_to_slot = {1: 2, 2: 2}
	t.main.opr_army_manager.current_round = 2
	shooter = t.unit("gff", 1, "Leader", 1, 3, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	shooter.unit_properties["quality"] = 2
	var gun := OPRApiClient.OPRWeapon.new()
	gun.name = "Pistol"
	gun.range_value = 24
	gun.attacks = 1
	(shooter.source_data as OPRApiClient.OPRUnit).weapons.append(gun)
	foe = t.unit("aofr" if block else "gff", 2, "Enemy", models, tough, apart - 6.0, 0)
	if block:
		t.need_epoch(201)
		foe.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
		t.main.opr_army_manager.form_regiment(foe)
	t.unit("gff", 1, "Second", 1, 1, -6, 8)
	await t.runner.simulate_frames(3)


func _radial() -> RadialMenuController:
	return t.main.radial_menu_controller


func _verb(id: String, context := {}) -> void:
	_radial().radial_menu.action_selected.emit(id, context)


## Opens the wounds card on `unit` and presses `button`.
func _press(button: String, unit := foe) -> void:
	_radial().card_open_wounds(unit)
	var card: WoundsDialog = _radial().wounds_dialog
	(card.get(button) as Button).pressed.emit()
	card.close()


func _key(code: Key, ctrl := false, echo := false) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.ctrl_pressed = ctrl
	key.pressed = true
	key.echo = echo
	t.main.get_viewport().push_input(key)


func _wounds(unit := foe) -> Array:
	return unit.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)


func _lost(unit := foe) -> int:
	return unit.models.reduce(func(sum: int, m: ModelInstance) -> int: return sum + m.wounds_max - (m.wounds_current if m.is_alive else 0), 0)


func _says_wait() -> bool:
	return t.main.get_node("UI").get_children().any(func(c: Node) -> bool: return c is Label and c.visible and c.text == WAIT)


## `press` changes nothing on the foe and says why.
func _assert_refused(name: String, press: Callable) -> void:
	t.main._show_toast("")
	var before := _wounds()
	press.call()
	assert_array(_wounds()).override_failure_message("%s went through: %s, before %s" % [name, _wounds(), before]).is_equal(before)
	assert_bool(_says_wait()).override_failure_message("%s: nobody says why" % name).is_true()


## `press` goes through, without the sentence.
func _assert_open(name: String, press: Callable) -> void:
	t.main._show_toast("")
	var before := _wounds()
	press.call()
	assert_array(_wounds()).override_failure_message("%s: the press is still refused" % name).is_not_equal(before)
	assert_bool(_says_wait()).override_failure_message("%s: it says to wait" % name).is_false()


func _asked() -> Array:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll")


func _until(what: String, over: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not over.call() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(over.call()).override_failure_message("%s: %s" % [what, t.lines]).is_true()


## Shoots; at every question to the foe's player `at_question` is called first, then every die shows a one.
func _shoot(at_question := Callable()) -> int:
	await t.start(shooter)
	SoloHarness.fire(t.main, shooter, foe)
	var answered := [0]
	var saves := [0]
	await _until("the shot hangs", func() -> bool:
		if answered[0] < _asked().size():
			var ask: Dictionary = _asked()[answered[0]].p
			answered[0] += 1
			if at_question.is_valid():
				at_question.call()
			if ask.get("kind") == "defense":
				saves[0] += int(ask.count)
			SoloHarness.owner_roll_result(t.main, int(ask.req), range(int(ask.count)).map(func(_i: int) -> int: return 1))
		return shooter.is_activated)
	assert_int(saves[0]).override_failure_message("fixture: nothing hit: %s" % [t.lines]).is_greater(0)
	return saves[0]


## Every press there is, at each question for saves: before the first landing and between two. What lands is the shot alone, and
## afterwards the hand is free again. One figure had fallen before, and Ctrl+Z and Ctrl+Y have a wound of a block to change.
func test_no_press_changes_wounds_under_a_shot(kind: String, test_parameters := [["loose"], ["block"], ["pool"]]) -> void:
	await _table("O", 10 if kind == "pool" else 4, 1 if kind == "pool" else TOUGH, kind != "loose", false)
	match kind:
		"loose": _press("kill_button")
		"block": t.main.opr_army_manager.apply_regiment_wounds(t.main.opr_army_manager.regiments[foe.unit_id], TOUGH)
		"pool":
			for i in 2:
				_press("minus_button")
			_key(KEY_Z, true)
	assert_int(foe.get_alive_count()).override_failure_message("fixture: %s" % [_wounds()]).is_equal(9 if kind == "pool" else 3)
	var before := _lost()
	var dead: ModelInstance = foe.models.filter(func(m: ModelInstance) -> bool: return not m.is_alive)[0]
	var alive: ModelInstance = foe.get_alive_models()[0]
	var presses := {
		"minus": _press.bind("minus_button"), "plus": _press.bind("plus_button"), "heal full": _press.bind("heal_full_button"),
		"kill": _press.bind("kill_button"),
		"the minus key": func() -> void:
			_radial().card_open_wounds(foe)
			_key(KEY_MINUS)
			_radial().wounds_dialog.close(),
		"revive on the unit card": func() -> void: _radial().card_revive(foe),
		"revive all": _verb.bind("revive_unit_dead", {"revive_unit": foe, "game_unit": foe}),
		"revive one": _verb.bind("revive_dead", {"revive_unit": foe, "revive_model": dead, "game_unit": foe}),
		"revive the selected": _verb.bind("revive_selected", {"selection_dead": [dead.node], "revive_unit": foe, "game_unit": foe}),
		"return from the tray": _verb.bind("return_unit_%s" % foe.unit_id),
	}
	if kind == "loose":
		presses["remove"] = _verb.bind("delete_model", {"model_instance": alive, "game_unit": foe})
		presses["delete the unit"] = _verb.bind("delete_unit", {"game_unit": foe})
		presses["the Delete key"] = func() -> void:
			var picked: Array[Node3D] = [alive.node]
			_radial().delete_objects(picked)
	else:
		presses["revive the fallen"] = _verb.bind("revive_fallen", {"game_unit": foe, "regiment_tray": t.main.opr_army_manager.regiments[foe.unit_id].tray})
	if kind == "pool":
		presses["Ctrl+Z"] = _key.bind(KEY_Z, true)
		presses["Ctrl+Y"] = _key.bind(KEY_Y, true)
	var rounds := [0]
	var hits: int = await _shoot(func() -> void:
		rounds[0] += 1
		for name: String in presses:
			# a plus that is grey on a whole figure cannot be pressed
			if not (name in ["plus", "heal full"] and kind != "pool" and foe.get_alive_models()[0].wounds_current == TOUGH):
				_assert_refused(name, presses[name]))
	assert_int(_lost()).override_failure_message("not what the shot did: %s %s" % [_wounds(), t.lines]).is_equal(before + hits)
	assert_bool(dead.is_alive).override_failure_message("the fallen figure is back").is_false()
	_assert_open("after the shot", _press.bind("minus_button"))
	assert_int(_lost()).is_equal(before + hits + 1)


## A key that is held down while the sentence stands: nothing waits for the end of the attack.
func test_a_held_key_changes_nothing_later() -> void:
	await _table("O", 3, TOUGH, false, false)
	var hits: int = await _shoot(func() -> void:
		_radial().card_open_wounds(foe)
		for i in 10:
			_key(KEY_MINUS, false, i > 0)
		_radial().wounds_dialog.close())
	await t.runner.simulate_frames(30)
	assert_int(_lost()).override_failure_message("%s" % [_wounds()]).is_equal(hits)


## The wounds card stays open while the shot lands: the next press goes on from what stands now, the shot's losses included, and the log
## names that step alone.
func test_an_open_card_goes_on_from_what_has_landed(kind: String, test_parameters := [["block"], ["figure"]]) -> void:
	await _table("O", 10 if kind == "block" else 1, 1 if kind == "block" else TOUGH, kind == "block", false)
	_radial().card_open_wounds(foe)
	var card: WoundsDialog = _radial().wounds_dialog
	var hits: int = await _shoot()
	card.minus_button.pressed.emit()
	assert_int(_lost()).override_failure_message("the shot's losses were taken back: %s" % [_wounds()]).is_equal(hits + 1)
	var full := 10 if kind == "block" else TOUGH
	assert_str(card.wounds_label.text).is_equal("%d / %d" % [full - hits - 1, full])
	if kind == "figure":
		assert_int(t.count("Manual: P2 sets Enemy wounds %d → %d" % [full - hits, full - hits - 1])).override_failure_message("%s" % [t.lines]).is_equal(1)


## The other marks of an open attack, and the end of each: the computer acts, a melee is fought, this player is asked for saves, a guest attacks.
func test_every_mark_of_an_attack_refuses_until_it_ends(mark: String, test_parameters := [["computer"], ["melee"], ["asked"], ["guest"]]) -> void:
	await _table({"computer": "S", "melee": "H"}.get(mark, "O"), 3, TOUGH, false, true, 1.5 if mark == "melee" else 14.0)
	SoloHarness.instant(t.main, false)
	SoloHarness.auto_saves(t.main, mark != "asked")
	var minus := _press.bind("minus_button", foe)
	_assert_open("fixture: before", minus)
	var over := [false]
	match mark:
		"computer":
			(func() -> void:
				await SoloHarness.ai_reply(t.main)
				over[0] = true).call()
			await _until("fixture: the computer does not act", func() -> bool: return t.main._solo_ai_busy or over[0])
		"melee":
			await t.start(shooter)
			(func() -> void:
				await SoloHarness.human_charge(t.main, shooter, foe)
				over[0] = true).call()
			await t.runner.simulate_frames(2)
		"asked":
			(func() -> void:
				await SoloHarness.owner_request_roll(t.main, {"req": 7, "rs": "guest", "unit": shooter.unit_id, "kind": "save", "count": 1, "target": 4,
						"purpose": "Leader saves", "ask": {"weapon": "Rifle", "defense": 4, "ap": 0, "striker": "Enemy"}}, GUEST)
				over[0] = true).call()
			await _until("fixture: no card for the saves", func() -> bool: return not _cards().is_empty())
		"guest": _guest_attacks()
	assert_bool(over[0]).override_failure_message("fixture: it is over already: %s" % [t.lines]).is_false()
	_assert_refused(mark, minus)
	match mark:
		"asked": _cards()[0].resolve(true)
		"guest":
			_tell_attack({"over": true})
			over[0] = true
	await _until("it does not end", func() -> bool:
		CoreActivation.finish_replace_pick(false)
		return over[0])
	await t.runner.simulate_frames(3)
	_assert_open("after its end", _press.bind("minus_button", foe if foe.get_alive_count() > 0 else shooter))


## A spell, a Dangerous terrain test and a result that is still rolled count too.
func test_other_open_dice_refuse_too(mark: String, test_parameters := [["casting"], ["ground_rolling"], ["result"]]) -> void:
	await _table("H")
	await t.start(shooter)
	var minus := _press.bind("minus_button")
	_assert_open("fixture: before", minus)
	var key := RefCounted.new()
	if mark == "result":
		CoreActivation._pending_results[key] = "morale test"
	else:
		CoreActivation._sessions[shooter.unit_id][mark] = true
	_assert_refused(mark, minus)
	CoreActivation._pending_results.erase(key)
	CoreActivation._sessions[shooter.unit_id].erase(mark)
	_assert_open("after it", minus)


func _cards() -> Array:
	return t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())


func _tell_attack(part: Dictionary) -> void:
	t.main._on_network_command("attack_record", part.merged({"attack": 1, "table": t.net.table_number.wire()}), GUEST)


## The word of a guest that its attack has begun, as its table sends it.
func _guest_attacks() -> void:
	_tell_attack({"unit": foe.unit_id, "charge": false, "board": PackedByteArray(), "models": []})


## A guest whose link breaks in its attack, whose table is sent to it again before a die, or whose attack is over and the host settles what
## is left of the activation: at this table nothing lands meanwhile.
func test_a_guest_whose_attack_was_cut_leaves_the_hand_free(how: String, test_parameters := [["cut"], ["table sent again"], ["settled"]]) -> void:
	await _table("O")
	_guest_attacks()
	_assert_refused("fixture: the guest attacks", _press.bind("minus_button"))
	match how:
		"cut": t.guest_leaves()
		"table sent again": CoreActivation.AttackRecord.put_open_attack(t.main, GUEST, {})
		"settled": CoreActivation.settling[GUEST] = CoreActivation.THERE
	_assert_open(how, _press.bind("minus_button"))
	CoreActivation.settling.erase(GUEST)


## The attack never lands: its target or its attacker goes while the declaration is still read, or another table is loaded under the saves.
func test_an_attack_that_never_lands_leaves_the_hand_free(why: String, test_parameters := [["target gone"], ["attacker gone"], ["another table"]]) -> void:
	await _table("O" if why == "another table" else "H", 3, TOUGH, false, false)
	if why == "another table":
		await t.start(shooter)
		SoloHarness.fire(t.main, shooter, foe)
		await _until("fixture: no saves", func() -> bool: return not _asked().is_empty())
		_assert_refused("fixture", _press.bind("minus_button"))
		CoreActivation.reset_all(t.main)
		await t.runner.simulate_frames(5)
		_assert_open(why, _press.bind("minus_button"))
		return
	SoloHarness.instant(t.main, false)
	await t.start(shooter)
	var stage: CombatStage = t.main.combat_stage
	stage.force_for_tests = true
	stage.toggle_pause()
	SoloHarness.fire(t.main, shooter, foe)
	await t.runner.simulate_frames(60)
	var second: GameUnit = t.main.opr_army_manager.game_units.values().filter(func(u: GameUnit) -> bool: return u.get_name() == "Second")[0]
	_assert_refused("fixture: the card is read", _press.bind("minus_button"))
	for m: ModelInstance in (foe if why == "target gone" else shooter).models:   # as another table's frame takes them
		m.wounds_current = 0
		m.is_alive = false
	stage.toggle_pause()
	stage.skip()
	await t.runner.simulate_frames(30)
	stage.force_for_tests = false
	_press("kill_button", second)
	assert_int(second.get_alive_count()).override_failure_message("still refused: %s" % [t.lines]).is_equal(0)


## The game has handed the computer's unit to the players to wound by hand: that one stays open under an attack, no other does.
func test_a_unit_the_game_hands_over_can_be_wounded() -> void:
	await _table("S")
	SoloHarness.instant(t.main, false)
	await t.start(shooter)
	Hand.hand_roll(t.main, shooter, foe)
	SoloHarness.fire(t.main, shooter, foe)
	await t.runner.simulate_frames(2)
	_assert_open("handed over", _press.bind("minus_button"))
	var before := _wounds(shooter)
	_press("minus_button", shooter)
	assert_array(_wounds(shooter)).override_failure_message("fixture: no attack is open").is_equal(before)


## A table with Manual rules has no attack of the game: the hand is free, also while the dice roll.
func test_manual_rules_leave_the_hand_free() -> void:
	await _table("H")
	t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	SoloHarness.instant(t.main, false)
	(t.main.dice_roller_control as DiceTray).roll()
	await t.runner.simulate_frames(2)
	_assert_open("Manual", _press.bind("minus_button"))
