extends GdUnitTestSuite
## D7-R12/R10 + R8 — the Reinforcement landing zone door (`NmlCore.reinforcement_zone`, core
## `deployment::reinforcement_zone`), the whole-copy judge (`NmlCore.reinforcement_place_outcome`) and the copy's rule strip
## (`NmlCore.reinforcement_copy_drop`) against FROZEN copies of the table readers they replace. Army books 3.6.1,
## Reinforcement: "At the beginning of the next round [...] you may place a new copy of it fully within 9" of any table
## edge, over 9" away from enemy units." RULING 08.12.b: "a new copy of it" is the whole unit; any placement short of it
## loses the return. "This rule doesn't apply to the new copy of the unit": the copy drops the rule line and nothing else.
## The sweep walks every in-repo rules map (gf, aof, aofr, aofs, gff) and every faction it names plus the army-book carrier
## list, with and without the rule, below and from the v3.6 epoch and at the live one.

const SYSTEMS := ["gf", "aof", "aofr", "aofs", "gff"]
const CARRIERS := "res://test/fixtures/book_rule_carriers_v36.json"
const IN := 0.0254
const V36 := 73   # AiActRecorder.EPOCH_73_V36

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _has_door() -> bool:
	return _core != null and _core.has_method("reinforcement_zone") and _core.has_method("reinforcement_place_outcome")


func _unit(system: String, faction: String, rules: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "sweep"
	u.unit_properties = {"player_id": 1, "name": "sweep", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": faction}
	return u


## FROZEN copies of the table readers (origin/main 6d692cf5f, solo_controller.gd `reinforcement_edge_m`,
## `reinforcement_enemy_ring_m`, `reinforcement_arrival_round`): [band m, ring m, arrival round]. The witness outlives them.
static func _table(gu: GameUnit, round_no: int, epoch: int) -> Array:
	var band := float(RulesRegistry.unit_param(gu, "Reinforcement", "within_in", 9.0)) * IN
	var ring := 0.2286 if epoch >= V36 else 0.0
	return [band, ring, round_no + 1]


func _door(gu: GameUnit, round_no: int, epoch: int) -> Array:
	var d: Dictionary = _core.call("reinforcement_zone", BattleSim._unit_profile(gu), round_no, epoch)
	return [float(d["edge_m"]), float(d["ring_m"]), int(d["arrival_round"])]


func test_the_door_answers_every_army_book_carrier_as_the_table_did() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore has no reinforcement_zone / reinforcement_place_outcome door").is_true()
	if not _has_door():
		return
	var carriers: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CARRIERS))
	var keep := AiActRecorder.rules_epoch
	var cases := 0
	var mapped := 0
	var diffs: Array = []
	var off_map: Array = []
	for epoch in [V36 - 1, V36, keep]:
		AiActRecorder.rules_epoch = epoch
		for system in SYSTEMS:
			var factions: Array = ["", "no_such_faction"]
			factions.append_array((RulesRegistry.map_for(system).get("factions", {}) as Dictionary).keys())
			for f in (carriers.get(system, {}) as Dictionary).keys():
				if not factions.has(f):
					factions.append(f)
			for faction in factions:
				for rules in [["Reinforcement"], ["Tough(3)", "Reinforcement"], [], ["Grounded Reinforcement"]]:
					var gu := _unit(system, faction, rules)
					var round_no := 1 + cases % 4
					var t := _table(gu, round_no, epoch)
					var c := _door(gu, round_no, epoch)
					cases += 1
					var tag := "%s/%s %s @%d" % [system, faction, str(rules), epoch]
					var has_entry := not RulesRegistry.lookup(system, faction, "Reinforcement").is_empty()
					var carrier: bool = CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(gu, false), "Reinforcement") and has_entry
					if carrier:
						mapped += 1
					# Ring and date never depend on the carrier; the band does only where the rules map holds the rule.
					if c[1] != t[1] or c[2] != t[2] or (carrier and c[0] != t[0]):
						diffs.append("%s table %s core %s" % [tag, str(t), str(c)])
					elif not carrier and c[0] != 0.0:
						diffs.append("%s: no carrier, core band %s" % [tag, str(c[0])])
					elif not carrier and CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(gu, false), "Reinforcement"):
						off_map.append("%s/%s" % [system, faction])
	AiActRecorder.rules_epoch = keep
	assert_array(diffs).override_failure_message("door vs frozen table:\n%s" % "\n".join(diffs.slice(0, 20))).is_empty()
	# Trade Federations add both carrier variants at epoch 199 only.
	assert_int(mapped).override_failure_message("the sweep met %d mapped carrier cases" % mapped).is_equal(12 * 2 * 3 + 1 * 2)
	assert_int(cases).is_greater(500)
	# Every army-book carrier faction has a rules-map entry, so the off-map cases (the table's 9" fallback, the core's 0 =
	# no carrier, which its round start already treated as never returning) hold no book carrier.
	for system in carriers.keys():
		if str(system).begins_with("_"):
			continue
		for faction in (carriers[system] as Dictionary).keys():
			if ((carriers[system] as Dictionary)[faction] as Array).has("Reinforcement"):
				assert_array(off_map).override_failure_message("book carrier %s/%s has no map entry" % [system, faction]) \
					.not_contains(["%s/%s" % [system, faction]])


