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


## The tray's staging gate exactly as `OPRArmyManager` writes it (the literal names Ambush / Infiltrate, then the alias).
func _tray(system: String, faction: String, rules: Array) -> bool:
	var o := OPRApiClient.OPRUnit.new()
	o.game_system = system
	o.special_rules.assign(rules)
	var army := OPRApiClient.OPRArmy.new()
	army.faction_folder = faction
	return OPRArmyManager._unit_has_rule(o, "Ambush") or OPRArmyManager._unit_has_rule(o, "Infiltrate") \
		or OPRArmyManager._unit_carries_ambush_alias(o, army)


func test_the_core_claim_matches_every_table_twin_over_every_army_book() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var books: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CARRIERS))
	var checked := 0
	var claimers: Array = []
	var diffs: Array = []
	var tray_rapid: Array = []
	for family in SYSTEMS:
		for faction in (books[family] as Dictionary):
			var names: Array = LITERALS.duplicate()
			for n in (books[family][faction] as Array):
				if not n in names:
					names.append(n)
			for system in SYSTEMS[family]:
				var cases: Array = [names]
				for n in names:
					cases.append([n])
				for rules in cases:
					var u := _unit(system, faction, rules)
					var want := _table(u)
					var got: Dictionary = core.reserve_claim(BattleSim._unit_profile(u), AiActRecorder.rules_epoch)
					var got_n := {"reserve": bool(got["reserve"]), "alias": str(got["alias"]), "counts_as": str(got["counts_as"])}
					var label: String = str(rules) if rules.size() == 1 else "<book>"
					if got_n != want:
						diffs.append("%s/%s %s: core %s table %s" % [system, faction, label, got_n, want])
					if bool(got["infiltrate_alias"]) != SoloController._carries_infiltrate_alias(u):
						diffs.append("%s/%s %s: _carries_infiltrate_alias differs" % [system, faction, label])
					if bool(got_n["reserve"]) != _tray(system, faction, rules):
						# The tray's literal gate omits Rapid Ambush ("Counts as having Ambush"), which every other twin
						# sets aside: a Rapid Ambush unit is held in reserve but staged in the tray's main lane.
						if rules == ["Rapid Ambush"]:
							tray_rapid.append("%s/%s" % [system, faction])
						else:
							diffs.append("%s/%s %s: tray twin disagrees" % [system, faction, label])
					if rules.size() == 1 and bool(want["reserve"]) and not str(rules[0]) in LITERALS.slice(0, 3):
						claimers.append("%s/%s/%s" % [system, faction, rules[0]])
					checked += 1
	print("reserve_claim twin sweep: %d cases, %d diffs, tray Rapid Ambush %d, claimers %s" % [checked, diffs.size(),
		tray_rapid.size(), claimers])
	assert_array(diffs).override_failure_message("\n".join(diffs)).is_empty()
	assert_int(checked).is_greater(1000)
	assert_int(tray_rapid.size()).override_failure_message("the one known tray difference moved").is_equal(checked_rapid(books))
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


## One `["Rapid Ambush"]` case per faction and system: the literal sweep puts it in every book.
func checked_rapid(books: Dictionary) -> int:
	var n := 0
	for family in SYSTEMS:
		n += (books[family] as Dictionary).size() * (SYSTEMS[family] as Array).size()
	return n
