extends GdUnitTestSuite
## #1891 visual re-centring: the table row of the FULL manifest key a model resolves to (folder and weapon form) moves only
## the visible figure (the wrapper's GLB child), scaled to the fitted height and turned with the figure's yaw; the wrapper -
## the model's position for every rule (sight rows, base, contact) - stays. A key without a row does not move.

const H := 0.0325   # the judged height of the 32 mm-base rows (m)
const H25 := 0.0285   # the judged height of the 25 mm-base rows (m)
const E := Vector3.ONE * 1e-6


func _library() -> ModelLibrary:
	var lib := ModelLibrary.new()
	auto_free(lib)
	var models := {}
	for k in ["saurians/saurian warriors", "saurians/saurian warriors#banner", "saurians/saurian guardians#heavyhalberd+horn",
			"saurians/geckos", "saurians/geckos#javelin", "saurian_starhost/tehaxi", "saurians/chameleons"]:
		models[k] = {"url": "x.glb", "sha256": "0", "size": 1}
	lib.apply_manifest_text(JSON.stringify({"version": 1, "base_url": "{cdn}", "models": models}))
	return lib


func test_each_full_key_takes_its_own_row_scaled_with_the_figure() -> void:
	var lib := _library()
	assert_vector(lib.visual_centre_offset_m("saurians", "Saurian Warriors", H)).is_equal_approx(Vector3(0.00006, 0, -0.00535), E)
	assert_vector(lib.visual_centre_offset_m("saurians", "Saurian Warriors#banner", H)).is_equal_approx(Vector3(-0.00492, 0, -0.00555), E)
	assert_vector(lib.visual_centre_offset_m("saurians", "Saurian Guardians#heavyhalberd+horn", H)).is_equal_approx(Vector3(-0.00179, 0, -0.00728), E)
	assert_vector(lib.visual_centre_offset_m("saurian_starhost", "Tehaxi", 2.0 * H)).is_equal_approx(Vector3(0.00808, 0, 0.00012), E)
	assert_vector(lib.visual_centre_offset_m("saurians", "Geckos", H25)).is_equal_approx(Vector3(-0.00036, 0, -0.00227), E)   # its own judged height
	assert_vector(lib.visual_centre_offset_m("saurians", "Geckos", 2.0 * H25)).is_equal_approx(Vector3(-0.00072, 0, -0.00454), E)
	assert_vector(lib.visual_centre_offset_m("saurians", "Geckos#javelin", H)).is_equal(Vector3.ZERO)   # a form without a row
	assert_vector(lib.visual_centre_offset_m("saurians", "Chameleons", H)).is_equal(Vector3.ZERO)       # reviewed zero
	assert_vector(lib.visual_centre_offset_m("battle_brothers", "Battle Brothers", H)).is_equal(Vector3.ZERO)
	assert_vector(lib.visual_centre_offset_m("saurians", "Saurian Warriors", 0.0)).is_equal(Vector3.ZERO)


func test_only_the_figure_moves_turned_with_it_and_the_rules_rows_stay() -> void:
	var lib := _library()
	var wrapper := auto_free(Node3D.new()) as Node3D
	add_child(wrapper)
	wrapper.global_position = Vector3(0.3, 0.0, -0.2)
	wrapper.rotation.y = 0.7   # the model's facing
	var glb := Node3D.new()
	wrapper.add_child(glb)
	glb.position = Vector3(0.001, 0.004, 0.0053)   # after the fit and the footprint centring
	glb.rotation.y = PI * 0.5   # a figure turned by the oval-base alignment
	var m := ModelInstance.new()
	m.is_alive = true
	m.node = wrapper
	var row_before := SoloController.sight_row(m)
	var at_before := wrapper.global_position
	OPRArmyManager.apply_visual_centre(glb, lib, "saurians", "Saurian Warriors", H)
	assert_vector(glb.position).is_equal_approx(Vector3(0.001, 0.004, 0.0053) + Basis(Vector3.UP, PI * 0.5) * Vector3(0.00006, 0, -0.00535), E)
	assert_vector(wrapper.global_position).is_equal(at_before)
	assert_array(Array(SoloController.sight_row(m))).is_equal(Array(row_before))
	var other := Node3D.new()
	wrapper.add_child(other)
	OPRArmyManager.apply_visual_centre(other, lib, "saurians", "Chameleons", H)
	OPRArmyManager.apply_visual_centre(other, null, "saurians", "Saurian Warriors", H)   # no library: nothing moves
	assert_vector(other.position).is_equal(Vector3.ZERO)
