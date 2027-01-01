extends GdUnitTestSuite

const Idle := preload("res://scripts/visual/bone_texture_idle.gd")


func _entry() -> Dictionary:
	return {"version": 1, "godot_version": "4.6", "frames": 216, "fps": 24.0,
		"bones": 57, "mesh": {"sha256": "a".repeat(64), "url": "mesh.res"},
		"poses": {"sha256": "b".repeat(64), "url": "poses.res"},
		"bounds": [-1.0, 0.0, -1.0, 2.0, 2.0, 2.0]}


func test_absent_or_invalid_payload_stays_static() -> void:
	assert_bool(Idle.valid_entry({})).is_false()
	var entry := _entry()
	assert_bool(Idle.valid_entry(entry)).is_true()
	entry.erase("poses")
	assert_bool(Idle.valid_entry(entry)).is_false()

	entry = _entry()
	entry.frames = 0
	assert_bool(Idle.valid_entry(entry)).is_false()
	entry = _entry()
	entry.version = 99
	assert_bool(Idle.valid_entry(entry)).is_false()
	entry = _entry()
	entry.fps = {"unexpected": true}
	assert_bool(Idle.valid_entry(entry)).is_false()
	entry = _entry()
	entry.materials = [{"surface": 0, "albedo": {"sha256": "missing"}}]
	assert_bool(Idle.valid_entry(entry)).is_false()


func test_json_manifest_round_trip_accepts_ctex_surface_indices() -> void:
	var entry := _entry()
	entry.materials = [{"surface": 0, "albedo": {"sha256": "c".repeat(64), "url": "texture.ctex"}}]
	var decoded: Dictionary = JSON.parse_string(JSON.stringify(entry))
	assert_bool(Idle.valid_entry(decoded)).is_true()

func test_settings_and_reduced_motion_gate_real_idle() -> void:
	for preset in [0, 1]:
		assert_bool(Idle.motion_allowed(preset, true, false)).is_false()
	for preset in [2, 3, 4]:
		assert_bool(Idle.motion_allowed(preset, true, false)).is_true()
		assert_bool(Idle.motion_allowed(preset, false, false)).is_false()
		assert_bool(Idle.motion_allowed(preset, true, true)).is_false()


func test_instances_have_reproducible_distinct_phases_without_gameplay_rng() -> void:
	var phases := {}
	seed(412)
	var expected := randi()
	seed(412)
	for i in 30:
		var identity := "warriors/%d" % i
		var phase := Idle.phase_for(identity)
		assert_float(phase).is_equal(Idle.phase_for(identity))
		assert_bool(phase >= 0.0 and phase < 1.0).is_true()
		phases[phase] = true
	assert_int(phases.size()).is_equal(30)
	assert_int(randi()).is_equal(expected)


func test_missing_payload_never_changes_a_static_model() -> void:
	var root: Node3D = auto_free(Node3D.new())
	var figure := MeshInstance3D.new()
	figure.mesh = BoxMesh.new()
	var original := StandardMaterial3D.new()
	figure.material_override = original
	root.add_child(figure)
	var bounds := figure.mesh.get_aabb()
	assert_bool(Idle.attach(root, {}, {}, "model/1")).is_false()
	assert_int(root.get_child_count()).is_equal(1)
	assert_bool(figure.visible).is_true()
	assert_bool(figure.material_override == original).is_true()
	assert_bool(figure.mesh.get_aabb() == bounds).is_true()


