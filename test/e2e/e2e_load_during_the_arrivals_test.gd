extends GdUnitTestSuite
## A file saved while the round's Ambush arrivals are open is loaded: the arrivals go on where the file was saved, and only then the round
## opens. Nothing that came before is done twice. Real: the main scene, the round start and the file through the Load dialog's hand-over.
## `fresh` = a table that has not played yet, as after the game's start.

const Reserve := preload("res://test/support/reserve_facade.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
static var SAVE := "user://open_arrivals_%d.nml" % OS.get_process_id()   # two runs on one machine must not share the file
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const ASKED := "place ONE reserve unit"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	SoloController.mission_reset("end", {})
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _unit(called: String) -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


func _held(called: String, z_in: float, rules: Array = [], player := 1) -> GameUnit:
	var unit := _t.unit("gf", player, called, 1, 12, -200.0, z_in, BLADE, rules)
	unit.unit_properties["ambush_reserve"] = true
	return unit


## Two units of the computer's on the table, the player's "Reserve" off it.
func _table(round_number := 2, rules: Array = []) -> void:
	_t = await SkirmishTable.boot(self, "S")
	for i in 2:
		_t.unit("gf", 2, "Foe%d" % i, 1, 12, 20.0, 12.0 * i, BLADE)
	_held("Reserve", 0.0, rules)
	_t.main.opr_army_manager.current_round = round_number


## The models stand where a file's models stand, so that the save holds them.
func _stand() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			if model.node.get_parent() != _t.main.object_manager:
				model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")


func _until(ready: Callable, limit_ms := 12000) -> bool:
	var end := Time.get_ticks_msec() + limit_ms
	while not ready.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return ready.call()


## After the load. False ends the case: what follows needs the open question.
func _asked_again(called := "Reserve") -> bool:
	var asked := await _asked(called)
	assert_bool(asked).override_failure_message("nobody asks again: %s" % [_t.lines]).is_true()
	return asked


## The player is asked, and `called` may arrive.
func _asked(called := "Reserve") -> bool:
	return await _until(func() -> bool:
		return Reserve.prompt_open(_t.main) and Reserve.prompt_text(_t.main).contains(ASKED) and Reserve.in_arrival_pool(_t.main, _unit(called)))


## Saves, and loads the file into this table or a fresh one. Returns how many lines the log held before the load.
func _save_and_load(fresh := false) -> int:
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	return await _load_into(fresh)


func _load_into(fresh: bool) -> int:
	if fresh:
		_t.teardown()
		_t = await SkirmishTable.boot(self, "H", false)
	var said := _t.lines.size()
	await _load()
	return said


func _load(joins_a_room := false) -> void:
	var loaded := [false]
	_t.main.save_manager.load_completed.connect(func(_count: int) -> void: loaded[0] = true, CONNECT_ONE_SHOT)
	SoloHarness.load_file(_t.main, SAVE)   # not awaited: it goes on into the question
	if joins_a_room:
		_t.net.is_host = false
	# A load waits up to 30 s for the live miniature catalogue (ScenarioLoader.prepare_models).
	assert_bool(await _until(func() -> bool: return loaded[0], 40000)).override_failure_message("fixture: the file does not load").is_true()
	await _t.runner.simulate_frames(4)


func _done(prefix := "Foe") -> int:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with(prefix) and u.is_activated).size()


func _place(called: String, z_in: float, x_in := -20.0) -> void:
	for model: ModelInstance in _unit(called).models:
		model.node.global_position = Vector3(x_in, 0.0, z_in) * SkirmishTable.INCH
	Reserve.confirm_placed(_t.main)
	await _t.runner.simulate_frames(4)


func _since(said: int, needle: String) -> int:
	return _t.lines.slice(said).filter(func(l: String) -> bool: return l.contains(needle)).size()


