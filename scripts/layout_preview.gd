class_name LayoutPreview
extends Control
## The picture on step 04's rail: the table top-down on a 3-inch grid, the terrain cells in the layout editor's own
## colours; for a generated board (GEN-18) its levels top-down, its cover cells and ladders. Over it, in both views
## of its Terrain / Zones toggle, the deployment zones and the objectives' seize rings exactly where and as large as
## the table's overlay will place them (`setup_shapes`).
## Draws from a SetupLayout and redraws on its `changed`.

const INCH := 12.0
const GRID := 3.0
const EditorGrid := preload("res://scripts/map_layout_grid.gd")
const Terrain := preload("res://scripts/map_layout.gd").TerrainType   # the editor's own lines: the picture is its picture
const Overlay := preload("res://scripts/terrain_overlay.gd")   # the table's zones and rings: the picture draws the same
const DOTS := [Vector2(0.3, 0.3), Vector2(0.7, 0.45), Vector2(0.4, 0.75)]   # forest / dangerous texture in a cell

const LOW := Color("1b262d")    # GEN-18: a board cell at ground level ...
const HIGH := Color("c9cfc4")   # ... and at TOP_IN and above; levels between are shaded in between
const TOP_IN := 12.0

var layout: SetupLayout
var tagline: Label
var _board_code := ""   # GEN-18: the generated board the cached `_board_tiers` belong to
var _board_tiers := {}
## The real table's picture (openspec/specs/table-setup/layout-preview/spec.md): under the overlay once ready, the schematic until then.
var renderer: TablePreviewRender
var shows_render := false   # the last draw showed the render (tests)
## The toggle: TERRAIN shows the table under the setup, ZONES only the setup on a plain 3-inch grid.
enum View { TERRAIN, ZONES }
var view := View.TERRAIN
var drawn := {}   # the last draw's `setup_shapes` (tests)
var _view_buttons: Array[Button] = []


func _init() -> void:
	tagline = Label.new()
	tagline.add_theme_font_override(&"font", HouseStyle.mono())
	tagline.add_theme_font_size_override(&"font_size", 14)
	tagline.add_theme_color_override(&"font_color", HouseStyle.MUTED)
	tagline.set_anchors_and_offsets_preset(PRESET_BOTTOM_LEFT)
	var plate := StyleBoxFlat.new()   # the caption sits on the board's lower edge on a dark plate (sheet 03c)
	plate.bg_color = HouseStyle.SHEET_FILL
	plate.set_corner_radius_all(HouseStyle.RADIUS_KEYCAP)
	plate.content_margin_left = HouseStyle.PAD_PILL_X
	plate.content_margin_right = HouseStyle.PAD_PILL_X
	tagline.add_theme_stylebox_override(&"normal", plate)
	add_child(tagline)
	var toggle := HouseStyle.button_row(["Terrain", "Zones"], HouseStyle.SEGMENT, 32)
	# a resting segment is 3 % white: on a square board the switch stands over the grid, so it gets the caption's dark
	# plate, or the grid's lines run through "Zones" (nml-tbfa)
	var switch_plate := PanelContainer.new()
	var under := StyleBoxFlat.new()
	under.bg_color = HouseStyle.SHEET_FILL
	under.set_corner_radius_all(HouseStyle.RADIUS_CONTROL)
	switch_plate.add_theme_stylebox_override(&"panel", under)
	switch_plate.set_anchors_and_offsets_preset(PRESET_TOP_RIGHT)
	switch_plate.grow_horizontal = GROW_DIRECTION_BEGIN
	switch_plate.add_child(toggle)
	for i in 2:
		var b := toggle.get_child(i) as Button
		b.name = ["ViewTerrain", "ViewZones"][i]
		b.focus_mode = FOCUS_ALL
		b.pressed.connect(set_view.bind(i))
		_view_buttons.append(b)
	add_child(switch_plate)
	_mark_view()


## Switches the picture between the table (TERRAIN) and the plain setup (ZONES); the zones and objectives stay.
func set_view(which: int) -> void:
	view = which as View
	_mark_view()
	queue_redraw()


func _mark_view() -> void:
	for i in _view_buttons.size():
		HouseStyle.set_selected(_view_buttons[i], i == view)
	if not _view_buttons.is_empty():
		HouseStyle.join_segments(_view_buttons[0].get_parent() as BoxContainer)


func show_layout(source: SetupLayout) -> void:
	layout = source
	layout.changed.connect(queue_redraw)
	queue_redraw()


## Shows the real table's picture from `source` as soon as it is rendered; the schematic stays until then.
func use_renderer(source: TablePreviewRender) -> void:
	renderer = source
	renderer.rendered.connect(func(_key: String) -> void: queue_redraw())
	queue_redraw()


## The board inside `box`, centred, keeping the table's shape.
static func board_rect(table_feet: Vector2, box: Rect2) -> Rect2:
	var scale := minf(box.size.x / table_feet.x, box.size.y / table_feet.y)
	var size := table_feet * scale
	return Rect2(box.position + (box.size - size) / 2, size)


