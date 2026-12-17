extends GdUnitTestSuite
## A10 (Map editor plan): the canvas overlays (deployment zones P1 = accent / P2 = danger, snap points,
## objectives, distance warnings, walls, placed objects, piece preview and selection outline) take their
## colours from HouseStyle tokens and their text from the house font - no colour literals, no Open Sans.
## Terrain-type fills stay data (TERRAIN_COLORS in map_layout.gd).

const PATH := "res://scripts/map_layout_grid.gd"
const FUNCS := ["_draw_deployment_zones", "_draw_custom_zones", "_draw_boundary_snap_points", "_draw_mission_objectives",
	"_draw_sandbox_terrain", "_draw_objective_distance_warnings", "_draw_wall_segments", "_draw_placed_objects",
	"_draw_prefab_preview", "_draw_selected_piece_outline"]


func _func_source(fn: String) -> String:
	var text := FileAccess.get_file_as_string(PATH)
	var start := text.find("func %s(" % fn)
	var end := text.find("\nfunc ", start + 1)
	return text.substr(start, (end if end >= 0 else text.length()) - start)


func test_a10_overlay_functions_hold_no_raw_colours_or_fallback_font() -> void:
	var raw := RegEx.create_from_string("Color\\((?!HouseStyle\\.|OBJECTIVE)")
	for fn in FUNCS:
		var src := _func_source(fn)
		assert_str(src).override_failure_message("%s not found" % fn).is_not_empty()
		assert_bool(raw.search(src) != null).override_failure_message("A10 — %s has a raw Color( literal" % fn).is_false()
		for needle in ["Color.WHITE", "ThemeDB.fallback_font"]:
			assert_bool(src.contains(needle)).override_failure_message("A10 — %s still contains %s" % [fn, needle]).is_false()


func test_a10_player_zones_are_accent_and_danger() -> void:
	var consts: Dictionary = (load(PATH) as Script).get_script_constant_map()
	assert_bool(consts.has("ZONE_FILL_P1") and consts.has("ZONE_EDGE_P2")).override_failure_message("A10 — no zone consts").is_true()
	if not consts.has("ZONE_FILL_P1"):
		return
	assert_bool(Color(consts["ZONE_EDGE_P1"], 1.0) == Color(HouseStyle.ACCENT, 1.0)).is_true()
	assert_bool(Color(consts["ZONE_EDGE_P2"], 1.0) == Color(HouseStyle.DANGER, 1.0)).is_true()
	assert_bool(consts["OBJECTIVE"] == HouseStyle.GOLD).is_true()


static func _composite(fg: Color, bg: Color) -> Color:
	var a := clampf(fg.a, 0.0, 1.0)
	return Color(
		fg.r * a + bg.r * (1.0 - a),
		fg.g * a + bg.g * (1.0 - a),
		fg.b * a + bg.b * (1.0 - a),
		1.0
	)


static func _rel_luminance(c: Color) -> float:
	var lin := func(v: float) -> float:
		return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)


static func _contrast_ratio(fg: Color, bg: Color) -> float:
	var l1 := _rel_luminance(_composite(fg, bg))
	var l2 := _rel_luminance(bg)
	return (maxf(l1, l2) + 0.05) / (minf(l1, l2) + 0.05)


func test_deployment_band_labels_match_caption_legibility_and_font() -> void:
	var scene: PackedScene = load("res://scenes/map_layout.tscn")
	var ed: Control = auto_free(scene.instantiate())
	add_child(ed)
	ed.size = Vector2(1280, 720)
	await get_tree().process_frame
	ed._on_deployment_type_selected(1)
	ed.grid_container.queue_redraw()
	await get_tree().process_frame
	await get_tree().process_frame

	var grid: Control = ed.grid_container
	var labels_val: Variant = grid.get("drawn_zone_labels")
	assert_bool(labels_val is Array).override_failure_message(
		"Deployment labels are not drawn through a high-contrast zone label plate"
	).is_true()
	if not (labels_val is Array):
		return
	var labels: Array = labels_val
	assert_int(labels.size()).is_equal(2)
	if labels.size() != 2:
		return

	var consts: Dictionary = (load(PATH) as Script).get_script_constant_map()
	var caption_bg: Color = consts["GRID_BACKGROUND"]
	var caption_contrast := _contrast_ratio(consts["LABEL_INK"], caption_bg)
	var expected_texts := ["Player 1 (12\")", "Player 2 (12\")"]
	var band_fills: Array[Color] = [consts["ZONE_FILL_P1"], consts["ZONE_FILL_P2"]]
	var expected_rims: Array[Color] = [HouseStyle.ACCENT, HouseStyle.DANGER]

	for i in 2:
		var entry: Dictionary = labels[i]
		assert_str(str(entry.get("text", ""))).is_equal(expected_texts[i])
		assert_object(entry.get("font")).is_same(HouseStyle.theme().default_font)
		var rect: Rect2 = entry.get("rect", Rect2())
		assert_bool(rect.has_area()).is_true()
		var ink: Color = entry.get("ink", Color.TRANSPARENT)
		var plate: Color = entry.get("plate", Color.TRANSPARENT)
		var rim: Color = entry.get("rim", Color.TRANSPARENT)
		assert_float(ink.a).is_greater_equal(0.95)
		assert_bool(Color(rim, 1.0) == Color(expected_rims[i], 1.0)).is_true()
		var band_bg := _composite(band_fills[i], caption_bg)
		var label_bg := _composite(plate, band_bg)
		var ratio := _contrast_ratio(ink, label_bg)
		assert_float(ratio).override_failure_message(
			"%s contrast %.2f is below legible threshold (caption %.2f)" % [expected_texts[i], ratio, caption_contrast]
		).is_greater_equal(minf(caption_contrast, 7.0))
		# Also stays legible when bright terrain or a rendered board sits underneath the band.
		var bright_band_bg := _composite(band_fills[i], Color(1.0, 1.0, 1.0, 1.0))
		var bright_label_bg := _composite(plate, bright_band_bg)
		assert_float(_contrast_ratio(ink, bright_label_bg)).is_greater_equal(7.0)


func test_custom_zone_labels_use_the_same_legible_plate() -> void:
	var scene: PackedScene = load("res://scenes/map_layout.tscn")
	var ed: Control = auto_free(scene.instantiate())
	add_child(ed)
	ed.size = Vector2(1280, 720)
	await get_tree().process_frame
	ed.custom_zone_vertices_p1.assign([Vector2(6, 6), Vector2(24, 6), Vector2(24, 18)])
	ed.custom_zone_vertices_p2.assign([Vector2(48, 30), Vector2(66, 30), Vector2(66, 42)])
	ed._on_deployment_type_selected(2)
	ed.grid_container.queue_redraw()
	await get_tree().process_frame
	await get_tree().process_frame

	var labels_val: Variant = ed.grid_container.get("drawn_zone_labels")
	assert_bool(labels_val is Array).override_failure_message(
		"Custom zone labels are not drawn through a high-contrast zone label plate"
	).is_true()
	if not (labels_val is Array):
		return
	var texts: Array = (labels_val as Array).map(func(e: Dictionary) -> String: return str(e.get("text", "")))
	assert_array(texts).contains_exactly(["P1", "P2"])
