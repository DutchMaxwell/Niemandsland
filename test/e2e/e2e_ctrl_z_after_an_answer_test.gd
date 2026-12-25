extends GdUnitTestSuite
## Ctrl+Z takes back a drag nobody has confirmed yet. What the game has taken as an answer stands, and so does what was set up
## before play began: a take-back that only moves the figures leaves the table and the rules core in two places.
## GF / AoF Core Rules v3.6.1 (setting up, activation), Firefight / Skirmish (push), the army books' placing rules.
## Seats: H = two players at one table, S = against the computer, O = online, this table is player 1.
## Real: main.tscn, the object manager's drag, the key through the viewport, the core's questions; online the
## NetworkManager with its transport swapped.

const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
const INCH := 0.0254
const GUN := {"name": "Carbine", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const PUSH_SEED := 9   # the shot hits, the target fails its morale test, the push succeeds

var _t: SkirmishTable


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null


func _table(seat: String, phase := OPRArmyManager.GamePhase.PLAYING) -> void:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.seat_guest(30.0)
		_t.main.object_manager._network_manager = _t.net
	if phase != OPRArmyManager.GamePhase.PLAYING:
		await _t.table_feet(Vector2(4, 4))
		_t.main.opr_army_manager.set_game_phase(phase)


func _key(code: int, ctrl := false) -> void:
	var k := InputEventKey.new()
	k.keycode = code
	k.ctrl_pressed = ctrl
	k.pressed = true
	_t.main.get_viewport().push_input(k)
	await _t.runner.simulate_frames(5)


## The spots of `u`'s models in inches.
func _at(u: GameUnit) -> Array:
	return u.get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return (Vector2(m.node.global_position.x, m.node.global_position.z) / INCH).snapped(Vector2(0.1, 0.1)))


## A real drag of `models` by (dx, dz) inches: grab, move, release.
func _drag(models: Array, dx: float, dz := 0.0) -> void:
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
	await get_tree().create_timer(0.3).timeout   # the drop settles, and the next drag has its own stamp
	await _t.runner.simulate_frames(10)


## Ctrl+Z finds nothing of `u` to take back: the figures stay, and no line says otherwise.
func _nothing_back(u: GameUnit, when: String) -> void:
	var before := _at(u)
	var said := _t.count("%s takes back" % u.get_name())
	await _key(KEY_Z, true)
	assert_array(_at(u)).override_failure_message("%s: Ctrl+Z moved %s to %s" % [when, before, _at(u)]).is_equal(before)
	assert_int(_t.count("%s takes back" % u.get_name())).override_failure_message("%s: %s" % [when, _t.lines.slice(-3)]).is_equal(said)


## Before the answer the drag comes back, once, and is made again.
func _comes_back(u: GameUnit, models: Array, dx: float, dz := 0.0) -> void:
	var start := _at(u)
	await _drag(models, dx, dz)
	var dragged := _at(u)
	assert_array(dragged).override_failure_message("the drag did not land").is_not_equal(start)
	await _key(KEY_Z, true)
	assert_array(_at(u)).override_failure_message("before the answer Ctrl+Z gives the drag back").is_equal(start)
	await _drag(models, dx, dz)
	assert_array(_at(u)).is_equal(dragged)


## Closes every open card and gives it the frames it still takes the keys for.
func _close_cards(yes := true) -> void:
	for i in 4:
		await _t.runner.simulate_frames(30)
		for c in _t.main.find_children("*", "PromptCard", true, false):
			(c as PromptCard).resolve(yes)


