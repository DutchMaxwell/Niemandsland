extends GdUnitTestSuite
## The setup's layout step opens the layout editor for zones and objectives through the real buttons: Prepare a new table,
## Lay out the table, then DEPLOYMENT ZONES "Custom Zones" or MISSION OBJECTIVES "Deploy Objectives". The editor opens on
## the right tool: no terrain piece follows the cursor and a click on the grid places no piece.
## Red before: Custom Zones only showed the Deployment tab; the terrain tool (place a prefab, the first piece armed) stayed
## live, so a ruin followed the mouse and a click dropped it.

const MENU := "res://scenes/startup_menu.tscn"
const NO_MOUSE := "a headless run has no mouse position (the viewport reads the display's); run on a display"


func _open_layout_step() -> Array:
	var runner := scene_runner(MENU)
	var menu: Control = runner.scene()
	menu.setup_lists = false
	menu.online_hub_lists = false
	await runner.simulate_frames(10)
	menu.start_battle_btn.pressed.emit()
	await runner.simulate_frames(10)
	var dialog: TableSizeDialog = menu._table_setup
	(dialog.find_child("LayoutRow", true, false) as Button).pressed.emit()
	await runner.simulate_frames(5)
	return [runner, dialog]


## Whether the editor's terrain tools act now: the editor's own gate, or (an editor without one) the old rule, live
## whenever no objective or zone is being placed, whichever tab is shown.
func _terrain_live(editor: Control) -> bool:
	assert_bool(editor.has_method("terrain_tool_live")).override_failure_message("the editor has no terrain-tool gate").is_true()
	if editor.has_method("terrain_tool_live"):
		return bool(editor.call("terrain_tool_live"))
	return not editor.objectives_editing and not editor.custom_zone_editing


func test_custom_zones_opens_on_drawing_the_zones() -> void:
	var opened: Array = await _open_layout_step()
	var editor = (opened[1] as TableSizeDialog).layout.editor
	(opened[1].find_child("ZoneCustom", true, false) as Button).pressed.emit()
	assert_bool((editor.find_child("TabDeployment", true, false) as Control).is_visible_in_tree()) \
		.override_failure_message("the Deployment tab is not shown").is_true()
	assert_bool(editor.custom_zone_editing).override_failure_message("the zone tool is not active").is_true()
	assert_bool(_terrain_live(editor)).override_failure_message("the terrain tools still act").is_false()


func test_the_terrain_tools_act_on_the_terrain_tab_only() -> void:
	var opened: Array = await _open_layout_step()
	var editor = (opened[1] as TableSizeDialog).layout.editor
	(opened[1].find_child("ZoneCustom", true, false) as Button).pressed.emit()
	editor._on_custom_zone_clear()   # the zone tool off, still on the Deployment tab
	assert_bool(_terrain_live(editor)).override_failure_message("the terrain tools act on the Deployment tab").is_false()
	(editor.find_child("TabObjectivesButton", true, false) as Button).pressed.emit()
	assert_bool(_terrain_live(editor)).override_failure_message("the terrain tools act on the Objectives tab").is_false()
	(editor.find_child("TabTerrainButton", true, false) as Button).pressed.emit()
	assert_bool(_terrain_live(editor)).override_failure_message("the terrain tools rest on the Terrain tab").is_true()


func test_deploy_objectives_opens_on_placing_objectives() -> void:
	var opened: Array = await _open_layout_step()
	var editor = (opened[1] as TableSizeDialog).layout.editor
	(opened[1].find_child("DeployObjectives", true, false) as Button).pressed.emit()
	assert_bool(editor.objectives_editing).override_failure_message("objective placing is not active").is_true()
	assert_bool(_terrain_live(editor)).override_failure_message("the terrain tools still act").is_false()


# --- The real mouse (a display run): the piece on the cursor and the click, as the player meets them. ---


## Moves the real mouse over the editor's grid, a third in from its top left.
func _hover(runner: GdUnitSceneRunner, editor: Control) -> void:
	await runner.simulate_frames(5)
	var rect: Rect2 = editor.grid_container.get_global_rect()
	var at: Vector2 = rect.position + rect.size / 3.0
	runner.simulate_mouse_move(at)
	await runner.simulate_frames(3)
	runner.simulate_mouse_move(at + Vector2(12, 8))
	await runner.simulate_frames(3)


func _click(runner: GdUnitSceneRunner) -> void:
	runner.simulate_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	await runner.simulate_frames(3)


