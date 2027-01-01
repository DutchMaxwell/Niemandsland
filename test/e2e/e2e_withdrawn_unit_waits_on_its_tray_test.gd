extends GdUnitTestSuite
## Ambush Re-Deployment (army books): "you may immediately remove it from the table and deploy it as if it had Ambush at the
## beginning of the next round". A player's withdrawn unit waits on the army tray like a unit set aside before the game: its
## player sees it there and places it from there. It does not stand unseen where it was, to come back there on its own.

const Reserve := preload("res://test/support/reserve_facade.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://e2e_withdrawn_unit.nml"
const ELUSIVE := ["Ambush Re-Deployment"]

var t: SkirmishTable
var first: GameUnit
var second: GameUnit


func after_test() -> void:
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	if t != null:
		t.teardown()


func _wait_until(done: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < 8000:
		await get_tree().process_frame


## The withdrawal question; a loaded game also shows its hint cards.
func _card(title := "Ambush Re-Deployment") -> PromptCard:
	for c in t.main.find_children("*", "CanvasLayer", true, false):
		if c is PromptCard and c.title == title and not c.is_queued_for_deletion():
			return c
	return null


## The units the round's last question offers a second activation, as its buttons name them.
func _second_wind_offers() -> Array:
	for c in t.main.find_children("*", "CanvasLayer", true, false):
		if c is PromptCard and c.title.begins_with("Second Wind") and not c.is_queued_for_deletion():
			return c.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text).filter(func(s: String) -> bool: return s.begins_with("Activate"))
	return []


## Two units of player 1 that may withdraw, and one of the other side that has acted: "H" two players at one table, "S"
## against the computer, "O" the host of an online room.
func _setup(seat: String, sys := "gff") -> void:
	t = await SkirmishTable.boot(self, seat)
	SoloHarness.instant(t.main, false)   # the headless batch asks nobody
	first = t.unit(sys, 1, "First", 3, 1, -8, 0, {}, ELUSIVE)
	second = t.unit(sys, 1, "Second", 3, 1, -4, 0, {}, ELUSIVE)
	t.unit(sys, 2, "Enemy", 1, 3, 14, 0).is_activated = true


## `u` acts, ends its activation and answers the question.
func _ends(u: GameUnit, withdraws := true) -> void:
	assert_bool(await t.start(u)).is_true()
	t.end(u)
	await _wait_until(func() -> bool: return _card() != null)
	assert_object(_card()).override_failure_message("%s is asked: %s" % [u.get_name(), t.lines.slice(-3)]).is_not_null()
	_card().resolve(withdraws)
	await t.runner.simulate_frames(10)
	await RoundHarness.ai_reply_played(t.main)
	assert_bool(SoloController.unit_in_reserve(u)).is_equal(withdraws)


func _next_round_asks() -> void:
	await _wait_until(func() -> bool: return Reserve.prompt_open(t.main))
	assert_bool(Reserve.prompt_open(t.main)).override_failure_message("the next round asks for the return").is_true()


func _nodes(u: GameUnit) -> Array:
	return u.get_alive_models_with_attached().map(func(m: ModelInstance) -> Node3D: return m.node)


## Every model of `u` can be seen, stands in the Ambush field of its army tray, clear of the field's name, and touches no
## other model there.
func _assert_waits_on_tray(u: GameUnit) -> void:
	var tray: Dictionary = t.main.opr_army_manager._get_tray_position_and_bounds(1)
	var field := Rect2(tray.position.x - tray.bounds.x / 2.0, tray.position.z + tray.bounds.y / 6.0, tray.bounds.x / 2.0, tray.bounds.y / 3.0 - 0.03)
	var half := Vector2(t.main.table.table_size.x, t.main.table.table_size.y) * 0.1524
	for node: Node3D in _nodes(u):
		assert_bool(node.is_visible_in_tree()).override_failure_message("%s cannot be seen, so it cannot be placed" % u.get_name()).is_true()
		var at := node.global_position
		assert_bool(absf(at.x) < half.x and absf(at.z) < half.y).override_failure_message("%s still stands on the table" % u.get_name()).is_false()
		assert_float(at.y).is_equal_approx(0.0, 0.01)
		assert_bool(field.has_point(Vector2(at.x, at.z))).override_failure_message("%s is not in the tray's Ambush field: %s" % [u.get_name(), at]).is_true()
		for other: GameUnit in t.main.opr_army_manager.get_all_game_units():
			for o: Node3D in _nodes(other):
				if o != node:
					assert_float(o.global_position.distance_to(at)).override_failure_message("two models in one place on the tray").is_greater(0.024)


func _put_on_table(u: GameUnit) -> void:
	var nodes := _nodes(u)
	for i in nodes.size():
		(nodes[i] as Node3D).global_position = Vector3(-0.3 + 0.033 * i, 0, 0.3)


func test_a_withdrawn_unit_waits_on_its_tray(seat: String, sys: String,
		test_parameters := [["H", "gff"], ["H", "gf"], ["H", "aofs"], ["S", "aof"]]) -> void:
	await _setup(seat, sys)
	for m: ModelInstance in first.models:
		m.node.global_position.y = 0.1   # it stood on a roof
	for u: GameUnit in [first, second]:
		await _ends(u)
		_assert_waits_on_tray(u)
	await _next_round_asks()
	_assert_waits_on_tray(first)


func test_a_joined_hero_goes_with_its_unit() -> void:
	await _setup("H")
	var hero := t.unit("gff", 1, "Captain", 1, 3, -8, 5, {}, ELUSIVE + ["Hero"])
	hero.unit_properties["attached_to"] = first
	first.unit_properties["attached_heroes"] = [hero]
	await _ends(first)
	assert_int(_nodes(first).size()).is_equal(4)
	_assert_waits_on_tray(first)


func test_a_regiment_goes_as_one_block() -> void:
	await _setup("H", "aofr")
	first.unit_properties.merge({"regiment_mode": true, "base_size_round": 25, "base_width_mm": 25, "base_depth_mm": 25, "base_is_square": true}, true)
	var tray: RegimentTray = t.main.opr_army_manager.form_regiment(first).tray
	var before: Vector3 = (first.models[1].node as Node3D).global_position - (first.models[0].node as Node3D).global_position
	await _ends(first)
	_assert_waits_on_tray(first)
	var after: Vector3 = (first.models[1].node as Node3D).global_position - (first.models[0].node as Node3D).global_position
	assert_float(after.length()).override_failure_message("the block fell apart").is_equal_approx(before.length(), 0.002)
	assert_float(tray.global_position.distance_to((first.models[0].node as Node3D).global_position)).is_less(0.15)


## Twenty models are wider than the tray's Ambush field: the unit waits elsewhere on the tray, all of it.
func test_a_unit_wider_than_the_ambush_field_waits_on_the_tray_too() -> void:
	await _setup("H")
	var mob: GameUnit = t.unit("gff", 1, "Mob", 20, 1, 4, 0, {}, ELUSIVE)
	await _ends(first)
	await _ends(mob)
	var tray: Dictionary = t.main.opr_army_manager._get_tray_position_and_bounds(1)
	var whole := Rect2(Vector2(tray.position.x, tray.position.z) - tray.bounds / 2.0, tray.bounds)
	for node: Node3D in _nodes(mob):
		var at := Vector2(node.global_position.x, node.global_position.z)
		assert_bool(whole.has_point(at)).override_failure_message("a model of the wide unit is off its tray: %s" % at).is_true()
		for other: Node3D in _nodes(first):
			assert_float(at.distance_to(Vector2(other.global_position.x, other.global_position.z))).override_failure_message("two units stand in each other").is_greater(0.0249)


func test_only_the_placed_unit_returns(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _setup(seat)
	await _ends(first)
	await _ends(second)
	await _next_round_asks()
	# Drag the whole unit from its actual tray before either side has the turn.
	var at: Vector3 = first.models[0].node.global_position
	await t.walk(first, -at.x / SkirmishTable.INCH, 12.0 - at.z / SkirmishTable.INCH, ObjectManager.MovementCap.OFF)
	assert_float(first.models[0].node.global_position.z).is_equal_approx(12.0 * SkirmishTable.INCH, 0.001)
	Reserve.unit_placed(t.main)
	await t.runner.simulate_frames(20)
	assert_bool(SoloController.unit_in_reserve(first)).is_false()
	assert_bool(SoloController.unit_in_reserve(second)).override_failure_message("Second came back on its own, where it had stood").is_true()
	_assert_waits_on_tray(second)


## The unit that ended the round with its withdrawal comes back like any other: its activation is over once it has left the
## table, so the drag from the tray is no move of that activation. Also with a joined Hero, and as either side of a room.
@warning_ignore("unused_parameter")
func test_the_rounds_last_unit_returns_by_a_drag(seat: String, joined: bool, test_parameters := [["H", false], ["H", true],
		["S", false], ["O", false], ["G", false]]) -> void:
	await _setup("O" if seat == "G" else seat, "gf" if joined else "gff")
	if seat == "O":
		t.seat_guest(5.0)
	elif seat == "G":
		t.net.is_host = false
		t.net.peer_to_slot = {1: 2, 2: 1}
		t.net.turn_state_received.emit(1)
	if seat in ["O", "G"]:
		Reserve.connect_drag_owner(t.main, t.net)
	if joined:
		var hero := t.unit("gf", 1, "Captain", 1, 3, -4, 2, {}, ELUSIVE + ["Hero"])   # all models have to have the rule
		hero.unit_properties["attached_to"] = second
		second.unit_properties["attached_heroes"] = [hero]
	await _ends(first, false)
	await _ends(second)
	assert_str(CoreActivation.open_unit_name(t.main, null)).override_failure_message("an activation is open off the table").is_empty()
	if seat == "G":   # the host closes the round and asks the owner
		t.main.opr_army_manager.current_round = 2
		t.net.turn_state_received.emit(0)
		t.net.command_received.emit("ambush_placing", {"slot": 1}, 1)
		t.net.command_received.emit("request_ambush_turn", {"slot": 1, "round": 2}, 1)
	await _next_round_asks()
	assert_int(t.main.opr_army_manager.current_round).is_equal(2)
	var at: Vector3 = second.models[0].node.global_position
	await t.walk(second, -at.x / SkirmishTable.INCH, 12.0 - at.z / SkirmishTable.INCH, ObjectManager.MovementCap.OFF, second.get_alive_models_with_attached())
	assert_float(second.models[0].node.global_position.z).override_failure_message("the drag from the tray went back:\n%s" % "\n".join(t.lines.slice(-4))) \
		.is_equal_approx(12.0 * SkirmishTable.INCH, 0.001)
	Reserve.unit_placed(t.main)
	await t.runner.simulate_frames(20)
	if seat == "G":   # the guest names its unit, the host makes it arrive
		assert_array(Reserve.guest_named(t)).is_equal([second.unit_id])
		Reserve.host_takes(t, second)
	assert_bool(SoloController.unit_in_reserve(second)).override_failure_message("still in reserve").is_false()


func test_nothing_returns_when_nothing_was_placed() -> void:
	await _setup("H")
	await _ends(first)
	await _ends(second)
	await _next_round_asks()
	Reserve.unit_placed(t.main)
	await t.runner.simulate_frames(20)
	assert_bool(SoloController.unit_in_reserve(first) and SoloController.unit_in_reserve(second)).is_true()
	assert_bool(Reserve.prompt_open(t.main)).override_failure_message("asked again").is_true()


## The end of a round's last activation: the withdrawal, then Second Wind, then the round closes. The unit that has just left
## the table is not offered a second activation.
@warning_ignore("unused_parameter")
func test_second_wind_does_not_offer_the_withdrawn_unit(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _setup(seat)
	for u: GameUnit in [first, second]:
		u.unit_properties["special_rules"] = ELUSIVE + ["Inquisitorial Agent"]
		u.unit_properties["faction_folder"] = "human_inquisition"
	await _ends(first, false)
	assert_array(_second_wind_offers()).override_failure_message("asked before the round's last activation").is_empty()
	await _ends(second)
	await _wait_until(func() -> bool: return not _second_wind_offers().is_empty())
	assert_array(_second_wind_offers()).is_equal(["Activate First again"])
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round closed under the question").is_equal(1)
	(t.main.get_node(NodePath(SecondWindPrompt.CARD_NAME)) as PromptCard).cancel_button.pressed.emit()
	await _next_round_asks()
	assert_int(t.main.opr_army_manager.current_round).is_equal(2)


## The other question at a round's end, Reinforcement. "First" of player `owner` may be replaced once it is Shaken or destroyed,
## "Second" of player 1 acts last, "Third" before it.
func _with_a_carrier(seat: String, owner := 1) -> void:
	t = await SkirmishTable.boot(self, seat)
	SoloHarness.instant(t.main, false)
	if owner == 2 and seat == "O":
		t.seat_guest(8.0)
	first = _carrier("First", owner, -8.0)
	first.is_activated = true
	second = t.unit("gf", 1, "Second", 3, 1, -4, 0)
	t.unit("gf", 2, "Enemy", 1, 3, 14, 0).is_activated = true


func _carrier(called: String, owner: int, x_in: float) -> GameUnit:
	var src := OPRApiClient.OPRUnit.new()   # with its army profile: the copy is built from it
	src.name = called
	src.size = 3
	src.quality = 4
	src.defense = 4
	src.base_size_round = 25
	src.game_system = "gf"
	src.special_rules.assign(["Tough(1)", "Reinforcement"])
	return t.main.opr_army_manager.create_runtime_unit({"opr_unit": src, "faction_folder": "ratmen_clans"}, owner,
		range(3).map(func(i: int) -> Vector3: return Vector3((x_in + 1.2 * i) * 0.0254, 0.0, 0.0)), "spawn")


func _falls(how: String) -> void:
	first.is_shaken = how == "shaken"
	if how == "destroyed":
		for m: ModelInstance in first.models:
			m.apply_damage(m.wounds_current)


## "Second" ends the round while "First" falls, and the question is there.
func _asked_at_the_round_end(round_no := 1) -> void:
	assert_bool(await t.start(second)).is_true()
	_falls("shaken")
	t.end(second)
	await _wait_until(func() -> bool: return _card("Reinforcement") != null or not _asked_on_the_wire().is_empty())
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("fixture: nobody is asked\n" + "\n".join(t.lines)).is_equal(round_no)


## Only models that stand as spawned ones are saved.
func _can_be_saved() -> void:
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		for m: ModelInstance in unit.models:
			if m.node.get_parent() != t.main.object_manager:
				m.node.reparent(t.main.object_manager)
			m.node.set_meta("model_index", m.model_index)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")


func _asked_on_the_wire() -> Array:
	return [] if t.net == null else t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "request_roll" \
		and str(f["p"].get("ask", {}).get("choice", {}).get("id", "")).begins_with("reinforcement:"))


func _copies() -> Array:
	return t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return str(u.unit_properties.get("origin", "")) == "reinforcement")


## The last activation of a round leaves a unit with Reinforcement Shaken or destroyed: its owner is asked before the round
## closes, on their own screen. A yes brings the copy in the round that follows, a no changes nothing.
@warning_ignore("unused_parameter")
func test_the_rounds_last_activation_leaves_time_for_a_copy(seat: String, owner: int, how: String, yes: bool, test_parameters := [
		["H", 1, "shaken", true], ["H", 1, "shaken", false], ["H", 1, "destroyed", true], ["H", 2, "shaken", true], ["S", 1, "shaken", true],
		["S", 1, "shaken", false], ["O", 1, "shaken", true], ["O", 2, "shaken", true], ["O", 2, "shaken", false]]) -> void:
	await _with_a_carrier(seat, owner)
	assert_bool(await t.start(second)).is_true()
	_falls(how)
	t.end(second)
	var guest := seat == "O" and owner == 2
	await _wait_until(func() -> bool: return not _asked_on_the_wire().is_empty() if guest else _card("Reinforcement") != null)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round closed first\n" + "\n".join(t.lines)).is_equal(1)
	assert_bool(_card("Reinforcement") == null).override_failure_message("whose screen?").is_equal(guest)
	if t.main.opr_army_manager.current_round != 1:
		return
	SoloHarness.instant(t.main)   # the copy is placed without a click
	if guest:
		t.answer_owner(int(_asked_on_the_wire()[0]["p"]["req"]), ["replace" if yes else "keep"])
	else:
		_card("Reinforcement").resolve(yes)
	if guest and yes:   # the guest places the copy as well
		var places := func() -> Array: return t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("ask", {}).has("reinforce"))
		await _wait_until(func() -> bool: return not places.call().is_empty())
		assert_int(places.call().size()).override_failure_message("the guest does not place it\n" + "\n".join(t.lines)).is_equal(1)
		if places.call().is_empty():
			return
		t.answer_owner(int(places.call()[0]["p"]["req"]), [])   # no spot of its own: the automatic one
	await _wait_until(func() -> bool: return t.main.opr_army_manager.current_round == 2 and (not yes or not _copies().is_empty()))
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round goes on\n" + "\n".join(t.lines)).is_equal(2)
	assert_int(_copies().size()).override_failure_message("\n".join(t.lines)).is_equal(1 if yes else 0)
	assert_int(first.get_alive_count()).is_equal(0 if yes or how == "destroyed" else 3)
	assert_int(t.count("Reinforcement: First is removed from the table")).is_equal(1 if yes else 0)
	assert_int(t.count("Reinforcement: First is not replaced this round")).is_equal(0 if yes else 1)