## The question is open again and nobody has acted. After the answer the right side opens the round.
func test_the_question_comes_back(only_reserves: bool, fresh: bool, player_opens: bool, test_parameters := [
		[true, false, false], [true, true, false], [false, true, false], [true, true, true]]) -> void:
	await _table()
	if not only_reserves:
		_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
	_stand()
	RoundHarness.set_ai_took_last(_t.main, player_opens)
	Reserve.solo_round_and_opener(_t.main)
	assert_bool(await _asked()).is_true()
	await _save_and_load(fresh)
	if not await _asked_again():
		return
	assert_int(_done()).override_failure_message("the computer acted before the answer: %s" % [_t.lines]).is_equal(0)
	await _place("Reserve", 0.0)
	assert_bool(SoloController.unit_in_reserve(_unit("Reserve"))).is_false()
	var due := 0 if player_opens else 1
	assert_bool(await _until(func() -> bool: return _done() >= due and not Reserve.computer_busy(_t.main))).is_true()
	assert_int(_done()).override_failure_message("who opens the round: %s" % [_t.lines]).is_equal(due)
	await SoloHarness.human_activation(_t.main, _unit("Reserve"))
	if only_reserves:   # it was the player's last unit: the computer plays the rest, and round 3 begins
		assert_bool(await _until(func() -> bool: return _t.main.opr_army_manager.current_round == 3)).override_failure_message("the round's end: %s" % [_t.lines]).is_true()
		assert_int(_since(0, "Foe0 ") * _since(0, "Foe1 ")).override_failure_message("each acts once: %s" % [_t.lines]).is_equal(1)
	else:
		assert_bool(await _until(func() -> bool: return _done() == due + 1)).override_failure_message("the reply: %s" % [_t.lines]).is_true()
		assert_int(_t.main.opr_army_manager.current_round).is_equal(2)


## Growth and recovery come before the arrivals. They were done when the file was saved.
func test_what_came_before_is_not_done_twice() -> void:
	await _table()
	var grower := _t.unit("gf", 1, "Hive", 1, 12, -20.0, 20.0, BLADE, ["Piercing Growth", "Battleborn"])
	grower.unit_properties["faction_folder"] = "alien_hives"
	grower.is_shaken = true
	_stand()
	Reserve.solo_round_and_opener(_t.main)
	assert_bool(await _asked()).is_true()
	var before := [int(grower.unit_properties.get("growth_piercing_growth", 0)), grower.is_shaken]
	assert_int(_since(0, "recovers from Shaken") + _since(0, "stays Shaken")).is_equal(1)
	var said := await _save_and_load(true)
	if not await _asked_again():
		return
	assert_int(_since(said, "recovers from Shaken") + _since(said, "stays Shaken")).override_failure_message("a second recovery die").is_equal(0)
	assert_array([int(_unit("Hive").unit_properties.get("growth_piercing_growth", 0)), _unit("Hive").is_shaken]).is_equal(before)


## Both sides place in turn. The file is saved at the player's second question: its first unit stays and nobody places twice in a row.
func test_placed_units_stay_and_the_sides_go_on_in_turn(second: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	_held("Second", 12.0)
	var late: Array = []
	for i in 2:
		late.append(_t.unit("gf", 2, "Late%d" % i, 1, 12, 200.0, 12.0 * i, BLADE))
	_stand()
	Reserve.hold_for_ai(_t.main, late)
	RoundHarness.set_ai_took_last(_t.main, false)   # so the computer places first
	Reserve.solo_round_and_opener(_t.main)
	assert_bool(await _asked()).is_true()
	assert_int(_waiting("Late")).is_equal(1)
	if second:
		await _place("Reserve", 0.0)
		assert_bool(await _asked("Second")).is_true()
		assert_int(_waiting("Late")).is_equal(0)
	var left := _waiting("Late")
	await _save_and_load(true)
	if not await _asked_again("Second"):
		return
	assert_int(_waiting("Late")).override_failure_message("the computer placed twice in a row: %s" % [_t.lines]).is_equal(left)
	assert_bool(SoloController.unit_in_reserve(_unit("Reserve"))).is_equal(not second)
	assert_bool(Reserve.in_arrival_pool(_t.main, _unit("Reserve"))).is_equal(not second)


func _waiting(prefix: String) -> int:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with(prefix) and SoloController.unit_in_reserve(u)).size()


## Saved in the pause after a unit of the computer's has landed. A player who keeps waiting is not asked again; one who still may place is next.
func test_a_file_from_the_computers_pause(waits: bool, test_parameters := [[true], [false]]) -> void:
	await _table()
	_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
	var late: Array = []
	for i in 3:
		late.append(_t.unit("gf", 2, "Late%d" % i, 1, 12, 200.0, 12.0 * i, BLADE))
	_stand()
	Reserve.hold_for_ai(_t.main, late)
	RoundHarness.set_ai_took_last(_t.main, false)   # so the computer places first
	SoloHarness.instant(_t.main, false)
	Reserve.solo_round_and_opener(_t.main)
	if waits:
		assert_bool(await _asked()).is_true()
		Reserve.keep_waiting(_t.main)
	var left := 1 if waits else 2
	assert_bool(await _until(func() -> bool: return _waiting("Late") == left)).is_true()
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	var said := await _save_and_load()
	SoloHarness.instant(_t.main)
	if waits:
		assert_bool(await _until(func() -> bool: return _done() + _done("Late") == 1)).override_failure_message("the round does not open").is_true()
		assert_int(_waiting("Late")).is_equal(0)
		assert_int(_since(said, "Your Ambush reserve keeps waiting")).override_failure_message("asked again: %s" % [_t.lines]).is_equal(0)
		assert_bool(Reserve.prompt_open(_t.main)).is_false()
	else:
		if not await _asked_again():
			return
		assert_int(_waiting("Late")).override_failure_message("the computer placed twice in a row: %s" % [_t.lines]).is_equal(left)


