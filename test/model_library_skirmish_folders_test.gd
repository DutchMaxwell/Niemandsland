extends GdUnitTestSuite


func _lib() -> ModelLibrary:
	var lib := ModelLibrary.new()
	add_child(lib)
	return auto_free(lib)


func _apply(lib: ModelLibrary, models: Dictionary) -> void:
	lib.apply_manifest_text(JSON.stringify({"version": 1, "models": models}))


func test_control_parent_model_stays_in_its_own_folder() -> void:
	var lib := _lib()
	_apply(lib, {
		"havoc_warriors/warriors": {"url": "w.glb", "sha256": "w1", "size": 1},
	})
	assert_bool(lib.has_model("havoc_warriors", "Warriors")).is_true()
	assert_bool(lib.has_model("alien_hives", "Warriors")).is_false()


func test_skirmish_book_without_own_art_uses_its_parent_folder() -> void:
	var lib := _lib()
	_apply(lib, {
		"havoc_warriors/warriors": {"url": "w.glb", "sha256": "w1", "size": 1, "fit_scale": 1.4},
		"havoc_warriors/havoc master": {"url": "m.glb", "sha256": "m1", "size": 1},
		"havoc_warriors/havoc master#great": {"url": "mg.glb", "sha256": "mg1", "size": 1},
		"havoc_warriors/birdman": {"url": "hb.glb", "sha256": "hb1", "size": 1, "fit_scale": 9.0},
		"change_disciples/change birdman": {
			"url": "cb.glb", "sha256": "cb1", "size": 1, "fit_scale": 1.1
		},
	})
	assert_bool(lib.has_model("change_disciples", "Change Havoc Master")).is_true()
	assert_bool(lib.has_model("change_disciples", "Change Havoc Master#great")).is_true()
	assert_bool(lib.has_model("change_disciples", "Change Warrior")).is_true()
	assert_float(lib.fit_scale("change_disciples", "Change Warrior")).is_equal(1.4)
	assert_bool(lib.has_model("change_disciples", "Change Birdman")).is_true()
	assert_float(lib.fit_scale("change_disciples", "Change Birdman")).is_equal(1.1)
	assert_bool(lib.has_model("alien_hives", "Change Havoc Master")).is_false()


func test_skirmish_detachment_uses_the_parent_folder_and_keeps_its_own_key() -> void:
	var lib := _lib()
	_apply(lib, {
		"battle_brothers/battle brothers": {"url": "b.glb", "sha256": "b1", "size": 1},
		"battle_brothers/destroyers": {"url": "d.glb", "sha256": "d1", "size": 1},
	})
	assert_bool(lib.has_model("blood_brothers", "Blood Battle Brother")).is_true()
	assert_bool(lib.has_model("blood_brothers", "Blood Destroyer")).is_true()
	assert_str(ModelLibrary.make_key("blood_brothers", "Blood Battle Brother")).is_equal(
		"blood_brothers/blood battle brother"
	)


func test_skirmish_book_without_a_parent_relation_uses_the_explicit_table() -> void:
	var lib := _lib()
	_apply(lib, {
		"gangs_of_new_eden/nomad leader": {"url": "n.glb", "sha256": "n1", "size": 1},
	})
	assert_bool(lib.has_model("badland_nomads", "Nomad Leader")).is_true()
