extends GdUnitTestSuite
## The pull-back after a melee is dragged by hand, and the drag goes exactly as far as the core allows - a fraction of
## an inch included. GF / AoF Core Rules v3.6.1 (charging: a unit that pulls back ends 1" from the enemy).
## Seats: H = two players at one table, S = against the computer, O = online, this table is player 1.
## Real: main.tscn, the card's question, the object manager's drag, the core's charge and pile-in.

const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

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
	assert_str("\n".join(_t.lines)).contains("drag Squad back to 1\" from the enemy (up to %.1f\"). Enter to confirm, Esc for auto." % band)
	var from := _spots(squad)
	await _drag(squad.get_alive_models_with_attached(), -3.0)
	for d: float in _moved(squad, from):
		assert_float(d).override_failure_message("%s: asked %.2f\", the drag went %s" % [seat, band, _moved(squad, from)]) \
			.is_equal_approx(band, 0.01)
	CoreActivation.finish_replace_pick(true)
	await _t.runner.simulate_frames(5)
	assert_int(answer.size()).is_equal(1)
	assert_int(str(answer[0]).split(";", false).size()).override_failure_message(str(answer)).is_equal(4)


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
		if SoloHarness.model_pick_open(_t.main):   # a save failed: the wound needs its model
			SoloHarness.click_model_pick(_t.main, foe, 0)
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
