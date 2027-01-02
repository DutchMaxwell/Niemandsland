extends Control
## Grid drawing control for Map Layout Editor
## Draws a 3" grid with terrain type coloring
## Grid lines can be rotated for diagonal terrain placement

var map_layout: Control = null  # Reference to parent MapLayout

## Sandbox-terrain mirror: metres-per-inch and the per-kind footprint fill/border colours
## (ObjectManager.SandboxPropKind: 0=RUIN, 1=FOREST, 2=HAZARD_CLUSTER, 3=BLOCKER).
# Grid chrome: house-style tokens by name (terrain-type fills are data and stay in map_layout.gd)
const GRID_BACKGROUND := HouseStyle.SHEET_FILL
const RENDER_DIM := Color(GRID_BACKGROUND, 0.3)   # over a board's render: the zones and objectives stay readable on it
const CELL_BORDER := Color(HouseStyle.LINE, 0.5)
const RUIN_INSET_LINE := HouseStyle.ACCENT
const GRID_LINE := Color(HouseStyle.MUTED, 0.3)
const FINE_GRID_LINE := Color(HouseStyle.MUTED, 0.2)
const TABLE_EDGE := HouseStyle.INK
const CENTER_DOT := Color(HouseStyle.GOLD, 0.8)
const SYMMETRY_AXIS := Color(HouseStyle.GOLD, 0.3)
const RELIC_RING := HouseStyle.GOLD
const VIP_BAND_FILL := Color(HouseStyle.GOLD, 0.28)   # D14.4: the 6" edge bands of the VIP pick
const LABEL_INK := HouseStyle.INK
const LABEL_SIZE := HouseStyle.FONT_CAPTION

const SANDBOX_INCH_M := 0.0254
const SANDBOX_FILL_COLORS := {
	0: Color(0.45, 0.55, 0.70, 0.45),  # ruin — slate blue
	1: Color(0.25, 0.55, 0.28, 0.45),  # forest — green
	2: Color(0.75, 0.30, 0.25, 0.45),  # hazard cluster — red
	3: Color(0.6, 0.4, 0.2, 0.45),     # solid (CONTAINER rules) — map_layout.gd's container brown
}
const SANDBOX_BORDER_COLOR := Color(HouseStyle.INK, 0.85)

var drawn_render := {}   # the board render the last draw showed: {rect (on screen), region (texture pixels)}; {} = none (tests)
var drawn_zone_labels: Array[Dictionary] = []   # the deployment zone labels the last draw showed (tests)
var _zone_label_plates: Dictionary = {}   # rim Color -> cached StyleBoxFlat plate

func _ready() -> void:
	# Find MapLayout parent
	var parent = get_parent()
	while parent:
		if parent.has_method("_calculate_grid_dimensions"):
			map_layout = parent
			break
		parent = parent.get_parent()


func _get_grid_rect() -> Rect2:
	## Calculate the grid rectangle that maintains table aspect ratio
	## This is the BASE rect without zoom/pan - used for aspect ratio calculations
	if not map_layout:
		return Rect2(Vector2.ZERO, size)

	var table_size = map_layout.table_size_feet
	var table_aspect = table_size.x / table_size.y

	var available_size = size
	var grid_size: Vector2

	if available_size.x / available_size.y > table_aspect:
		grid_size.y = available_size.y
		grid_size.x = grid_size.y * table_aspect
	else:
		grid_size.x = available_size.x
		grid_size.y = grid_size.x / table_aspect

	var offset = (available_size - grid_size) / 2.0
	return Rect2(offset, grid_size)


func _get_zoomed_grid_rect() -> Rect2:
	## Calculate the grid rectangle WITH zoom and pan applied
	var base_rect = _get_grid_rect()
	if not map_layout:
		return base_rect

	var zoom = map_layout.zoom_level
	var pan = map_layout.pan_offset

	# Calculate new size (zoomed)
	var new_size = base_rect.size * zoom

	# Calculate new position (centered, then panned)
	var container_center = size / 2.0
	var new_pos = container_center - new_size / 2.0 + pan * zoom

	return Rect2(new_pos, new_size)