## Round 1: only Rapid Ambush arrives, and the round's Growth waits for it.
func test_round_one_goes_on_at_the_question(fresh: bool, test_parameters := [[false], [true]]) -> void:
	await _table(1, ["Rapid Ambush"])
	var grower := _t.unit("gf", 1, "Hive", 1, 12, -20.0, 20.0, BLADE, ["Piercing Growth"])
	grower.unit_properties["faction_folder"] = "alien_hives"
	_stand()
	_t.main.opr_army_manager.rule_state["pending_replies"] = 1   # the computer opens round 1
	Reserve.begin_round_one(_t.main)
	assert_bool(await _asked()).is_true()
	assert_int(int(grower.unit_properties.get("growth_piercing_growth", 0))).is_equal(0)
	var said := await _save_and_load(fresh)
	if not await _asked_again():
		return
	assert_int(_done()).is_equal(0)
	assert_int(_since(said, "reserves may arrive at the start of round 1")).is_equal(0)
	assert_bool(Reserve.computer_busy(_t.main)).override_failure_message("the computer's turn is not held back").is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _until(func() -> bool: return _done() == 1)).override_failure_message("the round does not open: %s" % [_t.lines]).is_true()
	assert_int(int(_unit("Hive").unit_properties.get("growth_piercing_growth", 0))).override_failure_message("the growth that waited").is_equal(1)


## A mission's reserves roll before they arrive. The die that was thrown counts.
func test_a_mission_reserve_rolls_once() -> void:
	await _table()
	for called in ["Reserve", "Second"]:
		if called == "Second":
			_held("Second", 12.0)
		_unit(called).unit_properties["mission_reserve"] = true
	_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
	_stand()
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	Reserve.set_mission(_t.main, "the_rescue")
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1])).is_true()
	Reserve.solo_round_and_opener(_t.main)
	assert_bool(await _until(func() -> bool: return Reserve.prompt_open(_t.main))).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	assert_int(_since(0, "Reserve roll:")).is_equal(2)
	var pool := ["Reserve", "Second"].map(func(called: String) -> bool: return Reserve.in_arrival_pool(_t.main, _unit(called)))
	assert_int(pool.count(true)).is_equal(1)
	var said := await _save_and_load(true)
	assert_bool(await _until(func() -> bool: return Reserve.prompt_open(_t.main))).override_failure_message("nobody asks again: %s" % [_t.lines]).is_true()
	assert_int(_since(said, "Reserve roll:")).override_failure_message("rolled again: %s" % [_t.lines]).is_equal(0)
	assert_array(["Reserve", "Second"].map(func(called: String) -> bool: return Reserve.in_arrival_pool(_t.main, _unit(called)))).is_equal(pool)


## Two players against the computer: the host loads. The guest's table waits for the arrivals, and then learns who is on turn.
func test_a_guests_table_waits_for_the_arrivals(round_number: int, test_parameters := [[2], [1]]) -> void:
	await _table(round_number, ["Rapid Ambush"] if round_number == 1 else [])
	_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
	_stand()
	if round_number == 1:
		Reserve.begin_round_one(_t.main)
	else:
		Reserve.solo_round_and_opener(_t.main)
	assert_bool(await _asked()).is_true()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [2], 1)
	await _load()
	if not await _asked_again():
		return
	assert_array(_turns()).override_failure_message("nobody is on turn yet").not_contains([1, 2])
	Reserve.keep_waiting(_t.main)
	assert_bool(await _until(func() -> bool: return _turns().has(1))).override_failure_message("player 1 opens the round").is_true()
	assert_int(_done()).is_equal(0)


