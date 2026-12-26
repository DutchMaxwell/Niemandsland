extends GdUnitTestSuite
## The world round a generated board's table (openspec/changes/skirmish-game-table): chosen by the board's theme, the game table fading into the dark,
## no plinth, floor or backdrop, no collider, gone with the board, shown at every preset; the background black while it shows and back when the board leaves.

const FIXTURE := "res://test/fixtures/boardgen/layout_42.txt"   # a Tiefwerk layout


class StubTable extends Node3D:   # what a board reads of table.gd: the size in feet and the resize signal
	signal table_resized(size_feet: Vector2)
	var table_size := Vector2(4, 4)


## The ruined-town board, built by the Rust core. The core is mandatory (test/core_extension_loaded_test.gd): a test that cannot build
## its board fails here in plain words, it never passes by returning early.
func _town() -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	var layout: Dictionary = core.boardgen_layout_themed(7, "ruintown") if core != null and core.has_method("boardgen_layout_themed") else {}
	assert_bool(layout.is_empty()).override_failure_message("no town board: NmlCore is not loaded (bash core/install_gdextension.sh, then re-import)").is_false()
	return layout


func _board(layout: Dictionary) -> Node3D:
	var table: StubTable = auto_free(StubTable.new())
	add_child(table)
	return BoardgenGreybox.attach(table, layout)


func _assert_setting(board: Node3D, kind: String) -> void:
	var s := board.get_node_or_null("TableSetting")
	assert_object(s).override_failure_message("a %s board stands in the void: no TableSetting" % kind).is_not_null()
	if s == null:
		return
	assert_str(str(s.get("kind"))).is_equal(kind)
	for part in ["Plinth", "Floor", "Backdrop"]:
		assert_object(s.get_node_or_null(part)).override_failure_message("the setting still builds its " + part).is_null()
	assert_int(s.find_children("*", "CollisionObject3D", true, false).size()).override_failure_message("a collider in a display-only setting").is_zero()
	var gt := s.get_node_or_null("GameTable") as BoardgenGameTable
	assert_object(gt).override_failure_message("the %s board has no game table" % kind).is_not_null()
	if gt == null:
		return
	var rim_half := 4 * 0.3048 * 0.5 + BoardgenGameTable.RIM_M
	assert_float((gt.mesh as PlaneMesh).size.x * 0.5).override_failure_message("the plane ends inside its fade band").is_greater(rim_half + BoardgenGameTable.FADE_OUT_M)
	assert_float(gt.position.y).is_equal_approx(-BoardgenGameTable.DROP_M, 0.00001)
	assert_int(gt.cast_shadow).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_str((gt.material_override as ShaderMaterial).shader.resource_path).is_equal("res://shaders/tiefwerk_game_table.gdshader")
	assert_bool(s.visible).override_failure_message("the game table hidden at the test's preset").is_true()


func test_the_setting_follows_the_board_theme() -> void:
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.DEEPWORKS)).is_equal(BoardgenSetting.UNDERCITY)
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.RUIN_TOWN)).is_equal(BoardgenSetting.TOWN)
	assert_str(BoardgenSetting.kind_for("temperate_grassland")).is_empty()


func test_a_tiefwerk_board_lies_on_the_game_table_and_takes_it_along() -> void:
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	_assert_setting(board, "undercity_hall")
	var table := board.get_parent()
	table.remove_child(board)
	board.free()
	assert_int(table.find_children("TableSetting", "", true, false).size()).is_zero()


func test_a_town_board_lies_on_the_game_table() -> void:
	var layout := _town()
	if layout.is_empty():
		return   # (_town() has failed the test)
	var board := _board(layout)
	_assert_setting(board, "town_square")
	board.get_parent().remove_child(board)
	board.free()


