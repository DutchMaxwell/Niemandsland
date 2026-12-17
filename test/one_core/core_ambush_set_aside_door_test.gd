extends GdUnitTestSuite
## D7 - the Ambush set-aside and the Rapid Ambush round-1 carriers come from the rules core.
## - Set-aside (`NmlCore.deploy_side_units` "ambush_aside", core `deployment::ambush_set_aside`): GF v3.6 p.13 Ambush "May
##   be set aside before deployment"; a joined hero deploys with its host; "Transports may deploy with units inside", so
##   cargo rides its transport. Witnessed against the two table filters it replaces, frozen.
## - The Rapid Ambush flag (`NmlCore.reserve_claim` "rapid"): army books 3.6 "Counts as having Ambush, but may be deployed
##   at the start of any round, including the first". Witnessed against the table's exact-name reader over every registry
##   name of the family and every unit of the in-repo lists.
## - Who may land in round 1 (the waiting list and the hot-seat carriers) is the arrival window door's answer.

const SYSTEMS := ["gf", "aof", "aofr", "aofs", "gff"]
const CARRIERS := "res://test/fixtures/book_rule_carriers_v36.json"
const LIST_DIRS := ["res://test/fixtures", "res://assets/arena_lists", "res://assets/tutorial"]
const NAME_KEYS := ["ambush", "rapid", "infiltrat", "surprise"]
## The facts of one row, in the door's column order after the six deploy_side_units columns.
const FACTS := ["alive", "attached", "riding", "reserved", "claim", "off_table"]

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


## FROZEN: the Start-Game path's filter (main.gd `_set_aside_offtable_ambush`, origin/main 703de2d48 + the embarked FIX):
## not destroyed, not held, not attached, not riding, the reserve claim, off the table.
static func _frozen_start(f: Dictionary) -> bool:
	return f["alive"] and not f["reserved"] and not f["attached"] and not f["riding"] and f["claim"] and f["off_table"]


## FROZEN: the guided path's filter (solo_controller.gd `set_aside_human_ambush`, origin/main 703de2d48): not destroyed,
## not held, not attached, not riding, the reserve claim; no on-table test.
static func _frozen_guided(f: Dictionary) -> bool:
	return f["alive"] and not f["reserved"] and not f["attached"] and not f["riding"] and f["claim"]


static func _combos() -> Array:
	var out: Array = []
	for bits in range(1 << FACTS.size()):
		var f := {}
		for i in FACTS.size():
			f[FACTS[i]] = (bits >> i) & 1 == 1
		out.append(f)
	return out


## One door call over `facts`; `deployed` maps a fact row to the door's deployed column. Returns the picked indices.
func _door(facts: Array, deployed: Callable) -> Array:
	var rows: Array = []
	for f in facts:
		rows.append([f["alive"], f["attached"], f["riding"], 0, false, f["reserved"], f["claim"], deployed.call(f)])
	var d: Dictionary = _core.call("deploy_side_units", JSON.stringify(rows))
	return Array(d.get("ambush_aside", []))


func test_the_door_answers_both_frozen_set_aside_filters_over_every_fact() -> void:
	assert_object(_core).override_failure_message("NmlCore is missing").is_not_null()
	if _core == null:
		return
	var facts := _combos()
	var start := _door(facts, func(f: Dictionary) -> bool: return not f["off_table"])
	var guided := _door(facts, func(_f: Dictionary) -> bool: return false)
	var picked := [0, 0]
	for i in facts.size():
		assert_bool(start.has(i)).override_failure_message("start path %s" % str(facts[i])).is_equal(_frozen_start(facts[i]))
		assert_bool(guided.has(i)).override_failure_message("guided path %s" % str(facts[i])).is_equal(_frozen_guided(facts[i]))
		picked[0] += int(start.has(i))
		picked[1] += int(guided.has(i))
	# The sweep must be able to fail: both answers pick someone and the off-table fact splits them.
	assert_array(picked).is_equal([1, 2])
	assert_int(facts.size()).is_equal(64)


func test_the_six_column_rows_set_nobody_aside_and_a_bad_row_is_refused() -> void:
	var d: Dictionary = _core.call("deploy_side_units", JSON.stringify([[true, false, false, 0, false, false]]))
	assert_array(Array(d["ambush_aside"])).is_empty()
	assert_array(Array(d["main"])).is_equal([0])
	assert_dict(_core.call("deploy_side_units", JSON.stringify([[true, false, false, 0, false, false, true]])) as Dictionary).is_empty()
	assert_str(str(_core.call("last_error"))).is_not_empty()