@warning_ignore('unused_parameter')
func test_custom_zones_opens_the_zone_tool_with_no_piece_on_the_cursor(do_skip := DisplayServer.get_name() == "headless",
		skip_reason := NO_MOUSE) -> void:
	var opened: Array = await _open_layout_step()
	var runner: GdUnitSceneRunner = opened[0]
	var editor = (opened[1] as TableSizeDialog).layout.editor
	var pieces: int = editor.placed_pieces.size()
	(opened[1].find_child("ZoneCustom", true, false) as Button).pressed.emit()
	assert_bool(editor.visible).override_failure_message("the editor did not open").is_true()
	assert_bool((editor.find_child("TabDeployment", true, false) as Control).is_visible_in_tree()) \
		.override_failure_message("the Deployment tab is not shown").is_true()
	assert_bool(editor.custom_zone_editing).override_failure_message("the zone tool is not active").is_true()
	await _hover(runner, editor)
	assert_bool(editor._preview_active).override_failure_message("a terrain piece follows the cursor").is_false()
	await _click(runner)
	assert_int(editor.placed_pieces.size()).override_failure_message("the click placed a terrain piece").is_equal(pieces)
	assert_int(editor.custom_zone_vertices_p1.size()).override_failure_message("the click drew no zone corner").is_equal(1)


## A zone finished in the Deployment tab leaves the tool; the terrain piece still stays off the cursor there.
@warning_ignore('unused_parameter')
func test_no_piece_follows_the_cursor_after_the_zone_is_confirmed(do_skip := DisplayServer.get_name() == "headless",
		skip_reason := NO_MOUSE) -> void:
	var opened: Array = await _open_layout_step()
	var runner: GdUnitSceneRunner = opened[0]
	var editor = (opened[1] as TableSizeDialog).layout.editor
	(opened[1].find_child("ZoneCustom", true, false) as Button).pressed.emit()
	editor.custom_zone_vertices_p1.assign([Vector2(0, 0), Vector2(48, 0), Vector2(48, 10)])
	editor._custom_zone_stale_p1 = false
	editor._custom_zone_confirm_btn.pressed.emit()
	if editor.custom_zone_editing:   # drawn one player at a time: the second zone, then done
		editor.custom_zone_vertices_p2.assign([Vector2(0, 48), Vector2(48, 48), Vector2(48, 38)])
		editor._custom_zone_stale_p2 = false
		editor._custom_zone_confirm_btn.pressed.emit()
	assert_bool(editor.custom_zone_editing).override_failure_message("the zone is still being drawn").is_false()
	var pieces: int = editor.placed_pieces.size()
	await _hover(runner, editor)
	assert_bool(editor._preview_active).override_failure_message("a terrain piece follows the cursor").is_false()
	await _click(runner)
	assert_int(editor.placed_pieces.size()).override_failure_message("the click placed a terrain piece").is_equal(pieces)


@warning_ignore('unused_parameter')
func test_deploy_objectives_opens_with_no_piece_on_the_cursor(do_skip := DisplayServer.get_name() == "headless",
		skip_reason := NO_MOUSE) -> void:
	var opened: Array = await _open_layout_step()
	var runner: GdUnitSceneRunner = opened[0]
	var editor = (opened[1] as TableSizeDialog).layout.editor
	var pieces: int = editor.placed_pieces.size()
	(opened[1].find_child("DeployObjectives", true, false) as Button).pressed.emit()
	assert_bool((editor.find_child("TabObjectives", true, false) as Control).is_visible_in_tree()) \
		.override_failure_message("the Objectives tab is not shown").is_true()
	assert_bool(editor.objectives_editing).override_failure_message("objective placing is not active").is_true()
	await _hover(runner, editor)
	assert_bool(editor._preview_active).override_failure_message("a terrain piece follows the cursor").is_false()
	await _click(runner)
	assert_int(editor.placed_pieces.size()).override_failure_message("the click placed a terrain piece").is_equal(pieces)


## Terrain is still placed where it belongs: on the Terrain tab the piece follows the cursor and a click drops it.
@warning_ignore('unused_parameter')
func test_the_terrain_tab_still_places_the_piece(do_skip := DisplayServer.get_name() == "headless",
		skip_reason := NO_MOUSE) -> void:
	var opened: Array = await _open_layout_step()
	var runner: GdUnitSceneRunner = opened[0]
	var dialog: TableSizeDialog = opened[1]
	var editor = dialog.layout.editor
	(dialog.find_child("ZoneCustom", true, false) as Button).pressed.emit()
	editor._on_custom_zone_clear()
	(editor.find_child("TabTerrainButton", true, false) as Button).pressed.emit()
	var pieces: int = editor.placed_pieces.size()
	await _hover(runner, editor)
	assert_bool(editor._preview_active).override_failure_message("no piece follows the cursor on the Terrain tab").is_true()
	await _click(runner)
	assert_int(editor.placed_pieces.size()).override_failure_message("the click placed nothing").is_equal(pieces + 1)
