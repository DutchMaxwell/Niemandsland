extends GdUnitTestSuite
## The picture of step 04's layout (step 65.4): a top-down board on a 3-inch grid in the editor's colours.
## Red before the step: there is no res://scripts/layout_preview.gd.

const SCRIPT := "res://scripts/layout_preview.gd"


func _script() -> GDScript:
	assert_bool(ResourceLoader.exists(SCRIPT)).override_failure_message("no layout preview").is_true()
	return load(SCRIPT) if ResourceLoader.exists(SCRIPT) else null


func test_a_6_by_4_board_keeps_its_shape_in_the_rail_box() -> void:
	var preview := _script()
	if preview == null:
		return
	var board: Rect2 = preview.call("board_rect", Vector2(6, 4), Rect2(0, 0, 660, 441))
	assert_float(board.size.x / board.size.y).is_equal_approx(1.5, 0.001)
	assert_bool(Rect2(0, 0, 660, 441).encloses(board)).is_true()


func test_three_cells_give_three_rects_on_the_board() -> void:
	var preview := _script()
	if preview == null:
		return
	var board := Rect2(10, 10, 600, 400)
	var cells: Array[Vector2i] = [Vector2i(20, 20), Vector2i(21, 20), Vector2i(15, 18)]
	var rects: Array = preview.call("cell_rects", cells, 40, Vector2(6, 4), board)
	assert_int(rects.size()).is_equal(3)
	for rect: Rect2 in rects:
		assert_bool(board.encloses(rect)).override_failure_message(str(rect)).is_true()


## Gap review 28.11. (sheet 03c): the preview is the editor's picture with its caption laid on the board's lower edge,
## not under it; the board takes the whole box (red before: the caption 6 px below the board, 28 px kept for it).
func test_the_caption_lies_on_the_boards_lower_edge() -> void:
	var layout: SetupLayout = auto_free(SetupLayout.new())
	add_child(layout)
	layout.set_table(Vector2(6, 4), "gf")
	var preview: LayoutPreview = auto_free(LayoutPreview.new())
	preview.size = Vector2(660, 440)
	add_child(preview)
	preview.show_layout(layout)
	for _i in 2:
		await get_tree().process_frame
	var board := LayoutPreview.board_rect(Vector2(6, 4), Rect2(Vector2.ZERO, preview.size))
	var caption := Rect2(preview.tagline.position, preview.tagline.size)
	assert_bool(board.grow(0.5).encloses(caption)).override_failure_message("caption %s, board %s" % [caption, board]).is_true()


## GEN-18: on way "board" the picture is the generated board's own levels and ladders, not the empty 3-inch grid
## (red before: the preview had no board_picture and drew only the grid).
func test_a_generated_board_draws_its_levels_and_ladders() -> void:
	var preview: LayoutPreview = auto_free(LayoutPreview.new())
	assert_bool(preview.has_method("board_picture")).override_failure_message("no board picture").is_true()
	if not preview.has_method("board_picture"):
		return
	var t := {"tiers": {"nx": 2, "nz": 2, "cell_in": 3.0, "level_in": [0.0, 3.0, 9.0, 0.0], "ladders": [[0.0, 1.0]]}}
	var pic: Dictionary = preview.call("board_picture", t, Rect2(0, 0, 200, 200))
	var levels: Array = pic.levels
	assert_int(levels.size()).is_equal(4)
	assert_object(levels[1][0]).is_equal(Rect2(100, 0, 100, 100))   # cell 1 = x 1, z 0
	assert_float((levels[2][1] as Color).v).is_greater((levels[1][1] as Color).v)   # 9 in reads lighter than 3 in
	assert_float((levels[1][1] as Color).v).is_greater((levels[0][1] as Color).v)
	assert_object(levels[3][1]).is_equal(levels[0][1])   # the same level, the same shade
	assert_array(pic.ladders).is_equal([[Vector2(50, 50), Vector2(150, 50)]])


## GEN-18: a real generated board (gff, 4 x 4 ft, way "board") gives the picture one shade per board cell.
func test_the_board_way_pictures_the_real_board(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "needs the rules core") -> void:
	var layout: SetupLayout = auto_free(SetupLayout.new())
	add_child(layout)
	layout.set_table(Vector2(4, 4), "gff")
	assert_bool(layout.choose("board")).is_true()
	var preview: LayoutPreview = auto_free(LayoutPreview.new())
	preview.size = Vector2(456, 456)
	add_child(preview)
	preview.show_layout(layout)
	assert_bool(preview.has_method("board_picture")).override_failure_message("no board picture").is_true()
	if not preview.has_method("board_picture"):
		return
	var t: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("boardgen_tiers", int(layout.board.seed),
		str(layout.board.theme))
	var pic: Dictionary = preview.call("board_picture", t, Rect2(0, 0, 456, 456))
	assert_int((pic.levels as Array).size()).is_equal(int(t.tiers.nx) * int(t.tiers.nz))
	assert_bool((pic.ladders as Array).is_empty()).override_failure_message("a Tiefwerk board without ladders").is_false()


