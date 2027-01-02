extends GdUnitTestSuite
## A file is loaded while the computer takes its turn, in a place where no player is asked: in the pause between two of its activations,
## while its unit walks, while it rolls before its action. The old turn ends with its table: no unit of the loaded game acts, and what the
## file owes (the computer's reply) still comes. The same for the player's own start.
## Real: the main scene, the player's End card, the tray's dice, the file through the Load dialog's hand-over.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const AutosaveRecorder := preload("res://test/support/autosave_recorder.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const SAVE := "user://computer_turn.nml"
const RESUMED := "user://computer_turn_arrivals.nml"
const OWED := "user://computer_turn_owed.nml"
const GUN := {"name": "Weapon", "range_in": 24, "attacks": 8, "count": 1, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 8, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	for file in [SAVE, OWED]:
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(file))


func _save(path := SAVE) -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			if model.node.get_parent() != _t.main.object_manager:
				model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(path)).is_equal(OK)


func _unit(called: String) -> GameUnit:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == called:
			return unit
	return null


## Loads the save and returns how long the load waited for the computer, in ms (the load itself is not counted).
func _load_wait() -> int:
	var waited := [-1]
	var real: Callable = _t.main.save_manager.before_table_replaced
	_t.main.save_manager.before_table_replaced = func() -> void:
		var from := Time.get_ticks_msec()
		await real.call()
		waited[0] = Time.get_ticks_msec() - from
	await SoloHarness.load_file(_t.main, SAVE)
	return waited[0]


func _open_questions() -> Array:
	var titles := []
	for card in _t.main.find_children("*", "PromptCard", false, false):
		titles.append((card as PromptCard).title)
	return titles


func _until(cond: Callable, ms := 20000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return cond.call()


## `foes` computer units at `x` inches, the player's Mine at the centre, one more player unit; saved before anybody acts.
func _board(foes: int, x: float, weapon: Dictionary, rules: Array = []) -> GameUnit:
	_t = await SkirmishTable.boot(self, "S")
	_t.main.opr_army_manager.current_round = 2
	for i in foes:
		var foe := _t.unit("gf", 2, "Foe%d" % i, 2 if not rules.is_empty() else 1, 12, x, 8.0 * i, weapon, rules)
		if not rules.is_empty():
			(foe.models[1] as ModelInstance).apply_damage(12)
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0)
	mine.unit_properties["defense"] = 6
	return mine