## The table the host sends after its load must not name a side on turn while the round's start still runs: the guest would act.
func test_the_sent_table_names_the_side_on_turn(computer: bool, moment: String, side: int, test_parameters := [
		[false, "arrivals", 0], [false, "own save", 0], [false, "mid round", 2], [true, "arrivals", 0], [true, "own save", 0]]) -> void:
	if computer:
		await _table()
		_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
		_stand()
	else:
		await _two_players(1)
	if moment == "own save":
		_t.main.opr_army_manager.rule_state["pending_round_start"] = 2
	elif moment == "mid round":
		SoloHarness.turn_to(_t.main, 2)
	elif computer:
		Reserve.solo_round_and_opener(_t.main)
	else:
		Reserve.start_round(_t.main, 2)
	if moment == "arrivals":
		assert_bool(await _until(func() -> bool: return Reserve.prompt_open(_t.main))).is_true()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	_t.net.connected_peers.append(42)
	await _load()
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "sync_game_state")
	assert_int(sent.size()).override_failure_message("fixture: the table goes out once").is_equal(1)
	assert_int(int(sent[0].p.state.turn_state)).is_equal(side)
	assert_bool(RoundHarness.is_alternation_active(_t.main)).is_equal(computer)


func _turns() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_turn_state").map(
		func(f: Dictionary) -> int: return int(f.p.a[0]))


## A file from after the arrivals asks nobody: the round goes on with the side that is due.
func test_closed_arrivals_stay_closed() -> void:
	await _table()
	_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
	_stand()
	RoundHarness.set_ai_took_last(_t.main, true)
	Reserve.solo_round_and_opener(_t.main)
	assert_bool(await _asked()).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _until(func() -> bool: return not Reserve.computer_busy(_t.main) and not Reserve.prompt_open(_t.main))).is_true()
	assert_int(_since(0, "stays in reserve")).is_equal(1)
	var said := await _save_and_load(true)
	await _t.runner.simulate_frames(30)
	assert_bool(Reserve.prompt_open(_t.main)).override_failure_message("asked again: %s" % [_t.lines]).is_false()
	assert_int(_since(said, "stays in reserve")).override_failure_message("the round starts again: %s" % [_t.lines]).is_equal(0)
	assert_int(_done()).is_equal(0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()


## A unit that its player keeps back gets one line when the arrivals are over, and it promises a next round only when there is one.
func test_a_unit_kept_back_gets_one_true_line(round_number: int, word: String, test_parameters := [
		[2, "stays in reserve, P1 is asked again next round."], [4, "is lost, this is the last round."]]) -> void:
	await _table(round_number)
	_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
	_stand()
	RoundHarness.set_ai_took_last(_t.main, true)
	Reserve.solo_round_and_opener(_t.main)
	assert_bool(await _asked()).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _until(func() -> bool: return not Reserve.computer_busy(_t.main) and not Reserve.prompt_open(_t.main))).is_true()
	assert_int(_since(0, "Reserve " + word)).override_failure_message("\n".join(_t.lines)).is_equal(1)
	assert_int(_since(0, "is lost") + _since(0, "next round")).override_failure_message("\n".join(_t.lines)).is_equal(1)


# --- Two players, no computer ---------------------------------------------------------------------


## Each player holds one unit back and has one on the table. `last` activated last in the round before, so the other side opens.
func _two_players(last: int, round_number := 2, rules: Array = [], seat := "H") -> void:
	_t = await SkirmishTable.boot(self, seat)
	_held("Reserve", 0.0, rules)
	_held("Theirs", 12.0, rules, 2)
	_t.unit("gf", 1, "Mine", 1, 12, -20.0, 20.0, BLADE)
	_t.unit("gf", 2, "Other", 1, 12, 20.0, 20.0, BLADE)
	_t.main.opr_army_manager.current_round = round_number
	RoundHarness.last_to_act(_t.main, last)
	_stand()


func _turn() -> int:
	return RoundHarness.hotseat_side_on_turn(_t.main)


func _opens(side: int) -> void:
	assert_bool(await _until(func() -> bool: return not Reserve.prompt_open(_t.main) and _turn() == side)) \
		.override_failure_message("P%d is on turn: %s" % [_turn(), _t.lines]).is_true()
	assert_bool(_t.main.opr_army_manager.rule_state.has("open_arrivals")).override_failure_message("a later file would ask again").is_false()
	assert_bool(await _t.start(_unit("Mine" if side == 1 else "Other"))).override_failure_message("the opener acts: %s" % [_t.lines]).is_true()


