extends GdUnitTestSuite
## The link drops while a guest's unit acts, and the host sends the same table again. As after a load the activation begins
## again at its start: the walk is taken back at both tables, so nobody gets a second full move.
## Real: the main scene, the list import, the mouse drags, the shot through the core, the full state sent and received.
## Constructed: both tables are one (each move and mark reached the host), the other player's answers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const MapHostFacade := preload("res://test/support/map_host_facade.gd")
const StrafeFacade := preload("res://test/support/strafe_facade.gd")
const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
const AutosaveRecorder := preload("res://test/support/autosave_recorder.gd")
const PresenceFrames := preload("res://test/support/presence_frames.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const INCH := 0.0254
const AGAIN := ": the activation restarts from its start."
const HERO := {"id": "h", "selectionId": "hs", "joinToUnit": "as", "name": "Captain", "size": 1, "cost": 50, "quality": 3, "defense": 3,
	"rules": [{"name": "Hero", "label": "Hero"}], "items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": []}

var _t: SkirmishTable
var _asked := 0
var _limit: bool = GraphicsSettings.enforce_movement_limit   # as the player has it; two cases switch it


func after_test() -> void:
	Engine.time_scale = 1.0
	GraphicsSettings.enforce_movement_limit = _limit
	if _t != null:
		_t.teardown()
	_t = null


func _row(id: String, called: String, size: int) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": size, "cost": 100, "quality": 2, "defense": 5, "rules": [],
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 2, "count": size, "specialRules": []}, {"type": "ArmyBookWeapon", "id": id + "b",
		"name": "Blade", "range": 0, "attacks": 2, "count": size, "specialRules": []}]}


func _two_weapons() -> Dictionary:
	var row := _row("a", "Mine", 5)
	row["loadout"].append({"type": "ArmyBookWeapon", "id": "a2w", "name": "Pistol", "range": 24, "attacks": 1, "count": 5, "specialRules": []})
	return row


## This table is the guest. Its unit Mine stands at z = 12 in with Other beside it, the host's ten Foes at `foe_z`.
func _table(system := "gf", hero := false, mine := _row("a", "Mine", 5), foe := _row("b", "Foe", 10)) -> void:
	_t = await SkirmishTable.boot(self, "O")
	var units := [mine, _row("c", "Other", 5)]
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": system, "specialRules": [], "units": units + ([HERO] if hero else [])}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": system, "specialRules": [], "units": [foe]}, 2)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_put("Mine", 0.0, 12.0)
	_put("Other", 14.0, 12.0)
	_put("Foe", 0.0, -8.0)
	if hero:
		_put("Captain", 0.0, 13.6)
	_t.seat_guest(30.0)
	_t.seed_room([1, 2], RulesAutomation.Level.AUTOMATIC)
	_t.net.is_host = false
	_asked = 0
	await _t.runner.simulate_frames(5)


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _put(called: String, x_in: float, z_in: float) -> void:
	var u := _unit(called)
	for i in u.models.size():
		var n: Node3D = (u.models[i] as ModelInstance).node
		n.global_position = Vector3((x_in + (i % 5) * 1.5 - 3.0) * INCH, n.global_position.y, (z_in - int(i / 5.0) * 1.5) * INCH)


func _at(called: String) -> Array:
	return _unit(called).get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z).snapped(Vector2(0.0001, 0.0001)))


func _z(called: String) -> float:
	return snappedf((_unit(called).models[0] as ModelInstance).node.global_position.z / INCH, 0.01)


func _walk(dz_in: float, cap := CoreActivation.CAP_ADVANCE) -> void:
	await _t.walk(_unit("Mine"), 0.0, dz_in, cap, _unit("Mine").get_alive_models_with_attached())


func _state(replaced := false) -> Dictionary:
	_t.net.is_host = true
	ArmyImportFlow.send_state(_t.main, 2)
	_t.net.is_host = false
	var state: Dictionary = {}
	for f: Dictionary in _t.net.wire:
		if str(f["t"]) == "sync_game_state":
			state = bytes_to_var(var_to_bytes(f["p"]["state"]))
	if replaced:
		state["table_replaced"] = true
	return state


## The guest is back: the host's full state, and the agreed level right behind it, while the table is still being built. With
## `level_late` it comes when that table stands already.
func _rejoin(state := _state(), level_late := false) -> void:
	_t.net.wire.clear()
	_asked = 0
	var level := {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": "", "line_number": 0}
	if not level_late:
		_t.net.command_received.emit.call_deferred("rules_state", level, 1)
	await ArmyImportFlow.join(_t.main, state)
	await _t.runner.simulate_frames(10)
	if level_late:
		assert_array(_marks()).override_failure_message("the End was told before the level was here\n" + _log()).is_empty()
		_t.net.command_received.emit("rules_state", level, 1)
		await _t.runner.simulate_frames(3)
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("the room is not Automatic").is_equal(RulesAutomation.Level.AUTOMATIC)


func _log() -> String:
	return "\n".join(_t.lines)


func _until(done: Callable) -> void:
	var until := Time.get_ticks_msec() + 15000
	while not done.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _said(words: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(words)).size()


func _frames(method: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == method)


## The marks this table has told: [unit, activated].
func _marks() -> Array:
	return _frames("sync_unit_activation").map(func(f: Dictionary) -> Array: return f["p"]["a"].slice(0, 2))


## Mine shoots at Foe: seven to nine of its ten dice hit. The other player's dice are all 1; its first
## question of the kind `open_at` stays open.
func _shoot(open_at := "", melee := false, dice := [0, 0, 0, 0, 0, 0, 0, 1], other_faces := 1, attacker := "Mine", target := "Foe") -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, dice)).is_true()
	var ended: Array = []
	(func() -> void:
		await StrafeFacade.human_attack(_t.main, _unit(attacker), _unit(target), melee)
		ended.append(true)).call()
	var until := Time.get_ticks_msec() + 20000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		var open: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")
		if _asked < open.size():
			var p: Dictionary = open[_asked]["p"]
			if str(p["kind"]) == open_at:
				return
			_asked += 1
			_t.main._on_network_command("roll_result", OwnerResendHarness.answer_frame(_t.main, int(p["req"]),
				range(int(p["count"])).map(func(_i: int) -> int: return other_faces)), int(open[_asked - 1].get("to", 2)))
		await get_tree().process_frame


func test_the_cut_activation_begins_again_at_its_start(system: String, hero: bool, test_parameters := [["gf", false], ["gf", true], ["aof", true]]) -> void:
	await _table(system, hero)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := [_at("Mine"), _at("Captain") if hero else []]
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("the first walk:\n" + _log()).is_equal(7.0)
	await _rejoin()
	assert_array([_at("Mine"), _at("Captain") if hero else []]).override_failure_message("not back at the start:\n" + _log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	for key in ["moved_round", "act_moved_round"]:
		assert_bool(_unit("Mine").unit_properties.has(key)).override_failure_message(key + " stands").is_false()
	assert_int(_frames("move_object_networked").size()).override_failure_message("the other table was not told").is_equal(6 if hero else 5)
	assert_array(_frames("sync_move_trails_undo")).is_not_empty()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("the walk of the new start:\n" + _log()).is_equal(7.0)
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("more than its Advance:\n" + _log()).is_equal(6.0)


## The unit landed by Ethereal as its activation began, 3 in further on. The host knows that from the guest's messages. After the lost link the
## activation begins again at the landing: no second one, and the first is still paid for.
func test_a_landing_at_the_start_counts_after_the_link_was_lost() -> void:
	await _table("aof")
	var mine := _unit("Mine")
	mine.unit_properties.merge({"faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	var x := _at("Mine").map(func(p: Vector2) -> float: return p.x)
	assert_bool(await _t.start_and_land(mine, 3.0)).override_failure_message("fixture: no ring:\n" + _log()).is_true()
	for key: String in ["teleport_used_this_activation", "teleport_activation", "teleport_to"]:
		mine.unit_properties.erase(key)
	_t.net.replay_on_host(mine, ["start_landing"])
	_t.net.is_host = false
	await _rejoin()
	assert_int(_said("Mine" + AGAIN)).override_failure_message(_log()).is_equal(1)
	assert_bool(await _t.start_and_land(_unit("Mine"), 3.0)).override_failure_message("a second landing:\n" + _log()).is_false()
	for i in x.size():
		assert_float((_at("Mine")[i].x - x[i]) / INCH).override_failure_message(_log()).is_equal_approx(3.0, 0.02)
	assert_dict(CoreActivation.bands(_t.main, _unit("Mine"))).is_equal({"advance": 0.0, "rush": 6.0, "charge": 6.0})


## The same for a joined unit of which only the Captain was set down: after the lost link he stays where he landed, has no second landing
## and alone moves less for it.
func test_a_heros_own_landing_counts_after_the_link_was_lost() -> void:
	await _table("aof", true)
	_t.need_epoch(AiActRecorder.EPOCH_JOINED_EXTRA_MOVES)
	_unit("Captain").unit_properties.merge({"faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	var stood := [_at("Mine"), _at("Captain")]
	assert_bool(await _t.start_and_land(_unit("Mine"), 1.5)).override_failure_message("fixture: no ring:\n" + _log()).is_true()
	var landed := [_at("Mine"), _at("Captain")]
	assert_array(landed[0]).is_equal(stood[0])
	assert_float((landed[1][0].x - stood[1][0].x) / INCH).is_equal_approx(1.5, 0.02)
	for called: String in ["Mine", "Captain"]:
		for key: String in ["teleport_used_this_activation", "teleport_activation", "teleport_to"]:
			_unit(called).unit_properties.erase(key)
	_t.net.replay_on_host(_unit("Mine"), ["start_landing"])
	_t.net.is_host = false
	await _rejoin()
	assert_bool(await _t.start_and_land(_unit("Mine"), 1.5)).override_failure_message("a second landing:\n" + _log()).is_false()
	assert_array([_at("Mine"), _at("Captain")]).is_equal(landed)
	assert_int(_said("Ethereal: Captain has landed in this activation already")).override_failure_message(_log()).is_equal(1)
	assert_bool(_unit("Captain").unit_properties.has("teleport_activation")).is_true()
	assert_bool(_unit("Mine").unit_properties.has("teleport_activation")).is_false()


## Mine has begun and walked when Sort Table sends everybody home, at the table of `who`.
func _sorted_under_mine(who: String) -> Array:
	await _table()
	var home := _unit("Mine").models.map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.import_position.x, m.import_position.z).snapped(Vector2(0.0001, 0.0001)))
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	if who == "host":   # this table is the host's now, and it knows the guest's start
		CoreActivation.reset_all(_t.main)
		_as_host(_told())
	elif who == "alone":
		_t.net.active = false
	_t.main.object_manager.sort_table(false)
	await get_tree().create_timer(2.0).timeout
	assert_array(_at("Mine")).override_failure_message("fixture: not sorted").is_equal(home)
	return home


## Sort Table is the state of the import: no activation is open any more. The host does not wait for the end of a guest's, and when the
## guest's link is lost nothing puts the unit back at where it had begun.
func test_a_sort_ends_a_guests_activation_at_the_host() -> void:
	var home: Array = await _sorted_under_mine("host")
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the host waits for its end").is_empty()
	await CoreActivation.settle_cut(_t.main, 1, true)
	await _t.runner.simulate_frames(5)
	assert_array(_at("Mine")).override_failure_message("the sort is undone:\n" + _log()).is_equal(home)


## The guest's own table after that sort: the link is lost and comes back, and the unit stays at home. It begins anew with its whole move.
func test_a_sort_ends_the_guests_own_activation() -> void:
	var home: Array = await _sorted_under_mine("guest")
	await _rejoin(_host_table(_told()))
	assert_array(_at("Mine")).override_failure_message("the sort is undone:\n" + _log()).is_equal(home)
	assert_int(_said("Mine" + AGAIN)).override_failure_message(_log()).is_equal(0)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	assert_dict(CoreActivation.bands(_t.main, _unit("Mine"))).is_equal({"advance": 6.0, "rush": 12.0, "charge": 12.0})


## One table for everybody: Cancel does not walk the unit back to where it had begun before the sort.
func test_a_sort_leaves_nothing_to_cancel() -> void:
	var home: Array = await _sorted_under_mine("alone")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).override_failure_message("still open").is_false()
	assert_str(_t.main.undo_manager.undo()).override_failure_message("Ctrl+Z takes back a step of it").is_empty()
	CoreActivation.cancel(_t.main, _unit("Mine"))
	await _t.runner.simulate_frames(5)
	assert_array(_at("Mine")).override_failure_message("the sort is undone:\n" + _log()).is_equal(home)
	for key in ["activation_started_round", "moved_round", "act_moved_round"]:
		assert_bool(_unit("Mine").unit_properties.has(key)).override_failure_message(key + " stands").is_false()


## A guest had not seen the sort when it wrote these words, and the host has sorted when they come in: none of them brings anything back.
func test_words_from_before_the_sort_bring_nothing_back(word: String, test_parameters := [["start"], ["mark"], ["end"]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	var mine := _unit("Mine")
	var said: Array = {"start": _told(), "mark": [["rpc", {"m": "sync_unit_property", "a": [mine.unit_id, "moved_round", 1]}]],
		"end": [["rpc", {"m": "sync_unit_activation", "a": [mine.unit_id, true, 1, 1]}]]}[word]
	if word == "start":
		said = said.map(func(start: Dictionary) -> Array: return ["activation_start", start["p"]])
	CoreActivation.reset_all(_t.main)
	_t.net.is_host = true
	_t.main.object_manager.sort_table(false)
	_t.net.table_number.sorts += 1
	for m: Array in said:
		_t.net._on_raw_command(1, MPCommand.encode(m[0], 1, m[1], _t.net.table_number.wire()))
	await _t.runner.simulate_frames(5)
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the host waits for its end").is_empty()
	assert_bool(mine.is_activated).override_failure_message("activated").is_false()
	assert_bool(mine.unit_properties.has("moved_round")).override_failure_message("moved").is_false()


## The guest's game was closed and opened again: it remembers nothing, the host does.
func _closed(starts: Array) -> void:
	var state := _host_table(starts)
	_forget()
	await _rejoin(state)


## The host's table after it was told `starts`.
func _host_table(starts: Array) -> Dictionary:
	_t.net.is_host = true
	CoreActivation._told_starts = {}
	for f: Dictionary in starts:
		CoreActivation.on_start_told(_t.main, bytes_to_var(var_to_bytes(f["p"])), 2)
	var state := _state()
	CoreActivation._told_starts = {}
	return state


func _forget() -> void:
	for id: String in CoreActivation._sessions.keys():
		CoreActivation.close_session(_t.main, id, false)


func _told() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "activation_start")


func test_a_game_opened_again_begins_at_the_start(system: String, test_parameters := [["gf"], ["aof"]]) -> void:
	await _table(system)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var start := _at("Mine")
	var told := _told()
	assert_int(told.size()).override_failure_message("the host was not told where it began").is_equal(1)
	await _walk(-5.0)
	assert_array(_at("Mine")).override_failure_message("fixture: it did not walk").is_not_equal(start)
	await _closed(told)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(start)
	assert_int(_said(AGAIN)).is_equal(1)


## Two states overlap: in the first one Mine is under way, in the second it has ended and Other is. The second one counts.
func test_a_game_opened_again_takes_the_newest_states_word() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var first := _host_table(_told())
	await _t.end(_unit("Mine"))
	assert_bool(_unit("Mine").is_activated).override_failure_message("fixture: it did not end").is_true()
	_t.net.wire.clear()
	assert_bool(await _t.start(_unit("Other"))).override_failure_message(_log()).is_true()
	var start := _at("Other")
	await _t.walk(_unit("Other"), 0.0, -5.0, CoreActivation.CAP_ADVANCE)
	assert_array(_at("Other")).override_failure_message("fixture: it did not walk").is_not_equal(start)
	var second := _host_table(_told())
	_forget()
	ArmyImportFlow.join(_t.main, first)
	await _rejoin(second)
	assert_array(_at("Other")).override_failure_message(_log()).is_equal(start)
	assert_int(_said("Other" + AGAIN)).is_equal(1)
	assert_int(_said("Mine" + AGAIN)).is_equal(0)


## The control: it had ended, so the host keeps no start of it, and a start for a table that is gone counts nothing.
func test_an_ended_activation_leaves_no_start_at_the_host() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	var stood := _at("Mine")
	CoreActivation.close_session(_t.main, _unit("Mine").unit_id)
	var told := _told()
	assert_int(told.size()).is_equal(3)   # its start, its walk, and that it is over
	await _closed(told)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(stood)
	assert_int(_said(AGAIN)).is_equal(0)
	_t.net.is_host = true
	var old: Dictionary = (told[0]["p"] as Dictionary).merged({"table": ["another room", 3]}, true)
	CoreActivation.on_start_told(_t.main, old, 2)
	assert_dict(CoreActivation.told_start(2)).is_empty()


## The guest's End went into a dead connection. `seen` steps of the activation had reached the host before.
func _end_unheard(seen: int) -> void:
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	if seen == 1:
		_host_state(seen)
	await _walk(-5.0)
	if seen == 2:
		_host_state(seen)
	await _t.end(_unit("Mine"))
	assert_bool(_unit("Mine").is_activated).override_failure_message("fixture: it did not end\n" + _log()).is_true()
	await _rejoin(_host_saw)


var _host_saw: Dictionary

## The host's table as it stands after the first `seen` things it was told.
func _host_state(seen: int) -> void:
	var told := _told()
	assert_int(told.size()).override_failure_message("fixture: told %s" % [told.map(func(f: Dictionary) -> int: return int(f["p"]["told"]))]).is_equal(seen)
	_t.net.is_host = true
	for f: Dictionary in told:
		CoreActivation.on_start_told(_t.main, bytes_to_var(var_to_bytes(f["p"])), 2)
	_host_saw = _state()
	_t.net.is_host = false
	CoreActivation._told_starts = {}


func test_an_end_the_host_never_heard_is_told_again() -> void:
	await _table()
	await _end_unheard(2)
	assert_bool(_unit("Mine").is_activated).override_failure_message("it may act twice:\n" + _log()).is_true()
	assert_float(_z("Mine")).is_equal(7.0)
	assert_int(_said(AGAIN)).is_equal(0)
	assert_array(_marks()) \
		.override_failure_message("the host was not told").is_equal([[_unit("Mine").unit_id, true]])


## Two rebuilds from the same state before the End: the mark is there after each of them.
func test_an_end_is_told_again_after_each_rebuild() -> void:
	await _table()
	await _end_unheard(2)
	await _rejoin(_host_saw)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()
	assert_int(_said(AGAIN)).is_equal(0)


## The End was lost and the next unit's Start and walk with it: the first has ended, the second has not begun.
func test_an_end_and_the_next_start_are_lost_together() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	_host_state(2)
	var other := _at("Other")
	await _t.end(_unit("Mine"))
	assert_bool(await _t.start(_unit("Other"))).override_failure_message(_log()).is_true()
	await _t.walk(_unit("Other"), 0.0, -5.0, CoreActivation.CAP_ADVANCE)
	await _rejoin(_host_saw)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()
	assert_float(_z("Mine")).is_equal(7.0)
	assert_bool(_unit("Other").is_activated).is_false()
	assert_array(_at("Other")).is_equal(other)
	assert_int(_said(AGAIN)).is_equal(0)


## Mine has walked and ended, and it may hand over to Other (Coordinate).
func _choice(computer := false) -> void:
	await _table()
	if computer:
		_t.net.human_slots = []   # nobody else plays the computer's seat
		SoloHarness.start(_t.main, [2], 1)
	SoloHarness.instant(_t.main, false)
	_put("Other", 9.0, 7.0)
	_unit("Mine").unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
	await _t.prepare_pick(_unit("Other"))
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _t.end(_unit("Mine"))
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("fixture: no choice\n" + _log()).is_same(_unit("Mine"))


## `then` happens at this table, the host hears everything but the End, and it is gone.
func _choice_unheard(then := Callable()) -> void:
	await _choice()
	_t.net.host_grants = false
	if then.is_valid():
		await then.call()
	_host_without_the_end(2)
	_the_host_is_gone()


func _the_host_is_gone() -> void:
	ArmyImportFlow.host_paused(_t.main)
	assert_object(_rings_of()).override_failure_message("fixture: the rings stay without a host").is_null()


func _host_without_the_end(seen: int) -> void:
	_unit("Mine").deactivate()
	_host_state(seen)
	_unit("Mine").activate(1)


func _rings_of() -> GameUnit:
	return SoloHarness.targeting_unit(_t.main)


## The host has not heard whom the End hands over to: the player chooses again, also when they had clicked already, when the
## agreed level comes last, and when the link breaks a second time before the click.
func test_the_choice_of_who_acts_next_comes_back(how: String, test_parameters := [["open"], ["clicked"], ["level last"], ["twice"]]) -> void:
	await _choice_unheard(func() -> void:
		if how == "clicked":
			await SoloHarness.click_target(_t.main, _unit("Other")))
	for i in 2 if how == "twice" else 1:
		if i == 1:
			_the_host_is_gone()
		await _rejoin(_host_saw, how == "level last")
		assert_array(_marks()).override_failure_message("the End was told without the choice\n" + _log()).is_empty()
		assert_object(_rings_of()).override_failure_message("no rings\n" + _log()).is_same(_unit("Mine"))
		assert_str(str(_reports().back().get("choosing"))).override_failure_message("the host is not told of it").is_equal(_unit("Mine").unit_id)
	assert_int(_said(AGAIN)).is_equal(0)
	await _t.prepare_pick(_unit("Other"))
	await SoloHarness.click_target(_t.main, _unit("Other"))
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "coordinate_activation").size()).is_equal(1)


func _reports() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "table_stands").map(func(f: Dictionary) -> Dictionary: return f["p"])


