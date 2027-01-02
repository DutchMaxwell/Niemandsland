extends GdUnitTestSuite
## The pull-back after a melee is dragged by hand, and the drag goes exactly as far as the core allows - a fraction of
## an inch included. GF / AoF Core Rules v3.6.1 (charging: a unit that pulls back ends 1" from the enemy).
## Seats: H = two players at one table, S = against the computer, O = online, this table is player 1.
## Real: main.tscn, the card's question, the object manager's drag, the core's charge and pile-in.

const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

const Boot := preload("res://test/e2e/e2e_boot.gd")

var _t: SkirmishTable
var _enforce := false


func before_test() -> void:
	_enforce = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true   # a player's table: the drag stops at what is allowed


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce
	CoreActivation.finish_replace_pick(false)
	if _t != null:
		_t.teardown()
	_t = null


func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING   # the limit holds from here on
	_t.main.opr_army_manager.current_round = 1
	if seat == "O":
		_t.seat_guest(30.0)
		_t.main.object_manager._network_manager = _t.net


## The test units' figures join the group by which the table knows a miniature, as the game's spawn does.
func _figures(units: Array) -> void:
	for u: GameUnit in units:
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")


## A real drag of `models` by (dx, dz) inches: grab, move, release.
func _drag(models: Array, dx: float, dz := 0.0, rests := true) -> void:
	var om: Node3D = _t.main.object_manager
	var at: Vector3 = (models[0] as ModelInstance).node.global_position * Vector3(1, 0, 1)
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._deselect_all()
	for m in models:
		om._add_to_selection((m as ModelInstance).node)
	om._start_dragging(cam.unproject_position(at))
	for i in 4:
		om._update_drag(cam.unproject_position(at + Vector3(dx, 0, dz) * INCH * (i + 1) / 4.0))
		await _t.runner.simulate_frames(1)
	om._stop_dragging()
	if not rests:   # the figure is still being lowered
		return
	await get_tree().create_timer(0.3).timeout
	await _t.runner.simulate_frames(10)


func _spots(u: GameUnit) -> Array:
	return u.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z) / INCH)


func _moved(u: GameUnit, from: Array) -> Array:
	var now := _spots(u)
	return range(now.size()).map(func(i: int) -> float: return (now[i] as Vector2).distance_to(from[i]))


## The direction in which `inches` from `from` ends farthest from every spot of `others`.
func _way_clear(from: Vector2, others: Array, inches: float) -> Vector2:
	var best := Vector2.ZERO
	var clear := -1.0
	for degrees in range(0, 360, 3):
		var way := Vector2.from_angle(deg_to_rad(degrees))
		var near := INF
		for o: Vector2 in others:
			near = minf(near, (from + way * inches).distance_to(o))
		if near > clear:
			clear = near
			best = way
	return best


## The asked band reaches the drag as it is: one long drag ends at the band, joined Hero included, and the answer
## carries those spots. Seats H, S, O; a fraction (1.19) and a whole inch (1.0).
func test_a_drag_goes_exactly_as_far_as_the_question_allows(seat: String, band: float, test_parameters := [
		["H", 1.19], ["S", 1.19], ["O", 1.19], ["H", 1.0]]) -> void:
	await _table(seat)
	var squad := _t.unit("gf", 1, "Squad", 3, 1, 0.0, 0.0)
	var hero := _t.unit("gf", 1, "Hero", 1, 3, -2.0, 0.0)
	for i in squad.models.size():
		(squad.models[i] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 2.0 * i * INCH)
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	_figures([squad, hero])
	var answer: Array = []
	(func() -> void:
		answer.append(await CoreActivation.pick_post_melee(_t.main, squad, [str(band), "pullback"]))).call()
	assert_str("\n".join(_t.lines)).contains("drag Squad back to 1\" from the enemy. Enter to confirm, Esc for auto.")
	var from := _spots(squad)
	await _drag(squad.get_alive_models_with_attached(), -3.0)
	for d: float in _moved(squad, from):
		assert_float(d).override_failure_message("%s: asked %.2f\", the drag went %s" % [seat, band, _moved(squad, from)]) \
			.is_equal_approx(band, 0.01)
	CoreActivation.finish_replace_pick(true)
	await _t.runner.simulate_frames(5)
	assert_int(answer.size()).is_equal(1)
	assert_int(str(answer[0]).split(";", false).size()).override_failure_message(str(answer)).is_equal(4)


