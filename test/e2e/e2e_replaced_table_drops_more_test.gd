extends GdUnitTestSuite
## A table that is loaded over or cleared also takes the computer's peeked unit and the Vanguard placement with it. Real: the main scene, the Load dialog's hand-over, the menu's Clear Table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://replaced_table_more.nml"
const RESUME := "user://replaced_table_more_resume.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOTH := [["load"], ["clear"]]

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	if FileAccess.file_exists(RESUME):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(RESUME))


## Mine (player 1) and the computer's Foe 8 in apart, saved to SAVE.
func _table() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


## The computer's Rapid Ambush unit has just arrived and the beat holds its short pause when the table is replaced. The
## rest of the old opening must not reach the new table: its owed Growth sweep grants no marker there.
func test_the_rapid_ambush_beat_ends_with_its_table(how: String, test_parameters := [["load"]]) -> void:
	await _table()
	var foe := _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Foe")[0] as GameUnit
	foe.unit_properties["special_rules"] = ["Piercing Growth"]
	foe.unit_properties["faction_folder"] = "alien_hives"   # the gf book that prints the Growth rules
	_t.main.opr_army_manager.current_round = 1
	var held := _t.unit("gf", 2, "Reserve", 1, 3, 60.0, 0.0, {}, ["Ambush", "Rapid Ambush"])
	held.unit_properties["ambush_reserve"] = true
	_t.main.solo_controller.ambush_reserve.append(held)
	for model: ModelInstance in held.models:
		model.node.reparent(_t.main.object_manager)
		model.node.add_to_group("selectable")
		model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main, false)   # the printed pause: two seconds
	ReplacedTable.set_growth_owed(_t.main)
	var said := _t.lines.size()
	ReplacedTable.rapid_ambush_round_one(_t.main)
	var until := Time.get_ticks_msec() + 10000
	while not "\n".join(_t.lines.slice(said)).contains("AI Ambush:") and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_str("\n".join(_t.lines.slice(said))).override_failure_message("no arrival: %s" % [_t.lines.slice(said)]).contains("AI Ambush:")
	await _drop(how)
	await get_tree().create_timer(3.0).timeout
	var marked: Array = _t.main.opr_army_manager.get_all_game_units().filter(
		func(u: GameUnit) -> bool: return int(u.unit_properties.get("growth_piercing_growth", 0)) != 0)
	assert_array(marked).override_failure_message("the old opening still sweeps the new table: %s" % [_t.lines.slice(said)]).is_empty()
	var lines: Array = _t.lines.slice(said)
	var after := lines.slice(lines.find("NACHTMAHR (Erlkönig)"))
	assert_array(after.filter(func(l: String) -> bool: return l.begins_with("Rapid Ambush"))) \
		.override_failure_message("the old beat speaks on the new table: %s" % [lines]).is_empty()


## The loaded game restarts a computer activation from its start. It is played whether or not the old table's Rapid Ambush
## beat was in its pause, which holds the computer's busy flag.
func test_the_loaded_computer_turn_is_played(beat: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	_t.main.opr_army_manager.current_round = 2
	var foe := _unit("Foe")
	_t.main.save_manager.note_activation_start("Foe", foe.unit_id)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.main.save_manager.note_activation_end()
	var said := _t.lines.size()
	if beat:
		_t.main.opr_army_manager.current_round = 1
		var held := _t.unit("gf", 2, "Reserve", 1, 3, 60.0, 0.0, {}, ["Ambush", "Rapid Ambush"])
		held.unit_properties["ambush_reserve"] = true
		_t.main.solo_controller.ambush_reserve.append(held)
		SoloHarness.instant(_t.main, false)
		SoloHarness.fast(_t.main, false)
		ReplacedTable.rapid_ambush_round_one(_t.main)
		var until := Time.get_ticks_msec() + 10000
		while not "\n".join(_t.lines.slice(said)).contains("AI Ambush:") and Time.get_ticks_msec() < until:
			await get_tree().process_frame
		assert_str("\n".join(_t.lines.slice(said))).contains("AI Ambush:")
	await _drop("load")
	SoloHarness.instant(_t.main, true)
	var deadline := Time.get_ticks_msec() + 20000
	while not _unit("Foe").is_activated and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(_unit("Foe").is_activated).override_failure_message("the computer never plays: %s" % [_t.lines.slice(said)]).is_true()


## Clear Table during the pause releases the computer's side as well: nothing of the old beat keeps it taken.
func test_clear_table_releases_the_computer_from_the_beat() -> void:
	await _table()
	_t.main.opr_army_manager.current_round = 1
	var held := _t.unit("gf", 2, "Reserve", 1, 3, 60.0, 0.0, {}, ["Ambush", "Rapid Ambush"])
	held.unit_properties["ambush_reserve"] = true
	_t.main.solo_controller.ambush_reserve.append(held)
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main, false)
	ReplacedTable.rapid_ambush_round_one(_t.main)
	var until := Time.get_ticks_msec() + 10000
	while not "\n".join(_t.lines).contains("AI Ambush:") and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(ReplacedTable.computer_busy(_t.main)).is_true()
	await _drop("clear")
	assert_bool(ReplacedTable.computer_busy(_t.main)).override_failure_message("the computer stays taken").is_false()


