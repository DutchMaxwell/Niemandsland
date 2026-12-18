extends GdUnitTestSuite
## A weapon printed inside an upgrade ITEM (the Army Forge export carries it only in the item's
## "content": a hero's mount, a drone, a song) is carried by the model that takes the item, with
## its own rules. Before, no model carried it: an item bought for part of a squad left its weapon
## silent ("no living bearers"), and a one-model hero or a whole-unit item fired it only through the
## unit-wide fallback. Fixture names and values are invented; the shape is the Army Forge export's.


func _unit(unit_data: Dictionary, bundles := false) -> GameUnit:
	var client: OPRApiClient = auto_free(OPRApiClient.new())
	var ou: OPRApiClient.OPRUnit = client._parse_tts_unit(unit_data, "gf", bundles)
	var nodes: Array[Node3D] = []
	for _m in ou.size:
		nodes.append(auto_free(Node3D.new()))
	return EquipmentDistributor.create_from_opr_unit(ou, nodes, 1)


func _carried(gu: GameUnit, model_index: int, weapon_name: String) -> Array:
	return gu.models[model_index].get_weapons().filter(func(w) -> bool: return str(w.get("name", "")) == weapon_name)


func _item(item_name: String, count: int, weapon_name: String, range_in: int, attacks: int) -> Dictionary:
	return {"type": "ArmyBookItem", "name": item_name, "count": count, "content": [
		{"type": "ArmyBookWeapon", "name": weapon_name, "range": range_in, "attacks": attacks, "count": count,
			"specialRules": [{"name": "Limited"}, {"name": "AP", "rating": 2}]},
		{"type": "ArmyBookRule", "name": "Testward"},
	]}


func test_a_single_model_hero_carries_the_weapon_its_item_prints() -> void:
	# Shaped like a one-model hero with a song item: 15", A3, Limited.
	var gu := _unit({"name": "Test Siren", "size": 1, "quality": 4, "defense": 4, "loadout": [
		{"type": "ArmyBookWeapon", "name": "Test Strike", "range": 0, "attacks": 1, "count": 1},
		_item("Test Song", 1, "Test Storm", 15, 3),
	]})
	var storm := _carried(gu, 0, "Test Storm")
	assert_int(storm.size()).is_equal(1)
	assert_int(int(storm[0]["range"])).is_equal(15)
	assert_int(int(storm[0]["attacks"])).is_equal(3)
	assert_array(storm[0]["specialRules"]).contains(["Limited", "AP(2)"])
	assert_int(_carried(gu, 0, "Test Strike").size()).is_equal(1)


func test_one_model_of_a_squad_carries_the_weapon_of_its_item() -> void:
	# Shaped like a drone bought for one model of five: 18", A1, AP(2), Limited.
	var gu := _unit({"name": "Test Scouts", "size": 5, "quality": 4, "defense": 4, "loadout": [
		{"type": "ArmyBookWeapon", "name": "Test Rifle", "range": 24, "attacks": 1, "count": 5},
		_item("Test Drone", 1, "Test Drone Gun", 18, 1),
	]})
	var carriers: Array = []
	for i in gu.models.size():
		assert_int(_carried(gu, i, "Test Rifle").size()).is_equal(1)
		var guns := _carried(gu, i, "Test Drone Gun")
		if not guns.is_empty():
			assert_int(guns.size()).is_equal(1)
			assert_array(gu.models[i].get_equipment()).contains(["Test Drone"])
			carriers.append(i)
	assert_array(carriers).has_size(1)


func test_every_model_carries_the_weapon_of_an_item_the_whole_unit_takes() -> void:
	# Shaped like mounts bought for all five models: each mount prints one melee weapon.
	var gu := _unit({"name": "Test Riders", "size": 5, "quality": 4, "defense": 4, "loadout": [
		{"type": "ArmyBookWeapon", "name": "Test Blade", "range": 0, "attacks": 1, "count": 5},
		_item("Test Mounts", 5, "Test Fangs", 0, 1),
	]})
	for i in gu.models.size():
		assert_int(_carried(gu, i, "Test Fangs").size()).is_equal(1)


func test_a_bundle_import_carries_the_item_weapon_once() -> void:
	# The bundle path already hands the item's weapons to its carrier; nothing may double it.
	var gu := _unit({"name": "Test Warriors", "size": 5, "quality": 4, "defense": 4, "loadout": [
		{"type": "ArmyBookWeapon", "name": "Test Blade", "range": 0, "attacks": 1, "count": 5},
		_item("Test Team", 1, "Test Drill", 12, 2),
	]}, true)
	var total := 0
	for i in gu.models.size():
		total += _carried(gu, i, "Test Drill").size()
	assert_int(total).is_equal(1)


func test_two_separate_items_of_one_name_arm_two_carriers_once_each() -> void:
	# The Army Forge export lists each bought item as its own entry: two drones bought for two of five models are two count-1 entries.
	var gu := _unit({"name": "Test Scouts", "size": 5, "quality": 4, "defense": 4, "loadout": [
		{"type": "ArmyBookWeapon", "name": "Test Rifle", "range": 24, "attacks": 1, "count": 5},
		_item("Test Drone", 1, "Test Drone Gun", 18, 1),
		_item("Test Drone", 1, "Test Drone Gun", 18, 1),
	]})
	var per_model: Array = []
	for i in gu.models.size():
		per_model.append(_carried(gu, i, "Test Drone Gun").size())
	assert_int(per_model.reduce(func(a: int, b: int) -> int: return a + b, 0)).override_failure_message("copies per model %s" % [per_model]).is_equal(2)
	assert_int(per_model.max()).override_failure_message("copies per model %s" % [per_model]).is_equal(1)


func test_two_items_of_one_name_with_different_weapons_each_arm_their_own_carrier() -> void:
	# One drone with a laser, one with a heavier gun (two options of one upgrade): each carrier takes only its own item's weapon.
	var gu := _unit({"name": "Test Scouts", "size": 5, "quality": 4, "defense": 4, "loadout": [
		{"type": "ArmyBookWeapon", "name": "Test Rifle", "range": 24, "attacks": 1, "count": 5},
		_item("Test Drone", 1, "Test Drone Laser", 18, 1),
		_item("Test Drone", 1, "Test Drone Cannon", 24, 1),
	]})
	var lasers := 0
	var cannons := 0
	for i in gu.models.size():
		var l := _carried(gu, i, "Test Drone Laser").size()
		var c := _carried(gu, i, "Test Drone Cannon").size()
		assert_bool(l + c <= 1).override_failure_message("model %d carries %d lasers and %d cannons" % [i, l, c]).is_true()
		lasers += l
		cannons += c
	assert_int(lasers).is_equal(1)
	assert_int(cannons).is_equal(1)


func test_an_item_the_whole_unit_takes_listed_twice_arms_each_model_once() -> void:
	var gu := _unit({"name": "Test Riders", "size": 5, "quality": 4, "defense": 4, "loadout": [
		{"type": "ArmyBookWeapon", "name": "Test Blade", "range": 0, "attacks": 1, "count": 5},
		_item("Test Mounts", 5, "Test Fangs", 0, 1),
		_item("Test Mounts", 5, "Test Fangs", 0, 1),
	]})
	for i in gu.models.size():
		assert_int(_carried(gu, i, "Test Fangs").size()).is_equal(1)