func _draw() -> void:
	drawn_zone_labels.clear()
	if not map_layout:
		return

	var grid_dims = map_layout._calculate_grid_dimensions()
	var grid_rect = _get_zoomed_grid_rect()  # Use zoomed rect for drawing
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(map_layout.grid_rotation_degrees)

	# Calculate correct cell size in pixels (always 3" regardless of grid dimensions)
	# Uses zoomed grid_rect so cell_size is also zoomed
	var table_size_inches = map_layout.table_size_feet * 12.0
	var pixels_per_inch_x = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y = grid_rect.size.y / table_size_inches.y
	var cell_size = Vector2(
		map_layout.GRID_SIZE_INCHES * pixels_per_inch_x,
		map_layout.GRID_SIZE_INCHES * pixels_per_inch_y
	)

	# Clip rect for the container bounds
	var clip_rect = Rect2(Vector2.ZERO, size)

	# Draw table background (always axis-aligned)
	# Clip to container bounds
	var visible_grid_rect = grid_rect.intersection(clip_rect)
	if visible_grid_rect.size.x > 0 and visible_grid_rect.size.y > 0:
		draw_rect(visible_grid_rect, GRID_BACKGROUND, true)
	_draw_board_underlay(grid_rect)

	# Calculate half extents for centering the grid
	var half_grid_cells = Vector2(grid_dims.x / 2.0, grid_dims.y / 2.0)

	# Helper function to rotate a point around center
	var rotate_point = func(p: Vector2) -> Vector2:
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			p.x * cos_a - p.y * sin_a,
			p.x * sin_a + p.y * cos_a
		) + center

	# Draw terrain cells with manual rotation
	for x in range(grid_dims.x):
		for y in range(grid_dims.y):
			var cell_pos = Vector2i(x, y)

			# Position relative to grid center (grid centered on intersection)
			# Cells are offset by 0.5 from grid lines
			var local_x = (x - half_grid_cells.x + 0.5) * cell_size.x
			var local_y = (y - half_grid_cells.y + 0.5) * cell_size.y

			# Calculate 4 corners in local space, then rotate
			var corners_local = [
				Vector2(local_x - cell_size.x / 2.0, local_y - cell_size.y / 2.0),
				Vector2(local_x + cell_size.x / 2.0, local_y - cell_size.y / 2.0),
				Vector2(local_x + cell_size.x / 2.0, local_y + cell_size.y / 2.0),
				Vector2(local_x - cell_size.x / 2.0, local_y + cell_size.y / 2.0)
			]

			var corners_rotated = []
			var all_inside = true
			# Use slightly expanded rect for boundary check (has_point uses < not <=)
			var epsilon = 0.5
			var expanded_rect = Rect2(
				grid_rect.position - Vector2(epsilon, epsilon),
				grid_rect.size + Vector2(epsilon * 2, epsilon * 2)
			)
			for corner in corners_local:
				var rotated = rotate_point.call(corner)
				corners_rotated.append(rotated)
				# Check if ALL corners are inside table bounds (with epsilon tolerance)
				if not expanded_rect.has_point(rotated):
					all_inside = false

			# Skip if any corner is outside table
			if not all_inside:
				continue

			var terrain_type = map_layout.grid_cells.get(cell_pos, map_layout.TerrainType.NONE)
			var color = map_layout.TERRAIN_COLORS[terrain_type]

			# Draw filled polygon for cell
			draw_colored_polygon(PackedVector2Array(corners_rotated), color)

			# Draw cell border
			for i in range(4):
				var next_i = (i + 1) % 4
				draw_line(corners_rotated[i], corners_rotated[next_i], CELL_BORDER, 1.0)

			# Draw special markers for Ruins (blue border lines for impassable walls)
			if terrain_type == map_layout.TerrainType.RUINS:
				var inset_ratio = 0.15  # 15% inset
				var center_cell = Vector2.ZERO
				for corner in corners_rotated:
					center_cell += corner
				center_cell /= 4.0

				var inner_corners = []
				for corner in corners_rotated:
					var dir = (corner - center_cell) * (1.0 - inset_ratio)
					inner_corners.append(center_cell + dir)

				for i in range(4):
					var next_i = (i + 1) % 4
					draw_line(inner_corners[i], inner_corners[next_i], RUIN_INSET_LINE, 2.0)

	# Draw grid lines with manual rotation and clipping
	var line_color = GRID_LINE

	# Vertical lines (centered on intersection point)
	for x in range(grid_dims.x + 1):
		var line_x = (x - half_grid_cells.x) * cell_size.x

		# Create line in local space (long enough to cover table at any rotation)
		var line_length = grid_rect.size.length()
		var start_local = Vector2(line_x, -line_length)
		var end_local = Vector2(line_x, line_length)

		# Rotate line
		var start = rotate_point.call(start_local)
		var end = rotate_point.call(end_local)

		# Clip to table bounds
		var clipped = _clip_line_to_rect(start, end, grid_rect)
		if clipped:
			draw_line(clipped[0], clipped[1], line_color, 1.0)

	# Horizontal lines (centered on intersection point)
	for y in range(grid_dims.y + 1):
		var line_y = (y - half_grid_cells.y) * cell_size.y

		# Create line in local space
		var line_length = grid_rect.size.length()
		var start_local = Vector2(-line_length, line_y)
		var end_local = Vector2(line_length, line_y)

		# Rotate line
		var start = rotate_point.call(start_local)
		var end = rotate_point.call(end_local)

		# Clip to table bounds
		var clipped = _clip_line_to_rect(start, end, grid_rect)
		if clipped:
			draw_line(clipped[0], clipped[1], line_color, 1.0)

	# Draw wall segments on cell edges
	if map_layout.wall_segments.size() > 0:
		_draw_wall_segments(grid_rect, cell_size, grid_dims)

	# Draw placed objects markers (trees, containers)
	if map_layout.placed_objects.size() > 0:
		_draw_placed_objects(grid_rect, cell_size, grid_dims)

	# Draw the prefab placement preview (ghost) following the cursor
	if map_layout.editor_mode == map_layout.EditorMode.PLACE_PREFAB and map_layout._preview_active \
			and map_layout.terrain_tool_live():
		_draw_prefab_preview(grid_rect, cell_size, grid_dims)

	# Outline the selected piece in move mode
	if map_layout.editor_mode == map_layout.EditorMode.MOVE_PIECES and map_layout._selected_piece_id >= 0:
		_draw_selected_piece_outline(grid_rect, cell_size, grid_dims)

	# Draw deployment zones (if enabled)
	if map_layout.show_deployment_zones:
		_draw_deployment_zones(grid_rect)

	# Mirror the free-placed 3D sandbox terrain (ruins/forests/hazard clusters) as footprints,
	# so deployment zones and objectives can be planned around the casual table.
	_draw_sandbox_terrain(grid_rect, pixels_per_inch_x, pixels_per_inch_y)

	# Draw mission objectives (always shown if any exist)
	if map_layout.mission_objectives.size() > 0 or map_layout.objectives_editing:
		_draw_mission_objectives(grid_rect, pixels_per_inch_x, pixels_per_inch_y)
	if map_layout.vip_pick_active:   # D14.4: the four 6" edge bands the VIP may start in
		for band in map_layout.vip_band_polygons():
			var screen := PackedVector2Array()
			for pt in band:
				screen.append(map_layout._inch_to_screen_pos(pt))
			draw_colored_polygon(screen, VIP_BAND_FILL)
	if map_layout.relic_drop_active:
		var centre: Vector2 = map_layout._inch_to_screen_pos(map_layout.relic_drop_centre)
		var px_per_in: float = (pixels_per_inch_x + pixels_per_inch_y) * 0.5
		draw_arc(centre, (map_layout.relic_drop_radius_in + 1.0) * px_per_in,
			0.0, TAU, 64, RELIC_RING, 3.0)

	# Draw table outline (always axis-aligned - represents the actual table)
	draw_rect(grid_rect, TABLE_EDGE, false, 3.0)

	# Draw center point (for symmetry reference)
	draw_circle(center, 5.0, CENTER_DOT)

	# Draw symmetry indicator if enabled
	if map_layout.point_symmetry_enabled:
		# Draw rotated symmetry axes
		var axis_length = grid_rect.size.length() / 2.0
		var h_start = Vector2(-axis_length, 0).rotated(angle_rad) + center
		var h_end = Vector2(axis_length, 0).rotated(angle_rad) + center
		var v_start = Vector2(0, -axis_length).rotated(angle_rad) + center
		var v_end = Vector2(0, axis_length).rotated(angle_rad) + center

		# Clip to grid bounds
		var h_clipped = _clip_line_to_rect(h_start, h_end, grid_rect)
		var v_clipped = _clip_line_to_rect(v_start, v_end, grid_rect)

		if h_clipped:
			draw_line(h_clipped[0], h_clipped[1], SYMMETRY_AXIS, 2.0)
		if v_clipped:
			draw_line(v_clipped[0], v_clipped[1], SYMMETRY_AXIS, 2.0)

	# Draw table size info
	var table_size = map_layout.table_size_feet
	var size_text = "%.0f' x %.0f' (%.0f\" x %.0f\") - %dx%d cells" % [
		table_size.x, table_size.y,
		table_size.x * 12, table_size.y * 12,
		grid_dims.x, grid_dims.y
	]
	draw_string(HouseStyle.theme().default_font, grid_rect.position + Vector2(5, -5), size_text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE, LABEL_INK)