## The spell that moves an enemy unit: the caster's player drags one model, the whole unit goes. The partner rolls its test.
func test_a_moved_enemy_unit_stays_whole(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat)
	var foe := _t.unit("gf", 2, "Foe", 3, 3, 0.0, 0.0)
	foe.unit_properties["quality"] = 6
	var caster := _t.unit("gf", 1, "Seer", 1, 3, 10.0, 6.0, GUN, ["Caster(3)"])
	caster.unit_properties["faction_folder"] = "soul_snatcher_cults"
	await _t.runner.simulate_frames(5)
	var spell: Dictionary = SpellsRegistry.spells_for_unit(caster).filter(func(s: Dictionary) -> bool: return s["name"] == "Deep Hypnosis")[0]
	caster.casts_current = int(spell["threshold"])
	seed(7)
	_t.main.seed_tray_rng(1)
	assert_bool(await _t.start(caster)).is_true()
	_t.main.battle_log.entry_added.connect(func(e: Dictionary) -> void:
		if str(e["text"]).contains("forces a morale test"):
			SoloHarness.instant(_t.main, false))   # from here the table asks its player
	var done := [false]
	(func() -> void:
		await SoloHarness.cast(_t.main, caster, spell, [foe])
		done[0] = true).call()
	var asked := false
	var rolled := {}
	var until := Time.get_ticks_msec() + 25000
	while not done[0] and Time.get_ticks_msec() < until:
		for f: Dictionary in _t.net.wire.duplicate() if _t.net != null else []:
			if str(f["t"]) == "request_roll" and not rolled.has(int(f["p"]["req"])):
				rolled[int(f["p"]["req"])] = true
				_t.answer_owner(int(f["p"]["req"]), range(int(f["p"].get("count", 1))).map(func(_i: int) -> int: return 1))
		if not CoreActivation.push_pick.is_empty() and not asked:
			asked = true
			await _drag([foe.get_alive_models()[0]], -3.0)
		await get_tree().process_frame
	SoloHarness.instant(_t.main)
	await _t.runner.simulate_frames(30)
	assert_bool(asked and done[0]).override_failure_message("asked %s done %s: %s" % [asked, done[0], _t.lines.slice(-4)]).is_true()
	assert_array(_at(foe).map(func(p: Vector2) -> float: return p.x)).is_equal([-3.0, -3.0, -3.0])
	await _nothing_back(foe, "the unit was moved")
	await _t.end(caster)
	await _t.runner.simulate_frames(20)
	assert_array(_at(foe).map(func(p: Vector2) -> float: return p.x)).is_equal([-3.0, -3.0, -3.0])


## A push at one table: the pushed model's spot stands while the others are placed; a placing still comes back before Enter.
func test_a_pushed_model_stands_while_the_rest_is_placed() -> void:
	await _table("H")
	var a := _t.unit("gff", 1, "Gunners", 1, 1, -12.0, 0.0, {"name": "Rifle", "range_in": 24, "attacks": 4, "count": 1, "rules": []})
	a.unit_properties["quality"] = 2
	var target := _t.unit("gff", 2, "Target", 6, 1, 0.0, 0.0)
	target.unit_properties.merge({"quality": 6, "defense": 6}, true)
	await _t.runner.simulate_frames(5)
	assert_bool(await _t.start(a)).is_true()
	_t.main.seed_tray_rng(PUSH_SEED)
	var pushing := [false]
	_t.main.battle_log.entry_added.connect(func(e: Dictionary) -> void:
		if str(e["text"]).contains("fails morale") or (pushing[0] and str(e["text"]).begins_with("P1: ")):
			SoloHarness.instant(_t.main, false))
	var placed := {}   # filled by the placing: where it left the unit
	(func() -> void: await _t.aim(a, target)).call()
	var spot := false
	var until := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < until and _t.count("Push: Gunners") == 0:
		for c in _t.main.find_children("*", "PromptCard", false, false):
			if str((c as PromptCard).title) == "Push?" and not pushing[0]:
				pushing[0] = true
				SoloHarness.instant(_t.main, true)
			(c as PromptCard).resolve(true)
		if not CoreActivation.push_pick.is_empty() and not spot:
			spot = true
			await _drag([target.get_alive_models()[0]], 1.9)
		if not CoreActivation.replace_pick.is_empty() and placed.is_empty():
			await _t.runner.simulate_frames(30)   # the card takes the keys until it is gone
			await _nothing_back(target, "the pushed model's spot is taken")
			var alive := target.get_alive_models()
			await _comes_back(target, [alive[1]], 1.6, -0.1)
			await _drag([alive[2]], 2.9, -1.8)
			placed["at"] = _at(target)
			await _key(KEY_ENTER)
			assert_dict(CoreActivation.replace_pick).override_failure_message("Enter was refused: %s" % _t.toast_text()).is_empty()
		await _t.runner.simulate_frames(1)
	await _t.runner.simulate_frames(20)
	assert_array(_at(target)).override_failure_message("%s" % [_t.lines.slice(-4)]).is_equal(placed.get("at"))
	await _nothing_back(target, "the others are placed")


