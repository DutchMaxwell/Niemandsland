extends GdUnitTestSuite
## A table that is loaded over or cleared takes its open picks, proposals, actions and questions with it, without a word
## in the old rule's name. Real: the main scene, the Load dialog's hand-over, the menu's Clear Table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const OwnerResend := preload("res://test/support/owner_resend_harness.gd")
const SAVE := "user://replaced_table.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOTH := [["load"], ["clear"]]
const BOARD := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}

var _t: SkirmishTable


func after_test() -> void:
	CommandPicks.picking = null
	CasterGroupPick.finish(null)
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## A table of Mine (player 1) and Foe (player 2) 8 in apart, saved to SAVE.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.seed_room([], RulesAutomation.Level.AUTOMATIC)
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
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


func _drop(how: String) -> void:
	if how == "load":
		await SoloHarness.load_file(_t.main, SAVE)
	elif how == "remote":
		ReplacedTable.remote_clear(_t)
	elif how == "host load" or how == "rejoin":
		await ReplacedTable.receive_table(_t.main, how == "host load")
	else:
		await ReplacedTable.clear_table(_t.main)
	await E2EBoot.settle(get_tree())


func _said() -> String:
	return "\n".join(_t.lines)


func test_a_command_pick_ends_with_its_table(how: String, test_parameters := [["load"], ["clear"], ["remote"]]) -> void:
	await _table("H")
	CommandPicks.picking = _unit("Mine")
	await _drop(how)
	assert_bool(CommandPicks.picking == null).override_failure_message("the pick holds a unit of the old table").is_true()


func test_a_caster_pick_ends_with_its_table(how: String, test_parameters := [["load"], ["clear"], ["remote"], ["host load"], ["rejoin"]]) -> void:
	await _table("H")
	var group := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, {}, ["Caster Group"])
	_t.main.object_manager.select_objects([group.models[0].node])
	CasterGroupPick.picking = group
	CasterGroupPick.preview_model = 0
	await _drop(how)
	assert_bool(CasterGroupPick.picking == null).override_failure_message("the caster pick holds a unit of the old table").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message("the old preview says nothing on the new table").is_equal(-1)
	assert_bool(CasterGroupPick._rings.is_empty()).override_failure_message("the old rings stand on the new table").is_true()


func test_an_open_target_pick_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table("H")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.main.solo_begin_targeting(_unit("Mine"), true)
	assert_bool(SoloHarness.targeting_unit(_t.main) != null).override_failure_message("no pick is open:\n" + _said()).is_true()
	await _drop(how)
	assert_bool(SoloHarness.targeting_unit(_t.main) == null).override_failure_message("the pick is still open").is_true()


func test_a_new_board_question_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	ReplacedTable.set_new_board_asked(_t.main, {"seed": 7})
	await _drop(how)
	assert_dict(ReplacedTable.new_board_asked(_t.main)).override_failure_message("a late yes would lay the old board").is_empty()