func _unit(called: String) -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


func _drop(how: String) -> void:
	if how == "load":
		await SoloHarness.load_file(_t.main, SAVE)
	else:
		await ReplacedTable.clear_table(_t.main)
	await E2EBoot.settle(get_tree())


func test_the_peeked_unit_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table()
	assert_object(_t.main.solo_controller.peek_next_ai_unit()).is_not_null()
	await _drop(how)
	assert_bool(_t.main.solo_controller._peeked_unit == null).override_failure_message("the computer holds a unit of the old table").is_true()


func test_the_vanguard_placement_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table()
	var old := ReplacedTable.vanguard(_t.main)
	await _drop(how)
	assert_bool(ReplacedTable.vanguard(_t.main) == old).override_failure_message("the old placement stays").is_false()


## A save from the player's turn is loaded while the computer, with the player done, waits between two of its own
## activations. The old turn ends with its table: on the loaded one the player acts first.
func test_the_computers_running_turn_ends_with_its_table() -> void:
	await _table()
	_t.unit("gf", 2, "Second", 1, 12, 14.0, 0.0, BLADE)
	for model: ModelInstance in _unit("Second").models:
		model.node.reparent(_t.main.object_manager)
		model.node.add_to_group("selectable")
		model.node.add_to_group("opr_unit")
	_t.main.opr_army_manager.current_round = 2
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_unit("Mine").is_activated = true
	var said := _t.lines.size()
	ReplacedTable.computer_turns(_t.main)
	var done := func() -> int: return ["Foe", "Second"].filter(func(n: String) -> bool: return _unit(n).is_activated).size()
	var until := Time.get_ticks_msec() + 20000
	while int(done.call()) == 0 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(done.call()).override_failure_message("the computer never starts: %s" % [_t.lines.slice(said)]).is_equal(1)
	await _drop("load")
	await get_tree().create_timer(6.0).timeout
	var lines: Array = _t.lines.slice(said)
	assert_int(done.call()).override_failure_message("the old turn plays the loaded table: %s" % [lines]).is_equal(0)
	assert_bool(ReplacedTable.computer_busy(_t.main)).override_failure_message("the computer's side stays taken").is_false()




## A save taken during a computer activation is loaded and played on; while it waits for the player, another save (the
## player's turn) is loaded. The player's Activate must work there.
func test_a_second_load_leaves_no_interrupted_activation_behind() -> void:
	await _table()
	_t.main.opr_army_manager.current_round = 2
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.main.save_manager.note_activation_start("Foe", _unit("Foe").unit_id)
	assert_int(_t.main.save_manager.save_game(RESUME)).is_equal(OK)
	_t.main.save_manager.note_activation_end()
	SoloHarness.instant(_t.main, false)
	await SoloHarness.load_file(_t.main, RESUME)
	var until := Time.get_ticks_msec() + 10000
	while not ReplacedTable.computer_busy(_t.main) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(ReplacedTable.computer_busy(_t.main)).override_failure_message("the restart does not run").is_true()
	await _drop("load")
	await get_tree().create_timer(3.0).timeout
	assert_bool(await _t.start(_unit("Mine"))) \
		.override_failure_message("the player cannot start: %s / %s" % [_t.toast_text(), _t.lines]).is_true()