@warning_ignore("unused_parameter")
func test_a_load_ends_the_computers_turn(moment: String, foes: int, x: float, weapon: Dictionary, rules: Array, test_parameters := [
		["the pause", 4, 30.0, {"name": "Knife", "range_in": 0, "attacks": 1, "count": 1, "rules": []}, []],
		["the walk", 2, 29.0, GUN, []], ["the walk", 2, 9.0, BLADE, []], ["the roll", 2, 14.0, GUN, ["Reanimation"]]]) -> void:
	var mine := await _board(foes, x, weapon, rules)
	_save()
	var acted := [0]
	_t.main.solo_activation_done = func(_u: GameUnit) -> void: acted[0] += 1
	if moment != "the pause":
		SoloHarness.instant(_t.main, false)
		SoloHarness.auto_saves(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var now: Callable
	match moment:
		"the pause": now = func() -> bool: return acted[0] == 2
		"the roll": now = func() -> bool: return _t.main._solo_tray_busy
		_: now = func() -> bool: return _t.lines.any(func(l: String) -> bool: return l.begins_with("Foe") and l.contains("(→"))
	assert_bool(await _until(now)).override_failure_message("the moment never came: %s" % [_t.lines]).is_true()
	if moment == "the walk":
		await _t.runner.simulate_frames(3)
	var gone := [-1]   # the log lines up to the moment the old table goes: until then its unit may finish
	_t.main.save_manager.table_replacing.connect(func() -> void: gone[0] = _t.lines.size())
	await SoloHarness.load_file(_t.main, SAVE)
	var before: int = gone[0]
	assert_int(before).override_failure_message("the table was never replaced").is_greater_equal(0)
	assert_bool(await _until(func() -> bool: return not _t.main._solo_ai_busy)).override_failure_message("the old turn never ends").is_true()
	await get_tree().create_timer(1.5).timeout
	_t.main.solo_activation_done = Callable()
	var said := "\n".join(_t.lines.slice(before))
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		assert_bool(unit.is_activated).override_failure_message("%s of the loaded game acted unasked\n%s" % [unit.get_name(), said]).is_false()
	assert_array(_t.lines.slice(before).filter(func(l: String) -> bool: return l.begins_with("Foe") and not l.contains("the table was replaced"))) \
		.override_failure_message("the old turn still speaks:\n" + said).is_empty()
	assert_int(_t.lines.slice(before).filter(func(l: String) -> bool: return l.contains("the table was replaced")).size()) \
		.override_failure_message(said).is_less_equal(1)


## An autosave is due while the computer rolls its unit's Reanimation, before any snapshot of the activation: it is written when the
## unit is done, and the file holds the model that came back.
func test_an_autosave_waits_for_the_start_of_a_computers_activation() -> void:
	var mine := await _board(1, 14.0, GUN, ["Reanimation"])
	var foe := _unit("Foe0")
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6])).is_true()
	SkirmishTable.seed_every_throw(_t.main)
	SoloHarness.instant(_t.main, false)
	SoloHarness.auto_saves(_t.main)
	var saves := AutosaveRecorder.attach(_t.main, func() -> int:
		_save()
		return foe.get_alive_count())
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	assert_bool(await _until(func() -> bool: return _t.main._solo_tray_busy)).override_failure_message("no roll: %s" % [_t.lines]).is_true()
	assert_int(foe.get_alive_count()).override_failure_message("fixture: the model is back before the roll").is_equal(1)
	saves.tick()
	await _until(func() -> bool: return not _t.main._solo_tray_busy or not saves.written.is_empty())
	assert_array(saves.written).override_failure_message("written under the roll").is_empty()
	SoloHarness.instant(_t.main)   # nobody is asked who takes the wounds of its shot
	assert_bool(await _until(func() -> bool: return not saves.written.is_empty())).override_failure_message("never written: %s" % [_t.lines]).is_true()
	assert_array(saves.written).is_equal([2])
	await SoloHarness.load_file(_t.main, SAVE)
	assert_int(_unit("Foe0").get_alive_count()).is_equal(2)


## Two files: SAVE before anybody acts, OWED in the middle of the computer's shot, which still waits for the player's pick.
func _owed_file() -> void:
	var mine := await _board(2, 14.0, GUN)
	for foe: GameUnit in [_unit("Foe0"), _unit("Foe1")]:
		foe.unit_properties["quality"] = 2
	_t.unit("gf", 1, "Other", 1, 3, -20.0, 10.0)
	_save()
	SoloHarness.instant(_t.main, false)
	SoloHarness.auto_saves(_t.main)
	SoloHarness.fast(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.model_pick_open(_t.main))).override_failure_message("the shot asks: %s" % [_t.lines]).is_true()
	_save(OWED)


func _acted() -> int:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with("Foe") and u.is_activated).size()


## OWED is loaded while that same shot still waits, once or twice. The computer's reply comes, and only one: the player has a turn left,
## so its second unit stays where it is.
func test_the_reply_a_file_owes_comes_once(loads: int, test_parameters := [[1], [2]]) -> void:
	await _owed_file()
	var before: int = _t.lines.size()
	for i in loads:
		(func() -> void: await SoloHarness.load_file(_t.main, OWED)).call()
	SoloHarness.instant(_t.main)   # nobody is asked from here on
	assert_bool(await _until(func() -> bool: return _acted() > 0 and not _t.main._solo_ai_busy, 12000)) \
		.override_failure_message("the reply never came:\n" + "\n".join(_t.lines.slice(before))).is_true()
	await get_tree().create_timer(3.0).timeout
	assert_int(_acted()).override_failure_message("\n".join(_t.lines.slice(before))).is_equal(1)