## Online both players answer a push by a drag, each on their own machine: the spot, and the owner's placing of the rest
## (Enter, or Esc after one model: the core places them).
func test_a_push_online_stands_on_both_machines(who: String, by: int, test_parameters := [
		["attacker", KEY_NONE], ["owner", KEY_ENTER], ["owner", KEY_ESCAPE]]) -> void:
	await _table("O")
	var mine := _t.unit("gff", 1, "Mine", 2, 1, -8.0, 0.0)
	var theirs := _t.unit("gff", 2, "Theirs", 2, 1, 8.0, 0.0)
	SoloHarness.instant(_t.main, false)
	await _t.runner.simulate_frames(5)
	var moved := theirs if who == "attacker" else mine
	if who == "attacker":
		(func() -> void: await SoloHarness.owner_choice(_t.main, mine, "push_to:%s:%s" % [mine.unit_id, theirs.unit_id], ["skip"], {})).call()
		await _t.runner.simulate_frames(3)
		assert_dict(CoreActivation.push_pick).is_not_empty()
		await _drag([theirs.get_alive_models()[0]], 1.9)
	else:
		var ask := {"choice": {"id": "push_replace:%s" % mine.unit_id, "options": ["pushed:0"]}}
		(func() -> void: await OwnerResendHarness.new(_t.main).owner_receives({"req": 7, "unit": mine.unit_id, "ask": ask}, 2)).call()
		await _t.runner.simulate_frames(3)
		await _close_cards()
		await _comes_back(mine, [mine.get_alive_models()[1]], 1.4, -0.6)
		await _key(by)
	await _t.runner.simulate_frames(5)
	assert_dict(CoreActivation.push_pick).is_empty()
	assert_dict(CoreActivation.replace_pick).override_failure_message("Enter was refused: %s" % _t.toast_text()).is_empty()
	await _nothing_back(moved, "the %s has answered" % who)


## The last unit set up from the tray: the drag comes back before Start; once the battle runs it stays on the table.
func test_the_last_set_up_stands_once_the_battle_runs(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, OPRArmyManager.GamePhase.DEPLOYMENT)
	var u := _t.unit("gf", 1, "Mine", 1, 1, -32.0, -18.0)
	_t.unit("gf", 1, "Second", 1, 1, 0.0, -20.0)
	_t.unit("gf", 2, "Theirs", 1, 1, 10.0, 18.0)
	await _t.runner.simulate_frames(5)
	await _comes_back(u, u.models, 28.0)
	if seat == "O":
		_t.main.opr_army_manager.start_game()   # both players are ready
	else:
		await _t.press_start()
	await _close_cards()
	assert_int(_t.main.opr_army_manager.game_phase).override_failure_message(_t.toast_text()).is_equal(OPRArmyManager.GamePhase.PLAYING)
	await _nothing_back(u, "the battle runs")


## Against the computer the player hands over unit by unit: the unit just handed over stands, the next one still comes back.
func test_a_unit_handed_over_stands() -> void:
	await _table("S", OPRArmyManager.GamePhase.DEPLOYMENT)
	var one := _t.unit("gff", 1, "First", 1, 1, -34.0, -20.0)
	var two := _t.unit("gff", 1, "Second", 1, 1, -34.0, -16.0)
	_t.main_phase([_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 18.0)])
	await _t.runner.simulate_frames(5)
	await _comes_back(one, one.models, 30.0)
	assert_bool(await _t.deploy_done(one)).is_true()
	await _nothing_back(one, "the unit is handed over")
	await _comes_back(two, two.models, 30.0)