func _unit(system: String, faction: String, rules: Array, grants: Array) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "sweep"
	u.unit_properties = {"player_id": 1, "name": "sweep", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": faction, "item_grants": {"Upgrade": grants} if not grants.is_empty() else {}}
	return u


## FROZEN: the deleted `SoloController.unit_carries_rule` (origin/main 4b62fe43b) - the exact base rule on the unit's
## printed rules or an item grant, the witness the door tests compare against.
static func _frozen_carries(gu: GameUnit, rule_name: String) -> bool:
	if gu == null or rule_name.is_empty():
		return false
	for r in gu.get_special_rules():
		var n: String = (str((r as Dictionary).get("name", "")) if r is Dictionary else str(r))
		if RulesRegistry.base_rule_name(n) == rule_name:
			return true
	for granted_list in (gu.unit_properties.get("item_grants", {}) as Dictionary).values():
		for granted in granted_list:
			if RulesRegistry.base_rule_name(str(granted)) == rule_name:
				return true
	return false


## FROZEN: the table's Rapid Ambush reader (`SoloController.unit_carries_rule(gu, RULE_RAPID_AMBUSH)`, origin/main 703de2d48).
static func _frozen_rapid(gu: GameUnit) -> bool:
	return _frozen_carries(gu, "Rapid Ambush")


func _diff(tag: String, gu: GameUnit, diffs: Array) -> bool:
	var t := _frozen_rapid(gu)
	if bool(SoloController.reserve_claim_of(gu)["rapid"]) != t:
		diffs.append("%s table %s" % [tag, t])
	return t


func test_the_rapid_flag_answers_the_table_for_every_family_name_and_list_unit() -> void:
	var carriers: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CARRIERS))
	var diffs: Array = []
	var cases := 0
	var rapid := 0
	for system in SYSTEMS:
		var m := RulesRegistry.map_for(system)
		var factions: Array = [""]
		factions.append_array(((m.get("factions", {})) as Dictionary).keys())
		for faction in factions:
			var pool: Array = ["Rapid Ambush", "Ambush", "Infiltrate"]
			pool.append_array((m.get("common", {}) as Dictionary).keys())
			pool.append_array(((m.get("factions", {}) as Dictionary).get(faction, {}) as Dictionary).keys())
			pool.append_array((carriers.get(system, {}) as Dictionary).get(faction, []))
			var seen := {}
			for n0 in pool:
				var n := str(n0)
				var hit := false
				for k in NAME_KEYS:
					hit = hit or n.to_lower().contains(k)
				if seen.has(n) or n.begins_with("_") or not hit:
					continue
				seen[n] = true
				for v in [[[n], []], [[], [n]], [["%s(1)" % n], []], [["Ambush", n], []]]:
					cases += 1
					rapid += int(_diff("%s/%s %s" % [system, faction, str(v)], _unit(system, faction, v[0], v[1]), diffs))
	var units := 0
	for dir in LIST_DIRS:
		for f in DirAccess.get_files_at(dir):
			var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("%s/%s" % [dir, f])) if f.ends_with(".json") else null
			if not data is Dictionary or not (data as Dictionary).has("units"):
				continue
			var client := OPRApiClient.new()
			var army: OPRApiClient.OPRArmy = client.build_army_offline(data as Dictionary)
			client.free()
			if army == null:
				continue
			var no_nodes: Array[Node3D] = []
			for u in army.units:
				var gu := EquipmentDistributor.create_from_opr_unit(u, no_nodes, 1)
				gu.unit_properties["faction_folder"] = army.faction_folder
				units += 1
				rapid += int(_diff("%s %s" % [f, u.name], gu, diffs))
	print("RAPID FLAG SWEEP: %d registry cases, %d list units, %d carriers, %d diffs" % [cases, units, rapid, diffs.size()])
	assert_int(cases).is_greater(300)
	assert_int(units).is_greater(100)
	assert_int(rapid).override_failure_message("no Rapid Ambush carrier swept").is_greater(10)
	assert_int(diffs.size()).override_failure_message("rapid diffs:\n" + "\n".join(diffs.slice(0, 20))).is_equal(0)


## The round-1 waiting list and the hot-seat carriers asked "alive and carries Rapid Ambush" of a held unit; the window
## door answers the same for every held unit the round-1 beat can meet (no mission roll, no Re-Deployment return: both
## are dated to round 2 or later when they exist).
func test_who_may_land_in_round_one_is_the_window_door() -> void:
	var cases := 0
	for rules in [["Rapid Ambush"], ["Ambush"], ["Infiltrate"], ["Rapid Ambush(1)"], ["Ambush", "Rapid Ambush"], ["Surprise Attack"]]:
		for granted in [false, true]:
			var gu := _unit("gf", "", [] if granted else rules, rules if granted else [])
			gu.unit_properties["ambush_reserve"] = true
			cases += 1
			assert_bool(bool(SoloController.arrival_window_of(gu, 1)["now"])) \
				.override_failure_message("%s granted=%s" % [str(rules), granted]).is_equal(_frozen_rapid(gu))
	assert_int(cases).is_equal(12)