## The generated board under the grid (map_layout.board_underlay): its levels shaded by height, its cover cells in the
## editor's colours, its ladders - the rail picture's drawing (LayoutPreview), so zones and objectives are not placed blind.
## [rect, colour] pairs on `grid_rect` (the table), empty without a board.
func board_underlay_shapes(grid_rect: Rect2) -> Array:
	var t: Dictionary = map_layout.board_underlay if map_layout else {}
	if t.is_empty():
		return []
	var shapes := []
	for level: Array in LayoutPreview.board_picture(t, grid_rect).levels:
		shapes.append(level)
	var grid_n: int = map_layout._calculate_grid_dimensions().x
	for c: Array in t.get("cells", []):
		var colour: Color = map_layout.TERRAIN_COLORS.get(int(c[2]), Color.TRANSPARENT)
		for rect in LayoutPreview.cell_rects([Vector2i(int(c[0]), int(c[1]))] as Array[Vector2i], grid_n, map_layout.table_size_feet, grid_rect):
			shapes.append([rect, colour])
	return shapes


## The board's render on the table rect `grid_rect`, cut to the container like the table background, and a light dim
## over it so zones and objectives stay readable. Records what it drew in `drawn_render`.
func _draw_board_render(render: Texture2D, grid_rect: Rect2) -> void:
	var shown := grid_rect.intersection(Rect2(Vector2.ZERO, size))
	if not shown.has_area():
		return
	var texture_size := Vector2(render.get_size())
	var region := Rect2((shown.position - grid_rect.position) / grid_rect.size * texture_size,
		shown.size / grid_rect.size * texture_size)
	draw_texture_rect_region(render, shown, region)
	draw_rect(shown, RENDER_DIM)
	drawn_render = {"rect": shown, "region": region}


## The rects of board_underlay_shapes (tests).
func board_underlay_rects(grid_rect: Rect2) -> Array:
	return board_underlay_shapes(grid_rect).map(func(s: Array) -> Rect2: return s[0])


func _draw_board_underlay(grid_rect: Rect2) -> void:
	drawn_render = {}
	var render: Texture2D = map_layout.board_render if map_layout and not map_layout.board_underlay.is_empty() else null
	if render != null:
		_draw_board_render(render, grid_rect)
		return
	for shape: Array in board_underlay_shapes(grid_rect):
		draw_rect(shape[0], shape[1])
	if map_layout and not map_layout.board_underlay.is_empty():
		for ladder: Array in LayoutPreview.board_picture(map_layout.board_underlay, grid_rect).ladders:
			draw_line(ladder[0], ladder[1], HouseStyle.GOLD, 2.0, true)


func _clip_line_to_rect(p1: Vector2, p2: Vector2, rect: Rect2) -> Variant:
	## Cohen-Sutherland line clipping algorithm
	## Returns null if line is outside, or [clipped_start, clipped_end] if inside
	const INSIDE = 0
	const LEFT = 1
	const RIGHT = 2
	const BOTTOM = 4
	const TOP = 8

	var xmin = rect.position.x
	var xmax = rect.end.x
	var ymin = rect.position.y
	var ymax = rect.end.y

	var _compute_code = func(p: Vector2) -> int:
		var code = INSIDE
		if p.x < xmin:
			code |= LEFT
		elif p.x > xmax:
			code |= RIGHT
		if p.y < ymin:
			code |= TOP
		elif p.y > ymax:
			code |= BOTTOM
		return code

	var code1 = _compute_code.call(p1)
	var code2 = _compute_code.call(p2)

	while true:
		if (code1 | code2) == 0:
			# Both inside
			return [p1, p2]
		elif (code1 & code2) != 0:
			# Both outside same region
			return null
		else:
			# Needs clipping
			var code_out = code1 if code1 != 0 else code2
			var p: Vector2

			if code_out & BOTTOM:
				p = Vector2(p1.x + (p2.x - p1.x) * (ymax - p1.y) / (p2.y - p1.y), ymax)
			elif code_out & TOP:
				p = Vector2(p1.x + (p2.x - p1.x) * (ymin - p1.y) / (p2.y - p1.y), ymin)
			elif code_out & RIGHT:
				p = Vector2(xmax, p1.y + (p2.y - p1.y) * (xmax - p1.x) / (p2.x - p1.x))
			elif code_out & LEFT:
				p = Vector2(xmin, p1.y + (p2.y - p1.y) * (xmin - p1.x) / (p2.x - p1.x))

			if code_out == code1:
				p1 = p
				code1 = _compute_code.call(p1)
			else:
				p2 = p
				code2 = _compute_code.call(p2)

	return null


func _draw_deployment_zones(grid_rect: Rect2) -> void:
	## Draw deployment zones based on deployment type
	## Uses the same enum as terrain_overlay.gd: NONE=0, FRONT_LINE=1, CUSTOM=2
	if not map_layout:
		return

	var table_size_inches = map_layout.table_size_feet * 12.0
	var pixels_per_inch_x = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y = grid_rect.size.y / table_size_inches.y

	var zone_color_p1 = ZONE_FILL_P1
	var zone_color_p2 = ZONE_FILL_P2
	var zone_border_p1 = ZONE_EDGE_P1
	var zone_border_p2 = ZONE_EDGE_P2

	# Check deployment type by value (0=NONE, 1=FRONT_LINE, 2=CUSTOM)
	var deploy_type = map_layout.deployment_type

	if deploy_type == 1:  # FRONT_LINE - 12" from long edges
		var margin = 12.0 * pixels_per_inch_y  # 12" deployment zone

		# Player 1 zone (top/bottom depends on table orientation)
		var p1_rect = Rect2(grid_rect.position, Vector2(grid_rect.size.x, margin))
		draw_rect(p1_rect, zone_color_p1, true)
		draw_rect(p1_rect, zone_border_p1, false, 2.0)

		# Player 2 zone (opposite side)
		var p2_rect = Rect2(
			grid_rect.position + Vector2(0, grid_rect.size.y - margin),
			Vector2(grid_rect.size.x, margin)
		)
		draw_rect(p2_rect, zone_color_p2, true)
		draw_rect(p2_rect, zone_border_p2, false, 2.0)

		# Draw labels
		_draw_zone_label(p1_rect.position + ZONE_LABEL_INSET, "Player 1 (12\")", ZONE_LABEL_RIM_P1)
		_draw_zone_label(p2_rect.position + ZONE_LABEL_INSET, "Player 2 (12\")", ZONE_LABEL_RIM_P2)

	elif deploy_type == 2:  # CUSTOM - user-defined polygon zones
		_draw_custom_zones(grid_rect, zone_color_p1, zone_color_p2, zone_border_p1, zone_border_p2)

	# Draw 1" fine grid and boundary snap points when:
	# 1. Actively editing custom zones, OR
	# 2. Custom zones exist and can be dragged
	var has_custom_vertices = map_layout.custom_zone_vertices_p1.size() > 0 or map_layout.custom_zone_vertices_p2.size() > 0
	var can_drag_vertices = deploy_type == 2 and has_custom_vertices
	if map_layout.custom_zone_editing or can_drag_vertices:
		_draw_fine_grid(grid_rect, pixels_per_inch_x, pixels_per_inch_y)