## The unit taken off the table and deployed again: Start (Ready online) takes the answer.
func test_a_redeployed_unit_stands(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _table(seat)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var carrier := _t.unit("gff", 1, "Carrier", 1, 1, -12.0, 0.0, {}, ["Re-Deployment"])
	var friend := _t.unit("gff", 1, "Friend", 1, 1, -12.0, 8.0)
	_t.unit("gff", 2, "Enemy", 1, 1, 12.0, 0.0)
	for u: GameUnit in [carrier, friend]:
		u.unit_properties["faction_folder"] = "battle_brothers"
	SoloHarness.instant(_t.main, false)
	await _t.runner.simulate_frames(5)
	await _t.press_start()
	await _close_cards()
	await _comes_back(friend, friend.models, 6.0)
	await _t.press_start()
	assert_int(_t.count("Re-Deployment: P1 removes Friend")).override_failure_message("%s" % [_t.lines.slice(-3)]).is_equal(1)
	await _close_cards(false)
	await _nothing_back(friend, "the redeployed unit is handed over")


## Aboard is aboard: the unit does not stand on the table again. Another unit of the same drag keeps its take-back.
func test_a_unit_that_went_aboard_stays_aboard() -> void:
	await _table("H", OPRArmyManager.GamePhase.DEPLOYMENT)
	var tray := Node3D.new()
	_t.main.add_child(tray)
	_t.main.opr_army_manager.army_trays[1] = tray
	var squad := _t.unit("gf", 1, "Squad", 1, 1, -14.0, -14.0)
	var other := _t.unit("gf", 1, "Other", 1, 1, -14.0, -18.0)
	var truck := _t.unit("gf", 1, "Truck", 1, 6, -4.0, -14.0, {}, ["Transport(11)"])
	await _t.runner.simulate_frames(5)
	var start := _at(other)
	await _drag(squad.models + other.models, 6.0)
	_t.main.radial_menu_controller._embark_unit({"game_unit": squad, "embark_target": truck})
	await _t.runner.simulate_frames(5)
	assert_object(_t.main.opr_army_manager.transport_of(squad)).is_same(truck)
	assert_array(_at(other)).is_not_equal(start)
	await _nothing_back(squad, "the unit is aboard")
	assert_array(_at(other)).override_failure_message("the other unit of the drag comes back").is_equal(start)


## A landing asked before a shot (Teleport) confirms nothing yet: the attack is cancelled, and the walk still comes back.
func test_a_cancelled_shot_after_a_landing_keeps_the_take_back(seat: String, how: String, test_parameters := [
		["H", "skip"], ["H", "land"], ["S", "skip"]]) -> void:
	await _table(seat)
	var u := _t.unit("gff", 1, "Scout", 1, 1, 0.0, 0.0, GUN, ["Teleport"])
	u.unit_properties["faction_folder"] = "wormhole_daemons_of_change"
	_t.unit("gff", 2, "Guard", 1, 1, 14.0, 0.0)
	await _t.runner.simulate_frames(5)
	assert_bool(await _t.start(u)).is_true()
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	var start := _at(u)
	await _drag(u.models, 3.0)
	assert_array(_at(u)).is_not_equal(start)
	(func() -> void: await _t.main.solo_begin_targeting(u, false)).call()
	await _t.runner.simulate_frames(5)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("no landing was asked: %s" % [_t.lines.slice(-3)]).is_true()
	await _nothing_back(u, "the landing is asked")
	if how == "land":
		var ghost := _t.main.get_node("TeleportLanding") as PlacementGhost
		ghost._cursor += Vector3(2.0 * INCH, 0, 0)
		ghost._finish(ghost.is_valid_now())
	else:
		SoloHarness.press_deploy_ui_button(_t.main, "Skip")
	await _t.runner.simulate_frames(5)
	await _key(KEY_ESCAPE)
	await _key(KEY_Z, true)
	assert_array(_at(u)).override_failure_message("nothing was shot, the walk comes back: %s" % [_t.lines.slice(-3)]).is_equal(start)


## The landing asked at the End of an activation (Ethereal): Ctrl+Z waits for it, and the End holds the walk.
func test_the_walk_before_a_landing_stands(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _table(seat)
	var u := _t.unit("aof", 1, "Phantoms", 1, 1, -20.0, 0.0)
	u.unit_properties.merge({"faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	_t.unit("aof", 2, "Corsairs", 3, 1, 20.0, 0.0)
	await _t.runner.simulate_frames(5)
	SoloHarness.press_deploy_ui_button.call_deferred(_t.main, "Later")
	assert_bool(await _t.start(u)).is_true()
	await _t.runner.simulate_frames(2)
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_RUSH)
	await _comes_back(u, u.models, 5.0)
	(func() -> void: await _t.end(u)).call()
	for i in 200:
		await get_tree().process_frame
		if _t.main.has_node("TeleportLanding"):
			break
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("no landing was asked: %s" % [_t.lines.slice(-3)]).is_true()
	await _nothing_back(u, "the landing is asked")
	SoloHarness.press_deploy_ui_button(_t.main, "Skip")
	await _t.runner.simulate_frames(20)
	await _nothing_back(u, "the landing is answered")


## A question that places nothing leaves the walk of this activation alone, at one table and when the partner answers it.
func test_a_card_that_places_nothing_keeps_the_take_back(seat: String, whose: int, test_parameters := [["H", 1], ["S", 1], ["O", 2]]) -> void:
	await _table(seat)
	var u := _t.unit("gf", 1, "Mine", 1, 1, 0.0, 0.0)
	var foe := _t.unit("gf", 2, "Theirs", 1, 1, 12.0, 0.0)
	await _t.runner.simulate_frames(5)
	assert_bool(await _t.start(u)).is_true()
	var start := _at(u)
	await _drag(u.models, 4.0)
	SoloHarness.instant(_t.main, false)
	var asked := u if whose == 1 else foe
	var answer := []
	(func() -> void: answer.append(await SoloHarness.owner_choice(_t.main, asked, "reckless_piercing:%s" % asked.unit_id, ["roll", "skip"], {}))).call()
	if whose == 2:
		await _t.runner.simulate_frames(5)
		for f: Dictionary in _t.net.wire.duplicate():
			if str(f["t"]) == "request_roll":
				_t.answer_owner(int(f["p"]["req"]), ["roll"])
	await _close_cards()
	assert_array(answer).is_equal(["roll"])
	assert_array(_at(u)).is_not_equal(start)
	await _key(KEY_Z, true)
	assert_array(_at(u)).override_failure_message("%s: the walk no longer comes back" % [_t.lines.slice(-3)]).is_equal(start)