## The side that was asked is asked again, a unit that stands stays, and the right side opens the round.
func test_two_players_go_on_at_the_question(placed: bool, fresh: bool, test_parameters := [[false, true], [true, true], [false, false]]) -> void:
	await _two_players(1)
	if placed:   # player 2 holds one more: only who placed last says that player 1 is next
		_held("Late", -12.0, [], 2)
		_stand()
	Reserve.start_round(_t.main, 2)
	assert_bool(await _asked("Theirs")).is_true()
	if placed:
		await _place("Theirs", 0.0, 20.0)
		assert_bool(await _asked("Reserve")).is_true()
	await _save_and_load(fresh)
	if not await _asked_again("Reserve" if placed else "Theirs"):
		return
	assert_bool(SoloController.unit_in_reserve(_unit("Theirs"))).is_equal(not placed)
	if not placed:
		await _place("Theirs", 0.0, 20.0)
		assert_bool(await _asked("Reserve")).override_failure_message("the other side is next: %s" % [_t.lines]).is_true()
	await _place("Reserve", 0.0)
	if placed:
		assert_bool(await _asked("Late")).override_failure_message("then player 2 again: %s" % [_t.lines]).is_true()
		await _place("Late", -16.0, 20.0)
	assert_int(_waiting("Reserve") + _waiting("Theirs")).is_equal(0)
	await _opens(2)


## Who keeps waiting is not asked a second time in the round.
func test_a_player_who_waits_is_not_asked_again() -> void:
	await _two_players(1)
	_held("Second", -12.0)
	_stand()
	Reserve.start_round(_t.main, 2)
	assert_bool(await _asked("Theirs")).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _asked("Reserve")).is_true()
	var said := await _save_and_load(true)
	if not await _asked_again("Reserve"):
		return
	await _place("Reserve", 0.0)
	assert_bool(await _asked("Second")).override_failure_message("player 1 goes on alone: %s" % [_t.lines]).is_true()
	Reserve.keep_waiting(_t.main)
	await _opens(2)
	assert_int(_since(said, "P2 Ambush (round 2)")).override_failure_message("asked again: %s" % [_t.lines]).is_equal(0)


## The loaded arrivals can be saved again. The file still names the side that opens the round.
func test_a_second_save_keeps_the_opener() -> void:
	await _two_players(1)
	Reserve.start_round(_t.main, 2)
	assert_bool(await _asked("Theirs")).is_true()
	for i in 2:
		await _save_and_load(true)
		if not await _asked_again("Theirs"):
			return
	await _place("Theirs", 0.0, 20.0)
	if await _asked_again("Reserve"):
		await _place("Reserve", 0.0)
	await _opens(2)


## The save every new round makes by itself is written before its first die. The load plays the round's start, once.
func test_the_rounds_own_save(fresh: bool, test_parameters := [[true], [false]]) -> void:
	await _two_players(1, 1)
	var shaken := _t.unit("gf", 1, "Brave", 1, 12, -20.0, -20.0, BLADE, ["Battleborn"])
	shaken.is_shaken = true
	_stand()
	# The real autosave writes into the player's own slots. This one listens to the same signal and writes the test's file.
	_t.main.opr_army_manager.round_advanced.connect(func(_round: int) -> void: _t.main.save_manager.save_game(SAVE), CONNECT_ONE_SHOT)
	Reserve.next_round(_t.main)
	assert_bool(await _asked("Theirs")).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _asked("Reserve")).is_true()
	var said := await _load_into(fresh)
	if not await _asked_again("Theirs"):
		return
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_int(_since(said, "recovers from Shaken") + _since(said, "stays Shaken")).override_failure_message("one recovery die: %s" % [_t.lines]).is_equal(1)
	Reserve.keep_waiting(_t.main)
	assert_bool(await _asked("Reserve")).is_true()
	Reserve.keep_waiting(_t.main)
	await _opens(2)


