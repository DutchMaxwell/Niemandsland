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


func test_a_venue_is_shown_at_high_and_ultra_on_forward_plus_only() -> void:
	assert_bool(BoardgenSetting.shown_at(3, "forward_plus")).is_true()
	assert_bool(BoardgenSetting.shown_at(4, "forward_plus")).is_true()
	assert_bool(BoardgenSetting.shown_at(2, "forward_plus")).is_false()
	assert_bool(BoardgenSetting.shown_at(4, "gl_compatibility")).is_false()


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


func test_the_undercity_hall_plan_is_seeded_and_stays_off_the_table_and_inside_the_floor() -> void:
	var a := BoardgenSettingUndercity.plan(42)
	assert_str(var_to_str(a)).override_failure_message("the hall moves between two builds of one board").is_equal(var_to_str(BoardgenSettingUndercity.plan(42)))
	assert_int(a.size()).override_failure_message("one MultiMesh per module: over the draw-call budget").is_less_equal(20)
	var table_half := 4.0 * 0.3048 * 0.5 + 0.5
	for module: String in a:
		for item: Dictionary in a[module]:
			var p: Vector3 = (item["xf"] as Transform3D).origin
			assert_bool(absf(p.x) > table_half or absf(p.z) > table_half).override_failure_message("%s on the table" % module).is_true()
			assert_float(Vector2(p.x, p.z).length()).is_less(BoardgenSetting.FLOOR_HALF_M * 0.5)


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


func test_the_town_square_plan_is_seeded_and_stays_off_the_table_and_inside_the_floor() -> void:
	var a := BoardgenSettingTown.plan(7)
	assert_str(var_to_str(a)).override_failure_message("the square moves between two builds of one board").is_equal(var_to_str(BoardgenSettingTown.plan(7)))
	assert_int(a.size()).override_failure_message("one MultiMesh per module: over the draw-call budget").is_less_equal(20)
	var table_half := 4.0 * 0.3048 * 0.5 + 0.5
	for module: String in a:
		assert_bool(module.begins_with("dr_")).override_failure_message("%s is no dressing-kit module" % module).is_true()
		for item: Dictionary in a[module]:
			var p: Vector3 = (item["xf"] as Transform3D).origin
			assert_bool(absf(p.x) > table_half or absf(p.z) > table_half).override_failure_message("%s on the table" % module).is_true()
			assert_float(Vector2(p.x, p.z).length()).is_less(BoardgenSetting.FLOOR_HALF_M * 0.5)


func _venues(on: bool) -> void:
	ProjectSettings.set_setting(BoardgenSetting.VENUES_SETTING, on)


func after_test() -> void:
	_venues(false)


