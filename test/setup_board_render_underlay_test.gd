extends GdUnitTestSuite
## The layout editor opened for zones or objectives on a generated board (Deepworks, the ruin town) shows the board's
## rendered top-down picture (TablePreviewRender, the rail picture's render) under its grid, zones and objectives once
## the render is ready; until then the schematic stays as the placeholder. A board point lands on the same picture
## point in the editor as in the render. Generated boards are laid on 4 x 4 ft tables only; the other sizes (72 x 48 in
## and 180 x 120 cm) put the same board on a resized table to check the mapping there too.
## Red before: the editor drew only the schematic and had no render.

const CM_PER_FT := 30.48
## Half a texture pixel: the editor and the render agree when a board point is off by no more than this.
const TOLERANCE_PX := 0.5
## The fake render's pixels per foot (any size works; distinct per axis so a swapped axis fails).
const RENDER_PX_PER_FT := Vector2(100, 90)
const SIZES := [Vector2(4, 4), Vector2(6, 4), Vector2(180, 120) / CM_PER_FT]
## Board points in table-centred inches as fractions of the half table.
const POINTS := [Vector2(0, 0), Vector2(-0.75, -0.5), Vector2(0.5, 0.8)]


var _root_size: Vector2i


func before_test() -> void:
	_root_size = get_tree().root.size
	get_tree().root.size = Vector2i(1600, 900)


func after_test() -> void:
	get_tree().root.size = _root_size


## Explicit async gate for the fake render builder so the test checks the schematic placeholder
## before releasing the build, instead of racing a wall-clock debounce timer against frame time.
class _BuildGate extends RefCounted:
	signal release
	var released := false

	func hold() -> void:
		if not released:
			await release

	func finish() -> void:
		released = true
		release.emit()


func _renderer(feet: Vector2, gate: _BuildGate) -> TablePreviewRender:
	var renderer: TablePreviewRender = auto_free(TablePreviewRender.new())
	renderer.debounce_s = 0.0
	var image := Image.create(int(feet.x * RENDER_PX_PER_FT.x), int(feet.y * RENDER_PX_PER_FT.y), false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	renderer.builder = func(_spec: Dictionary, _current: Callable) -> Texture2D:
		await gate.hold()
		return ImageTexture.create_from_image(image)
	add_child(renderer)
	return renderer


## Where the editor puts a board point `p` (table-centred inches): its objectives' mapping (map_layout_grid.gd
## _draw_mission_objectives) - the table rect's centre plus the offset in pixels per inch, no rotation on a board.
func _editor_point(grid: Control, feet: Vector2, p: Vector2) -> Vector2:
	var rect: Rect2 = grid.call("_get_zoomed_grid_rect")
	return rect.get_center() + p * rect.size.x / (feet.x * 12.0)


func _faults(grid: Control, feet: Vector2, label: String) -> Array[String]:
	var drawn: Variant = grid.get("drawn_render")
	if not drawn is Dictionary or (drawn as Dictionary).is_empty():
		return ["%s: the editor shows no render" % label]
	var rect: Rect2 = drawn.rect
	var region: Rect2 = drawn.region
	var texture_size := feet * RENDER_PX_PER_FT
	var faults: Array[String] = []
	for f: Vector2 in POINTS:
		var p := f * feet * 6.0
		var e := _editor_point(grid, feet, p)
		if not rect.grow(0.01).has_point(e):
			faults.append("%s: board point %s at %s lies outside the drawn render %s" % [label, p, e, rect])
			continue
		var got := region.position + (e - rect.position) / rect.size * region.size
		var want := (p + feet * 6.0) / (feet * 12.0) * Vector2(int(texture_size.x), int(texture_size.y))
		if got.distance_to(want) > TOLERANCE_PX:
			faults.append("%s: board point %s shows render pixel %s, the render has it at %s" % [label, p, got, want])
	return faults


@warning_ignore('unused_parameter')
func test_the_editor_shows_the_render_once_ready_and_aligned(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var faults: Array[String] = []
	for system: String in ["gff", "aofs"]:   # Deepworks, the ruin town
		for feet: Vector2 in SIZES:
			var layout: SetupLayout = auto_free(SetupLayout.new())
			add_child(layout)
			layout.set_table(Vector2(4, 4), system)
			assert_bool(layout.choose("board")).override_failure_message(system).is_true()
			layout.editor.table_size_feet = feet
			var gate := _BuildGate.new()
			var renderer := _renderer(feet, gate)
			layout.set("renderer", renderer)   # (set/get: red on main without a parse error)
			var monitor := monitor_signals(renderer)
			for mode: String in ["deployment", "objectives"]:
				var label := "%s %.1fx%.1f ft %s" % [system, feet.x, feet.y, mode]
				layout.open_editor(mode)
				var grid: Control = layout.editor.grid_container
				await get_tree().process_frame
				if mode == "deployment":   # the first opening: the schematic until the render is built
					var drawn: Variant = grid.get("drawn_render")
					if drawn is Dictionary and not (drawn as Dictionary).is_empty():
						faults.append("%s: a render showed before it was built" % label)
					if (grid.call("board_underlay_rects", Rect2(0, 0, 480, 480)) as Array).is_empty():
						faults.append("%s: no schematic as the placeholder" % label)
					gate.finish()
					await assert_signal(monitor).wait_until(3000).is_emitted("rendered", [TablePreviewRender.key_of(layout.preview_spec())])
				for _i in 2:
					await get_tree().process_frame
				faults.append_array(_faults(grid, feet, label))
				layout.editor.layout_closed.emit()
			layout.choose("empty")   # another way: no board, no render under the grid
			layout.open_editor("objectives")
			await get_tree().process_frame
			var plain: Variant = layout.editor.grid_container.get("drawn_render")
			if plain is Dictionary and not (plain as Dictionary).is_empty():
				faults.append("%s %.1fx%.1f ft: the render stayed under an empty table" % [system, feet.x, feet.y])
			layout.editor.layout_closed.emit()
	assert_array(faults).override_failure_message("\n".join(faults)).is_empty()