## The host is lost for good while this player chooses. The copy that is left is only to look at, and its save holds the choice: opened at home
## it is open again, and after a no the computer replies once, or it is the other player's turn.
func test_the_save_of_the_copy_holds_the_open_choice(computer: bool, test_parameters := [[true], [false]]) -> void:
	const SAVE := "user://copy_with_a_choice.nml"
	await _choice(computer)
	if not _t.net.table_number.known():
		_t.net.table_number.take_over(["room", 1])
	if not _t.net.left_as_guest.is_connected(Callable(_t.main, "_on_left_as_guest")):
		_t.net.left_as_guest.connect(Callable(_t.main, "_on_left_as_guest"))
	RoundHarness.peer_session_ended(_t.main, 1)
	await _t.runner.simulate_frames(4)
	assert_object(_rings_of()).override_failure_message("fixture: the rings stay without a host").is_null()
	assert_str(_t.main.only_to_look_at()).override_failure_message("somebody may play on in the copy").is_not_empty()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await ArmyImportFlow.load_save(_t.main, SAVE)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	await _t.runner.simulate_frames(10)
	assert_object(_rings_of()).override_failure_message("the choice is gone\n" + _log()).is_same(_unit("Mine"))
	assert_bool(_unit("Foe").is_activated).override_failure_message("the computer acts before the choice\n" + _log()).is_false()
	var replies: Array = []
	_t.main.solo_activation_done = func(_done: Variant) -> void: replies.append(1)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	(func() -> void: await SoloHarness.targeting_input(_t.main, esc)).call()
	if computer:
		await _until(func() -> bool: return not replies.is_empty())
		await get_tree().create_timer(2.0).timeout
		assert_int(replies.size()).override_failure_message("the computer's replies\n" + _log()).is_equal(1)
	else:
		await _t.runner.simulate_frames(4)
		assert_str(_t.main.hotseat_turn_refusal(2)).override_failure_message("the other player's turn\n" + _log()).is_empty()


## A choice that was over when the link broke, or that nobody is left for, does not come back: the End alone is told again.
func test_a_choice_that_is_over_does_not_come_back(how: String, test_parameters := [["declined"], ["nobody left"], ["by hand"]]) -> void:
	await _choice_unheard(func() -> void:
		if how == "declined":
			var esc := InputEventKey.new()
			esc.keycode = KEY_ESCAPE
			esc.pressed = true
			await SoloHarness.targeting_input(_t.main, esc)
		elif how == "nobody left":
			_unit("Other").activate(1))
	if how == "by hand":   # the host plays without automatic rules by now, and no level follows its table
		_host_saw["game_state"][RulesAutomation.SAVE_KEY] = RulesAutomation.Level.MANUAL
		_t.net.wire.clear()
		await ArmyImportFlow.join(_t.main, _host_saw)
		await _t.runner.simulate_frames(10)
	else:
		await _rejoin(_host_saw)
	assert_object(_rings_of()).override_failure_message("the rings are back\n" + _log()).is_null()
	assert_array(_marks()).override_failure_message("the host was not told\n" + _log()).is_equal([[_unit("Mine").unit_id, true]])
	assert_str(str(_reports().back().get("choosing", ""))).is_empty()
	assert_bool(_unit("Mine").is_activated).is_true()


## The room goes to manual rules while the choice is open: the agreed level has come and is taken back while the table is still being
## built, the rings are back, the host is being asked, or no link was lost at all. The choice is over, and the host hears the End once.
func test_manual_rules_end_an_open_choice(when: String, test_parameters := [["building"], ["rings back"], ["asked"], ["never lost"]]) -> void:
	if when == "never lost":
		await _choice()
		_t.net.wire.clear()
	else:
		await _choice_unheard()
	if when == "building":
		_t.net.wire.clear()
		assert_str(_t.main.only_to_look_at()).override_failure_message("fixture: the table stands already").is_not_empty()
		await ArmyImportFlow.join(_t.main, _host_saw)
		_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2],
			"line": "", "line_number": 0}))
		_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, {"level": RulesAutomation.Level.MANUAL, "wants": [],
			"line": "", "line_number": 0}))
		await _t.runner.simulate_frames(10)
	elif when != "never lost":
		await _rejoin(_host_saw)
	if when == "asked":
		await _t.prepare_pick(_unit("Other"))
		await SoloHarness.click_target(_t.main, _unit("Other"))
	if when != "building":
		assert_object(_rings_of()).override_failure_message("fixture: no rings\n" + _log()).is_same(_unit("Mine"))
		_the_room_plays_by_hand()
	await _t.runner.simulate_frames(3)
	for ask: Dictionary in _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "coordinate_activation"):   # its answer comes late
		assert_str(when).is_equal("asked")
		_t.net.command_received.emit("coordinate_answer", ask["p"].merged({"yes": false}), 1)
	await _t.runner.simulate_frames(3)
	assert_int(_t.main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_object(_rings_of()).override_failure_message("the rings stay\n" + _log()).is_null()
	assert_array(_marks()).override_failure_message("the host hears %d Ends\n%s" % [_marks().size(), _log()]).is_equal([[_unit("Mine").unit_id, true]])
	assert_str(CoreActivation.choosing).is_empty()
	assert_bool(_unit("Mine").is_activated).is_true()
	assert_bool(_unit("Other").was_activated_via_coordinate()).is_false()


func _the_room_plays_by_hand() -> void:
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [], "line": "", "line_number": 0}, 1)


## The guest has heard Automatic and asks for a new table. While the request travels the host goes Manual and sends its
## word, then answers with the table; the held word is dropped with the table and the host's say arrives again behind it.
## At the end both tables play Manual and the host hears the End once.
func test_the_hosts_later_table_and_word_leave_both_tables_manual() -> void:
	await _choice()
	var automatic := {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": "", "line_number": 0}
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, automatic))
	await _t.runner.simulate_frames(3)
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("fixture: the guest has not heard Automatic").is_equal(RulesAutomation.Level.AUTOMATIC)
	_host_without_the_end(_told().size())
	_host_saw["game_state"][RulesAutomation.SAVE_KEY] = RulesAutomation.Level.MANUAL
	_t.net.wire.clear()
	_t.net.ask_for_the_table()
	var manual := {"level": RulesAutomation.Level.MANUAL, "wants": [], "line": "Rules automation: Manual (changed by P1)", "line_number": 1}
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, manual))
	_t.net._on_raw_command(1, MPCommand.encode("sync_game_state", 1, {"state": _host_saw}))
	await _until(func() -> bool: return _t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "table_stands"))
	await _t.runner.simulate_frames(10)
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, manual))
	await _t.runner.simulate_frames(5)
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("the guest's level: %s" % [_log()]).is_equal(RulesAutomation.Level.MANUAL)
	assert_int(RulesAutomation.from_game_state(_host_saw["game_state"])).override_failure_message("the host's table is not Manual").is_equal(RulesAutomation.Level.MANUAL)
	assert_array(_marks()).override_failure_message("the host hears %d Ends\n%s" % [_marks().size(), _log()]).is_equal([[_unit("Mine").unit_id, true]])
	assert_str(CoreActivation.choosing).is_empty()
	assert_bool(_unit("Mine").is_activated).is_true()


## The same unit had a choice in the round before. Now it was Shaken and only idled, so its End hands over to nobody.
func test_an_idle_end_brings_no_choice_back() -> void:
	await _choice()
	_t.net.sync_round_advance()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	RoundHarness.apply_turn_token(_t.main, 1)
	_unit("Mine").is_shaken = true
	_t.net.wire.clear()
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	await _t.end(_unit("Mine"))
	assert_object(_rings_of()).override_failure_message("fixture: a Shaken unit hands over").is_null()
	_host_without_the_end(1)
	_the_host_is_gone()
	await _rejoin(_host_saw)
	assert_object(_rings_of()).override_failure_message("the rings are back\n" + _log()).is_null()
	assert_array(_marks()).is_equal([[_unit("Mine").unit_id, true]])


## The host keeps what it was told of the open activation when another unit of that player changes its mark.
func test_another_units_mark_leaves_the_open_start_alone() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	_t.net.is_host = true
	CoreActivation.on_start_told(_t.main, bytes_to_var(var_to_bytes(_told()[0]["p"])), 1)
	CoreActivation.forget_end(_t.main, _unit("Other"))
	assert_str(str(CoreActivation.told_start(1).get("unit"))).is_equal(_unit("Mine").unit_id)
	CoreActivation.forget_end(_t.main, _unit("Mine"))
	assert_dict(CoreActivation.told_start(1)).is_empty()


## Its last walk was lost too: the End belongs to a place the host never saw, so the activation begins again.
func test_an_end_after_a_walk_the_host_never_saw_is_dropped() -> void:
	await _table()
	await _end_unheard(1)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_false()
	assert_float(_z("Mine")).is_equal(12.0)
	assert_array(_frames("sync_unit_activation")).is_empty()


## A turn is undone and made again with Ctrl+Y: that is a step of its own. Lost together with the End, the End does not count;
## with only the End lost, it is told again.
func test_a_turn_made_again_is_a_step(heard: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	var om: Node3D = _t.main.object_manager
	om._network_manager = _t.net
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var turned: Node3D = _unit("Mine").models[0].node
	var yaw := turned.rotation.y
	om._deselect_all()
	om._add_to_selection(turned)
	om.begin_rotation_capture()
	turned.rotation.y += 0.7
	om.commit_rotation_capture()
	_t.main._undo()
	assert_float(turned.rotation.y).override_failure_message("fixture: undo did not take it").is_equal_approx(yaw, 0.001)
	if not heard:
		_host_state(3)
	_t.main._redo()
	assert_float(turned.rotation.y).override_failure_message("fixture: redo did not make it").is_equal_approx(yaw + 0.7, 0.001)
	if heard:
		_host_state(4)
	await _t.end(_unit("Mine"))
	om._network_manager = _t.real_net()
	await _rejoin(_host_saw)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(heard)
	assert_float(_unit("Mine").models[0].node.rotation.y).is_equal_approx(yaw + (0.7 if heard else 0.0), 0.001)


## The host has loaded another file of the same battle and the guest joins anew with the room code: the start and the End
## this guest still remembers belong to the table that is gone. So does a start it remembers from a return that broke off
## while the old table was built (`broken_off`).
func test_a_start_and_an_end_belong_to_their_table(ended: bool, broken_off: bool, test_parameters := [[false, false], [true, false],
		[false, true]]) -> void:
	await _table()
	_t.net.table_number.open_room()
	var other: Array = _t.net.table_number.wire()
	other[1] += 1
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	if ended:
		_host_state(2)
		_host_saw["open_start"]["table"] = other   # the other file was left in the middle of that activation too
		await _t.end(_unit("Mine"))
		assert_bool(_unit("Mine").is_activated).override_failure_message("fixture: it did not end").is_true()
	else:
		_put("Mine", 0.0, 2.0)
		_host_saw = _state()
	_host_saw["table_number"] = other
	if broken_off:
		CoreActivation.note_cut(_t.main, false, {})
		CoreActivation.reset_all(_t.main)
	_t.net.table_number.leave_room()
	await _rejoin(_host_saw)
	assert_bool(_unit("Mine").is_activated).override_failure_message("the End of another table counted:\n" + _log()).is_false()
	assert_float(_z("Mine")).override_failure_message("the start of another table counted").is_equal(12.0 if ended else 2.0)


## Nobody of the unit is left when its player comes back: there is nothing to begin again.
func test_a_unit_that_is_gone_does_not_begin_again() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	for m: ModelInstance in _unit("Mine").models:
		m.is_alive = false
	await _rejoin()
	assert_int(_said(AGAIN)).is_equal(0)
	assert_bool(_unit("Mine").is_activated).is_false()


## A second copy of one activation's end comes after the next one has begun: the host still knows where that one began.
func test_a_late_end_leaves_the_next_start_at_the_host() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	CoreActivation.close_session(_t.main, _unit("Mine").unit_id)
	var ended: Dictionary = _told().back()
	assert_bool(await _t.start(_unit("Other"))).override_failure_message(_log()).is_true()
	var from := _at("Other")
	await _t.walk(_unit("Other"), 0.0, -5.0, CoreActivation.CAP_ADVANCE)
	assert_array(_at("Other")).override_failure_message("fixture: it did not walk").is_not_equal(from)
	await _closed(_told() + [ended])
	assert_array(_at("Other")).override_failure_message(_log()).is_equal(from)


## The host sends its table once more before it hears that the unit went back: the guest takes the walk back again.
func test_a_second_state_from_before_the_way_back_takes_the_walk_back_again() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	var told := _told()
	await _walk(-5.0)
	var state := _host_table(told)
	assert_array(_at("Mine")).override_failure_message("fixture: it did not walk").is_not_equal(from)
	for turn in 2:
		await _rejoin(state.duplicate(true))
		assert_array(_at("Mine")).override_failure_message("state %d:\n%s" % [turn + 1, _log()]).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(2)


## Another unit may act first: the cut one stands at its start before anybody can take that place.
func test_another_unit_acts_first() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	await _rejoin()
	assert_bool(await _t.start(_unit("Other"))).override_failure_message(_log()).is_true()
	await _t.walk(_unit("Other"), -5.0, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.end(_unit("Other"))
	assert_array(_at("Mine")).is_equal(from)
	SoloHarness.turn_to(_t.main, 1)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(7.0)


func test_a_unit_that_did_not_move_stays() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _rejoin()
	assert_array(_at("Mine")).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	assert_array(_frames("move_object_networked")).is_empty()


## A second drop during the rebuild: the newer state is the one that counts, and the walk is still taken back, once.
func test_a_state_that_overtakes_the_rebuild_takes_the_walk_back_too() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	var state := _state()
	ArmyImportFlow.join(_t.main, state.duplicate(true))
	_t.main.save_manager.reset_restore_lock()
	await _rejoin(state)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)


## Two states right after each other, both from before the way back: the second one waits for the first rebuild and then clears
## its table.
func test_a_state_that_waits_for_the_rebuild_keeps_the_way_back() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	var state := _state()
	ArmyImportFlow.join(_t.main, state.duplicate(true))
	await _rejoin(state)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	assert_array(_frames("move_object_networked").map(func(f: Dictionary) -> Vector2:
		return Vector2(f["p"]["a"][1], f["p"]["a"][3]).snapped(Vector2(0.0001, 0.0001)))) \
		.override_failure_message("the host hears of the start, once").is_equal(from)


## The walk was lost with the link: the host's table still has the unit at its start.
func test_a_walk_the_host_never_saw() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	var state := _state()
	await _walk(-5.0)
	await _rejoin(state)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("more or less than its Advance:\n" + _log()).is_equal(6.0)


## The host's table: it has the walk and hears of the way back only through the frames the guest sent.
func test_the_hosts_table_takes_the_walk_back() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	var state := _state()
	await _rejoin(state)
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].has("m"))
	state["table_replaced"] = true
	await _rejoin(state)
	_t.lines.clear()
	assert_float(_z("Mine")).override_failure_message("the host's table has no walk").is_equal(7.0)
	assert_int(int(_unit("Mine").unit_properties.get("moved_round", -1))).is_equal(1)
	for f: Dictionary in sent:
		_t.main.get_node("NetworkManager").callv(f["p"]["m"], f["p"]["a"])
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	for key in ["moved_round", "act_moved_round"]:
		assert_bool(_unit("Mine").unit_properties.has(key)).override_failure_message(key + " stands").is_false()
	assert_int(_said("Mine" + AGAIN)).is_equal(1)


