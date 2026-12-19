extends GdUnitTestSuite
## Community #159: the deployment control box covered the unit cards with no way to move
## it. It is now DRAGGABLE. This suite boots the REAL scenes/main.tscn, shows the real
## hand-over panel and drags it with synthetic events, asserting: (1) the default spot is
## the familiar bottom-centre (NML-226 clearance), (2) a drag moves it and the player's
## spot survives the next hand-over (the panel is reused, never rebuilt), (3) the clamp
## keeps it fully on-screen no matter how far the drag overshoots.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## One synthetic press → motion → release through the panel's real drag handler.
func _drag(dx: float, dy: float) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	_main._solo_deploy_ui_drag(press)
	var move := InputEventMouseMotion.new()
	move.relative = Vector2(dx, dy)
	_main._solo_deploy_ui_drag(move)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	_main._solo_deploy_ui_drag(release)


## Shows the hand-over box with its first text and waits `frames` frames (the deferred relayout runs); returns the box.
func _show_box(frames: int) -> PanelContainer:
	_main._solo_deploy_ui_show("Deploy a unit", "OK", Callable())
	await _runner.simulate_frames(frames)
	return _main._solo_deploy_ui_panel


func test_deploy_box_is_draggable_and_keeps_its_spot() -> void:
	var panel: PanelContainer = await _show_box(2)
	assert_object(panel).is_not_null()
	var vp: Vector2 = _main.get_viewport().get_visible_rect().size
	# Default spot: bottom-centre, 54 px above the Units tab (NML-226 clearance).
	assert_float(panel.position.x).is_equal_approx((vp.x - panel.size.x) * 0.5, 2.0)
	assert_float(panel.position.y).is_equal_approx(vp.y - panel.size.y - 54.0, 2.0)
	var before: Vector2 = panel.position
	_drag(-120.0, -200.0)
	assert_float(panel.position.x).is_equal_approx(before.x - 120.0, 2.0)
	assert_float(panel.position.y).is_equal_approx(before.y - 200.0, 2.0)
	# The player's spot SURVIVES the next hand-over text (panel reuse, no rebuild).
	var moved: Vector2 = panel.position
	_main._solo_deploy_ui_show("Next unit — a longer two-line hand-over text for re-min-size", "OK", Callable())
	await _runner.simulate_frames(2)
	assert_float(panel.position.x).is_equal_approx(moved.x, 2.0)
	assert_float(panel.position.y).is_equal_approx(moved.y, 2.0)


func test_deploy_box_clamps_to_the_screen() -> void:
	var panel: PanelContainer = await _show_box(2)
	_drag(-99999.0, -99999.0)
	assert_float(panel.position.x).is_equal_approx(0.0, 0.5)
	assert_float(panel.position.y).is_equal_approx(0.0, 0.5)


func test_default_spot_clears_the_open_unit_dock() -> void:
	# #159 follow-up (maintainer screenshots): the DEFAULT spot must sit ABOVE whatever
	# the unit dock occupies — never on the presented card or inside the open card fan.
	_main.unit_dock._toggle_dock()   # open the fan
	await _runner.simulate_frames(2)
	var panel: PanelContainer = await _show_box(2)
	var vp: Vector2 = _main.get_viewport().get_visible_rect().size
	var occupied: float = float(_main.unit_dock.occupied_height())
	assert_float(panel.position.y + panel.size.y).is_less_equal(vp.y - occupied)
	_main.unit_dock._toggle_dock()   # close again — the default drops back down (live signal)
	await _runner.simulate_frames(12)
	assert_float(panel.position.y + panel.size.y).is_greater(vp.y - occupied)


func test_a_card_at_the_right_edge_does_not_lift_the_box_onto_the_board() -> void:
	# Acceptance 0.3.16: the presented unit card rests at the right edge, below the dice window. The bottom-centre
	# box used to lift above the card's full height although the two never overlap, and stood on the board.
	var unit := E2EBoot.make_unit(_main, 1, "Presented", [Vector3.ZERO])
	_main.opr_army_manager.game_units[unit.unit_id] = unit
	_main.unit_dock.present_unit(unit)
	await _runner.simulate_frames(4)
	var card: Rect2 = _main.unit_dock.presented_rect()
	assert_bool(card.has_area()).is_true()
	var panel: PanelContainer = await _show_box(4)
	var vp: Vector2 = _main.get_viewport().get_visible_rect().size
	var box := Rect2(panel.position, panel.size)
	assert_bool(box.intersects(card)).override_failure_message("the box %s lies on the card %s" % [box, card]).is_false()
	if box.position.x + box.size.x < card.position.x or box.position.x > card.end.x:
		assert_float(panel.position.y).is_equal_approx(vp.y - panel.size.y - 54.0, 2.0)