## In the last round there is no next one for a copy, and without an event there is nothing to ask.
@warning_ignore("unused_parameter")
func test_no_question_about_a_copy(seat: String, why: String, test_parameters := [["H", "last round"], ["S", "last round"],
		["H", "nothing happened"]]) -> void:
	await _with_a_carrier(seat)
	if why == "last round":
		t.main.opr_army_manager.current_round = 4
	assert_bool(await t.start(second)).is_true()
	if why == "last round":
		_falls("shaken")
	t.end(second)
	await _wait_until(func() -> bool: return t.main.opr_army_manager.current_round == 2 or RoundHarness.is_game_finished(t.main))
	assert_object(_card("Reinforcement")).override_failure_message("asked\n" + "\n".join(t.lines)).is_null()
	assert_bool(t.main.opr_army_manager.current_round == 2 or RoundHarness.is_game_finished(t.main)).override_failure_message("the round stays").is_true()
	assert_int(t.count("Reinforcement: First is not replaced")).is_zero()


## A no counts for one closing. A second carrier is asked about after it, and the first one is not asked about again; at the end of
## the next round both are, as long as they are Shaken.
func test_a_no_counts_for_one_closing(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _with_a_carrier(seat)
	var other := _carrier("Other", 1, -14.0)
	other.is_activated = true
	other.is_shaken = true
	for round_no in [1, 2]:
		if round_no == 2:
			await RoundHarness.ai_reply_played(t.main)
			await t.runner.simulate_frames(10)
			for u: GameUnit in t.main.opr_army_manager.get_all_game_units():
				u.is_activated = u != second
			if seat != "S":
				RoundHarness.apply_turn_token(t.main, 1)
		await _asked_at_the_round_end(round_no)
		var asked := 0
		while _card("Reinforcement") != null and asked < 4:
			asked += 1
			_card("Reinforcement").resolve(false)
			await t.runner.simulate_frames(10)
		assert_int(asked).override_failure_message("asked %d times in round %d\n%s" % [asked, round_no, "\n".join(t.lines)]).is_equal(2)
		await _wait_until(func() -> bool: return t.main.opr_army_manager.current_round == round_no + 1)
		assert_int(t.main.opr_army_manager.current_round).override_failure_message("\n".join(t.lines)).is_equal(round_no + 1)
	assert_int(t.count("Reinforcement: First is not replaced this round")).is_equal(2)
	assert_int(t.count("Reinforcement: Other is not replaced this round")).is_equal(2)


## The unit is destroyed, put back by hand and destroyed once more by the round's last activation.
func test_a_second_destruction_is_asked_about_too() -> void:
	await _with_a_carrier("H")
	var third := t.unit("gf", 1, "Third", 3, 1, 0, 0)
	assert_bool(await t.start(third)).is_true()
	_falls("destroyed")
	t.end(third)
	await t.runner.simulate_frames(10)
	t.main.radial_menu_controller._return_destroyed_unit(first.unit_id)
	await t.runner.simulate_frames(10)
	assert_int(first.get_alive_count()).override_failure_message("fixture: it is not back").is_equal(3)
	assert_bool(await t.start(second)).is_true()
	_falls("destroyed")
	t.end(second)
	await _wait_until(func() -> bool: return _card("Reinforcement") != null or t.main.opr_army_manager.current_round > 1)
	assert_object(_card("Reinforcement")).override_failure_message("\n".join(t.lines)).is_not_null()
	assert_int(t.main.opr_army_manager.current_round).is_equal(1)


## The guest has acted last and decides about "First". The host has kept Second Wind and now has the ring's question about it.
func _ring_question_while_the_guest_decides() -> PromptCard:
	second.unit_properties.merge({"special_rules": ["Inquisitorial Agent"], "faction_folder": "human_inquisition"}, true)
	SoloController.capture_second_wind_start(t.main.opr_army_manager)
	second.is_activated = true
	var enemy: GameUnit = t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Enemy")[0]
	enemy.is_activated = false
	RoundHarness.apply_turn_token(t.main, 2)
	_falls("shaken")
	t.net._deliver(2, {"t": "rpc", "sender_slot": 2, "p": {"m": "sync_unit_activation", "a": [enemy.unit_id, true, 1]}})
	await _wait_until(func() -> bool: return _card("Second Wind — P1") != null)
	assert_object(_card("Second Wind — P1")).override_failure_message("fixture: no question at the round's end\n" + "\n".join(t.lines)).is_not_null()
	_card("Second Wind — P1").resolve("")
	await _wait_until(func() -> bool: return not _asked_on_the_wire().is_empty())
	SecondWindPrompt.restart(t.main, second)
	await _wait_until(func() -> bool: return _card("Second Wind") != null)
	assert_object(_card("Second Wind")).override_failure_message("fixture: the ring offers nothing\n" + "\n".join(t.lines)).is_not_null()
	return _card("Second Wind")


## While the guest decides, the host takes its last mark back, or gives its unit a Second Wind on the ring after the guest has acted
## last: somebody has a unit left, so the round stays open with that side on turn.
func test_the_round_stays_open_for_a_unit_that_may_act_again(how: String, test_parameters := [["mark"], ["Second Wind"]]) -> void:
	await _with_a_carrier("O", 2)
	if how == "mark":
		await _asked_at_the_round_end()
		t.main.radial_menu_controller.card_toggle_activation(second)
	else:
		(await _ring_question_while_the_guest_decides()).resolve(true)
	await t.runner.simulate_frames(10)
	assert_bool(second.is_activated).override_failure_message("fixture: it may not act again\n" + "\n".join(t.lines)).is_false()
	t.answer_owner(int(_asked_on_the_wire()[0]["p"]["req"]), ["keep"])
	await t.runner.simulate_frames(30)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round closes over it\n" + "\n".join(t.lines)).is_equal(1)
	assert_int(RoundHarness.hotseat_side_on_turn(t.main)).is_equal(1)
	assert_bool(await t.start(second)).override_failure_message("\n".join(t.lines)).is_true()
	t.end(second)
	await _wait_until(func() -> bool: return _asked_on_the_wire().size() == 2)   # somebody has acted: this is a new closing
	assert_int(_asked_on_the_wire().size()).override_failure_message("\n".join(t.lines)).is_equal(2)
	t.answer_owner(int(_asked_on_the_wire().back()["p"]["req"]), ["keep"])
	await _wait_until(func() -> bool: return t.main.opr_army_manager.current_round == 2)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("\n".join(t.lines)).is_equal(2)


## The guest answers while the host's ring question is still open. The round's end waits for that one too and goes on by itself:
## with round two after a cancel, with the unit that acts again after a yes.
func test_the_round_end_waits_for_an_open_ring_question(yes: bool, test_parameters := [[false], [true]]) -> void:
	await _with_a_carrier("O", 2)
	var ring := await _ring_question_while_the_guest_decides()
	t.answer_owner(int(_asked_on_the_wire()[0]["p"]["req"]), ["keep"])
	await _wait_until(func() -> bool: return t.count("Reinforcement: First is not replaced this round") == 1)
	await t.runner.simulate_frames(20)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("closed under the ring's question\n" + "\n".join(t.lines)).is_equal(1)
	ring.resolve(yes)
	await _wait_until(func() -> bool: return t.main.opr_army_manager.current_round == 2 or not second.is_activated)
	await t.runner.simulate_frames(20)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("\n".join(t.lines)).is_equal(1 if yes else 2)
	if yes:
		assert_bool(await t.start(second)).override_failure_message("\n".join(t.lines)).is_true()
	assert_int(t.count("Reinforcement: First is not replaced this round")).is_equal(1)


## The guest is silent about its Second Wind and the host loads a game: nobody has declined, and the old round neither scores nor ends.
func test_a_load_while_the_guest_decides_about_second_wind() -> void:
	await _with_a_carrier("O", 2)
	var enemy: GameUnit = t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Enemy")[0]
	enemy.unit_properties.merge({"special_rules": ["Inquisitorial Agent"], "faction_folder": "human_inquisition"}, true)
	SoloController.capture_second_wind_start(t.main.opr_army_manager)
	_can_be_saved()
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_bool(await t.start(second)).is_true()
	t.end(second)
	var asked := func() -> bool: return t.net.wire.any(func(f: Dictionary) -> bool: return f["t"] == "second_wind_request")
	await _wait_until(asked)
	assert_bool(asked.call()).override_failure_message("fixture: the guest is not asked\n" + "\n".join(t.lines)).is_true()
	var advanced: Array = []
	t.main.opr_army_manager.round_advanced.connect(func(n: int) -> void: advanced.append(n))
	var before := t.lines.size()
	assert_int(await t.main.save_manager.load_game(SAVE)).is_equal(OK)
	await t.runner.simulate_frames(20)
	assert_array(advanced).override_failure_message("the old round went on\n" + "\n".join(t.lines)).is_empty()
	assert_int(t.main.opr_army_manager.current_round).is_equal(1)
	assert_int(t.count("P2 keeps Second Wind")).is_zero()
	assert_int(t.count("P2 Second Wind: no answer")).is_zero()
	assert_array(t.lines.slice(before).filter(func(l: String) -> bool: return "bjective" in l)).override_failure_message("scored").is_empty()


## A load while the question is open: nothing of the old round goes on, neither its end nor a line about the unit.
@warning_ignore("unused_parameter")
func test_a_load_during_the_question_ends_the_old_round_nowhere(seat: String, owner: int, test_parameters := [["H", 1], ["S", 1],
		["O", 2]]) -> void:
	await _with_a_carrier(seat, owner)
	_can_be_saved()
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await _asked_at_the_round_end()
	var advanced: Array = []
	t.main.opr_army_manager.round_advanced.connect(func(n: int) -> void: advanced.append(n))
	assert_int(await t.main.save_manager.load_game(SAVE)).is_equal(OK)
	await t.runner.simulate_frames(20)
	assert_array(advanced).override_failure_message("the old round went on\n" + "\n".join(t.lines)).is_empty()
	assert_int(t.main.opr_army_manager.current_round).is_equal(1)
	assert_int(t.count("Reinforcement: First is not replaced this round")).is_zero()
	assert_object(_card("Reinforcement")).is_null()


## The guest has two carriers. While it decides about the first, the other one is well again: nobody asks about that one.
func test_a_unit_that_is_well_again_meanwhile_is_not_asked() -> void:
	await _with_a_carrier("O", 2)
	var other := _carrier("Other", 2, -14.0)
	other.is_activated = true
	other.is_shaken = true
	await _asked_at_the_round_end()
	var asked := str(_asked_on_the_wire()[0]["p"]["unit"])
	(other if asked == first.unit_id else first).is_shaken = false
	t.answer_owner(int(_asked_on_the_wire()[0]["p"]["req"]), ["keep"])
	await _wait_until(func() -> bool: return t.main.opr_army_manager.current_round == 2 or _asked_on_the_wire().size() > 1)
	assert_int(_asked_on_the_wire().size()).override_failure_message("\n".join(t.lines)).is_equal(1)
	assert_int(t.main.opr_army_manager.current_round).is_equal(2)


## The undo and an un-mark by hand reach the move and the mark, not the withdrawal: the unit stays off the table.
func test_no_undo_puts_it_back_on_the_table() -> void:
	await _setup("H")
	assert_bool(await t.start(first)).is_true()
	await t.walk(first, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	t.end(first)
	await _wait_until(func() -> bool: return _card() != null)
	_card().resolve(true)
	await t.runner.simulate_frames(10)
	for _i in 3:
		t.main.undo_manager.undo()
	await t.runner.simulate_frames(6)
	_assert_waits_on_tray(first)
	t.main.radial_menu_controller.card_toggle_activation(first)
	await t.runner.simulate_frames(6)
	assert_bool(await t.start(first)).override_failure_message("a unit on the tray acts").is_false()
	_assert_waits_on_tray(first)


func test_a_saved_game_keeps_it_on_the_tray() -> void:
	await _setup("H")
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones are saved
		for m: ModelInstance in unit.models:
			m.node.reparent(t.main.object_manager)
			m.node.set_meta("model_index", m.model_index)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
	await _ends(first)
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await t.main.save_manager.load_game(SAVE)).is_equal(OK)
	await t.runner.simulate_frames(20)
	first = t.main.opr_army_manager.get_game_unit_by_id(first.unit_id)
	second = t.main.opr_army_manager.get_game_unit_by_id(second.unit_id)
	assert_bool(SoloController.unit_in_reserve(first)).is_true()
	_assert_waits_on_tray(first)
	await _ends(second, false)
	await _next_round_asks()
	_put_on_table(first)
	Reserve.unit_placed(t.main)
	await t.runner.simulate_frames(20)
	assert_bool(SoloController.unit_in_reserve(first)).override_failure_message("it stands again").is_false()


## The other table hears both: the unit is in reserve, and where it waits.
func test_the_other_table_is_told_where_it_waits() -> void:
	await _setup("O")
	t.net.human_slots = [1, 2]
	await _ends(first)
	var calls: Array = t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc").map(func(f: Dictionary) -> Dictionary: return f.p)
	assert_bool(calls.any(func(c: Dictionary) -> bool: return c.m == "sync_unit_visible" and c.a == [first.unit_id, true, true])) \
		.override_failure_message("the other table is not told that the unit is in reserve and seen").is_true()
	var at: Vector3 = _nodes(first)[0].global_position
	assert_bool(calls.any(func(c: Dictionary) -> bool: return c.m == "move_objects_batch_networked" \
		and (c.a[0] as Array).slice(0, 4) == [_nodes(first)[0].get_meta("network_id"), at.x, at.y, at.z])) \
		.override_failure_message("the other table is not told where the unit waits").is_true()