## Saved between two activations, in an open one, and while the side that is not on turn answers a question.
func test_the_file_says_whose_turn_it_is(moment: String, fresh: bool, side: int, test_parameters := [
		["between", true, 2], ["between", false, 2], ["open", true, 2], ["asked", true, 2], ["older", true, 1]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.unit("gf", 1, "Mine", 1, 12, -10.0, 0.0, BLADE)
	_t.unit("gf", 1, "Squad", 3, 3, 0.0, 0.0, BLADE).unit_properties["defense"] = 6
	_t.unit("gf", 2, "Other", 1, 12, 12.0, 0.0, {"name": "Gun", "range_in": 24, "attacks": 8, "count": 1, "rules": []}).unit_properties["quality"] = 2
	_stand()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.end(_unit("Mine"))
	assert_int(_turn()).is_equal(2)
	if moment in ["open", "asked"]:
		assert_bool(await _t.start(_unit("Other"))).is_true()
	if moment == "asked":
		SoloHarness.instant(_t.main, false)
		SoloHarness.fire(_t.main, _unit("Other"), _unit("Squad"))
		assert_bool(await _until(func() -> bool: return SoloHarness.model_pick_open(_t.main))).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	if moment == "older":
		_t.main.save_manager.table_turn_getter = Callable()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	if not fresh:
		SoloHarness.turn_to(_t.main, 1)
	await _load_into(fresh)
	assert_int(_turn()).override_failure_message("P%d is on turn" % _turn()).is_equal(side)
	assert_bool(await _t.start(_unit("Other"))).is_equal(side == 2)


## A computer's table keeps its own order. Its file names no turn, and a two-player file brings its turn and its seats.
func test_the_turn_and_the_seats_belong_together(from: String, into: String, test_parameters := [["S", "H"], ["H", "S"]]) -> void:
	_t = await SkirmishTable.boot(self, from)
	_t.unit("gf", 1, "Mine", 1, 12, -20.0, 0.0, BLADE)
	_t.unit("gf", 2, "Other", 1, 12, 20.0, 0.0, BLADE)
	_stand()
	SoloHarness.turn_to(_t.main, 2)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	_t = await SkirmishTable.boot(self, into)
	await _load()
	assert_bool(RoundHarness.is_alternation_active(_t.main)).is_equal(from == "S")
	assert_int(_turn()).is_equal(1 if from == "S" else 2)
	assert_bool(await _t.start(_unit("Mine"))).is_equal(from == "S")


## Round 1 of two players: only Rapid Ambush arrives, and the round's Growth waits for both.
func test_round_one_of_two_players(fresh: bool, test_parameters := [[true], [false]]) -> void:
	await _two_players(TwoHumanTurn.NONE, 1, ["Rapid Ambush"])
	var grower := _t.unit("gf", 1, "Hive", 1, 12, -20.0, -20.0, BLADE, ["Piercing Growth"])
	grower.unit_properties["faction_folder"] = "alien_hives"
	_stand()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(await _asked("Reserve")).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _asked("Theirs")).is_true()
	await _save_and_load(fresh)
	if not await _asked_again("Theirs"):
		return
	assert_int(int(_unit("Hive").unit_properties.get("growth_piercing_growth", 0))).override_failure_message("before the arrivals are over").is_equal(0)
	Reserve.keep_waiting(_t.main)
	await _opens(1)
	assert_int(int(_unit("Hive").unit_properties.get("growth_piercing_growth", 0))).override_failure_message("the growth that waited").is_equal(1)


## A file written during the deployment, or before the first activation, keeps the side that opens. An older file names no side:
## player 1 opens, unless the players roll off again.
func test_a_loaded_game_keeps_who_opens(started: bool, older_file: bool, opener: int,
		test_parameters := [[true, false, 2], [false, false, 2], [false, true, 1]]) -> void:
	await _two_players(TwoHumanTurn.NONE, 1)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	SoloHarness.turn_to(_t.main, 2)
	if started:
		_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
		assert_bool(await _until(func() -> bool: return _opened(2) == 1)).override_failure_message(_said()).is_true()
	if older_file:
		_t.main.save_manager.table_turn_getter = Callable()
	await _save_and_load(true)
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_equal(not started)
	if not started:
		_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
		assert_bool(await _until(func() -> bool: return _opened(opener) == 1)).override_failure_message(_said()).is_true()
	await _opens(opener)


## A file saved after the roll-off, during the deployment, brings the winner and the dice back: nobody rolls again, and the winner
## still places first. A file saved in the game has none.
@warning_ignore("unused_parameter")
func test_a_loaded_deployment_keeps_the_roll_off(winner: int, started: bool, test_parameters := [[2, false], [1, false], [2, true]]) -> void:
	await _two_players(TwoHumanTurn.NONE, 1)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var thrown := {"p1": 3 if winner == 2 else 5, "p2": 4, "ties": [[2, 2]], "winner": winner}
	RollOffFacade.new(_t.main).deliver(DeploymentRollOff.CMD_RESULT, thrown, 1)
	if started:
		_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
		assert_bool(await _until(func() -> bool: return _opened(winner) == 1)).override_failure_message(_said()).is_true()
	await _save_and_load(true)
	var after := RollOffFacade.new(_t.main)
	assert_dict(after.online_result()).is_equal({} if started else thrown)
	assert_int(after.deploy_first_slot()).is_equal(0 if started else winner)
	assert_int(after.roll_off_shown().size()).is_equal(0 if started else 4)
	assert_int(_since(0, "Deployment roll-off")).override_failure_message(_said()).is_equal(0)
	if not started:
		var button := _t.main.find_child("RollOffButton", true, false) as Button
		assert_str(button.text).is_equal("Roll-off: P%d won" % winner)
		assert_bool(button.disabled).is_true()


## A damaged roll-off in the file is left out and the battle loads: the players roll off again.
func test_a_damaged_roll_off_is_left_out(kind: String, test_parameters := [["text"], ["pair"]]) -> void:
	await _two_players(TwoHumanTurn.NONE, 1)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var units: int = _t.main.opr_army_manager.get_all_game_units().size()
	var broken: Variant = "none" if kind == "text" else {"p1": 2, "p2": 5, "winner": 2, "ties": [[]]}
	_t.main.save_manager.roll_off_getter = func() -> Variant: return broken
	await _save_and_load(true)
	assert_int(_t.main.opr_army_manager.get_all_game_units().size()).is_equal(units)
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()
	var after := RollOffFacade.new(_t.main)
	assert_dict(after.online_result()).is_empty()
	assert_array(after.roll_off_shown()).is_empty()
	assert_bool((_t.main.find_child("RollOffButton", true, false) as Button).disabled).is_false()


## How often the log says that `side` opens round 1.
func _opened(side: int) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with("Round 1: P%d" % side) and l.contains(" goes first")).size()