func test_manifest_requires_both_cached_blobs_and_preserves_legacy_entry() -> void:
	var lib: ModelLibrary = auto_free(ModelLibrary.new())
	lib._idle_assets = auto_free(AssetDownloadManager.new())
	lib._idle_assets.file_extension = "res"
	lib._idle_assets.cache_dir = "user://idle_test_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(lib._idle_assets.cache_dir)
	var model := {"sha256": "original", "url": "static.glb", "idle": _entry()}
	lib.apply_manifest_text(JSON.stringify({"models": {"f/u": model, "f/old": {"sha256": "static"}}}))
	assert_bool(lib.get_idle_entry("f", "old").is_empty()).is_true()
	assert_bool(lib.idle_cached_paths("f", "u").is_empty()).is_true()
	var mesh_path := lib._idle_assets.cache_path(model.idle.mesh.sha256)
	var poses_path := lib._idle_assets.cache_path(model.idle.poses.sha256)
	FileAccess.open(mesh_path, FileAccess.WRITE).store_string("fixture")
	assert_bool(lib.idle_cached_paths("f", "u").is_empty()).is_true()
	FileAccess.open(poses_path, FileAccess.WRITE).store_string("fixture")
	assert_int(lib.idle_cached_paths("f", "u").size()).is_equal(3)
	assert_str(lib._entry("f", "u").sha256).is_equal("original")
	DirAccess.remove_absolute(mesh_path)
	DirAccess.remove_absolute(poses_path)
	DirAccess.remove_absolute(lib._idle_assets.cache_dir)


func test_wrong_texture_dimensions_or_missing_joint_attributes_are_rejected() -> void:
	var array := ArrayMesh.new()
	var box := BoxMesh.new()
	array.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var poses := ImageTexture.create_from_image(Image.create(171, 216, false, Image.FORMAT_RGBAF))
	assert_bool(Idle.valid_resources(array, poses, _entry())).is_false()
	assert_bool(Idle.valid_resources(null, poses, _entry())).is_false()


func test_graphics_preference_survives_save_load_and_same_preset_application() -> void:
	var previous := GraphicsSettings.idle_motion
	var preset := GraphicsSettings.current_preset
	GraphicsSettings.idle_motion = false
	GraphicsSettings.save_settings()
	GraphicsSettings.idle_motion = true
	GraphicsSettings.load_settings()
	assert_bool(GraphicsSettings.idle_motion).is_false()
	GraphicsSettings.apply_preset(preset)
	assert_bool(GraphicsSettings.idle_motion).is_false()
	GraphicsSettings.idle_motion = previous
	GraphicsSettings.save_settings()


func test_zoom_death_and_reduce_motion_restore_original_visibility_and_transforms() -> void:
	var old_preset := GraphicsSettings.current_preset
	var old_idle := GraphicsSettings.idle_motion
	var old_reduce := GraphicsSettings.reduce_motion
	GraphicsSettings.apply_preset(2)
	GraphicsSettings.idle_motion = true
	GraphicsSettings.reduce_motion = false
	var model: Node3D = auto_free(Node3D.new())
	add_child(model)
	var original := MeshInstance3D.new()
	original.mesh = BoxMesh.new()
	model.add_child(original)
	var transform := original.transform
	var camera := Camera3D.new()
	model.add_child(camera)
	camera.position.z = 0.2
	camera.make_current()
	var idle := Idle.new()
	idle.name = "BoneTextureIdle"
	idle._static_meshes.append(original)
	idle._original_visibility.append(true)
	idle._visual = MeshInstance3D.new()
	idle._visual.mesh = BoxMesh.new()
	var material := ShaderMaterial.new()
	material.shader = Idle.SHADER
	idle._visual.set_surface_override_material(0, material)
	idle.add_child(idle._visual)
	model.add_child(idle)
	idle.refresh()
	assert_bool(idle._visual.visible).is_true()
	assert_bool(original.visible).is_false()
	camera.position.z = 2.0
	idle.refresh()
	assert_bool(idle._visual.visible).is_false()
	assert_bool(original.visible).is_true()
	camera.position.z = 0.2
	Idle.set_dead(model, true)
	assert_bool(original.visible).is_true()
	Idle.set_dead(model, false)
	assert_bool(original.visible).is_false()
	GraphicsSettings.reduce_motion = true
	assert_bool(original.visible).is_true()
	assert_bool(original.transform == transform).is_true()
	GraphicsSettings.apply_preset(old_preset)
	GraphicsSettings.idle_motion = old_idle
	GraphicsSettings.reduce_motion = old_reduce