func _draw_custom_zones(grid_rect: Rect2, zone_color_p1: Color, zone_color_p2: Color, zone_border_p1: Color, zone_border_p2: Color) -> void:
	## Draw custom deployment zones defined by user clicks
	## Vertices are stored in 1" coordinates (not 3" cells)
	if not map_layout:
		return

	var grid_dims = map_layout._calculate_grid_dimensions()
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(map_layout.grid_rotation_degrees)

	# Calculate pixels per inch
	var table_size_inches = map_layout.table_size_feet * 12.0
	var pixels_per_inch_x = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y = grid_rect.size.y / table_size_inches.y

	# Half of total inches (for centering)
	var half_inches_x = grid_dims.x * 3.0 / 2.0
	var half_inches_y = grid_dims.y * 3.0 / 2.0

	# Helper to convert 1" coordinates (float precision) to screen position
	var inch_to_screen = func(inch_pos: Vector2) -> Vector2:
		var local_x = (inch_pos.x - half_inches_x) * pixels_per_inch_x
		var local_y = (inch_pos.y - half_inches_y) * pixels_per_inch_y
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			local_x * cos_a - local_y * sin_a,
			local_x * sin_a + local_y * cos_a
		) + center

	# Draw Player 1 zone
	var p1_verts = map_layout.custom_zone_vertices_p1
	if p1_verts.size() >= 3:
		var screen_verts: PackedVector2Array = []
		for vertex in p1_verts:
			screen_verts.append(inch_to_screen.call(vertex))
		draw_colored_polygon(screen_verts, zone_color_p1)
		# Draw border
		for i in range(screen_verts.size()):
			var next_i = (i + 1) % screen_verts.size()
			draw_line(screen_verts[i], screen_verts[next_i], zone_border_p1, 2.0)

	# Draw Player 2 zone
	var p2_verts = map_layout.custom_zone_vertices_p2
	if p2_verts.size() >= 3:
		var screen_verts: PackedVector2Array = []
		for vertex in p2_verts:
			screen_verts.append(inch_to_screen.call(vertex))
		draw_colored_polygon(screen_verts, zone_color_p2)
		# Draw border
		for i in range(screen_verts.size()):
			var next_i = (i + 1) % screen_verts.size()
			draw_line(screen_verts[i], screen_verts[next_i], zone_border_p2, 2.0)

	# Draw vertex markers (always show during editing, or if we have vertices)
	var is_editing = map_layout.custom_zone_editing
	var zoom = map_layout.zoom_level if map_layout else 1.0
	var vertex_size = (6.0 if is_editing else 4.0) * zoom  # Scale with zoom

	# Player 1 vertices
	for i in range(p1_verts.size()):
		var screen_pos = inch_to_screen.call(p1_verts[i])
		draw_circle(screen_pos, vertex_size, zone_border_p1)
		if is_editing:
			# Show vertex number
			draw_string_outline(_font(), screen_pos + Vector2(8, -4), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 3, HouseStyle.OUTLINE)
			draw_string(_font(), screen_pos + Vector2(8, -4), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ZONE_LABEL_INK)

	# Player 2 vertices
	for i in range(p2_verts.size()):
		var screen_pos = inch_to_screen.call(p2_verts[i])
		draw_circle(screen_pos, vertex_size, zone_border_p2)
		if is_editing:
			draw_string_outline(_font(), screen_pos + Vector2(8, -4), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 3, HouseStyle.OUTLINE)
			draw_string(_font(), screen_pos + Vector2(8, -4), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ZONE_LABEL_INK)

	# Draw lines connecting vertices while editing (even if < 3 vertices)
	if is_editing:
		if p1_verts.size() >= 2:
			for i in range(p1_verts.size() - 1):
				var start = inch_to_screen.call(p1_verts[i])
				var end_pt = inch_to_screen.call(p1_verts[i + 1])
				draw_line(start, end_pt, zone_border_p1, 1.5)

		if p2_verts.size() >= 2:
			for i in range(p2_verts.size() - 1):
				var start = inch_to_screen.call(p2_verts[i])
				var end_pt = inch_to_screen.call(p2_verts[i + 1])
				draw_line(start, end_pt, zone_border_p2, 1.5)

	# Draw labels
	if p1_verts.size() > 0:
		var first_pos = inch_to_screen.call(p1_verts[0])
		_draw_zone_label(first_pos + Vector2(-40, -34), "P1", ZONE_LABEL_RIM_P1, 16)
	if p2_verts.size() > 0:
		var first_pos = inch_to_screen.call(p2_verts[0])
		_draw_zone_label(first_pos + Vector2(-40, -34), "P2", ZONE_LABEL_RIM_P2, 16)


func _draw_fine_grid(grid_rect: Rect2, pixels_per_inch_x: float, pixels_per_inch_y: float) -> void:
	## Draw 1" fine grid for custom deployment zone editing
	## Grid lines rotate with the main 3" grid, covering the full diagonal
	var line_color = FINE_GRID_LINE
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(map_layout.grid_rotation_degrees)

	# Use grid dimensions (covers diagonal) - each 3" cell has 3 subdivisions of 1"
	var grid_dims = map_layout._calculate_grid_dimensions()
	var total_inches_x = grid_dims.x * 3  # 3 inches per cell
	var total_inches_y = grid_dims.y * 3
	var half_inches_x = total_inches_x / 2.0
	var half_inches_y = total_inches_y / 2.0

	# Helper function to rotate a point around center
	var rotate_point = func(p: Vector2) -> Vector2:
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			p.x * cos_a - p.y * sin_a,
			p.x * sin_a + p.y * cos_a
		) + center

	# Draw vertical lines (every inch)
	var line_length = grid_rect.size.length()
	for i in range(total_inches_x + 1):
		var line_x = (i - half_inches_x) * pixels_per_inch_x

		var start_local = Vector2(line_x, -line_length)
		var end_local = Vector2(line_x, line_length)

		var start = rotate_point.call(start_local)
		var end_point = rotate_point.call(end_local)

		var clipped = _clip_line_to_rect(start, end_point, grid_rect)
		if clipped != null:
			draw_line(clipped[0], clipped[1], line_color, 0.5)

	# Draw horizontal lines (every inch)
	for i in range(total_inches_y + 1):
		var line_y = (i - half_inches_y) * pixels_per_inch_y

		var start_local = Vector2(-line_length, line_y)
		var end_local = Vector2(line_length, line_y)

		var start = rotate_point.call(start_local)
		var end_point = rotate_point.call(end_local)

		var clipped = _clip_line_to_rect(start, end_point, grid_rect)
		if clipped != null:
			draw_line(clipped[0], clipped[1], line_color, 0.5)

	# Draw table boundary intersection points as snap targets
	_draw_boundary_snap_points(grid_rect, pixels_per_inch_x, pixels_per_inch_y)