func _said() -> String:
	return "\n".join(PackedStringArray(_t.lines))


## Player 2 won the roll-off: a file saved while the first arrivals are asked keeps that, also when it is saved a second time.
func test_the_roll_off_winner_opens_after_loads_too(fresh: bool, test_parameters := [[true], [false]]) -> void:
	await _two_players(TwoHumanTurn.NONE, 1, ["Rapid Ambush"])
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	SoloHarness.turn_to(_t.main, 2)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	for load_no in 2:
		if not await _asked_again("Theirs"):
			return
		await _save_and_load(fresh)
	if not await _asked_again("Theirs"):
		return
	Reserve.keep_waiting(_t.main)
	assert_bool(await _asked("Reserve")).is_true()
	Reserve.keep_waiting(_t.main)
	await _opens(2)
	assert_int(_opened(2)).override_failure_message(_said()).is_equal(1)


## A load asks at its start whether this player is a guest, and then waits for models. Who joins a room meanwhile starts no round there.
func test_a_player_who_became_a_guest_starts_no_round() -> void:
	await _two_players(1)
	Reserve.start_round(_t.main, 2)
	assert_bool(await _asked("Theirs")).is_true()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	await _load(true)
	await _t.runner.simulate_frames(20)
	assert_array(_turns()).override_failure_message("a guest named the side on turn: %s" % [_turns()]).is_empty()
	assert_bool(Reserve.prompt_open(_t.main)).is_false()


func _guest_joins() -> void:
	_t.net.peer_to_slot = {1: 1, 42: 2}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net.connected_peers.append(42)
	_t.seed_room([1, 2], RulesAutomation.Level.AUTOMATIC)


func _asks() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_ambush_turn")


## Online the host loads a file from one table or from a room. The guest gets the table, is asked for its own unit, and learns
## whose turn it is, and what the round brought, when both are done.
func test_a_guest_is_asked_on_after_the_hosts_load(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _two_players(1, 2, [], seat)
	_t.unit("gf", 1, "Hive", 1, 12, -20.0, -20.0, BLADE, ["Piercing Growth"]).unit_properties["faction_folder"] = "alien_hives"
	_stand()
	if seat == "O":
		_guest_joins()
	Reserve.start_round(_t.main, 2)
	var open := func() -> bool: return Reserve.prompt_open(_t.main) if seat == "H" else not _asks().is_empty()
	assert_bool(await _until(open)).is_true()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	_guest_joins()
	await _load()
	assert_bool(await _until(func() -> bool: return not _asks().is_empty())).override_failure_message("nobody asks the guest: %s" % [_t.lines]).is_true()
	if _asks().is_empty():
		return
	assert_array([_asks()[0].to, _asks()[0].p]).is_equal([42, {"round": 2, "slot": 2, "ask": Reserve.newest_ask(_t.main)}])
	var order: Array = _t.net.wire.map(func(f: Dictionary) -> String: return f.t)
	assert_int(order.find("sync_game_state")).override_failure_message("the table goes first: %s" % [order]).is_between(0, order.find("request_ambush_turn"))
	assert_int(_turns().back()).override_failure_message("nobody is on turn yet").is_equal(0)
	RoundHarness.network_command(_t.main, "ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_t.main)}, 42)   # the guest keeps waiting
	assert_bool(await _asked("Reserve")).override_failure_message("the host is next: %s" % [_t.lines]).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _until(func() -> bool: return _turns().back() == 2)).override_failure_message("player 2 opens: %s" % [_turns()]).is_true()
	var grown: Array = _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m == "sync_unit_property" and f.p.a[1] == "growth_piercing_growth")
	assert_array(grown.map(func(f: Dictionary) -> int: return int(f.p.a[2]))).override_failure_message("the guest's Growth marker").is_equal([1])


