extends GdUnitTestSuite
## one-core-deploy: how the deployment doors treat a unit is the core's (`NmlCore.deploy_unit_kind`, core
## `deployment::deploy_unit_kind`): Strider / Flying (ignores terrain), Vanguard by name where the book fields it or by
## any rule on the Vanguard primitive (own or item-granted), the Vanguard entry's place_in, and a book chain of 6" or
## less (skirmish). SoloController.deploy_spot / deploy_finish pack its answer. The parity sweep walks every in-repo
## rules map (gf, aof, aofr, aofs, gff): per faction every rule on the Vanguard primitive plus the literal Vanguard,
## Strider and Flying, carried as the unit's own rule and as an item grant; then every unit of the in-repo army lists.
## Book text: GF / AoF v3.6 Strider "may ignore the effects of difficult terrain when moving", Flying "may move through
## all obstacles and ignore terrain effects"; army books 3.6 Vanguard "may be placed anywhere fully within 9" of its
## position"; the Skirmish book's 6" coherency chain.

const SYSTEMS := ["gf", "aof", "aofr", "aofs", "gff"]
const LIST_DIRS := ["res://test/fixtures", "res://assets/arena_lists", "res://assets/tutorial"]
const LITERAL := ["Vanguard", "Strider", "Flying"]

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _has_door() -> bool:
	return _core != null and _core.has_method("deploy_unit_kind")


