extends GdUnitTestSuite
## What a player has begun on a table ends when that table is sorted, cleared or comes anew: a spell that still asks for its boost is not cast and
## costs nothing, nor when the host turns the round, and the wounds a unit had when it began are counted anew when it begins again.
## Real: main.tscn, the cast, its card, the menu's question and the press on it, the host's word as it arrives at a guest.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const OFF := "is not cast: its activation ended before the boost was answered"
const SAVE := "user://a_spell_that_waits.json"

var _t: SkirmishTable
var _seer: GameUnit
var _acolyte: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(SAVE)


## A caster, one who can boost it, and an enemy. `seat`: "H" one table, "O" the host of a room, "G" its guest.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat != "H":
		_t.main.object_manager._network_manager = _t.net
		_t.seat_guest(5.0)
	if seat == "G":
		_t.net.is_host = false
		_t.net.my_peer = 2
		_t.net.my_slot = 2
	var me := 2 if seat == "G" else 1
	_seer = _t.unit("gf", me, "Seer", 1, 3, 0.0, 0.0, {}, ["Caster(3)"])
	_acolyte = _t.unit("gf", me, "Acolyte", 1, 3, -6.0, 0.0, {}, ["Caster(2)"])
	_foe = _t.unit("gf", 3 - me, "Foe", 1, 12, 8.0, 0.0, {})
	_seer.unit_properties["faction_folder"] = "human_inquisition"
	for caster: GameUnit in [_seer, _acolyte]:
		caster.initialize_caster_points()   # 3 and 2, and the same again with each round


func _said(words: String) -> int:
	return _t.main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e.text).contains(words)).size()


func _log() -> String:
	return "\n".join(_t.main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e.text)))


func _asked() -> bool:
	return _t.main.get_children().any(func(n: Node) -> bool: return n is InterferenceDialog and not n.is_queued_for_deletion())


func _the_host_says(what: String, args: Array) -> void:
	_t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": what, "a": args}, _t.net.table_number.stamp()))


## The spell points that this table has told the other one since the unit began.
func _points_told() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and str(f.p.m).contains("casts"))


func _press_sort() -> void:
	ReplacedTable.open_sort_question(_t.main)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.press_button("Sort Table")).override_failure_message("no question to press").is_true()
	await _t.runner.simulate_frames(2)


## The Seer begins and casts, and its spell asks for the boost. The array fills when the cast is over.
func _cast_until_it_asks() -> Array:
	var over := []
	SoloHarness.turn_token(_t.main, int(_seer.unit_properties["player_id"]))
	(func() -> void:
		await _t.start(_seer)
		var spell: Dictionary = SpellsRegistry.entry_for("gf", "human_inquisition", "Searing Burst").duplicate(true)
		await SoloHarness.cast(_t.main, _seer, spell, [_foe])
		over.append(true)).call()
	await _t.runner.simulate_frames(20)
	assert_array([_asked(), over.size()]).override_failure_message("fixture: no boost is asked for:\n" + _log()).is_equal([true, 0])
	return over


## The spell waits for its boost when the table goes or the round turns: the card closes, no token is spent or given back, one line says so.
func test_a_spell_that_waits_for_its_boost_ends_with_its_table(seat: String, door: String, test_parameters := [["G", "the host sorts"], ["H", "clear"],
		["H", "load"], ["G", "anew"], ["G", "the round turns"]]) -> void:
	await _table(seat)
	if door == "load":
		assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	var over := await _cast_until_it_asks()
	match door:
		"the host sorts": _the_host_says("sync_sort_table", [0, true, 0])
		"the round turns": _the_host_says("sync_round_advance", [])
		"clear": await ReplacedTable.clear_table(_t.main)
		"load": await SoloHarness.load_file(_t.main, SAVE)
		"anew": _t.main._end_play_on_replaced_table(false, false)   # the same table comes again after a break in the line
	await _t.runner.simulate_frames(6)
	assert_array([_asked(), over.size()]).override_failure_message("the card stands, or the cast still runs:\n" + _log()).is_equal([false, 1])
	assert_array([_seer.casts_current, _acolyte.casts_current]).override_failure_message(_log()) \
		.is_equal([6, 4] if door == "the round turns" else [3, 2])   # the new round's income, and nothing off it
	assert_array([_said("Searing Burst " + OFF), _said("cannot cast"), _said("Boost:")]).override_failure_message(_log()).is_equal([1, 0, 0])
	if seat == "G":
		assert_array(_points_told()).override_failure_message("the other table hears of a payment").is_empty()