func test_the_adapter_hands_the_original_units_profile_to_the_door() -> void:
	if not _has_door():
		return
	var rat := _unit("gf", "ratmen_clans", ["Tough(1)", "Reinforcement"])
	assert_array(_door(rat, 3, AiActRecorder.rules_epoch)).is_equal([9.0 * IN, 0.2286, 4])
	var z := SoloController.reinforcement_zone_of(rat, 3)
	assert_array([float(z["edge_m"]), float(z["ring_m"]), int(z["arrival_round"])]).is_equal([9.0 * IN, 0.2286, 4])
	# The copy does not have the rule ("this rule doesn't apply to the new copy"): asked for the copy, the core sees no
	# carrier. That is why every reader asks for the original's zone.
	var copy := _unit("gf", "ratmen_clans", SoloController.reinforcement_copy_rules(["Tough(1)", "Reinforcement"]))
	assert_float(float(SoloController.reinforcement_zone_of(copy, 3)["edge_m"])).is_equal(0.0)
	assert_str(SoloController.reinforcement_zone_text(z)).is_equal("fully within 9\" of a table edge and over 9\" from every enemy")


func test_the_whole_copy_or_the_return_is_lost() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore has no reinforcement_place_outcome door").is_true()
	if not _has_door():
		return
	var diffs: Array = []
	for size in range(1, 11):
		for placed in range(0, size + 2):
			# FROZEN: `_reinforcement_arrive_one` (origin/main 6d692cf5f) `if spots.size() < profile_unit.size: lost`.
			var want := "lost" if placed < size else "arrive"
			var got := str(_core.call("reinforcement_place_outcome", placed, size))
			if got != want:
				diffs.append("%d of %d: table %s core %s" % [placed, size, want, got])
	assert_array(diffs).is_empty()
	assert_str(SoloController.reinforcement_place_outcome(4, 5)).is_equal("lost")
	assert_str(SoloController.reinforcement_place_outcome(5, 5)).is_equal("arrive")


## "This rule doesn't apply to the new copy of the unit": the door names the INDICES of the original's rule lines the copy
## drops, against a FROZEN copy of the table's exact-name strip (origin/main c31efff15, solo_controller.gd:5858-5868).
func test_the_copy_drops_only_the_exact_rule_line() -> void:
	var door_ok: bool = _core != null and _core.has_method("reinforcement_copy_drop")
	assert_bool(door_ok).override_failure_message("NmlCore has no reinforcement_copy_drop door").is_true()
	if not door_ok:
		return
	var cases: Array = [["Tough(3)", "Reinforcement", "Fearless"], ["Reinforcement"], ["Reinforcement", "Reinforcement"],
		[], ["Grounded Reinforcement", "Reinforcement Aura"], ["  Reinforcement  "],
		[{"name": "Reinforcement"}, {"name": "Tough(1)"}]]
	var diffs: Array = []
	for rules in cases:
		var want: Array = []
		for i in (rules as Array).size():
			var entry: Variant = (rules as Array)[i]
			var n := str(entry) if entry is String else str((entry as Dictionary).get("name", ""))
			if n.strip_edges() == "Reinforcement":
				want.append(i)
		var got: Array = Array(_core.call("reinforcement_copy_drop", rules))
		if got != want:
			diffs.append("%s: table %s core %s" % [str(rules), str(want), str(got)])
	assert_array(diffs).is_empty()


## The table maps the answer back onto its own list: the kept lines are the original entries, a Dictionary line included.
func test_the_adapter_removes_the_dropped_indices_and_keeps_dict_entries() -> void:
	if not (_core != null and _core.has_method("reinforcement_copy_drop")):
		return
	var rules: Array = ["Tough(3)", "Reinforcement", {"name": "Fearless"}]
	var kept: Array = SoloController.reinforcement_copy_rules(rules)
	assert_int(kept.size()).is_equal(2)
	assert_str(str(kept[0])).is_equal("Tough(3)")
	assert_bool(kept[1] is Dictionary).is_true()
	assert_str(str((kept[1] as Dictionary).get("name", ""))).is_equal("Fearless")