## It walked to its transport and got in: it stays aboard, its models do not come back onto the table.
func test_a_unit_that_got_in_stays_aboard() -> void:
	await _table()
	var truck := _t.unit("gf", 1, "Truck", 1, 6, 0.0, 4.0, {}, ["Transport(11)"])
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_unit("Mine"), truck, true)).is_true()
	await _t.runner.simulate_frames(20)
	var aboard := _at("Mine")
	await _rejoin()
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(aboard)
	assert_bool(_unit("Mine").unit_properties.has("embarked_in")).is_true()


## The control: a table the host loaded is another one. Nothing is taken back on it, also when the unit has the same id.
func test_a_loaded_table_keeps_its_places() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _rejoin(_state(true))
	assert_float(_z("Mine")).is_equal(7.0)
	assert_int(_said(AGAIN)).is_equal(0)


## The control: no activation was open, so a rejoin moves nothing.
func test_an_ended_activation_stays_ended() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _t.end(_unit("Mine"))
	await _rejoin()
	assert_float(_z("Mine")).is_equal(7.0)
	assert_bool(_unit("Mine").is_activated).is_true()
	assert_int(_said(AGAIN)).is_equal(0)


## A regiment's block goes back to its start together with its tray, turned as it stood there: no second full move.
func test_a_regiment_goes_back_with_its_tray(dz_in: float, turn: float, test_parameters := [[-4.0, 0.3], [0.0, 0.02]]) -> void:
	await _table("aofr")
	var tray := ModelInstance.new()
	tray.node = _t.main.opr_army_manager.form_regiment(_unit("Mine")).tray
	tray.node.set_meta("network_id", 7001)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var start := [_at("Mine"), snappedf(tray.node.global_position.z, 0.0001), snappedf(tray.node.rotation.y, 0.001)]
	if dz_in != 0.0:
		await _t.walk(_unit("Mine"), 0.0, dz_in, CoreActivation.CAP_ADVANCE, [tray])
		assert_float(tray.node.global_position.z).override_failure_message("fixture: the block did not walk").is_not_equal(start[1])
	tray.node.rotation.y += turn   # a small one leaves every figure within the 0.1 in that count as no move
	await _rejoin()
	var again: Node3D = (_t.main.opr_army_manager.regiments[_unit("Mine").unit_id] as Regiment).tray
	assert_array([_at("Mine"), snappedf(again.global_position.z, 0.0001), snappedf(again.rotation.y, 0.001)]) \
		.override_failure_message(_log()).is_equal(start)
	assert_int(_said(AGAIN)).is_equal(1)
	var pose := [_unit("Mine").unit_id, again.global_position, again.rotation.y, (again as RegimentTray).member_offsets()]
	assert_array(_frames("sync_regiment_pose").map(func(f: Dictionary) -> Array: return f["p"]["a"])) \
		.override_failure_message("the other table needs the restored regiment pose exactly once").is_equal([pose])


## A Shaken block the guest turned by hand stands as at Start after the rejoin, and has its one pivot again: up to 90
## degrees from that start, not 90 more on top of the turn it had.
func test_a_shaken_block_has_its_pivot_again() -> void:
	await _table("aofr")
	_t.need_epoch(214)   # the Shaken pivot
	var tray: RegimentTray = _t.main.opr_army_manager.form_regiment(_unit("Mine")).tray
	tray.set_meta("network_id", 7001)
	_unit("Mine").is_shaken = true
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var start := tray.rotation.y
	await _turn(tray, 60.0)
	assert_float(rad_to_deg(angle_difference(start, tray.rotation.y))).override_failure_message(_log()).is_equal_approx(60.0, 0.1)
	await _rejoin()
	var again: RegimentTray = (_t.main.opr_army_manager.regiments[_unit("Mine").unit_id] as Regiment).tray
	assert_float(rad_to_deg(angle_difference(start, again.rotation.y))).override_failure_message(_log()).is_equal_approx(0.0, 0.1)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _turn(again, 90.0)
	await _turn(again, 10.0)   # past the pivot: refused
	assert_float(rad_to_deg(angle_difference(start, again.rotation.y))).override_failure_message(_log()).is_equal_approx(90.0, 0.1)


func _wounded_robots() -> GameUnit:
	await _table("gf", false, _row("a", "Mine", 2))
	var mine := _unit("Mine")
	mine.unit_properties["special_rules"] = ["Reanimation"]
	mine.unit_properties["faction_folder"] = "robot_legions"
	mine.models[1].wounds_current = 0
	mine.models[1].is_alive = false
	return mine


## A guest switches from Automatic to Manual. The relay stays connected even if the host goes away during the roll.
func test_manual_embark_waits_for_reanimation(pause: bool, test_parameters := [[false], [true]]) -> void:
	var mine := await _wounded_robots()
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var truck := _t.unit("gf", 1, "Truck", 1, 6, -3.0, 14.0, {}, ["Transport(6)"])
	var wheel: RadialMenuController = _t.main.radial_menu_controller
	var context := {"game_unit": mine}
	wheel._append_transport_items(mine, context, [])
	assert_array(context.get("embark_targets", [])).is_equal([truck])
	var rolls := [0]
	_t.main.dice_roller_control.roll_started.connect(func() -> void:
		rolls[0] += 1
		if pause:
			ArmyImportFlow.host_paused(_t.main))
	assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
	await wheel._on_action_selected("embark_0", context)
	assert_int(rolls[0]).is_equal(1)
	assert_bool(_t.net.is_multiplayer_active()).is_true()
	assert_bool(mine.unit_properties.has("activation_started_round")).is_equal(not pause)
	assert_bool(_t.main.opr_army_manager.transport_of(mine) == truck).is_equal(not pause)
	assert_bool(mine.is_activated).is_equal(not pause)
	assert_array(_frames("sync_unit_embark")).has_size(int(not pause))
	assert_array(_marks()).is_equal([] if pause else [[mine.unit_id, true]])


func test_activate_loses_the_link_during_reanimation(host: bool, pause: bool,
		test_parameters := [[true, false], [false, false], [false, true]]) -> void:
	var mine := await _wounded_robots()
	var before := _state()
	_t.net.is_host = host
	var rolls := [0]
	_t.main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	_t.main.dice_roller_control.roll_started.connect(func() -> void:
		if pause:
			ArmyImportFlow.host_paused(_t.main)   # The guest still has a connection to the relay.
		else:
			_t.net.active = false
			_t.net.is_host = false, CONNECT_ONE_SHOT)
	assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
	await _t.main.radial_menu_controller.card_start_activation(mine)
	assert_int(rolls[0]).is_equal(1)
	assert_bool(CoreActivation.start_running(_t.main, mine)).is_false()
	assert_bool(CoreActivation.session_open(mine.unit_id)).is_equal(host)
	assert_bool(mine.models[1].is_alive).is_equal(host)
	assert_int(mine.models[1].wounds_current).is_equal(int(host))
	assert_bool(mine.unit_properties.has("reanimated_round")).is_equal(host)
	assert_bool(mine.unit_properties.has("activation_started_round")).is_equal(host)
	assert_array(_frames("sync_reanimation")).is_empty()

	_t.net.active = true
	await _rejoin(_state() if host else before)
	var loaded := _unit("Mine")
	if not host:
		assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
		await _t.main.radial_menu_controller.card_start_activation(loaded)
		assert_bool(CoreActivation.session_open(loaded.unit_id)).is_true()
		assert_array(_frames("sync_reanimation")).has_size(1)
	assert_int(rolls[0]).is_equal(1 if host else 2)
	assert_bool(loaded.models[1].is_alive).is_true()
	assert_int(int(loaded.unit_properties.get("reanimated_round", -1))).is_equal(1)
	assert_int(int(loaded.unit_properties.get("activation_started_round", -1))).is_equal(1)


## A waiting Reanimation choice is cut by a rejoin whose newer host state has the round's stamps already (and an
## observer peer is connected): the cut start sends nothing that takes the loaded stamps back.
func test_a_rejoin_with_newer_stamps_leaves_them_alone() -> void:
	await _table()
	_t.main.opr_army_manager.current_round = 2
	var mine := _unit("Mine")
	mine.unit_properties["special_rules"] = mine.get_special_rules() + ["Reanimation"]
	mine.unit_properties["faction_folder"] = "robot_legions"
	for index in [2, 3, 4]:
		var model: ModelInstance = mine.models[index]
		model.wounds_current = 0
		model.is_alive = false
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()
	var ask := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("P1"):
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
	assert_bool(SoloHarness.model_pick_open(_t.main)).override_failure_message("the guest's choice is open: %s" % [_log()]).is_true()
	assert_bool(mine.unit_properties.has("reanimated_round")).override_failure_message("Reanimation is stamped before the choice is answered").is_false()
	assert_bool(mine.unit_properties.has("activation_started_round")).override_failure_message("the start is stamped before the choice is answered").is_false()
	var state := _state().duplicate(true)
	var found := false
	for row: Dictionary in state.get("game_units", []):
		if str(row.get("unit_id", "")) != mine.unit_id:
			continue
		var props: Dictionary = row.get("unit_properties", {})
		props["reanimated_round"] = 2
		props["activation_started_round"] = 2
		found = true
	assert_bool(found).override_failure_message("the host's newer state holds the unit").is_true()
	_t.net.connected_peers.append(3)   # an observer sees every broadcast
	await _rejoin(state)
	until = Time.get_ticks_msec() + 15000
	while not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("the cut Reanimation still runs\n" + _log()).is_true()
	var changed: Array = _frames("sync_unit_property").filter(func(f: Dictionary) -> bool:
		var a: Array = f["p"]["a"]
		return a.size() >= 2 and str(a[0]) == mine.unit_id and str(a[1]) in ["reanimated_round", "activation_started_round"])
	changed.append_array(_frames("sync_reanimation"))
	assert_array(changed).override_failure_message("the cut start sends a stamp change after the rejoin: %s" % [changed]).is_empty()
	var loaded := _unit("Mine")
	assert_int(int(loaded.unit_properties.get("reanimated_round", -1))).override_failure_message("the newer state's Reanimation stamp was taken back").is_equal(2)
	assert_int(int(loaded.unit_properties.get("activation_started_round", -1))).override_failure_message("the newer state's start stamp was taken back").is_equal(2)


## One turn gesture, as the turn key makes it.
func _turn(tray: RegimentTray, degrees: float) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(tray)
	om.begin_rotation_capture()
	om.rotate_selected_group(degrees)
	om.commit_rotation_capture()
	await _t.runner.simulate_frames(3)


## It left its transport in this activation: it stays out, and goes back to where it got out, never to the tray.
func test_a_unit_that_got_out_goes_back_to_where_it_got_out() -> void:
	await _table()
	var truck := _t.unit("gf", 1, "Truck", 1, 6, 0.0, 15.0, {}, ["Transport(11)"])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_unit("Mine"), truck, true)).is_true()
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	_t.disembark(_unit("Mine"))
	await _t.runner.simulate_frames(20)
	var out := _at("Mine")
	await _rejoin()
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(out)
	assert_bool(_unit("Mine").unit_properties.get("embarked_in", "") in ["", null]).is_true()


## The link breaks at the save: nothing has landed, so the shot begins again with the activation.
func test_a_shot_that_waits_for_its_saves_begins_again() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	assert_int(_unit("Foe").get_alive_count()).is_equal(10)
	await _rejoin()
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(12.0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot()
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("no new shot:\n" + _log()).is_less(10)
	assert_bool(_unit("Mine").is_activated).is_true()


## The link breaks at the morale test: the shot has landed, so it is made. The fallen stay, the unit stays where it shot from,
## and neither a second shot nor a second walk is left, only its End.
func test_a_shot_that_has_landed_is_made() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("morale")
	var left := _unit("Foe").get_alive_count()
	assert_int(left).override_failure_message(_log()).is_between(1, 3)
	await _rejoin()
	await _only_end_is_left(7.0, left)


## The link breaks before the strike back: the blows have landed, so the melee is made, also with the link gone.
func test_a_melee_that_has_landed_is_made() -> void:
	await _table()
	_put("Foe", 0.0, 7.0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-3.9, CoreActivation.CAP_CHARGE)
	var stood := _z("Mine")
	await _shoot("attack", true)
	var left := _unit("Foe").get_alive_count()
	assert_int(left).override_failure_message("fixture: no wound before the strike back:\n" + _log()).is_between(1, 9)
	await _rejoin()
	await _only_end_is_left(stood, left)


## Firefight: a lone charger goes down a ledge into base contact with a Foe that strikes first (Counter). Returns its start.
func _down_a_ledge() -> Vector3:
	await _table("gff", false, _row("a", "Mine", 1).merged({"rules": [{"name": "Tough", "rating": 6}], "bases": {"round": "32"}}, true))
	_t.main.table.setup_table(Vector2(4, 4))
	_t.main._lay_generated_board(GeneratedBoard.resolve("tiefwerk", 7))   # the door refuses one under standing models
	var ledge := SkirmishTable.ledge(7, 6.0)
	((_unit("Foe").source_data as OPRApiClient.OPRUnit).weapons[1] as OPRApiClient.OPRWeapon).special_rules.assign(["Counter"])
	(_unit("Foe").models[0] as ModelInstance).node.global_position = ledge[1] + Vector3(0.0, 0.0, 1.27 * INCH)
	var charger: ModelInstance = _unit("Mine").models[0]
	charger.node.global_position = ledge[0]
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_CHARGE)
	assert_bool(await _t.drop(charger, ledge[1], 3.0)).override_failure_message("fixture: the drop was refused:\n" + _log()).is_true()
	return ledge[0]


## Its jump fails: it falls and loses Wounds, and the link breaks while its Morale Test rolls. That is terrain on its own way:
## no attack is made, the unit begins again at its start, and the Wounds stay lost.
func test_a_fall_on_the_way_into_combat_is_no_attack() -> void:
	var start := await _down_a_ledge()
	SoloHarness.instant(_t.main, false)
	var tray: DiceTray = _t.main.dice_roller_control
	tray.roll_started.connect(func() -> void:   # the jump and the fall lie at once, the Morale die rolls on
		if tray.dice_count == 6 and tray._rolling:   # faces that are shown say `roll_started` too
			RollLog.lay.call_deferred(_t.main, range(6).map(func(_i: int) -> int: return _t.main._tray_rng.randi_range(1, 6))))
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 0, 0, 0, 0, 0, 1, 1, 1, 4, 0, 0])).is_true()   # six for the jump, six for the fall
	StrafeFacade.human_attack(_t.main, _unit("Mine"), _unit("Foe"), true)
	await _until(func() -> bool: return _unit("Mine").models[0].wounds_current < 6)
	var left: int = _unit("Mine").models[0].wounds_current
	assert_int(left).override_failure_message("fixture: no fall:\n" + _log()).is_between(1, 3)
	await _rejoin()
	assert_int(_said("Mine" + AGAIN)).override_failure_message(_log()).is_equal(1)
	assert_vector(_unit("Mine").models[0].node.global_position).is_equal_approx(start, Vector3.ONE * 0.001)
	assert_int(_unit("Mine").models[0].wounds_current).is_equal(left)