func _draw_boundary_snap_points(grid_rect: Rect2, pixels_per_inch_x: float, pixels_per_inch_y: float) -> void:
	## Draw snap points at EXACT intersections where 1" grid lines cross the table boundary
	## Also draws corner snap points for the 4 table corners
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(map_layout.grid_rotation_degrees)

	var grid_dims = map_layout._calculate_grid_dimensions()
	var total_inches_x = grid_dims.x * 3
	var total_inches_y = grid_dims.y * 3
	var half_inches_x = total_inches_x / 2.0
	var half_inches_y = total_inches_y / 2.0

	var rotate_point = func(p: Vector2) -> Vector2:
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			p.x * cos_a - p.y * sin_a,
			p.x * sin_a + p.y * cos_a
		) + center

	# Convert screen position to EXACT inch coordinates (floats for precision)
	# This allows vertices to be placed at exact grid-boundary intersections
	var screen_to_inch = func(screen_pt: Vector2) -> Vector2:
		var rel = screen_pt - center
		var cos_a = cos(-angle_rad)
		var sin_a = sin(-angle_rad)
		var local = Vector2(
			rel.x * cos_a - rel.y * sin_a,
			rel.x * sin_a + rel.y * cos_a
		)
		var inch_x = local.x / pixels_per_inch_x + half_inches_x
		var inch_y = local.y / pixels_per_inch_y + half_inches_y
		return Vector2(inch_x, inch_y)

	var snap_color = SNAP_POINT
	var zoom = map_layout.zoom_level if map_layout else 1.0
	var snap_size = 4.0 * zoom

	map_layout._cached_boundary_snap_points.clear()

	var line_length = grid_rect.size.length()

	# Track added positions to avoid duplicates
	var added_positions: Dictionary = {}
	var pos_tolerance = 2.0

	var add_snap_point = func(screen_pos: Vector2, color: Color, size: float) -> void:
		# Check for duplicates
		var pos_key = "%d_%d" % [int(screen_pos.x / pos_tolerance), int(screen_pos.y / pos_tolerance)]
		if added_positions.has(pos_key):
			return
		added_positions[pos_key] = true

		draw_circle(screen_pos, size, color)
		var inch_pos = screen_to_inch.call(screen_pos)
		map_layout._cached_boundary_snap_points.append({
			"screen_pos": screen_pos,
			"inch_pos": inch_pos
		})

	# Find intersections of vertical grid lines (at 1" intervals) with table boundary
	for i in range(total_inches_x + 1):
		var line_x = (i - half_inches_x) * pixels_per_inch_x
		var start_local = Vector2(line_x, -line_length)
		var end_local = Vector2(line_x, line_length)
		var start = rotate_point.call(start_local)
		var end_point = rotate_point.call(end_local)

		# Clip line to table boundary - gives exact intersection points
		var clipped = _clip_line_to_rect(start, end_point, grid_rect)
		if clipped != null:
			add_snap_point.call(clipped[0], snap_color, snap_size)
			add_snap_point.call(clipped[1], snap_color, snap_size)

	# Find intersections of horizontal grid lines with table boundary
	for i in range(total_inches_y + 1):
		var line_y = (i - half_inches_y) * pixels_per_inch_y
		var start_local = Vector2(-line_length, line_y)
		var end_local = Vector2(line_length, line_y)
		var start = rotate_point.call(start_local)
		var end_point = rotate_point.call(end_local)

		var clipped = _clip_line_to_rect(start, end_point, grid_rect)
		if clipped != null:
			add_snap_point.call(clipped[0], snap_color, snap_size)
			add_snap_point.call(clipped[1], snap_color, snap_size)

	# Always add the 4 table corners as snap points
	var corner_color = SNAP_CORNER
	var corner_size = 6.0 * zoom
	var corners = [
		grid_rect.position,                                      # Top-left
		grid_rect.position + Vector2(grid_rect.size.x, 0),       # Top-right
		grid_rect.position + Vector2(0, grid_rect.size.y),       # Bottom-left
		grid_rect.end                                            # Bottom-right
	]
	for corner in corners:
		add_snap_point.call(corner, corner_color, corner_size)

	map_layout._snap_points_valid = true


func _draw_mission_objectives(grid_rect: Rect2, pixels_per_inch_x: float, pixels_per_inch_y: float) -> void:
	## Draw mission objectives on the 1" grid
	## Objectives are displayed as target circles with 3" seize radius rings
	if not map_layout:
		return

	var grid_dims = map_layout._calculate_grid_dimensions()
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(map_layout.grid_rotation_degrees)

	# Half of total inches (for centering)
	var half_inches_x = grid_dims.x * 3.0 / 2.0
	var half_inches_y = grid_dims.y * 3.0 / 2.0

	# Helper to convert table-centred 1" coordinates to screen position
	var inch_to_screen = func(table_pos: Vector2) -> Vector2:
		var inch_pos: Vector2 = map_layout.objective_inches(table_pos, true)
		var local_x = (inch_pos.x - half_inches_x) * pixels_per_inch_x
		var local_y = (inch_pos.y - half_inches_y) * pixels_per_inch_y
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			local_x * cos_a - local_y * sin_a,
			local_x * sin_a + local_y * cos_a
		) + center

	var zoom = map_layout.zoom_level if map_layout else 1.0

	# Draw 1" fine grid when in objectives editing mode
	if map_layout.objectives_editing:
		_draw_fine_grid(grid_rect, pixels_per_inch_x, pixels_per_inch_y)

	# Calculate 3" seize radius in pixels (average of x and y scale)
	var seize_radius_inches = 3.0
	var seize_radius_pixels = seize_radius_inches * (pixels_per_inch_x + pixels_per_inch_y) / 2.0

	# Colors
	var objective_color = OBJECTIVE
	var objective_outline = OBJECTIVE_OUTLINE
	var seize_ring_color = Color(OBJECTIVE, 0.3)
	var seize_ring_border = Color(OBJECTIVE, 0.6)
	var objective_size = 12.0 * zoom  # Size in pixels

	# First pass: Draw 3" seize radius rings (behind objectives)
	for i in range(map_layout.mission_objectives.size()):
		var obj_pos = map_layout.mission_objectives[i]
		var screen_pos = inch_to_screen.call(obj_pos)

		# Draw seize radius ring (3" = capture zone)
		_draw_circle_ring(screen_pos, seize_radius_pixels, seize_ring_color, seize_ring_border, 2.0 * zoom)

	# Second pass: Draw objective markers (on top of rings)
	for i in range(map_layout.mission_objectives.size()):
		var obj_pos = map_layout.mission_objectives[i]
		var screen_pos = inch_to_screen.call(obj_pos)

		# Skip marker if outside visible area (ring may still be partially visible)
		if not grid_rect.grow(seize_radius_pixels).has_point(screen_pos):
			continue

		# Draw objective marker (concentric circles like a target)
		# Outer ring
		draw_circle(screen_pos, objective_size, objective_outline)
		draw_circle(screen_pos, objective_size - 2 * zoom, objective_color)

		# Middle ring
		draw_circle(screen_pos, objective_size * 0.6, objective_outline)
		draw_circle(screen_pos, objective_size * 0.6 - 1.5 * zoom, objective_color)

		# Center dot
		draw_circle(screen_pos, objective_size * 0.25, objective_outline)

		# Draw objective number
		var font = _font()
		var label = str(i + 1)
		draw_string(font, screen_pos + Vector2(objective_size + 4, 4) * zoom, label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, int(12 * zoom), objective_color)

	# Third pass: Draw warning lines between objectives that are too close (<9")
	_draw_objective_distance_warnings(inch_to_screen, zoom)