## Headless attach skips rendering resources. Use the same node hierarchy and visibility
## switch as an imported figure, with a box in place of each mesh.
func _standing_figure(table: ObjectManager, index: int) -> BoneTextureIdle:
	var piece := StaticBody3D.new()
	piece.position.x = index * 0.01
	table.add_child(piece)
	piece.add_to_group("miniature")
	var model := Node3D.new()
	piece.add_child(model)
	var original := MeshInstance3D.new()
	original.mesh = BoxMesh.new()
	model.add_child(original)
	var idle := Idle.new()
	idle.name = "BoneTextureIdle"
	idle._static_meshes.append(original)
	idle._original_visibility.append(true)
	idle._visual = MeshInstance3D.new()
	idle._visual.mesh = BoxMesh.new()
	var material := ShaderMaterial.new()
	material.shader = Idle.SHADER
	idle._visual.set_surface_override_material(0, material)
	idle.add_child(idle._visual)
	model.add_child(idle)
	return idle


func _check_standing(figures: Array[BoneTextureIdle], first: int, count: int) -> void:
	await get_tree().create_timer(0.65).timeout
	var moving := []
	for i in figures.size():
		var idle := figures[i]
		if idle._visual.is_visible_in_tree():
			moving.append(i)
		assert_bool(idle._static_meshes[0].visible).is_not_equal(idle._visual.visible)
	assert_array(moving).is_equal(range(first, first + count))


func test_only_nearest_standing_figures_move() -> void:
	var preset := GraphicsSettings.current_preset
	var enabled := GraphicsSettings.idle_motion
	var reduced := GraphicsSettings.reduce_motion
	GraphicsSettings.current_preset = GraphicsSettings.QualityPreset.MEDIUM
	GraphicsSettings.idle_motion = true
	GraphicsSettings.reduce_motion = false
	var table: ObjectManager = auto_free(ObjectManager.new())
	add_child(table)
	var camera := Camera3D.new()
	camera.position.z = 0.2
	table.add_child(camera)
	camera.make_current()
	var figures: Array[BoneTextureIdle] = []
	for i in 65:
		figures.append(_standing_figure(table, i))
	await _check_standing(figures, 0, 13)
	# Only rank 65 crosses the range limit. The same 13 figures must keep moving.
	for sample in 20:
		camera.position.z = 0.560 if sample % 2 == 0 else 0.558
		figures[0]._choose()
		var moving := []
		for i in figures.size():
			if figures[i]._selected:
				moving.append(i)
		assert_array(moving).is_equal(range(13))
	camera.position.z = 0.2
	# Holding one still and sliding another leaves 63 candidates, so only 12 qualify.
	var held := figures[0].get_parent().get_parent() as Node3D
	var gliding := figures[1].get_parent().get_parent() as Node3D
	table._drag_start_positions[held] = held.global_position
	table._is_dragging = true
	table._glide_home(gliding, Vector3(0.015, 0, 0), Vector3.ZERO, 2.0)
	await _check_standing(figures, 2, 12)
	table._is_dragging = false
	table._drag_start_positions.clear()
	table.end_glides()
	# Both return to the front. Rank 14 can keep moving after the return.
	await _check_standing(figures, 0, 14)
	camera.position.z = 2.0
	await _check_standing(figures, 0, 0)
	camera.position.z = 0.2
	for size in [60, 15, 10, 0]:
		while figures.size() > size:
			figures.pop_back().get_parent().get_parent().queue_free()
		await _check_standing(figures, 0, mini(size, 12))
		if size == 60:
			camera.position.x = 0.6
			await _check_standing(figures, 48, 12)
			camera.position.x = 0.0
		if size == 15:
			_check_border(figures, camera)
		if size == 10:
			# Remove the coordinator, then make the successor sample a zoom.
			figures.pop_front().get_parent().get_parent().free()
			camera.position.z = 2.0
			await _check_standing(figures, 0, 0)
			camera.position.z = 0.2
			await _check_standing(figures, 0, 9)
	GraphicsSettings.current_preset = preset
	GraphicsSettings.idle_motion = enabled
	GraphicsSettings.reduce_motion = reduced