## The unit stands at `z` with its activation open again: it cannot attack or walk any more, and its End ends it.
func _only_end_is_left(z: float, left: int) -> void:
	assert_int(_unit("Foe").get_alive_count()).is_equal(left)
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(z)
	assert_int(_said("Mine" + AGAIN)).is_equal(0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var asked := _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll").size()
	await StrafeFacade.human_attack(_t.main, _unit("Mine"), _unit("Foe"))
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("it attacked twice:\n" + _log()).is_equal(left)
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll").size()).is_equal(asked)
	await _walk(-3.0)
	assert_float(_z("Mine")).override_failure_message("it walked again:\n" + _log()).is_equal(z)
	await _t.end(_unit("Mine"))
	assert_bool(_unit("Mine").is_activated).override_failure_message("its End does not end it:\n" + _log()).is_true()


## From here the table plays the host, who was told `told` and has the wounds of the cut volley. The guest's seat is 1.
func _as_host(told: Array) -> void:
	_t.net.is_host = true
	for f: Dictionary in told:
		CoreActivation.on_start_told(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
	assert_dict(CoreActivation.told_start(1)).override_failure_message("fixture: the host knows of no start").is_not_empty()


## The faces of an answer whose dice all show 6 (`_answered`).
func _sixes(p: Dictionary, _from: int) -> Array:
	return range(int(p["count"])).map(func(_i: int) -> int: return 6)


## Runs `job` and answers every roll that the other player is asked for with ones, and "Push?" with yes. Returns the kinds it was
## asked. Asked for `gone_at`, player 1 loses the connection again, and their time is over; with `in_time` they are back after
## half a second. `back`: at the first question player 1 is there again.
func _answered(job: Callable, gone_at := "", back := {}, in_time := false, faces_for := Callable()) -> Array:
	var kinds: Array = []
	var ended: Array = []
	_asked = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll").size()
	(func() -> void:
		await job.call()
		ended.append(true)).call()
	var until := Time.get_ticks_msec() + 20000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		var open: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")
		if _asked < open.size():
			var p: Dictionary = open[_asked]["p"]
			var from: int = open[_asked]["to"]
			_asked += 1
			kinds.append(str(p["kind"]))
			assert_bool(CoreActivation.AttackRecord.attacked(_t.main, 1) or gone_at.is_empty()).override_failure_message("a player who comes back now is not told that the attack is open").is_true()
			if not back.is_empty() and kinds.size() == 1:
				_t.net.peer_to_slot = back
				await CoreActivation.settle_cut(_t.main, 1, false)
			if str(p["kind"]) == gone_at:
				_t.net.peer_to_slot = {2: 2}
				_t.net.connected_peers.erase(1)
				CoreActivation.wait_for_lost(_t.main)
				_t.main._solo_release_owner_waiters(from)
				if in_time:
					gone_at = ""
					await get_tree().create_timer(0.5).timeout
					_t.net.peer_to_slot = {1: 1, 2: 2}
					_t.net.connected_peers.append(1)
					_t.main._resend_pending_owner_requests(1)
					CoreActivation.settle_cut(_t.main, 1, false)
				else:
					await CoreActivation.settle_cut(_t.main, 1, true)   # their time is over while the host still settles
				continue
			var push: bool = str(p["ask"].get("choice", {}).get("id", "")).begins_with("push:")
			var faces: Array = range(int(p["count"])).map(func(_i: int) -> int: return 1)
			if faces_for.is_valid():
				faces = faces_for.call(p, from)
			_t.main._on_network_command("roll_result", OwnerResendHarness.answer_frame(_t.main, int(p["req"]),
				["push"] if push else faces), from)
		await get_tree().process_frame
	assert_array(ended).override_failure_message("it never ended\n" + _log()).is_not_empty()
	return kinds


## Mine has walked 5 in and shot Foe below half; the link broke before Foe's Morale Test.
func _cut_before_the_test() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("morale")
	var told := _told()
	await _rejoin()
	assert_array(_unit("Foe").unit_properties.get("morale_owed", [])).override_failure_message("the host does not know of the test") \
		.is_equal([_t.main.opr_army_manager.current_round, 10, 10, 1])
	_as_host(told)


func test_the_morale_test_that_was_owed_is_taken_once() -> void:
	await _cut_before_the_test()
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false))).is_equal(["morale"])
	assert_bool(_unit("Foe").unit_properties.has("morale_owed")).is_false()
	assert_bool(_unit("Mine").is_activated).override_failure_message("its player is back and has the End").is_false()
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true))).is_empty()
	assert_bool(_unit("Mine").is_activated).override_failure_message("its player is away now").is_true()


## The control: a volley that ends as it should owes nothing afterwards.
func test_a_volley_that_ends_owes_nothing() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot()
	assert_int(_unit("Foe").get_alive_count()).is_less(10)
	for who: String in ["Foe", "Mine"]:   # noted before the wounds or the Dangerous dice, taken back after them
		var told := _frames("sync_unit_property").filter(func(f: Dictionary) -> bool:
			return f["p"]["a"][0] == _unit(who).unit_id and f["p"]["a"][1] == "morale_owed")
		assert_array(told.map(func(f: Dictionary) -> bool: return f["p"]["a"][2] == null)).override_failure_message(who).is_equal([false, true])
		assert_bool(_unit(who).unit_properties.has("morale_owed")).is_false()


## The guest closes the game or stays away: 25 seconds from the first loss, also when they were back in between.
func test_a_player_who_stays_away(shot: bool, test_parameters := [[false], [true]]) -> void:
	if shot:
		await _cut_before_the_test()
	else:
		await _table()
		assert_bool(await _t.start(_unit("Mine"))).is_true()
		await _walk(-5.0)
		CoreActivation.reset_all(_t.main)
		_as_host(_told())
	_t.net.peer_to_slot = {2: 2}
	Engine.time_scale = 20.0
	CoreActivation.wait_for_lost(_t.main)
	await get_tree().create_timer(12.0).timeout
	assert_dict(CoreActivation.told_start(1)).override_failure_message("settled before the time is over").is_not_empty()
	await _answered(func() -> void: await get_tree().create_timer(40.0).timeout)
	Engine.time_scale = 1.0
	assert_dict(CoreActivation.told_start(1)).override_failure_message("nobody settled it:\n" + _log()).is_empty()
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(shot)
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(7.0 if shot else 12.0)


## The host gives a lost player's seat to the computer only when the player's time is over and nothing of theirs is open here:
## the computer would act with the unit whose attack is still to be finished, and the player would come back to a seat that is gone.
func test_the_computer_waits_for_a_lost_players_seat(door: String, attack: bool, test_parameters := [["F11", false], ["F11", true],
		["switch", false], ["ask", false]]) -> void:
	await _table()
	_t.net.is_host = true
	_t.guest_leaves()
	_t.net.seats_away[2] = Time.get_ticks_msec()   # this net stands outside the tree and keeps no time of its own
	if attack:   # the time is over, and this table still finishes what the player had begun
		CoreActivation.on_start_told(_t.main, {"unit": _unit("Foe").unit_id, "nr": 1, "round": _t.main.opr_army_manager.current_round,
			"table": _t.net.table_number.wire()}, 2)
		_t.net.seat_is_settled(2)
	_t.net.wire.clear()
	match door:
		"F11":
			await _t.main._run_solo_ai_turn()
		"switch":
			_t.main._on_solo_ai_toggled(true, 2)
		"ask":
			_t.main._on_solo_ai_toggled(true, 2, 3)
	await _t.runner.simulate_frames(3)
	assert_dict(_t.main.solo_ai_slots).override_failure_message("the computer has the seat").is_empty()
	assert_bool(_unit("Foe").is_activated).override_failure_message("the computer has played it:\n" + _log()).is_false()
	var said := "P2 lost the connection and may still come back"
	if door == "ask":
		assert_str(str(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "ask_ai_seat"))).contains(said)
	else:
		assert_bool(_t.toast_shows(said)).override_failure_message("the host does not read why").is_true()
	if attack:
		CoreActivation.forget_end(_t.main, _unit("Foe"))
	else:
		_t.net.seat_is_settled(2)
	_t.main._on_solo_ai_toggled(true, 2)
	assert_array(_t.main.solo_ai_slots.keys()).override_failure_message("the seat is never free again").is_equal([2])


## A guest's shot from its own open activation has landed, then its link cuts inside the 25 seconds. F11 leaves the seat
## alone and names the lost player, and the shooting unit stays unactivated and does not fire again.
func test_f11_leaves_a_lost_players_seat_alone_after_a_landed_shot() -> void:
	await _table("gf", false, _row("a", "Mine", 20))
	_t.net.my_slot = 2
	_t.main._apply_turn_token(2)
	assert_bool(await _t.start(_unit("Foe"))).is_true()
	var before: int = _unit("Mine").get_alive_count()
	await _shoot("morale", false, [0, 0, 0, 0, 0, 0, 0, 1], 1, "Foe", "Mine")
	var survivors: int = _unit("Mine").get_alive_count()
	assert_int(survivors).override_failure_message("fixture: the shot did not land\n" + _log()).is_less(before)
	assert_bool(_unit("Foe").is_activated).override_failure_message("fixture: the shooter's activation ended").is_false()
	var told := _told()
	await _rejoin()
	_t.net.my_slot = 1
	_t.net.is_host = true
	for f: Dictionary in told:
		CoreActivation.on_start_told(_t.main, bytes_to_var(var_to_bytes(f["p"])), 2)
	assert_bool(CoreActivation.seat_is_open(2)).override_failure_message("fixture: the host knows no open start for P2").is_true()
	_t.guest_leaves()
	_t.net.seats_away[2] = Time.get_ticks_msec()
	_t.net.wire.clear()
	await _t.main._run_solo_ai_turn()
	await _t.runner.simulate_frames(3)
	assert_dict(_t.main.solo_ai_slots).override_failure_message("the computer has the lost seat").is_empty()
	assert_bool(_unit("Foe").is_activated).override_failure_message("the computer played the shooter:\n" + _log()).is_false()
	assert_int(_unit("Mine").get_alive_count()).override_failure_message("the shooter fired again:\n" + _log()).is_equal(survivors)
	assert_bool(_t.toast_shows("P2 lost the connection and may still come back")).override_failure_message("the host does not read why").is_true()


## The last model of a unit that has begun is taken away while its player is lost. They come back and have no End for it: the
## host ends the activation, the turn goes on, and nobody waits for the dead unit.
func test_a_unit_that_fell_while_its_player_was_away_has_ended(shot: bool, test_parameters := [[false], [true]]) -> void:
	if shot:
		await _cut_before_the_test()
	else:
		await _table()
		assert_bool(await _t.start(_unit("Mine"))).is_true()
		await _walk(-5.0)
		CoreActivation.reset_all(_t.main)
		_as_host(_told())
	for m: ModelInstance in _unit("Mine").models:
		m.is_alive = false
	_t.net.wire.clear()
	await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false))
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the others wait for a dead unit:\n" + _log()).is_empty()
	assert_bool(_unit("Mine").is_activated).override_failure_message("its activation is not over:\n" + _log()).is_true()
	assert_array(_marks()).override_failure_message("the other tables hear of no End").is_equal([[_unit("Mine").unit_id, true]])
	assert_int(_said("Mine: no model of it is left, the activation ends with what has landed.")).is_equal(1)
	assert_bool(CoreActivation.work_is_open()).is_false()


## Four of Mine are down, and the host has its wounds card open on the last figure.
func _card_on_the_last_figure() -> WoundsDialog:
	for i in range(1, 5):
		_unit("Mine").models[i].is_alive = false
	_t.main.radial_menu_controller.card_open_wounds(_unit("Mine"))
	return _t.main.radial_menu_controller.wounds_dialog


## The host's wounds card still shows that last figure when its player's table stands again, and Plus may give it back. Whether the unit
## has fallen is decided when the card is closed: its activation has ended, or it begins again at its start, also for a player who is
## lost for good meanwhile. Plus before that table stands is an ordinary return.
func test_an_open_wounds_card_is_waited_for(order: String, test_parameters := [["back, plus"], ["plus, back"], ["back"], ["back, plus, minus"],
		["back, for good, plus"], ["back, for good"]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	CoreActivation.reset_all(_t.main)
	_as_host(_told())
	var card := _card_on_the_last_figure()
	card.minus_button.pressed.emit()
	assert_bool(SoloController.unit_gone(_unit("Mine"))).override_failure_message("fixture: somebody is left").is_true()
	_t.net.wire.clear()
	var over: Array = []
	for step: String in order.split(", "):
		if step == "back":
			(func() -> void:
				await CoreActivation.settle_cut(_t.main, 1, false)
				over.append(true)).call()
		elif step == "for good":
			CoreActivation.settle_cut(_t.main, 1, true)
		else:
			(card.plus_button if step == "plus" else card.minus_button).pressed.emit()
		await get_tree().create_timer(0.4).timeout
		if order.begins_with("back"):
			assert_array(over + _marks()).override_failure_message("decided under the open card, after '%s'\n%s" % [step, _log()]).is_empty()
	card.close()
	await _until(func() -> bool: return not over.is_empty())
	var fell := SoloController.unit_gone(_unit("Mine"))
	assert_bool(fell).is_equal(not order.ends_with("plus") and order != "plus, back")
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(fell)
	assert_array(_marks()).is_equal([[_unit("Mine").unit_id, true]] if fell else [])
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the others wait").is_empty()
	assert_bool(CoreActivation.work_is_open()).is_false()
	if order.begins_with("back") and not fell:
		assert_float(_z("Mine")).override_failure_message("it stands where it had walked to").is_equal(12.0)


## Player 1 is lost once more, and `_there` again.
func _lost_again() -> void:
	_t.net.peer_to_slot = {2: 2}
	_t.net.connected_peers.erase(1)
	CoreActivation.wait_for_lost(_t.main)


func _there() -> void:
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.connected_peers.append(1)


## The same after its attack, whose test the host still takes: the card was open before, or it is opened during the test. Then its press waits
## for the end of the test. Nothing is decided while the card is open or while the player is lost once more. A figure that is back then
## leaves the End to its player.
func test_an_open_wounds_card_after_an_attack(before: bool, order: String, test_parameters := [[true, "plus, close"], [true, "close"],
		[false, "plus, close"], [false, "close"], [false, "plus, minus, close"], [false, "lost, close, back"], [false, "lost, close, for good"]]) -> void:
	await _cut_before_the_test()
	var card: WoundsDialog
	if before:
		card = _card_on_the_last_figure()
		card.minus_button.pressed.emit()
	_t.net.wire.clear()
	var over: Array = []
	(func() -> void:
		await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false))
		over.append(true)).call()
	if not before:
		assert_bool(CoreActivation.settling.has(1)).override_failure_message("fixture: nothing is settled").is_true()
		card = _card_on_the_last_figure()
		card.minus_button.pressed.emit()
		assert_bool(SoloController.unit_gone(_unit("Mine"))).override_failure_message("a wound by hand under the test").is_false()
	await get_tree().create_timer(2.0).timeout
	if not before:
		card.minus_button.pressed.emit()
		assert_bool(SoloController.unit_gone(_unit("Mine"))).override_failure_message("still refused after the test\n" + _log()).is_true()
	for step: String in order.split(", "):
		assert_array(over + _marks()).override_failure_message("decided before '%s'\n%s" % [step, _log()]).is_empty()
		assert_dict(CoreActivation.told_start(1)).override_failure_message("its start is forgotten before '%s'" % step).is_not_empty()
		match step:
			"plus": card.plus_button.pressed.emit()
			"minus": card.minus_button.pressed.emit()
			"close": card.close()
			"lost": _lost_again()
			"back":
				_there()
				CoreActivation.settle_cut(_t.main, 1, false)
			"for good": CoreActivation.settle_cut(_t.main, 1, true)
		await get_tree().create_timer(0.5).timeout
	await _until(func() -> bool: return not over.is_empty())
	var back := order == "plus, close"
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(not back)
	assert_array(_marks()).is_equal([] if back else [[_unit("Mine").unit_id, true]])
	assert_dict(CoreActivation.settling).is_empty()
	assert_bool(CoreActivation.told_start(1).is_empty()).override_failure_message("the End is its player's").is_equal(not back)


## The player is lost once more while the card is open: their time runs, and closing the card decides nothing before they are back.
func test_a_wounds_card_closed_while_its_player_is_away_decides_nothing() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	CoreActivation.reset_all(_t.main)
	_as_host(_told())
	var card := _card_on_the_last_figure()
	card.minus_button.pressed.emit()
	_t.net.wire.clear()
	CoreActivation.settle_cut(_t.main, 1, false)
	_lost_again()
	card.close()
	await get_tree().create_timer(0.5).timeout
	assert_dict(CoreActivation.told_start(1)).override_failure_message("their time does not run\n" + _log()).is_not_empty()
	assert_array(_marks()).is_empty()
	_there()
	CoreActivation.settle_cut(_t.main, 1, false)
	await _until(func() -> bool: return CoreActivation.settling.is_empty())
	assert_array(_marks()).is_equal([[_unit("Mine").unit_id, true]])
	assert_bool(CoreActivation.work_is_open()).is_false()


## The player's table has told its End again, and the link breaks once more before that table has reported: the activation is over, so
## nothing waits for that player any more, and the host ends nothing itself.
func test_an_end_told_again_before_another_loss_ends_the_wait() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	CoreActivation.reset_all(_t.main)
	_as_host(_told())
	var card := _card_on_the_last_figure()
	card.minus_button.pressed.emit()
	_t.net.wire.clear()
	CoreActivation.settle_cut(_t.main, 1, false)
	_lost_again()
	card.plus_button.pressed.emit()
	card.close()
	await get_tree().create_timer(0.5).timeout
	assert_bool(CoreActivation.settling.has(1)).override_failure_message("fixture: nothing waits\n" + _log()).is_true()
	_there()
	_t.net._deliver(1, {"t": "rpc", "p": {"m": "sync_unit_activation", "a": [_unit("Mine").unit_id, true, _t.main.opr_army_manager.current_round]}})
	await _t.runner.simulate_frames(5)
	assert_bool(_unit("Mine").is_activated).override_failure_message("fixture: the End did not arrive\n" + _log()).is_true()
	_lost_again()
	await ArmyImportFlow.time_passes(get_tree(), 65.0)
	assert_dict(CoreActivation.settling).override_failure_message("nobody can start any more").is_empty()
	assert_bool(CoreActivation.work_is_open()).is_false()
	assert_str(ActionReservation._who_plays(_t.main, 2, 2)).is_empty()
	assert_array(_marks()).override_failure_message("the host ends it once more").is_empty()
	assert_int(_frames("sync_turn_state").size()).override_failure_message("one hand-over\n" + _log()).is_equal(1)


