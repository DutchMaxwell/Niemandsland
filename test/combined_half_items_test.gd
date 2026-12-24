extends GdUnitTestSuite
## A Combined unit whose halves differ: a half that has an item on all its models keeps it on those models. The lists go
## through the real import (build_army_offline) and distribution.

const FISTS := {"name": "Ram Fists", "content": [{"name": "Heavy Impact", "type": "ArmyBookRule", "rating": 3}]}
const SKIN := {"name": "Stone Skin", "content": [{"name": "Tough", "type": "ArmyBookRule", "rating": 3}]}
const RATMEN := "tOWt5fgqK2nfpoBN"   # the one faction whose item weapons take the bundle path
const GUN := {"name": "Arm Cannon", "content": [{"name": "Cannon", "type": "ArmyBookWeapon", "range": 18, "attacks": 1,
	"count": 1, "specialRules": []}]}


## One half of three models with `item` bought `counts` times (one loadout entry per count).
func _half(id: String, item: Dictionary, counts: Array, join: String) -> Dictionary:
	var loadout := [{"name": "Claws", "type": "ArmyBookWeapon", "count": 3, "range": 0, "attacks": 2, "specialRules": []}]
	for n: int in counts:
		loadout.append(item.merged({"type": "ArmyBookItem", "count": n, "label": item["name"]}))
	return {"id": "ogres", "selectionId": id, "name": "Ogres", "size": 3, "cost": 0, "quality": 4, "defense": 4,
		"combined": true, "joinToUnit": join if join != "" else null, "rules": [], "items": [], "loadout": loadout}


## The merged unit of halves "a" (`first`) and "b" (`second`), spawned on bare nodes.
func _unit(item: Dictionary, first: Array, second: Array, army_id := "", banner := false) -> GameUnit:
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	var data := {"id": "l", "name": "l", "gameSystem": "gf" if army_id.is_empty() else "aof",
		"units": [_half("a", item, first, ""), _half("b", item, second, "a")]}
	data["units"][0]["armyId"] = army_id
	if banner:
		data["units"][0]["selectedUpgrades"] = [{"upgrade": {"affects": {"type": "exactly", "value": 1}},
			"option": {"gains": [{"type": "ArmyBookRule", "name": "Banner"}]}}]
	var untouched := str(data)
	var army: OPRApiClient.OPRArmy = api.build_army_offline(data)
	assert_str(str(data)).is_equal(untouched)   # the caller's list is not written to
	assert_int(army.units.size()).is_equal(1)
	var nodes: Array[Node3D] = []
	for i in army.units[0].size:
		nodes.append(auto_free(Node3D.new()))
	return EquipmentDistributor.create_from_opr_unit(army.units[0], nodes, 1, {})


func _carriers(gu: GameUnit, item: Dictionary) -> int:
	return gu.models.filter(func(m: ModelInstance) -> bool: return m.properties.get("equipment", []).has(item["name"])).size()


## How many copies of the weapon `name` the models hold together.
func _weapons(gu: GameUnit, name: String) -> int:
	var copies := 0
	for m: ModelInstance in gu.models:
		for w: Dictionary in m.properties.get("weapons", []):
			copies += 1 if str(w.get("name", "")) == name else 0
	return copies


@warning_ignore("unused_parameter")
func test_the_whole_half_keeps_its_item(first: Array, second: Array, carriers: int, test_parameters := [
		[[3], [1], 4], [[3], [2], 5], [[3], [], 3], [[], [3], 3], [[1], [3], 4]]) -> void:
	assert_int(_carriers(_unit(FISTS, first, second), FISTS)).is_equal(carriers)


## Halves that do not differ stay as before: an item of the whole unit is on no single model, partial ones on their own.
@warning_ignore("unused_parameter")
func test_halves_that_agree_are_unchanged(first: Array, second: Array, carriers: int, test_parameters := [
		[[3], [3], 0], [[1], [1], 2], [[1], [], 1]]) -> void:
	var gu := _unit(FISTS, first, second)
	assert_int(_carriers(gu, FISTS)).is_equal(carriers)
	if carriers == 0:
		assert_array(gu.unit_properties.get("special_rules", [])).contains(["Ram Fists"])


func test_a_tough_item_of_one_half_toughens_only_that_half() -> void:
	var wounds: Array = _unit(SKIN, [3], []).models.map(func(m: ModelInstance) -> int: return m.wounds_max)
	wounds.sort()
	assert_array(wounds).is_equal([1, 1, 1, 3, 3, 3])
	assert_array(_unit(SKIN, [3], [3]).models.map(func(m: ModelInstance) -> int: return m.wounds_max)).is_equal([3, 3, 3, 3, 3, 3])


@warning_ignore("unused_parameter")
func test_the_items_weapon_is_held_once_per_item_bought(first: Array, second: Array, copies: int, test_parameters := [
		[[3], [], 3], [[3], [1], 4], [[3], [3], 6], [[1], [1], 2]]) -> void:
	var gu := _unit(GUN, first, second)
	assert_int(_weapons(gu, "Cannon")).is_equal(copies)
	assert_int(_weapons(gu, "Claws")).is_equal(6)


## The bundle faction packs an item's weapons on its own entry: the same carriers, one weapon per item bought.
@warning_ignore("unused_parameter")
func test_the_bundle_faction_keeps_the_half_too(first: Array, second: Array, carriers: int, test_parameters := [
		[[3], [1], 4], [[3], [], 3], [[1], [1], 2]]) -> void:
	var gu := _unit(GUN, first, second, RATMEN)
	assert_int(_carriers(gu, GUN)).is_equal(carriers)
	assert_int(_weapons(gu, "Cannon")).is_equal(carriers)
	assert_int(_weapons(gu, "Claws")).is_equal(6)


## A Banner comes from the upgrade choice, not from the loadout: one bearer, as before.
func test_a_banner_beside_the_item_stays_one() -> void:
	var gu := _unit(FISTS, [3], [1], "", true)
	assert_int(_carriers(gu, {"name": "Banner"})).is_equal(1)
	assert_int(_carriers(gu, FISTS)).is_equal(4)


## The same carriers after a save and a load (an online guest gets the same unit data); a save without them keeps none.
func test_the_carriers_travel_with_the_stored_unit() -> void:
	var gu := _unit(FISTS, [3], [1])
	assert_int(_carriers(GameUnit.from_dict(gu.to_dict()), FISTS)).is_equal(4)
	for m: ModelInstance in gu.models:
		m.properties.erase("equipment")
	assert_int(_carriers(GameUnit.from_dict(gu.to_dict()), FISTS)).is_equal(0)