## In a room of two players against the computer the other one is asked for a boost, and answers late: the unit has begun again by then. The old spell
## is not cast in its new activation, and nobody pays.
func test_a_partners_late_answer_casts_nothing_in_a_new_activation(door: String, test_parameters := [["the round turns"], ["the host sorts"]]) -> void:
	await _table("G")
	_t.main.solo_ai_slots = {3: true}
	_t.main.solo_coop_table = true
	_foe.unit_properties["player_id"] = 3
	_acolyte.unit_properties["player_id"] = 1
	SoloHarness.turn_token(_t.main, 2)
	var over := []
	(func() -> void:
		await _t.start(_seer)
		var spell: Dictionary = SpellsRegistry.entry_for("gf", "human_inquisition", "Searing Burst").duplicate(true)
		await SoloHarness.cast(_t.main, _seer, spell, [_foe])
		over.append(true)).call()
	await _t.runner.simulate_frames(20)
	var asked := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll" and f.p.ask.has("choice"))
	assert_array([asked.size(), over.size()]).override_failure_message("fixture: the other player is not asked:\n" + _log()).is_equal([1, 0])
	_the_host_says("sync_round_advance" if door == "the round turns" else "sync_sort_table", [] if door == "the round turns" else [0, true, 0])
	await _t.runner.simulate_frames(4)
	SoloHarness.turn_token(_t.main, 2)
	assert_bool(await _t.start(_seer)).override_failure_message("fixture: it does not begin again:\n" + _log()).is_true()
	var points := [_seer.casts_current, _acolyte.casts_current]
	SoloHarness.owner_roll_result(_t.main, int(asked[0].p.req), ["0"])
	await _t.runner.simulate_frames(20)
	assert_array([over.size(), _said("Searing Burst " + OFF), _said("Seer casts")]).override_failure_message(_log()).is_equal([1, 1, 0])
	assert_array([_seer.casts_current, _acolyte.casts_current, _points_told()]).is_equal(points + [[]])
	assert_bool(CoreActivation.session_open(_seer.unit_id)).override_failure_message("its new activation is over").is_true()


## The host's table does not know that the guest's spell waits for its boost: the press on Sort Table sorts, and its word goes to the guest.
func test_the_host_sorts_while_a_guests_unit_acts() -> void:
	await _table("O")
	SoloHarness.turn_token(_t.main, 2)
	_t.net.sync_unit_activation(_foe.unit_id, true, 1)
	await _t.runner.simulate_frames(2)
	assert_bool(_foe.is_activated).override_failure_message("fixture: the guest's unit does not act").is_true()
	_t.net.wire.clear()
	await _press_sort()
	var words := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_sort_table")
	assert_array(words.map(func(f: Dictionary) -> Array: return f.p.a)).is_equal([[0, true, 0]])
	assert_array([_foe.is_activated, _said("Sort Table: every unit is as imported")]).is_equal([false, 1])


## At the table of the spell itself nobody sorts under it: the press is refused with a sentence, and the spell is cast and paid once it is answered.
func test_no_sort_at_the_table_whose_spell_is_open(seat: String, test_parameters := [["H"], ["O"], ["G"]]) -> void:
	await _table(seat)
	var over := await _cast_until_it_asks()
	await _press_sort()
	assert_bool(_t.toast_shows(HandWounds.WAIT)).is_true()
	assert_array([_asked(), over.size(), _said("Sort Table:")]).override_failure_message(_log()).is_equal([true, 0, 0])
	assert_bool(_t.press_button("Boost (+1)")).override_failure_message("fixture: the card has no such button").is_true()
	for i in 600:   # not to its end: online it waits for the dice of the other player, who is not here
		if _said("Seer casts Searing Burst") > 0:
			break
		await get_tree().process_frame
	assert_array([_said("Seer casts Searing Burst"), _seer.casts_current, _acolyte.casts_current, _said(OFF)]).override_failure_message(_log()) \
		.is_equal([1, 0, 1, 0])


## A healthy unit began, the table was sorted, and it took a wound before it begins again: what it lost before that is no wound of its new activation.
func test_a_unit_that_begins_again_counts_its_wounds_anew(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _table(seat)
	assert_bool(await _t.start(_seer)).is_true()
	assert_dict(CoreActivation.wounds_start(_t.main, _seer)).is_equal({"wounds_start": 3})
	await _press_sort()
	(_seer.models[0] as ModelInstance).wounds_current = 2
	assert_bool(await _t.start(_seer)).override_failure_message(_log()).is_true()
	assert_dict(CoreActivation.wounds_start(_t.main, _seer)).is_equal({"wounds_start": 2})