## Mirror the live 3D sandbox terrain props as 2D footprint rectangles. The 3D table is the
## source of truth (group "sandbox_terrain"); this is a read-only overview so deployment zones
## and objectives can be planned around the casual layout. World metres → table-centre inches
## → screen, with each prop's own yaw plus the grid rotation applied.
func _draw_sandbox_terrain(grid_rect: Rect2, pixels_per_inch_x: float, pixels_per_inch_y: float) -> void:
	var props := get_tree().get_nodes_in_group("sandbox_terrain")
	if props.is_empty():
		return

	var center := grid_rect.position + grid_rect.size / 2.0
	var angle_rad := deg_to_rad(map_layout.grid_rotation_degrees)
	var cos_a := cos(angle_rad)
	var sin_a := sin(angle_rad)
	var to_screen := func(inch_from_center: Vector2) -> Vector2:
		var lx := inch_from_center.x * pixels_per_inch_x
		var ly := inch_from_center.y * pixels_per_inch_y
		return Vector2(lx * cos_a - ly * sin_a, lx * sin_a + ly * cos_a) + center

	for node in props:
		if not is_instance_valid(node) or not node is Node3D:
			continue
		var fp = node.get("footprint_inches")
		if typeof(fp) != TYPE_VECTOR2 or fp == Vector2.ZERO:
			continue
		var node3d := node as Node3D
		var center_inch := Vector2(node3d.global_position.x, node3d.global_position.z) / SANDBOX_INCH_M
		# Godot yaw maps to a -yaw rotation in the (x, z) screen plane.
		var prop_angle := -node3d.rotation.y
		var pa_cos := cos(prop_angle)
		var pa_sin := sin(prop_angle)
		var hw: float = fp.x * 0.5
		var hd: float = fp.y * 0.5
		var locals := [Vector2(-hw, -hd), Vector2(hw, -hd), Vector2(hw, hd), Vector2(-hw, hd)]
		var pts := PackedVector2Array()
		for l in locals:
			var r := Vector2(l.x * pa_cos - l.y * pa_sin, l.x * pa_sin + l.y * pa_cos)
			pts.append(to_screen.call(center_inch + r))

		var kind := int(node.get_meta("prop_kind", 0))
		draw_colored_polygon(pts, SANDBOX_FILL_COLORS.get(kind, SANDBOX_FILL_COLORS[0]))
		for i in range(4):
			draw_line(pts[i], pts[(i + 1) % 4], SANDBOX_BORDER_COLOR, 1.5)

		# Floor-count badge for multi-storey ruins.
		var levels := int(node.get_meta("sandbox_level_count", 1))
		if levels > 1:
			var center_px: Vector2 = to_screen.call(center_inch)
			draw_string(_font(), center_px + Vector2(-4, 5), str(levels),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 14, SANDBOX_BORDER_COLOR)


## Draw warning indicators between objectives that are closer than 9"
func _draw_objective_distance_warnings(inch_to_screen: Callable, zoom: float) -> void:
	const MIN_DISTANCE_INCHES := 9.0
	var warning_color = WARNING_LINE
	var warning_fill = Color(HouseStyle.DANGER, 0.3)

	for i in range(map_layout.mission_objectives.size()):
		for j in range(i + 1, map_layout.mission_objectives.size()):
			var pos_i = map_layout.mission_objectives[i]
			var pos_j = map_layout.mission_objectives[j]
			var dist = pos_i.distance_to(pos_j)

			if dist < MIN_DISTANCE_INCHES:
				var screen_i = inch_to_screen.call(pos_i)
				var screen_j = inch_to_screen.call(pos_j)

				# Draw red dashed line between the two objectives
				_draw_warning_line(screen_i, screen_j, warning_color, 3.0 * zoom)

				# Draw exclamation mark at midpoint
				var midpoint = (screen_i + screen_j) / 2.0
				_draw_exclamation_mark(midpoint, warning_color, warning_fill, zoom)

				# Draw distance label
				var font = _font()
				var dist_label = "%.1f\"" % dist
				draw_string(font, midpoint + Vector2(12, -8) * zoom, dist_label,
					HORIZONTAL_ALIGNMENT_LEFT, -1, int(11 * zoom), warning_color)


## Draw a warning line (dashed red line with arrow heads)
func _draw_warning_line(from: Vector2, to: Vector2, color: Color, width: float) -> void:
	var direction = (to - from).normalized()
	var length = from.distance_to(to)
	var dash_length = 8.0
	var gap_length = 4.0

	# Draw dashed line
	var current_dist = 0.0
	while current_dist < length:
		var dash_start = from + direction * current_dist
		var dash_end_dist = min(current_dist + dash_length, length)
		var dash_end = from + direction * dash_end_dist
		draw_line(dash_start, dash_end, color, width)
		current_dist += dash_length + gap_length

	# Draw small arrow heads at both ends pointing inward (indicating "too close")
	var arrow_size = 8.0
	var arrow_angle = 0.5  # radians

	# Arrow at 'from' pointing toward 'to'
	var arrow1_dir = direction
	var arrow1_left = from + arrow1_dir.rotated(PI - arrow_angle) * arrow_size + direction * 5
	var arrow1_right = from + arrow1_dir.rotated(PI + arrow_angle) * arrow_size + direction * 5
	var arrow1_tip = from + direction * 5
	draw_line(arrow1_tip, arrow1_left, color, width)
	draw_line(arrow1_tip, arrow1_right, color, width)

	# Arrow at 'to' pointing toward 'from'
	var arrow2_dir = -direction
	var arrow2_left = to + arrow2_dir.rotated(PI - arrow_angle) * arrow_size - direction * 5
	var arrow2_right = to + arrow2_dir.rotated(PI + arrow_angle) * arrow_size - direction * 5
	var arrow2_tip = to - direction * 5
	draw_line(arrow2_tip, arrow2_left, color, width)
	draw_line(arrow2_tip, arrow2_right, color, width)


## Draw an exclamation mark warning symbol
func _draw_exclamation_mark(pos: Vector2, color: Color, fill_color: Color, zoom: float) -> void:
	var marker_size = 20.0 * zoom

	# Draw warning triangle background
	var triangle_points = PackedVector2Array([
		pos + Vector2(0, -marker_size * 0.6),      # Top
		pos + Vector2(-marker_size * 0.5, marker_size * 0.4),  # Bottom left
		pos + Vector2(marker_size * 0.5, marker_size * 0.4)    # Bottom right
	])
	draw_colored_polygon(triangle_points, fill_color)

	# Draw triangle border
	for i in range(3):
		var next_i = (i + 1) % 3
		draw_line(triangle_points[i], triangle_points[next_i], color, 2.0 * zoom)

	# Draw exclamation mark
	var exclaim_color = color
	# Vertical bar
	draw_line(pos + Vector2(0, -marker_size * 0.35), pos + Vector2(0, marker_size * 0.05), exclaim_color, 3.0 * zoom)
	# Dot
	draw_circle(pos + Vector2(0, marker_size * 0.22), 2.5 * zoom, exclaim_color)