## Bug 03.12.: the objective marks sat shifted down/right (one off the board, over the legend) because the preview read
## the editor's grid-origin inches as table-corner inches. A symmetric mission must stay point-symmetric about the
## board's centre and on the board (red before: no shared board_point; the old corner mapping fails both checks).
func test_symmetric_objectives_stay_symmetric_and_on_the_board() -> void:
	var layout: SetupLayout = auto_free(SetupLayout.new())
	add_child(layout)
	layout.set_table(Vector2(6, 4), "gf")
	var editor := layout.editor
	editor.set_objectives_from_table_inches([Vector2(0, 0), Vector2(-18, -12), Vector2(18, 12),
		Vector2(24, -15), Vector2(-24, 15)])
	var preview: LayoutPreview = auto_free(LayoutPreview.new())
	assert_bool(preview.has_method("board_point")).override_failure_message("no board_point").is_true()
	if not preview.has_method("board_point"):
		return
	var board := LayoutPreview.board_rect(Vector2(6, 4), Rect2(10, 10, 660, 441))
	var grid_n: int = editor._calculate_grid_dimensions().x
	var points: Array[Vector2] = []
	for objective: Vector2 in editor.mission_objectives:
		points.append(preview.call("board_point", objective + Vector2.ONE * grid_n * 1.5, grid_n, Vector2(6, 4), board))
	var centre := board.get_center()
	assert_float(points[0].distance_to(centre)).override_failure_message("centre mark %s, board centre %s" % [points[0], centre]) \
		.is_less(0.01)
	for pair: Array in [[1, 2], [3, 4]]:
		var mid: Vector2 = (points[pair[0]] + points[pair[1]]) / 2
		assert_float(mid.distance_to(centre)).override_failure_message("pair %s mid %s, centre %s" % [pair, mid, centre]).is_less(0.01)
	for p in points:
		assert_bool(board.has_point(p)).override_failure_message("mark %s off board %s" % [p, board]).is_true()


## Setup preview render (openspec/specs/table-setup/layout-preview/spec.md, ticket 3): the schematic shows until the real table's picture
## is rendered, then the picture with the overlay on it; another layout shows its schematic at once again.
## Red before: the preview had no renderer.
func test_the_render_replaces_the_schematic_once_ready_and_a_new_layout_shows_the_schematic_again() -> void:
	var layout: SetupLayout = auto_free(SetupLayout.new())
	add_child(layout)
	layout.set("biome", "alien_jungle")   # (set/get/call: red on main without a parse error)
	layout.set_table(Vector2(6, 4), "gf")
	layout.choose("generated")
	var preview: LayoutPreview = auto_free(LayoutPreview.new())
	preview.size = Vector2(660, 440)
	add_child(preview)
	preview.show_layout(layout)
	assert_bool(preview.has_method("use_renderer")).override_failure_message("no use_renderer()").is_true()
	if not preview.has_method("use_renderer"):
		return
	var renderer: TablePreviewRender = auto_free(TablePreviewRender.new())
	renderer.debounce_s = 0.3   # long enough to see the schematic first
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	var specs: Array[Dictionary] = []
	renderer.builder = func(spec: Dictionary, _current: Callable) -> Texture2D:
		specs.append(spec)
		return ImageTexture.create_from_image(image)
	add_child(renderer)
	var monitor := monitor_signals(renderer)
	preview.call("use_renderer", renderer)
	await get_tree().process_frame
	assert_bool(bool(preview.get("shows_render"))).override_failure_message("the render showed before it was built").is_false()
	await assert_signal(monitor).wait_until(2000).is_emitted("rendered", [TablePreviewRender.key_of(layout.call("preview_spec"))])
	for _i in 2:
		await get_tree().process_frame
	assert_bool(bool(preview.get("shows_render"))).override_failure_message("the render did not replace the schematic").is_true()
	assert_str(str(specs[0].get("biome"))).is_equal("alien_jungle")
	assert_str(preview.tagline.text).not_contains("GRID")
	layout.generate()   # Generate again: another table, its schematic at once
	await get_tree().process_frame
	assert_bool(bool(preview.get("shows_render"))).override_failure_message("a new layout kept the old picture").is_false()