## The cards that ask for the move after a melee.
func _cards() -> Array:
	return _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and c.title == "After melee" and not c.is_queued_for_deletion())


func _buttons(card: Node) -> Dictionary:
	var all := {}
	for b: Button in card.find_children("*", "Button", true, false):
		if b.is_visible_in_tree():
			all[b.text] = b
	return all


## Where `unit` stands and may go, on the screen.
func _on_screen(unit: GameUnit, inches: float) -> Rect2:
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var all := Rect2(cam.unproject_position((unit.models[0] as ModelInstance).node.global_position), Vector2.ONE)
	for m: ModelInstance in unit.models:
		for k in 32:
			all = all.expand(cam.unproject_position(m.node.global_position + Vector3.RIGHT.rotated(Vector3.UP, TAU * k / 32.0) * inches * INCH))
	return all


## Frames in which every node has run: a card follows the camera one frame later, and its rows are laid out after that.
func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _question() -> Rect2:
	return ((_cards()[0] as Node).get_node("Shield").find_child("Card", true, false) as Control).get_global_rect()


## The open card is on the screen, to the left or to the right of `unit` and of every place it may reach.
func _card_is_beside(unit: GameUnit, inches: float) -> void:
	var on := _question()
	var move := _on_screen(unit, inches)
	assert_bool(on.position.x >= 0.0 and on.end.x <= _t.main.get_viewport().get_visible_rect().size.x).override_failure_message("off the screen: %s" % on).is_true()
	assert_bool(on.end.x <= move.position.x or on.position.x >= move.end.x) \
		.override_failure_message("the card covers the unit's move: card %s, move %s" % [on, move]).is_true()


## A press and a release of the mouse on the screen, as play sends them.
func _click(at: Vector2) -> void:
	var vp: Viewport = _t.main.get_viewport()
	Boot.motion_canvas(vp, at)
	for down in [true, false]:
		Boot.click_canvas(vp, at, down)
		await _t.runner.simulate_frames(2)


## `called` of player 1 as an army list brings it, with figures the mouse can take, `x_in` from the middle of the table. Many `weapons`
## make its unit card high.
func _squad(called: String, system: String, x_in: float, weapons := 1) -> GameUnit:
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": system, "specialRules": [], "units": [{"id": "a", "selectionId": "as",
		"name": called, "size": 2, "cost": 100, "quality": 4, "defense": 4, "rules": [], "items": [], "upgrades": [], "selectedUpgrades": [],
		"weapons": [], "loadout": range(weapons).map(func(k: int) -> Dictionary: return {"type": "ArmyBookWeapon", "id": "aw%d" % k,
			"name": "Blade" if k == 0 else "Blade %d" % k, "range": 0, "attacks": 1, "count": 2, "specialRules": []})}]}, 1)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var unit: GameUnit = _t.main.opr_army_manager.get_all_game_units()[0]
	for i in unit.models.size():
		var node: Node3D = (unit.models[i] as ModelInstance).node
		node.global_position = Vector3(x_in * INCH, node.global_position.y, 1.6 * i * INCH)
	await _t.runner.simulate_frames(5)
	return unit


## The last model, which stands nearest to the camera, goes `dx` inches with the mouse, through the screen: what lies over the
## table would stop it.
func _drag_with_the_mouse(unit: GameUnit, dx: float) -> void:
	var vp: Viewport = _t.main.get_viewport()
	var at: Vector3 = (unit.models.back() as ModelInstance).node.global_position + Vector3(0, 0.3 * INCH, 0)
	var cam := vp.get_camera_3d()
	var last := cam.unproject_position(at)
	Boot.motion_canvas(vp, last)
	Boot.click_canvas(vp, last, true)
	for i in 5:
		var to := cam.unproject_position(at + Vector3(dx * INCH * (i + 1) / 5.0, 0, 0))
		Boot.motion_canvas(vp, to, to - last)
		last = to
		await _t.runner.simulate_frames(2)
	Boot.click_canvas(vp, last, false)
	await get_tree().create_timer(0.3).timeout
	await _t.runner.simulate_frames(5)