## The table goes in the one frame between the computer's turn starting and its restarted unit: the old unit stays put.
func test_a_restart_that_has_not_started_yet_ends_with_its_table() -> void:
	await _table()
	_t.main.opr_army_manager.current_round = 2
	SoloHarness.instant(_t.main, false)
	ReplacedTable.computer_turns(_t.main, _unit("Foe"))
	ReplacedTable.replace_table(_t.main)
	await get_tree().create_timer(3.0).timeout
	assert_bool(_unit("Foe").is_activated).override_failure_message("the old unit plays: %s" % [_t.lines]).is_false()


## An activation that wakes after its table went releases nothing and reports nothing: capture and save mark may be the new table's.
func test_a_computer_activation_of_a_gone_table_reports_nothing() -> void:
	await _table()
	_t.main.opr_army_manager.current_round = 2
	SoloHarness.instant(_t.main, false)
	var reported := []
	ReplacedTable.on_activation_done(_t.main, func(unit: Variant) -> void: reported.append(unit))
	for model: ModelInstance in _unit("Mine").models:
		model.node.global_position.x -= 22.0 * 0.0254   # out of reach: the old activation asks the player nothing
	var ended := []
	ReplacedTable.computer_activation(_t.main, ended)
	ReplacedTable.replace_table(_t.main)
	var until := Time.get_ticks_msec() + 90000   # the whole paced activation
	while ended.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(ended).override_failure_message("the activation never ends: %s" % [_t.lines]).is_not_empty()
	assert_array(reported).override_failure_message("the old activation reports: %s" % [_t.lines]).is_empty()


## The computer's unit stands before its walk, or walks, when its table goes: what is left of the walk does not come to the
## new one. No model is moved or marked, nothing is rolled and no line is written there.
func test_a_walk_ends_with_its_table(at: String, test_parameters := [["before"], ["under way"]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.main.opr_army_manager.current_round = 2
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 9.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 8, "count": 1, "rules": []})   # it charges
	_t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0).unit_properties["defense"] = 6
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main, false)
	SoloHarness.auto_saves(_t.main)
	var first: Node3D = foe.models[0].node
	var ended := []
	ReplacedTable.computer_activation(_t.main, ended)
	var walks := func() -> bool: return _t.lines.any(func(l: String) -> bool: return l.begins_with("Foe") and l.contains("(→"))
	var until := Time.get_ticks_msec() + 30000
	while not walks.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(walks.call()).override_failure_message("fixture: no walk: %s" % [_t.lines]).is_true()
	if at == "under way":
		var start := first.global_position
		while first.global_position.distance_to(start) < 0.01 and ended.is_empty() and Time.get_ticks_msec() < until:
			await get_tree().process_frame
	assert_array(ended).override_failure_message("fixture: it is over already").is_empty()
	ReplacedTable.replace_table(_t.main)
	await _t.runner.simulate_frames(2)
	first.global_position = Vector3(0.0, 0.0, 0.5)   # where the new table has it
	foe.unit_properties.erase("moved_round")
	var said := _t.lines.size()
	until = Time.get_ticks_msec() + 60000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(ended).override_failure_message("the activation never ends").is_not_empty()
	if at == "before":   # a glide under way belongs to the old models, and they go with their table
		assert_float(first.global_position.distance_to(Vector3(0.0, 0.0, 0.5))).override_failure_message("it walks on the new table").is_less(0.002)
	assert_bool(foe.unit_properties.has("moved_round")).override_failure_message("marked as moved on the new table").is_false()
	assert_array(_t.lines.slice(said)).is_empty()


