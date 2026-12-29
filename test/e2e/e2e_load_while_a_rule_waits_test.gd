extends GdUnitTestSuite
## A file is loaded while a rule that resolves on its own waits for a player: effect hits, Dangerous Terrain, a wound's morale test,
## Surprise Attack, Reanimation. The rule ends with its table: one line, no further throw or question, and the loaded unit is as saved.
## Real: the main scene, the rule's own door, the file through the Load dialog's hand-over. Online the unit belongs to the guest, who
## answers every throw with fixed faces.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://waiting_rule.nml"
const SAVE_OTHER := "user://waiting_rule_other.nml"
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable
var _other: SkirmishTable
var _answered := {}


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if _other != null:
		_other.teardown()
	_other = null
	_answered = {}
	for path: String in [SAVE, SAVE_OTHER]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _save(path := SAVE, table: SkirmishTable = null) -> void:
	if table == null:
		table = _t
	for unit: GameUnit in table.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(table.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(table.main.save_manager.save_game(path)).is_equal(OK)


func _unit(called: String) -> GameUnit:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == called:
			return unit
	return null


func _state(unit: GameUnit) -> Dictionary:
	return {"wounds": unit.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0),
		"shaken": unit.is_shaken, "fatigued": unit.is_fatigued, "hero": unit.unit_properties.get("hero_tests_morale", true),
		"reanimated": unit.unit_properties.get("reanimated_round", -1)}


## The requests on the wire that are not answered yet; a throw is answered with ones, the question `id` begins with (or the first
## "throw") is returned and stays open.
func _pump(id: String) -> Dictionary:
	for frame: Dictionary in _t.net.wire.duplicate():
		var p: Dictionary = frame["p"] if frame["p"] is Dictionary else {}
		if str(frame["t"]) != "request_roll" or _answered.has(int(p["req"])):
			continue
		_answered[int(p["req"])] = true
		var choice: Dictionary = p.get("ask", {}).get("choice", {})
		if not choice.is_empty():
			if str(choice.get("id", "")).begins_with(id):
				return p
			_t.answer_owner(int(p["req"]), [str((choice["options"] as Array)[0])])
			continue
		if id == "throw":
			return p
		var ones: Array = []
		ones.resize(int(p["count"]))
		ones.fill(1)
		_t.answer_owner(int(p["req"]), ones)
	return {}


