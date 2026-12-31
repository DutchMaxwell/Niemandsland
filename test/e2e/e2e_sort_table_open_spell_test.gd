extends GdUnitTestSuite
## What a player has begun on a table ends when that table is sorted, cleared or comes anew: a spell that still asks for its boost is not cast and
## costs nothing, nor when the host turns the round, an attack goes no further behind an open question or an Auto move that still walks, and the
## wounds a unit had when it began are counted anew when it begins again.
## Real: main.tscn, the cast, its card, the menu's question and the press on it, the host's word as it arrives at a guest.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const Shot := preload("res://test/support/shot_facade.gd")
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


## The Gunner of the player at this table, who can shoot and cast, has begun. `level`: the table's automation.
func _gunner(automatic := true) -> GameUnit:
	var me := int(_seer.unit_properties["player_id"])
	var gun := {"name": "Gun", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
	var gunner := _t.unit("gf", me, "Gunner", 1, 3, 0.0, 4.0, gun, ["Caster(1)"])
	gunner.unit_properties["faction_folder"] = "human_inquisition"
	gunner.initialize_caster_points()
	if not automatic:
		_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
		return gunner
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	SoloHarness.turn_token(_t.main, me)
	assert_bool(await _t.start(gunner)).override_failure_message(_log()).is_true()
	return gunner


func _the_table_goes(door: String) -> void:
	match door:
		"the host sorts": _the_host_says("sync_sort_table", [0, true, 0])
		"the round turns": _the_host_says("sync_round_advance", [])
		"sort": ReplacedTable.sort_table(_t.main)
		"clear": await ReplacedTable.clear_table(_t.main)
		"load": await SoloHarness.load_file(_t.main, SAVE)
		"anew": _t.main._end_play_on_replaced_table(false, false)


func _picks_a_spell() -> bool:
	return _t.main.get_children().any(func(n: Node) -> bool: return n is SpellPickerDialog and not n.is_queued_for_deletion())


## Before its attack a caster is asked whether it casts first. When its activation ends meanwhile, nothing goes on: no line, no list of spells, no target
## is asked for.
func test_an_attack_ends_with_the_activation_that_was_asked_to_cast_first(seat: String, door: String, attack: String, test_parameters := [
		["H", "clear", "shoot"], ["H", "load", "shoot"], ["H", "sort", "shoot"], ["H", "clear", "charge"], ["H", "sort", "charge"],
		["G", "the host sorts", "shoot"], ["G", "anew", "shoot"], ["G", "the round turns", "shoot"]]) -> void:
	await _table(seat)
	await _asked_to_cast_first(attack, await _gunner())
	await _the_table_goes(door)
	await _t.runner.simulate_frames(6)
	assert_array([_t.card_open("Cast window"), _picks_a_spell(), Shot.picking(_t.main)]).override_failure_message(_log()).is_equal([false, false, false])
	assert_array([_said("cast window passed"), _said("casts before attacking"), _said("Gunner: pick a target"), _said("Auto: Gunner")]) \
		.override_failure_message(_log()).is_equal([0, 0, 0, 0])


## Answered at its own table the attack goes on, or the list of its spells opens; so too on a table played by hand, where no activation is open.
func test_the_answer_to_cast_first_counts_at_its_own_table(answer: String, attack: String, automatic: bool, test_parameters := [
		["Attack without casting", "shoot", true], ["Attack without casting", "charge", true], ["Cast first", "shoot", true],
		["Cast first", "charge", true], ["Attack without casting", "shoot", false], ["Cast first", "shoot", false]]) -> void:
	await _table("H")
	var gunner := await _gunner(automatic)
	await _asked_to_cast_first(attack, gunner)
	assert_bool(CoreActivation.session_open(gunner.unit_id)).is_equal(automatic)
	assert_bool(_t.press_button(answer)).is_true()
	await _t.runner.simulate_frames(6)
	var attacks := answer != "Cast first"
	assert_array([_said("cast window passed"), _said("casts before attacking")]).override_failure_message(_log()).is_equal([int(attacks), int(not attacks)])
	assert_array([_picks_a_spell(), Shot.picking(_t.main)]).override_failure_message(_log()).is_equal([not attacks, attacks])


func _asked_to_cast_first(attack: String, gunner: GameUnit) -> void:
	await _press_attack(attack, gunner)
	assert_bool(_t.card_open("Cast window")).override_failure_message("nobody is asked:\n" + _log()).is_true()


func _press_attack(attack: String, gunner: GameUnit) -> void:
	if attack == "charge":
		_t.main.solo_begin_auto(gunner, AiDecision.Action.CHARGE)
	else:
		_t.main.solo_begin_targeting(gunner, false)
	await _t.runner.simulate_frames(4)


func _questions() -> int:
	return _t.main.get_children().filter(func(n: Node) -> bool: return n is PromptCard and not n.is_queued_for_deletion()).size()


## The table went before the question was answered, or after it: the unit that begins again at the same round is asked again. A sort gives it its spells
## back, so an answer from before counts no more either.
func test_a_unit_that_begins_again_is_asked_again(seat: String, door: String, answered: bool, test_parameters := [
		["H", "sort", false], ["G", "the host sorts", false], ["G", "anew", false], ["H", "sort", true]]) -> void:
	await _table(seat)
	var gunner := await _gunner()
	var began_in: int = _t.main.opr_army_manager.current_round
	await _asked_to_cast_first("shoot", gunner)
	if answered:
		assert_bool(_t.press_button("Attack without casting")).is_true()
		await _t.runner.simulate_frames(6)
		assert_bool(Shot.picking(_t.main)).is_true()
	await _the_table_goes(door)
	await _t.runner.simulate_frames(6)
	assert_int(_questions()).is_zero()
	SoloHarness.turn_token(_t.main, int(gunner.unit_properties["player_id"]))
	assert_bool(await _t.start(gunner)).override_failure_message(_log()).is_true()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(began_in)
	await _asked_to_cast_first("shoot", gunner)
	assert_array([_questions(), Shot.picking(_t.main)]).is_equal([1, false])


## While the question is open a second press on an attack opens neither a second question nor the attack behind it.
func test_a_second_press_does_not_ask_twice(second: String, test_parameters := [["shoot"], ["charge"]]) -> void:
	await _table("H")
	var gunner := await _gunner()
	await _asked_to_cast_first("shoot", gunner)
	await _press_attack(second, gunner)
	assert_array([_questions(), _picks_a_spell(), Shot.picking(_t.main)]).override_failure_message(_log()).is_equal([1, false, false])
	assert_bool(_t.press_button("Attack without casting")).is_true()
	await _t.runner.simulate_frames(6)
	assert_array([_questions(), _said("cast window passed"), _said("Gunner: pick a target"), Shot.picking(_t.main)]).override_failure_message(_log()) \
		.is_equal([0, 1, 1, true])


## The question which weapons fire at a second target closes with its activation: no shot was cancelled there, so no line says so. Cancelled by the
## player, the line comes as before.
func test_a_split_question_ends_with_its_activation(door: String, test_parameters := [["clear"], ["sort"], ["load"], ["cancel"]]) -> void:
	await _table("H")
	var gunner := await _gunner()
	Shot.split_question(_t.main, gunner, _foe, ["Gun", "Pistol"])
	await _t.runner.simulate_frames(4)
	assert_bool(_t.card_open("Split fire?")).override_failure_message("fixture: no question").is_true()
	if door == "cancel":
		assert_bool(_t.press_button("Cancel attack")).is_true()
	else:
		await _the_table_goes(door)
	await _t.runner.simulate_frames(6)
	assert_bool(_t.card_open("Split fire?")).is_false()
	assert_array([_said("Shot cancelled"), Shot.picking(_t.main)]).override_failure_message(_log()).is_equal([int(door == "cancel"), false])


func _until(reached: Callable) -> bool:
	var end := Time.get_ticks_msec() + 15000
	while not reached.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return reached.call()


## An Auto move goes: a beat, a second beat with its way drawn, the walk, the turn back to its facing. The table is sorted or cleared in one of them:
## a sorted unit stands at home as it was imported and has not acted, and neither its shot, its dice nor its End follow. When only the round turns it
## still walks to its place, but nothing follows either.
func test_an_auto_move_ends_with_its_activation(seat: String, verb: String, door: String, moment: String, test_parameters := [
		["H", "rush", "sort", "beat"], ["H", "rush", "sort", "walk"], ["H", "rush", "clear", "walk"], ["H", "advance", "sort", "beat"],
		["H", "advance", "sort", "second beat"], ["H", "advance", "sort", "walk"], ["H", "advance", "sort", "turn"], ["H", "advance", "clear", "walk"],
		["H", "charge", "sort", "walk"], ["H", "charge", "clear", "walk"], ["G", "advance", "the host sorts", "walk"],
		["G", "rush", "the round turns", "beat"], ["G", "rush", "the round turns", "walk"]]) -> void:
	await _table(seat)
	var gunner := await _gunner()
	var node := gunner.models[0].node as Node3D
	var home := node.global_position
	node.rotation.y = 1.0
	gunner.models[0].import_position = home
	gunner.models[0].import_rotation = Vector3(0.0, 2.0, 0.0)
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main, moment != "turn")   # fast, the turn back lasts one frame
	var over := []
	(func() -> void:
		if verb == "charge":
			await SoloHarness.auto_verb(_t.main, gunner, AiDecision.Action.CHARGE, _foe)
		else:
			var kind := AiDecision.Action.RUSH if verb == "rush" else AiDecision.Action.ADVANCE
			await Shot.auto_point(_t.main, gunner, kind, home + Vector3(5.0 * 0.0254, 0.0, 0.0))
		over.append(true)).call()
	var gone := func() -> float: return Vector2(node.global_position.x - home.x, node.global_position.z - home.z).length()
	assert_int(_t.main.solo_controller.last_move_paths.size()).override_failure_message("fixture: no move:\n" + _log()).is_equal(1)
	var goal: Vector3 = _t.main.solo_controller.last_move_paths[0]["end"]
	var end := Vector2(goal.x - home.x, goal.z - home.z).length()
	assert_float(end).is_greater(0.1)
	assert_float(gone.call()).override_failure_message("fixture: its picture does not wait at the start").is_less(0.001)
	var ahead := [0.0]   # its facing on the way
	var way_drawn := func() -> bool: return _t.main.get_children().any(func(n: Node) -> bool: return n is Label3D)
	var walks := func() -> bool: return gone.call() > 0.02
	var turns := func() -> bool:
		if gone.call() < end - 0.001:
			ahead[0] = node.rotation.y
			return false
		return absf(angle_difference(node.rotation.y, ahead[0])) > 0.02
	for reached: Callable in {"beat": [], "second beat": [way_drawn], "walk": [walks], "turn": [walks, turns]}[moment]:
		assert_bool(await _until(reached)).override_failure_message("fixture: no %s:\n%s" % [moment, _log()]).is_true()
	if moment.ends_with("beat"):
		assert_float(gone.call()).is_less(0.001)
	assert_array(over).is_empty()
	await _the_table_goes(door)
	var lines: int = _t.main.battle_log.entries().size()
	assert_bool(await _until(func() -> bool: return not over.is_empty())).override_failure_message("it never ends").is_true()
	await get_tree().create_timer(1.2).timeout   # the way home of a sort is a glide too
	assert_int(_t.main.battle_log.entries().size() - lines).override_failure_message("lines of the old move:\n" + _log()).is_zero()
	assert_array([Shot.picking(_t.main), gunner.is_activated, CoreActivation.session_open(gunner.unit_id)]).override_failure_message(_log()) \
		.is_equal([false, false, false])
	if door != "clear":
		var place := [snappedf(gone.call(), 0.001), snappedf(wrapf(node.rotation.y, -PI, PI), 0.001)]
		assert_array(place).override_failure_message("it stands %s m from home, turned %s" % place) \
			.is_equal([snappedf(end, 0.001), 1.0] if door == "the round turns" else [0.0, 2.0])
	if door == "the round turns":
		await _has_not_moved_yet(gunner)


## The unit walked in the round before: in the new one nothing of that counts, neither here nor in what the other table is told, and its next
## activation begins where it stands.
func _has_not_moved_yet(gunner: GameUnit) -> void:
	var now: int = _t.main.opr_army_manager.current_round
	var routes: Array = _t.main.move_trails.ledger.entries_for_unit(gunner.unit_id).map(func(e: Dictionary) -> int: return int(e.round))
	var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and ((f.p.m == "sync_move_trails" and int(f.p.a[3]) == now)
		or (f.p.m == "sync_unit_property" and str(f.p.a[1]).ends_with("moved_round") and f.p.a[2] == now)))
	assert_array([CoreActivation.unit_held(gunner, now), routes.has(now), told]) \
		.override_failure_message("mark %s, routes %s, told %s, round %d" % [gunner.unit_properties.get("moved_round"), routes, told, now]).is_equal([true, false, []])
	var stands := (gunner.models[0].node as Node3D).global_position
	SoloHarness.turn_token(_t.main, int(gunner.unit_properties["player_id"]))
	assert_bool(await _t.start(gunner)).override_failure_message(_log()).is_true()
	assert_vector(CoreActivation.session_of(gunner).start_pos[0]).is_equal_approx(stands, Vector3.ONE * 0.001)