## The computer's turn of the replaced table wakes after the next table's turn has begun: banner and overlay are the new turn's.
func test_an_old_turn_that_wakes_late_leaves_the_new_turns_banner() -> void:
	await _table()
	_t.unit("gf", 2, "Second", 1, 12, 14.0, 0.0, BLADE)
	for model: ModelInstance in _unit("Mine").models:
		model.node.global_position.x -= 22.0 * 0.0254   # out of reach: the computer asks the player nothing
	_t.main.opr_army_manager.current_round = 2
	SoloHarness.instant(_t.main, false)
	_unit("Mine").is_activated = true
	ReplacedTable.computer_turns(_t.main)
	var done := func() -> int: return ["Foe", "Second"].filter(func(n: String) -> bool: return _unit(n).is_activated).size()
	var until := Time.get_ticks_msec() + 30000
	while int(done.call()) == 0 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(done.call()).override_failure_message("the computer never starts: %s" % [_t.lines]).is_equal(1)
	await _t.runner.simulate_frames(5)   # the old turn now waits between its two activations
	ReplacedTable.replace_table(_t.main)
	assert_bool(ReplacedTable.turn_view_shows(_t.main)).override_failure_message("the old turn's view stays").is_false()
	_unit("Mine").is_activated = true   # the end of play took the marks: again only the computer has units left
	ReplacedTable.on_activation_done(_t.main, func(_u: Variant) -> void: await get_tree().create_timer(5.0).timeout)
	ReplacedTable.computer_turns(_t.main)
	await _t.runner.simulate_frames(5)
	ReplacedTable.queue_decision(_t.main)
	await get_tree().create_timer(1.5).timeout   # past the old turn's pause, inside the new activation
	assert_bool(ReplacedTable.computer_busy(_t.main)).override_failure_message("the new turn is over too early to tell").is_true()
	assert_bool(ReplacedTable.turn_view_shows(_t.main)).override_failure_message("the old turn took the new one's banner: %s" % [_t.lines]).is_true()
	assert_bool(ReplacedTable.camera_follows(_t.main)).override_failure_message("the old turn sent the camera home").is_true()
	assert_int(ReplacedTable.queued_decisions(_t.main)).override_failure_message("the old turn took the new one's decisions").is_equal(1)


## The table goes while the computer opens the round in an online room: the other table gets no turn of the old round.
func test_an_opener_of_a_gone_table_sends_no_turn() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.unit("gf", 2, "Foe", 1, 12, 14.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, -22.0, 0.0, BLADE)
	SoloHarness.start(_t.main, [2], 1)   # the computer in the online room
	RoundHarness.set_ai_took_last(_t.main, false)   # the player took the last activation: the computer opens
	_t.main.opr_army_manager.current_round = 2
	SoloHarness.instant(_t.main, false)
	var turns := func() -> int: return _t.net.wire.filter(func(f: Dictionary) -> bool:
		return str(f["t"]) == "rpc" and str(f["p"].get("m", "")) == "sync_turn_state").size()
	var before: int = turns.call()
	var ended := []
	ReplacedTable.open_round(_t.main, ended)
	var until := Time.get_ticks_msec() + 20000
	while not ReplacedTable.computer_busy(_t.main) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(ReplacedTable.computer_busy(_t.main)).override_failure_message("the computer never opens: %s" % [_t.lines]).is_true()
	ReplacedTable.replace_table(_t.main)
	while ended.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(ended).override_failure_message("the opener never ends").is_not_empty()
	assert_int(turns.call()).override_failure_message("a turn of the old round is sent: %s" % [_t.net.wire.slice(-4)]).is_equal(before)


## The other table clears the board while the computer's unit glides: the move's timer outlives the model.
func test_a_glide_whose_model_is_gone_ends_quietly() -> void:
	await _table()
	SoloHarness.instant(_t.main, false)
	await assert_error(func() -> void: await _clear_mid_glide()).is_success()


func _clear_mid_glide() -> void:
	var model: ModelInstance = _unit("Foe").models[0]
	var from: Vector3 = model.node.global_position
	var to := from + Vector3(0.0, 0.0, 0.3)
	var ended := []
	(func() -> void:
		await SoloHarness.glide(_t.main, [{"model": model, "path": [from, to], "end": to, "radius_m": 0.016}])
		ended.append(true)).call()
	var until := Time.get_ticks_msec() + 20000
	while model.node.global_position.distance_to(from) < 0.02 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_float(model.node.global_position.distance_to(from)).override_failure_message("the unit never moves").is_greater_equal(0.02)
	assert_array(ended).override_failure_message("the move is over before the table goes").is_empty()
	ReplacedTable.remote_clear(_t)
	until = Time.get_ticks_msec() + 20000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(ended).override_failure_message("the glide never returns").is_not_empty()