@warning_ignore("unused_parameter")
func test_a_rule_that_waits_for_the_guest_ends_with_its_table(rule: String, asks: String, test_parameters := [
		["effect hits", "wound_alloc:"], ["Dangerous Terrain", "wound_alloc:"], ["morale", "hero_morale:"], ["Surprise Attack", "wound_alloc:"],
		["Surprise Attack", "throw"], ["Surprise Attack", "hero_morale:"], ["effect hits", "throw"]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 4.0, 0.0, RIFLE, ["Surprise Attack(6)"] if rule == "Surprise Attack" else [])
	foe.unit_properties["quality"] = 2
	foe.unit_properties["faction_folder"] = "alien_hives"   # an army that fields the rule
	var mine := _t.unit("gf", 2, "Mine", 3, 3, 0.0, 0.0)
	mine.unit_properties["defense"] = 6
	if asks == "hero_morale:":
		var captain := _t.unit("gf", 2, "Captain", 1, 3, 1.5, 0.0, {}, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(captain, mine)
		for i in [1, 2] if rule == "morale" else []:   # the burst brings its own wounds
			(mine.models[i] as ModelInstance).apply_damage(3)
	_save()
	var saved := _state(mine)
	_t.seat_guest(20.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 0, 0, 0])).is_true()
	var done := [false]
	(func() -> void:
		match rule:
			"effect hits": await CoreActivation.run_effect_hits(_t.main, mine, {"name": "Breath", "hits_dice": "", "hits": 5, "ap": 6})
			"Dangerous Terrain": await CoreActivation.run_dangerous(_t.main, mine, 4)
			"morale": await CoreActivation.run_wound_morale(_t.main, mine, 4, 12)
			"Surprise Attack": await CoreActivation.run_surprise(_t.main, foe)
		done[0] = true).call()
	var open := {}
	var until := Time.get_ticks_msec() + 15000
	while open.is_empty() and not done[0] and Time.get_ticks_msec() < until:
		open = _pump(asks)
		await get_tree().process_frame
	assert_bool(open.is_empty()).override_failure_message("the guest is asked: %s" % [_t.lines]).is_false()
	var before_load: int = _t.lines.size()
	var sent: int = _t.net.wire.size()
	await SoloHarness.load_file(_t.main, SAVE)
	var late: Array = []
	until = Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < until:
		for frame: Dictionary in _t.net.wire:
			if str(frame["t"]) == "request_roll" and not _answered.has(int(frame["p"]["req"])):
				late.append(str(frame["p"].get("purpose", "")))
		_pump("-")
		await get_tree().process_frame
	var said := "\n".join(_t.lines.slice(before_load))
	assert_array(_t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_unit_property")) \
		.override_failure_message("the old rule changes the loaded unit at the other table").is_empty()
	assert_array(late).override_failure_message("the loaded game is asked for the old rule: %s\n%s" % [late, said]).is_empty()
	assert_bool(done[0]).override_failure_message("the old rule still runs\n" + said).is_true()
	assert_dict(_state(_unit("Mine"))).override_failure_message("the loaded unit is not as saved: %s\n%s" % [_state(_unit("Mine")), said]).is_equal(saved)
	assert_int(_t.lines.slice(before_load).filter(func(l: String) -> bool: return l.contains("the table was replaced")).size()) \
		.override_failure_message(said).is_equal(1)


## The player's own Hero card is still open after the load. Its late answer is not kept: the other table would write it to the loaded unit.
func test_a_hero_card_answered_after_the_load_is_not_kept() -> void:
	_t = await SkirmishTable.boot(self, "O")
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 4.0, 0.0, RIFLE, ["Surprise Attack(6)"])
	foe.unit_properties["faction_folder"] = "alien_hives"   # an army that fields the rule
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0)
	mine.unit_properties["defense"] = 6
	EquipmentDistributor.attach_hero_to_unit(_t.unit("gf", 1, "Captain", 1, 3, 1.5, 0.0, {}, ["Hero"]), mine)
	_save()
	_t.seat_guest(20.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 1, 1, 1, 1])).is_true()
	var ask := func(e: Dictionary) -> void:   # the saves roll at once, the card needs the table off the headless batch
		if str(e["text"]).begins_with("Mine loses "):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(ask)
	var done := [false]
	(func() -> void:
		await CoreActivation.run_surprise(_t.main, foe)
		done[0] = true).call()
	var cards := func() -> Array: return _t.main.find_children("*", "PromptCard", false, false).filter(func(c: PromptCard) -> bool:
		return c.title == "Hero morale" and not c.is_queued_for_deletion())
	var until := Time.get_ticks_msec() + 15000
	while cards.call().is_empty() and not done[0] and Time.get_ticks_msec() < until:
		for frame: Dictionary in _t.net.wire.duplicate():
			if str(frame["t"]) == "request_roll" and not _answered.has(int(frame["p"]["req"])):   # the guest's burst hits with every die
				_answered[int(frame["p"]["req"])] = true
				var sixes: Array = []
				sixes.resize(int(frame["p"]["count"]))
				sixes.fill(6)
				_t.answer_owner(int(frame["p"]["req"]), sixes)
		await get_tree().process_frame
	_t.main.battle_log.entry_added.disconnect(ask)
	assert_int(cards.call().size()).override_failure_message("the player is asked: %s" % [_t.lines]).is_equal(1)
	var sent: int = _t.net.wire.size()
	await SoloHarness.load_file(_t.main, SAVE)
	for card: PromptCard in cards.call():
		card.resolve(false)
	await _t.runner.simulate_frames(60)
	assert_bool(done[0]).override_failure_message("the old rule still runs: %s" % [_t.lines]).is_true()
	assert_array(_t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_unit_property")) \
		.override_failure_message("the late answer reaches the loaded unit at the other table").is_empty()
	assert_bool(_unit("Mine").unit_properties.has("hero_tests_morale")).is_false()


## The player's own Reanimation waits for the models to restore.
func test_a_reanimation_that_waits_for_its_player_ends_with_its_table() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.main.opr_army_manager.current_round = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Reanimation"])
	_t.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0, RIFLE)
	(mine.models[2] as ModelInstance).apply_damage(3)
	(mine.models[1] as ModelInstance).wounds_current = 1
	_save()
	var saved := _state(mine)
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()   # one success: the wounded model or the fallen one
	var ask := func(e: Dictionary) -> void:   # the dice roll at once, the question needs the table off the headless batch
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(ask)
	var done := [false]
	(func() -> void:
		await _t.start(mine)
		done[0] = true).call()
	var until := Time.get_ticks_msec() + 15000
	while not SoloHarness.model_pick_open(_t.main) and not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	_t.main.battle_log.entry_added.disconnect(ask)
	assert_bool(SoloHarness.model_pick_open(_t.main)).override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	var before_load: int = _t.lines.size()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(60)
	var said := "\n".join(_t.lines.slice(before_load))
	assert_bool(done[0]).override_failure_message("the old rule still runs\n" + said).is_true()
	assert_dict(_state(_unit("Mine"))).override_failure_message("the loaded unit is not as saved: %s\n%s" % [_state(_unit("Mine")), said]).is_equal(saved)
	assert_int(_t.lines.slice(before_load).filter(func(l: String) -> bool: return l.contains("the table was replaced")).size()) \
		.override_failure_message(said).is_equal(1)


