extends GdUnitTestSuite
## A table that is loaded over or cleared takes its open picks, proposals, actions and questions with it, without a word
## in the old rule's name. Real: the main scene, the Load dialog's hand-over, the menu's Clear Table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const OwnerResend := preload("res://test/support/owner_resend_harness.gd")
const SAVE := "user://replaced_table.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOTH := [["load"], ["clear"]]

var _t: SkirmishTable


func after_test() -> void:
	CommandPicks.picking = null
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
	else:
		ReplacedTable.clear_table(_t.main)
	await E2EBoot.settle(get_tree())


func _said() -> String:
	return "\n".join(_t.lines)


func test_a_command_pick_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table("H")
	CommandPicks.picking = _unit("Mine")
	await _drop(how)
	assert_bool(CommandPicks.picking == null).override_failure_message("the pick holds a unit of the old table").is_true()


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


func test_a_rules_proposal_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	assert_bool(_t.main.propose_rules_automation()).is_true()
	await _drop(how)
	assert_bool(ReplacedTable.rules_proposal_pending(_t.main)).override_failure_message("a late yes would switch this table").is_false()


## The records whose rule grant was revoked are noted beside the spell list; they belong to the table they were played on.
func test_the_ended_records_leave_with_the_table(how: String, test_parameters := BOTH) -> void:
	await _table("H")
	ReplacedTable.note_ended_record(_t.main, {"grants_rule": "Furious", "spell": "Blessing"})
	await _drop(how)
	assert_array(ReplacedTable.ended_records(_t.main)).override_failure_message("records of the old table are kept").is_empty()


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
	var said := _t.lines.size()
	await _drop("clear")
	until = Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(open.call()).override_failure_message("the old question stands on the cleared table").is_false()
	var after: Array = _t.lines.slice(said)
	assert_array(after).override_failure_message("after Clear Table: %s" % [after]) \
		.contains_exactly(["Foe's action is cut short and has no effect: the table was replaced"])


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
	var faces := [null]
	(func() -> void: faces[0] = await owner.owner_roll(_unit("Foe"), 3, 4, "defense", "defense", {"what": "3 saves"})).call()
	await get_tree().process_frame
	var said := _t.lines.size()
	await _drop(how)
	for _i in 60:
		await get_tree().process_frame
	assert_array(faces[0]).override_failure_message("the old roll answered: %s\n%s" % [faces, _said()]).is_empty()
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
