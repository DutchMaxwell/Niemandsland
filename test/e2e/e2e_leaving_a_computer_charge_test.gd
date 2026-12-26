extends GdUnitTestSuite
## A loaded file ends the action the old table was in, and that action never reaches the loaded game.
## In the middle of a computer's charge: a core step that is not legal is not landed and says so, and a difference between core and
## table is reported again. With a question still open (a push spot, the wounds of the computer's shot or charge, a defence card):
## the question goes with its table and the old action ends with one line.
## Real: the main scene, the computer's own charge, the file through the Load dialog's hand-over.
## RED before: the reset left the open charge, the open push spot and the other questions standing, and the old shot or charge
## took the loaded unit's models.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SAVE := "user://left_in_a_charge.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## A table of Mine (player 1) and Foe (player 2) 8 in apart, saved to SAVE.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	_save()


func _save() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


func _unit(called: String) -> GameUnit:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == called:
			return unit
	return null


## The core moves Mine onto a spot it may not stand on and reports a mark the table does not hold.
func _assert_the_loaded_game_lands_by_the_book() -> void:
	var mine := _unit("Mine")
	var model: ModelInstance = mine.models[0]
	var at: Vector3 = model.node.global_position
	var row := {"unit": mine.unit_id, "unknown": false, "alive": 1, "shaken": false, "moved": true, "removed": [], "stamps": {}, "pools": {},
		"positions": [at + Vector3(0.1, 0.0, 0.0)], "piercing_tag_used": true}
	await assert_error(func() -> void: CoreActivation.land_delta(_t.main, [row], [{"model": model}], {}, [{"unit": mine.unit_id, "kind": "overlap"}])) \
		.is_push_error("CoreActivation.land_delta: Mine.piercing_tag_used differs (table false, core true)")
	assert_float(model.node.global_position.distance_to(at)).override_failure_message("the illegal step was landed").is_less(0.001)
	assert_int(_t.count("Mine stays where it is - the step would not be legal (overlap)")).is_equal(1)


## "leave": the player goes to the menu in the middle of the charge. Its table is freed, so the charge never wakes up again to end
## by itself, and the next game starts without it.
@warning_ignore("unused_parameter")
func test_a_computer_charge_ends_with_its_table(how: String, test_parameters := [["load"], ["leave"]]) -> void:
	await _table("S")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.end(_unit("Mine"))
	var until := Time.get_ticks_msec() + 20000
	while _t.count("Foe charges Mine") == 0 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(_t.count("Foe charges Mine")).override_failure_message("\n".join(_t.lines)).is_equal(1)
	if how == "load":
		await SoloHarness.load_file(_t.main, SAVE)
	else:
		_t.teardown()
		await _table("S")
	await E2EBoot.settle(get_tree())
	await _assert_the_loaded_game_lands_by_the_book()


func test_a_push_spot_ends_with_its_table() -> void:
	await _table("H")
	var answer := []
	(func() -> void: answer.append(await CoreActivation.pick_push_spot(_t.main, _unit("Foe")))).call()
	var rings: Array = (CoreActivation.push_pick["rings"] as Array).duplicate()
	assert_int(rings.size()).is_equal(1)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_array(answer).is_equal(["skip"])
	assert_bool(is_instance_valid(rings[0])).override_failure_message("the old ring stands on the new table").is_false()
	assert_bool(CoreActivation.skip_push_pick()).override_failure_message("the old question takes the first Esc").is_false()


## The same in a real shot (dice as in e2e_ft_15: two of three fall, the last one is Shaken, the push die shows a 4). The old shot
## ends with one line, and the loaded game keeps what was saved: no push, no losses, nobody Shaken, the shooter may act.
func test_a_shot_that_waits_for_its_push_spot_leaves_the_loaded_game_alone() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var shooter := _t.unit("gff", 1, "Gunners", 1, 1, -12.0, 0.0, {"name": "Rifle", "range_in": 24, "attacks": 4, "count": 1, "rules": []})
	shooter.unit_properties["quality"] = 2
	var target := _t.unit("gff", 2, "Target", 3, 1, 0.0, 0.0)
	target.unit_properties["quality"] = 6
	target.unit_properties["defense"] = 6
	_save()
	assert_bool(await _t.start(shooter)).is_true()
	_t.main.seed_tray_rng(7)
	var asked := [false]
	var batch := func(e: Dictionary) -> void:   # dice roll at once, questions need the table off the headless batch
		if str(e["text"]).begins_with("P1: " if asked[0] else "P2: "):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(batch)
	var done := [false]
	(func() -> void:
		await _t.aim(shooter, target)
		done[0] = true).call()
	var until := Time.get_ticks_msec() + 30000
	while CoreActivation.push_pick.is_empty() and Time.get_ticks_msec() < until:
		for card in _t.main.find_children("*", "PromptCard", false, false):
			if str((card as PromptCard).title) == "Push?" and not asked[0]:
				asked[0] = true
				SoloHarness.instant(_t.main, true)
				(card as PromptCard).resolve(true)
		await get_tree().process_frame
	_t.main.battle_log.entry_added.disconnect(batch)
	assert_bool(CoreActivation.push_pick.is_empty()).override_failure_message("the spot is asked: %s" % [_t.lines]).is_false()
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_bool(done[0]).override_failure_message("the old shot still waits").is_true()
	assert_int(_t.count("Gunners's action is cut short and has no effect: the table was replaced")).is_equal(1)
	assert_int(_t.count("Push: Gunners")).override_failure_message("\n".join(_t.lines)).is_zero()
	var now := _unit("Target")
	assert_int(now.get_alive_models().size()).is_equal(3)
	assert_bool(now.is_shaken).is_false()
	assert_bool(_unit("Gunners").is_activated).is_false()
	assert_bool(await _t.start(_unit("Gunners"))).override_failure_message("the shooter acts in the loaded game").is_true()


