extends GdUnitTestSuite
## Every online message about the table names the table it was written for. A file that is loaded a second time brings the
## same units back, so an old message still finds its unit there: the number alone tells the two tables apart.
## Real: the main scene on the host's online seat, the manager's receiver, the Load dialog's hand-over.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://numbered_messages.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOARD := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}
const GUEST := 2

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _host() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(30.0)


## A message of the guest, as the relay hands it to the host's receiver.
func _arrives(type: String, what: Variant, number: Array) -> void:
	_t.net._on_raw_command(GUEST, MPCommand.encode(type, 1, what, number))


func _foe() -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Foe")[0]


## What the guest sent before the host loaded the file again changes no unit, no turn, no line and no vote there.
func test_a_message_of_the_table_before_the_load_does_nothing(what: String, args: Array, test_parameters := [
		["sync_model_wounds", ["", 0, 5, true]],
		["sync_unit_activation", ["", true, 1]],
		["sync_log_event", [0, "Foe holds its ground.", false, ""]],
		["_rpc_report_ready", [true]]]) -> void:
	await _host()
	_t.net.army_manager = _t.main.opr_army_manager
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only a figure on the table is saved with it
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	if what == "_rpc_report_ready":
		_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	var lines: Array = []
	_t.net.remote_log_event_received.connect(func(_c: int, text: String, _ai: bool, _d: String) -> void: lines.append(text))
	var turns: Array = []   # the host may take an activation back at once, out of turn: that it was heard counts here
	_t.net.remote_activation_updated.connect(func(unit: GameUnit) -> void: turns.append(unit.get_name()))
	var older: Array = _t.net.table_number.wire()
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	var filled: Array = args.map(func(a: Variant) -> Variant: return _foe().unit_id if a is String and a == "" else a)
	if what == "sync_log_event":
		filled = args
	var seen := func() -> Array:
		return [(_foe().models[0] as ModelInstance).wounds_current, _foe().is_activated, lines.duplicate(), _t.net.is_slot_ready(2), turns.duplicate()]
	var before: Array = seen.call()
	_arrives("rpc", {"m": what, "a": filled}, older)
	assert_array(seen.call()).override_failure_message("a message of the old table reached the new one").is_equal(before)
	_arrives("rpc", {"m": what, "a": filled}, _t.net.table_number.wire())
	assert_array(seen.call()).override_failure_message("fixture: the same message for this table did nothing").is_not_equal(before)


## The guest's army was arriving when the host cleared the table: what had come goes with that table, the loading panel closes,
## and units that still come do not complete it on the empty table.
func test_an_army_that_was_arriving_ends_with_its_table() -> void:
	await _host()
	Import.wire_army_receivers(_t.main, _t.net)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var older: Array = _t.net.table_number.wire()
	var list_unit := {"unit_id": "new", "unit_properties": {"player_id": 2}, "models": [{"properties": {"player_id": 2}}]}
	var figure := {"type": "opr_unit", "game_unit_id": "new", "network_id": 2 * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 1,
		"model_index": 0}
	_arrives("rpc", {"m": "sync_army_header", "a": [2, "List", 1]}, older)
	assert_bool(Import.army_syncing(_t.main)).override_failure_message("fixture: no army is arriving").is_true()
	await ReplacedTable.guest_asks_to_clear(_t.main, older)
	assert_array(_t.net.table_number.wire()).override_failure_message("fixture: the host did not clear").is_not_equal(older)
	assert_bool(Import.army_syncing(_t.main)).override_failure_message("the old table's army still loads").is_false()
	_arrives("rpc", {"m": "sync_army_unit", "a": [list_unit, [figure], 2]}, _t.net.table_number.wire())
	_arrives("rpc", {"m": "sync_army_complete", "a": [2, {}, []]}, _t.net.table_number.wire())
	await E2EBoot.settle(get_tree())
	assert_array(_t.main.opr_army_manager.get_all_game_units()).override_failure_message("the old army stands on the new table").is_empty()


## The guest's Yes to a board that was asked for on the table before lays none, and the question that is open for the new
## table waits for its own answer.
@warning_ignore("unused_parameter")
func test_a_late_yes_lays_no_board(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _host()
	await _t.table_feet(Vector2(4, 4))
	_t.net.validated_peers[GUEST] = true
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(_t.main.apply_generated_board(BOARD)).override_failure_message("fixture: seed 42's board is laid").is_true()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_bool(_t.main.new_board()).is_true()
	var older: Array = _t.net.table_number.wire()
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_bool(_t.main.new_board()).override_failure_message("fixture: %s" % _t.main.new_board_refusal()).is_true()
	var asked: Dictionary = (_t.net.wire.filter(func(f: Dictionary) -> bool:
		return str(f["t"]) == "ask_new_board").back()["p"] as Dictionary)["board"]
	var stands: String = GeneratedBoard.code(_t.main.generated_board())
	_arrives("answer_new_board", {"id": 2, "why": ""}, older)
	assert_str(GeneratedBoard.code(_t.main.generated_board())).override_failure_message("the old Yes laid a board").is_equal(stands)
	_arrives("answer_new_board", {"id": 2, "why": ""}, _t.net.table_number.wire())
	assert_str(GeneratedBoard.code(_t.main.generated_board())).is_equal(GeneratedBoard.code(asked))


## A guest whose table came without a number asks for it again. The host sends its numbered table to that guest, and only
## to one that has passed the door.
func test_the_host_sends_its_table_to_a_guest_that_asks(validated: bool, test_parameters := [[true], [false]]) -> void:
	await _host()
	if validated:
		_t.net.validated_peers[GUEST] = true
	_t.net.wire.clear()
	_arrives("request_game_state", {}, [])
	var tables: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")
	assert_int(tables.size()).is_equal(int(validated))
	if validated and not tables.is_empty():
		assert_int(tables[0]["to"]).is_equal(GUEST)
		assert_array(((tables[0]["p"] as Dictionary)["state"] as Dictionary)["table_number"]).is_equal(_t.net.table_number.wire())