func test_a_room_rules_card_belongs_to_the_room_not_the_table(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	ReplacedTable.receive_rules_proposal(_t.main, 2)
	await get_tree().process_frame
	assert_bool(ReplacedTable.rules_proposal_pending(_t.main)).is_true()
	await _drop(how)
	assert_bool(ReplacedTable.rules_proposal_pending(_t.main)).override_failure_message("the room card went with the table").is_true()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(RulesAutomation.Level.MANUAL)


## The records whose rule grant was revoked are noted beside the spell list; they belong to the table they were played on.
func test_the_ended_records_leave_with_the_table(how: String, test_parameters := BOTH) -> void:
	await _table("H")
	ReplacedTable.note_ended_record(_t.main, {"grants_rule": "Furious", "spell": "Blessing"})
	await _drop(how)
	assert_array(ReplacedTable.ended_records(_t.main)).override_failure_message("records of the old table are kept").is_empty()


## The other table's question card is open when the table goes: the card goes with it, and that is no answer: nothing is
## sent, nothing changes, no line on the new table.
func test_the_other_tables_question_closes_with_its_table(question: String, how: String, test_parameters := [
		["rules", "load"], ["rules", "clear"], ["rules", "remote"], ["rules", "host load"], ["board", "load"], ["board", "clear"],
		["board", "remote"], ["board", "host load"]]) -> void:
	await _table("O")
	if question == "rules":
		ReplacedTable.receive_rules_proposal(_t.main, 2)
	else:
		await _t.table_feet(Vector2(4, 4))
		_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
		assert_bool(_t.main.apply_generated_board(BOARD)).override_failure_message("no board on the table").is_true()
		for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
			for model: ModelInstance in unit.models:
				model.node.global_position.x = 40.0   # a new board is asked for only while nothing stands on the table
		var rec := GeneratedBoard.resolve("tiefwerk", 913825)
		rec["layout"] = str(_t.main.generated_board().get("layout", ""))
		_t.net.command_received.emit("propose_new_board", {"board": rec}, 2)
	await E2EBoot.settle(get_tree())
	var cards := func() -> Array:
		return _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())
	assert_int((cards.call() as Array).size()).override_failure_message("no question is open:\n" + _said()).is_equal(1)
	var sent: int = _t.net.wire.size()
	var said := _t.lines.size()
	await _drop(how)
	if question == "rules":
		assert_int((cards.call() as Array).size()).override_failure_message("the room card went with the table").is_equal(1)
	else:
		assert_array(cards.call()).override_failure_message("the old question is still open").is_empty()
	var answered: Array = _t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool:
		return str(f["t"]) == "rules_wish" or str(f["t"]).contains("new_board"))
	assert_array(answered).override_failure_message("closing it answered the other table").is_empty()
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("board stays") or l.contains("stay manual"))) \
		.override_failure_message("closing it wrote a line").is_empty()


## The computer's action waits for its player's answer when the table is cleared: the question goes, one line says why the
## action was cut, and nothing of it follows.
@warning_ignore("unused_parameter")
func test_clear_table_ends_a_computer_action_that_waits(action: String, test_parameters := [["shot"], ["charge"], ["card"]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 6.0 if action == "charge" else 14.0, 0.0,
		{"name": "Weapon", "range_in": 0 if action == "charge" else 24, "attacks": 8, "count": 1, "rules": []})
	foe.unit_properties["quality"] = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Versatile Defense"] if action == "card" else [])
	mine.unit_properties["defense"] = 6
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var open := func() -> bool: return _card("Versatile Defense") != null if action == "card" else SoloHarness.model_pick_open(_t.main)
	var until := Time.get_ticks_msec() + 30000
	while not open.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(open.call()).override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	await _drop("clear")   # the computer's action is over on its own table before it goes
	var said := _t.lines.size()
	until = Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(open.call()).override_failure_message("the old question stands on the cleared table").is_false()
	var after: Array = _t.lines.slice(said)
	assert_array(after).override_failure_message("after Clear Table: %s" % [after]).is_empty()


func _card(title: String) -> PromptCard:
	for card in _t.main.find_children("*", "PromptCard", false, false):
		if (card as PromptCard).title == title and not card.is_queued_for_deletion():
			return card
	return null


## Online the guest is asked for its saves when the table goes: the released question ends in silence.
func test_a_released_save_roll_is_silent(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var owner := OwnerResend.new(_t.main)
	var faces := ["not answered"]
	(func() -> void: faces[0] = await owner.owner_roll(_unit("Foe"), 3, 4, "defense", "defense", {"what": "3 saves"})).call()
	await get_tree().process_frame
	var said := _t.lines.size()
	await _drop(how)
	for _i in 60:
		await get_tree().process_frame
	assert_that(faces[0]).override_failure_message("the old roll answered: %s\n%s" % [faces, _said()]).is_null()
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("Foe") or l.contains("no answer"))) \
		.override_failure_message("the old rule speaks:\n" + _said()).is_empty()