## The host gives figures back when their player's table has reported already and the report is still on its way: "all" had fallen, so
## nobody took the walk back there, or "one" of five did not go back with the others. The host takes the rest of the walk back.
func test_a_figure_given_back_behind_the_report(who: String, test_parameters := [["all"], ["one"], ["nobody"]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	var told := _told()
	var all := who == "all"
	for m: ModelInstance in _unit("Mine").models.slice(0 if all else 1):
		m.apply_damage(m.wounds_current)
	var state := _host_table(told)
	_forget()
	await _rejoin(state)
	var reports: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "table_stands")
	assert_int(reports.size()).is_equal(1)
	assert_float(_z("Mine")).override_failure_message("fixture: at the player's table").is_equal(7.0 if all else 12.0)

	_as_host(told)
	_t.net.peer_to_slot = {1: 1, 2: 2}
	ArmyImportFlow.send_state(_t.main, 1)
	var report: Dictionary = (reports[0]["p"] as Dictionary).merged({"attempt": _attempt()}, true)
	var card: WoundsDialog = _t.main.radial_menu_controller.wounds_dialog
	card.open(_unit("Mine").models[0 if all else 1])
	if who != "nobody":
		card.plus_button.pressed.emit()
	var stand := _unit("Mine").get_alive_models()
	assert_int(stand.size()).override_failure_message("fixture: who stands").is_equal(2 if who == "one" else 1)
	var said := _said(AGAIN)
	_t.net.wire.clear()
	_t.main._on_network_command("table_stands", report, 1)
	await get_tree().create_timer(0.5).timeout
	card.close()
	for m: ModelInstance in stand:
		assert_float(snappedf(m.node.global_position.z / INCH, 0.01)).override_failure_message("it stands where it had walked to\n" + _log()).is_equal(12.0)
	assert_int(_said(AGAIN) - said).is_equal(0 if who == "nobody" else 1)
	assert_bool(_frames("move_object_networked").is_empty()).override_failure_message("its player's table is told").is_equal(who == "nobody")
	assert_dict(CoreActivation.told_start(1)).is_empty()
	assert_bool(_unit("Mine").is_activated).is_false()


## The same start, but the host has gone on to the next round meanwhile: it is forgotten, and the dead unit spends nothing there. A seat
## that was away is still told that its start is settled: its table may be building from a state of the older round, where that start
## would look open.
func test_a_fallen_units_start_of_an_older_round_is_forgotten(away: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	CoreActivation.reset_all(_t.main)
	_as_host(_told())
	for m: ModelInstance in _unit("Mine").models:
		m.is_alive = false
	_t.main.opr_army_manager.current_round += 1
	_t.net.wire.clear()
	var said := _t.lines.size()
	await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, away))
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the others wait for a dead unit:\n" + _log()).is_empty()
	assert_bool(_unit("Mine").is_activated).override_failure_message("it has acted in a round it never saw:\n" + _log()).is_false()
	# that one word and nothing else but presence: no mark, no turn
	var stray: Array = PresenceFrames.without_presence(_t.net.wire)
	assert_array(stray.map(func(f: Dictionary) -> Array: return [f["t"], f["p"].get("settled")])) \
			.override_failure_message("a mark or a turn went out: %s" % [stray]).is_equal([["activation_start", _unit("Mine").unit_id]] if away else [])
	assert_array(_t.lines.slice(said)).is_empty()
	assert_bool(CoreActivation.work_is_open()).is_false()


## The attempt of the full table that the host has sent last.
func _attempt() -> int:
	return int(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state").back()["p"]["state"]["attempt"])


## The link is back in time, the table takes longer. The player is there, so it is waited for; only the report of the newest
## table settles the seat, and only while its player is there. One that never comes ends the wait after a minute.
func test_a_table_that_builds_slowly_is_waited_for(comes: bool, test_parameters := [[true], [false]]) -> void:
	await _cut_before_the_test()
	var owes := func() -> bool: return _unit("Foe").unit_properties.has("morale_owed")
	_t.net.peer_to_slot = {1: 1, 2: 2}
	ArmyImportFlow.send_state(_t.main, 1)
	var before := _attempt()
	_t.net._on_peer_disconnected(1)
	_t.net.peer_to_slot = {2: 2}
	CoreActivation.wait_for_lost(_t.main)
	await ArmyImportFlow.time_passes(get_tree(), 10.0)
	ArmyImportFlow.table_stands(_t.main, 1, before)
	assert_bool(owes.call()).override_failure_message("a report from before the loss settled an empty seat").is_true()
	_t.net.peer_to_slot = {1: 1, 2: 2}
	ArmyImportFlow.send_state(_t.main, 1)
	ArmyImportFlow.table_stands(_t.main, 1, before)
	await ArmyImportFlow.time_passes(get_tree(), 40.0)   # 50 seconds after the loss, 40 after the return
	assert_bool(owes.call()).override_failure_message("settled while the table is built:\n" + _log()).is_true()
	var newest := _attempt()
	_t.net.wire.clear()
	await _answered(func() -> void:
		if comes:
			ArmyImportFlow.table_stands(_t.main, 1, newest)
		await ArmyImportFlow.time_passes(get_tree(), 40.0))
	assert_bool(owes.call()).override_failure_message("nobody settled it:\n" + _log()).is_false()
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(not comes)   # the player who is back has the End
	assert_array(_marks()).override_failure_message("what the other table was told").is_equal([] if comes else [[_unit("Mine").unit_id, true]])
	assert_int(_frames("sync_turn_state").size()).override_failure_message("how often the turn went on").is_equal(0 if comes else 1)


## The guest's table takes more than a minute, and by then this host has put the walk back. The End that the guest tells again
## out of that table comes too late: the unit has not acted, both tables say so and the turn stays. In time, the End counts.
## Both hold also when the host has switched the rules to Manual meanwhile.
func test_an_end_out_of_a_table_that_took_too_long_is_refused(in_time: bool, level: int, test_parameters := [
		[true, RulesAutomation.Level.AUTOMATIC], [false, RulesAutomation.Level.AUTOMATIC], [true, RulesAutomation.Level.MANUAL],
		[false, RulesAutomation.Level.MANUAL]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	CoreActivation.reset_all(_t.main)
	_as_host(_told())
	_t.main.opr_army_manager.rules_automation = level
	_t.net.peer_to_slot = {1: 1, 2: 2}
	ArmyImportFlow.send_state(_t.main, 1)
	if not in_time:
		await ArmyImportFlow.time_passes(get_tree(), 65.0)
	assert_float(_z("Mine")).override_failure_message("fixture: the walk").is_equal(7.0 if in_time else 12.0)
	_t.net.wire.clear()
	_t.net._deliver(1, {"t": "rpc", "p": {"m": "sync_unit_activation", "a": [_unit("Mine").unit_id, true, _t.main.opr_army_manager.current_round]}})
	await _t.runner.simulate_frames(5)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(in_time)
	if not in_time:
		assert_array(_marks()).override_failure_message("the guest was not told").is_equal([[_unit("Mine").unit_id, false]])
		assert_array(_frames("sync_turn_state")).override_failure_message("the turn went on").is_empty()


## The first loss counts: back after ten seconds and lost again, 24 seconds after it, the player has one second left.
func test_a_second_loss_does_not_start_the_time_again() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	CoreActivation.reset_all(_t.main)
	_as_host(_told())
	_t.net.peer_to_slot = {2: 2}
	CoreActivation._lost_since[1] = Time.get_ticks_msec() - 24000
	CoreActivation.wait_for_lost(_t.main)
	await get_tree().create_timer(2.0).timeout
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the time began again").is_empty()
	assert_float(_z("Mine")).is_equal(12.0)


## A player who is connected and has no seat yet is waited for by every roll: one who is gone is neither.
func _attacker_is_here(here: bool) -> void:
	_t.net.peer_to_slot = {1: 1, 2: 2} if here else {2: 2}
	_t.net.connected_peers.erase(1)
	if here:
		_t.net.connected_peers.append(1)


## The host's own link breaks, 28 seconds after the guest was first lost in this activation. `there`: the guest was back by then
## and has lost nothing. Their time begins when the host is back; it ends when the relay does not name them any more, and it is
## forgotten when it does (`named`) and their table stands. Not `there`: the time has gone on, nobody gets a new one.
func test_the_hosts_own_loss_takes_no_time_from_a_guest(there: bool, named: bool, test_parameters := [[true, true], [true, false], [false, false]]) -> void:
	await _cut_before_the_test()
	_attacker_is_here(there)
	CoreActivation._lost_since[1] = Time.get_ticks_msec() - 28000
	ArmyImportFlow.link_lost(_t.main)
	_t.net.wire.clear()
	await _answered(func() -> void:
		MapHostFacade.host_rejoined(_t.main)
		_attacker_is_here(false)   # the seat is given up until its player has announced themselves again
		ArmyImportFlow.player_left(_t.main, 1)
		await get_tree().create_timer(2.0).timeout
		assert_bool(CoreActivation.told_start(1).is_empty()).override_failure_message("whose time was over:\n" + _log()).is_equal(not there)
		if named:
			_attacker_is_here(true)
			ArmyImportFlow.send_state(_t.main, 1)
			ArmyImportFlow.table_stands(_t.main, 1, _attempt())
			await _until(func() -> bool: return not _unit("Foe").unit_properties.has("morale_owed"))
			if CoreActivation._lost_since.has(1):
				CoreActivation._lost_since[1] -= 28000   # half a minute later
			_attacker_is_here(false)
			ArmyImportFlow.player_left(_t.main, 1)   # their own link, for the first time
			await get_tree().create_timer(2.0).timeout
			assert_dict(CoreActivation.told_start(1)).override_failure_message("the host's loss has cost them their time:\n" + _log()).is_not_empty()
		await ArmyImportFlow.time_passes(get_tree(), 25.0))
	assert_bool(_unit("Mine").is_activated).override_failure_message("nobody ended it:\n" + _log()).is_true()
	assert_int(_frames("sync_turn_state").size()).override_failure_message("how often the turn went on").is_equal(1)


## The acting guest leaves while the host is away, and nobody keeps the room. The host opens it again, and its link breaks once
## more before the 25 seconds are over. The real relay link says who is there: the time goes on from the first return, the
## host's table finishes the attack, and who comes later finds it finished. `between`: the guest came in before the second
## break, so they have lost nothing and their time begins with the second return.
func test_a_second_loss_of_the_host_gives_no_new_time(between: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	_attacker_is_here(true)
	var relay := RelayMultiplayerPeer.new()
	var hears := func(type: String, id: int) -> void: relay._process_control_message(JSON.stringify({"type": type, "peer_id": id, "code": "ABC123"}))
	hears.call("room_created", 1)
	hears.call("peer_connected", 5)   # the acting guest at the relay
	relay.peer_left.connect(func(_id: int) -> void:
		_attacker_is_here(false)
		ArmyImportFlow.player_left(_t.main, 1))
	relay.relay_connection_lost.connect(func() -> void: ArmyImportFlow.link_lost(_t.main))
	relay.host_rejoined.connect(func() -> void: MapHostFacade.host_rejoined(_t.main))
	var stands := func() -> void:
		_attacker_is_here(true)
		ArmyImportFlow.send_state(_t.main, 1)
		ArmyImportFlow.table_stands(_t.main, 1, _attempt())
	_t.net.wire.clear()
	var asked := await _answered(func() -> void:
		for outage in 2:
			relay._on_connection_lost()
			relay._is_reconnecting = true
			hears.call("room_created", 1)
			assert_dict(CoreActivation.told_start(1)).override_failure_message("the time is not over yet").is_not_empty()
			if outage == 0:
				CoreActivation._lost_since[1] -= 23000   # 23 seconds later
				if between:
					hears.call("peer_connected", 5)
		await ArmyImportFlow.time_passes(get_tree(), 4.0)
		if between:
			assert_bool(CoreActivation.settling.is_empty()).override_failure_message("their time was over:\n" + _log()).is_true()
			stands.call()
		await _until(func() -> bool: return not CoreActivation.AttackRecord.attacked(_t.main, 1))
		if not between:
			stands.call()   # at 30 seconds
			await get_tree().create_timer(1.0).timeout)
	assert_array(asked).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(["defense", "morale"])
	assert_int(CoreActivation.AttackRecord.open_attack(_t.main, 1)).is_equal(0)
	assert_bool(_unit("Mine").is_activated).override_failure_message("who has the End:\n" + _log()).is_equal(not between)
	assert_int(_frames("sync_turn_state").size()).override_failure_message("how often the turn went on").is_equal(0 if between else 1)


## The guest is back and builds its table when the host's own link breaks, and the minute for that table would end while the
## host is away and hears no report. That wait is over with the host's link, and the table sent on the return has its own
## minute. `shot`: an attack has landed, else the unit has only walked.
func test_the_hosts_loss_ends_the_wait_for_a_table(shot: bool, test_parameters := [[true], [false]]) -> void:
	if shot:
		await _cut_before_the_test()
	else:
		await _table()
		assert_bool(await _t.start(_unit("Mine"))).is_true()
		await _walk(-5.0)
		CoreActivation.reset_all(_t.main)
		_as_host(_told())
	_t.net.peer_to_slot = {1: 1, 2: 2}
	ArmyImportFlow.send_state(_t.main, 1)
	var before := _attempt()
	await ArmyImportFlow.time_passes(get_tree(), 55.0)
	ArmyImportFlow.link_lost(_t.main)
	await ArmyImportFlow.time_passes(get_tree(), 10.0)
	MapHostFacade.host_rejoined(_t.main)
	ArmyImportFlow.table_stands(_t.main, 1, before)
	ArmyImportFlow.send_state(_t.main, 1)
	await ArmyImportFlow.time_passes(get_tree(), 50.0)
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the old minute has cost them their activation:\n" + _log()).is_not_empty()
	assert_float(_z("Mine")).override_failure_message("the walk was taken back").is_equal(7.0)
	await _answered(func() -> void:
		ArmyImportFlow.table_stands(_t.main, 1, _attempt())
		await get_tree().create_timer(2.0).timeout)
	assert_bool(_unit("Foe").unit_properties.has("morale_owed")).override_failure_message(_log()).is_false()
	assert_bool(_unit("Mine").is_activated).override_failure_message("its player is there and has the End").is_false()


var _cut_number: int


## The link breaks with a die of the attack thrown. The guest's table comes back with the attack open at the host, who has
## the record that the guest sent.
func _cut_in_the_attack(told: Array) -> void:
	var record: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record").duplicate(true)   # as sent: the list of dice grows on
	assert_bool(record[0]["p"].has("board")).override_failure_message("fixture: no board was sent").is_true()
	var stood := _z("Mine")
	_cut_number = record[0]["p"]["attack"]
	await _rejoin(_state().merged({"open_attack": _cut_number}, true))
	assert_float(_z("Mine")).override_failure_message("a die was thrown, the attack is made:\n" + _log()).is_equal(stood)
	assert_bool(CoreActivation.attack_pending(_t.main)).override_failure_message("the guest may act before the host is done").is_true()
	_t.net.command_received.emit("attack_finished", _cut_number - 1, 1)
	assert_bool(CoreActivation.attack_pending(_t.main)).override_failure_message("the word for an older attack let the guest go").is_true()
	_t.net.command_received.emit("attack_finished", _cut_number, 1)
	assert_bool(CoreActivation.attack_pending(_t.main)).override_failure_message("the guest waits for good").is_false()
	_as_host(told)
	for f: Dictionary in record:
		CoreActivation.AttackRecord.keep(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)


## Mine has shot at the block Foe and waits for the saves, and its player's link breaks. This table is the host now.
func _shot_at_a_block_is_cut(foe := _row("b", "Foe", 10), blocks := ["Foe"], by_card := false) -> void:
	await _table("aofr", false, _row("a", "Mine", 1 if by_card else 5), foe)
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	for called: String in blocks:
		_t.main.opr_army_manager.form_regiment(_unit(called))
	if by_card:
		_minus_on_the_card("Foe")
	elif foe["size"] < 10:
		_says(2, "sync_model_wounds", [_unit("Foe").unit_id, 0, 2, true])   # its owner's card, before the shot
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot("defense", false, [0, 1] if by_card else [0, 0, 0, 0, 0, 0, 0, 1])
	await _cut_in_the_attack(_told())
	_t.net.peer_to_slot = {1: 1, 2: 2, 3: 3}


func _minus_on_the_card(called: String) -> void:
	_t.main.radial_menu_controller.card_open_wounds(_unit(called))
	var card: WoundsDialog = _t.main.radial_menu_controller.wounds_dialog
	card.minus_button.pressed.emit()
	card.close()


func _says(peer: int, method: String, args: Array) -> void:
	_t.net._on_raw_command(peer, MPCommand.encode("rpc", 1, {"m": method, "a": args}, _t.net.table_number.wire()))


func _off(called: String) -> Array:
	var u := _unit(called)
	return range(u.models.size()).filter(func(i: int) -> bool: return not u.models[i].is_alive)


## Before the host finishes a cut shot at a block, figures are taken off by hand: on the card here, or at another table, the shooter's own
## too. Every save passes, and the table stays as the hands have left it, the block that nobody shot at as well.
func test_a_cut_shot_goes_on_from_the_table_as_it_stands(by: String, off: Dictionary, test_parameters := [["nobody", {}], ["the card here", {"Foe": [8, 9]}],
		["a third table", {"Foe": [8, 9]}], ["a third table, one figure", {"Foe": [9]}], ["the shooting table", {"Foe": [8, 9]}],
		["the shooting table, another block", {"Other": [4]}]]) -> void:
	await _shot_at_a_block_is_cut(_row("b", "Foe", 10), ["Foe", "Other"])
	var foe := _unit("Foe").unit_id
	var tray: RegimentTray = _t.main.opr_army_manager.regiments[foe].tray
	match by:
		"the card here":
			_t.main.opr_army_manager.regiment_take_casualty(tray)
			_t.main.opr_army_manager.regiment_take_casualty(tray)
		"a third table", "the shooting table":
			_says(1 if by == "the shooting table" else 3, "sync_regiment_wounds", [foe, 2, {}, false])
		"a third table, one figure":
			_says(3, "sync_model_wounds", [foe, 9, 0, false])
		"the shooting table, another block":
			_says(1, "sync_regiment_wounds", [_unit("Other").unit_id, 1, {}, false])
	for called: String in ["Foe", "Other"]:
		assert_array(_off(called)).override_failure_message("fixture: %s" % called).is_equal(off.get(called, []))
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true), "", {}, false, _sixes)) \
		.override_failure_message("fixture: the host did not go on with the shot: %s" % _log()).contains(["defense"])
	for called: String in ["Foe", "Other"]:
		assert_array(_off(called)).override_failure_message("%s: %s" % [called, _log()]).is_equal(off.get(called, []))
		assert_int(int(_t.main.opr_army_manager.regiments[_unit(called).unit_id].wounds_taken)).override_failure_message(called).is_equal(off.get(called, []).size())


## The same for one figure of a Tough block on the host's own card, which leaves the block's count as it was: the figure had lost a wound
## before the shot, now it is off.
func test_a_figure_killed_on_the_hosts_card_stays_off() -> void:
	await _shot_at_a_block_is_cut(_tough_foe())
	var foe := _unit("Foe")
	var reg: Regiment = _t.main.opr_army_manager.regiments[foe.unit_id]
	reg.wounds_taken = 0
	reg.picked = {}
	_t.net.peer_to_slot.erase(1)   # the shooter's player is away: only then is the card free
	_t.main.radial_menu_controller.card_open_wounds(foe)
	var card: WoundsDialog = _t.main.radial_menu_controller.wounds_dialog
	card.minus_button.pressed.emit()
	card.minus_button.pressed.emit()
	card.close()
	assert_array(_off("Foe")).override_failure_message("fixture: the card did not take it off").is_equal([0])
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true), "", {}, false, _sixes)).contains(["defense"])
	assert_array(_off("Foe")).override_failure_message(_log()).is_equal([0])


