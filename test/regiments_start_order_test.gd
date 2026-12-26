extends GdUnitTestSuite
## AoF: Regiments start order (RG-17c): after a real list import the block stands with its
## command group first, then the models carrying another weapon than the unit's own, then the
## rest. Who carries what stays; only the places change; every other game system is unchanged.

func _army(system: String, units: Array) -> OPRApiClient.OPRArmy:
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	return api.build_army_offline({"id": "start_order", "name": "Start Order", "gameSystem": system, "units": units})


func _unit_dict(size: int, hand: int, great: int, upgrades: Array = []) -> Dictionary:
	var loadout: Array = []
	if hand > 0:
		loadout.append({"type": "ArmyBookWeapon", "name": "Hand Weapon", "range": 0, "attacks": 1, "count": hand, "specialRules": []})
	if great > 0:
		loadout.append({"type": "ArmyBookWeapon", "name": "Great Weapon", "range": 0, "attacks": 2, "count": great, "specialRules": []})
	return {"name": "Infantry", "size": size, "quality": 4, "defense": 4, "bases": {"round": "25"},
		"loadout": loadout, "selectedUpgrades": upgrades}


func _replace_upgrade(target: String, gain: String, value: int) -> Dictionary:
	return {"upgrade": {"variant": "replace", "model": false,
			"affects": {"type": "exactly", "value": value}, "select": {"type": "", "value": 0},
			"targets": [target], "isCommandGroup": false},
		"option": {"gains": [{"type": "ArmyBookWeapon", "name": gain, "range": 0, "attacks": 2, "count": 1}]}}


func _command_upgrade(role: String, command := true) -> Dictionary:
	return {"upgrade": {"variant": "upgrade", "model": true, "affects": {"type": "up to", "value": 3},
			"select": {"type": "exactly", "value": 1}, "targets": [], "isCommandGroup": command},
		"option": {"gains": [{"type": "ArmyBookRule", "name": role, "count": 1}]}}


func _game_unit(opr_unit: OPRApiClient.OPRUnit, player_id := 1) -> GameUnit:
	var nodes: Array[Node3D] = []
	for _i in range(opr_unit.size):
		var node := Node3D.new()
		add_child(node)
		nodes.append(node)
	var gu := EquipmentDistributor.create_from_opr_unit(opr_unit, nodes, player_id)
	for node in nodes:
		auto_free(node)
	return auto_free(gu) as GameUnit


func _weapon_names(model: ModelInstance) -> Array:
	var names: Array = []
	for w in model.get_weapons():
		names.append(str((w as Dictionary).get("name", "")))
	names.sort()
	return names


func _equipment_names(model: ModelInstance) -> Array:
	var names: Array = model.get_equipment().duplicate()
	names.sort()
	return names


func _imported(system: String, data: Dictionary, player_id := 1) -> GameUnit:
	var army := _army(system, [data])
	assert_object(army).is_not_null()
	assert_int(army.units.size()).is_equal(1)
	return _game_unit(army.units[0], player_id)


func test_aofr_import_puts_the_banner_then_the_other_weapons_then_the_rest() -> void:
	var data := _unit_dict(15, 12, 3, [_replace_upgrade("Hand Weapon", "Great Weapon", 3), _command_upgrade("Banner")])
	var gu := _imported("aofr", data)
	assert_int(gu.models.size()).is_equal(15)
	assert_array(_equipment_names(gu.models[0])).contains_exactly(["Banner"])
	assert_array(_weapon_names(gu.models[0])).is_equal(["Hand Weapon"])
	for i in range(1, 4):
		assert_array(_equipment_names(gu.models[i])).override_failure_message("model %d" % i).is_empty()
		assert_array(_weapon_names(gu.models[i])).override_failure_message("model %d" % i).is_equal(["Great Weapon"])
	for i in range(4, 15):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("model %d" % i).is_equal(["Hand Weapon"])


