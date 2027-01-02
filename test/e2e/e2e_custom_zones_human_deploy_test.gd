extends GdUnitTestSuite
## Custom deployment zones on a skirmish table: the human's own placement is judged against the zone drawn in its colour,
## the way the default zones are (maintainer ruling 29.11.: warn and allow; the same rules-core check and the same line).
## Real: the main scene, the solo seat, a 4 x 4 ft table, the zones drawn through the editor's own buttons (Custom Zones,
## Start Drawing, a click per corner, Confirm), the player's drag from the tray, the guided deployment's ✓ door.
## The zones are the ones of the maintainer's Firefight game (18.12.): player 1 at the near right, player 2 at the far left.
## Red before: a drawn zone was never checked, so a unit far outside it was taken without a word.

const INCH := 0.0254
const TRAY := Vector3(3.0, 0.0, 0.0)
## The editor frame of a 4 x 4 ft table: a 72" square grid (24 cells) with the 48" table in its middle (12" to 60").
const P1_ZONE := [Vector2(12, 39), Vector2(18, 39), Vector2(21, 42), Vector2(24, 42), Vector2(33, 42), Vector2(33, 45),
	Vector2(36, 45), Vector2(36, 60), Vector2(12, 60)]
const P2_ZONE := [Vector2(60, 12), Vector2(36, 12), Vector2(36, 27), Vector2(39, 27), Vector2(39, 30), Vector2(48, 30),
	Vector2(51, 30), Vector2(54, 33), Vector2(60, 33)]
const OUTSIDE_LINE := "⚠ Alpha stands outside its deployment zone — units deploy fully within it"

var _t: SkirmishTable
var _a: GameUnit


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "S")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await _draw_zones()
	_a = _t.unit("gff", 1, "Alpha", 1, 1, 0.0, 0.0)
	(_a.models[0] as ModelInstance).node.global_position = TRAY
	var e := _t.unit("gff", 2, "Raiders", 1, 1, 18.0, -18.0)
	_t.main_phase([e])


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Draws both zones in the table's layout editor the way a player does: Custom Zones, Start Drawing, one click per
## corner (the editor's click handler, in its own inch frame), Confirm after each player's zone.
func _draw_zones() -> void:
	var editor: Control = _t.main.map_layout_editor
	editor._on_deployment_type_selected(2)
	editor._custom_zone_start_btn.pressed.emit()
	for corner: Vector2 in P1_ZONE:
		editor._handle_custom_zone_click(corner)
	editor._custom_zone_confirm_btn.pressed.emit()
	for corner: Vector2 in P2_ZONE:
		editor._handle_custom_zone_click(corner)
	editor._custom_zone_confirm_btn.pressed.emit()
	await _t.runner.simulate_frames(2)


## Player 1's drawn zone on the table, world XZ metres.
func _p1_zone() -> PackedVector2Array:
	var out := PackedVector2Array()
	for v: Vector3 in _t.main.map_layout_editor.get_custom_zone_data()["player1_world"]:
		out.append(Vector2(v.x, v.z))
	return out


## Drags Alpha from the tray to (x_in, z_in) and presses ✓; true when the placement was taken.
func _place_at(x_in: float, z_in: float) -> bool:
	var to := Vector3(x_in * INCH, 0.0, z_in * INCH)
	assert_bool(await _t.drop(_a.models[0] as ModelInstance, to, 0.0)).override_failure_message("the drop was refused").is_true()
	return await _t.deploy_done(_a)


func test_a_unit_outside_its_drawn_zone_is_taken_with_a_warning(timeout := 120000) -> void:
	# Inside player 1's default 12" strip, far outside the zone drawn for it.
	var spot := Vector2(-12.0, -18.0)
	assert_bool(Geometry2D.is_point_in_polygon(spot * INCH, _p1_zone())).override_failure_message("the spot is in the zone").is_false()
	assert_bool(await _place_at(spot.x, spot.y)).override_failure_message("taken: %s / %s" % [_t.toast_text(), _t.lines]).is_true()
	assert_int(_t.count(OUTSIDE_LINE)).override_failure_message("one line names the drawn zone: %s" % [_t.lines]).is_equal(1)


func test_a_unit_inside_its_drawn_zone_says_nothing(timeout := 120000) -> void:
	# Inside the drawn zone, outside player 1's default 12" strip: the drawn zone replaces the edge.
	var spot := Vector2(-12.0, 18.0)
	assert_bool(Geometry2D.is_point_in_polygon(spot * INCH, _p1_zone())).override_failure_message("the spot is outside the zone").is_true()
	assert_bool(await _place_at(spot.x, spot.y)).override_failure_message("taken: %s" % [_t.lines]).is_true()
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.begins_with("⚠ Alpha"))) \
		.override_failure_message("no warning inside the drawn zone: %s" % [_t.lines]).is_empty()


## A drawn corner reaches the core in whole inches as drawn: the corners at 9" sit at 8.9999998" after the editor's metre
## frame, and the core reads whole inches, so they must be rounded, not cut to 8". Alpha's 32 mm base (0.63" radius) in
## the 3" wide notch of player 1's zone (x -3" to 0", lower edge z 9"): flush inside says nothing, 0.3" past the edge warns.
func test_a_base_flush_inside_the_drawn_edge_says_nothing(timeout := 120000) -> void:
	assert_bool(await _place_at(-1.5, 9.0 + 0.63 + 0.03)).override_failure_message("taken: %s" % [_t.lines]).is_true()
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.begins_with("⚠ Alpha"))) \
		.override_failure_message("no warning flush inside the drawn edge: %s" % [_t.lines]).is_empty()


func test_a_base_just_past_the_drawn_edge_warns(timeout := 120000) -> void:
	assert_bool(await _place_at(-1.5, 9.0 + 0.63 - 0.3)).override_failure_message("taken: %s" % [_t.lines]).is_true()
	assert_int(_t.count(OUTSIDE_LINE)).override_failure_message("0.3 in past the drawn edge warns: %s" % [_t.lines]).is_equal(1)


func test_drawn_zones_follow_the_side_in_both_colours(coop: bool, _test_parameters := [[true], [false]]) -> void:
	_t.main.solo_ai_slots = {3: true} if coop else {}
	_t.main.solo_coop_table = coop
	var second := _t.unit("gff", 2, "Bravo", 1, 1, 0.0, 0.0)
	var units := [_a, second]
	if coop:
		units.append(_t.unit("gff", 3, "Computer", 1, 1, 0.0, 0.0))
	for flipped: bool in [false, true]:
		_t.main.terrain_overlay.set_deployment_colors_flipped(flipped)
		for unit: GameUnit in units:
			var first := (unit == _a or (coop and unit == second)) != flipped
			var spot := Vector3(-12.0, 0.0, 18.0) * INCH
			var model := unit.models[0] as ModelInstance
			model.node.global_position = spot if first else -spot
			var who := "%s, flipped %s" % [unit.get_name(), flipped]
			assert_str(_t.main.table_deploy_break(unit, Callable(), true)).override_failure_message(who + " inside").is_empty()
			model.node.global_position = -model.node.global_position
			assert_str(_t.main.table_deploy_break(unit, Callable(), true)).override_failure_message(who + " outside").contains("outside its deployment zone")