## Loose models are asked for their move by a card that stands beside the table until it is answered. The drag stays free, and
## Enter and Esc go on working. Who must move back has no button to stay (GF / AoF Core Rules v3.6.1, Melee).
func test_a_card_asks_for_the_move(seat: String, system: String, hint: String, how: String, test_parameters := [
		["H", "gf", "consolidate", "Confirm place"], ["S", "gff", "consolidate", "Move for me"], ["O", "aof", "consolidate", "Stay"],
		["H", "aofs", "consolidate", "Enter"], ["H", "gf", "consolidate", "Esc"], ["S", "aof", "pullback", "Confirm place"],
		["O", "gff", "pullback", "Move for me"], ["H", "aofs", "pullback", "over"], ["O", "gf", "consolidate", "Enter"],
		["H", "gf", "step", "Confirm place"], ["O", "aof", "step", "Stay"], ["S", "gff", "step", "Esc"], ["H", "aofs", "strike", "Enter"]]) -> void:
	await _table(seat)
	if seat == "O":
		_t.main._set_chat_visible(true)   # as in every session with another player
	var squad := await _squad("Squad", system, 14.0 if seat == "O" else -14.0)   # on the right, or on the left
	var back := hint == "pullback"
	var step := hint in ["step", "strike"]   # of the unit's own rule
	var answer: Array = []
	var hints: Array = {"step": ["3", "step", "Hit & Run Fighter"], "strike": ["3", "step", "Hit & Run", "3"]}.get(hint, ["1.19" if back else "3", hint])
	(func() -> void: answer.append(await CoreActivation.pick_post_melee(_t.main, squad, hints))).call()
	await get_tree().create_timer(4.0, true, false, true).timeout   # longer than a notice stands
	assert_int(_cards().size()).override_failure_message("cards after four seconds").is_equal(1)
	if _cards().is_empty():
		return
	var card: Node = _cards()[0]
	var buttons := _buttons(card)
	assert_array(buttons.keys()).contains_exactly_in_any_order(["Confirm place", "Stay"] if step
		else ["Confirm place", "Move for me"] if back else ["Confirm place", "Move for me", "Stay"])
	var words := "\n".join(card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
	assert_str(words).contains("%s: Squad may step out of the melee." % hints[2] if step
		else 'Squad must move back to 1" from the enemy.' if back else "Squad destroyed the enemy unit.")
	assert_bool('End within 3" of an enemy to use Retreating Strike.' in words).is_equal(hint == "strike")
	assert_str(words).contains("Esc = Stay." if step else "Esc = Move for me.")
	assert_str(words).contains('up to 1.19"' if back else 'up to 3"')
	_card_is_beside(squad, 1.19 if back else 3.0)
	var from := _spots(squad)
	await _drag_with_the_mouse(squad, -1.0)
	assert_float(_moved(squad, from)[1]).override_failure_message("the card is in the way of the drag").is_equal_approx(1.0, 0.1)
	assert_array(answer).override_failure_message("the drag answered the question").is_empty()
	match how:
		"Enter": _t.runner.simulate_key_pressed(KEY_ENTER)
		"Esc": _t.runner.simulate_key_pressed(KEY_ESCAPE)
		"over": CoreActivation.reset_all(_t.main)   # a load, a cleared table: nobody asks any more
		_: await _click((buttons[how] as Button).get_global_rect().get_center())
	await _t.runner.simulate_frames(5)
	assert_int(answer.size()).override_failure_message("not answered").is_equal(1)
	assert_array(_cards()).override_failure_message("the card stands after the answer").is_empty()
	if seat == "O" and how == "Enter":
		assert_bool(_t.main._chat_input.has_focus()).override_failure_message("the chat has taken the answer").is_false()
		_t.runner.simulate_key_pressed(KEY_ENTER)
		await _t.runner.simulate_frames(5)
		assert_bool(_t.main._chat_input.has_focus()).override_failure_message("without a question Enter opens the chat").is_true()
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.begins_with("Consolidation: Squad moves automatically (")).size()).is_equal(1 if how in ["Move for me", "Esc"] and not step else 0)
	if step and how in ["Stay", "Esc"]:
		assert_str(str(answer[0])).is_equal("stay")
		assert_float(_moved(squad, from)[1]).override_failure_message("the unit does not stand where it was").is_equal_approx(0.0, 0.01)
		return
	if how in ["Move for me", "Esc", "over"]:
		assert_str(str(answer[0])).is_empty()
		return
	if how == "Stay":   # a list without a place
		assert_str(str(answer[0])).is_equal(";")
		return
	var x := float(str(answer[0]).get_slice(";", 1).get_slice(":", 1).get_slice(",", 0)) / INCH
	assert_float(x - from[1].x).override_failure_message(str(answer)).is_equal_approx(-1.0, 0.1)