func test_aofr_three_command_models_stand_before_the_other_weapons() -> void:
	var upgrades := [_replace_upgrade("Hand Weapon", "Great Weapon", 3),
		_command_upgrade("Sergeant"), _command_upgrade("Banner"), _command_upgrade("Musician")]
	var gu := _imported("aofr", _unit_dict(10, 7, 3, upgrades))
	assert_array(_equipment_names(gu.models[0])).is_equal(["Sergeant"])
	assert_array(_equipment_names(gu.models[1])).is_equal(["Banner"])
	assert_array(_equipment_names(gu.models[2])).is_equal(["Musician"])
	for i in range(3):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("command %d keeps its weapon" % i).is_equal(["Hand Weapon"])
	for i in range(3, 6):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("special %d" % i).is_equal(["Great Weapon"])
		assert_array(_equipment_names(gu.models[i])).is_empty()
	for i in range(6, 10):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("rest %d" % i).is_equal(["Hand Weapon"])


func test_other_systems_keep_the_order_they_had() -> void:
	var data := _unit_dict(15, 12, 3, [_replace_upgrade("Hand Weapon", "Great Weapon", 3), _command_upgrade("Banner")])
	for system in ["aof", "gf", "gff", "aofs"]:
		var gu := _imported(system, data)
		assert_array(_weapon_names(gu.models[0])).override_failure_message(system).is_equal(["Hand Weapon"])
		for i in range(1, 12):
			assert_array(_weapon_names(gu.models[i])).override_failure_message("%s model %d" % [system, i]).is_equal(["Hand Weapon"])
		for i in range(12, 15):
			assert_array(_weapon_names(gu.models[i])).override_failure_message("%s model %d" % [system, i]).is_equal(["Great Weapon"])


func test_aofr_tie_uses_the_first_models_weapon_set_as_the_units_own() -> void:
	var data := {"name": "Tie", "size": 3, "quality": 4, "defense": 4, "bases": {"round": "25"},
		"loadout": [
			{"type": "ArmyBookWeapon", "name": "Axe", "range": 0, "attacks": 1, "count": 1, "specialRules": []},
			{"type": "ArmyBookWeapon", "name": "Spear", "range": 0, "attacks": 1, "count": 1, "specialRules": []},
			{"type": "ArmyBookWeapon", "name": "Sword", "range": 0, "attacks": 1, "count": 1, "specialRules": []}]}
	var gu := _imported("aofr", data)
	assert_array(_weapon_names(gu.models[0])).is_equal(["Spear"])
	assert_array(_weapon_names(gu.models[1])).is_equal(["Sword"])
	assert_array(_weapon_names(gu.models[2])).is_equal(["Axe"])


func test_aofr_universal_upgrade_keeps_the_command_group_first() -> void:
	var gu := _imported("aofr", _unit_dict(5, 5, 0, [_command_upgrade("Banner")]))
	assert_array(_equipment_names(gu.models[0])).is_equal(["Banner"])
	assert_array(_weapon_names(gu.models[0])).is_equal(["Hand Weapon"])
	for i in range(1, 5):
		assert_array(_equipment_names(gu.models[i])).override_failure_message("model %d" % i).is_empty()
		assert_array(_weapon_names(gu.models[i])).override_failure_message("model %d" % i).is_equal(["Hand Weapon"])


func test_aofr_combined_unit_orders_the_merged_block() -> void:
	var first := _unit_dict(5, 4, 1, [_command_upgrade("Banner")])
	first["combined"] = true
	first["joinToUnit"] = null
	first["selectionId"] = "half_a"
	var second := _unit_dict(5, 4, 1, [_command_upgrade("Sergeant")])
	second["combined"] = true
	second["joinToUnit"] = "half_a"
	second["selectionId"] = "half_b"
	var army := _army("aofr", [first, second])
	assert_object(army).is_not_null()
	assert_int(army.units.size()).is_equal(1)
	var gu := _game_unit(army.units[0])
	assert_int(gu.models.size()).is_equal(10)
	assert_array(_equipment_names(gu.models[0])).is_equal(["Banner"])
	assert_array(_equipment_names(gu.models[1])).is_equal(["Sergeant"])
	for i in range(2, 4):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("model %d" % i).is_equal(["Great Weapon"])
	for i in range(4, 10):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("model %d" % i).is_equal(["Hand Weapon"])


func test_aofr_second_player_gets_the_same_order() -> void:
	var data := _unit_dict(15, 12, 3, [_replace_upgrade("Hand Weapon", "Great Weapon", 3), _command_upgrade("Banner")])
	var gu := _imported("aofr", data, 2)
	assert_int(int(gu.unit_properties["player_id"])).is_equal(2)
	assert_array(_equipment_names(gu.models[0])).contains_exactly(["Banner"])
	for i in range(1, 4):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("model %d" % i).is_equal(["Great Weapon"])
	for i in range(4, 15):
		assert_array(_weapon_names(gu.models[i])).override_failure_message("model %d" % i).is_equal(["Hand Weapon"])