## Draw a filled circle with a border ring
func _draw_circle_ring(pos: Vector2, radius: float, fill_color: Color, border_color: Color, border_width: float) -> void:
	# Draw filled circle
	draw_circle(pos, radius, fill_color)
	# Draw border as arc (full circle)
	draw_arc(pos, radius, 0, TAU, 64, border_color, border_width)


# ==============================================================================
# WALL-SEGMENT RENDERING
# ==============================================================================

func _draw_wall_segments(grid_rect: Rect2, cell_size: Vector2, grid_dims: Vector2i) -> void:
	## Draw placed wall segments as thick colored lines on cell edges
	if not map_layout:
		return

	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(map_layout.grid_rotation_degrees)
	var half_grid_cells = Vector2(grid_dims.x / 2.0, grid_dims.y / 2.0)

	var wall_color = WALL
	var wall_outline = WALL_OUTLINE
	var zoom = map_layout.zoom_level if map_layout else 1.0
	var wall_width = 4.0 * zoom

	var rotate_point = func(p: Vector2) -> Vector2:
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			p.x * cos_a - p.y * sin_a,
			p.x * sin_a + p.y * cos_a
		) + center

	for wall in map_layout.wall_segments:
		var cell: Vector2i = wall.get("edge_cell", Vector2i.ZERO)
		var side: int = wall.get("edge_side", 0)

		# Calculate edge start/end in local space (relative to grid center)
		var edge_points = _get_edge_local_points(cell, side, cell_size, half_grid_cells)
		if edge_points.is_empty():
			continue

		var start = rotate_point.call(edge_points[0])
		var end_pt = rotate_point.call(edge_points[1])

		# Draw outline first (slightly wider)
		draw_line(start, end_pt, wall_outline, wall_width + 2.0)
		# Draw wall line on top
		draw_line(start, end_pt, wall_color, wall_width)

		# Draw small perpendicular ticks at each end to indicate wall height
		var dir = (end_pt - start).normalized()
		var perp = Vector2(-dir.y, dir.x) * 6.0 * zoom
		draw_line(start - perp, start + perp, wall_color, 1.5)
		draw_line(end_pt - perp, end_pt + perp, wall_color, 1.5)


func _get_edge_local_points(cell: Vector2i, side: int, cell_size: Vector2, half_grid_cells: Vector2) -> Array:
	## Calculate edge start/end points in local (unrotated) space
	## side: 0=North, 1=East, 2=South, 3=West
	var cx = (cell.x - half_grid_cells.x + 0.5) * cell_size.x
	var cy = (cell.y - half_grid_cells.y + 0.5) * cell_size.y
	var hx = cell_size.x / 2.0
	var hy = cell_size.y / 2.0

	match side:
		0:  # North edge
			return [Vector2(cx - hx, cy - hy), Vector2(cx + hx, cy - hy)]
		1:  # East edge
			return [Vector2(cx + hx, cy - hy), Vector2(cx + hx, cy + hy)]
		2:  # South edge
			return [Vector2(cx - hx, cy + hy), Vector2(cx + hx, cy + hy)]
		3:  # West edge
			return [Vector2(cx - hx, cy - hy), Vector2(cx - hx, cy + hy)]

	return []


# ==============================================================================
# PLACED-OBJECTS RENDERING
# ==============================================================================

func _draw_placed_objects(grid_rect: Rect2, cell_size: Vector2, grid_dims: Vector2i) -> void:
	## Draw markers for placed trees, containers and dangerous hazards on the 2D grid
	if not map_layout:
		return

	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(map_layout.grid_rotation_degrees)
	var half_grid_cells = Vector2(grid_dims.x / 2.0, grid_dims.y / 2.0)
	var zoom = map_layout.zoom_level if map_layout else 1.0

	var tree_color = Color(HouseStyle.OK, 0.8)
	var container_color = Color(HouseStyle.WARN, 0.8)
	var dangerous_color = Color(HouseStyle.DANGER, 0.8)
	var marker_size = 4.0 * zoom

	var rotate_point = func(p: Vector2) -> Vector2:
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			p.x * cos_a - p.y * sin_a,
			p.x * sin_a + p.y * cos_a
		) + center

	for obj in map_layout.placed_objects:
		var cell: Vector2i = obj.get("cell", Vector2i.ZERO)
		var offset: Vector2 = obj.get("offset", Vector2(0.5, 0.5))
		var obj_type: String = obj.get("object_type", "tree")

		# Calculate position within cell (offset 0-1 maps to cell area)
		var local_x = (cell.x - half_grid_cells.x + offset.x) * cell_size.x
		var local_y = (cell.y - half_grid_cells.y + offset.y) * cell_size.y
		var screen_pos = rotate_point.call(Vector2(local_x, local_y))

		if obj_type == "tree":
			# Tree: filled circle with a white cross
			draw_circle(screen_pos, marker_size, tree_color)
			var cross_len = marker_size * 0.7
			draw_line(screen_pos - Vector2(cross_len, 0), screen_pos + Vector2(cross_len, 0), HouseStyle.INK, 1.0)
			draw_line(screen_pos - Vector2(0, cross_len), screen_pos + Vector2(0, cross_len), HouseStyle.INK, 1.0)
		elif obj_type == "container":
			# Container: filled square
			var half = marker_size * 0.8
			var rect = Rect2(screen_pos - Vector2(half, half), Vector2(half * 2, half * 2))
			draw_rect(rect, container_color, true)
			draw_rect(rect, HouseStyle.INK, false, 1.0)
		else:
			# Dangerous hazard (mine / puddle): filled diamond
			var d = marker_size
			var diamond := PackedVector2Array([
				screen_pos + Vector2(0, -d),
				screen_pos + Vector2(d, 0),
				screen_pos + Vector2(0, d),
				screen_pos + Vector2(-d, 0),
			])
			draw_colored_polygon(diamond, dangerous_color)


## Map a grid-point (cell corner) coordinate to screen space, applying grid rotation.
func _grid_point_to_screen(gx: float, gy: float, grid_rect: Rect2, cell_size: Vector2, grid_dims: Vector2i) -> Vector2:
	var center := grid_rect.position + grid_rect.size / 2.0
	var angle_rad := deg_to_rad(map_layout.grid_rotation_degrees)
	var lx := (gx - grid_dims.x / 2.0) * cell_size.x
	var ly := (gy - grid_dims.y / 2.0) * cell_size.y
	return Vector2(lx * cos(angle_rad) - ly * sin(angle_rad), lx * sin(angle_rad) + ly * cos(angle_rad)) + center