func test_a_released_choice_is_silent(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var picked := [null]
	(func() -> void: picked[0] = await SoloHarness.owner_choice(_t.main, _unit("Foe"), "wound_alloc:a:b:0", ["x", "y"], {})).call()
	await get_tree().process_frame
	await _drop(how)
	for _i in 60:
		await get_tree().process_frame
	assert_str(str(picked[0])).is_equal("")
	assert_bool(_said().contains("no answer")).override_failure_message("the old rule speaks:\n" + _said()).is_false()


## The host comes back after an outage and sends the same table again: it is not replaced, so the question the other
## table still waits on stays open.
func test_a_rejoin_of_the_host_keeps_the_other_tables_question() -> void:
	await _table("O")
	_t.seat_guest(30.0)
	ReplacedTable.receive_rules_proposal(_t.main, 2)
	await get_tree().process_frame
	await _drop("rejoin")
	assert_int(_t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion()).size()) \
		.override_failure_message("the other table's question is gone:\n" + _said()).is_equal(1)


## A question left open by the cut closes when the host's table number shows it was replaced while the guest was away.
func test_a_question_left_open_by_the_cut_closes_when_the_hosts_table_changed() -> void:
	await _table("O")
	_t.seat_guest(30.0)
	ReplacedTable.receive_rules_proposal(_t.main, 2)
	await get_tree().process_frame
	var cards := func() -> Array:
		return _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())
	assert_int((cards.call() as Array).size()).override_failure_message("no question is open:\n" + _said()).is_equal(1)
	_t.net.is_host = false   # from here on this table is the guest's, with no number yet
	_t.net.table_number.leave_room()
	await ReplacedTable.receive_table(_t.main, false, 1)
	await E2EBoot.settle(get_tree())
	assert_int((cards.call() as Array).size()).override_failure_message("the same table dropped the question").is_equal(1)
	await ReplacedTable.receive_table(_t.main, false, 2)   # the host replaced its table while the guest was cut off
	await E2EBoot.settle(get_tree())
	assert_int((cards.call() as Array).size()).override_failure_message("the room card went with the table").is_equal(1)


## An incoming save has no model rings. A rejoin keeps it open, but even a replacement
## without request_cancelled must close the card before any roll or reply.
func test_a_guest_keeps_the_save_card_only_until_the_host_loads() -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.net.is_host = false
	_t.net.my_slot = 2
	SoloHarness.auto_saves(_t.main, false)
	var owner := OwnerResend.new(_t.main)
	var cards := func() -> int:
		return _t.main.find_children("*", "PromptCard", true, false).filter(func(c: PromptCard) -> bool:
			return c.visible and c.title.to_lower().contains("incoming fire")).size()
	owner.owner_receives({"req": 4, "rs": "game", "unit": _unit("Foe").unit_id, "kind": "defense",
		"count": 2, "target": 4, "ask": {"weapon": "Rifles", "striker": "Raiders", "defense": 4, "ap": 0}}, 1)
	await _t.runner.simulate_frames(3)
	assert_int(cards.call()).is_equal(1)
	await _drop("rejoin")
	assert_int(cards.call()).is_equal(1)
	await _drop("host load")
	assert_int(cards.call()).is_zero()
	assert_int(owner.dice_log_count()).is_zero()
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")).is_empty()