func _assert_venue(board: Node3D, kind: String) -> void:
	var s := board.get_node_or_null("TableSetting")
	assert_object(s).override_failure_message("a %s board without its venue" % kind).is_not_null()
	if s == null:
		return
	assert_str(str(s.get("kind"))).is_equal(kind)
	var hero := ["Room/Screen0", "Room/Screen1", "Room/Screen2", "Room/Ribs", "Room/AlcoveBack", "Room/CoolantPipes", "Room/Tracery", "Room/Transom", "Room/LouvreFrame", "Room/LouvreGlow", "Room/LouvreShaft", "Room/LouvreShaftLow", "Room/WashTrough", "Room/Drums", "Room/SumpGrating", "Room/Chains", "Table/DiceTin", "Table/Board", "Table/Rivets"] if kind == BoardgenVenue.FOUNDRY_VAULT else ["Room/WallHero", "Room/Window", "Room/Window2", "Room/HearthBreast", "Room/Embers", "Room/SettleBack", "Room/Cloak1", "Room/Cloak2", "Room/Sacks", "Room/Flames", "Room/Logs", "Table/Trestle", "Table/CandleFlame", "Room/Stillage", "Room/KitchenDoor", "Room/DoorSliver", "Room/WindowLeft", "Table/Cup", "Table/Dice", "Table/Board", "Table/Strap"]
	for part in ["Room/Floor", "Room/Ceiling", "Room/WallEntrance", "Room/WallLeft", "Room/WallRight", "Table/Top"] + hero:
		assert_object(s.get_node_or_null(part)).override_failure_message("the venue has no " + part).is_not_null()
	assert_object(s.get_node_or_null("Backdrop")).override_failure_message("the hall's backdrop in a venue").is_null()
	assert_int(s.find_children("*", "CollisionObject3D", true, false).size()).override_failure_message("a collider in a display-only venue").is_zero()
	for mesh: Node in s.find_children("*", "GeometryInstance3D", true, false):
		var g := mesh as GeometryInstance3D
		var mat := g.material_override
		var unshaded := (mat is BaseMaterial3D and (mat as BaseMaterial3D).shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED) or (mat is ShaderMaterial and (mat as ShaderMaterial).shader.code.contains("unshaded"))
		assert_bool(unshaded).override_failure_message("%s takes the game's light" % g.name).is_true()
		assert_int(g.cast_shadow).override_failure_message("%s casts a shadow on the board" % g.name).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	var top := s.get_node_or_null("Table/Top") as MeshInstance3D
	if top != null:   # one table for the board and both 32 in trays beside it (x +-1.477)
		assert_vector((top.mesh as BoxMesh).size).is_equal(Vector3(3.40, 0.075, 1.60))
		assert_float(top.position.y + 0.0375).is_equal_approx(-0.010 - BoardgenVenue.SEAM_DROP, 0.0005)   # boards / plates over it
	var floor_box := s.get_node_or_null("Room/Floor") as MeshInstance3D
	if floor_box != null:
		assert_float(floor_box.position.y + (floor_box.mesh as BoxMesh).size.y * 0.5).is_equal_approx(-0.80, 0.0005)


func test_the_venues_switch_is_off_by_default_and_picks_the_rooms_when_on() -> void:
	assert_bool(BoardgenSetting.venues_on()).override_failure_message("the venues are on before their acceptance").is_false()
	_venues(true)
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.DEEPWORKS)).is_equal(BoardgenVenue.FOUNDRY_VAULT)
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.RUIN_TOWN)).is_equal(BoardgenVenue.WATCHMANS_INN)
	assert_str(BoardgenSetting.kind_for("temperate_grassland")).is_empty()


func test_a_tiefwerk_board_stands_in_the_foundry_vault_and_takes_it_along() -> void:
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	_assert_venue(board, BoardgenVenue.FOUNDRY_VAULT)
	var table := board.get_parent()
	table.remove_child(board)
	board.free()
	assert_int(table.find_children("TableSetting", "", true, false).size()).is_zero()


func test_a_town_board_stands_in_the_watchmans_inn() -> void:
	var layout := _town()
	if layout.is_empty():
		return   # (_town() has failed the test)
	_venues(true)
	var board := _board(layout)
	_assert_venue(board, BoardgenVenue.WATCHMANS_INN)
	board.get_parent().remove_child(board)
	board.free()


func test_the_room_box_holds_the_table_and_the_trays() -> void:
	var size := BoardgenVenue.ROOM_MAX - BoardgenVenue.ROOM_MIN
	assert_vector(size).is_equal_approx(Vector2(6.80, 6.00), Vector2(0.001, 0.001))
	assert_float(BoardgenVenue.TABLE_TOP_M.x * 0.5).override_failure_message("the trays (x +-1.477) hang over the table's ends").is_greater(1.477)
	assert_float(BoardgenVenue.ROOM_MIN.x).is_less(-BoardgenVenue.TABLE_TOP_M.x * 0.5 - 1.0)
	assert_float(BoardgenVenue.ROOM_MAX.x).is_greater(BoardgenVenue.TABLE_TOP_M.x * 0.5 + 1.0)


func test_the_board_lies_on_a_dark_carrier_panel() -> void:
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var carrier := board.get_node_or_null("TableSetting/Table/Carrier") as MeshInstance3D
	assert_object(carrier).override_failure_message("the board sits on the bare table top").is_not_null()
	if carrier != null:
		assert_vector((carrier.mesh as BoxMesh).size).is_equal(BoardgenVenue.CARRIER_M)
		assert_float(carrier.position.y + BoardgenVenue.CARRIER_M.y * 0.5).is_equal_approx(-0.001, 0.0005)
	board.get_parent().remove_child(board)
	board.free()