## Another save with the same unit id and round already resolved Reanimation: cutting this table's waiting choice must
## not take the loaded unit's stamps back.
func test_a_cut_reanimation_leaves_another_saves_stamps_alone() -> void:
	_other = await SkirmishTable.boot(self, "H")
	_other.main.opr_army_manager.current_round = 2
	var theirs := _other.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Reanimation"])
	_other.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0, RIFLE)
	(theirs.models[2] as ModelInstance).apply_damage(3)
	(theirs.models[1] as ModelInstance).wounds_current = 1
	(theirs.models[2] as ModelInstance).node.reparent(_other.main.object_manager)
	(theirs.models[2] as ModelInstance).node.hide()
	assert_bool(SkirmishTable.next_dice(_other.main, [6, 1, 1, 1, 1])).is_true()
	var ask := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_other.main, false)
	_other.main.battle_log.entry_added.connect(ask)
	var done := [false]
	(func() -> void:
		await _other.start(theirs)
		done[0] = true).call()
	var until := Time.get_ticks_msec() + 15000
	while not SoloHarness.model_pick_open(_other.main) and not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	_other.main.battle_log.entry_added.disconnect(ask)
	assert_bool(SoloHarness.model_pick_open(_other.main)).override_failure_message("the other save's choice is open: %s" % [_other.lines]).is_true()
	SoloHarness.click_model_pick(_other.main, theirs, 2)
	until = Time.get_ticks_msec() + 15000
	while not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("fixture: the other save did not resolve").is_true()
	assert_int(theirs.get_alive_count()).override_failure_message("fixture: the other save restored no model").is_equal(3)
	assert_int(int(theirs.unit_properties.get("reanimated_round", -1))).is_equal(2)
	assert_int(int(theirs.unit_properties.get("activation_started_round", -1))).is_equal(2)
	_save(SAVE_OTHER, _other)
	_other.teardown()
	_other = null

	_t = await SkirmishTable.boot(self, "H")
	_t.main.opr_army_manager.current_round = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Reanimation"])
	_t.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0, RIFLE)
	(mine.models[2] as ModelInstance).apply_damage(3)
	(mine.models[1] as ModelInstance).wounds_current = 1
	(mine.models[2] as ModelInstance).node.reparent(_t.main.object_manager)
	(mine.models[2] as ModelInstance).node.hide()
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()
	var ask_mine := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(ask_mine)
	done[0] = false
	(func() -> void:
		await _t.start(mine)
		done[0] = true).call()
	until = Time.get_ticks_msec() + 15000
	while not SoloHarness.model_pick_open(_t.main) and not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	_t.main.battle_log.entry_added.disconnect(ask_mine)
	assert_bool(SoloHarness.model_pick_open(_t.main)).override_failure_message("the choice is open: %s" % [_t.lines]).is_true()
	await SoloHarness.load_file(_t.main, SAVE_OTHER)
	await _t.runner.simulate_frames(60)
	var loaded := _unit("Mine")
	assert_int(loaded.get_alive_count()).override_failure_message("the loaded save lost the models it had restored").is_equal(3)
	assert_int(int(loaded.unit_properties.get("reanimated_round", -1))).override_failure_message("the loaded save lost its Reanimation stamp").is_equal(2)
	assert_int(int(loaded.unit_properties.get("activation_started_round", -1))).override_failure_message("the loaded save lost its start stamp").is_equal(2)