func _unit(system: String, faction: String, rules: Array, grants: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "sweep"
	u.unit_properties = {"player_id": 1, "name": "sweep", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": faction, "item_grants": {"Upgrade": grants} if not grants.is_empty() else {}}
	return u


## FROZEN copy of the table's classification (solo_controller.gd deploy_spot / deploy_finish, origin/main df2e28079):
## [ignores_terrain, vanguard, place_in_in, skirmish]. The witness outlives the door.
static func _table(gu: GameUnit) -> Array:
	return [gu.has_special_rule("Strider") or gu.has_special_rule("Flying"),
		RulesRegistry.unit_rule_active(gu, "Vanguard") or not RulesRegistry.unit_rules_of_primitive(gu, "Vanguard").is_empty(),
		float(RulesRegistry.unit_param(gu, "Vanguard", "place_in", 9.0)), RulesRegistry.book_chain_in(gu) <= 6.0]


func _door(gu: GameUnit) -> Array:
	var d: Dictionary = _core.call("deploy_unit_kind", BattleSim._unit_profile(gu), AiActRecorder.rules_epoch)
	return [bool(d["ignores_terrain"]), bool(d["vanguard"]), float(d["place_in_in"]), bool(d["skirmish"])]


## One case: "" when the door and the table agree to the bit, else the diff line.
func _diff(tag: String, gu: GameUnit) -> String:
	var t := _table(gu)
	var c := _door(gu)
	return "" if t == c else "%s table %s core %s" % [tag, str(t), str(c)]


## The rule names of (system, faction) the classification can read: the literal three and every Vanguard-primitive entry.
static func _names(system: String, faction: String) -> Array:
	var m := RulesRegistry.map_for(system)
	var pool: Array = LITERAL.duplicate()
	pool.append_array((m.get("common", {}) as Dictionary).keys())
	pool.append_array(((m.get("factions", {}) as Dictionary).get(faction, {}) as Dictionary).keys())
	var out: Array = []
	for n in pool:
		var name := str(n)
		if out.has(name) or name.begins_with("_"):
			continue
		if LITERAL.has(name) or str(RulesRegistry.lookup(system, faction, name).get("primitive", "")) == "Vanguard":
			out.append(name)
	out.sort()
	return out


func _sweep_registry() -> Dictionary:
	var cases := 0
	var diffs: Array = []
	var kinds := {"ignores_terrain": 0, "vanguard": 0, "vanguard_alias": 0, "skirmish": 0, "plain": 0}
	for system in SYSTEMS:
		var factions: Array = [""]
		factions.append_array(((RulesRegistry.map_for(system).get("factions", {})) as Dictionary).keys())
		for faction in factions:
			for n in _names(system, faction):
				for v in [[[n], []], [[], [n]]]:
					var gu := _unit(system, faction, v[0], v[1])
					cases += 1
					var d := _diff("%s/%s rules=%s grants=%s" % [system, faction, str(v[0]), str(v[1])], gu)
					if not d.is_empty():
						diffs.append(d)
					var t := _table(gu)
					kinds["ignores_terrain"] += 1 if t[0] else 0
					kinds["vanguard"] += 1 if t[1] else 0
					kinds["vanguard_alias"] += 1 if t[1] and n != "Vanguard" else 0
					kinds["skirmish"] += 1 if t[3] else 0
					kinds["plain"] += 1 if not (t[0] or t[1] or t[3]) else 0
	return {"cases": cases, "diffs": diffs, "kinds": kinds}


func _list_files() -> Array:
	var out: Array = []
	for dir in LIST_DIRS:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".json"):
				out.append("%s/%s" % [dir, f])
	return out


func _sweep_lists() -> Dictionary:
	var units := 0
	var lists := 0
	var diffs: Array = []
	var kinds := {"ignores_terrain": 0, "vanguard": 0, "skirmish": 0}
	for path in _list_files():
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not data is Dictionary or not (data as Dictionary).has("units"):
			continue
		var client := OPRApiClient.new()
		var army: OPRApiClient.OPRArmy = client.build_army_offline(data as Dictionary)
		client.free()
		if army == null or army.units.is_empty():
			continue
		lists += 1
		var no_nodes: Array[Node3D] = []
		for u in army.units:
			var gu := EquipmentDistributor.create_from_opr_unit(u, no_nodes, 1)
			gu.unit_properties["faction_folder"] = army.faction_folder
			units += 1
			var d := _diff("%s %s" % [path.get_file(), u.name], gu)
			if not d.is_empty():
				diffs.append(d)
			var t := _table(gu)
			kinds["ignores_terrain"] += 1 if t[0] else 0
			kinds["vanguard"] += 1 if t[1] else 0
			kinds["skirmish"] += 1 if t[3] else 0
	return {"lists": lists, "units": units, "diffs": diffs, "kinds": kinds}


func test_the_door_answers_the_table_kind_for_every_registry_name() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore has no deploy_unit_kind: the table classifies itself").is_true()
	if not _has_door():
		return
	var r := _sweep_registry()
	var diffs: Array = r["diffs"]
	print("DEPLOY UNIT KIND SWEEP registry @%d: %d cases, %d diffs, kinds %s" % [AiActRecorder.rules_epoch, int(r["cases"]), diffs.size(), str(r["kinds"])])
	for d in diffs:
		print("  KIND DIFF ", d)
	# The sweep must be able to fail: it has to see every kind, and a unit that is none of them.
	assert_int(int(r["cases"])).is_greater(300)
	for k in (r["kinds"] as Dictionary).keys():
		assert_int(int((r["kinds"] as Dictionary)[k])).override_failure_message("no %s case swept" % k).is_greater(0)
	assert_int(diffs.size()).override_failure_message("kind diffs:\n" + "\n".join(diffs.slice(0, 20))).is_equal(0)


func test_the_door_answers_the_table_kind_for_every_unit_of_the_in_repo_lists() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore has no deploy_unit_kind: the table classifies itself").is_true()
	if not _has_door():
		return
	var r := _sweep_lists()
	var diffs: Array = r["diffs"]
	print("DEPLOY UNIT KIND SWEEP lists: %d lists, %d units, %d diffs, kinds %s" % [int(r["lists"]), int(r["units"]), diffs.size(), str(r["kinds"])])
	for d in diffs:
		print("  KIND DIFF ", d)
	assert_int(int(r["lists"])).is_greater(5)
	assert_int(int((r["kinds"] as Dictionary)["ignores_terrain"])).is_greater(0)
	assert_int(diffs.size()).override_failure_message("kind diffs:\n" + "\n".join(diffs.slice(0, 20))).is_equal(0)


## The controller's adapter hands the door's answer on unchanged; a known case of each kind, by hand.
func test_the_controller_asks_the_door() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore has no deploy_unit_kind: the table classifies itself").is_true()
	if not _has_door():
		return
	var cases := {"strider": _unit("gf", "dark_brothers", ["Strider"], []), "vanguard": _unit("gf", "dark_brothers", ["Vanguard"], []),
		"granted alias": _unit("gf", "soul_snatcher_cults", [], ["Fanatic"]), "skirmish": _unit("aofs", "orcs", [], []),
		"unfielded": _unit("gf", "alien_hives", ["Vanguard"], [])}
	var want := {"strider": [true, false, 9.0, false], "vanguard": [false, true, 9.0, false],
		"granted alias": [false, true, 9.0, false], "skirmish": [false, false, 9.0, true], "unfielded": [false, false, 9.0, false]}
	for k in cases.keys():
		var d: Dictionary = (SoloController as GDScript).call("deploy_unit_kind", cases[k])
		assert_array([bool(d["ignores_terrain"]), bool(d["vanguard"]), float(d["place_in_in"]), bool(d["skirmish"])]) \
			.override_failure_message("%s: %s" % [k, str(d)]).is_equal(want[k])
