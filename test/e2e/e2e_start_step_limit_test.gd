extends GdUnitTestSuite
## The inches rolled at the start of an activation are a move of their own (army books v3.6.1, Bounding), so Difficult terrain limits
## what comes after them to 6" for itself (Core Rules v3.6.1). One drag: the ruler stops where the drop check would refuse.
## Real: main.tscn, the terrain overlay, the card's Activate with its roll, the drag, the core's answer.

const INCH := 0.0254
const NEW := 260
const START := -10.0

var _t: SkirmishTable
var _was_enforced: bool
var _said := ""
var _cap := 0.0


func before_test() -> void:
	_was_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _was_enforced
	if _t != null:
		_t.teardown()
	_t = null


func _forest(xs: Array) -> void:
	var o: Node3D = _t.main.terrain_overlay
	for x: float in xs:
		for z: float in [-1.5, 1.5]:
			o.grid_cells[o.world_to_cell(Vector3(x * INCH, 0.0, z * INCH))] = TerrainRules.TerrainType.FOREST
	_t.main.object_manager.movement_capped.connect(func(_walked: float, cap: float, _dry: bool, why: String) -> void:
		_said = why
		_cap = cap)


func _x(m: ModelInstance) -> float:
	return m.node.global_position.x / INCH - START


## A unit that rolled its inches Rushes 18" along x with `wood` in its way (the 3" squares around these x). Answers what it rolled and
## how far it went.
func _rush(seat: String, sys: String, faction: String, wood: Array, epoch: int, rules: Array = ["Bounding"]) -> Array:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	var u := _t.unit(sys, 1, "Runner", 1, 3, START, 0.0, {}, rules)
	u.unit_properties["faction_folder"] = faction
	_t.unit(sys, 2, "Foe", 1, 3, 0.0, 20.0)
	(u.models[0] as ModelInstance).node.add_to_group("miniature")
	_forest(wood)
	assert_bool(await _t.start(u)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	var rolled := CoreActivation.rolled_inches(u)
	assert_bool(rolled > 0.0).override_failure_message("fixture: nothing rolled: %s" % [_t.lines]).is_equal(rules.has("Bounding"))
	await _t.walk(u, 18.0, 0.0, CoreActivation.CAP_RUSH)
	return [rolled, _x(u.models[0])]


func test_the_rolled_inches_come_on_top_of_the_six(seat: String, sys: String, faction: String, test_parameters := [
	["S", "gff", "human_inquisition"], ["H", "gff", "human_inquisition"], ["O", "gff", "human_inquisition"], ["H", "aof", "goblins"]]) -> void:
	var went := await _rush(seat, sys, faction, [-4.5, -1.5, 1.5], NEW)
	assert_float(went[1]).override_failure_message("rolled %s: %s" % [went[0], _t.lines]).is_equal_approx(6.0 + went[0], 0.06)
	assert_float(_cap).is_equal_approx(6.0 + went[0], 0.01)
	assert_str(_said).is_equal("Difficult terrain: 0.0\" left")


## Rush towards a wood: the clear approach is legal under Rush (limit 12), in one motion and in two drags; the core keeps
## the clear beginning and the table neither clamps it nor reports the refused probe's 6.
func test_rush_towards_a_wood_keeps_the_clear_approach() -> void:
	for two_drags: bool in [false, true]:
		_t = await SkirmishTable.boot(self, "H")
		_t.need_epoch(NEW)
		var u := _t.unit("gff", 1, "Runner", 1, 3, START, 0.0, {})
		_t.unit("gff", 2, "Foe", 1, 3, 0.0, 20.0)
		(u.models[0] as ModelInstance).node.add_to_group("miniature")
		_forest([1.5, 4.5])
		assert_bool(await _t.start(u)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
		var model: ModelInstance = u.models[0]
		if two_drags:
			await _t.walk(u, 2.0, 0.0, CoreActivation.CAP_RUSH)
			assert_float(_x(model)).override_failure_message("first drag: %s" % [_t.lines]).is_equal_approx(2.0, 0.06)
			await _t.walk(u, 9.0, 0.0, CoreActivation.CAP_RUSH)
			assert_float(_x(model)).override_failure_message("second drag: %s" % [_t.lines]).is_equal_approx(9.37, 0.06)
			assert_str(_t.main.distance_label.text).override_failure_message("second drag shows: %s" % [_t.main.distance_label.text]).starts_with('7.4"')
		else:
			await _t.walk(u, 11.0, 0.0, CoreActivation.CAP_RUSH)
			assert_float(_x(model)).override_failure_message("one motion: %s" % [_t.lines]).is_equal_approx(9.37, 0.06)
			assert_str(_t.main.distance_label.text).override_failure_message("one motion shows: %s" % [_t.main.distance_label.text]).starts_with('9.4"')
		assert_float(_cap).override_failure_message("cap: %s" % [_t.lines]).is_equal_approx(12.0 if not two_drags else 10.0, 0.01)
		var recorded: float = _t.main.move_trails.ledger.travel_inches(1, u.unit_id, int(model.node.get_meta("network_id")))
		assert_float(recorded).override_failure_message("ledger records: %s" % [_t.lines]).is_equal_approx(9.37, 0.08)
		_t.teardown()
		_t = null


## The core's 0.01" trail tolerance: an answer whose used is 1e-7" over its limit still reads as nothing left.
func test_a_used_a_hair_over_the_limit_reads_nothing_left() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var squad := _t.unit("gff", 1, "Runner", 1, 3, START, 0.0, {})
	var model: ModelInstance = squad.models[0]
	var om: ObjectManager = _t.main.object_manager
	om._drag_start_positions[model.node] = model.node.global_position
	var answer := {"why": "difficult", "used": 8.0000001, "limit": 8.0,
		"model": {"unit": squad.unit_id, "index": 0}}
	assert_str(om._drag_price_reason(squad, answer)).is_equal("Difficult terrain: 0.0\" left")
	om._drag_start_positions.clear()


func test_an_older_game_keeps_the_six() -> void:
	var went := await _rush("H", "gff", "human_inquisition", [-4.5, -1.5, 1.5], NEW - 1)
	assert_float(went[1]).override_failure_message("rolled %s: %s" % [went[0], _t.lines]).is_equal_approx(6.0, 0.06)
	assert_float(_cap).is_equal_approx(6.0, 0.01)


## It starts in the wood and has left it when the roll is used up: the Rush after it is free.
func test_a_wood_left_with_the_roll_limits_nothing() -> void:
	var went := await _rush("H", "gff", "human_inquisition", [-10.5], NEW)
	assert_float(went[1]).override_failure_message("rolled %s: %s" % [went[0], _t.lines]).is_equal_approx(12.0 + went[0], 0.06)


func test_a_unit_without_a_roll_keeps_the_six() -> void:
	var went := await _rush("H", "gff", "human_inquisition", [-4.5, -1.5, 1.5], NEW, [])
	assert_float(went[1]).override_failure_message("%s" % [_t.lines]).is_equal_approx(6.0, 0.06)


## A Charge by hand through the wood at an enemy 7.9" away, half an inch of it left for the last step into contact. The smallest roll is
## 2", so the enemy is in reach whatever is rolled; without the roll nobody goes further than 6". The gate of the automatic Charge agrees.
func test_a_charge_has_six_inches_after_the_roll(seat: String, epoch: int, fights: bool, test_parameters := [
	["S", NEW, true], ["H", NEW, true], ["O", NEW, true], ["H", NEW - 1, false]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	if seat == "O":
		_t.seat_guest(20.0)
	_t.main.opr_army_manager.current_round = 2
	var u := _t.unit("gff", 1, "Runner", 1, 3, START, 0.0, {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}, ["Bounding"])
	u.unit_properties["faction_folder"] = "human_inquisition"
	var foe := _t.unit("gff", 2, "Foe", 1, 3, START + 7.9 + 1.26, 0.0)
	(u.models[0] as ModelInstance).node.add_to_group("miniature")
	_forest([-7.5, -4.5, -1.5, 1.5])
	assert_bool(await _t.start(u)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	assert_bool(CoreActivation.rolled_inches(u) >= 2.0).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	var gate := CoreActivation.charge_gate(_t.main.solo_controller, u, foe, 12.0 + CoreActivation.rolled_inches(u), 7.9)
	assert_bool(bool(gate.get("difficult", false))).override_failure_message("the gate: %s" % [gate]).is_equal(not fights)
	await _t.walk(u, 7.4, 0.0, CoreActivation.CAP_CHARGE)
	assert_float(_x(u.models[0])).override_failure_message("%s" % [_t.lines]).is_equal_approx(7.4 if fights else 6.0, 0.06)
	assert_bool(SkirmishTable.next_dice(_t.main, [1])).is_true()   # a miss: nobody is asked for saves
	await SoloHarness.human_charge(_t.main, u, foe)
	assert_int(int(u.unit_properties.get("fought_round", -1))).override_failure_message("%s" % [_t.lines]).is_equal(2 if fights else -1)


## Two models that rolled and a joined Hero who did not, all in a line across the way, the wood 4" ahead of them. Their bases do not
## touch: a drop pushes overlapping ones apart, and that little way counts as walked.
func _squad_and_hero(sys: String, faction: String, roll_in: int = 4) -> Array:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(NEW)
	var squad := _t.unit(sys, 1, "Runner", 2, 3, START, 0.0, {}, ["Bounding"])
	squad.unit_properties["faction_folder"] = faction
	var hero := _t.unit(sys, 1, "Captain", 1, 3, START, 2.4, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	_t.unit(sys, 2, "Foe", 1, 3, 0.0, 20.0)
	var all: Array = squad.models + hero.models
	for i in all.size():
		all[i].node.add_to_group("miniature")
		all[i].node.global_position.z = i * 1.3 * INCH
	_forest([-4.5, -1.5, 1.5])
	# Bounding draws its D3+1 on the solo controller's rng (next_dice seeds only the tray): pin the face that rolls roll_in inches.
	var die := RandomNumberGenerator.new()
	die.seed = 1
	while die.randi_range(1, 3) != roll_in - 1:
		die.seed += 1
	_t.main.solo_controller._rng.seed = die.seed
	assert_bool(await _t.start(squad)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	var rolled := CoreActivation.rolled_inches(squad)
	assert_bool(is_equal_approx(rolled, float(roll_in))).override_failure_message("fixture: rolled %.0f, wanted %d: %s" % [rolled, roll_in, _t.lines]).is_true()
	assert_dict(CoreActivation.start_inches(squad)).override_failure_message("fixture: the Hero rolled too").is_equal({squad.unit_id: rolled})
	return [squad, hero, rolled]


func _assert_went(squad: GameUnit, squad_in: float, hero: GameUnit, hero_in: float) -> void:
	for m: ModelInstance in squad.models:
		assert_float(_x(m)).override_failure_message("squad: %s" % [_t.lines]).is_equal_approx(squad_in, 0.06)
	assert_float(_x(hero.models[0])).override_failure_message("Hero: %s" % [_t.lines]).is_equal_approx(hero_in, 0.06)
	assert_int(_t.count("allowance is")).override_failure_message("%s" % [_t.lines]).is_equal(0)


## The squad goes its rolled inches, then all three are picked up together: each of them has 6" left, whoever is picked first.
func test_what_is_left_is_each_models_own(sys: String, faction: String, hero_first: bool, test_parameters := [
	["gf", "human_inquisition", false], ["aof", "goblins", true]]) -> void:
	var f := await _squad_and_hero(sys, faction)
	var squad: GameUnit = f[0]
	var hero: GameUnit = f[1]
	await _t.walk(squad, f[2], 0.0, CoreActivation.CAP_RUSH, squad.models)
	_assert_went(squad, f[2], hero, 0.0)
	await _t.walk(squad, 18.0, 0.0, CoreActivation.CAP_RUSH, hero.models + squad.models if hero_first else squad.models + hero.models)
	_assert_went(squad, f[2] + 6.0, hero, 6.0)
	assert_float(_cap).is_equal_approx(6.0, 0.01)
	assert_str(_said).is_equal("Difficult terrain: 0.0\" left")


## The Hero has walked and stays where he is: the squad in the hand still has its 6" and its rolled inches.
func test_a_hero_who_walked_does_not_shorten_the_squad() -> void:
	var f := await _squad_and_hero("gf", "human_inquisition")
	await _t.walk(f[0], 6.0, 0.0, CoreActivation.CAP_RUSH, f[1].models)
	_assert_went(f[0], 0.0, f[1], 6.0)
	await _t.walk(f[0], 18.0, 0.0, CoreActivation.CAP_RUSH, f[0].models)
	_assert_went(f[0], f[2] + 6.0, f[1], 6.0)


## The Hero has walked beside the wood, further than Difficult terrain allows. While the squad is dragged into it, the ruler names him,
## whichever band is chosen; the drop in front of the wood is accepted without a refusal line, and a squad that stays out hears nothing.
func test_the_ruler_names_a_hero_who_has_walked_too_far(cap: int, x_in: float, held: bool, test_parameters := [
		[CoreActivation.CAP_RUSH, 5.0, true], [CoreActivation.CAP_ADVANCE, 5.0, true], [CoreActivation.CAP_RUSH, 2.0, false]]) -> void:
	var f := await _squad_and_hero("gf", "human_inquisition")
	var squad: GameUnit = f[0]
	var hero: GameUnit = f[1]
	await _t.walk(squad, -7.0, 0.0, CoreActivation.CAP_RUSH, hero.models)
	_assert_went(squad, 0.0, hero, -7.0)
	_said = ""
	await _t.walk(squad, x_in, 0.0, cap, squad.models)
	var want := ""
	if held:
		want = "Difficult terrain: Captain has already moved 7.0\", the limit is 6.0\"" \
				if cap == CoreActivation.CAP_RUSH else "Captain has already moved 7.0\", the limit is 6.0\""
	assert_str(_said).override_failure_message("'%s' %s" % [_said, _t.lines]).is_equal(want)
	assert_int(_t.count("Captain: a model moved 7.0\" - the Rush allowance is 6.0\" in Difficult terrain.")).override_failure_message(
		"%s" % [_t.lines]).is_equal(0)
	if held and cap == CoreActivation.CAP_RUSH:
		assert_float(_x(squad.models[0])).override_failure_message("%s" % [_t.lines]).is_equal_approx(4.0, 0.06)


## The squad is drawn into the wood and out again before the drop: the ruler takes the Hero's name back.
func test_the_name_goes_with_the_way_out_of_the_wood() -> void:
	var f := await _squad_and_hero("gf", "human_inquisition")
	await _t.walk(f[0], -7.0, 0.0, CoreActivation.CAP_RUSH, f[1].models)
	var om: ObjectManager = _t.main.object_manager
	om.set_movement_cap(CoreActivation.CAP_RUSH)
	om.select_objects(f[0].models.map(func(m: ModelInstance) -> Node3D: return m.node))
	var from: Vector3 = f[0].models[0].node.global_position
	var at := func(x_in: float) -> Vector2:
		return _t.main.get_viewport().get_camera_3d().unproject_position(Vector3(from.x + x_in * INCH, 0.0, from.z))
	om._start_dragging(at.call(0.0))
	om._update_drag(at.call(5.0))
	assert_str(_said).contains("Captain has already moved 7.0\"")
	om._update_drag(at.call(1.0))
	assert_str(_said).not_contains("Captain")
	om._update_drag(at.call(5.0))
	assert_str(_said).contains("Captain has already moved 7.0\"")
	om._cancel_drag()


## Undo after the held drag is cancelled restores the Hero and removes the trail the pickup would have counted.
func test_undo_after_the_drag_is_cancelled_clears_the_hero() -> void:
	var f := await _squad_and_hero("gf", "human_inquisition")
	var squad: GameUnit = f[0]
	var hero: GameUnit = f[1]
	await _t.walk(squad, -7.0, 0.0, CoreActivation.CAP_RUSH, hero.models)
	var om: ObjectManager = _t.main.object_manager
	om.set_movement_cap(CoreActivation.CAP_RUSH)
	om.select_objects(squad.models.map(func(m: ModelInstance) -> Node3D: return m.node))
	var from: Vector3 = squad.models[0].node.global_position
	var at := func(x_in: float) -> Vector2:
		return _t.main.get_viewport().get_camera_3d().unproject_position(Vector3(from.x + x_in * INCH, 0.0, from.z))
	om._start_dragging(at.call(0.0))
	om._cancel_drag()
	_t.main._undo()
	_assert_went(squad, 0.0, hero, 0.0)
	om.select_objects(squad.models.map(func(m: ModelInstance) -> Node3D: return m.node))
	_said = ""
	om._start_dragging(at.call(0.0))
	om._update_drag(at.call(9.0))
	assert_str(_said).not_contains("Captain")
	om._cancel_drag()


## One drag into the wood and back to its origin: the limit goes too, and the hand reaches the full Rush away from the wood.
func test_into_the_wood_and_back_out_restores_the_full_rush() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(NEW)
	var u := _t.unit("gff", 1, "Runner", 1, 3, START, 0.0, {})
	(u.models[0] as ModelInstance).node.add_to_group("miniature")
	_t.unit("gff", 2, "Foe", 1, 3, 0.0, 20.0)
	_forest([-4.5, -1.5, 1.5])
	assert_bool(await _t.start(u)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	var om: ObjectManager = _t.main.object_manager
	var node: Node3D = u.models[0].node
	om.set_movement_cap(CoreActivation.CAP_RUSH)
	om.select_objects([node])
	var from: Vector3 = node.global_position
	var at := func(x_in: float) -> Vector2:
		return _t.main.get_viewport().get_camera_3d().unproject_position(Vector3(from.x + x_in * INCH, 0.0, from.z))
	om._start_dragging(at.call(0.0))
	om._update_drag(at.call(9.0))
	assert_str(_said).contains("Difficult terrain")
	om._update_drag(at.call(0.0))
	assert_str(_said).not_contains("Difficult terrain")
	om._update_drag(at.call(-12.0))
	assert_str(_said).not_contains("Difficult terrain")
	assert_float((node.global_position.x - from.x) / INCH).override_failure_message("%s" % [_t.lines]).is_equal_approx(-12.0, 0.08)
	om._cancel_drag()


## A motion cut at 6" before the wood shows the limit of the way actually taken, not the wood the proposed way would cross.
func test_a_motion_cut_before_the_wood_shows_the_limit_of_the_way_taken() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(NEW)
	var u := _t.unit("gff", 1, "Runner", 1, 3, START, 0.0, {})
	(u.models[0] as ModelInstance).node.add_to_group("miniature")
	_t.unit("gff", 2, "Foe", 1, 3, 0.0, 20.0)
	_forest([0.0, 3.0, 6.0])
	assert_bool(await _t.start(u)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	var om: ObjectManager = _t.main.object_manager
	var node: Node3D = u.models[0].node
	om.set_movement_cap(CoreActivation.CAP_ADVANCE)
	om.select_objects([node])
	var from: Vector3 = node.global_position
	var at := func(x_in: float) -> Vector2:
		return _t.main.get_viewport().get_camera_3d().unproject_position(Vector3(from.x + x_in * INCH, 0.0, from.z))
	om._start_dragging(at.call(0.0))
	om._update_drag(at.call(10.0))
	assert_float((node.global_position.x - from.x) / INCH).override_failure_message("%s" % [_t.lines]).is_equal_approx(6.0, 0.08)
	assert_str(_said).is_equal("")
	om._cancel_drag()


## The Hero has gone 7" beside the wood and is in the hand when the squad gets there: the hand takes the way to the wood's edge,
## and the ruler names him by his whole walk. Roll 4: the Runner's own 4" are stripped before the wood test and reach the edge
## itself, so the Captain (7" walked, no roll) holds the hand until just past 4.0". Rolls 2 and 3 strip less, but the base edge
## meets the same wood at 3.37" from the start (4" less the 0.63" base radius), so the same Captain holds the hand there.
func test_a_hand_with_an_exhausted_hero_keeps_the_way_to_the_wood() -> void:
	var f := await _squad_and_hero("gf", "human_inquisition")
	await _t.walk(f[0], -7.0, 0.0, CoreActivation.CAP_RUSH, f[1].models)
	_assert_went(f[0], 0.0, f[1], -7.0)
	await _t.walk(f[0], 9.0, 0.0, CoreActivation.CAP_RUSH, f[0].models + f[1].models)
	_assert_went(f[0], 4.0, f[1], -3.0)
	assert_str(_said).is_equal("Difficult terrain: Captain would have moved 11.0\" in all, the limit is 6.0\"")


## The same hand on roll 2: the Runner's own 2" are stripped, the base edge meets the wood 3.37" from the start and the Captain
## (7" walked, no roll) holds there: squad 3.37", Hero -3.63", the same words with 10.4" in all.
func test_a_hand_with_an_exhausted_hero_stops_at_the_wood_edge_on_a_low_roll() -> void:
	var f := await _squad_and_hero("gf", "human_inquisition", 2)
	await _t.walk(f[0], -7.0, 0.0, CoreActivation.CAP_RUSH, f[1].models)
	_assert_went(f[0], 0.0, f[1], -7.0)
	await _t.walk(f[0], 9.0, 0.0, CoreActivation.CAP_RUSH, f[0].models + f[1].models)
	_assert_went(f[0], 3.37, f[1], -3.63)
	assert_str(_said).is_equal("Difficult terrain: Captain would have moved 10.4\" in all, the limit is 6.0\"")


## The computer's move over `band` inches after `rolled` ones toward `goal`, asked of the core and landed as its activation does.
func _computer(u: GameUnit, cap: int, band: float, rolled: Variant, goal: Vector3) -> Dictionary:
	var sc := SoloHarness.controller(_t.main)
	sc._walk_start = rolled
	var r := CoreActivation.unit_move(sc, u, cap, goal, null, band)
	sc._walk_start = 0.0
	CoreActivation.log_move_notes(_t.main)
	return r


## No way leads round this wood.
func _wood_everywhere() -> void:
	var rows := range(-7, 8).map(func(i: int) -> float: return i * 3.0)
	var o: Node3D = _t.main.terrain_overlay
	for x: int in range(-12, 13):
		for z: float in rows:
			o.grid_cells[o.world_to_cell(Vector3(x * 3.0 * INCH, 0.0, z * INCH))] = TerrainRules.TerrainType.FOREST


## The computer's Advance and Rush: 6" after the 3" it rolled, and 6" in all in an older game.
func test_the_computer_has_the_same_limit(cap: int, band: float, epoch: int, went: float, test_parameters := [
	[CoreActivation.CAP_ADVANCE, 9.0, NEW, 9.0], [CoreActivation.CAP_RUSH, 15.0, NEW, 9.0], [CoreActivation.CAP_RUSH, 15.0, NEW - 1, 6.0]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(epoch)
	var u := _t.unit("gff", 2, "Runner", 1, 3, START, 0.0)
	_wood_everywhere()
	var r := _computer(u, cap, band, 3.0, SoloHarness.controller(_t.main).unit_centre(u) + Vector3.RIGHT * 30.0 * INCH)
	assert_bool(r.get("moved", false)).override_failure_message("no move: %s" % [r]).is_true()
	# its way bends a little, so the straight distance is shorter than the way it went
	assert_float(r.get("arc_in", 0.0)).override_failure_message("%s" % [r]).is_equal_approx(went, 0.01)
	assert_float(_x(u.models[0])).override_failure_message("went %.3f: %s" % [_x(u.models[0]), r]).is_equal_approx(went, 0.25)
	assert_float(r.get("budget_in", 0.0)).is_equal_approx(went, 0.01)


## The computer's block of `models`, one of them `hero` or none, on a table where it looks along the squares, its front rank at 0.
func _block_of(models: int, epoch: int, rules: Array = [], hero: Array = []) -> RegimentTray:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(epoch)
	var made: Array = [_t.unit("aofr", 2, "Block", models, 1, 0.0, -5.0, {}, rules)]
	if not hero.is_empty():
		made.append(_t.unit("aofr", 2, "Captain", 1, 3, 0.0, 5.0, {}, hero))
		EquipmentDistributor.attach_hero_to_unit(made[1], made[0])
	for u: GameUnit in made:
		u.unit_properties.merge({"faction_folder": "vampiric_undead", "regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25,
			"base_size_round": 25, "base_is_square": true}, true)
	var tray: RegimentTray = _t.main.opr_army_manager.form_regiment(made[0]).tray
	tray.global_position += (Vector3.ZERO - (tray.core_pose().anchor as Vector3)) * Vector3(1.0, 0.0, 1.0)
	return tray


## Wood on the 3" squares `rows` ahead of the block (0 = the first one) over the squares `across` its lane.
func _wood_ahead(tray: RegimentTray, rows: Array, across: Array) -> void:
	var o: Node3D = _t.main.terrain_overlay
	for row: int in rows:
		for x: float in across:
			var at := tray.facing_dir() * (row * 3.0 + 1.5) * INCH + Vector3(x * INCH, 0.0, 0.0)
			o.grid_cells[o.world_to_cell(at)] = TerrainRules.TerrainType.FOREST


## The computer's Rush with the block over `band` inches: it goes `went`, and the battle log says `said` about the wood, or nothing.
func _assert_block_goes(tray: RegimentTray, band: float, rolled: float, went: float, said: String) -> void:
	var from := tray.global_position
	var r := _computer(_t.main.opr_army_manager.regiments.values()[0].game_unit, CoreActivation.CAP_RUSH, band, rolled, from + tray.facing_dir() * 30.0 * INCH)
	assert_bool(r.has("pose")).override_failure_message("fixture: no block: %s" % [r]).is_true()
	assert_float(from.distance_to(tray.global_position) / INCH).override_failure_message("%s" % [_t.lines]).is_equal_approx(went, 0.1)
	assert_float(r.get("arc_in", 0.0)).override_failure_message("%s" % [r]).is_equal_approx(went, 0.01)
	assert_float(r.get("budget_in", 0.0) + 0.01).override_failure_message("%s" % [r]).is_greater_equal(r.get("arc_in", 0.0))
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.begins_with("Difficult Terrain: "))).is_equal([said] if said != "" else [])


## A block goes the same way, and the battle log says once what held it: the limit in the wood that begins 1" ahead, and the wood itself
## where it begins 14" ahead and the block stays out of it. RED: that one said "at most 9"" beside a way of 13".
func test_the_computers_block_says_what_holds_it(epoch: int, ahead: float, went: float, test_parameters := [
	[NEW, 1.0, 9.0], [NEW - 1, 1.0, 6.0], [NEW, 14.0, 13.125], [NEW - 1, 14.0, 13.125]]) -> void:
	var tray := await _block_of(10, epoch)
	tray.global_position += tray.facing_dir() * (3.0 - fmod(ahead, 3.0)) * INCH
	var first := int(ceil(ahead / 3.0))
	_wood_ahead(tray, range(first, first + 3), [-4.5, -1.5, 1.5, 4.5])
	var said := "moves at most 9\" (6\" and the 3.0\" rolled)" if epoch == NEW else "moves at most 6\""
	_assert_block_goes(tray, 15.0, 3.0, went, "Difficult Terrain: Block " + (said if ahead < went else "stops short of it"))


## A strip of wood in the outer lane, where the joined Hero stands: he flies over it and the block goes its 12"; on foot he is held, and
## the block with him, flying or not. RED: the table asked again by the squad's rules alone, and the first block went 6".
func test_a_blocks_hero_is_asked_by_his_own_rules(epoch: int, hero_flies: bool, test_parameters := [
	[NEW, true], [NEW - 1, true], [NEW, false], [NEW - 1, false]]) -> void:
	var tray := await _block_of(4, epoch, [] if hero_flies else ["Flying"], ["Hero", "Flying"] if hero_flies else ["Hero"])
	var squad: GameUnit = _t.main.opr_army_manager.regiments.values()[0].game_unit
	var hero: Node3D = squad.get_attached_heroes()[0].models[0].node
	var nodes: Array = squad.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	nodes.sort_custom(func(a: Node3D, b: Node3D) -> bool: return a.global_position.x < b.global_position.x)
	if hero.global_position.x < nodes[-1].global_position.x:   # he takes the outer place
		var his := hero.global_position
		hero.global_position = nodes[-1].global_position
		nodes[-1].global_position = his
	nodes.sort_custom(func(a: Node3D, b: Node3D) -> bool: return a.global_position.x < b.global_position.x)
	assert_float((hero.global_position.x - nodes[-1].global_position.x) / INCH).override_failure_message("fixture: he does not stand outside").is_between(0.9, 1.1)
	# the squares begin 0.1" inside his base, so no base of the squad touches the wood
	tray.global_position.x -= hero.global_position.x - (25.0 / 25.4 / 2.0 - 0.1) * INCH
	_wood_ahead(tray, [1], [1.5])
	_assert_block_goes(tray, 12.0, 0.0, 12.0 if hero_flies else 6.0, "" if hero_flies else "Difficult Terrain: Block moves at most 6\"")


## The real core, but its first answer sends the last model on `detour` (offsets in inches from where it stood).
class DetourCore extends RefCounted:
	var core: Object
	var detour: Array
	var asked: Array = []

	func unit_move(h: int, id: String, cap: int, goal: Vector3, target: String, band: Variant, fast: bool, guard: int, epoch: int, player: bool) -> Dictionary:
		asked.append(band)
		var r: Dictionary = core.unit_move(h, id, cap, goal, target, band, fast, guard, epoch, player)
		if asked.size() == 1:
			var way := PackedVector3Array([r["trails"][-1][0]])
			for step: Vector2 in detour:
				way.append(way[0] + Vector3(step.x, 0.0, step.y) * INCH)
			way.append(r["trails"][-1][-1])
			r["trails"][-1] = way
		return r

	func move_difficult(h: int, id: String, drop: Dictionary) -> Dictionary:
		return core.move_difficult(h, id, drop)


## The squad's way is clear, only the joined Hero's leads through the wood at the end. He rolled nothing, so the unit is asked again with
## his 6". RED: the squad's models alone were looked at.
func test_a_joined_heros_detour_counts(epoch: int, wood: bool, test_parameters := [[NEW, true], [NEW, false], [NEW - 1, true]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(epoch)
	var squad := _t.unit("gf", 2, "Runner", 2, 3, START, -8.0)
	var hero := _t.unit("gf", 2, "Captain", 1, 3, START, -5.0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	if wood:
		_forest([-4.5])   # z -3" to 3": beside the straight ways, on the detour
	var sc := SoloHarness.controller(_t.main)
	var h := CoreActivation.move_board(sc, null, {squad.unit_id: 3.0})
	var detour := DetourCore.new()
	detour.core = sc._core_node_ready()
	detour.detour = [Vector2(3.0, 3.5), Vector2(8.0, 3.5)]
	sc._core_node = detour
	sc._walk_start = {squad.unit_id: 3.0}
	CoreActivation.ask_move(sc, h, squad, CoreActivation.CAP_RUSH, sc.unit_centre(squad) + Vector3.RIGHT * 9.0 * INCH, null, 15.0)
	sc._walk_start = 0.0
	sc._core_node = detour.core
	sc._core_node.release(h)
	assert_array(detour.asked).is_equal([15.0, 6.0] if wood else [15.0])