## A save written while the choice is open has no stamp yet; loaded in a fresh table, the unit rolls again.
func test_a_choice_saved_while_open_rolls_again_in_a_fresh_table() -> void:
	_other = await SkirmishTable.boot(self, "H")
	_other.main.opr_army_manager.current_round = 2
	var mine := _other.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Reanimation"])
	_other.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0, RIFLE)
	(mine.models[2] as ModelInstance).apply_damage(3)
	(mine.models[1] as ModelInstance).wounds_current = 1
	(mine.models[2] as ModelInstance).node.reparent(_other.main.object_manager)
	(mine.models[2] as ModelInstance).node.hide()
	assert_bool(SkirmishTable.next_dice(_other.main, [6, 1, 1, 1, 1])).is_true()
	var ask := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_other.main, false)
	_other.main.battle_log.entry_added.connect(ask)
	var done := [false]
	(func() -> void:
		await _other.start(mine)
		done[0] = true).call()
	var until := Time.get_ticks_msec() + 15000
	while not SoloHarness.model_pick_open(_other.main) and not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	_other.main.battle_log.entry_added.disconnect(ask)
	assert_bool(SoloHarness.model_pick_open(_other.main)).override_failure_message("the choice is open: %s" % [_other.lines]).is_true()
	assert_bool(mine.unit_properties.has("reanimated_round")).override_failure_message("Reanimation is stamped before the choice is answered").is_false()
	assert_bool(mine.unit_properties.has("activation_started_round")).override_failure_message("the start is stamped before the choice is answered").is_false()
	assert_bool(await _other.main.begin_activation(mine)).override_failure_message("a second start ran while the first waits").is_false()
	_save(SAVE, _other)
	SoloHarness.click_model_pick(_other.main, mine, 2)
	until = Time.get_ticks_msec() + 15000
	while not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	_other.teardown()
	_other = null

	_t = await SkirmishTable.boot(self, "H")
	await SoloHarness.load_file(_t.main, SAVE)
	var loaded := _unit("Mine")
	assert_bool(loaded.unit_properties.has("reanimated_round")).override_failure_message("the open choice's stamp was saved").is_false()
	assert_bool(loaded.unit_properties.has("activation_started_round")).override_failure_message("the open choice saved its start stamp").is_false()
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()
	assert_bool(await _t.start(loaded)).override_failure_message("the loaded unit did not activate").is_true()
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("Reanimation: Mine rolls")).size()) \
		.override_failure_message("the loaded unit did not roll Reanimation again: %s" % [_t.lines]).is_equal(1)
	assert_int(int(loaded.unit_properties.get("reanimated_round", -1))).is_equal(2)
	assert_int(int(loaded.unit_properties.get("activation_started_round", -1))).is_equal(2)


## The link to the guest is lost while the guest is asked to throw. The table stays, so the rule goes on with the visible
## fallback throw; it is not left to be resolved by hand.
@warning_ignore("unused_parameter")
func test_a_lost_link_does_not_leave_the_rule_unresolved(rule: String, how: String, test_parameters := [
		["Surprise Attack", "rejoin fails"], ["Dangerous Terrain", "rejoin fails"], ["Surprise Attack", "leaving"]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 4.0, 0.0, RIFLE, ["Surprise Attack(6)"] if rule == "Surprise Attack" else [])
	foe.unit_properties["quality"] = 2
	foe.unit_properties["faction_folder"] = "alien_hives"
	var mine := _t.unit("gf", 2, "Mine", 3, 3, 0.0, 0.0)
	mine.unit_properties["defense"] = 6
	_t.seat_guest(20.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 0, 0, 0])).is_true()
	var done := [false]
	(func() -> void:
		if rule == "Dangerous Terrain":
			await CoreActivation.run_dangerous(_t.main, mine, 4)
		else:
			await CoreActivation.run_surprise(_t.main, foe)
		done[0] = true).call()
	var open := {}
	var until := Time.get_ticks_msec() + 15000
	while open.is_empty() and not done[0] and Time.get_ticks_msec() < until:
		open = _pump("throw")
		await get_tree().process_frame
	assert_bool(open.is_empty()).override_failure_message("the guest is asked: %s" % [_t.lines]).is_false()
	var before: int = _t.lines.size()
	ReplacedTable.lose_the_link(_t.main, how)
	until = Time.get_ticks_msec() + 15000
	while not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	var said := "\n".join(_t.lines.slice(before))
	assert_bool(done[0]).override_failure_message("the rule still waits\n" + said).is_true()
	assert_bool(said.contains("by hand")).override_failure_message("left to the players:\n" + said).is_false()