## A figure of a Tough block that still stands has lost a wound on the card before the shot. The host goes on with the cut shot, one more wound
## lands, and both count.
func test_a_wound_on_the_card_and_one_of_the_cut_shot_both_count() -> void:
	await _shot_at_a_block_is_cut(_tough_foe(), ["Foe"], true)
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true))).contains(["defense"])
	var foe := _unit("Foe")
	assert_array(foe.models.map(func(m: ModelInstance) -> int: return m.wounds_current)).override_failure_message(_log()).is_equal([2, 3, 3, 2])
	assert_int(int(_t.main.opr_army_manager.regiments[foe.unit_id].wounds_taken)).override_failure_message(_log()).is_equal(2)


func _tough_foe() -> Dictionary:
	return _row("b", "Foe", 4).merged({"rules": [{"name": "Tough", "rating": 3}]}, true)


## The host has taken the whole shooting block off on its card and still has the card open when the shooter's time is over. Plus gives one
## figure back, and the shot goes on: that one figure stands, not the five that shot.
func test_plus_on_the_shooters_card_gives_back_one_figure() -> void:
	await _shot_at_a_block_is_cut(_row("b", "Foe", 10), ["Mine", "Foe"])
	_t.net.peer_to_slot.erase(1)   # their player is away: only then is the card free
	_t.main.radial_menu_controller.card_open_wounds(_unit("Mine"))
	var card: WoundsDialog = _t.main.radial_menu_controller.wounds_dialog
	for i in 5:
		card.minus_button.pressed.emit()
	assert_int(_unit("Mine").get_alive_count()).override_failure_message("fixture: the card did not take them off").is_equal(0)
	var over: Array = []
	(func() -> void:
		over.append(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true), "", {}, false, _sixes))).call()
	await get_tree().create_timer(1.0).timeout
	assert_array(over).override_failure_message("decided while the card is open: %s" % _log()).is_empty()
	card.plus_button.pressed.emit()
	card.close()
	await _until(func() -> bool: return not over.is_empty())
	assert_array(over).override_failure_message("fixture: the shot did not go on: %s" % _log()).is_equal([["defense"]])
	assert_array(_off("Mine")).override_failure_message(_log()).is_equal([1, 2, 3, 4])


## The link breaks right behind the wounds on a block: they came through, the word that they have landed did not. The host goes on from the
## dice, whose wounds are on the block already.
func test_wounds_on_a_block_land_once_when_the_word_of_them_is_lost() -> void:
	await _table("aofr", false, _row("a", "Mine", 5), _tough_foe())
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var foe := _unit("Foe")
	_t.main.opr_army_manager.form_regiment(foe)
	_t.main.opr_army_manager.network_manager = _t.net   # it tells the room of a block's wounds
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot("morale", false, [0, 0, 0, 0, 0, 0, 0, 1, 1, 1])
	var landed: Array = _frames("sync_regiment_wounds")
	assert_array(landed.map(func(f: Dictionary) -> int: return f["p"]["a"][1])).override_failure_message("fixture: %s" % _log()).is_equal([7])
	var told: int = _t.net.wire.find(landed[0])
	_t.net.wire.assign(range(_t.net.wire.size()).filter(func(i: int) -> bool: return i < told or str(_t.net.wire[i]["t"]) != "attack_record") \
		.map(func(i: int) -> Dictionary: return _t.net.wire[i]))
	await _cut_in_the_attack(_told())
	foe = _unit("Foe")   # built anew
	var left := func() -> Array: return foe.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)
	assert_array(left.call()).override_failure_message("fixture: the wounds did not come through").is_equal([3, 2, 0, 0])
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true), "", {}, false, _sixes)).contains(["morale"])
	assert_array(left.call()).override_failure_message(_log()).is_equal([3, 2, 0, 0])
	assert_int(int(_t.main.opr_army_manager.regiments[foe.unit_id].wounds_taken)).is_equal(7)


## The first weapon's hits wait for their blocks. An attacker who is back is asked for the second weapon and for nothing the
## host has; for one who stays away it is not thrown. The blocks and the Morale Test come once, and nobody shoots again.
## `marked`: the message that the unit has shot came through, the first wound behind it did not.
func test_a_cut_volley_goes_on_at_the_host(away: bool, marked: bool, test_parameters := [[false, false], [true, false], [false, true]]) -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("fixture: something has landed").is_equal(10)
	if marked:
		_unit("Mine").unit_properties["shot_round"] = _t.main.opr_army_manager.current_round
	await _cut_in_the_attack(_told())
	if away:
		_t.net.peer_to_slot = {2: 2}
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, away))
	assert_array(asked).override_failure_message(_log()).is_equal(["defense", "morale"] if away else ["defense", "attack", "morale"])
	assert_int(_unit("Foe").get_alive_count()).override_failure_message(_log()).is_between(1, 3)
	assert_int(_said("5 of its attacks are not made")).is_equal(1 if away else 0)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(away)
	assert_int(int(_unit("Mine").unit_properties.get("shot_round", -1))).is_equal(_t.main.opr_army_manager.current_round)
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_finished") \
		.map(func(f: Dictionary) -> int: return f["p"])).override_failure_message("the host names the attack it has closed").is_equal([] if away else [_cut_number])


## The host's autosave is due between two weapons of a guest's attack. It waits for the player, for the rest of the attack and
## for the End, which is theirs or, when they stay away, the host's, and is written once.
func test_the_hosts_autosave_waits_for_a_guests_activation(away: bool, test_parameters := [[false], [true]]) -> void:
	await _table("gf", false, _two_weapons())
	var saves := AutosaveRecorder.attach(_t.main, func() -> bool: return _unit("Mine").is_activated)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	if away:
		_t.net.peer_to_slot = {2: 2}
	saves.tick()
	await _t.runner.simulate_frames(5)
	assert_array(saves.written).override_failure_message("written while the attacker is waited for").is_empty()
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, away))).contains(["morale"])
	if not away:
		await _t.runner.simulate_frames(5)
		assert_array(saves.written).override_failure_message("written before the attacker's End").is_empty()
		_unit("Mine").activate(1)
		_t.net.remote_activation_updated.emit(_unit("Mine"))
	await _t.runner.simulate_frames(5)
	assert_array(saves.written).is_equal([true])


## The activation is over and leaves a Morale Test to take: an autosave that is due while its dice are asked for waits for them.
## A Start that nobody takes back holds one autosave until the next is due, and not the ones after it.
func test_a_start_without_an_end_holds_an_autosave_only_until_the_next(by_round: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var told := _told()
	_forget()   # the session is the guest's: the host has only heard of it
	_as_host(told)
	var saves := AutosaveRecorder.attach(_t.main)
	saves.tick()
	await _t.runner.simulate_frames(5)
	assert_array(saves.written).override_failure_message("written at once").is_empty()
	if by_round:
		_t.main.opr_army_manager.round_advanced.emit(2)
	else:
		saves.tick()
	await _t.runner.simulate_frames(5)
	assert_int(saves.written.size()).override_failure_message("the next one is due: written once").is_equal(1)


## The computer has the seat of a lost guest and has marked their unit already: with its attack settled the Start is gone too.
func test_a_settled_start_goes_also_when_its_unit_is_spent() -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	_t.net.peer_to_slot = {2: 2}
	_unit("Mine").activate(1)
	await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true))
	assert_dict(CoreActivation.told_start(1)).is_empty()
	assert_bool(CoreActivation.work_is_open()).is_false()


func test_an_autosave_waits_for_a_morale_test_that_is_owed() -> void:
	await _cut_before_the_test()
	var saves := AutosaveRecorder.attach(_t.main)
	CoreActivation.on_start_told(_t.main, {"over": CoreActivation.told_start(1)["nr"], "table": _t.net.table_number.wire()}, 1)
	var early: Array = []
	var asked := await _answered(func() -> void:
		var ended: Array = []
		(func() -> void:
			await CoreActivation.run_wound_morale(_t.main, _unit("Foe"), 10, 10)
			ended.append(true)).call()
		saves.tick()
		early.append(saves.written.size())
		await _until(func() -> bool: return not ended.is_empty()))
	assert_array(asked).override_failure_message("fixture: no test\n" + _log()).is_equal(["morale"])
	assert_array(early).override_failure_message("written under the open test").is_equal([0])
	await _t.runner.simulate_frames(5)
	assert_int(saves.written.size()).is_equal(1)


## The attacker's time is over and the first weapon's blocks take long. They come back meanwhile: the attack ends as for one who
## stays away, the second weapon is not thrown, and the word that it is closed lets them go on.
func test_a_late_return_does_not_open_the_next_weapon() -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	var there: Dictionary = _t.net.peer_to_slot.duplicate()
	_t.net.peer_to_slot = {2: 2}
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true), "", there)
	assert_array(asked).override_failure_message(_log()).is_equal(["defense", "morale"])
	assert_int(_said("5 of its attacks are not made")).is_equal(1)
	assert_bool(_unit("Mine").is_activated).override_failure_message("nobody ends it:\n" + _log()).is_true()
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_finished").size()).is_equal(1)


## Both links break in the same second, at the first weapon's blocks. The guest's time is over while the host still reconnects and
## throws the blocks: nobody throws the second weapon for them. The mark and the turn wait for the host's own link, and go once.
func test_the_host_is_cut_off_too(second: bool, test_parameters := [[true], [false]]) -> void:
	await _table("gf", false, _two_weapons() if second else _row("a", "Mine", 5))
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	_t.net.peer_to_slot = {2: 2}
	_t.net.active = false
	_t.main._is_reconnecting = true
	_t.net.wire.clear()
	CoreActivation.settle_cut(_t.main, 1, true)
	await _until(func() -> bool: return _said("Morale") > 0)
	await get_tree().create_timer(1.0).timeout
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("fixture: no blocks:\n" + _log()).is_less(10)
	assert_int(_said("5 of its attacks are not made")).override_failure_message(_log()).is_equal(1 if second else 0)
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")).is_empty()
	assert_bool(_unit("Mine").is_activated).override_failure_message("marked where nobody hears it").is_false()
	assert_bool(CoreActivation.result_pending(_t.main)).override_failure_message("Next Round is free while the turn has not moved on").is_true()
	_t.net.active = true
	_t.main._is_reconnecting = false
	await _until(func() -> bool: return _unit("Mine").is_activated)
	assert_array(_marks()).override_failure_message(_log()).is_equal([[_unit("Mine").unit_id, true]])
	assert_int(_frames("sync_turn_state").size()).override_failure_message("how often the turn went on").is_equal(1)
	assert_int(_t.main._hotseat_side_on_turn()).override_failure_message("who is on turn").is_equal(2)
	assert_dict(CoreActivation.told_start(1)).is_empty()
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()


## The attacker is back in time, and at the first weapon's blocks the host's own link breaks. The second weapon stays theirs: it
## is asked for when the host is back.
func test_the_host_is_cut_off_while_the_attacker_is_there() -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	_t.net.active = false
	_t.main._is_reconnecting = true
	_t.net.wire.clear()
	var asked := await _answered(func() -> void:
		CoreActivation.settle_cut(_t.main, 1, false)
		await _until(func() -> bool: return _unit("Foe").get_alive_count() < 10)
		await get_tree().create_timer(1.0).timeout
		assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")) \
			.override_failure_message("asked where nobody hears it").is_empty()
		_t.net.active = true
		_t.main._is_reconnecting = false
		await _until(func() -> bool: return not CoreActivation.settling.has(1)))
	assert_str(asked[0] if not asked.is_empty() else "").override_failure_message("%s\n%s" % [asked, _log()]).is_equal("attack")
	assert_int(_said("attacks are not made")).override_failure_message(_log()).is_equal(0)
	assert_bool(_unit("Mine").is_activated).override_failure_message("its player has the End").is_false()


## The host leaves the room while the attacker is waited for, or is asked and has not answered (`asked`), or their own link does
## not come back (`given_up`): the question ends with the room, the second weapon is not thrown, and the End and the turn are made
## at this table alone.
func test_the_room_ends_while_the_attacker_is_waited_for(asked: bool, given_up: bool, test_parameters := [[false, false], [true, false], [false, true]]) -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	_t.net.active = false
	_t.main._is_reconnecting = true
	_t.net.wire.clear()
	CoreActivation.settle_cut(_t.main, 1, false)
	await _until(func() -> bool: return _unit("Foe").get_alive_count() < 10)
	_t.net.active = asked
	_t.main._is_reconnecting = not asked
	await get_tree().create_timer(1.0).timeout
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll").size()) \
		.override_failure_message("fixture: what is out:\n" + _log()).is_equal(1 if asked else 0)
	assert_bool(CoreActivation.settling.has(1)).override_failure_message("fixture: nobody is waited for:\n" + _log()).is_true()
	if given_up:
		_t.main._on_relay_reconnect_failed("the room is gone")
	else:
		_t.main._on_disconnect_pressed()
	await _until(func() -> bool: return CoreActivation.settling.is_empty())
	assert_bool(CoreActivation.settling.is_empty()).override_failure_message("the table waits on:\n" + _log()).is_true()
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_int(_said("5 of its attacks are not made")).override_failure_message(_log()).is_equal(1)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()
	assert_int(_t.main._hotseat_side_on_turn()).override_failure_message("who is on turn:\n" + _log()).is_equal(2)
	assert_int(_said("P2 to activate")).override_failure_message("how often the turn went on:\n" + _log()).is_equal(1)


## Two players against the computer, and the host's table ends the activation of the one who was lost: the computer has its turn then, once.
## The room lives on without them ("away"), or it ends meanwhile. With `last` no player has a unit left: the round still waits for the computer.
func test_the_computer_answers_the_activation_the_host_has_ended(how: String, last: bool, test_parameters := [["away", false], ["disconnect", false],
		["given up", false], ["disconnect", true]]) -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	_unit("Foe").unit_properties["player_id"] = 3   # the computer's from here on
	SoloHarness.start(_t.main, [3], 2)
	_unit("Other").is_activated = last
	var played: Array = []
	_t.main.solo_activation_done = func(_done: Variant) -> void: played.append(_t.main.opr_army_manager.current_round)
	var round_no: int = _t.main.opr_army_manager.current_round
	_t.net.active = how == "away"
	_t.main._is_reconnecting = how != "away"
	CoreActivation.settle_cut(_t.main, 1, how == "away")
	if how != "away":
		await _until(func() -> bool: return _unit("Foe").get_alive_count() < 10)
		await get_tree().create_timer(1.0).timeout
		assert_bool(CoreActivation.settling.has(1)).override_failure_message("fixture: nobody is waited for:\n" + _log()).is_true()
		assert_array(played).override_failure_message("fixture: the computer has played").is_empty()
	SoloHarness.instant(_t.main)
	if how == "disconnect":
		_t.main._on_disconnect_pressed()
	elif how == "given up":
		_t.main._on_relay_reconnect_failed("the room is gone")
	await _until(func() -> bool: return not played.is_empty())
	await get_tree().create_timer(2.0).timeout
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message(_log()).is_equal(round_no + (1 if last else 0))
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(not last)   # a new round refreshes it
	assert_int(played.count(round_no)).override_failure_message("the computer's turns in this round:\n" + _log()).is_equal(1)