## Shift+R (`group`) or R is held on `nodes`, and the mouse moves on.
func _hold_a_turn(nodes: Array, group: bool) -> void:
	_t.main.object_manager._deselect_all()
	for node: Node3D in nodes:
		_t.main.object_manager._add_to_selection(node)
	if group:
		_t.runner.simulate_key_press(KEY_SHIFT)
	_t.runner.simulate_key_press(KEY_R)
	await _frames(3)
	Boot.motion_canvas(_t.main.get_viewport(), Vector2(900, 300))
	await get_tree().create_timer(0.2).timeout


## Shift+R is still held when the player answers, and both keys come up while they write in the chat. The next turn is a new one: Shift+R turns
## the unit around its first figure, R turns every figure where it stands.
func test_the_turn_after_an_answer_is_a_new_one(group: bool, test_parameters := [[true], [false]]) -> void:
	await _table("O")
	_t.main._set_chat_visible(true)
	var squad := await _squad("Squad", "gf", -14.0)
	var nodes: Array = squad.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var answer: Array = []
	var ask := func() -> void: answer.append(await CoreActivation.pick_post_melee(_t.main, squad, ["3", "consolidate"]))
	ask.call()
	await _frames(5)
	await _hold_a_turn(nodes, true)
	assert_bool(_t.main.object_manager.turn_is_held()).override_failure_message("fixture: no turn is held").is_true()
	await _click((_buttons(_cards()[0])["Stay"] as Button).get_global_rect().get_center())
	await _frames(3)
	assert_int(answer.size()).override_failure_message("not answered").is_equal(1)
	_t.main._chat_input.grab_focus()
	_t.runner.simulate_key_release(KEY_R)
	_t.runner.simulate_key_release(KEY_SHIFT)
	await _frames(3)
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _frames(3)
	assert_bool(_t.main._chat_input.has_focus()).override_failure_message("fixture: still in the chat").is_false()
	_t.runner._last_input_event = null   # the runner gives every later key the Shift of the last one
	ask.call()
	await _frames(5)
	var stood: Array = nodes.map(func(n: Node3D) -> Transform3D: return n.global_transform)
	await _hold_a_turn(nodes, group)
	var went: float = (nodes[1] as Node3D).global_position.distance_to(stood[1].origin) / INCH
	var turned := absf(angle_difference(stood[1].basis.get_euler().y, (nodes[1] as Node3D).rotation.y))
	_t.runner.simulate_key_release(KEY_R)
	if group:
		_t.runner.simulate_key_release(KEY_SHIFT)
		assert_float(went).override_failure_message("Shift+R does nothing").is_greater(0.1)
	else:
		assert_float(turned).override_failure_message("R does nothing").is_greater(0.1)
		assert_float(went).override_failure_message("R turns the group").is_less(0.01)