## The two grid-point corners of a cell edge (0=N, 1=E, 2=S, 3=W).
func _edge_corners(cell: Vector2i, side: int) -> Array:
	match side:
		0: return [Vector2(cell.x, cell.y), Vector2(cell.x + 1, cell.y)]
		1: return [Vector2(cell.x + 1, cell.y), Vector2(cell.x + 1, cell.y + 1)]
		2: return [Vector2(cell.x, cell.y + 1), Vector2(cell.x + 1, cell.y + 1)]
		3: return [Vector2(cell.x, cell.y), Vector2(cell.x, cell.y + 1)]
	return [Vector2.ZERO, Vector2.ZERO]


## Translucent ghost of the prefab about to be placed (footprint + wall L) at the cursor.
func _draw_prefab_preview(grid_rect: Rect2, cell_size: Vector2, grid_dims: Vector2i) -> void:
	var key: String = map_layout.selected_prefab_key
	if not TerrainPrefabs.has_prefab(key):
		return
	var origin: Vector2i = map_layout._preview_cell
	var rot: int = map_layout._preview_rotation
	var flip: bool = map_layout._preview_flip

	var ttype: int = TerrainPrefabs.terrain_type(key)
	var col: Color = map_layout.TERRAIN_COLORS.get(ttype, HouseStyle.INK)
	col.a = 0.45
	for cell in TerrainPrefabs.footprint_cells(key, origin, rot, flip):
		var poly := PackedVector2Array([
			_grid_point_to_screen(cell.x, cell.y, grid_rect, cell_size, grid_dims),
			_grid_point_to_screen(cell.x + 1, cell.y, grid_rect, cell_size, grid_dims),
			_grid_point_to_screen(cell.x + 1, cell.y + 1, grid_rect, cell_size, grid_dims),
			_grid_point_to_screen(cell.x, cell.y + 1, grid_rect, cell_size, grid_dims),
		])
		draw_colored_polygon(poly, col)
		for i in range(4):
			draw_line(poly[i], poly[(i + 1) % 4], Color(HouseStyle.INK, 0.7), 1.0)

	for seg in TerrainPrefabs.wall_segments_for(key, origin, rot, flip):
		var pts := _edge_corners(seg["edge_cell"], seg["edge_side"])
		draw_line(
			_grid_point_to_screen(pts[0].x, pts[0].y, grid_rect, cell_size, grid_dims),
			_grid_point_to_screen(pts[1].x, pts[1].y, grid_rect, cell_size, grid_dims),
			Color(HouseStyle.ACCENT, 0.95), 3.0)


## Bright outline around every footprint cell of the currently selected piece.
func _draw_selected_piece_outline(grid_rect: Rect2, cell_size: Vector2, grid_dims: Vector2i) -> void:
	var idx: int = map_layout._piece_index_by_id(map_layout._selected_piece_id)
	if idx < 0:
		return
	var p: Dictionary = map_layout.placed_pieces[idx]
	for cell in TerrainPrefabs.footprint_cells(p["prefab_key"], p["origin"], p.get("rotation", 0), p.get("flip", false)):
		var poly := PackedVector2Array([
			_grid_point_to_screen(cell.x, cell.y, grid_rect, cell_size, grid_dims),
			_grid_point_to_screen(cell.x + 1, cell.y, grid_rect, cell_size, grid_dims),
			_grid_point_to_screen(cell.x + 1, cell.y + 1, grid_rect, cell_size, grid_dims),
			_grid_point_to_screen(cell.x, cell.y + 1, grid_rect, cell_size, grid_dims),
		])
		for i in range(4):
			draw_line(poly[i], poly[(i + 1) % 4], Color(HouseStyle.GOLD, 0.95), 2.5)


# Zone / objective / wall / snap colours from the house tokens (terrain-type fills are data: map_layout.gd)
const ZONE_FILL_P1 := Color(HouseStyle.ACCENT, 0.25)
const ZONE_FILL_P2 := Color(HouseStyle.DANGER, 0.25)
const ZONE_EDGE_P1 := Color(HouseStyle.ACCENT, 0.6)
const ZONE_EDGE_P2 := Color(HouseStyle.DANGER, 0.6)
const ZONE_LABEL_INK := LABEL_INK
const ZONE_LABEL_PLATE := HouseStyle.PANEL
const ZONE_LABEL_RIM_P1 := Color(HouseStyle.ACCENT, 0.85)
const ZONE_LABEL_RIM_P2 := Color(HouseStyle.DANGER, 0.85)
const ZONE_LABEL_SIZE := 14
const ZONE_LABEL_PAD_X := HouseStyle.PAD_PILL_X
const ZONE_LABEL_PAD_Y := 3.0
const ZONE_LABEL_ACCENT_WIDTH := 3
const ZONE_LABEL_INSET := Vector2(8.0, 8.0)
const SNAP_POINT := Color(HouseStyle.GOLD, 0.9)
const SNAP_CORNER := HouseStyle.WARN
const OBJECTIVE := HouseStyle.GOLD
const OBJECTIVE_OUTLINE := HouseStyle.ON_GOLD
const WARNING_LINE := Color(HouseStyle.DANGER, 0.9)
const WALL := Color(HouseStyle.WARN, 0.9)
const WALL_OUTLINE := Color(HouseStyle.ON_GOLD, 0.8)


## The house font for canvas text.
func _font() -> Font:
	return HouseStyle.theme().default_font


## Cached dark house-style plate with a player-coloured left accent and rim for deployment labels.
func _zone_label_plate(rim: Color) -> StyleBoxFlat:
	if _zone_label_plates.has(rim):
		return _zone_label_plates[rim]
	var box := StyleBoxFlat.new()
	box.bg_color = ZONE_LABEL_PLATE
	box.border_color = rim
	box.set_border_width_all(HouseStyle.BORDER)
	box.border_width_left = ZONE_LABEL_ACCENT_WIDTH
	box.set_corner_radius_all(HouseStyle.RADIUS_KEYCAP)
	_zone_label_plates[rim] = box
	return box


## Draw a deployment-zone player label over a dark house-style plate so it reads as clearly as the size caption.
func _draw_zone_label(top_left: Vector2, text: String, rim: Color, font_size: int = ZONE_LABEL_SIZE) -> void:
	var font := _font()
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var ascent := font.get_ascent(font_size)
	var text_h := ascent + font.get_descent(font_size)
	var extra_left := float(ZONE_LABEL_ACCENT_WIDTH - HouseStyle.BORDER)
	var plate_rect := Rect2(
		top_left,
		Vector2(text_size.x + float(ZONE_LABEL_PAD_X) * 2.0 + extra_left, text_h + ZONE_LABEL_PAD_Y * 2.0)
	)
	draw_style_box(_zone_label_plate(rim), plate_rect)
	var baseline := Vector2(top_left.x + float(ZONE_LABEL_PAD_X) + extra_left, top_left.y + ZONE_LABEL_PAD_Y + ascent)
	draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ZONE_LABEL_INK)
	drawn_zone_labels.append({
		"text": text,
		"rect": plate_rect,
		"ink": ZONE_LABEL_INK,
		"plate": ZONE_LABEL_PLATE,
		"rim": rim,
		"font": font,
		"font_size": font_size,
	})