## A round starts with two of the guest's Shaken units rolling to recover. The table is loaded while the first throw is asked:
## the old recoveries end with their table: one line, no second throw, nothing said about a unit of the loaded game.
func test_recovery_rolls_end_with_their_table() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.unit("gf", 1, "Foe", 1, 12, 8.0, 0.0, RIFLE)
	for i in 2:
		var mine := _t.unit("gf", 2, "Mine %d" % i, 1, 3, 0.0, 3.0 * i, {}, ["Battleborn"])
		mine.is_shaken = true
	_save()
	_t.seat_guest(20.0)
	var done := [false]
	(func() -> void:
		await ReplacedTable.battleborn_recovery(_t.main)
		done[0] = true).call()
	var open := {}
	var until := Time.get_ticks_msec() + 15000
	while open.is_empty() and not done[0] and Time.get_ticks_msec() < until:
		open = _pump("throw")
		await get_tree().process_frame
	assert_bool(open.is_empty()).override_failure_message("the guest is asked: %s" % [_t.lines]).is_false()
	var before: int = _t.lines.size()
	var sent: int = _t.net.wire.size()
	await SoloHarness.load_file(_t.main, SAVE)
	until = Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
	var said := "\n".join(_t.lines.slice(before))
	assert_array(_t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")) \
		.override_failure_message("the loaded game is asked for the old recovery\n" + said).is_empty()
	assert_bool(said.contains("stays Shaken") or said.contains("recovers from")) \
		.override_failure_message("a line about the old unit:\n" + said).is_false()
	assert_bool(done[0]).override_failure_message("the old recovery still runs\n" + said).is_true()
	assert_int(_t.lines.slice(before).filter(func(l: String) -> bool: return l.contains("the table was replaced")).size()) \
		.override_failure_message(said).is_equal(1)


## The answer of the old table arrives while the file is still loading: the new units already stand, the load has not
## finished. The once-per-game roll is looked up by id, so it must not be booked on the loaded unit.
func test_an_answer_that_arrives_during_the_load_spends_nothing() -> void:
	_t = await SkirmishTable.boot(self, "O")
	var mine := _t.unit("gf", 2, "Mine", 3, 3, 0.0, 0.0, {}, ["Protection Feat"])
	mine.unit_properties["faction_folder"] = "robot_legions"   # an army that fields the feat
	mine.unit_properties["defense"] = 6
	for i in 6:   # more models keep the load building for more frames
		_t.unit("gf", 1, "Filler %d" % i, 5, 1, -12.0 + i * 4.0, 9.0)
	var spent := CoreActivation._ignore_flag("Protection Feat")
	SoloHarness.instant(_t.main, false)   # the instant mode uses the feat unasked
	_save()
	_t.seat_guest(20.0)
	var done := [false]
	(func() -> void:
		await CoreActivation.run_effect_hits(_t.main, mine, {"name": "Breath", "hits_dice": "", "hits": 5, "ap": 6})
		done[0] = true).call()
	var open := {}
	var until := Time.get_ticks_msec() + 15000
	while open.is_empty() and not done[0] and Time.get_ticks_msec() < until:
		open = _pump("feat:")
		await get_tree().process_frame
	assert_bool(open.is_empty()).override_failure_message("the guest is offered the feat: %s" % [_t.lines]).is_false()
	var before: int = _t.lines.size()
	var loaded := [false]
	(func() -> void:
		await SoloHarness.load_file(_t.main, SAVE)
		loaded[0] = true).call()
	until = Time.get_ticks_msec() + 15000
	while not loaded[0] and (_unit("Mine") == null or _unit("Mine") == mine) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(loaded[0]).override_failure_message("the load finished before the new unit could be seen").is_false()
	var options: Array = (open["ask"]["choice"] as Dictionary)["options"]
	_t.answer_owner(int(open["req"]), options.filter(func(o) -> bool: return str(o) != "keep"))
	until = Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < until:
		_pump("-")
		await get_tree().process_frame
	var said := "\n".join(_t.lines.slice(before))
	assert_bool(bool(_unit("Mine").unit_properties.get(spent, false))) \
		.override_failure_message("the old answer spends the loaded unit's feat\n" + said).is_false()
	assert_bool(said.contains("spends its once-per-game")).override_failure_message(said).is_false()
	assert_bool(done[0]).is_true()


func _until_now(cond: Callable, ms := 20000) -> bool:
	var until := Time.get_ticks_msec() + ms
	while not cond.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	return cond.call()


## A player's unit starts its Reanimation in round 2 and waits for the model pick; `done[0]` becomes true when the start
## returns. `via_card` runs the card's own door (`core_activation_start`) instead of `begin_activation`.
func _open_reanimation_start(via_card: bool) -> Array:
	_t.main.opr_army_manager.current_round = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Reanimation"])
	_t.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0, RIFLE)
	(mine.models[2] as ModelInstance).apply_damage(3)
	(mine.models[1] as ModelInstance).wounds_current = 1
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()
	var ask := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(ask)
	var done := [false]
	(func() -> void:
		if via_card:
			await _t.main.core_activation_start(mine)
		else:
			await _t.main.begin_activation(mine)
		done[0] = true).call()
	assert_bool(await _until_now(func() -> bool: return SoloHarness.model_pick_open(_t.main))) \
		.override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	_t.main.battle_log.entry_added.disconnect(ask)
	return [mine, done]


