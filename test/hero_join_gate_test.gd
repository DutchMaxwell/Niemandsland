extends GdUnitTestSuite
## The live Hero join asks the rules core (rules::hero_join_refusal_for) before it attaches a list's
## joined Hero. GF / AoF Advanced Rulebook 3.6.0 p.14 and AoF: Regiments p.16 (Hero): "Heroes with up to Tough(6)
## may deploy as part of one multi-model unit without another Hero". GFF / AoFS Advanced 3.6.0 p.14 (Hero) names no
## joining at all: "Units
## within 6" of friendly Heroes may use the Hero's Quality for Morale Tests" - Heroes never join there.
## A refused Hero deploys as his own unit, his list link is cleared (the capture derives joins from it)
## and the refusal is returned as a battle-log line. Every case runs the table's import path
## (OPRApiClient.build_army_offline -> create_from_opr_unit -> attach_joined_heroes_of).

var _nodes: Array[Node3D] = []


func after_test() -> void:
	for n in _nodes:
		n.free()
	_nodes.clear()


func _import(data: Dictionary) -> Dictionary:
	var client := OPRApiClient.new()
	var army: OPRApiClient.OPRArmy = client.build_army_offline(data)
	client.free()
	assert_object(army).is_not_null()
	var by_unit := {}
	var units: Array = []
	for ou: OPRApiClient.OPRUnit in army.units:
		var nodes: Array[Node3D] = []
		for _m in range(maxi(ou.size, 1)):
			var n := Node3D.new()
			add_child(n)
			nodes.append(n)
			_nodes.append(n)
		var gu := EquipmentDistributor.create_from_opr_unit(ou, nodes, 1)
		by_unit[ou] = gu
		units.append(gu)
	var refusals: Array = OPRArmyManager.attach_joined_heroes_of(army.units, by_unit)
	return {"units": units, "refusals": refusals}


func _host(size: int, sel: String = "hostSel") -> Dictionary:
	return {"id": "grunts", "name": "Grunts", "size": size, "quality": 4, "defense": 4,
		"rules": [], "selectionId": sel, "joinToUnit": null, "combined": false}


func _hero(name: String, tough: int, sel: String, join: String = "hostSel") -> Dictionary:
	var rules: Array = [{"name": "Hero", "label": "Hero"}]
	if tough > 0:
		rules.append({"name": "Tough", "rating": tough, "label": "Tough(%d)" % tough})
	return {"id": name.to_lower(), "name": name, "size": 1, "quality": 3, "defense": 3, "rules": rules,
		"selectionId": sel, "joinToUnit": join, "combined": false}


func _joined(r: Dictionary, host_i: int, hero_i: int) -> bool:
	var host := (r["units"] as Array)[host_i] as GameUnit
	var hero := (r["units"] as Array)[hero_i] as GameUnit
	return host.get_attached_heroes().has(hero) and hero.get_attached_to() == host


func _refused(r: Dictionary, hero_i: int, words: String) -> void:
	var hero := (r["units"] as Array)[hero_i] as GameUnit
	assert_bool(hero.is_attached()).override_failure_message("the refused Hero is attached").is_false()
	assert_str((hero.source_data as OPRApiClient.OPRUnit).join_to_unit) \
		.override_failure_message("the refused Hero keeps his list link").is_empty()
	var lines: Array = r["refusals"]
	assert_int(lines.size()).override_failure_message("lines: %s" % str(lines)).is_equal(1)
	if lines.size() != 1:
		return
	assert_str(str(lines[0])).contains(hero.get_name()).contains(words)


func test_a_hero_with_up_to_tough_6_joins_a_multi_model_unit() -> void:
	for sys in ["gf", "aof", "aofr"]:
		for tough in [0, 3, 6]:
			var r := _import({"gameSystem": sys, "units": [_host(5), _hero("Captain", tough, "h1")]})
			assert_bool(_joined(r, 0, 1)).override_failure_message("%s Tough(%d)" % [sys, tough]).is_true()
			assert_array(r["refusals"]).is_empty()


func test_a_hero_over_tough_6_deploys_as_his_own_unit() -> void:
	for sys in ["gf", "aof", "aofr"]:
		var r := _import({"gameSystem": sys, "units": [_host(5), _hero("Lord", 9, "h1")]})
		_refused(r, 1, "only Heroes with up to Tough(6) may deploy as part of a unit")


func test_a_hero_may_not_join_a_one_model_unit() -> void:
	for sys in ["gf", "aofr"]:
		var r := _import({"gameSystem": sys, "units": [_host(1), _hero("Captain", 3, "h1")]})
		_refused(r, 1, "a Hero may only join a multi-model unit")


func test_a_second_hero_may_not_join_the_same_unit() -> void:
	for sys in ["gf", "aofr"]:
		var r := _import({"gameSystem": sys, "units": [_host(5), _hero("Captain", 3, "h1"), _hero("Priest", 3, "h2")]})
		assert_bool(_joined(r, 0, 1)).override_failure_message("%s: the first Hero joins" % sys).is_true()
		_refused(r, 2, "a Hero may only join a unit without another Hero")


func test_skirmish_heroes_never_join() -> void:
	for sys in ["gff", "aofs"]:
		var r := _import({"gameSystem": sys, "units": [_host(5), _hero("Captain", 0, "h1")]})
		_refused(r, 1, "Heroes may not join units in this game system")
