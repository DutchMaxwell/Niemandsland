extends GdUnitTestSuite
## Tests the main-menu diorama gating: pure tier rule, and the AUTO-mode guard that
## keeps tests/headless runs on the lightweight sky-only path (no R2-backed 3D).


func test_should_build_diorama_per_tier() -> void:
	assert_bool(MenuDiorama.should_build_diorama(GraphicsSettings.QualityPreset.PERFORMANCE)).is_false()
	assert_bool(MenuDiorama.should_build_diorama(GraphicsSettings.QualityPreset.LOW)).is_true()
	assert_bool(MenuDiorama.should_build_diorama(GraphicsSettings.QualityPreset.MEDIUM)).is_true()
	assert_bool(MenuDiorama.should_build_diorama(GraphicsSettings.QualityPreset.HIGH)).is_true()
	assert_bool(MenuDiorama.should_build_diorama(GraphicsSettings.QualityPreset.ULTRA)).is_true()


func test_auto_mode_stays_sky_only_outside_current_scene() -> void:
	var diorama := MenuDiorama.new()
	add_child(auto_free(diorama))
	await get_tree().process_frame
	# Not the current scene -> sky-only: no terrain overlay, no war ambience.
	assert_object(_find_by_script(diorama, "terrain_overlay.gd")).is_null()
	assert_object(_find_by_script(diorama, "war_ambience.gd")).is_null()
	# But the lighting controller exists in BOTH modes (menu Settings binds to it).
	assert_object(diorama.get_lighting_controller()).is_not_null()


func test_sky_only_mode_never_builds() -> void:
	var diorama := MenuDiorama.new()
	diorama.mode = MenuDiorama.Mode.SKY_ONLY
	add_child(auto_free(diorama))
	await get_tree().process_frame
	assert_object(_find_by_script(diorama, "terrain_overlay.gd")).is_null()


func _find_by_script(root: Node, script_file: String) -> Node:
	for child in root.get_children():
		var script: Script = child.get_script() as Script
		if script != null and script.resource_path.ends_with(script_file):
			return child
		var found := _find_by_script(child, script_file)
		if found != null:
			return found
	return null


## The backdrop breathes: 0.012 m sideways along the camera's right vector on a 40 s sine, plus a 2 % push-in
## over 60 s and back; at rest at t = 0 and with Reduce Motion. RED on main: no such path.
func test_camera_drifts_sideways_and_pushes_in_and_rests_at_zero() -> void:
	var script: GDScript = load("res://scripts/menu_diorama.gd")
	assert_bool(script.has_method("camera_position")).override_failure_message(
		"the backdrop camera has no breathing path").is_true()
	if not script.has_method("camera_position"):
		return
	var rest: Vector3 = MenuDiorama.CAMERA_REST
	var look: Vector3 = MenuDiorama.CAMERA_LOOK
	var ahead := look - rest
	var right := ahead.normalized().cross(Vector3.UP).normalized()
	assert_vector(script.call("camera_position", 0.0, false)).is_equal_approx(rest, Vector3.ONE * 0.000001)
	var quarter: Vector3 = script.call("camera_position", 10.0, false)
	assert_float((quarter - rest).dot(right)).is_equal_approx(0.012, 0.000001)
	var deepest: Vector3 = script.call("camera_position", 60.0, false)
	assert_float(deepest.distance_to(rest)).is_equal_approx(0.02 * ahead.length(), 0.00001)
	assert_vector(script.call("camera_position", 33.0, true)).is_equal(rest)



## The backdrop camera as it stands `t` seconds into the menu.
func _lens_at(t: float, still: bool) -> Camera3D:
	var lens := Camera3D.new()
	add_child(auto_free(lens))
	load("res://scripts/menu_diorama.gd").call("place_camera", lens, t, still)
	return lens


## A constant of a script by name: these tests also load on a build that does not have it yet.
func _constant(path: String, constant: String) -> Variant:
	return (load(path) as GDScript).get_script_constant_map()[constant]


## Where a spot on the board lands in a 16:9 window, in shares of the window (0..1 from the top-left corner);
## off the window for a spot behind the lens. The lens keeps its height and its sideways shift moves the view.
func _on_screen(lens: Camera3D, spot: Vector3) -> Vector2:
	var seen := lens.global_transform.affine_inverse() * spot - Vector3(lens.h_offset, 0, 0)
	if seen.z >= 0.0:
		return Vector2(-1, -1)
	var reach := -seen.z * tan(deg_to_rad(lens.fov * 0.5))
	return Vector2(0.5 + 0.5 * seen.x / (reach * 16.0 / 9.0), 0.5 - 0.5 * seen.y / reach)