func test_the_rim_takes_the_venue_frame_while_shown_and_gives_it_back() -> void:
	var table: StubTable = auto_free(StubTable.new())
	add_child(table)
	var rim := MeshInstance3D.new()
	var own := StandardMaterial3D.new()
	rim.set_meta("graphics_frame_original", own)
	rim.material_override = own
	table.add_child(rim)
	BoardgenVenue.dress_table(table, BoardgenVenue.FOUNDRY_VAULT, true)
	assert_object(rim.material_override).override_failure_message("the rim keeps the table's wood in the vault").is_not_same(own)
	assert_that((rim.material_override as StandardMaterial3D).albedo_color).is_equal(BoardgenVenue.LOOK[BoardgenVenue.FOUNDRY_VAULT]["rim"])
	BoardgenVenue.dress_table(table, BoardgenVenue.FOUNDRY_VAULT, false)
	assert_object(rim.material_override).is_same(own)


func _tray(at: Vector3) -> Node3D:
	var tray: Node3D = auto_free(Node3D.new())
	tray.add_child(MeshInstance3D.new())
	add_child(tray)
	tray.global_position = at
	var style: Node3D = preload("res://scripts/visual/army_tray_style.gd").new()
	style.name = "ArmyTrayStyle"
	tray.add_child(style)
	style.setup(Vector2(0.8128, 0.8128), Color.RED)
	return style


func test_a_tray_on_the_long_table_drops_its_support_and_one_beside_it_stands_on_the_floor() -> void:
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var s := board.get_node("TableSetting") as BoardgenSetting
	s.visible = true   # (High in the game; the test run's preset may be lower)
	var on_table := _tray(Vector3(1.07, 0.0, 0.0))   # players 1 and 2: on the table
	var beside := _tray(Vector3(0.0, 0.0, 1.07))   # players 3 and 4: beside it
	get_tree().call_group(BoardgenVenue.TRAY_GROUP, "_refresh")
	assert_bool((on_table.get_node("TraySupport") as Node3D).visible).override_failure_message("a tray on the table on legs of its own").is_false()
	var leg := beside.get_node("TraySupport").get_child(1) as Node3D
	assert_float(leg.global_position.y - 0.125 * leg.scale.y).override_failure_message("a tray beside the table on legs in the air").is_equal_approx(BoardgenVenue.FLOOR_Y, 0.002)
	board.get_parent().remove_child(board)
	board.free()
	get_tree().call_group(BoardgenVenue.TRAY_GROUP, "_refresh")
	assert_float(leg.scale.y).override_failure_message("the venue left, the legs stayed long").is_equal_approx(1.0, 0.001)


func test_a_tray_keeps_its_support_without_a_venue() -> void:
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))   # the switch off: the hall, no venue
	var style := _tray(Vector3(1.07, 0.0, 0.0))
	get_tree().call_group(BoardgenVenue.TRAY_GROUP, "_refresh")
	var leg := style.get_node("TraySupport").get_child(1) as Node3D
	assert_float(leg.scale.y).is_equal_approx(1.0, 0.001)
	assert_float(leg.position.y).is_equal_approx(-0.21, 0.001)
	board.get_parent().remove_child(board)
	board.free()


func test_box_reach_stops_at_the_nearest_face() -> void:
	var box := AABB(Vector3(-1, 0, -1), Vector3(2, 1, 2))
	assert_float(preload("res://scripts/camera_controller.gd").box_reach(Vector3.ZERO, Vector3(1, 0, 0), box)).is_equal_approx(1.0, 0.0001)
	assert_float(preload("res://scripts/camera_controller.gd").box_reach(Vector3(0, -0.5, 0), Vector3(0, 1, 0), box)).is_equal_approx(1.5, 0.0001)
	assert_float(preload("res://scripts/camera_controller.gd").box_reach(Vector3.ZERO, Vector3(0.6, 0.8, 0), box)).is_equal_approx(1.25, 0.0001)


