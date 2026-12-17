extends GdUnitTestSuite
## Per-model base sizing (0.3.4.7): a weapon-team / upgrade that raises a model's Tough above the
## squad baseline gets a bigger base; plain models keep the unit base. Covers the per-model Tough
## walk (must mirror EquipmentDistributor.distribute) and the only-enlarge base derivation that
## the spawn, remote-receiver, coherency and boundary paths all share.


func test_per_model_toughs_baseline_only() -> void:
	# No items, no Tough rule: every model is Tough 1 (BASE_WOUNDS).
	assert_array(EquipmentDistributor.per_model_toughs(5, [], [])).is_equal([1, 1, 1, 1, 1])
	# Squad-wide Tough(3) rides every model.
	assert_array(EquipmentDistributor.per_model_toughs(3, [], ["Tough(3)"])).is_equal([3, 3, 3])


func test_per_model_toughs_weapon_team_one_carrier() -> void:
	# A weapon-team item with count 1 < size 5 lands on cursor index 0 only (mirrors distribute()).
	var loadout := [{"name": "Heavy Gun", "attacks": 0, "count": 1, "specialRules": ["Tough(3)"]}]
	assert_array(EquipmentDistributor.per_model_toughs(5, loadout, [])).is_equal([3, 1, 1, 1, 1])


func test_per_model_toughs_universal_item_all_models() -> void:
	# count >= size => universal => every model gets the elevated Tough.
	var loadout := [{"name": "Heavy Armour", "attacks": 0, "count": 3, "specialRules": ["Tough(3)"]}]
	assert_array(EquipmentDistributor.per_model_toughs(3, loadout, [])).is_equal([3, 3, 3])


func test_model_base_long_mm_only_enlarges() -> void:
	# Plain infantry (tough 1) keeps the unit base.
	assert_int(OPRArmyManager.model_base_long_mm(25, 1)).is_equal(25)
	# Weapon team (tough 3) -> 40mm band.
	assert_int(OPRArmyManager.model_base_long_mm(25, 3)).is_equal(40)
	# Never shrinks: a 60mm vehicle base carrying a Tough(3) item stays 60.
	assert_int(OPRArmyManager.model_base_long_mm(60, 3)).is_equal(60)


func _fixture(
	round_mm: String, loadout: Array = [], system: String = "gff"
) -> OPRApiClient.OPRUnit:
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	return api._parse_tts_unit({
		"name": "Fixture Crew", "size": 3, "rules": ["Tough(3)"],
		"bases": {"round": round_mm}, "loadout": loadout,
	}, system)


func _rig(round_mm: String, count: int = 1) -> Dictionary:
	return {
		"name": "Fixture Rig", "count": count, "bases": {"round": round_mm},
		"content": [{"type": "ArmyBookRule", "name": "Tough", "rating": 9}],
	}


func test_book_base_beats_stock_tough_in_every_system() -> void:
	var manager: OPRArmyManager = auto_free(OPRArmyManager.new())
	for system in ["gf", "gff", "aof", "aofs", "aofr"]:
		assert_array(manager._model_base_longs(_fixture("25", [], system))).is_equal([25, 25, 25])


func test_blank_base_still_uses_tough() -> void:
	var manager: OPRArmyManager = auto_free(OPRArmyManager.new())
	assert_array(manager._model_base_longs(_fixture("none"))).is_equal([40, 40, 40])
	assert_array(manager._model_base_longs(_fixture("25", [_rig("none")]))).is_equal([80, 25, 25])


func test_item_oval_beats_tough_even_without_a_unit_base() -> void:
	var manager: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit := _fixture("", [_rig("60x35", 3)])
	assert_array(manager._model_base_longs(unit)).is_equal([60, 60, 60])
	assert_bool(unit.base_is_oval).is_true()
	assert_int(unit.base_width_mm).is_equal(35)
	assert_int(unit.base_depth_mm).is_equal(60)


func test_regiments_uses_the_rectangular_item_base() -> void:
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	var manager: OPRArmyManager = auto_free(OPRArmyManager.new())
	var rig := _rig("50")
	rig["bases"]["square"] = "40x25"
	var unit := api._parse_tts_unit({
		"name": "Fixture Rider", "size": 1, "rules": ["Tough(3)"],
		"bases": {"square": "25"}, "loadout": [rig],
	}, "aofr")
	assert_array(manager._model_base_longs(unit)).is_equal([40])
	assert_bool(unit.base_is_square).is_true()
	assert_int(unit.base_width_mm).is_equal(25)
	assert_int(unit.base_depth_mm).is_equal(40)


func test_mixed_spawn_layout_and_measurement_agree() -> void:
	var manager: OPRArmyManager = auto_free(OPRArmyManager.new())
	manager.object_manager = auto_free(ObjectManager.new())
	add_child(manager.object_manager)
	var unit := _fixture("25", [_rig("50")])
	var nodes := manager._spawn_unit(unit, Vector3.ZERO, Color.GRAY)
	assert_int(nodes.size()).is_equal(3)
	for i in range(3):
		var radius_m := 0.025 if i == 0 else 0.0125
		var collider: CollisionShape3D = nodes[i].find_children("*", "CollisionShape3D", true, false)[0]
		assert_float(collider.shape.radius).is_equal_approx(radius_m, 0.000001)
		var model: ModelInstance = manager.unit_to_game_unit[unit].models[i]
		var shape := SeparationChecker.shape_for_model(model)
		assert_float(shape.bounding_radius()).is_equal_approx(radius_m, 0.000001)
	manager.unit_to_game_unit[unit].models.clear()
	var gap_m := OPRArmyManager.BASE_EDGE_GAP_M
	assert_float(nodes[1].position.x - nodes[0].position.x).is_equal_approx(0.0375 + gap_m, 0.000001)
	assert_float(nodes[2].position.x - nodes[1].position.x).is_equal_approx(0.025 + gap_m, 0.000001)