func _card(title: String) -> PromptCard:
	for card in _t.main.find_children("*", "PromptCard", false, false):
		if (card as PromptCard).title == title and not card.is_queued_for_deletion():
			return card
	return null


## The computer's action waits for its player's answer (the wounds of a shot or of a charge, or how the unit defends) when a file is
## loaded. The load answers the question as unanswered, the action comes to its end on its own table, and it never touches the
## loaded game: not even when a unit has started to act there, which takes over the number of the old board.
@warning_ignore("unused_parameter")
func test_a_computer_action_that_waits_for_its_player_leaves_the_loaded_game_alone(action: String, test_parameters := [
		["shot"], ["charge"], ["card"]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 6.0 if action == "charge" else 14.0, 0.0,
		{"name": "Weapon", "range_in": 0 if action == "charge" else 24, "attacks": 8, "count": 1, "rules": []})   # real dice: no wound is rare
	foe.unit_properties["quality"] = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Versatile Defense"] if action == "card" else [])
	mine.unit_properties["defense"] = 6
	_save()
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	var refused := CoreActivation.ai_refusals
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var open := func() -> bool: return _card("Versatile Defense") != null if action == "card" else SoloHarness.model_pick_open(_t.main)
	var until := Time.get_ticks_msec() + 30000
	while not open.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(open.call()).override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_bool(open.call()).override_failure_message("the old question stands in the loaded game").is_false()
	var said := _t.lines.size()
	var now := _unit("Mine")
	assert_bool(await _t.start(now)).is_true()
	if open.call():   # what the player would do next
		if action == "card":
			_card("Versatile Defense").resolve(true)
		else:
			SoloHarness.wound_pick(_t.main, now, -1)
	until = Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("Foe"))) \
		.override_failure_message("the old action speaks in the loaded game:\n" + "\n".join(_t.lines.slice(said))).is_empty()
	assert_int(CoreActivation.ai_refusals - refused).override_failure_message("the old action asked the core again").is_zero()
	assert_array(now.models.map(func(m: ModelInstance) -> int: return m.wounds_current)).override_failure_message("\n".join(_t.lines)).is_equal([3, 3, 3])
	assert_bool(_unit("Foe").is_activated).is_false()
	assert_bool(CoreActivation.session_open(now.unit_id)).override_failure_message("the loaded unit's activation is gone").is_true()


## Online: the guest is asked for the wounds of its unit when the host loads a file. The host takes the question back at once (it
## would wait up to two minutes), its old shot ends with one line, and an answer that still comes in changes nothing.
func test_a_question_the_guest_was_asked_goes_with_the_hosts_old_table() -> void:
	_t = await SkirmishTable.boot(self, "O")
	var shooter := _t.unit("gf", 1, "Mine", 1, 12, 14.0, 0.0, {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []})
	shooter.unit_properties["quality"] = 2
	var target := _t.unit("gf", 2, "Theirs", 3, 3, 0.0, 0.0)
	target.unit_properties["defense"] = 6
	_save()
	_t.seat_guest(20.0)
	assert_bool(await _t.start(shooter)).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 0, 0, 0])).is_true()
	var done := [false]
	(func() -> void:
		await _t.aim(shooter, target)
		done[0] = true).call()
	var wounds := {}
	var saved := {}
	var until := Time.get_ticks_msec() + 30000
	while wounds.is_empty() and Time.get_ticks_msec() < until:
		for frame: Dictionary in _t.net.wire:
			var ask: Dictionary = frame["p"].get("ask", {}) if str(frame["t"]) == "request_roll" else {}
			if str(ask.get("choice", {}).get("id", "")).begins_with("wound_alloc:"):
				wounds = frame["p"]
			elif not ask.is_empty() and not saved.has(int(frame["p"]["req"])):   # every save fails
				saved[int(frame["p"]["req"])] = true
				var ones: Array = []
				ones.resize(int(frame["p"]["count"]))
				ones.fill(1)
				_t.answer_owner(int(frame["p"]["req"]), ones)
		await get_tree().process_frame
	assert_bool(wounds.is_empty()).override_failure_message("the guest is asked: %s" % [_t.lines]).is_false()
	await SoloHarness.load_file(_t.main, SAVE)
	until = Time.get_ticks_msec() + 3000
	while not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("the old shot still waits for the guest").is_true()
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool:
		return str(f["t"]) == "request_cancelled" and int(f["p"]["req"]) == int(wounds["req"])).size()).is_equal(1)
	_t.answer_owner(int(wounds["req"]), [str(wounds["ask"]["choice"]["options"][0])])
	await _t.runner.simulate_frames(20)
	assert_int(_t.count("Mine's action is cut short and has no effect: the table was replaced")).override_failure_message("\n".join(_t.lines)).is_equal(1)
	assert_array(_unit("Theirs").models.map(func(m: ModelInstance) -> int: return m.wounds_current)).is_equal([3, 3, 3])