func _camera_pivot() -> Node3D:
	var pivot: Node3D = auto_free(preload("res://scripts/camera_controller.gd").new())
	var camera := Camera3D.new()
	camera.name = "Camera3D"
	pivot.add_child(camera)
	add_child(pivot)
	pivot.set_process(false)
	camera.current = true
	return pivot


func test_the_camera_stays_in_the_room_at_the_widest_zoom() -> void:
	var pivot := _camera_pivot()
	pivot.set("camera_box", BoardgenVenue.CAMERA_BOX)
	for view: Array in [[-10.0, 0.0], [-10.0, 90.0], [-45.0, 200.0], [-80.0, 0.0]]:
		pivot.set("_pitch", view[0])
		pivot.set("_yaw", view[1])
		pivot.call("set_zoom", 25.0)
		pivot.call("_apply_camera_transform")
		var at := (pivot.get_node("Camera3D") as Camera3D).global_position
		assert_bool(BoardgenVenue.CAMERA_BOX.grow(0.001).has_point(at)).override_failure_message("pitch %s yaw %s: the camera left the room at %s" % [view[0], view[1], at]).is_true()


func test_a_shown_venue_holds_the_camera_and_lets_it_go_with_the_board() -> void:
	var pivot := _camera_pivot()
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var s := board.get_node("TableSetting") as BoardgenSetting
	s.call("_hold_camera", true)
	assert_bool((pivot.get("camera_box") as AABB).has_volume()).override_failure_message("a venue without a camera box").is_true()
	board.get_parent().remove_child(board)
	board.free()
	assert_bool((pivot.get("camera_box") as AABB).has_volume()).override_failure_message("the camera stays boxed after the board left").is_false()


func test_the_vault_arches_are_pointed_and_stand_on_their_feet() -> void:
	var pts := BoardgenVenueVault.arch_points(1.0, 0.8, 1.36, 1.5)
	var first: Vector2 = pts[0]
	var last: Vector2 = pts[pts.size() - 1]
	assert_vector(first).is_equal_approx(Vector2(0.2, 1.5), Vector2.ONE * 0.001)
	assert_vector(last).is_equal_approx(Vector2(1.8, 1.5), Vector2.ONE * 0.001)
	var apex: Vector2 = pts[BoardgenVenueVault.SEGMENTS]
	assert_float(apex.x).is_equal_approx(1.0, 0.001)
	for p: Vector2 in pts:
		assert_float(p.y).is_less_equal(apex.y + 0.0001)
	var before: Vector2 = pts[BoardgenVenueVault.SEGMENTS - 1]
	assert_float(before.y).override_failure_message("a round arch, not a pointed one").is_less(apex.y - 0.01)


func test_the_vault_keeps_out_of_the_camera_box() -> void:
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var room := board.get_node("TableSetting/Room") as Node3D
	var box := BoardgenVenue.CAMERA_BOX
	for g: Node in room.find_children("*", "GeometryInstance3D", true, false):
		var aabb := (g as GeometryInstance3D).get_aabb()
		aabb = room.global_transform.affine_inverse() * (g as Node3D).global_transform * aabb
		if g.name in ["Floor", "Ceiling"]:
			continue
		assert_bool(aabb.intersects(box)).override_failure_message("%s stands in the camera box: %s" % [g.name, aabb]).is_false()
	board.get_parent().remove_child(board)
	board.free()


func test_the_glow_of_hearth_and_smelter_stays_below_the_skyline() -> void:
	_venues(true)
	for fixture: Dictionary in [{"layout": str_to_var(FileAccess.get_file_as_string(FIXTURE)), "node": "Room/SmelterSlit"}, {"layout": _town(), "node": "Room/Embers"}]:
		if (fixture["layout"] as Dictionary).is_empty():
			continue   # (_town() has failed the test)
		var board := _board(fixture["layout"])
		var glow := board.get_node_or_null("TableSetting/" + fixture["node"]) as MeshInstance3D
		assert_object(glow).is_not_null()
		if glow != null:
			var top := glow.position.y + (glow.mesh as BoxMesh).size.y * 0.5 - BoardgenVenue.FLOOR_Y
			assert_float(top).override_failure_message("%s glows %.2f m over the floor" % [fixture["node"], top]).is_less(0.6)
		board.get_parent().remove_child(board)
		board.free()