## The attacker stays away, and their activation was the last of the round. The host is asked for Second Wind meanwhile, and
## their own link may break under that card (`breaks`): the turn is handed over once.
func test_the_turn_is_handed_over_once_under_an_open_card(breaks: bool, test_parameters := [[false], [true]]) -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	_unit("Other").is_activated = true
	_unit("Foe").is_activated = true
	_unit("Foe").unit_properties["special_rules"] = ["Inquisitorial Agent"]
	_unit("Foe").unit_properties["faction_folder"] = "human_inquisition"
	_t.net.my_slot = 2
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6, 6])).is_true()   # the Foe's own Defense dice
	CoreActivation.settle_cut(_t.main, 1, true)
	await _until(func() -> bool: return _t.main.get_node_or_null(SecondWindPrompt.CARD_NAME) != null)
	assert_int(_said("P2 to activate")).override_failure_message("fixture: the round has not ended:\n" + _log()).is_equal(0)
	_t.net.active = not breaks
	_t.main._is_reconnecting = breaks
	assert_bool(_t.press_button("Activate Foe again")).override_failure_message("fixture: nobody is asked:\n" + _log()).is_true()
	await _t.runner.simulate_frames(20)
	assert_bool(_unit("Foe").is_activated).override_failure_message(_log()).is_false()
	assert_int(_t.main._hotseat_side_on_turn()).is_equal(2)
	assert_int(_said("P2 to activate")).override_failure_message("how often the turn went on:\n" + _log()).is_equal(1)
	assert_dict(CoreActivation.told_start(1)).is_empty()


## The attacker was back, is asked for the second weapon and is lost again for good: it is not thrown, and the activation ends.
func test_an_attacker_who_is_lost_again_ends() -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false), "attack")
	assert_array(asked).override_failure_message(_log()).is_equal(["defense", "attack", "morale"])
	assert_int(_said("5 of its attacks are not made")).is_equal(1)
	assert_bool(_unit("Mine").is_activated).override_failure_message("nobody ends it:\n" + _log()).is_true()
	assert_dict(CoreActivation.told_start(1)).is_empty()
	assert_bool(CoreActivation.AttackRecord.attacked(_t.main, 1)).is_false()


## Firefight: the shot has shaken the Foe, and its attacker may try to push. They are asked at the host's table; lost once more
## with the question or the die open and back in time, they are asked again. `gone_at`: the question, or the die of the push.
func test_a_push_is_asked_again_in_time(gone_at: String, test_parameters := [["choice"], ["push"]]) -> void:
	await _table("gff")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false), gone_at, {}, true)
	assert_array(asked).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(["defense", "morale", "choice", "choice", "push"] \
		if gone_at == "choice" else ["defense", "morale", "choice", "push", "push"])
	assert_int(_said("Push: Mine rolls 1")).override_failure_message(_log()).is_equal(1)
	var closed: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_cancelled")
	assert_int(closed.filter(func(f: Dictionary) -> bool: return int(f["to"]) == 1).size()) \
		.override_failure_message("the old card stays open: once into the lost link, once after the return\n%s" % [closed]).is_equal(2)
	assert_int(_said("answered automatically")).override_failure_message("nobody answered it:\n" + _log()).is_equal(0)


## Their time is over, and they are back while the blocks are thrown: the push is not offered any more.
func test_a_late_return_offers_no_push() -> void:
	await _table("gff")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	var there: Dictionary = _t.net.peer_to_slot.duplicate()
	_t.net.peer_to_slot = {2: 2}
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true), "", there)
	assert_array(asked).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(["defense", "morale"])
	assert_int(_said("Push: Mine rolls")).override_failure_message(_log()).is_equal(0)
	assert_bool(_unit("Mine").is_activated).override_failure_message("nobody ends it:\n" + _log()).is_true()


## The attacker has spotted another enemy than the nearest, the die was a 6, and the link breaks before the blocks: the host's
## table puts the marker on the same unit.
func test_the_host_marks_whom_the_attacker_spotted() -> void:
	await _table()
	var far := _t.unit("gf", 2, "Far", 1, 1, 6.0, -12.0)
	_unit("Mine").unit_properties.merge({"special_rules": ["Precision Spotter"], "faction_folder": "dao_union"}, true)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	assert_bool(CoreActivation.record_spot(_t.main, _unit("Mine"), far)).override_failure_message("fixture: Far cannot be spotted").is_true()
	await _shoot("defense", false, [6, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])   # one of the five spots, then the shots
	assert_int(int(far.unit_properties.get("spot_markers", 0))).override_failure_message("fixture: marked before the cut").is_equal(0)
	var told := _told()
	var record: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record").duplicate(true)
	CoreActivation.reset_all(_t.main)
	_as_host(told)
	for f: Dictionary in record:
		CoreActivation.AttackRecord.keep(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
	await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false))
	assert_int(int(far.unit_properties.get("spot_markers", 0))).override_failure_message(_log()).is_equal(1)
	assert_int(int(_unit("Foe").unit_properties.get("spot_markers", 0))).is_equal(0)


## The two players have the movement limit switched differently. What the attacker's table let them do stands at the host, the
## walk past the limit too: the hits get their blocks.
func test_the_attackers_movement_limit_counts_at_the_host(theirs: bool, walk: float, test_parameters := [[false, -7.0], [true, -6.0]]) -> void:
	GraphicsSettings.enforce_movement_limit = theirs
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(walk, CoreActivation.CAP_RUSH)
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)   # the selector would hold the drag of an Advance to 6" itself
	assert_float(_z("Mine")).override_failure_message("fixture: it walked another way:\n" + _log()).is_equal(12.0 + walk)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	GraphicsSettings.enforce_movement_limit = not theirs
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false))
	assert_array(asked).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(["defense", "morale"])
	assert_int(_unit("Foe").get_alive_count()).override_failure_message(_log()).is_between(1, 3)


## A melee is cut before the strike back (`cut` = "strike"), between its dice and the attacker's blocks ("blocks"), or before the
## Morale Test of the loser ("morale"). Each time the host's table throws what is still open and nothing twice, and for an
## attacker who stays away it ends the activation too.
func test_a_cut_melee_goes_on_at_the_host(cut: String, away: bool, test_parameters := [["strike", false], ["strike", true],
		["blocks", false], ["blocks", true], ["morale", false], ["morale", true]]) -> void:
	await _table()
	_put("Foe", 0.0, 7.0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-3.9, CoreActivation.CAP_CHARGE)
	await _shoot("morale" if cut == "morale" else "attack", true)
	if cut == "blocks":
		SoloHarness.instant(_t.main, false)   # the attacker's own dice roll on
		var p: Dictionary = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")[_asked]["p"]
		_t.answer_owner(int(p["req"]), range(int(p["count"])).map(func(_i: int) -> int: return 6))
		await _until(func() -> bool: return _t.main.dice_roller_control._rolling)
		assert_bool(_t.main.dice_roller_control._rolling).override_failure_message("fixture: no blocks:\n" + _log()).is_true()
		SoloHarness.instant(_t.main)
	var left := _unit("Foe").get_alive_count()
	assert_int(left).override_failure_message("fixture: " + _log()).is_between(1, 5)
	assert_int(_unit("Mine").get_alive_count()).is_equal(5)
	await _cut_in_the_attack(_told())
	_t.net.my_slot = 3   # the host plays neither army here: both players are asked for their own dice
	if away:
		_t.net.peer_to_slot = {2: 2}
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, away))
	var open: Array = {"strike": ["attack", "morale"], "blocks": ["defense", "morale"], "morale": ["morale"]}[cut]
	if away:
		open.erase("defense")   # thrown at the host's table for a player who is not there
	else:
		open.append("choice")   # the step after the melee is still the attacker's
	assert_array(asked).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(open)
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("the blows landed twice:\n" + _log()).is_less_equal(left)
	assert_int(_unit("Mine").get_alive_count()).override_failure_message(_log()).is_between(1, 4 if cut == "blocks" else 5)
	assert_int(_said("its attack goes on")).is_equal(1)
	assert_bool(_unit("Mine").is_fatigued).override_failure_message(_log()).is_true()
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(away)


## All of the attacker's blows are saved, and the defender's strike back kills two of its models before the link breaks. What
## landed on the attacker itself is an attack too: the host finishes it, keeps the fallen, and ends the activation with one line.
func test_a_cut_melee_counts_the_attackers_own_strike_back_losses() -> void:
	await _table()
	_put("Foe", 0.0, 7.0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-3.9, CoreActivation.CAP_CHARGE)
	await _shoot("attack", true, [0, 0, 0, 0, 0, 0, 0, 1], 6)
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("fixture: a blow landed:\n" + _log()).is_equal(10)
	await _cut_in_the_attack(_told())
	_t.net.my_slot = 3
	var strike_back := func(p: Dictionary, _from: int) -> Array:
		var faces: Array = range(int(p["count"])).map(func(_i: int) -> int: return 1)
		if str(p["kind"]) == "attack" and str(p["who"]) == "Foe":
			faces[0] = 6
			faces[1] = 6
		return faces
	var asked := await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, true), "", {}, false, strike_back)
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("the blows landed again:\n" + _log()).is_equal(10)
	assert_int(_unit("Mine").get_alive_count()).override_failure_message("fixture: the strike back killed nobody:\n" + _log()).is_between(1, 4)
	assert_array(asked).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(["attack", "defense", "morale"])
	assert_int(_said("its attack goes on")).override_failure_message(_log()).is_equal(1)
	assert_int(_said(AGAIN)).is_equal(0)
	assert_bool(_unit("Mine").is_fatigued).override_failure_message(_log()).is_true()
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()


## Every shot has missed, and neither that word nor the last one of the attack has reached the host: it is made all the same.
func test_an_attack_that_only_missed_is_made(away: bool, test_parameters := [[false], [true]]) -> void:
	var row := _row("a", "Mine", 5)
	row["loadout"][0]["attacks"] = 1
	await _table("gf", false, row)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("", false, [1, 1, 1, 1, 1])
	_t.net.wire.assign(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) != "attack_record" or not f["p"].has("over")))
	_unit("Mine").unit_properties.erase("shot_round")
	_unit("Mine").is_activated = false   # the End came after that word: it is lost too
	await _cut_in_the_attack(_told())
	if away:
		_t.net.peer_to_slot = {2: 2}
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, away))).override_failure_message(_log()).is_empty()
	assert_int(_unit("Foe").get_alive_count()).override_failure_message(_log()).is_equal(10)
	assert_int(int(_unit("Mine").unit_properties.get("shot_round", -1))).is_equal(_t.main.opr_army_manager.current_round)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(away)


## The wounds have reached the host and the record of them has not: the host's table does not take them a second time.
func test_wounds_without_their_record_count_once() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("morale")
	var left := _unit("Foe").get_alive_count()
	assert_int(left).override_failure_message("fixture: " + _log()).is_between(1, 5)
	_t.net.wire.assign(_t.net.wire.filter(func(f: Dictionary) -> bool:
		return str(f["t"]) != "attack_record" or (f["p"].get("hit", {}) as Dictionary).is_empty()))
	await _cut_in_the_attack(_told())
	assert_array(await _answered(func() -> void: await CoreActivation.settle_cut(_t.main, 1, false))).override_failure_message(_log()).is_equal(["morale"])
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("they fell twice:\n" + _log()).is_equal(left)