## Only the host's load marks its table as a new one; a join or rejoin sends the same table. Every full sync also
## carries the host's table number, so a returning guest can tell a replacement it missed while away.
func test_the_host_says_whether_its_table_is_a_new_one(after_load: bool, test_parameters := [[true], [false]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	ReplacedTable.send_table(_t.main, after_load)
	var frames: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")
	assert_int(frames.size()).is_equal(1)
	var state: Dictionary = (frames[0]["p"] as Dictionary)["state"]
	assert_bool(bool(state.get("table_replaced", false))).is_equal(after_load)
	assert_array(state.get("table_number", [])).override_failure_message("the host's table number is missing").has_size(2)


## The number the host sends a joining peer now: [identity of the room, count].
func _sent_number() -> Array:
	ReplacedTable.send_table(_t.main, false)
	var frames: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")
	var state: Dictionary = (frames.back()["p"] as Dictionary)["state"]
	var number: Array = state.get("table_number", [])
	assert_array(number).override_failure_message("the host sends no table number").has_size(2)
	return number if number.size() == 2 else ["", -1]


## The host counts every table it replaces: a load, Clear Table, and loading the same save again. The room stays the same.
func test_the_host_counts_every_table_it_replaces() -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var before := _sent_number()
	for how: String in ["load", "clear", "load"]:
		await _drop(how)
		var after := _sent_number()
		assert_int(after[1]).override_failure_message("%s did not count a new table" % how).is_equal(int(before[1]) + 1)
		assert_str(after[0]).override_failure_message("%s changed the room's identity" % how).is_equal(str(before[0]))
		before = after


## The host's full tables reach a guest faster than it builds them, or its link drops in the middle of a build and the
## return brings the next one: it stops the older one, ends with the newest and reports only that one as standing.
func test_two_tables_in_a_row_end_on_the_newest(link_drops: bool, test_parameters := [[false], [true]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	ReplacedTable.send_table(_t.main, true)
	_unit("Foe").unit_properties["name"] = "Second"
	ReplacedTable.send_table(_t.main, true)
	var states: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state") \
		.map(func(f: Dictionary) -> Dictionary: return ((f["p"] as Dictionary)["state"] as Dictionary).duplicate(true))
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.wire.clear()
	var ended: Array = []
	ReplacedTable.build_full_table(_t.main, states[0], ended)
	assert_array(ended).override_failure_message("fixture: the first table was built within one step").is_empty()
	await get_tree().process_frame   # the first figure of the older table is being built
	if link_drops:
		ReplacedTable.link_drops(_t.main)
	await ReplacedTable.build_full_table(_t.main, states[1], ended)
	await E2EBoot.settle(get_tree())
	var names: Array = _t.main.opr_army_manager.get_all_game_units().map(func(u: GameUnit) -> String: return u.get_name())
	names.sort()
	assert_array(names).override_failure_message("the guest did not end with the newest table").is_equal(["Mine", "Second"])
	var figures: int = _t.main.object_manager.get_children().filter(func(n: Node) -> bool: return n.is_in_group("opr_unit") \
		and not n.is_queued_for_deletion()).size()
	assert_int(figures).override_failure_message("%d figures stand for two units: the older build went on" % figures).is_equal(2)
	var over: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" \
		and str(f["p"]["m"]) == "sync_peer_busy" and not f["p"]["a"][0])
	assert_int(over.size()).override_failure_message("the older table was built to its end as well").is_equal(2 if link_drops else 1)
	var reports: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "table_stands")
	assert_array(reports.map(func(f: Dictionary) -> int: return int(f["p"]["attempt"]))) \
		.override_failure_message("the guest reports another table than the newest").is_equal([int(states[1].get("attempt", -1))])


## The same at the very frame that counts: the build waits one frame before it sets a figure, and its table goes in it.
func test_a_build_stopped_while_it_waits_sets_no_last_figure() -> void:
	await _table("O")
	var saver: Node = _t.main.save_manager
	for goes: bool in [false, true]:
		var figure: Dictionary = saver._serialize_object((_unit("Foe").models[0] as ModelInstance).node)
		figure["network_id"] = 987654 + int(goes)
		saver._deserialize_game_units([_unit("Foe").to_dict()])
		var generation: int = await saver.begin_restore()
		var landed: Array = []
		var set_one := func() -> void: landed.append(await saver._deserialize_object(figure, generation))
		set_one.call()
		assert_array(landed).override_failure_message("fixture: the figure stood within the same step").is_empty()
		if goes:
			saver.reset_restore_lock()   # the link drops
		await E2EBoot.settle(get_tree())
		saver.end_restore(generation)
		assert_array(landed).override_failure_message("table gone: %s" % goes).is_equal([not goes])
		assert_bool(_t.main.object_manager.find_by_network_id(987654 + int(goes)) != null) \
			.override_failure_message("table gone: %s, the last figure" % goes).is_equal(not goes)


## A full table that comes late or a second time, through the guest's receiver, changes nothing: the build of the newest
## goes on, what is held for it stays held, and nothing is built or reported again.
func test_a_late_full_table_changes_nothing(new_count: bool, building: bool,
		test_parameters := [[true, true], [true, false], [false, true], [false, false]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	ReplacedTable.send_table(_t.main, true)
	_unit("Foe").unit_properties["name"] = "Second"
	if new_count:
		_t.net.table_number.raise()
	ReplacedTable.send_table(_t.main, true)
	var states: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state") \
		.map(func(f: Dictionary) -> Dictionary: return ((f["p"] as Dictionary)["state"] as Dictionary).duplicate(true))
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.wire.clear()
	_t.net.table_rebuilding = _t.real_net().table_rebuilding
	_t.net.army_manager = _t.main.opr_army_manager
	var from_host := func(type: String, what: Variant) -> void:
		_t.net._on_raw_command(1, MPCommand.encode(type, 1, what, states[1]["table_number"] if type == "rpc" else []))
	var mine := _unit("Mine").unit_id
	from_host.call("sync_game_state", {"state": states[1]})
	from_host.call("rpc", {"m": "sync_unit_casts", "a": [mine, 3]})   # sent after the newest table
	if not building:
		await _t.main.save_manager.restore_settled()
		await E2EBoot.settle(get_tree())
		_t.net.hand_out_held()
		assert_int(_unit("Mine").casts_current).override_failure_message("fixture: the held message was not handed out").is_equal(3)
	from_host.call("sync_game_state", {"state": states[0]})
	from_host.call("sync_game_state", {"state": states[1]})
	await _t.main.save_manager.restore_settled()
	await E2EBoot.settle(get_tree())
	_t.net.hand_out_held()
	assert_object(_unit("Second")).override_failure_message("the older table was built over the newest").is_not_null()
	assert_int(_unit("Mine").casts_current).override_failure_message("what was held for the newest table is lost").is_equal(3)
	var reports: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "table_stands")
	assert_array(reports.map(func(f: Dictionary) -> int: return int(f["p"]["attempt"]))) \
		.override_failure_message("the guest built a table that came late or twice").is_equal([int(states[1]["attempt"])])


## The other table's Clear Table cannot be waited for. The shot that wakes after it takes no further step, and the core
## is not asked about a unit that is gone.
func test_an_attack_that_wakes_after_the_table_is_gone_takes_no_step() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 14.0, 0.0, {"name": "Weapon", "range_in": 24, "attacks": 8, "count": 1, "rules": []})
	foe.unit_properties["quality"] = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0)
	mine.unit_properties["defense"] = 6
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var until := Time.get_ticks_msec() + 30000
	while not SoloHarness.model_pick_open(_t.main) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(SoloHarness.model_pick_open(_t.main)).override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	await assert_error(func() -> void: await _clear_from_the_other_table()).is_success()


func _clear_from_the_other_table() -> void:
	ReplacedTable.remote_clear(_t)
	await get_tree().create_timer(3.0).timeout


func _asked() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")


## Start a throw or a question for the guest's unit; `result` gets what the waiting rule is told.
func _ask_the_guest(asks: String, result: Array) -> void:
	if asks == "roll":
		var owner := OwnerResend.new(_t.main)
		result[0] = await owner.owner_roll(_unit("Foe"), 3, 4, "defense", "defense", {"what": "3 saves"})
	elif asks == "place":
		result[0] = await OwnerResend.new(_t.main).owner_spots(_unit("Foe"), [])
	else:
		result[0] = await SoloHarness.owner_choice(_t.main, _unit("Foe"), "wound_alloc:a:b:0", ["x", "y"], {})


## Nothing of the old rule follows: no answer for it (dice: null, they are called off), no throw in the guest's name, no line.
func _assert_silent(result: Array, said: int) -> void:
	assert_bool(result[0] == null or str(result[0]) in ["", "[]"]).override_failure_message("the old rule got: %s\n%s" % [result, _said()]).is_true()
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("rolled their") or l.contains("no answer") \
		or l.contains("AI (Foe)") or l.contains("Waiting for"))).override_failure_message("the old rule speaks:\n" + _said()).is_empty()