## The venue's big surfaces take the room's own light (six lights, venue-local) and the kit's tiling sets, never the game's lights.
func test_the_venue_surfaces_take_the_rooms_own_six_lights() -> void:
	_venues(true)
	for fixture: Dictionary in [{"layout": str_to_var(FileAccess.get_file_as_string(FIXTURE)), "parts": ["Room/Floor", "Room/WallLeft", "Room/Screen0", "Table/Top"]}, {"layout": _town(), "parts": ["Room/Floor", "Room/WallHero", "Table/Top"]}]:
		if (fixture["layout"] as Dictionary).is_empty():
			continue   # (_town() has failed the test)
		var board := _board(fixture["layout"])
		for part: String in fixture["parts"]:
			var g := board.get_node_or_null("TableSetting/" + part) as GeometryInstance3D
			var mat := g.material_override as ShaderMaterial if g != null else null
			assert_object(mat).override_failure_message("%s has no venue surface" % part).is_not_null()
			if mat != null:
				assert_int((mat.get_shader_parameter("light_pos") as Array).size()).override_failure_message("%s: not the room's six lights" % part).is_equal(6)
				assert_float(float(mat.get_shader_parameter("ceiling_y"))).is_greater(0.0)
		board.get_parent().remove_child(board)
		board.free()


## Every texture set a venue surface uses has its mean albedo in the venue manifest: the surface's tone stays its mean colour with the
## texture on (tex_gain = 1 / mean), whatever the scan's own brightness.
func test_every_venue_set_has_its_mean_albedo() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(BoardgenKit.manifest_path_of("venues")))
	var sets: Dictionary = data.get("sets", {}) if data is Dictionary else {}
	for kind: String in BoardgenVenue.SETS:
		for surface: String in BoardgenVenue.SETS[kind]:
			var set_name: String = BoardgenVenue.SETS[kind][surface]
			var entry: Dictionary = sets.get(set_name, {})
			assert_bool(entry.has("albedo_mean")).override_failure_message("%s has no albedo_mean in the venue manifest" % set_name).is_true()
			assert_float(float(entry.get("albedo_mean", 0.0))).is_between(0.01, 0.5)
			assert_float(float(BoardgenVenue._set_means().get(set_name, 0.0))).is_equal_approx(float(entry.get("albedo_mean", -1.0)), 0.0001)


func test_a_bake_gives_the_named_parts_its_mesh_and_lightmap() -> void:
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var s := board.get_node("TableSetting") as BoardgenSetting
	var baked := Node3D.new()
	for part_name in ["Room__Floor", "Room__Ribs", "Room__NoSuchPart"]:
		var mi := MeshInstance3D.new()
		mi.name = part_name
		mi.mesh = BoxMesh.new()
		baked.add_child(mi)
	var lightmap := ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGB8))
	assert_int(BoardgenVenue.apply_bake(s, baked, lightmap)).override_failure_message("the bake reached the wrong parts").is_equal(2)
	var floor_part := s.get_node("Room/Floor") as MeshInstance3D
	assert_bool((floor_part.material_override as ShaderMaterial).get_shader_parameter("use_lightmap")).is_true()
	assert_object(floor_part.mesh).is_same((baked.get_node("Room__Floor") as MeshInstance3D).mesh)
	assert_object(s.get_node("Room/Ribs") as MeshInstance3D).override_failure_message("the ribs' MultiMesh kept its instances").is_not_null()
	baked.free()
	board.get_parent().remove_child(board)
	board.free()