## The old turn has not let go yet when a second file comes: what the first file owed is gone with its table.
func test_a_second_file_ends_what_the_first_one_owed() -> void:
	await _owed_file()
	await SoloHarness.load_file(_t.main, SAVE)
	assert_bool(await _until(func() -> bool: return not _t.main._solo_ai_busy)).is_true()
	SoloHarness.instant(_t.main)
	var before: int = _t.lines.size()
	_t.main._solo_ai_busy = true   # stands for the old turn
	await SoloHarness.load_file(_t.main, OWED)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(10)
	_t.main._solo_ai_busy = false
	await get_tree().create_timer(3.0).timeout
	assert_int(_acted()).override_failure_message("\n".join(_t.lines.slice(before))).is_equal(0)


## The player's own Reanimation waits at the start of the activation. After the load the unit of the file can be started.
func test_a_cut_start_leaves_the_loaded_unit_free_to_start() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.main.opr_army_manager.current_round = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Reanimation"])
	_t.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0)
	(mine.models[2] as ModelInstance).apply_damage(3)
	(mine.models[1] as ModelInstance).wounds_current = 1
	_save()
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()   # one success: the wounded model or the fallen one
	var ask := func(e: Dictionary) -> void:   # the dice roll at once, the question needs the table off the headless batch
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(ask)
	(func() -> void: await _t.start(mine)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.model_pick_open(_t.main))).override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	_t.main.battle_log.entry_added.disconnect(ask)
	var before: int = _t.lines.size()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(60)
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("the old unit's activation is open").is_false()
	assert_array(_t.lines.slice(before).filter(func(l: String) -> bool: return l.contains("begins its activation"))).is_empty()
	SoloHarness.instant(_t.main, true)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message("the loaded unit cannot start: %s" % [_t.lines.slice(before)]).is_true()
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).is_true()


## The shot after the walk would ask the player for saves: nobody is asked, and the load does not hang on the question.
func test_a_load_does_not_wait_for_the_players_saves() -> void:
	var mine := await _board(2, 29.0, GUN)
	for foe: GameUnit in [_unit("Foe0"), _unit("Foe1")]:
		foe.unit_properties["quality"] = 2
	_save()
	SoloHarness.instant(_t.main, false)
	SoloHarness.auto_saves(_t.main, false)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var walks := func() -> bool: return _t.lines.any(func(l: String) -> bool: return l.begins_with("Foe") and l.contains("(→"))
	assert_bool(await _until(walks)).override_failure_message("the moment never came: %s" % [_t.lines]).is_true()
	await _t.runner.simulate_frames(3)
	var from := Time.get_ticks_msec()
	await SoloHarness.load_file(_t.main, SAVE)
	var took := Time.get_ticks_msec() - from
	assert_int(took).override_failure_message("the load hangs for %d ms: %s" % [took, _t.lines]).is_less(4500)


## The round end waits for a morale test that hand wounds still owe: the loaded game keeps its round, nothing of the old
## end scores it or moves it on.
func test_a_load_during_the_round_end_leaves_the_round() -> void:
	var mine := await _board(1, 30.0, GUN)
	_save()
	SoloHarness.instant(_t.main, false)
	mine.unit_properties[HandWounds.KEY] = [3, 9]
	for i in [1, 2]:
		(mine.models[i] as ModelInstance).apply_damage(3)
	var said := _t.lines.size()
	ReplacedTable.end_round(_t.main)
	await _t.runner.simulate_frames(2)
	await SoloHarness.load_file(_t.main, SAVE)
	await get_tree().create_timer(3.0).timeout
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the old round end runs: %s" % [_t.lines.slice(said)]).is_equal(2)
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("Round 3 begins"))) \
		.override_failure_message("the table that goes still starts a round: %s" % [_t.lines.slice(said)]).is_empty()