func test_aofr_order_survives_the_stored_unit() -> void:
	var data := _unit_dict(15, 12, 3, [_replace_upgrade("Hand Weapon", "Great Weapon", 3), _command_upgrade("Banner")])
	var gu := _imported("aofr", data)
	var stored := gu.to_dict()
	var loaded := GameUnit.from_dict(stored)
	assert_object(loaded).is_not_null()
	assert_int(loaded.models.size()).is_equal(15)
	assert_array(_equipment_names(loaded.models[0])).contains_exactly(["Banner"])
	for i in range(1, 4):
		assert_array(_weapon_names(loaded.models[i])).override_failure_message("model %d" % i).is_equal(["Great Weapon"])
	for i in range(4, 15):
		assert_array(_weapon_names(loaded.models[i])).override_failure_message("model %d" % i).is_equal(["Hand Weapon"])


func test_aofr_tough_item_and_labels_follow_the_reordered_model() -> void:
	var data := {"name": "Tough squad", "size": 10, "quality": 4, "defense": 4, "bases": {"round": "25"},
		"loadout": [
			{"type": "ArmyBookWeapon", "name": "Hand Weapon", "range": 0, "attacks": 1, "count": 9, "specialRules": []},
			{"type": "ArmyBookWeapon", "name": "Great Weapon", "range": 0, "attacks": 2, "count": 1, "specialRules": []},
			{"type": "ArmyBookItem", "name": "Weapon Team", "count": 1,
				"content": [{"type": "ArmyBookRule", "name": "Tough", "rating": 3}]}],
		"selectedUpgrades": [_command_upgrade("Banner")]}
	var army := _army("aofr", [data])
	var unit: OPRApiClient.OPRUnit = army.units[0]
	var gu := _game_unit(unit)
	assert_array(_equipment_names(gu.models[0])).is_equal(["Banner"])
	assert_array(_weapon_names(gu.models[1])).is_equal(["Great Weapon"])
	assert_array(_equipment_names(gu.models[2])).is_equal(["Weapon Team"])
	assert_int(gu.models[2].wounds_max).is_equal(3)
	for i in range(gu.models.size()):
		if i != 2:
			assert_int(gu.models[i].wounds_max).override_failure_message("model %d" % i).is_equal(1)
	var toughs := EquipmentDistributor.per_model_toughs(unit.size, EquipmentDistributor.build_loadout(unit), unit.special_rules, {}, "aofr")
	assert_int(int(toughs[2])).is_equal(3)
	for i in range(toughs.size()):
		if i != 2:
			assert_int(int(toughs[i])).override_failure_message("tough %d" % i).is_equal(1)
	var labels := EquipmentDistributor.per_model_labels(unit.size, EquipmentDistributor.build_loadout(unit), "aofr")
	assert_bool((labels[0] as Array).has("Banner")).is_true()
	assert_bool((labels[2] as Array).has("Weapon Team")).is_true()

func test_aofr_model_kits_export_matches_the_table_order() -> void:
	var data := _unit_dict(15, 12, 3, [_replace_upgrade("Hand Weapon", "Great Weapon", 3), _command_upgrade("Banner")])
	data["id"] = "infantry"
	var holder := auto_free(Node.new()) as Node
	add_child(holder)
	var res := ModelKitsExport.kits_of_list(
		{"id": "list", "name": "List", "gameSystem": "aofr", "units": [data]}, holder)
	var kits: Array = (res.get("units", {}) as Dictionary).get("0_infantry", [])
	assert_int(kits.size()).is_equal(15)
	if kits.size() != 15:
		return
	assert_array((kits[0] as Dictionary).get("weapons", [])).is_equal(["Hand Weapon"])
	assert_bool((kits[0] as Dictionary).get("carries", []) is Array).is_true()
	for i in range(1, 4):
		assert_array((kits[i] as Dictionary).get("weapons", [])).override_failure_message("kit %d" % i).is_equal(["Great Weapon"])
	for i in range(4, 15):
		assert_array((kits[i] as Dictionary).get("weapons", [])).override_failure_message("kit %d" % i).is_equal(["Hand Weapon"])