## A point in the editor's grid inches (origin at the corner of its square grid of `grid_n` cells, centred on the
## table) as a point on `board`. The one mapping for cells and objective marks alike.
static func board_point(grid_inches: Vector2, grid_n: int, table_feet: Vector2, board: Rect2) -> Vector2:
	var per_inch := board.size.x / (table_feet.x * INCH)
	var table_inches := grid_inches - Vector2.ONE * grid_n * GRID / 2.0 + table_feet * INCH / 2
	return board.position + table_inches * per_inch


## The setup the table will place, on `board`: the deployment zones of `editor`'s type as outlines (`zones`, with their
## `players`) and the objectives as [centre, seize-ring radius] in pixels (`objectives`). Built from the same editor values
## and overlay geometry the table builds its zone meshes and seize rings from (main.gd hands them over), so the picture
## shows where the game puts them, not where the editor's own grid draws them.
static func setup_shapes(editor: Control, board: Rect2) -> Dictionary:
	var feet: Vector2 = editor.table_size_feet
	var per_m := board.size.x / (feet.x * INCH * Overlay.INCHES_TO_METERS)
	var centre := board.get_center()   # the table's centre is the world origin
	var zones: Array[PackedVector2Array] = []
	var players: Array[int] = []
	match int(editor.deployment_type):
		Overlay.DeploymentType.FRONT_LINE:
			var rects := Overlay.front_line_zone_rects(feet)
			for i in rects.size():
				var r := Rect2(centre + rects[i].position * per_m, rects[i].size * per_m)
				zones.append(PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]))
				players.append(i + 1)
		Overlay.DeploymentType.CUSTOM:
			var data: Dictionary = editor.get_custom_zone_data()
			for player in [1, 2]:
				var verts: Array = data["player%d_world" % player]
				if verts.size() < 3:   # as the overlay: no polygon, no zone
					continue
				var points := PackedVector2Array()
				for v: Vector3 in verts:
					points.append(centre + Vector2(v.x, v.z) * per_m)
				zones.append(points)
				players.append(player)
	var objectives: Array = []
	for p: Vector3 in editor.get_objectives_for_overlay():
		objectives.append([centre + Vector2(p.x, p.z) * per_m,
			Overlay.OBJECTIVE_SEIZE_RADIUS_INCHES * Overlay.INCHES_TO_METERS * per_m])
	return {"zones": zones, "players": players, "objectives": objectives}


## The editor's cells (a square grid of `grid_n` cells centred on the table) as rects on `board`, cut to the board.
static func cell_rects(cells: Array[Vector2i], grid_n: int, table_feet: Vector2, board: Rect2) -> Array[Rect2]:
	var per_inch := board.size.x / (table_feet.x * INCH)
	var rects: Array[Rect2] = []
	for cell in cells:
		var corner := board_point(Vector2(cell) * GRID, grid_n, table_feet, board)
		var rect := Rect2(corner, Vector2.ONE * GRID * per_inch).intersection(board)
		if rect.has_area():
			rects.append(rect)
	return rects


func _draw() -> void:
	if layout == null:
		return
	var editor := layout.editor
	var feet: Vector2 = editor.table_size_feet
	var board := board_rect(feet, Rect2(Vector2.ZERO, size))
	tagline.text = "TOP-DOWN · %s × %s FT · 3 IN GRID" % [String.num(feet.x).trim_suffix(".0"),
		String.num(feet.y).trim_suffix(".0")]
	tagline.reset_size()
	tagline.position = board.position + Vector2(HouseStyle.GAP_ROW, board.size.y - tagline.size.y - HouseStyle.GAP_ROW)
	shows_render = false
	var picture := renderer.picture(layout.preview_spec()) if renderer != null else null   # asked in both views: ready on the switch
	if view == View.ZONES:
		_draw_grid(board, feet)
	elif picture != null:
		shows_render = true
		_draw_render(picture, board, feet)
	elif layout.way == "board":
		_draw_board(board, feet)
	else:
		_draw_grid(board, feet)
		var grid_n: int = editor._calculate_grid_dimensions().x
		for cell: Vector2i in editor.grid_cells:
			var type: int = editor.grid_cells[cell]
			var colour: Color = editor.TERRAIN_COLORS.get(type, Color.TRANSPARENT)
			for rect in cell_rects([cell] as Array[Vector2i], grid_n, feet, board):
				_draw_cell(rect, type, colour)
	_draw_setup(board)
	draw_rect(board, HouseStyle.MUTED, false, 1.0)   # the board's edge, as the editor's table rim


## The plain table: its well and the 3-inch grid.
func _draw_grid(board: Rect2, feet: Vector2) -> void:
	draw_rect(board, HouseStyle.WELL)
	var per_inch := board.size.x / (feet.x * INCH)
	for x in range(0, int(feet.x * INCH) + 1, int(GRID)):
		draw_line(board.position + Vector2(x * per_inch, 0), board.position + Vector2(x * per_inch, board.size.y), EditorGrid.GRID_LINE)
	for y in range(0, int(feet.y * INCH) + 1, int(GRID)):
		draw_line(board.position + Vector2(0, y * per_inch), board.position + Vector2(board.size.x, y * per_inch), EditorGrid.GRID_LINE)