## A section turned in place keeps its shape: Basis(axis, angle).scaled(size) would scale along the world's axes after the turn, and a
## diagonal came or a tilted louvre slat comes out sheared, a tracery ring lies flat in the wall instead of standing in it.
func test_a_turned_section_keeps_its_shape() -> void:
	for case: Array in [[Vector3.BACK, PI * 0.25, Vector3(0.4, 0.008, 0.01)], [Vector3.BACK, 0.6, Vector3(0.14, 0.03, 0.9)], [Vector3.RIGHT, PI * 0.5, Vector3(0.46, 0.06, 0.46)]]:
		var b := BoardgenVenue.turned(case[0], case[1], case[2])
		for pair: Array in [[b.x, b.y], [b.x, b.z], [b.y, b.z]]:
			assert_float(absf((pair[0] as Vector3).normalized().dot((pair[1] as Vector3).normalized()))).override_failure_message("sheared: %s" % b).is_less(0.0001)
		assert_vector(Vector3(b.x.length(), b.y.length(), b.z.length())).is_equal_approx(case[2], Vector3.ONE * 0.0001)
	assert_float(absf(BoardgenVenue.turned(Vector3.RIGHT, PI * 0.5, Vector3(0.46, 0.06, 0.46)).y.normalized().z)).override_failure_message("a ring lies flat").is_greater(0.999)


## The bake's own lights (tools/boardgen/venue_bake_export.gd hands them to Blender with the room's six): each one well-formed and inside
## its room, so a bake never lights a venue from outside its walls.
func test_the_bake_lights_stand_inside_their_room() -> void:
	for kind: String in BoardgenVenue.BAKE_LIGHTS:
		var h: float = BoardgenVenue.LOOK[kind]["height"]
		for l: Array in BoardgenVenue.BAKE_LIGHTS[kind]:
			assert_int(l.size()).is_equal(4)
			var at: Vector3 = l[0]
			assert_bool(at.x > BoardgenVenue.ROOM_MIN.x and at.x < BoardgenVenue.ROOM_MAX.x and at.y > BoardgenVenue.FLOOR_Y and at.y < BoardgenVenue.FLOOR_Y + h).override_failure_message("%s: a bake light outside the room at %s" % [kind, at]).is_true()
			assert_float(float(l[1])).is_greater(0.0)
			assert_float(float(l[3])).is_greater(0.0)


## The vault's surfaces wear their age: gunmetal plate with rust streaks and worn spots, a cracked concrete floor; a small detail's foot
## darkens where it stands.


## The vault's surfaces wear their age: gunmetal plate with rust streaks and worn spots, a cracked concrete floor.
func test_the_vault_wears_rust_wear_and_cracks() -> void:
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var floor_mat := (board.get_node("TableSetting/Room/Floor") as GeometryInstance3D).material_override as ShaderMaterial
	assert_that(floor_mat.get_shader_parameter("cracks")).override_failure_message("the vault's floor is not cracked").is_equal(1.0)
	var wall := (board.get_node("TableSetting/Room/WallLeft") as GeometryInstance3D).material_override as ShaderMaterial
	assert_bool(wall.get_shader_parameter("rust") is float and float(wall.get_shader_parameter("rust")) > 0.0).override_failure_message("the vault's iron has no rust streaks").is_true()
	board.get_parent().remove_child(board)
	board.free()


## The inn's old plaster is stained and smoked, darker against its timbers than a fresh wall.
func test_the_inns_plaster_is_stained() -> void:
	var layout := _town()
	if layout.is_empty():
		return   # (_town() has failed the test)
	_venues(true)
	var board := _board(layout)
	var wall := (board.get_node("TableSetting/Room/WallHero") as GeometryInstance3D).material_override as ShaderMaterial
	assert_bool(wall.get_shader_parameter("grime") is float and float(wall.get_shader_parameter("grime")) >= 0.6).override_failure_message("the inn's plaster is clean").is_true()


## A part standing inside another bakes its hidden faces black, and the game shows them where the scan is smaller than its box: the
## vault's stations stand clear of the pilasters and of each other.
func test_the_vault_stations_stand_clear_of_the_pilasters() -> void:
	_venues(true)
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var room := board.get_node_or_null("TableSetting/Room")
	assert_object(room).is_not_null()
	if room != null:
		var boxes := {}
		for node: Node in room.get_children():
			var mi := node as MeshInstance3D
			if mi != null and mi.mesh != null and (str(mi.name).begins_with("Pilaster") or str(mi.name) in ["SmelterFront", "CoalBunker", "old_military_compressor"]):
				boxes[str(mi.name)] = mi.transform * mi.mesh.get_aabb()
		assert_int(boxes.size()).is_greater_equal(7)
		for a: String in boxes:
			for b: String in boxes:
				if a < b and not (a.begins_with("Pilaster") and b.begins_with("Pilaster")):
					var overlap: AABB = (boxes[a] as AABB).intersection(boxes[b])
					assert_float(overlap.get_volume()).override_failure_message("%s stands inside %s" % [a, b]).is_less(0.0001)
	board.get_parent().remove_child(board)
	board.free()