## The round start waits for the player to place an arrival: the load does not wait for that click.
func test_a_load_does_not_wait_for_an_arrival_to_be_placed() -> void:
	await _board(1, 30.0, GUN)
	var held := _t.unit("gf", 1, "Held", 1, 3, 60.0, 0.0, {}, ["Ambush"])
	held.unit_properties["ambush_reserve"] = true
	_save()
	var ended := []
	ReplacedTable.open_round(_t.main, ended)
	assert_bool(await _until(func() -> bool: return ReplacedTable.arrival_prompt_open(_t.main))) \
		.override_failure_message("no arrival is asked for: %s" % [_t.lines]).is_true()
	var from := Time.get_ticks_msec()
	await SoloHarness.load_file(_t.main, SAVE)
	var took := Time.get_ticks_msec() - from
	assert_int(took).override_failure_message("the load waits for the click, %d ms" % took).is_less(4500)
	assert_array(ended).override_failure_message("the old round start never ends").is_not_empty()


## Clear Table pressed again while the first one still waits: the second only waits too, and the table's pacing comes back.
func test_a_second_clear_during_the_wait_leaves_the_pacing_alone() -> void:
	var mine := await _board(2, 29.0, GUN)
	SoloHarness.instant(_t.main, false)
	SoloHarness.auto_saves(_t.main, false)
	var pacing := ReplacedTable.pacing(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var walks := func() -> bool: return _t.lines.any(func(l: String) -> bool: return l.begins_with("Foe") and l.contains("(→"))
	assert_bool(await _until(walks)).override_failure_message("the moment never came: %s" % [_t.lines]).is_true()
	(func() -> void: await ReplacedTable.clear_table(_t.main)).call()
	await ReplacedTable.clear_table(_t.main)
	await get_tree().create_timer(2.0).timeout
	assert_array(ReplacedTable.pacing(_t.main)).override_failure_message("the table stays unpaced").is_equal(pacing)


## A round start that hangs past the wait is left behind: the next load does not wait for it, and its late end takes
## nothing from the new table's count.
func test_a_round_start_that_hangs_is_waited_for_once() -> void:
	await _board(1, 30.0, GUN)
	_save()
	RoundHarness.set_ai_took_last(_t.main, false)
	SoloHarness.instant(_t.main, false)
	_t.main.solo_activation_done = func(_u: GameUnit) -> void: await get_tree().create_timer(14.0).timeout
	var ended := []
	ReplacedTable.open_round(_t.main, ended)
	assert_bool(await _until(func() -> bool: return _t.lines.any(func(l: String) -> bool: return l.begins_with("Foe")))) \
		.override_failure_message("the computer never opens: %s" % [_t.lines]).is_true()
	await SoloHarness.load_file(_t.main, SAVE)
	_t.main.solo_activation_done = Callable()
	var from := Time.get_ticks_msec()
	await SoloHarness.load_file(_t.main, SAVE)
	var took := Time.get_ticks_msec() - from
	assert_int(took).override_failure_message("the next load waits again, %d ms" % took).is_less(4500)
	assert_bool(await _until(func() -> bool: return not ended.is_empty())).override_failure_message("the old start never wakes").is_true()
	assert_int(ReplacedTable.round_flow(_t.main)).is_equal(0)


## Round 1, Rapid Ambush: the person is asked for a reserve unit. Neither a load nor Clear Table stands still for it.
@warning_ignore("unused_parameter")
func test_the_rapid_ambush_question_does_not_hold_a_replacement(how: String, test_parameters := [["load"], ["clear"]]) -> void:
	await _board(1, 30.0, GUN)
	_t.main.opr_army_manager.current_round = 1
	var held := _t.unit("gf", 1, "Held", 1, 3, 60.0, 0.0, {}, ["Ambush", "Rapid Ambush"])
	held.unit_properties["ambush_reserve"] = true
	_save()
	var pacing := ReplacedTable.pacing(_t.main)
	ReplacedTable.rapid_ambush_round_one(_t.main)
	assert_bool(await _until(func() -> bool: return ReplacedTable.arrival_prompt_open(_t.main))) \
		.override_failure_message("no arrival is asked for: %s" % [_t.lines]).is_true()
	var waited := 0
	if how == "load":
		waited = await _load_wait()
	else:
		var from := Time.get_ticks_msec()
		await ReplacedTable.clear_table(_t.main)
		waited = Time.get_ticks_msec() - from
	assert_int(waited).override_failure_message("%s stands still for %d ms" % [how, waited]).is_less(1000)
	assert_array(ReplacedTable.pacing(_t.main)).is_equal(pacing)


## A walk that is already under way is cut short: eight models would glide one after the other for longer than the wait.
func test_a_load_does_not_wait_for_a_long_walk() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.main.opr_army_manager.current_round = 2
	_t.unit("gf", 2, "Column", 8, 1, 11.0, -4.0, {"name": "Blade", "range_in": 0, "attacks": 1, "count": 8, "rules": []})
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0)
	_save()
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main, false)   # the printed pace, 8" a second
	SoloHarness.auto_saves(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var column := _unit("Column")
	var places := func() -> Array: return column.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var last := [places.call(), 0, false]
	var glides := func() -> bool:
		var now: Array = places.call()
		last[1] = int(last[1]) + 1 if now != last[0] else 0
		last[2] = last[2] or int(last[1]) >= 5   # a glide moves every frame; a placement moves once
		last[0] = now
		return last[2]
	var walked := await _until(glides, 40000)
	assert_bool(walked).override_failure_message("the column never walks: %s / %s / busy %s" % [_t.lines, _open_questions(),
		ReplacedTable.busy(_t.main)]).is_true()
	var waited := await _load_wait()
	assert_int(waited).override_failure_message("the load waits for the whole walk, %d ms" % waited).is_less(2000)


## The computer charges, loses the fight and the player is asked to consolidate: the drag falls back by itself.
func test_a_load_does_not_wait_for_the_players_consolidation() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.main.opr_army_manager.current_round = 2
	_t.unit("gf", 2, "Foe", 1, 1, 6.0, 0.0, BLADE)
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 40, "count": 3, "rules": []})
	mine.unit_properties["quality"] = 2
	mine.unit_properties["defense"] = 2
	_save()
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	var rolls := [[6, 6, 6, 6, 6, 6, 6, 2], [3, 3, 2, 1, 1, 1, 1], "sixes", "ones"]
	_t.main.dice_roller_control.roll_started.connect(func() -> void:
		var tray: DiceTray = _t.main.dice_roller_control
		if not tray._rolling:
			return
		var next: Variant = rolls.pop_front() if not rolls.is_empty() else "sixes"
		var faces: Array = range(tray.dice_count).map(func(_i: int) -> int: return 1 if next == "ones" else 6) \
			if next is String else next
		RollLog.lay.call_deferred(_t.main, faces))
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var asked := func() -> bool:
		for card in _t.main.find_children("*", "PromptCard", false, false):
			if (card as PromptCard).title.begins_with("Strike back") and not card.is_queued_for_deletion():
				(card as PromptCard).resolve(true)
		SoloHarness.wound_pick(_t.main)   # a die got through: the player's own wound
		return not CoreActivation.replace_pick.is_empty()
	var came := await _until(asked, 30000)
	assert_bool(came).override_failure_message("no consolidation is asked for: %s / %s / pick %s" % [_t.lines, _open_questions(),
		SoloHarness.model_pick_open(_t.main)]).is_true()
	var waited := await _load_wait()
	assert_int(waited).override_failure_message("the load waits for the drag, %d ms" % waited).is_less(2000)


