extends GdUnitTestSuite
## D7 (M3, M6) — twin parity: `NmlCore.reserve_claim` / `NmlCore.may_ambush_redeploy` against the table's five
## GDScript claim twins (SoloController.unit_has_ambush, reserve_alias_claim, _carries_infiltrate_alias,
## RulesRegistry.params_claim_ambush through them, OPRArmyManager._unit_carries_ambush_alias) and
## SoloController.can_ambush_redeploy.
## Sweep: every rule name every unit of every GF and AoF army book carries (test/fixtures/book_rule_carriers_v36.json,
## upgrade and item grants included) plus the core-rulebook literals, under each system of that family. The claim is
## an OR over the unit's rules (first alias wins), so a per-rule match plus a whole-book unit (every name at once, in
## fixture order) covers every unit of the book.
## Real: NmlCore, the shipped rules maps, BattleSim._unit_profile. Constructed: the units.

const CARRIERS := "res://test/fixtures/book_rule_carriers_v36.json"
const SYSTEMS := {"gf": ["gf", "gff"], "aof": ["aof", "aofs", "aofr"]}
const LITERALS := ["Ambush", "Infiltrate", "Rapid Ambush", "Ambush Beacon", "Ambush Re-Deployment"]


func _unit(system: String, faction: String, rules: Array) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "u"
	u.unit_properties = {"player_id": 1, "name": "U", "quality": 4, "defense": 4, "game_system": system,
		"faction_folder": faction, "special_rules": rules}
	var m := ModelInstance.new()
	m.is_alive = true
	u.models.append(m)
	return u


func _table(u: GameUnit) -> Dictionary:
	var a := SoloController.reserve_alias_claim(u)
	return {"reserve": SoloController.unit_has_ambush(u), "alias": str(a.get("rule", "")),
		"counts_as": str(a.get("counts_as", ""))}


func _tray(system: String, faction: String, rules: Array) -> bool:
	var o := OPRApiClient.OPRUnit.new()
	o.game_system = system
	o.special_rules.assign(rules)
	var army := OPRApiClient.OPRArmy.new()
	army.faction_folder = faction
	var lit := false
	for r in rules:
		lit = lit or RulesRegistry.base_rule_name(str(r)) in ["Ambush", "Infiltrate", "Rapid Ambush"]
	return lit or OPRArmyManager._unit_carries_ambush_alias(o, army)


func test_the_core_claim_matches_every_table_twin_over_every_army_book() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var books: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CARRIERS))
	var checked := 0
	var claimers: Array = []
	var diffs: Array = []
	for family in SYSTEMS:
		for faction in (books[family] as Dictionary):
			var names: Array = LITERALS + (books[family][faction] as Array)
			for system in SYSTEMS[family]:
				var cases: Array = [names]
				for n in names:
					cases.append([n])
				for rules in cases:
					var u := _unit(system, faction, rules)
					var want := _table(u)
					var got: Dictionary = core.reserve_claim(BattleSim._unit_profile(u), AiActRecorder.rules_epoch)
					var got_n := {"reserve": bool(got["reserve"]), "alias": str(got["alias"]), "counts_as": str(got["counts_as"])}
					if got_n != want:
						diffs.append("%s/%s %s: core %s table %s" % [system, faction, rules if rules.size() == 1 else "<book>", got_n, want])
					if bool(want["reserve"]) != _tray(system, faction, rules):
						diffs.append("%s/%s %s: tray twin disagrees" % [system, faction, rules if rules.size() == 1 else "<book>"])
					var alias_twin := SoloController._carries_infiltrate_alias(u)
					var core_infiltrate_alias: bool = not str(got_n["alias"]).is_empty() \
						and str(RulesRegistry.lookup(system, faction, str(got_n["alias"])).get("primitive", "")) == "Infiltrate"
					if rules.size() == 1 and alias_twin != core_infiltrate_alias:
						diffs.append("%s/%s %s: _carries_infiltrate_alias %s" % [system, faction, rules, alias_twin])
					if rules.size() == 1 and bool(want["reserve"]) and not str(rules[0]) in LITERALS.slice(0, 3):
						claimers.append("%s/%s/%s" % [system, faction, rules[0]])
					checked += 1
	print("reserve_claim twin sweep: %d cases, %d diffs, claimers %s" % [checked, diffs.size(), claimers])
	assert_array(diffs).override_failure_message("\n".join(diffs)).is_empty()
	assert_int(checked).is_greater(1000)
	assert_bool(claimers.is_empty()).override_failure_message("the sweep found no alias at all").is_false()


func test_ambush_redeploy_eligibility_matches_the_table() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	const R := "Ambush Re-Deployment"
	for rules in [[R], ["Ambush"], []]:
		for used in [false, true]:
			for reserve in [false, true]:
				for dead in [false, true]:
					for hero_rules in [null, [R], ["Hero"]]:
						var u := _unit("gf", "elven_jesters", rules)
						u.unit_properties["ambush_redeploy_used"] = used
						u.unit_properties["ambush_reserve"] = reserve
						(u.models[0] as ModelInstance).is_alive = not dead
						if hero_rules != null:
							u.unit_properties["attached_heroes"] = [_unit("gf", "elven_jesters", hero_rules)]
						var want := SoloController.can_ambush_redeploy(u)
						var got := bool(core.may_ambush_redeploy(BattleSim._unit_profile(u), u.get_alive_count() > 0,
							used, reserve, u.is_attached()))
						assert_bool(got).override_failure_message("%s used=%s reserve=%s dead=%s hero=%s: table %s" \
							% [rules, used, reserve, dead, hero_rules, want]).is_equal(want)