## The charger has jumped down a ledge and landed, and no blow is thrown yet: the host has the jump on record, and that makes
## no attack. The unit goes back to its start.
func test_a_jump_on_the_way_into_combat_is_no_attack() -> void:
	var start := await _down_a_ledge()
	await _shoot("attack", true, [0, 0, 0, 0, 0, 0])
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll") \
		.map(func(f: Dictionary) -> String: return f["p"]["kind"])) \
		.override_failure_message("fixture: the Foe does not strike first:\n" + _log()).is_equal(["choice", "attack"])
	var told := _told()
	var record: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record").duplicate(true)
	assert_int(record.back()["p"]["tape"].filter(func(e: Dictionary) -> bool: return e["t"] == "faces").size()) \
		.override_failure_message("fixture: the jump is not on record:\n" + _log()).is_equal(1)
	CoreActivation.reset_all(_t.main)
	_as_host(told)
	for f: Dictionary in record:
		CoreActivation.AttackRecord.keep(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
	assert_int(CoreActivation.AttackRecord.open_attack(_t.main, 1)).override_failure_message("the jump counts as an attack").is_equal(0)
	await CoreActivation.settle_cut(_t.main, 1, true)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_false()
	assert_vector(_unit("Mine").models[0].node.global_position).is_equal_approx(start, Vector3.ONE * 0.001)


## The attacker chose whom to spot, and it is not the nearest enemy; the movement limit is switched off at their table. Both go
## to the core beside the dice, and the host's record holds them.
func test_the_record_keeps_what_the_core_got_beside_the_dice() -> void:
	await _table()
	var far := _t.unit("gf", 2, "Far", 1, 1, 6.0, -12.0)
	_unit("Mine").unit_properties.merge({"special_rules": ["Precision Spotter"], "faction_folder": "dao_union"}, true)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	assert_bool(CoreActivation.record_spot(_t.main, _unit("Mine"), far)).override_failure_message("fixture: Far cannot be spotted").is_true()
	GraphicsSettings.enforce_movement_limit = false
	await _shoot("defense")
	var given: Dictionary = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record").back()["p"]["given"]
	assert_array(given["spot"].values()).override_failure_message(str(given)).is_equal([far.unit_id])
	assert_bool(given["enforce"]).is_false()


## The control: an attack that ends as it should leaves no record.
func test_an_attack_that_ends_leaves_no_record() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot()
	_t.net.is_host = true
	for f: Dictionary in _t.net.wire:
		if str(f["t"]) == "attack_record":
			CoreActivation.AttackRecord.keep(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
			if not f["p"].has("over"):
				assert_dict(CoreActivation.AttackRecord._kept).is_not_empty()
	assert_dict(CoreActivation.AttackRecord._kept).is_empty()


## What another table sends is checked: a record without its parts, or with strange ones, is not kept.
func test_a_strange_record_is_not_kept() -> void:
	await _table()
	_t.net.is_host = true
	var whole := {"attack": 4, "unit": "x", "charge": false, "board": PackedByteArray(), "models": [], "table": _t.net.table_number.wire()}
	for part: Dictionary in [{"unit": 7}, {"charge": null}, {"board": "text"}, {"models": {}}, {"table": []}, {"attack": "4"}]:
		CoreActivation.AttackRecord.keep(_t.main, whole.merged(part, true), 1)
		assert_dict(CoreActivation.AttackRecord._kept).override_failure_message(str(part)).is_empty()
	CoreActivation.AttackRecord.keep(_t.main, whole.duplicate(), 1)
	var later := {"attack": 4, "tape": [], "hit": {}, "rest": {}, "owing": [], "probes": [], "given": {"enforce": true, "spot": {}},
		"printed": 0, "fallen": 0, "attacked": true, "table": whole["table"]}
	for part: Dictionary in [{"tape": 3}, {"given": {"enforce": true}}, {"given": {"spot": {}}}, {"given": {"enforce": 1, "spot": {}}}, {"given": {"enforce": true, "spot": []}}]:
		CoreActivation.AttackRecord.keep(_t.main, later.merged(part, true), 1)
		assert_dict(CoreActivation.AttackRecord._kept[1]).override_failure_message(str(part)).is_equal(whole)
	CoreActivation.AttackRecord.keep(_t.main, later, 1)
	assert_dict(CoreActivation.AttackRecord._kept[1]).override_failure_message("fixture: the whole step was not taken").contains_keys(["given"])


## Words of the attack before come late, its begin, a step and its end: the record of the one that runs now stays as it is.
func test_a_late_word_of_the_attack_before_leaves_the_record() -> void:
	await _host_with_a_record()
	var kept: Dictionary = (CoreActivation.AttackRecord._kept[1] as Dictionary).duplicate()
	for late: Dictionary in [kept.merged({"unit": "x"}, true), kept.merged({"fallen": 99, "unit": null}, true), {"over": true, "table": kept["table"]}]:
		CoreActivation.AttackRecord.keep(_t.main, late.merged({"attack": int(kept["attack"]) - 1}, true), 1)
		assert_dict(CoreActivation.AttackRecord._kept.get(1, {})).override_failure_message("%s" % [late.keys()]).is_equal(kept)
	CoreActivation.AttackRecord.keep(_t.main, {"over": true, "attack": kept["attack"], "table": kept["table"]}, 1)
	assert_dict(CoreActivation.AttackRecord._kept).is_empty()


## An attack that comes back late closes its own record and never that of the attack that is running now.
func test_an_older_attack_does_not_close_a_newer_record() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot("defense")
	var over := func() -> int: return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record" and f["p"].has("over")).size()
	CoreActivation.AttackRecord.end(_t.main, CoreActivation.AttackRecord.next() - 2)
	assert_int(over.call()).override_failure_message("the older attack has closed the running one").is_equal(0)
	CoreActivation.AttackRecord.end(_t.main, CoreActivation.AttackRecord.next() - 1)
	assert_int(over.call()).is_equal(1)


## The host sends its table to a guest in the middle of the guest's own attack. What that table says of the attack is old when it stands:
## a first die has come since, or the attack has ended. The host answers the report that the table stands, and the guest waits for the
## attack exactly as long as it is open.
func test_a_guest_hears_how_its_attack_stands(since: String, waits: Array, test_parameters := [["a die", [true, false]],
		["its end", [false]], ["nothing", [false]]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	if since != "nothing":
		await _shoot("defense" if since == "a die" else "")
	var told := _told()
	var record: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record").duplicate(true)
	assert_bool(record.any(func(f: Dictionary) -> bool: return f["p"].has("over"))).override_failure_message("fixture").is_equal(since == "its end")
	await _rejoin(_state().merged({"open_attack": record[0]["p"]["attack"] if since == "its end" else 0}, true))
	assert_bool(CoreActivation.attack_pending(_t.main)).override_failure_message("fixture: what the table said").is_equal(since == "its end")
	_as_host(told)
	for f: Dictionary in record:
		CoreActivation.AttackRecord.keep(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
	_t.net.peer_to_slot = {1: 1, 2: 2}
	ArmyImportFlow.send_state(_t.main, 1)
	var attempt := _attempt()
	_t.net.wire.clear()
	await _answered(func() -> void:
		ArmyImportFlow.table_stands(_t.main, 1, attempt)
		await _until(func() -> bool: return CoreActivation.AttackRecord._kept.is_empty() and CoreActivation.settling.is_empty()))
	_t.net.is_host = false
	var words: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) in ["attack_open", "attack_finished"])
	assert_array(words.map(func(f: Dictionary) -> bool:
		_t.net.command_received.emit(f["t"], f["p"], 1)
		return CoreActivation.attack_pending(_t.main))).override_failure_message("%s\n%s" % [words, _log()]).is_equal(waits)


## The guest's shot is thrown and this table is the host's: it knows the start and the record.
func _host_with_a_record() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot("defense")
	var told := _told()
	var record: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record").duplicate(true)
	await _rejoin()
	_as_host(told)
	for f: Dictionary in record:
		CoreActivation.AttackRecord.keep(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
	assert_bool(CoreActivation.AttackRecord.attacked(_t.main, 1)).override_failure_message("fixture: the host has no record").is_true()


## Who was away while this table went on with their attack reads it once, when their table stands again. RED: never, for the line of that
## moment went out while nobody was there. It is not for another person on that seat, nor for another table. A new room is no other table.
func test_a_player_who_was_away_reads_who_rolled(way: String, said: int, test_parameters := [["away", 1], ["lost again before it stood", 1],
		["on another seat", 1], ["still builds", 1], ["there", 0], ["its end", 0], ["only walked", 0], ["somebody else", 0], ["another table", 0], ["in a new room", 1]]) -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	if way == "only walked":
		await _walk(-5.0)
	else:
		await _shoot("" if way == "its end" else "defense")
	var told := _told()
	var record: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_record").duplicate(true)
	await _rejoin()
	_as_host(told)
	for f: Dictionary in record:
		CoreActivation.AttackRecord.keep(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
	_t.net.token_to_slot = {"one": 1, "two": 2}
	_t.net.peer_to_slot = {1: 1, 2: 2} if way in ["there", "still builds"] else {2: 2}
	await _answered(func() -> void:
		if way == "still builds":   # the link stands again, and the minute for the table runs out
			ArmyImportFlow.send_state(_t.main, 1)
			await ArmyImportFlow.time_passes(get_tree(), 70.0)
		else:
			await CoreActivation.settle_cut(_t.main, 1, way != "there"))
	assert_int(_said("its attack goes on from where the connection was lost")).override_failure_message("fixture:\n" + _log()).is_equal(
		0 if way in ["its end", "only walked"] else 1)
	if way == "another table":
		CoreActivation.reset_all(_t.main)
	elif way == "somebody else":
		_t.net.token_to_slot = {"three": 1, "two": 2}
	elif way == "on another seat":
		_t.net.token_to_slot = {"one": 3, "two": 2}
	elif way == "in a new room":   # the same battle goes on there, and the same player joins with the new code
		var room: Array = _t.net.table_number.wire()
		await _leave_room("disconnect")
		_t.net.active = true
		_t.net.is_host = true
		_t.net.table_number.open_room()
		assert_array(_t.net.table_number.wire()).override_failure_message("fixture: the old room").is_not_equal(room)
		_t.net.token_to_slot = {"one": 1, "two": 2}
	var seat := 3 if way == "on another seat" else 1
	if way == "lost again before it stood":
		_t.net.peer_to_slot = {1: 1, 2: 2}
		ArmyImportFlow.send_state(_t.main, 1)
		_t.net.peer_to_slot = {2: 2}
		assert_int(_said("went on with its attack")).override_failure_message("said while nobody was there").is_equal(0)
	for back: String in ["", "and once more"]:
		_t.net.peer_to_slot = {1: seat, 2: 2}
		ArmyImportFlow.send_state(_t.main, 1)
		ArmyImportFlow.table_stands(_t.main, 1, _attempt())
		await _t.runner.simulate_frames(3)
		assert_int(_said("went on with its attack")).override_failure_message("%s\n%s" % [back, _log()]).is_equal(said)
		assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_log_event" \
			and str(f.p.a[1]).contains("went on with its attack")).size()).override_failure_message("not sent to the player").is_equal(said)


## The End was faster than the last word of the attack: the host does not say that an attack is open, and a guest who waits is let go, once.
func test_a_guest_without_an_open_start_is_let_go() -> void:
	await _host_with_a_record()
	_t.net.wire.clear()
	CoreActivation.on_start_told(_t.main, {"over": CoreActivation.told_start(1)["nr"], "table": _t.net.table_number.wire()}, 1)
	assert_bool(CoreActivation.AttackRecord.attacked(_t.main, 1)).is_false()
	await CoreActivation.settle_cut(_t.main, 1, false)
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "attack_finished").size()) \
		.override_failure_message("the guest waits for good").is_equal(1)
	assert_dict(CoreActivation.AttackRecord._kept).is_empty()


## The host leaves in the middle of a guest's attack and hosts again: the next guest on that seat hears nothing of it.
func test_the_next_room_knows_no_attack_of_the_last_one() -> void:
	await _host_with_a_record()
	_t.net.table_number.raise()
	assert_bool(CoreActivation.AttackRecord.attacked(_t.main, 1)).override_failure_message("the record of another table counts").is_false()
	_t.main._exit_tree()
	assert_dict(CoreActivation.AttackRecord._kept).is_empty()
	assert_dict(CoreActivation.told_start(1)).is_empty()


## The host saves while a guest's activation is open: the file holds its start, as for an own one. After the End it is ordinary.
func test_a_save_holds_the_start_of_a_guests_activation() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	_t.main.save_manager.note_activation_end()   # this table is the host's from here on: it has no activation of its own
	_as_host(_told())
	_put("Mine", 0.0, 7.0)
	CoreActivation.on_start_told(_t.main, CoreActivation.told_start(1).merged({"told": 2}, true), 1)   # the walk is a later step of it
	assert_float(_saved_z("Mine")).is_equal_approx(12.0, 0.05)
	_unit("Mine").activate(1)
	CoreActivation.forget_end(_t.main, _unit("Mine"))
	assert_float(_saved_z("Mine")).is_equal_approx(7.0, 0.05)


## The host saves while this table waits for what is left of a cut attack: the file holds the activation from its start, the
## attack has not begun in it and nobody has fallen. After the End it is ordinary.
func test_a_save_while_a_cut_attack_is_finished() -> void:
	await _table("gf", false, _two_weapons())
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var saves: Node = _t.main.save_manager
	var noted: Array = [saves.activation_start, saves.activation_unit]   # an own start is noted here as the host notes a guest's
	await _walk(-5.0)
	await _shoot("defense")
	await _cut_in_the_attack(_told())
	saves.activation_start = noted[0]
	saves.activation_unit = noted[1]
	_t.net.active = false
	_t.main._is_reconnecting = true
	await _answered(func() -> void:   # the other player answers what is still asked once the link is back
		CoreActivation.settle_cut(_t.main, 1, false)
		await _until(func() -> bool: return _unit("Foe").get_alive_count() < 10)
		assert_bool(CoreActivation.settling.has(1)).override_failure_message("fixture: nobody is waited for:\n" + _log()).is_true()
		assert_float(_saved_z("Mine")).is_equal_approx(12.0, 0.05)
		assert_int(_saved_alive("Foe")).is_equal(10)
		_t.net.active = true
		_t.main._is_reconnecting = false
		CoreActivation.settle_cut(_t.main, 1, true)
		await _until(func() -> bool: return CoreActivation.settling.is_empty()))
	assert_dict(CoreActivation.settling).override_failure_message("it is not over:\n" + _log()).is_empty()
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()
	assert_float(_saved_z("Mine")).override_failure_message(_log()).is_equal_approx(7.0, 0.05)
	assert_int(_saved_alive("Foe")).is_equal(_unit("Foe").get_alive_count())


## The file from the middle of a guest's walk, opened twice: both times the unit stands at its start and has its activation.
func test_a_file_from_a_guests_walk_opens_at_its_start() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	_t.main.save_manager.note_activation_end()   # this table is the host's from here on: it has no activation of its own
	_as_host(_told())
	_put("Mine", 0.0, 7.0)
	var path := "user://a_guests_walk.nml"
	assert_int(_t.main.save_manager.save_game(path)).is_equal(OK)
	for time: String in ["first", "second"]:
		_put("Mine", 0.0, 3.0)
		assert_int(await _t.main.save_manager.load_game(path)).is_equal(OK)
		await _t.runner.simulate_frames(5)
		assert_float(_z("Mine")).override_failure_message("opened the %s time:\n%s" % [time, _log()]).is_equal_approx(12.0, 0.05)
		assert_bool(_unit("Mine").is_activated).is_false()
	DirAccess.remove_absolute(path)


## The guest's unit rolls extra inches when its activation starts. The host hears all of the start in the order in which it was sent and saves.
## Whoever opens that file starts the unit again: the inches of the round stand in it, nobody rolls a second time.
func test_the_hosts_file_knows_the_inches_a_guest_has_rolled(joined: bool, test_parameters := [[false], [true]]) -> void:
	await _table("aof", joined)
	if joined:
		_t.need_epoch(249)   # from here on each bearer of a joined unit rolls for himself
	var mine := _unit("Mine")
	mine.unit_properties.merge({"faction_folder": "goblins", "special_rules": ["Bounding"]}, true)
	for m: ModelInstance in mine.models:
		m.properties["special_rules"] = ["Bounding"]
	assert_bool(await _t.start(mine)).is_true()
	var rolled: Variant = CoreActivation.start_inches(mine)
	assert_int(_said("Bounding: ")).override_failure_message("fixture: nothing rolled:\n" + _log()).is_equal(1)
	assert_bool(rolled is Dictionary).override_failure_message("fixture: %s" % [rolled]).is_equal(joined)
	var sent: Array = bytes_to_var(var_to_bytes(_t.net.wire))
	_t.main.save_manager.note_activation_end()   # this table is the host's from here on: it has no activation of its own
	mine.unit_properties.erase("bounding_roll")
	_t.net.is_host = true
	for f: Dictionary in sent:
		if str(f["t"]) == "activation_start":
			CoreActivation.on_start_told(_t.main, f["p"], 1)
		elif f["p"] is Dictionary and f["p"].get("m") == "sync_unit_property":
			_t.net.callv("sync_unit_property", f["p"]["a"])
	assert_dict(CoreActivation.told_start(1)).override_failure_message("fixture: the host knows of no start").is_not_empty()
	var path := "user://a_guests_roll.nml"
	assert_int(_t.main.save_manager.save_game(path)).is_equal(OK)
	assert_int(await _t.main.save_manager.load_game(path)).is_equal(OK)
	DirAccess.remove_absolute(path)
	await _t.runner.simulate_frames(5)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	assert_int(_said("Bounding: ")).override_failure_message("rolled again:\n" + _log()).is_equal(1)
	assert_that(CoreActivation.start_inches(_unit("Mine"))).is_equal(rolled)


## Where the first model of `called` stands in a file that is saved now, in inches.
func _saved_z(called: String) -> float:
	return float(_saved_models(called)[0]["position"][2]) / INCH


func _saved_alive(called: String) -> int:
	return _saved_models(called).filter(func(m: Dictionary) -> bool: return not m.has("deleted")).size()


## The models of `called` as a file that is saved now holds them.
func _saved_models(called: String) -> Array:
	var path := "user://a_guests_start.nml"
	assert_int(_t.main.save_manager.save_game(path)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	DirAccess.remove_absolute(path)
	for u: Dictionary in saved["game_units"]:
		if u["unit_id"] == _unit(called).unit_id:
			return u["model_positions"]
	return []


## The shot is over and only the step after it is left: the unit stays where it shot from, and its End offers the step again.
func test_a_unit_that_has_shot_keeps_its_place_and_its_step() -> void:
	await _table()
	_unit("Mine").unit_properties.merge({"faction_folder": "custodian_brothers", "special_rules": ["Hit & Run Shooter"]}, true)
	for m: ModelInstance in _unit("Mine").models:
		m.properties["special_rules"] = ["Hit & Run Shooter"]
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot()
	assert_bool(CoreActivation.last_move_open(_unit("Mine"))).override_failure_message("no step after the shot:\n" + _log()).is_true()
	var left := _unit("Foe").get_alive_count()
	await _rejoin()
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(7.0)
	assert_int(_said(AGAIN)).is_equal(0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.end(_unit("Mine"))
	assert_bool(CoreActivation.last_move_open(_unit("Mine"))).override_failure_message("the step is lost:\n" + _log()).is_true()
	assert_int(_unit("Foe").get_alive_count()).is_equal(left)


## This time there is no more host. The player's two ways out both keep this table.
func _leave_room(door: String) -> void:
	if door == "stay":
		_t.net.command_received.emit("session_ended", {}, 1)
		await _t.runner.simulate_frames(3)
		var cards := _cards_titled("Host left")
		assert_int(cards.size()).is_equal(1)
		if cards.size() == 1:
			cards.front().resolve(false)
	else:
		_t.main.disconnect_button.pressed.emit()
	await _t.runner.simulate_frames(3)
	assert_bool(_t.net.is_multiplayer_active()).is_false()


## What is left here is a copy: nobody waits in it and nobody plays on. The game goes on in its save, opened as host.
func _play_on(shot: bool) -> void:
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message("played on in the copy").is_false()
	var path := "user://a_left_table.nml"
	assert_int(_t.main.save_manager.save_game(path)).is_equal(OK)
	assert_int(await ArmyImportFlow.load_save(_t.main, path)).is_equal(OK)
	DirAccess.remove_absolute(path)
	await _t.runner.simulate_frames(10)
	var unit := _unit("Mine")
	var round_no: int = _t.main.opr_army_manager.current_round
	assert_str(_t.main.hotseat_turn_refusal(1)).is_empty()
	assert_bool(await _t.start(unit)).override_failure_message(_log()).is_true()
	if shot:
		assert_bool(CoreActivation.attack_landed(unit, round_no)).is_true()
		assert_bool(CoreActivation.last_move_only(_t.main, unit)).is_true()
		assert_bool(_t.main.core_door_refused(unit)).is_true()
		assert_int(_unit("Foe").get_alive_count()).is_equal(10)
	if CoreActivation.session_open(unit.unit_id):
		await _t.end(unit)
	assert_bool(unit.is_activated).is_true()
	var foe := _unit("Foe")
	assert_bool(await _t.start(foe)).is_true()
	if CoreActivation.session_open(foe.unit_id):
		await _t.end(foe)
	assert_bool(foe.is_activated).is_true()
	# Leave a spent table for the button. Ending the last activation would advance automatically.
	_unit("Other").is_activated = true
	assert_int(_t.main.opr_army_manager.current_round).is_equal(round_no)
	if await _t.confirm_next_round():
		await _until(func() -> bool: return _t.main.opr_army_manager.current_round > round_no)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(round_no + 1)


func test_leaving_a_host_at_round_start(door: String, test_parameters := [["stay"], ["disconnect"]]) -> void:
	await _table()
	_t.net.turn_state_received.emit(0)
	_t.net.command_received.emit("ambush_placing", {"slot": 1}, 1)
	ArmyImportFlow.link_lost(_t.main)
	assert_str(_t.main.hotseat_turn_refusal(1)).is_equal("P1 is still placing from Ambush.")
	await _leave_room(door)
	await _play_on(false)


func test_leaving_a_host_with_the_first_die(door: String, test_parameters := [["stay"], ["disconnect"]]) -> void:
	await _host_with_a_record()
	_t.net.peer_to_slot[2] = 1
	var state := _state()
	assert_int(state.open_attack).is_greater(0)
	assert_bool(CoreActivation.attack_landed(_unit("Mine"), _t.main.opr_army_manager.current_round)).is_false()
	CoreActivation.note_cut(_t.main, true)   # from here on this table is the guest's: it never held the host's record
	await _rejoin(state)
	ArmyImportFlow.link_lost(_t.main)
	assert_bool(CoreActivation.attack_pending(_t.main)).is_true()
	await _leave_room(door)
	await _play_on(true)


func _cards_titled(title: String) -> Array:
	return _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and c.title == title)


func test_strike_back_when_the_room_closes(door: String, test_parameters := [["failed"], ["stay"], ["rejoin"], ["local"]]) -> void:
	await _table()
	var mine := _unit("Mine")
	var choice := "strike_back:%s:%s" % [_unit("Foe").unit_id, mine.unit_id]
	var request := {"unit": mine.unit_id, "kind": "choice", "req": 7, "rs": "charge",
		"ask": {"choice": {"id": choice, "options": ["strike", "hold"]}}}
	var owner := OwnerResendHarness.new(_t.main)
	if door == "local":
		owner.owner_choice(mine, choice, ["strike", "hold"], "Strike back?")
	else:
		_t.net.command_received.emit("request_roll", request, 1)
	assert_int(_cards_titled("Strike back?").size()).is_equal(1)
	ArmyImportFlow.link_lost(_t.main)
	await _t.runner.simulate_frames(3)
	assert_int(_cards_titled("Strike back?").size()).is_equal(1)
	match door:
		"stay":
			await _leave_room(door)
		"rejoin":
			await _rejoin()
			_t.net.command_received.emit("request_roll", request, 1)
		_:
			_t.main.internet_lobby.relay_reconnect_failed.emit("room gone")
	var live := door in ["rejoin", "local"]
	if not live:
		var until := Time.get_ticks_msec() + 1500
		while not _cards_titled("Strike back?").is_empty() and Time.get_ticks_msec() < until:
			await get_tree().process_frame
	var cards := _cards_titled("Strike back?")
	assert_int(cards.size()).is_equal(1 if live else 0)
	for card: PromptCard in cards:
		card.resolve(true)
	await _until(func() -> bool: return _cards_titled("Strike back?").is_empty())
	var replies := _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "roll_result")
	assert_int(replies.size()).is_equal(1 if door == "rejoin" else 0)
	if replies.size() == 1:
		assert_array(replies.front()["p"]["faces"]).is_equal(["strike"])