## A combat card the player holds moves on, and the old game's card does not stay on the loaded table.
func test_a_load_does_not_wait_for_a_held_combat_card() -> void:
	var mine := await _board(1, 14.0, GUN)
	_save()
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	_t.main.combat_stage.force_for_tests = true
	_t.main.combat_stage.toggle_pause()
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var held := func() -> bool: return ReplacedTable.stage_card(_t.main) != null and ReplacedTable.stage_card(_t.main).visible
	assert_bool(await _until(held)).override_failure_message("no combat card: %s" % [_t.lines]).is_true()
	_t.main.combat_stage.force_for_tests = false   # as in a real game, where the borrowed batch switch mutes the stage
	var waited := await _load_wait()
	assert_int(waited).override_failure_message("the held card holds the load, %d ms" % waited).is_less(2000)
	await get_tree().create_timer(4.0).timeout
	assert_bool(ReplacedTable.stage_card(_t.main).visible).override_failure_message("the old card stays").is_false()


func test_a_load_cancels_a_placing_ghost() -> void:
	await _board(1, 30.0, GUN)
	_save()
	var chosen := []
	ReplacedTable.split_ghost_under_a_turn(_t.main, chosen)
	await _t.runner.simulate_frames(3)
	var waited := await _load_wait()
	assert_int(waited).override_failure_message("the load waits for the ghost, %d ms" % waited).is_less(1000)
	await _t.runner.simulate_frames(3)
	assert_array(chosen).is_equal([[]])