## The guest leaves, the link is lost or its answer arrives, and before the waiting rule wakes the table is cleared.
func test_what_happens_just_before_a_clear_starts_nothing(asks: String, before: String, test_parameters := [["roll", "leaves"],
		["roll", "link lost"], ["roll", "answers"], ["choice", "leaves"], ["choice", "link lost"], ["choice", "answers"]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var result := ["not answered"]
	_ask_the_guest(asks, result)
	await get_tree().process_frame
	assert_int(_asked().size()).override_failure_message("the guest is asked").is_equal(1)
	var said := _t.lines.size()
	match before:
		"leaves":
			_t.guest_leaves()   # no frame in between: the waiting rule is released one frame later
		"link lost":
			ReplacedTable.lose_the_link(_t.main, "rejoin fails")
		"answers":
			_t.answer_owner(int((_asked()[0]["p"] as Dictionary)["req"]), [6, 6, 6] if asks == "roll" else ["y"])
	await ReplacedTable.clear_table(_t.main)
	for _i in 90:
		await get_tree().process_frame
	_assert_silent(result, said)
	assert_int(_asked().size()).is_equal(1)


## The returning guest has no seat yet, so the request waits for one. The table is cleared meanwhile: nothing is sent to
## the guest who gets the seat back, and nothing is thrown for one who does not.
func test_a_request_that_waits_for_a_seat_ends_with_its_table(asks: String, seated_again: bool, test_parameters := [
		["roll", true], ["roll", false], ["choice", true], ["choice", false]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.net.peer_to_slot.erase(2)
	var result := ["not answered"]
	_ask_the_guest(asks, result)
	await get_tree().process_frame
	assert_int(_asked().size()).override_failure_message("nobody is seated to ask").is_equal(0)
	var said := _t.lines.size()
	await ReplacedTable.clear_table(_t.main)
	if seated_again:
		_t.net.peer_to_slot[2] = 2
	await get_tree().create_timer(5.0).timeout   # past the bounded wait for a seat
	assert_int(_asked().size()).override_failure_message("the old request is sent after all:\n" + _said()).is_equal(0)
	_assert_silent(result, said)


## What this table itself asked ends when the host's rejoin rebuilds it: the action that asked is over. The other table is
## told, and a late answer counts for nothing. RED: the request waited on for its whole two minutes and then threw the dice
## of the old action, two rounds later, into the one that was running.
func test_a_rejoin_ends_what_this_table_asked(asks: String, test_parameters := [["roll"], ["choice"], ["place"]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var result := ["not answered"]
	_ask_the_guest(asks, result)
	await get_tree().process_frame
	assert_int(_asked().size()).override_failure_message("the other table is asked").is_equal(1)
	var said := _t.lines.size()
	await _drop("rejoin")
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_cancelled").size()) \
		.override_failure_message("the other table still shows the question").is_equal(1)
	_t.answer_owner(int((_asked()[0]["p"] as Dictionary)["req"]), [6, 6, 6] if asks == "roll" else ["y"])
	for _i in 30:
		await get_tree().process_frame
	_assert_silent(result, said)