## A question is over, and in the same moment the next one is open and its figure is in the player's hand. The end of the first takes only what
## was held for the first; the drag for the second goes on and is its answer.
func test_the_next_question_keeps_its_drag(by_reset: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H")
	var first := _t.unit("gf", 1, "First", 1, 1, -10.0, 0.0)
	var second := _t.unit("gf", 1, "Second", 1, 1, 10.0, 0.0)
	_figures([first, second])
	var om: Node3D = _t.main.object_manager
	var answers := {}
	var ask := func(unit: GameUnit) -> void: answers[unit] = await CoreActivation.pick_post_melee(_t.main, unit, ["3", "consolidate"])
	var hold := func(unit: GameUnit) -> void:
		var node: Node3D = (unit.models[0] as ModelInstance).node
		var at := node.global_position * Vector3(1, 0, 1)
		var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
		om._deselect_all()
		om._add_to_selection(node)
		om._start_dragging(cam.unproject_position(at))
		om._update_drag(cam.unproject_position(at + Vector3(2.0 * INCH, 0, 0)))
	var stood := {first: _spots(first), second: _spots(second)}
	ask.call(first)
	await _frames(5)
	hold.call(first)
	await _frames(3)
	assert_float(_moved(first, stood[first])[0]).override_failure_message("fixture: the first is not held").is_greater(1.5)
	if by_reset:
		CoreActivation.reset_all(_t.main)
	else:
		_t.main._close_own_questions()
	assert_float(_moved(first, stood[first])[0]).override_failure_message("what was held for the first question").is_equal_approx(0.0, 0.01)
	ask.call(second)
	hold.call(second)
	assert_bool(om._is_dragging).override_failure_message("fixture: the second is not held").is_true()
	await _frames(5)
	assert_str(str(answers.get(first))).is_empty()
	assert_bool(om._is_dragging).override_failure_message("the end of the first question lets go of the second one's figure").is_true()
	assert_float(_moved(second, stood[second])[0]).is_greater(1.5)
	CoreActivation.finish_replace_pick(true)
	await _frames(5)
	assert_bool(om._is_dragging).is_false()
	assert_float(float(str(answers.get(second)).get_slice(":", 1).get_slice(",", 0)) / INCH - stood[second][0].x).override_failure_message(str(answers)).is_equal_approx(2.0, 0.1)


## Two push questions in one frame: the first is cancelled and the second starts before the first wakes. The first answers skip
## once; the second keeps its rings and is still asked, answered by a real drop.
func test_the_next_push_question_keeps_its_rings() -> void:
	await _table("H")
	var first := _t.unit("gf", 1, "First", 1, 1, -10.0, 0.0)
	var second := _t.unit("gf", 1, "Second", 1, 1, 10.0, 0.0)
	var answers: Array = []
	var ask := func(target: GameUnit) -> void:
		answers.append([target, await CoreActivation.pick_push_spot(_t.main, target)])
	ask.call(first)
	var key: String = str(_t.main._solo_owner_cancel.keys().back())
	(_t.main._solo_owner_cancel[key] as Callable).call()
	ask.call(second)
	var rings: Array = (CoreActivation.push_pick.get("rings", []) as Array).duplicate()
	await _frames(5)
	var live := func() -> int:
		return rings.filter(func(r: Variant) -> bool: return is_instance_valid(r) and not (r as Node).is_queued_for_deletion()).size()
	var got := func(target: GameUnit) -> Array:
		return answers.filter(func(a: Array) -> bool: return a[0] == target).map(func(a: Array) -> String: return str(a[1]))
	assert_array(got.call(first)).override_failure_message(str(answers)).is_equal(["skip"])
	assert_bool(CoreActivation.push_pick.is_empty()).override_failure_message("the second question ended with the first: %s" % [answers]).is_false()
	assert_int(live.call()).override_failure_message("the first took the second's rings: %s" % [answers]).is_equal(rings.size())
	var node: Node3D = (second.get_alive_models()[0] as ModelInstance).node
	var from := node.global_position
	var to := from + Vector3(1.0 * INCH, 0, 0)
	node.global_position = to
	await SoloHarness.drop(_t.main, [{"node": node, "inches": 1.0, "from_raw": from,
		"path": PackedVector2Array([Vector2(from.x, from.z), Vector2(to.x, to.z)])}])
	await _frames(5)
	assert_array(got.call(second)).override_failure_message(str(answers)).is_equal(["0:%f,%f,%f" % [to.x, to.y, to.z]])
	assert_bool(CoreActivation.push_pick.is_empty()).override_failure_message("the answered second question still stands").is_true()
	assert_int(live.call()).override_failure_message("the second question left its rings").is_equal(0)


## R is still held when the player answers: the turn ends with the answer, whichever way it comes. Nothing turns afterwards, not when the
## mouse moves on and not when the key comes up.
func test_an_answer_ends_a_held_turn(how: String, group: bool, test_parameters := [["Confirm place", false], ["Stay", false], ["Move for me", false],
		["Enter", false], ["Esc", false], ["Confirm place", true], ["Stay", true], ["Move for me", true], ["Enter", true], ["Esc", true]]) -> void:
	await _table("H")
	var squad := await _squad("Squad", "gf", -14.0)
	var answer: Array = []
	(func() -> void: answer.append(await CoreActivation.pick_post_melee(_t.main, squad, ["3", "consolidate"]))).call()
	await _frames(5)
	await _drag_with_the_mouse(squad, -1.0)
	var nodes: Array = squad.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var figure: Node3D = nodes.back()
	var before := figure.global_transform
	await _hold_a_turn(nodes if group else [figure], group)
	assert_bool(_t.main.object_manager.turn_is_held()).override_failure_message("fixture: no turn is held").is_true()
	# A group turns around its first figure: the last one walks around that one and keeps its facing.
	var turned := figure.global_position.distance_to(before.origin) / INCH if group else absf(angle_difference(before.basis.get_euler().y, figure.rotation.y))
	assert_float(turned).override_failure_message("fixture: nothing turns").is_greater(0.1)
	match how:
		"Enter": _t.runner.simulate_key_pressed(KEY_ENTER)
		"Esc": _t.runner.simulate_key_pressed(KEY_ESCAPE)
		_: await _click((_buttons(_cards()[0])[how] as Button).get_global_rect().get_center())
	await _frames(3)
	assert_int(answer.size()).override_failure_message("not answered").is_equal(1)
	assert_bool(_t.main.object_manager.turn_is_held()).override_failure_message("the turn goes on after the answer").is_false()
	var stands: Array = nodes.map(func(n: Node3D) -> Transform3D: return n.global_transform)
	Boot.motion_canvas(_t.main.get_viewport(), Vector2(500, 900))
	await get_tree().create_timer(0.2).timeout
	_t.runner.simulate_key_release(KEY_R)
	if group:
		_t.runner.simulate_key_release(KEY_SHIFT)
	await _frames(5)
	for k in nodes.size():
		assert_bool((nodes[k] as Node3D).global_transform.is_equal_approx(stands[k])).override_failure_message("figure %d moved or turned after the answer" % k).is_true()


## A figure that was just let go is still on its way down when the answer comes. It stands where the fight has left it at once, and no later
## frame takes its height away. The figures stand two inches above the table here, and are let go over the table.
func test_an_answer_ends_the_lowering(how: String, test_parameters := [["Stay"], ["Enter"], ["Esc"]]) -> void:
	await _table("H")
	var squad := await _squad("Squad", "gf", -14.0)
	var figure: Node3D = (squad.models.back() as ModelInstance).node
	figure.global_position.y = 2.0 * INCH
	var stood := figure.global_position
	var answer: Array = []
	(func() -> void: answer.append(await CoreActivation.pick_post_melee(_t.main, squad, ["3", "consolidate"]))).call()
	await _frames(5)
	await _drag([squad.models.back()], -1.0, 0.0, false)
	assert_bool((figure.get_meta("drop_tween") as Tween).is_running()).override_failure_message("fixture: nothing is lowered").is_true()
	match how:
		"Enter": _t.runner.simulate_key_pressed(KEY_ENTER)
		"Esc": _t.runner.simulate_key_pressed(KEY_ESCAPE)
		_: await _click((_buttons(_cards()[0])[how] as Button).get_global_rect().get_center())
	await _frames(3)
	assert_int(answer.size()).override_failure_message("not answered").is_equal(1)
	assert_vector(figure.global_position).override_failure_message("at once: %s, not %s" % [figure.global_position, stood]).is_equal_approx(stood, Vector3.ONE * 0.0001)
	await get_tree().create_timer(0.3).timeout
	assert_vector(figure.global_position).override_failure_message("later: %s, not %s" % [figure.global_position, stood]).is_equal_approx(stood, Vector3.ONE * 0.0001)


## The camera is turned and close, and it turns and moves on while the card stands: no place the unit may reach is ever under the card.
func test_the_card_stays_clear_of_the_move_for_every_camera(yaw: float, test_parameters := [[0.0], [45.0], [-30.0]]) -> void:
	await _table("H")
	var squad := await _squad("Squad", "gf", -4.0)
	var pivot: Node3D = _t.main.camera_pivot
	var middle: Vector3 = (squad.models[0] as ModelInstance).node.global_position
	pivot._yaw = yaw
	var far := 3.0
	while far > 0.2 and _on_screen(squad, 3.0).size.x < 850.0:   # as close as one side of the screen still holds the card
		far *= 0.95
		pivot.frame_view(middle, far)
		await _frames(2)
	assert_float(_on_screen(squad, 3.0).size.x).override_failure_message("fixture: the camera is not close").is_between(850.0, 1000.0)
	(func() -> void: await CoreActivation.pick_post_melee(_t.main, squad, ["3", "consolidate"])).call()
	await _frames(5)
	_card_is_beside(squad, 3.0)
	for way: Vector3 in [Vector3(4, 0, 0), Vector3(-4, 0, 0), Vector3(0, 0, 3)]:
		pivot._yaw += 40.0
		pivot.frame_view(middle + way * INCH, far * 1.3)
		await _frames(5)
		_card_is_beside(squad, 3.0)


## The core takes the button that stays for an answer, also after a drag: the unit stands where the fight left it, and nobody asks again.
## The unit is selected while it is asked, so its unit card opens on the right, where the question stands. The question makes room:
## it stands between that card and the move, or, when the camera is `near` and that gap too narrow, on the other side of the move.
func test_the_card_stays_clear_of_the_open_unit_card(near: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H")
	var squad := await _squad("Squad", "gf", -4.0, 9)
	var middle: Vector3 = (squad.models[0] as ModelInstance).node.global_position
	var far := 3.0
	while near and far > 0.2 and _on_screen(squad, 3.0).size.x < 300.0:
		far *= 0.95
		_t.main.camera_pivot.frame_view(middle, far)
		await _frames(2)
	(func() -> void: await CoreActivation.pick_post_melee(_t.main, squad, ["3", "consolidate"])).call()
	await _frames(5)
	var on := _question()
	assert_bool(on.position.x >= _on_screen(squad, 3.0).end.x).override_failure_message("fixture: the question is not on the right").is_true()
	_t.main.object_manager._deselect_all()
	_t.main.object_manager._add_to_selection((squad.models[0] as ModelInstance).node)
	await get_tree().create_timer(1.5).timeout   # the unit card glides to its place
	await _frames(5)
	var open: Rect2 = _t.main.unit_dock.presented_rect()
	assert_bool(open.intersects(on)).override_failure_message("fixture: the unit card does not reach the question").is_true()
	assert_bool(open.intersects(_question())).override_failure_message("the question lies over the unit card: %s, %s" % [_question(), open]).is_false()
	_card_is_beside(squad, 3.0)


func test_the_unit_stays_after_the_kill(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _table(seat)
	SoloHarness.instant(_t.main, false)
	var foe := _t.unit("gf", 2, "Line", 1, 1, 0.0, 0.0, BLADE)
	_t.unit("gf", 2, "Far", 1, 1, 16.0, 16.0)
	var att := _t.unit("gf", 1, "Lone", 1, 12, 6.0, 0.0, {"name": "Axes", "range_in": 0, "attacks": 12, "count": 1, "rules": []})
	att.unit_properties["quality"] = 2   # twelve dice at 4+ against 4+ leave the enemy standing once in thirty fights
	foe.unit_properties["defense"] = 6
	_figures([foe, att])
	assert_bool(await _t.start(att)).is_true()
	await _t.walk(att, -6.0 + 1.26, 0.0, ObjectManager.MovementCap.CHARGE)
	_t.main.seed_tray_rng(5)
	await _t.aim(att, foe, true)
	var deadline := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < deadline and CoreActivation.replace_pick.is_empty():
		_t.press_button("Strike back")
		await get_tree().process_frame
	await _t.runner.simulate_frames(5)
	assert_int(_cards().size()).override_failure_message("no card: %s" % [_t.lines.slice(-8)]).is_equal(1)
	if _cards().is_empty():
		return
	assert_array(_buttons(_cards()[0]).keys()).override_failure_message("fixture: the enemy stands: %s" % [_t.lines.slice(-8)]).contains(["Stay"])
	var from := _spots(att)
	var lone: Node3D = att.models[0].node
	var faced := lone.rotation.y
	await _drag([att.models[0]], 2.0)
	assert_float(_moved(att, from)[0]).override_failure_message("fixture: not dragged").is_greater(1.5)
	assert_float(absf(angle_difference(faced, lone.rotation.y))).override_failure_message("fixture: the drag has not turned it").is_greater(0.05)
	await _click((_buttons(_cards()[0])["Stay"] as Button).get_global_rect().get_center())
	await _t.runner.simulate_frames(60)
	assert_array(_cards()).override_failure_message("asked again: %s" % [_t.lines.slice(-6)]).is_empty()
	assert_bool(CoreActivation.replace_pick.is_empty()).is_true()
	assert_float(_moved(att, from)[0]).override_failure_message(str(_t.lines.slice(-6))).is_equal_approx(0.0, 0.02)
	assert_float(absf(angle_difference(faced, lone.rotation.y))).override_failure_message("it faces the way of the drag").is_equal_approx(0.0, 0.001)
	assert_int(_t.count("Consolidation: Lone holds its ground")).override_failure_message(str(_t.lines.slice(-6))).is_equal(1)


## A lone model charges a squad; the squad piles in beside it, so the way back is longer than 1". The charger's player
## drags it and presses Enter: the core takes the answer.
func test_the_lone_charger_drags_its_own_way_back_after_the_pile_in(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _table(seat)
	SoloHarness.instant(_t.main, false)   # the players' own answers, not the automatic ones
	var foe := _t.unit("gf", 2, "Line", 3, 6, 0.0, 0.0, BLADE)
	var att := _t.unit("gf", 1, "Lone", 1, 12, 6.0, 1.2, BLADE)
	_figures([foe, att])
	assert_bool(await _t.start(att)).is_true()
	await _t.walk(att, -6.0 + 1.26, 0.0, ObjectManager.MovementCap.CHARGE)
	_t.main.seed_tray_rng(5)
	await _t.aim(att, foe, true)
	var deadline := Time.get_ticks_msec() + 60000   # the dice roll in real time
	while Time.get_ticks_msec() < deadline:
		if not CoreActivation.replace_pick.is_empty():
			break
		for b in _t.main.find_children("*", "Button", true, false):
			if (b as Button).is_visible_in_tree() and (b as Button).text == "Strike back":
				(b as Button).pressed.emit()
		SoloHarness.wound_pick(_t.main)   # a save failed: the wound needs its model
		await get_tree().process_frame
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("no pull-back asked: %s" % [_t.lines.slice(-8)]).is_false()
	var band := float(CoreActivation.replace_pick.get("band", 0.0))
	assert_float(band).override_failure_message("the pile-in must ask for more than 1\": %s" % [_spots(foe)]).is_greater(1.05)
	var from := _spots(att)
	var said: int = _t.lines.size()
	var way := _way_clear(from[0], _spots(foe), band) * 3.0   # a long drag the way the player would leave
	await _drag(att.get_alive_models(), way.x, way.y)
	assert_float(_moved(att, from)[0]).override_failure_message("asked %.2f\"" % band).is_equal_approx(band, 0.01)
	CoreActivation.finish_replace_pick(true)
	await _t.runner.simulate_frames(60)
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("asked again: %s" % [_t.lines.slice(said)]).is_true()
	assert_float(_moved(att, from)[0]).is_equal_approx(band, 0.01)