func test_the_game_table_shows_at_medium_and_follows_the_table_rim() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	assert_object(settings).override_failure_message("no GraphicsSettings autoload").is_not_null()
	if settings == null:
		return
	var was: int = settings.current_preset
	settings.current_preset = 2   # MEDIUM
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var s := board.get_node_or_null("TableSetting") as Node3D
	var gt := board.get_node_or_null("TableSetting/GameTable") as BoardgenGameTable
	assert_bool(s != null and s.visible).override_failure_message("no game table at Medium").is_true()
	if gt != null:
		var mat := gt.material_override as ShaderMaterial
		assert_float(float(mat.get_shader_parameter("mip_bias"))).override_failure_message("Medium reads the 2048 px top mip").is_equal(1.0)
		(board.get_parent() as StubTable).table_resized.emit(Vector2(6, 4))   # the table grows under the board: the fade follows its rim
		assert_vector(mat.get_shader_parameter("rim_half")).is_equal_approx(Vector2(6, 4) * 0.3048 * 0.5 + Vector2.ONE * BoardgenGameTable.RIM_M, Vector2.ONE * 0.0001)
	board.get_parent().remove_child(board)
	board.free()
	settings.current_preset = was


func test_the_background_is_black_while_the_table_shows_and_comes_back_when_the_board_leaves() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_BG
	env.reflected_light_source = Environment.REFLECTION_SOURCE_BG
	env.fog_sky_affect = 0.6
	var cam: Camera3D = auto_free(Camera3D.new())
	cam.environment = env
	add_child(cam)
	cam.make_current()
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	assert_int(env.background_mode).override_failure_message("the sky drawn beyond the game table").is_equal(Environment.BG_COLOR)
	assert_object(env.background_color).is_equal(Color.BLACK)
	assert_float(env.fog_sky_affect).override_failure_message("the fog tints the dark").is_zero()
	assert_int(env.ambient_light_source).override_failure_message("the board lost its ambient light (the black background)").is_equal(Environment.AMBIENT_SOURCE_SKY)
	assert_int(env.reflected_light_source).is_equal(Environment.REFLECTION_SOURCE_SKY)
	board.get_parent().remove_child(board)
	board.free()
	assert_int(env.background_mode).override_failure_message("the dark outlived its board").is_equal(Environment.BG_SKY)
	assert_int(env.ambient_light_source).is_equal(Environment.AMBIENT_SOURCE_BG)
	assert_int(env.reflected_light_source).is_equal(Environment.REFLECTION_SOURCE_BG)
	assert_float(env.fog_sky_affect).is_equal_approx(0.6, 0.0001)
	remove_child(cam)


class StubMain extends Node3D:   # what the setting reads of main.gd: the RenderState that owns the table's Environment values
	var render_state: RenderState


func test_in_the_game_the_dark_is_the_render_states_game_table_layer_held_by_one_board() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var main: StubMain = auto_free(StubMain.new())
	main.render_state = RenderState.new(env)
	add_child(main)
	var table := StubTable.new()
	main.add_child(table)
	var layout: Dictionary = str_to_var(FileAccess.get_file_as_string(FIXTURE))
	var first := BoardgenGreybox.attach(table, layout)
	assert_int(main.render_state.effective("background_mode")).override_failure_message("no game_table layer in the game").is_equal(Environment.BG_COLOR)
	assert_int(env.background_mode).is_equal(Environment.BG_COLOR)
	main.render_state.set_layer("reference", {"background_mode": Environment.BG_SKY})   # a preset change re-applies the reference sky
	assert_int(env.background_mode).override_failure_message("the reference layer brought the sky back over the dark").is_equal(Environment.BG_COLOR)
	var second := BoardgenGreybox.attach(table, layout)   # a re-attach: the new board is ready before the old one leaves
	table.remove_child(first)
	first.free()
	assert_int(env.background_mode).override_failure_message("the old board took the new board's dark along").is_equal(Environment.BG_COLOR)
	table.remove_child(second)
	second.free()
	assert_int(env.background_mode).override_failure_message("the dark outlived the last board").is_equal(Environment.BG_SKY)


