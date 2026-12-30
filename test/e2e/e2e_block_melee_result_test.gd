extends GdUnitTestSuite
## A unit survives a charge. Only a block whose attacker is gone gets the three buttons.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
var _t: SkirmishTable
var _asked := 0
var _loose := false


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _prompt(child: Node) -> void:
	if child is PromptCard:
		if child.title == "After melee" and child.tray == null:   # the card of loose models
			_loose = _loose or child.unit.get_name() == "Guard"   # the loop below answers it
		elif child.title == "After melee":
			_asked += 1
			_t.runner.simulate_key_pressed.call_deferred(KEY_ESCAPE)
		else:
			child.resolve.call_deferred(child.ok_button != null and child.ok_button.text == "Strike back")


func test_the_surviving_defender(result: String, test_parameters := [
		["destroyed"], ["routed"], ["standing"], ["computer"], ["loose"], ["hero"]]) -> void:
	_t = await SkirmishTable.boot(self, "S" if result == "computer" else "H")
	_t.need_epoch(213)
	_asked = 0
	_loose = false
	_t.main.child_entered_tree.connect(_prompt)
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		var line := str(entry["text"])
		if ("Raider fails morale" in line or "Raider passes morale" in line if result in ["routed", "standing"] else line.begins_with("Melee result:")):
			SoloHarness.instant(_t.main, false))
	var tough := 2 if result in ["routed", "standing"] else 1
	var attacker := _t.unit("aofr", 1, "Raider", 1, tough, -6.0 - 32.0 / 25.4, 0.0, BLADE)
	_t.unit("aofr", 1, "Spare", 1, 3, -16.0, 14.0)
	var guard := _t.unit("aofr", 2, "Guard", 1, 1 if result == "hero" else 9, 0.0, 0.0, BLADE)
	_t.unit("aofr", 2, "Far", 1, 1, 16.0, 20.0)
	var hero: GameUnit
	if result == "hero":
		hero = _t.unit("aofr", 2, "Captain", 1, 3, 0.0, 1.5, BLADE, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(hero, guard)
	if result != "loose":
		guard.unit_properties["regiment_mode"] = true
		_t.main.opr_army_manager.form_regiment(guard)
	await _t.runner.simulate_frames(4)
	assert_bool(await _t.start(attacker)).is_true()
	await _t.walk(attacker, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	await _t.runner.simulate_frames(8)
	var dice := [6, 1, 6, 1] if result == "hero" else [1, 6, 1, 6 if result == "standing" else 1]
	assert_bool(SkirmishTable.next_dice(_t.main, dice)).is_true()
	_t.aim(attacker, guard, true)
	for i in 200:
		if not CoreActivation.replace_pick.is_empty() and _asked == 0:
			_t.runner.simulate_key_pressed(KEY_ESCAPE)
		if result in ["routed", "standing"] and _t.count("Raider fails morale") + _t.count("Raider passes morale") == 0:
			await _t.runner.simulate_frames(1)
			continue
		if attacker.is_activated or (_t.count("Melee result:") and not CoreActivation.attack_pending(_t.main)):
			break
		await _t.runner.simulate_frames(1)
	await _t.runner.simulate_frames(5)
	var said := "\n".join(_t.lines.slice(-18))
	assert_int(_t.count("Melee result:")).override_failure_message(said).is_equal(1)
	if result in ["routed", "standing"]:
		assert_int(_t.count("Raider fails morale at half strength — ROUTS" if result == "routed" else "Raider passes morale")).override_failure_message(said).is_equal(1)
	assert_int(_asked).override_failure_message(said).is_equal(1 if result in ["destroyed", "routed"] else 0)
	assert_bool(_loose).override_failure_message(said).is_equal(result in ["loose", "hero"])
	if result == "hero":
		assert_int(guard.get_alive_count()).override_failure_message(said).is_zero()
		assert_int(hero.get_alive_count()).override_failure_message(said).is_equal(1)
		assert_int(attacker.get_alive_count()).override_failure_message(said).is_zero()
	assert_int(_t.count("Consolidation: Guard stays")).override_failure_message(said).is_equal(_asked)


## Nobody falls. The charged block has Hit & Run: its player is asked, moves it back by 3 inches, and the block stands there, faced as before.
## "Stay" and a unit without the rule move nothing.
func test_a_charged_block_steps_out_of_the_melee(rule: String, steps: bool, test_parameters := [["Hit & Run", true], ["Hit & Run", false], ["", false]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(262)
	var cards: Array = []
	_t.main.child_entered_tree.connect(func(child: Node) -> void:
		if child is PromptCard and child.title == "After melee" and child.tray != null:
			cards.append(child)
		elif child is PromptCard and child.title != "After melee":
			child.resolve.call_deferred(child.ok_button != null and child.ok_button.text == "Strike back"))
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:   # the dice fall at once, then the table waits for its player
		if str(entry["text"]).begins_with("Melee result:"):
			SoloHarness.instant(_t.main, false))
	var attacker := _t.unit("aofr", 1, "Raider", 1, 9, -6.0 - 32.0 / 25.4, 0.0, BLADE)
	var guard := _t.unit("aofr", 2, "Guard", 1, 9, 0.0, 0.0, BLADE, [rule] if rule != "" else [])
	guard.unit_properties["faction_folder"] = "wood_elves"   # the army book that holds the rule
	guard.unit_properties["regiment_mode"] = true
	_t.main.opr_army_manager.form_regiment(guard)
	await _t.runner.simulate_frames(4)
	assert_bool(await _t.start(attacker)).override_failure_message("fixture: not started\n" + "\n".join(_t.lines)).is_true()
	await _t.walk(attacker, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	await _t.runner.simulate_frames(8)
	var tray: RegimentTray = _t.main.opr_army_manager.regiments[guard.unit_id].tray
	var face := tray.global_rotation.y
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 1, 1])).is_true()
	_t.aim(attacker, guard, true)
	for i in 600:
		if not CoreActivation.replace_pick.is_empty() and CoreActivation.replace_pick.unit == attacker:
			_t.runner.simulate_key_pressed(KEY_ESCAPE)
		if not cards.is_empty() or _t.count("Melee result:") and not CoreActivation.attack_pending(_t.main):
			break
		await _t.runner.simulate_frames(1)
	var said := "\n".join(_t.lines.slice(-18))
	assert_int(cards.size()).override_failure_message(said).is_equal(int(rule != ""))
	if cards.is_empty():
		return
	var stood := tray.global_position
	if steps:
		cards[0].resolve("move")
		tray.global_position += Vector3(3.0 * 0.0254, 0.0, 0.0)
		await _t.runner.simulate_frames(2)
	cards[0].resolve("done" if steps else "stay")
	for i in 300:
		if not CoreActivation.attack_pending(_t.main):
			break
		await _t.runner.simulate_frames(1)
	await _t.runner.simulate_frames(20)
	said = "\n".join(_t.lines.slice(-18))
	assert_float(tray.global_position.distance_to(stood) / 0.0254).override_failure_message(said).is_equal_approx(3.0 if steps else 0.0, 0.01)
	assert_float(angle_difference(face, tray.global_rotation.y)).is_equal_approx(0.0, 0.0001)
	assert_int(_t.count("Hit & Run: Guard steps up to 3\" out of the melee" if steps else "Hit & Run: Guard stays put")).override_failure_message(said).is_equal(1)
	assert_int(int(guard.unit_properties.get("hit_and_run_round", -1))).override_failure_message(said).is_equal(1 if steps else -1)