## Finding 3: a second press on the same card while its start waits does nothing: no session, no line, the first start goes on.
func test_a_second_press_while_the_start_waits_does_nothing() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var started: Array = await _open_reanimation_start(true)
	var mine: GameUnit = started[0]
	var done: Array = started[1]
	var lines_before: int = _t.lines.size()
	assert_bool(await _t.main.core_activation_start(mine)).override_failure_message("the second press was not handled").is_true()
	assert_bool(CoreActivation.session_open(mine.unit_id)) \
		.override_failure_message("the second press opened a session while the first start still waits: %s" % [_t.lines]) \
		.is_false()
	assert_array(_t.lines.slice(lines_before).filter(func(l: String) -> bool: return l.contains("begins its activation"))) \
		.override_failure_message("the second press spoke for the unit: %s" % [_t.lines.slice(lines_before)]) \
		.is_empty()
	assert_bool(SoloHarness.click_model_pick(_t.main, mine, 2)).is_true()
	assert_bool(await _until_now(func() -> bool: return done[0])).is_true()
	assert_bool(mine.models[2].is_alive).is_true()


## Finding 4: another unit is refused with the core's existing words while the first unit's start waits.
func test_another_units_card_is_refused_while_a_start_waits() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var started: Array = await _open_reanimation_start(true)
	var mine: GameUnit = started[0]
	var done: Array = started[1]
	var other := _t.unit("gf", 1, "Other", 1, 3, 4.0, 0.0)
	assert_bool(await _t.main.core_activation_start(other)).is_true()
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("Finish Mine's activation first."))) \
		.override_failure_message("the second unit was not refused with the core's words: %s" % [_t.lines]) \
		.is_true()
	assert_bool(CoreActivation.session_open(other.unit_id)) \
		.override_failure_message("the second unit opened a session while Mine's start waits") \
		.is_false()
	assert_bool(SoloHarness.click_model_pick(_t.main, mine, 2)).is_true()
	assert_bool(await _until_now(func() -> bool: return done[0])).is_true()


## The round does not go on while a start waits for its answer; the words name the unit, the choice still resolves in
## its round, and Next Round works after the start ends.
func test_next_round_waits_while_a_reanimation_choice_is_open() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var started: Array = await _open_reanimation_start(true)
	var mine: GameUnit = started[0]
	var done: Array = started[1]
	mine.is_activated = true
	(_unit("Foe") as GameUnit).is_activated = true   # the round is spent, so the Next Round button is offered
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round opened a question under the start").is_false()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the round moved on under the open choice: %s" % [_t.lines]).is_equal(2)
	assert_bool(_t.toast_shows("Finish the start of Mine first.")).override_failure_message("the hold does not name the unit: %s" % [_t.lines]).is_true()
	assert_bool(SoloHarness.click_model_pick(_t.main, mine, 2)).is_true()
	assert_bool(await _until_now(func() -> bool: return done[0])).is_true()
	assert_bool(mine.models[2].is_alive).is_true()
	assert_int(int(mine.unit_properties.get("reanimated_round", -1))).is_equal(2)
	assert_int(int(mine.unit_properties.get("activation_started_round", -1))).is_equal(2)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("Reanimation: Mine rolls")).size()) \
		.override_failure_message("the choice did not keep one Reanimation roll: %s" % [_t.lines]).is_equal(1)
	assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round is unavailable after the start: %s" % [_t.lines]).is_true()
	assert_bool(await _until_now(func() -> bool: return _t.main.opr_army_manager.current_round == 3)) \
		.override_failure_message("Next Round did not advance after the start: %s" % [_t.lines]).is_true()
