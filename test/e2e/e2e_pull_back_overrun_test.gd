extends GdUnitTestSuite
## A pull-back that overruns the allowance must show both numbers with two decimals and name the excess
## itself: 1.11" against 1.08" must not read as 1.1" against 1.1".
## Seats: S = against the computer with the player's own answers. Real: main.tscn, the charge and pile-in,
## the core's refusal and the card's question again. The overrun is placed by hand as the door test does,
## because with the movement limit on the drag stops at the allowance.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const INCH := 0.0254

var _t: SkirmishTable


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	if _t != null:
		_t.teardown()
	_t = null


func _figures(units: Array) -> void:
	for u: GameUnit in units:
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")


func _spots(u: GameUnit) -> Array:
	return u.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z) / INCH)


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


func test_a_refused_pull_back_shows_two_decimals_and_the_excess() -> void:
	_t = await SkirmishTable.boot(self, "S")
	SoloHarness.instant(_t.main, false)   # the players' own answers, not the automatic ones
	var foe := _t.unit("gf", 2, "Line", 2, 6, 0.0, 0.0, BLADE)
	var att := _t.unit("gf", 1, "Lone", 1, 12, 6.0, 0.5, BLADE)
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
	assert_float(band).override_failure_message("the pile-in must ask for a pull-back near 1.1\": %.2f" % band).is_between(1.055, 1.095)
	var start: Vector3 = (att.models[0] as ModelInstance).node.global_position
	var way := _way_clear(Vector2(start.x, start.z) / INCH, _spots(foe), band + 0.03)
	(att.models[0] as ModelInstance).node.global_position = start + Vector3(way.x, 0.0, way.y) * (band + 0.03) * INCH
	var said: int = _t.lines.size()
	CoreActivation.finish_replace_pick(true)
	for _i in 600:
		await get_tree().process_frame
		if not CoreActivation.replace_pick.is_empty() and _t.lines.size() > said:
			break
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("the overrun was not refused and asked again").is_false()
	var fresh: Array = _t.lines.slice(said)
	var line := ""
	for l: String in fresh:
		if l.find("a model moved") != -1:
			line = l
	var re := RegEx.create_from_string("a model moved (\\d+\\.\\d\\d)\" - the pull-back allowance is (\\d+\\.\\d\\d)\" \\(\\+(\\d+\\.\\d\\d)\" over\\)\\.")
	var m := re.search(line)
	assert_object(m).override_failure_message("the refusal must show two decimals and its excess:\n%s" % "\n".join(fresh)).is_not_null()
	if m != null:
		var moved := float(m.get_string(1))
		var allow := float(m.get_string(2))
		var over := float(m.get_string(3))
		assert_float(allow).override_failure_message(line).is_equal_approx(band, 0.001)
		assert_float(moved).override_failure_message(line).is_greater(allow)
		assert_float(over).override_failure_message(line).is_equal_approx(moved - allow, 0.011)
		assert_float(moved).override_failure_message(line).is_between(band + 0.015, band + 0.07)