## The whole board lies in the frame at rest, clear of the menu column (the column and its scrim end at 0.30 of
## the width). RED on main: the camera stands between the miniatures and the board's corners are out of frame.
func test_whole_board_is_in_frame_beside_the_menu_column_at_rest() -> void:
	var script: GDScript = load("res://scripts/menu_diorama.gd")
	assert_bool(script.has_method("place_camera")).override_failure_message(
		"the backdrop camera does not frame the whole board").is_true()
	if not script.has_method("place_camera"):
		return
	var lens := _lens_at(0.0, false)
	var half: float = _constant("res://scripts/menu_battlefield.gd", "BOARD_M") * 0.5
	for corner: Vector3 in [Vector3(-half, 0, -half), Vector3(half, 0, -half), Vector3(half, 0, half), Vector3(-half, 0, half)]:
		var at := _on_screen(lens, corner)
		assert_float(at.x).override_failure_message("board corner %s at %.2f of the width" % [corner, at.x]).is_between(0.30, 1.0)
		assert_float(at.y).override_failure_message("board corner %s at %.2f of the height" % [corner, at.y]).is_between(0.0, 1.0)


## The visit: half a period in, the two hero squads stand at least twice as far apart on the screen as at rest
## and still beside the menu column; with Reduce Motion the lens stays on the whole board.
func test_visit_closes_in_on_the_hero_squads_and_rests_with_reduce_motion() -> void:
	var script: GDScript = load("res://scripts/menu_diorama.gd")
	assert_bool(script.has_method("place_camera")).override_failure_message(
		"the backdrop camera never closes in on the miniatures").is_true()
	if not script.has_method("place_camera"):
		return
	var squads: Array = _constant("res://scripts/menu_battlefield.gd", "HERO_UNITS")
	var period: float = _constant("res://scripts/menu_diorama.gd", "VISIT_PERIOD_S")
	var first: Vector3 = squads[0]["center"]
	var second: Vector3 = squads[1]["center"]
	var rest := _lens_at(0.0, false)
	var apart_at_rest := _on_screen(rest, first).distance_to(_on_screen(rest, second))
	var closest := _lens_at(period * 0.5, false)
	assert_float(_on_screen(closest, first).distance_to(_on_screen(closest, second))).is_greater(2.0 * apart_at_rest)
	for center: Vector3 in [first, second]:
		var at := _on_screen(closest, center)
		assert_float(at.x).override_failure_message("hero squad at %.2f of the width" % at.x).is_between(0.35, 0.95)
		assert_float(at.y).override_failure_message("hero squad at %.2f of the height" % at.y).is_between(0.15, 0.85)
	var still := _lens_at(period * 0.5, true)
	assert_float(still.fov).is_equal(rest.fov)
	assert_vector(_on_screen(still, first)).is_equal_approx(_on_screen(rest, first), Vector2.ONE * 0.0001)


## Low keeps the cheaper scene: the two hero squads and the terrain round them only. Medium and up deploy both
## lines along the table edges and dress the whole board.
func test_low_tier_keeps_the_hero_spot_only() -> void:
	var script: GDScript = load("res://scripts/menu_battlefield.gd")
	assert_bool(script.has_method("units_for_tier")).override_failure_message(
		"the backdrop places the same miniatures and terrain at every tier").is_true()
	if not script.has_method("units_for_tier"):
		return
	var low: int = GraphicsSettings.QualityPreset.LOW
	var medium: int = GraphicsSettings.QualityPreset.MEDIUM
	assert_int(script.call("units_for_tier", low).size()).is_equal(2)
	assert_int(script.call("units_for_tier", medium).size()).is_greater(2)
	assert_int(script.call("terrain_for_tier", medium).size()).is_greater(script.call("terrain_for_tier", low).size())


func test_dice_on_the_table_show_different_faces_up() -> void:
	var path := "res://scripts/menu_battlefield.gd"
	var script: GDScript = load(path)
	assert_bool(script.has_method("die_basis")).override_failure_message(
		"the dice on the table all lie with the one up: they read as plain cubes").is_true()
	if not script.has_method("die_basis"):
		return
	var faces := {}
	for entry: Array in _constant(path, "DICE"):
		var turn: Basis = script.call("die_basis", entry[1], entry[0].z)
		var up_face := 0
		for value: int in DiceD6.FACE_NORMALS:
			if (turn * DiceD6.FACE_NORMALS[value]).dot(Vector3.UP) > 0.99:
				up_face = value
		assert_int(up_face).is_equal(entry[1])
		assert_int(up_face).override_failure_message("a single pip up reads as a blank face").is_greater(1)
		faces[up_face] = true
	assert_int(faces.size()).is_equal(_constant(path, "DICE").size())


func test_backdrop_viewport_takes_the_battle_views_msaa() -> void:
	var script: GDScript = load("res://scripts/menu_battlefield.gd")
	assert_bool(script.has_method("antialias")).override_failure_message(
		"the backdrop renders without antialiasing at every tier").is_true()
	if not script.has_method("antialias"):
		return
	for tier: int in [GraphicsSettings.QualityPreset.LOW, GraphicsSettings.QualityPreset.ULTRA]:
		var viewport: SubViewport = auto_free(SubViewport.new())
		script.call("antialias", viewport, tier)
		assert_int(viewport.msaa_3d).is_equal(Viewport.MSAA_2X)