func _check_border(figures: Array[BoneTextureIdle], camera: Camera3D) -> void:
	var first := figures[0]
	var challenger := figures[12]
	var last := figures[14]
	# At the midpoint the challenger starts once and both remain selected.
	for x in [0.061, 0.059, 0.061, 0.066]:
		camera.position.x = x
		first._choose()
		assert_bool(first._selected).is_true()
		assert_bool(challenger._selected).is_true()
		assert_bool(last._visual.visible).is_false()
	# The first figure stays through rank 14, then stops at rank 15.
	camera.position.x = 0.071
	first._choose()
	assert_bool(first._selected).is_false()
	assert_bool(last._selected).is_false()
	camera.position.x = 0.081
	first._choose()
	assert_bool(last._selected).is_true()
	last._process(0.125)
	assert_float(last._weight).is_equal_approx(0.5, 0.001)
	camera.position.x = 0.0
	first._choose()
	last._process(0.0625)
	assert_float(last._weight).is_equal_approx(0.25, 0.001)
	assert_bool(last._visual.visible).is_true()
	last._process(0.0625)
	assert_bool(last._visual.visible).is_false()
	assert_bool(last._static_meshes[0].visible).is_true()

	# A turn outside the drag system still leaves the standing pool for this sample.
	var body := first.get_parent().get_parent() as Node3D
	body.rotate_y(0.1)
	first._choose()
	assert_bool(first._selected).is_false()
	assert_bool(challenger._selected).is_true()
	GraphicsSettings.reduce_motion = true
	for figure in figures:
		assert_bool(figure._visual.visible).is_false()
	GraphicsSettings.reduce_motion = false


# One joint in the rest pose. Both materials see exactly the same surface and light.
func _idle_panel(source: StandardMaterial3D) -> ArrayMesh:
	var quad := QuadMesh.new()
	quad.size = Vector2(0.9, 0.9)
	var arrays := quad.get_mesh_arrays()
	var joints := PackedByteArray()
	joints.resize(4 * arrays[Mesh.ARRAY_VERTEX].size())
	var weights := joints.duplicate()
	for i in range(0, weights.size(), 4):
		weights[i] = 255
	arrays[Mesh.ARRAY_CUSTOM0] = joints
	arrays[Mesh.ARRAY_CUSTOM1] = weights
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, source)
	return mesh


func test_idle_keeps_the_static_gloss_map_and_the_matt_fallback() -> void:
	const MAP := "res://test/fixtures/idle_roughness.svg"
	var pose := Image.create(3, 1, false, Image.FORMAT_RGBAF)
	pose.set_pixel(0, 0, Color(1, 0, 0, 0))
	pose.set_pixel(1, 0, Color(0, 1, 0, 0))
	pose.set_pixel(2, 0, Color(0, 0, 1, 0))
	var poses := ImageTexture.create_from_image(pose)
	var source := StandardMaterial3D.new()
	source.albedo_color = Color(0.1, 0.1, 0.1)
	var entry := {"frames": 1, "fps": 24.0}
	var glossy := Idle.material_for(source, poses, entry, {"gloss": MAP})
	var matt := Idle.material_for(source, poses, entry)
	assert_object(glossy.get_shader_parameter("gloss_tex")).is_same(CtexLoader.load_ctex(MAP))
	assert_object(matt.get_shader_parameter("gloss_tex")).is_null()
	if DisplayServer.get_name() == "headless":
		return

	var view := SubViewport.new()
	view.size = Vector2i(256, 64)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(auto_free(view))
	var camera := Camera3D.new()
	camera.set_orthogonal(1.0, 0.1, 120.0)
	camera.position.z = 100.0  # Near-normal incidence on all four panels.
	view.add_child(camera)
	view.add_child(DirectionalLight3D.new())
	var mesh := _idle_panel(source)
	for i in 4:
		var root := Node3D.new()
		root.position.x = i - 1.5
		view.add_child(root)
		var panel := MeshInstance3D.new()
		panel.mesh = mesh
		root.add_child(panel)
		if i % 2 == 0:
			CtexLoader.apply_to_mesh(root, "", "", "", false, MAP if i == 0 else "")
			CtexLoader.brighten_once(panel.get_active_material(0))
		else:
			panel.set_surface_override_material(0, glossy if i == 1 else matt)
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	# Two static and idle pairs. The left half of the first pair must catch the light.
	assert_float(image.get_pixel(16, 32).r).is_greater(image.get_pixel(48, 32).r + 0.2)
	for x in [16, 48, 144, 176]:
		assert_float(image.get_pixel(x + 64, 32).r).is_equal_approx(image.get_pixel(x, 32).r, 0.03)