## The guest's time ran out, the host places next, and the file is saved there. The guest is not asked again in this round after the load, but
## its unit that returns from Ambush Re-Deployment has not lost its chance.
func test_a_clock_that_ran_out_before_the_save_costs_no_unit() -> void:
	await _two_players(1, 2, [], "O")
	_unit("Theirs").unit_properties["ambush_return_round"] = 2
	_stand()
	_guest_joins()
	_t.main.set("_ambush_turn_timeout_s", 0.3)
	Reserve.start_round(_t.main, 2)
	assert_bool(await _asked("Reserve")).override_failure_message("fixture: the host is next: %s" % [_t.lines]).is_true()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	_guest_joins()
	await _load()
	assert_bool(await _asked("Reserve")).override_failure_message("the host is next: %s" % [_t.lines]).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _until(func() -> bool: return _since(0, "Theirs does not arrive: P2's answer did not come in time.") == 1)) \
		.override_failure_message("\n".join(_t.lines)).is_true()
	assert_array(_asks()).is_empty()
	assert_int(int(_unit("Theirs").unit_properties.get("ambush_return_round", 0))).is_equal(3)


## The same in a room: the guest won the roll-off, is asked first again after each load, and opens round 1.
func test_a_guest_who_won_the_roll_off_opens_after_loads_too() -> void:
	await _two_players(TwoHumanTurn.NONE, 1, ["Rapid Ambush"], "O")
	_guest_joins()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	SoloHarness.turn_to(_t.main, 2)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	for load_no in 3:
		assert_bool(await _until(func() -> bool: return not _asks().is_empty())).override_failure_message("nobody asks: %s" % [_t.lines]).is_true()
		if _asks().is_empty():
			return
		assert_dict(_asks()[0].p).override_failure_message("after %d loads" % load_no).is_equal({"round": 1, "slot": 2, "ask": Reserve.newest_ask(_t.main)})
		if load_no == 2:
			break
		assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
		_t.teardown()
		_t = await SkirmishTable.boot(self, "O")
		_guest_joins()
		_t.net.wire.clear()
		await _load()
		var order: Array = _t.net.wire.map(func(f: Dictionary) -> String: return str(f.p.m) if f.t == "rpc" else str(f.t))
		assert_int(order.find("sync_turn_state")).override_failure_message("the table names the turn, nothing before it: %s" % [order]) \
			.is_greater(order.find("sync_game_state"))
	RoundHarness.network_command(_t.main, "ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_t.main)}, 42)
	assert_bool(await _asked("Reserve")).override_failure_message("the host is next: %s" % [_t.lines]).is_true()
	Reserve.keep_waiting(_t.main)
	assert_bool(await _until(func() -> bool: return _turns().back() == 2)).override_failure_message("player 2 opens: %s" % [_turns()]).is_true()


## What the players answered before the save stands in the room too: the side that placed last is not next, and who waits is not asked again.
func test_a_room_goes_on_in_turn(waits: bool, test_parameters := [[false], [true]]) -> void:
	await _two_players(1)
	if not waits:
		_held("Late", -12.0, [], 2)
		_stand()
	Reserve.start_round(_t.main, 2)
	assert_bool(await _asked("Theirs")).is_true()
	if waits:
		Reserve.keep_waiting(_t.main)
	else:
		await _place("Theirs", 0.0, 20.0)
	assert_bool(await _asked("Reserve")).is_true()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	_guest_joins()
	await _load()
	assert_bool(await _asked("Reserve")).override_failure_message("the host is next: %s" % [_t.lines]).is_true()
	assert_array(_asks()).override_failure_message("the guest is asked first").is_empty()
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(20)
	assert_int(_asks().size()).override_failure_message("then the guest: %s" % [_t.lines]).is_equal(0 if waits else 1)