## Every face of a hero shape faces out (BoardgenVenueShapes): Godot's front faces wind clockwise seen from the front, and each vertex
## normal leans the way its face looks; a prism of either winding, a closed band and an open band (an arch's moulding).
func test_a_venue_shape_faces_out_on_every_side() -> void:
	var square := PackedVector2Array([Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)])
	var cases: Array = []
	for outline: PackedVector2Array in [square, PackedVector2Array([square[3], square[2], square[1], square[0]])]:
		var st := BoardgenVenueShapes.begin()
		BoardgenVenueShapes.add_prism(st, outline, 0.0, 0.5)
		cases.append(st)
	var ring := BoardgenVenueShapes.begin()
	BoardgenVenueShapes.add_ring(ring, BoardgenVenueShapes.circle(Vector2.ZERO, 1.0, 24), BoardgenVenueShapes.circle(Vector2.ZERO, 1.3, 24), 0.0, 0.2, true)
	cases.append(ring)
	var arch := PackedVector2Array()
	for k in 9:
		arch.append(Vector2(-cos(PI * k / 8.0), sin(PI * k / 8.0)))
	var band := BoardgenVenueShapes.begin()
	BoardgenVenueShapes.add_ring(band, BoardgenVenueShapes.offset_path(arch, -0.1), BoardgenVenueShapes.offset_path(arch, 0.1), 0.0, 0.2, false)
	cases.append(band)
	for st: SurfaceTool in cases:
		var arrays := st.commit().surface_get_arrays(0)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		assert_int(v.size()).is_greater(0)
		assert_int((arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size()).override_failure_message("no first UV: the bake's lightmap would land on it").is_equal(v.size())
		for i in range(0, v.size(), 3):
			var face := (v[i + 1] - v[i]).cross(v[i + 2] - v[i])
			for j in 3:
				assert_float(face.dot(n[i + j])).override_failure_message("a back face at %s" % v[i]).is_less(0.0)
	var shared := BoardgenVenueShapes.begin()   # a part shares its vertices: one lightmap island per surface, not per triangle
	BoardgenVenueShapes.add_ring(shared, BoardgenVenueShapes.circle(Vector2.ZERO, 1.0, 24), BoardgenVenueShapes.circle(Vector2.ZERO, 1.3, 24), 0.0, 0.2, true)
	var part := BoardgenVenueShapes.part(auto_free(Node3D.new()), "Ring", shared, StandardMaterial3D.new())
	var arr := part.mesh.surface_get_arrays(0)
	var index: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	assert_bool(index.size() > 0 and (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() < index.size() / 2).override_failure_message("one bake island per triangle").is_true()


## The vault's foil cut and its moulding share one outline: just inside BoardgenVenueShapes.foil a point is in the shader's foil, just
## outside it is not (shaders/venue_vault_web.gdshader in_foil); the top lobe reaches the full radius.
func test_a_foil_outline_follows_the_screens_cut() -> void:
	for lf: Array in [[4, 0.42], [5, 0.38]]:
		var r := 0.33
		var at := r * (1.0 - float(lf[1]))
		var inside := func(p: Vector2) -> bool:
			var seg := TAU / float(lf[0])
			var ang := fposmod(atan2(p.y, p.x) - PI * 0.5 + seg * 0.5, seg) - seg * 0.5
			return p.length() < at * 0.55 or (Vector2(cos(ang), sin(ang)) * p.length()).distance_to(Vector2(at, 0.0)) < r * float(lf[1])
		var outline := BoardgenVenueShapes.foil(Vector2.ZERO, r, lf[0], lf[1], 0.0, 60)
		assert_float(outline[15].y).is_equal_approx(r, 0.0001)
		for p: Vector2 in outline:
			assert_bool(inside.call(p * 0.98) and not inside.call(p * 1.02)).override_failure_message("the moulding leaves the cut at %s" % p).is_true()