func test_the_game_table_shows_the_sets_mean_colour_flat_while_the_kit_is_not_cached() -> void:
	for theme: String in BoardgenGameTable.LOOK:
		var gt: BoardgenGameTable = auto_free(BoardgenGameTable.make(theme, Vector2(4, 4)))
		var mat := gt.material_override as ShaderMaterial
		var cached := not BoardgenGameTable.textures(theme).is_empty()
		assert_bool(bool(mat.get_shader_parameter("textured"))).is_equal(cached)
		var mean: Array = JSON.parse_string(FileAccess.get_file_as_string(BoardgenKit.manifest_path_of(BoardgenGameTable.LOOK[theme]["kit"])))["sets"][BoardgenTheme.GAME_TABLE_SET]["albedo_mean_srgb"]
		assert_object(mat.get_shader_parameter("flat_tone")).is_equal(Color(mean[0], mean[1], mean[2]))
	assert_object(BoardgenGameTable.make("temperate_grassland", Vector2(4, 4))).is_null()


func test_the_setup_preview_lays_the_board_without_its_setting() -> void:
	var table: StubTable = auto_free(StubTable.new())
	add_child(table)
	var board: Node3D = await BoardgenGreybox.preview(table, str_to_var(FileAccess.get_file_as_string(FIXTURE)), "tiefwerk", func() -> bool: return true, 10.0)
	assert_object(board).override_failure_message("the preview laid no board").is_not_null()
	if board == null:
		return
	assert_object(board.get_node_or_null("TableSetting")).override_failure_message("the setup preview builds the hall round its board").is_null()
	table.remove_child(board)
	board.free()


## Create pressed while the preview's board is built: the page goes, and who asked for the picture goes with it.
func test_the_setup_preview_of_a_closed_page_asks_nobody_and_leaves_no_board() -> void:
	var page := Node.new()
	var table := StubTable.new()
	page.add_child(table)
	add_child(page)
	var asked_after := [0]
	var boards := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var got: Array = []
	var ask := func() -> bool:
		asked_after[0] += 0 if is_instance_valid(table) else 1
		return true
	(func() -> void: got.append(await BoardgenGreybox.preview(table, str_to_var(FileAccess.get_file_as_string(FIXTURE)), "tiefwerk", ask, 10.0))).call()
	page.free()
	var until := Time.get_ticks_msec() + 20000
	while got.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(got).override_failure_message("the preview of a closed page laid a board, or never came to its end").is_equal([null])
	assert_int(asked_after[0]).override_failure_message("the preview asked somebody who is gone with its page").is_equal(0)
	assert_float(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)).override_failure_message("the board of a closed page stays").is_less_equal(boards)


func test_neither_the_hall_nor_the_square_is_built_any_more() -> void:
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	assert_object(board.get_node_or_null("TableSetting/Backdrop")).override_failure_message("the hall is still built").is_null()
	board.get_parent().remove_child(board)
	board.free()
	var layout := _town()
	if layout.is_empty():
		return   # (_town() has failed the test)
	board = _board(layout)
	assert_object(board.get_node_or_null("TableSetting/Backdrop")).override_failure_message("the square is still built").is_null()
	board.get_parent().remove_child(board)
	board.free()


func test_box_reach_stops_at_the_nearest_face() -> void:
	var box := AABB(Vector3(-1, 0, -1), Vector3(2, 1, 2))
	assert_float(preload("res://scripts/camera_controller.gd").box_reach(Vector3.ZERO, Vector3(1, 0, 0), box)).is_equal_approx(1.0, 0.0001)
	assert_float(preload("res://scripts/camera_controller.gd").box_reach(Vector3(0, -0.5, 0), Vector3(0, 1, 0), box)).is_equal_approx(1.5, 0.0001)
	assert_float(preload("res://scripts/camera_controller.gd").box_reach(Vector3.ZERO, Vector3(0.6, 0.8, 0), box)).is_equal_approx(1.25, 0.0001)