func test_no_interference_dialog_opens_while_the_table_leaves() -> void:
	var mine := await _board(1, 30.0, GUN)
	var answers := []
	ReplacedTable.interference_while_leaving(_t.main, mine, answers)
	await _t.runner.simulate_frames(3)
	assert_array(answers).is_equal([""])


## A file saved at a round-one arrival question goes on there. A load over that resumed question does not wait for it,
## and the table that goes keeps its note until it is gone, so a save made meanwhile asks again.
func test_a_resumed_arrival_question_does_not_hold_the_next_load() -> void:
	await _board(1, 30.0, GUN)
	_t.main.opr_army_manager.current_round = 1
	var held := _t.unit("gf", 1, "Held", 1, 3, 60.0, 0.0, {}, ["Ambush", "Rapid Ambush"])
	held.unit_properties["ambush_reserve"] = true
	_save(RESUMED)
	ReplacedTable.rapid_ambush_round_one(_t.main)
	var asked := func() -> bool: return ReplacedTable.arrival_prompt_open(_t.main)
	assert_bool(await _until(asked)).override_failure_message("no arrival is asked for: %s" % [_t.lines]).is_true()
	_save(RESUMED)
	await SoloHarness.load_file(_t.main, RESUMED)
	assert_bool(await _until(asked)).override_failure_message("the loaded game does not ask again: %s" % [_t.lines]).is_true()
	var noted := []
	var real: Callable = _t.main.save_manager.before_table_replaced
	_t.main.save_manager.before_table_replaced = func() -> void:
		var from := Time.get_ticks_msec()
		await real.call()
		noted.append_array([Time.get_ticks_msec() - from, ReplacedTable.arrivals_noted(_t.main)])
	await SoloHarness.load_file(_t.main, RESUMED)
	assert_int(noted[0]).override_failure_message("the load stands still for %d ms" % noted[0]).is_less(1000)
	assert_bool(noted[1]).override_failure_message("the note went while the old table stood").is_true()


## Finding 2: a load while the computer's own Reanimation waits does not let the old activation write its save snapshot
## on the new table or choose a unit of the loaded game.
func test_a_load_while_the_computers_reanimation_waits_leaves_the_loaded_table_alone() -> void:
	var mine := await _board(1, 14.0, GUN, ["Reanimation"])
	_save()
	SoloHarness.instant(_t.main, false)
	SoloHarness.auto_saves(_t.main)
	var done := [false]
	(func() -> void:
		await _t.main._solo_activate_one_ai()
		done[0] = true).call()
	assert_bool(await _until(func() -> bool: return _t.main._solo_tray_busy)) 		.override_failure_message("the computer's Reanimation never waits: %s" % [_t.lines]).is_true()
	await SoloHarness.load_file(_t.main, SAVE)
	assert_bool(await _until(func() -> bool: return done[0], 10000)) 		.override_failure_message("the old activation never ends: %s" % [_t.lines]).is_true()
	await _t.runner.simulate_frames(30)
	assert_bool(_t.main.save_manager.activation_start.is_empty()) 		.override_failure_message("the old activation wrote a snapshot on the new table: %s" % [_t.lines]) 		.is_true()
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		assert_bool(unit.is_activated).override_failure_message("%s of the loaded game acted unasked: %s" % [unit.get_name(), _t.lines]) 			.is_false()