## The setup over either view: the deployment zones in the editor's player colours, each objective's seize ring.
func _draw_setup(board: Rect2) -> void:
	drawn = setup_shapes(layout.editor, board)
	for i in drawn.zones.size():
		var points: PackedVector2Array = drawn.zones[i]
		var first := int(drawn.players[i]) == 1
		if not Geometry2D.triangulate_polygon(points).is_empty():
			draw_colored_polygon(points, EditorGrid.ZONE_FILL_P1 if first else EditorGrid.ZONE_FILL_P2)
		var outline := points.duplicate()
		outline.append(points[0])
		draw_polyline(outline, EditorGrid.ZONE_EDGE_P1 if first else EditorGrid.ZONE_EDGE_P2, 2.0, true)
	for mark: Array in drawn.objectives:
		draw_circle(mark[0], mark[1], Color(EditorGrid.OBJECTIVE, 0.2))
		draw_circle(mark[0], mark[1], EditorGrid.OBJECTIVE, false, 2.0, true)
		draw_circle(mark[0], 3.0, EditorGrid.OBJECTIVE)


## The render of the table under the setup, with its caption.
func _draw_render(picture: Texture2D, board: Rect2, feet: Vector2) -> void:
	var code := GeneratedBoard.code(layout.board)
	tagline.text = "TOP-DOWN · %s%s × %s FT" % [code + " · " if not code.is_empty() else "",
		String.num(feet.x).trim_suffix(".0"), String.num(feet.y).trim_suffix(".0")]
	tagline.reset_size()
	tagline.position = board.position + Vector2(HouseStyle.GAP_ROW, board.size.y - tagline.size.y - HouseStyle.GAP_ROW)
	draw_texture_rect(picture, board, false)


## One cell as the layout editor draws it: the fill, its rim, a ruin's accent wall inset, dots on forest and hazard.
func _draw_cell(rect: Rect2, type: int, colour: Color) -> void:
	draw_rect(rect, colour)
	draw_rect(rect, EditorGrid.CELL_BORDER, false, 1.0)
	match type:
		Terrain.RUINS:
			draw_rect(rect.grow(-rect.size.x * 0.15), EditorGrid.RUIN_INSET_LINE, false, 2.0)
		Terrain.FOREST, Terrain.DANGEROUS:
			for dot: Vector2 in DOTS:
				draw_circle(rect.position + rect.size * dot, maxf(1.0, rect.size.x * 0.06), Color(HouseStyle.INK, 0.6))


## GEN-18: the generated board's picture on `board` from its `boardgen_tiers` value `t`: per board cell (row-major) a
## rect and its shade by height (`levels`), per ladder the two cell centres it joins (`ladders`).
static func board_picture(t: Dictionary, board: Rect2) -> Dictionary:
	var tiers: Dictionary = t.get("tiers", {})
	var nx := int(tiers.get("nx", 0))
	var heights: Array = tiers.get("level_in", [])
	if nx == 0:
		return {"levels": [], "ladders": []}
	var cell := Vector2(board.size.x / nx, board.size.y / int(tiers.get("nz", 1)))
	var levels := []
	for i in heights.size():
		var rect := Rect2(board.position + Vector2(i % nx, floori(i / float(nx))) * cell, cell)
		levels.append([rect, LOW.lerp(HIGH, clampf(float(heights[i]) / TOP_IN, 0.0, 1.0))])
	var ladders := []
	for pair: Array in tiers.get("ladders", []):
		ladders.append([(levels[int(pair[0])][0] as Rect2).get_center(), (levels[int(pair[1])][0] as Rect2).get_center()])
	return {"levels": levels, "ladders": ladders}


## GEN-18: the generated board top-down: its levels, its cover cells in the editor's colours, its ladders.
func _draw_board(board: Rect2, feet: Vector2) -> void:
	var code := GeneratedBoard.code(layout.board)
	if code != _board_code:
		_board_code = code
		_board_tiers = GeneratedBoard.tiers(layout.board)
	tagline.text = "TOP-DOWN · %s · %s × %s FT" % [code, String.num(feet.x).trim_suffix(".0"), String.num(feet.y).trim_suffix(".0")]
	tagline.reset_size()
	tagline.position = board.position + Vector2(HouseStyle.GAP_ROW, board.size.y - tagline.size.y - HouseStyle.GAP_ROW)
	draw_rect(board, HouseStyle.WELL)
	var pic := board_picture(_board_tiers, board)
	for level: Array in pic.levels:
		draw_rect(level[0], level[1])
	var grid_n: int = layout.editor._calculate_grid_dimensions().x
	for c: Array in _board_tiers.get("cells", []):
		var type := int(c[2])
		for rect in cell_rects([Vector2i(int(c[0]), int(c[1]))] as Array[Vector2i], grid_n, feet, board):
			_draw_cell(rect, type, layout.editor.TERRAIN_COLORS.get(type, Color.TRANSPARENT))
	for ladder: Array in pic.ladders:
		draw_line(ladder[0], ladder[1], HouseStyle.GOLD, 2.0, true)
