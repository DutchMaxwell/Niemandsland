extends GdUnitTestSuite

const AuraSnapshot = preload("res://test/aura_roster_snapshot.gd")
## Pins checked against the rows before updating: ai_lists_gf (3 rows; #925, per-model Shielded
## no longer arms the unit); ai_lists_aof (4 rows; #2189, Ravage Aura grants Ravage(+1)).
const AURA_BASELINES := {
	"ai_lists": [24, 226, "683fb960a793a399233bf14525eddbc1ebb9727cbac914b7e9a3789dbbed9987"],
	"ai_lists_gf": [235, 2106, "4152ab827e61e12073aa995aa9faab4767f1d6754aa8b9a9b17ef346145557db"],
	"ai_lists_aof": [200, 2173, "b447660c2cce38a3f4e35a0483f96d702e770cde90b18475a36181ea077fdd98"],
}


const AURA_1B_LEGACY := {
	"aof/Increased Shooting Range Aura": {"book_version": "3.5.3", "params": {"charge_mod": 0.0, "range_bonus_in": 6.0}, "primitive": "Royal Legion", "rated": false},
	"aofr/Increased Shooting Range Aura": {"book_version": "3.5.3", "params": {"charge_mod": 0.0, "range_bonus_in": 6.0}, "primitive": "Royal Legion", "rated": false},
	"aofs/Bounding Aura": {"book_version": "3.5.3", "params": {"aura": true, "lost_if_bearer_dies": true, "max_targets": 3.0, "picked_pregame": true, "place_d3_plus": 1.0}, "primitive": "Bounding", "rated": false, "next": {"book_version": "3.6.1", "params": {"aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "place_d3_plus": 1.0}, "primitive": "Bounding", "since_epoch": 189.0}},
	"aofs/Guardian Boost Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "incoming_ap_reduction": 1.0, "lost_if_bearer_killed": true, "max_picks": 3.0}, "primitive": "Fortified", "rated": false},
	"aofs/Harassing Boost Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "move_in": 6.0, "per_round": true}, "primitive": "Hit & Run", "rated": false},
	"aofs/Increased Shooting Range Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "charge_mod": 0.0, "lost_if_bearer_killed": true, "max_picks": 3.0, "range_bonus_in": 6.0}, "primitive": "Royal Legion", "rated": false},
	"aofs/Indirect when Shooting Aura": {"book_version": "3.5.3", "params": {"aura": true, "hold_and_shoot": true, "ignores_cover": true, "ignores_los": true, "lost_if_bearer_dies": true, "max_targets": 3.0, "moved_hit_penalty": 1.0, "picked_pregame": true}, "primitive": "Indirect", "rated": false, "next": {"book_version": "3.6.1", "params": {"aura_expand": true, "hold_and_shoot": true, "ignores_cover": true, "ignores_los": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "moved_hit_penalty": 1.0}, "primitive": "Indirect", "since_epoch": 189.0}},
	"aofs/Piercing Hunter Aura": {"book_version": "3.5.3", "params": {"ap_bonus": 1.0, "aura_expand": true, "condition": "ranged_over", "lost_if_bearer_killed": true, "max_picks": 3.0, "over_in": 9.0}, "primitive": "Piercing Hunter", "rated": false},
	"gf/Increased Shooting Range Aura": {"book_version": "3.5.3", "params": {"charge_mod": 0.0, "range_bonus_in": 6.0}, "primitive": "Royal Legion", "rated": false},
	"gff/Bounding Aura": {"book_version": "3.5.3", "params": {"aura": true, "lost_if_bearer_dies": true, "max_targets": 3.0, "picked_pregame": true, "place_d3_plus": 1.0}, "primitive": "Bounding", "rated": false, "next": {"book_version": "3.6.1", "params": {"aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "place_d3_plus": 1.0}, "primitive": "Bounding", "since_epoch": 189.0}},
	"gff/Guardian Boost Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "incoming_ap_reduction": 1.0, "lost_if_bearer_killed": true, "max_picks": 3.0}, "primitive": "Fortified", "rated": false},
	"gff/Harassing Boost Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "move_in": 6.0, "per_round": true}, "primitive": "Hit & Run", "rated": false},
	"gff/Ignores Cover Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "cover_only": true, "ignores_cover": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "shooting_only": true}, "primitive": "Indirect", "rated": false},
	"gff/Ignores Cover when Shooting Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "cover_only": true, "ignores_cover": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "shooting_only": true}, "primitive": "Indirect", "rated": false},
	"gff/Increased Shooting Range Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "charge_mod": 0.0, "lost_if_bearer_killed": true, "max_picks": 3.0, "range_bonus_in": 6.0}, "primitive": "Royal Legion", "rated": false},
	"gff/Indirect when Shooting Aura": {"book_version": "3.5.3", "params": {"aura": true, "hold_and_shoot": true, "ignores_cover": true, "ignores_los": true, "lost_if_bearer_dies": true, "max_targets": 3.0, "moved_hit_penalty": 1.0, "picked_pregame": true}, "primitive": "Indirect", "rated": false, "next": {"book_version": "3.6.1", "params": {"aura_expand": true, "hold_and_shoot": true, "ignores_cover": true, "ignores_los": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "moved_hit_penalty": 1.0}, "primitive": "Indirect", "since_epoch": 189.0}},
	"gff/Infiltrate Aura": {"book_version": "3.5.3", "params": {"aura": true, "counts_as": "Ambush", "lost_if_bearer_dies": true, "max_targets": 3.0, "min_enemy_dist_in": 3.0, "picked_pregame": true}, "primitive": "Infiltrate", "rated": false, "next": {"book_version": "3.6.1", "params": {"aura_expand": true, "counts_as": "Ambush", "lost_if_bearer_killed": true, "max_picks": 3.0, "min_enemy_dist_in": 3.0}, "primitive": "Infiltrate", "since_epoch": 197.0}},
	"gff/Piercing Hunter Aura": {"book_version": "3.5.3", "params": {"ap_bonus": 1.0, "aura_expand": true, "condition": "ranged_over", "lost_if_bearer_killed": true, "max_picks": 3.0, "over_in": 9.0}, "primitive": "Piercing Hunter", "rated": false},
}



const AURA_1C_LEGACY := {
	"aofs/Ranged Slayer Aura": {"book_version": "3.5.3", "params": {"ap_bonus": 2.0, "aura_expand": true, "condition": "vs_tough_ge", "gate": "ranged_over", "lost_if_bearer_killed": true, "max_picks": 3.0, "over_in": 9.0, "threshold": 3.0}, "primitive": "Slayer", "rated": false},
	"aofs/Rapid Advance Aura": {"book_version": "3.5.3", "params": {"advance_mod": 4.0, "aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0}, "primitive": "Rapid Advance", "rated": false},
	"aofs/Speed Feat Aura": {"book_version": "3.5.3", "params": {"advance_mod": 2.0, "aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "rush_mod": 4.0, "uses_per_game": 1.0}, "primitive": "Quick", "rated": false},
	"aofs/Sturdy Boost Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "defense_bonus": 1.0, "lost_if_bearer_killed": true, "max_picks": 3.0}, "primitive": "Shielded", "rated": false},
	"gff/Ranged Slayer Aura": {"book_version": "3.5.3", "params": {"ap_bonus": 2.0, "aura_expand": true, "condition": "vs_tough_ge", "gate": "ranged_over", "lost_if_bearer_killed": true, "max_picks": 3.0, "over_in": 9.0, "threshold": 3.0}, "primitive": "Slayer", "rated": false},
	"gff/Rapid Advance Aura": {"book_version": "3.5.3", "params": {"advance_mod": 4.0, "aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0}, "primitive": "Rapid Advance", "rated": false},
	"gff/Speed Feat Aura": {"book_version": "3.5.3", "params": {"advance_mod": 2.0, "aura_expand": true, "lost_if_bearer_killed": true, "max_picks": 3.0, "rush_mod": 4.0, "uses_per_game": 1.0}, "primitive": "Quick", "rated": false},
	"gff/Sturdy Boost Aura": {"book_version": "3.5.3", "params": {"aura_expand": true, "defense_bonus": 1.0, "lost_if_bearer_killed": true, "max_picks": 3.0}, "primitive": "Shielded", "rated": false},
}



func _assert_aura_channel(name: String, preserved: Dictionary = {}) -> void:
	RulesRegistry.reset_cache()
	var checked := 0
	var wrong: Array = []
	for system in RulesRegistry.SYSTEMS:
		var data := RulesRegistry.map_for(system)
		var sections: Array = [data.get("common", {})] + data.get("factions", {}).values()
		for section in sections:
			if not section.has(name):
				continue
			checked += 1
			var entry: Dictionary = section[name]
			var key := "%s/%s" % [system, name]
			if entry.get("primitive") != "Aura Channel" and preserved.has(key):
				var live: Dictionary = entry.duplicate()
				live.erase("next")
				var expected: Dictionary = preserved[key].duplicate()
				expected.erase("next")
				assert_dict(live).is_equal(expected)
				if system == "aofr" and name == "Increased Shooting Range Aura":
					assert_int(int(entry.get("next", {}).get("since_epoch", -1))).is_equal(216)
				continue
			# #702 also preserves the existing skirmish encodings; only null entries migrate.
			if system in ["gff", "aofs"] and name in ["Rapid Rush Aura", "Piercing Assault Aura"]:
				var params := {"aura_expand": true, "max_picks": 3.0, "lost_if_bearer_killed": true}
				if name == "Rapid Rush Aura":
					params["rush_mod"] = 6.0
					params["charge_mod"] = 0.0  # Book: Rush +6", Charge unchanged.
				else:
					params.merge({"ap_bonus": 1.0, "condition": "on_charge"})
				assert_dict(entry).is_equal({"primitive": name.trim_suffix(" Aura"), "rated": false,
					"book_version": "3.5.3", "params": params})
				continue
			var channel_params := {"grants": name.trim_suffix(" Aura")}
			if name == "Rapid Rush Aura":
				channel_params["charge_mod"] = 0.0  # Same Rush-only grant in full-scale books.
			var params: Dictionary = entry.get("params", {})
			var grant := str(params.get("grants", ""))
			# A rated aura hands its rating to the grant ("Ravage Aura" -> "Ravage(+1)"), so the
			# grant may carry a "(X)" suffix on top of the base name.
			var grant_ok: bool = grant == channel_params["grants"] \
				or grant.begins_with(str(channel_params["grants"]) + "(")
			if name == "Rapid Rush Aura":
				grant_ok = grant_ok and params.get("charge_mod") == channel_params["charge_mod"]
			if entry.get("primitive") != "Aura Channel" or not grant_ok:
				wrong.append("%s/%s" % [system, name])
	assert_int(checked).is_greater(0)
	assert_array(wrong).override_failure_message("missing Aura Channel metadata: %s" % str(wrong)).is_empty()


func test_scout_aura_channel() -> void:
	_assert_aura_channel("Scout Aura")


func test_ambush_aura_channel() -> void:
	_assert_aura_channel("Ambush Aura")


func test_rapid_rush_aura_channel() -> void:
	_assert_aura_channel("Rapid Rush Aura")


func test_relentless_aura_channel() -> void:
	_assert_aura_channel("Relentless Aura")


func test_piercing_assault_aura_channel() -> void:
	_assert_aura_channel("Piercing Assault Aura")


func test_aura_slice_1b_channels() -> void:
	for name in [
		"Ballistic Vest Boost Aura",
		"Enhanced Bestial Aura",
		"Bounding Aura",
		"Enhanced Buccaneer Aura",
		"Enhanced Changebound Aura",
		"Enhanced Clan Warrior Aura",
		"Crazed Boost Aura",
		"Cyber-Eyes Boost Aura",
		"Dash Aura",
		"Defensive Growth Aura",
		"Enhanced Destroyer Aura",
		"Enhanced Devout Aura",
		"Enhanced Empyrean Spirit Aura",
		"Exotic Gear Boost Aura",
		"Fearless Aura",
		"Enhanced Ferocious Aura",
		"Flying Aura",
		"Gloom-Mist Boost Aura",
		"Grounded Precision Aura",
		"Grounded Protection Aura",
		"Grounded Defense Aura",
		"Enhanced Guardian Aura",
		"Enhanced Guerrilla Aura",
		"Enhanced Harassing Aura",
		"Enhanced Havocbound Aura",
		"Enhanced Highborn Aura",
		"Hit & Run Fighter Aura",
		"Enhanced Hive Bond Aura",
		"Enhanced Hold the Line Aura",
		"Ignores Cover Aura",
		"Ignores Cover when Shooting Aura",
		"Increased Shooting Range Aura",
		"Indirect when Shooting Aura",
		"Enhanced Infected Aura",
		"Infiltrate Aura",
		"Enhanced Lucky Aura",
		"Enhanced Lustbound Aura",
		"Enhanced Machine-Fog Aura",
		"Melee Evasion Aura",
		"Melee Slayer Aura",
		"Enhanced Mischievous Aura",
		"Enhanced Ossified Aura",
		"Piercing Marksman Aura",
		"Enhanced Plaguebound Aura",
		"Point-Blank Piercing Aura",
		"Predator Shooter Aura",
		"Protected Aura",
	]:
		_assert_aura_channel(name, AURA_1B_LEGACY)


func test_aura_slice_1c_channels() -> void:
	for name in [
		"Protection Feat Aura",
		"Psychotic Boost Aura",
		"Quick Shot Aura",
		"Raider Boost Aura",
		"Ranged Slayer Aura",
		"Rapid Advance Aura",
		"Enhanced Rapid Blink Aura",
		"Ravage Aura",
		"Reanimation Aura",
		"Reckless Piercing Aura",
		"Rending in Melee Aura",
		"Enhanced Royal Warrior Aura",
		"Safety Gear Boost Aura",
		"Savage Boost Aura",
		"Enhanced Scrapper Aura",
		"Screened Aura",
		"Enhanced Scurry Aura",
		"Shadow Operative Boost Aura",
		"Enhanced Shadowborn Aura",
		"Speed Feat Aura",
		"Strider Aura",
		"Enhanced Sturdy Aura",
		"Swift Aura",
		"Enhanced Targeting Visor Aura",
		"Teleport Aura",
		"Tenacious Boost Aura",
		"Enhanced Vale Oath Aura",
		"Versatile Attack Aura",
		"Versatile Reach Aura",
		"Enhanced Vinci Tech Aura",
		"Enhanced Warbound Aura",
		"Enhanced Warden Aura",
		"Enhanced Wave-Step Aura",
		"Enhanced Wild Veil Aura",
	]:
		_assert_aura_channel(name, AURA_1C_LEGACY)


func test_piercing_fighter_aura_channels() -> void:
	_assert_aura_channel("Piercing Fighter Aura")


func test_piercing_shooter_aura_channels() -> void:
	_assert_aura_channel("Piercing Shooter Aura")


func test_registry_primitive_gaps_match_the_explicit_allow_list() -> void:
	RulesRegistry.reset_cache()
	var allowed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://test/fixtures/rules_registry_open.json"))
	var found := {}
	for system in RulesRegistry.SYSTEMS:
		var data := RulesRegistry.map_for(system)
		assert_bool(data.is_empty()).is_false()
		var sections: Array = [data.get("common", {})] + data.get("factions", {}).values()
		for section in sections:
			for name in section:
				var primitive: Variant = section[name].get("primitive")
				if not primitive is String or primitive.is_empty():
					found[name] = true
	assert_array(found.keys()).contains_exactly_in_any_order(allowed.keys())

## D-PROOF 15.09. — the editing-marker half of the same walk: no registry
## NAME may carry an editing marker (the "Sniper REMOVE" defect shipped in
## all five maps until today's delete; the fixture keeps only real rules).
func test_no_registry_name_carries_an_editing_marker() -> void:
	RulesRegistry.reset_cache()
	for system in RulesRegistry.SYSTEMS:
		var data := RulesRegistry.map_for(system)
		var sections: Array = [data.get("common", {})] + data.get("factions", {}).values()
		for section in sections:
			for name in section:
				assert_str(name).not_contains("REMOVE")


func test_expanded_roster_rule_hashes_are_unchanged(
		do_skip := OS.get_environment("NML_AURA_ROSTER_ROOT").is_empty(),
		skip_reason := "NML_AURA_ROSTER_ROOT supplies the private roster pools (maintainer-side; CI runs the public fixture test below)") -> void:
	for pool in AURA_BASELINES:
		var report := AuraSnapshot.capture(self, OS.get_environment("NML_AURA_ROSTER_ROOT").path_join(pool))
		var expected: Array = AURA_BASELINES[pool]
		assert_int(int(report.get("lists", 0))).is_equal(expected[0])
		assert_int(int(report.get("units", 0))).is_equal(expected[1])
		assert_str(str(report.get("sha256", ""))).override_failure_message("%s expanded rules drifted" % pool).is_equal(expected[2])

## The aura expansion on a PUBLIC fixture (two invented rosters, rule NAMES only), so CI really runs the production
## import -> hero attachment -> aura expansion path; the private pools above stay a maintainer-side extra.
const AURA_FIXTURE_DIR := "res://test/fixtures/aura_roster"
const AURA_FIXTURE_BASELINE := [2, 6, "8cdf91c87e71b7e3f88717f6eab532bae92fc6cdb6da63ef49cf4583e4881807"]


func test_aura_expansion_on_the_public_fixture_is_unchanged() -> void:
	# From EPOCH_73_V36 a modelled "Aura Channel" hands its grants verbatim; below it the strip-" Aura" read applies.
	assert_int(AiActRecorder.rules_epoch).is_greater_equal(AiActRecorder.EPOCH_73_V36)
	var report := AuraSnapshot.capture(self, AURA_FIXTURE_DIR)
	assert_int(int(report.get("lists", 0))).override_failure_message("fixture rosters did not import").is_equal(AURA_FIXTURE_BASELINE[0])
	assert_int(int(report.get("units", 0))).is_equal(AURA_FIXTURE_BASELINE[1])
	var units := {}   # "<roster file>/<selection id>" -> the row
	for roster in report["rows"]:
		for u in roster["units"]:
			units["%s/%s" % [roster["roster"], u["selection"]]] = u
	# The joined hero's auras reach the host and the hero himself; a rated aura keeps its rating; an unmodelled
	# one falls back to the stripped name; a rule the host owns already is not listed as granted.
	var squad: Dictionary = units["fixture_gf_list.json/fx-gf-squad"]
	var got_rules: Array = []
	got_rules.assign(squad["rules"])
	got_rules.sort()
	assert_array(got_rules).is_equal(["Anti-Cover", "Fearless", "Nonesuch", "Ravage(+1)"])
	var got_squad_aura: Array = []
	got_squad_aura.assign(squad["aura_granted"])
	got_squad_aura.sort()
	assert_array(got_squad_aura).is_equal(["Nonesuch", "Ravage(+1)"])
	var captain: Dictionary = units["fixture_gf_list.json/fx-gf-captain"]
	var got_captain_aura: Array = []
	got_captain_aura.assign(captain["aura_granted"])
	got_captain_aura.sort()
	assert_array(got_captain_aura).is_equal(["Anti-Cover", "Nonesuch", "Ravage(+1)"])
	# A lone hero grants only himself; a unit with no aura carrier gains nothing.
	var got_scout_aura: Array = []
	got_scout_aura.assign(units["fixture_gf_list.json/fx-gf-scout"]["aura_granted"])
	got_scout_aura.sort()
	assert_array(got_scout_aura).is_equal(["Counter in Melee"])
	assert_array(units["fixture_gf_list.json/fx-gf-plain"]["aura_granted"]).is_empty()
	# The second system: its own roster, its own grants.
	var got_guard_aura: Array = []
	got_guard_aura.assign(units["fixture_aof_list.json/fx-aof-guard"]["aura_granted"])
	got_guard_aura.sort()
	assert_array(got_guard_aura).is_equal(["Ravage(+1)", "Steadfast"])
	var sha := str(report.get("sha256", ""))
	assert_str(sha).override_failure_message("fixture expanded rules drifted (now %s) - re-pin only after reading the rows" % sha).is_equal(AURA_FIXTURE_BASELINE[2])


## Solo-AI wave 5 — RulesRegistry: the system-scoped mechanics-map loader (assets/solo/
## rules_mechanics_<system>.json, hand-maintained in the repo). Proves the HARD
## invariant (lookup by (system, faction, name) with a common fallback — never name-only across
## systems), the system-scoped parameter divergences, the derived modeled/decision token sets, and
## the committed maps' text-hygiene (no OPR rule bodies in the public repo).


func _unit_with(rules: Array, system: String = "", faction: String = "", defense: int = 4) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "t_%d" % rules.size()
	u.unit_properties = {"player_id": 2, "name": "T", "quality": 4, "defense": defense,
		"special_rules": rules}
	if not system.is_empty():
		u.unit_properties["game_system"] = system
	if not faction.is_empty():
		u.unit_properties["faction_folder"] = faction
	var m := ModelInstance.new()
	m.is_alive = true
	u.models.append(m)
	return u


func test_all_five_system_maps_load() -> void:
	for s in RulesRegistry.SYSTEMS:
		var m := RulesRegistry.map_for(str(s))
		assert_bool(m.is_empty()).override_failure_message("map missing for %s" % s).is_false()
		assert_bool((m.get("common", {}) as Dictionary).is_empty()).is_false()
		assert_bool((m.get("modeled", []) as Array).is_empty()).is_false()


func test_lookup_falls_back_from_faction_to_common() -> void:
	# "AP" is a core rule: not in the faction section → resolved via the system's common section.
	var entry := RulesRegistry.lookup("gf", "human_defense_force", "AP")
	assert_str(str(entry.get("primitive", ""))).is_equal("AP")
	# A faction-level rule resolves from the faction's own section.
	var shred := RulesRegistry.lookup("gf", "alien_hives", "Shred")
	assert_str(str(shred.get("primitive", ""))).is_equal("Shred")
	# Unknown rules yield an empty entry (callers use their fallbacks).
	assert_bool(RulesRegistry.lookup("gf", "alien_hives", "No Such Rule").is_empty()).is_true()


func test_3_6_renamed_rules_folders_resolve_the_same_rule_set() -> void:
	# The rules 3.6 rename (test/v36/dat_02_test.gd RENAMED): rules_mechanics_<system>.json
	# keys only the 3.6 folder, so an old-folder unit resolved ZERO faction rules. The
	# shared SpellsRegistry.FACTION_ALIASES table resolves the same-system book on the table.
	var rows := [
		["gf", "wormhole_daemons_of_change", "daemons_of_change"],
		["gf", "wormhole_daemons_of_lust", "daemons_of_lust"],
		["gf", "wormhole_daemons_of_plague", "daemons_of_plague"],
		["gf", "wormhole_daemons_of_war", "daemons_of_war"],
		["gf", "saurian_starhost", "saurian_starhosts", "Bounding"],
		["aof", "rift_daemons_of_change", "daemons_of_change"],
		["aof", "rift_daemons_of_lust", "daemons_of_lust"],
		["aof", "rift_daemons_of_plague", "daemons_of_plague"],
		["aof", "rift_daemons_of_war", "daemons_of_war"],
		["gff", "daemons_of_change", "wormhole_daemons_of_change"],
		["gff", "daemons_of_lust", "wormhole_daemons_of_lust"],
		["gff", "daemons_of_plague", "wormhole_daemons_of_plague"],
		["gff", "daemons_of_war", "wormhole_daemons_of_war"],
		["gff", "saurian_starhosts", "saurian_starhost", "Bounding"],
		["aofs", "daemons_of_change", "rift_daemons_of_change"],
		["aofs", "daemons_of_lust", "rift_daemons_of_lust"],
		["aofs", "daemons_of_plague", "rift_daemons_of_plague"],
		["aofs", "daemons_of_war", "rift_daemons_of_war"],
		["aofr", "daemons_of_change", "rift_daemons_of_change"],
		["aofr", "daemons_of_lust", "rift_daemons_of_lust"],
		["aofr", "daemons_of_plague", "rift_daemons_of_plague"],
		["aofr", "daemons_of_war", "rift_daemons_of_war"],
	]
	RulesRegistry.reset_cache()
	for row in rows:
		var probe := str(row[3]) if row.size() > 3 else "Ambush Aura"
		var alias_entry := RulesRegistry.lookup(str(row[0]), str(row[1]), probe)
		var canonical_entry := RulesRegistry.lookup(str(row[0]), str(row[2]), probe)
		assert_bool(canonical_entry.is_empty()) \
			.override_failure_message("%s/%s has no committed faction section" % [row[0], row[2]]).is_false()
		assert_dict(alias_entry) \
			.override_failure_message("%s/%s must resolve %s" % [row[0], row[1], row[2]]) \
			.is_equal(canonical_entry)
	RulesRegistry.reset_cache()


func test_system_scoping_banner_and_musician_params_diverge() -> void:
	# THE cross-system divergence proof (wave-5 gate 4): the full-scale games (GF / AoF / AoF
	# Regiments) grant Banner/Musician to the bearer's UNIT; the skirmish-scale games (GFF / AoF
	# Skirmish) rewrite them to "bearer + up to 2 picked friendly units" in the 3.6 books (3.5 said
	# three picks). Same rule NAME — different parameters per system, so a name-only lookup would
	# be WRONG.
	for s in ["gf", "aof", "aofr"]:
		assert_str(str(RulesRegistry.param(str(s), "", "Banner", "scope", ""))).is_equal("unit")
		assert_str(str(RulesRegistry.param(str(s), "", "Musician", "scope", ""))).is_equal("unit")
		assert_int(int(RulesRegistry.param(str(s), "", "Banner", "picked_units", 0))).is_equal(0)
	for s in ["gff", "aofs"]:
		assert_str(str(RulesRegistry.param(str(s), "", "Banner", "scope", ""))).is_equal("picked")
		assert_str(str(RulesRegistry.param(str(s), "", "Musician", "scope", ""))).is_equal("picked")
	# gff and aofs are both ported to the 3.6 two-pick scope (3.5 said three).
	for s in ["gff", "aofs"]:
		assert_int(int(RulesRegistry.param(str(s), "", "Banner", "picked_units", 0))).is_equal(2)
		assert_int(int(RulesRegistry.param(str(s), "", "Musician", "picked_units", 0))).is_equal(2)
	# The bonus itself is identical everywhere (+1) — only the scope diverges.
	for s in RulesRegistry.SYSTEMS:
		assert_int(int(RulesRegistry.param(str(s), "", "Banner", "morale_bonus", 0))).is_equal(1)


func test_modeled_tokens_are_system_scoped() -> void:
	# Royal Legion (Mummified Undead) is an AoF-family army-book rule: modeled in aof — and since
	# the coverage wave, gf carries the PRIMITIVE too (Highborn aliases it in rules 3.6), so the token
	# appears there as well. System scoping still holds at LOOKUP level (per (system, faction, name)).
	assert_bool(RulesRegistry.modeled_tokens("aof").has("Royal Legion")).is_true()
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Royal Legion")).is_true()   # via the Highborn alias
	assert_bool(RulesRegistry.lookup("gf", "battle_brothers", "Royal Legion").is_empty()).is_true()
	# The shared core primitives are modeled everywhere, incl. the wave-5 set.
	for s in RulesRegistry.SYSTEMS:
		var tokens := RulesRegistry.modeled_tokens(str(s))
		for t in ["AP", "Tough", "Shred", "Indirect", "Banner", "Musician", "Sergeant", "Limited", "Armor"]:
			assert_bool(tokens.has(t)).override_failure_message("%s missing in %s" % [t, s]).is_true()
		assert_bool(RulesRegistry.decision_tokens(str(s)).has("Indirect")).is_true()


func test_param_returns_fallback_when_absent() -> void:
	assert_int(int(RulesRegistry.param("gf", "", "AP", "no_such_param", 42))).is_equal(42)
	assert_int(int(RulesRegistry.param("gf", "", "No Such Rule", "x", 7))).is_equal(7)
	# Unknown system slugs normalize to the default system instead of crashing.
	assert_str(RulesRegistry.normalize_system("bogus")).is_equal(RulesRegistry.DEFAULT_SYSTEM)
	assert_str(RulesRegistry.normalize_system("AOFS ")).is_equal("aofs")


func test_unit_addressing_reads_import_properties() -> void:
	var u := _unit_with(["Banner"], "gff", "human_empire")
	assert_str(RulesRegistry.system_of_unit(u)).is_equal("gff")
	assert_str(RulesRegistry.faction_of_unit(u)).is_equal("human_empire")
	# The unit-addressed param resolves under ITS system: gff Banner = the picked-units variant.
	assert_str(str(RulesRegistry.unit_param(u, "Banner", "scope", ""))).is_equal("picked")
	# A unit without import metadata falls back to the default system, not a crash.
	var bare := _unit_with(["Banner"])
	assert_str(RulesRegistry.system_of_unit(bare)).is_equal(RulesRegistry.DEFAULT_SYSTEM)
	assert_str(str(RulesRegistry.unit_param(bare, "Banner", "scope", ""))).is_equal("unit")


func test_unit_rule_active_is_system_scoped() -> void:
	# Banner is a core rule → active in every system for a bearer.
	assert_bool(RulesRegistry.unit_rule_active(_unit_with(["Banner"], "gf"), "Banner")).is_true()
	# Royal Legion: active for the AoF book that fields it, NOT for a gf unit (no gf book has it).
	assert_bool(RulesRegistry.unit_rule_active(_unit_with(["Royal Legion"], "aof", "mummified_undead"), "Royal Legion")).is_true()
	assert_bool(RulesRegistry.unit_rule_active(_unit_with(["Royal Legion"], "gf", "human_defense_force"), "Royal Legion")).is_false()
	# Not carrying the rule at all → inactive, whatever the map says.
	assert_bool(RulesRegistry.unit_rule_active(_unit_with([], "gf"), "Banner")).is_false()


func test_committed_maps_carry_no_rule_texts() -> void:
	# Public-repo IP guard (maintainer-ruled): the maps are DERIVED mechanics — rule names + our own
	# primitive/param encoding. No entry may carry a text-ish key, and no param string may be prose.
	var forbidden := ["official_text", "text", "description", "reason", "citation", "_license"]
	for s in RulesRegistry.SYSTEMS:
		var m := RulesRegistry.map_for(str(s))
		var sections: Array = [m.get("common", {})]
		for fmap in (m.get("factions", {}) as Dictionary).values():
			sections.append(fmap)
		for section in sections:
			for rule_name in (section as Dictionary):
				var entry := (section as Dictionary)[rule_name] as Dictionary
				for key in forbidden:
					assert_bool(entry.has(key)).override_failure_message(
						"%s/%s carries forbidden key %s" % [s, rule_name, key]).is_false()
				var params: Dictionary = entry.get("params", {})
				for key in params:
					var pv: Variant = params[key]
					if key == "grants" and entry.get("primitive") == "Aura Channel":
						# A rated aura keeps its rating on the grant ("Ravage(+1)"); compare base names.
						assert_str(RulesRegistry.base_rule_name(str(pv))).is_equal(str(rule_name).trim_suffix(" Aura"))
						continue
					# A carried grant that names a rule of the same section is a name, not prose
					# (rules 3.6 "Enhanced <X>" names run past 24 characters).
					if key == "grants_rule" and (section as Dictionary).has(str(pv)):
						continue
					if pv is String:
						assert_bool((pv as String).length() <= 24 and not (pv as String).contains(". ")) \
							.override_failure_message("prose-like param in %s/%s: %s" % [s, rule_name, pv]).is_true()


func test_regen_and_fearless_params_match_the_wave14_constants() -> void:
	# The byte-identical seam: where wave-1..4 dice math now READS the map, the data must equal the
	# constants it replaced (Regeneration 5+, Self-Repair 6+, Fearless 4+, Royal Legion +4").
	assert_int(int(RulesRegistry.param("gf", "", "Regeneration", "ignore_target", 0))).is_equal(5)
	assert_int(int(RulesRegistry.param("gf", "robot_legions", "Self-Repair", "ignore_target", 0))).is_equal(6)
	assert_int(int(RulesRegistry.param("gf", "", "Fearless", "recover_target", 0))).is_equal(4)
	assert_int(int(RulesRegistry.param("aof", "mummified_undead", "Royal Legion", "range_bonus_in", 0))).is_equal(4)


func test_resistance_is_regeneration_family_with_spell_threshold() -> void:
	# Wave-5 coverage push (2026-07-17, "primitive families first" grill): Resistance = the Regeneration
	# family — ignore normal wounds on 6+, but SPELL wounds on a far more generous 2+ (official AoF/GF
	# text). This is the thin vertical slice that proves the full data pipeline end-to-end: source
	# registry -> text-free export -> committed map -> lookup. alien_hives is one gf book that fields it.
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Resistance", "ignore_target", 0))).is_equal(6)
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Resistance", "ignore_target_spell", 0))).is_equal(2)
	# Derived-modeled + system-scoped active for a bearer whose book actually fields it.
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Resistance")).is_true()
	assert_bool(RulesRegistry.unit_rule_active(_unit_with(["Resistance"], "gf", "alien_hives"), "Resistance")).is_true()


func test_conditional_ap_family_resolves_target_property_params() -> void:
	# Wave-5 "primitive families first" (2026-07-18): the target-property AP rules each carry their own
	# {ap_bonus, condition, threshold} in the map, all consumed by the core's one conditional_ap_bonus_vs
	# reader. Data-pipeline proof (source -> export -> map) for the conditional-AP family.
	assert_int(int(RulesRegistry.param("gf", "blood_prime_brothers", "Shatter", "ap_bonus", 0))).is_equal(2)
	assert_str(str(RulesRegistry.param("gf", "blood_prime_brothers", "Shatter", "condition", ""))).is_equal("vs_tough_ge")
	assert_int(int(RulesRegistry.param("gf", "custodian_brothers", "Tear", "threshold", 0))).is_equal(9)
	assert_bool(bool(RulesRegistry.param("gf", "blood_prime_brothers", "Melee Slayer", "charge_only", false))).is_true()
	assert_str(str(RulesRegistry.param("gf", "blessed_sisters", "Disintegrate", "condition", ""))).is_equal("vs_armor")
	# Piercing Assault: same reader, charge-gated condition (a reuse case, no new game code).
	assert_str(str(RulesRegistry.param("gf", "blessed_sisters", "Piercing Assault", "condition", ""))).is_equal("on_charge")
	assert_int(int(RulesRegistry.param("gf", "blessed_sisters", "Piercing Assault", "ap_bonus", 0))).is_equal(1)
	# Crack: on-6-to-hit AP bonus (a per-die effect; the Rending/Destructive machinery parametrised).
	assert_int(int(RulesRegistry.param("gf", "high_elf_fleets", "Crack", "on6_ap", 0))).is_equal(2)
	for r in ["Shatter", "Tear", "Melee Slayer", "Disintegrate", "Piercing Assault", "Crack"]:
		assert_bool(RulesRegistry.modeled_tokens("gf").has(r)).override_failure_message("%s not modeled" % r).is_true()
	# Melee Evasion (the melee-only Evasive) is also modeled + system-scoped.
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Melee Evasion")).is_true()
	assert_int(int(RulesRegistry.param("gf", "dark_elf_raiders", "Melee Evasion", "hit_penalty", 0))).is_equal(1)
	# Precise (attacker-side flat +1 to hit).
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Precise")).is_true()
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Precise", "hit_bonus", 0))).is_equal(1)
	# Fortified (defender-side incoming AP reduction).
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Fortified")).is_true()
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Fortified", "incoming_ap_reduction", 0))).is_equal(1)
	# Rapid Rush (quick-win batch: +6" on Rush actions — bands via MovementRangeController).
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Rapid Rush")).is_true()
	assert_int(int(RulesRegistry.param("gf", "battle_brothers", "Rapid Rush", "rush_mod", 0))).is_equal(6)
	# Steadfast (quick-win batch: byte-identical to Battleborn — round-start Shaken recovery on 4+).
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Steadfast")).is_true()
	assert_int(int(RulesRegistry.param("gf", "custodian_brothers", "Steadfast", "recover_target", 0))).is_equal(4)
	# No Retreat (quick-win batch: failed Shaken/Rout test counts as passed, paid in 1-3 self-wounds).
	assert_bool(RulesRegistry.modeled_tokens("gf").has("No Retreat")).is_true()
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "No Retreat", "self_wound_max", 0))).is_equal(3)
	assert_bool(bool(RulesRegistry.param("gf", "alien_hives", "No Retreat", "bypass_regen", false))).is_true()
	# Guarded (quick-win batch: +1 defense when shot/charged from over 9"). GFF prints no such rule —
	# its map must NOT automate it (source-driven scoping, no cross-system bleed).
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Guarded")).is_true()
	assert_int(int(RulesRegistry.param("gf", "blessed_sisters", "Guarded", "defense_bonus", 0))).is_equal(1)
	assert_float(float(RulesRegistry.param("gf", "blessed_sisters", "Guarded", "over_in", 0.0))).is_equal_approx(9.0, 0.001)
	# Coverage wave: gff books alias the Guarded primitive now (Sturdy-family), so the TOKEN is
	# present there too — system scoping keeps holding at lookup level.
	assert_bool(RulesRegistry.modeled_tokens("gff").has("Guarded")).is_true()
	# Shrouding family (denial primitives): -4" shooting range / -2" charge movement, floored at 6" (rules 3.6).
	assert_float(float(RulesRegistry.param("gf", "custodian_brothers", "Ranged Shrouding", "range_penalty_in", 0.0))).is_equal_approx(4.0, 0.001)
	assert_float(float(RulesRegistry.param("gf", "custodian_brothers", "Ranged Shrouding", "floor_in", 0.0))).is_equal_approx(6.0, 0.001)
	assert_float(float(RulesRegistry.param("gf", "battle_brothers", "Melee Shrouding", "move_penalty_in", 0.0))).is_equal_approx(2.0, 0.001)
	for r in ["Ranged Shrouding", "Melee Shrouding"]:
		assert_bool(RulesRegistry.modeled_tokens("gf").has(r)).override_failure_message("%s not modeled" % r).is_true()
	# Data-lag closures: Versatile Attack + Infiltrate ran in code for waves already — the maps now
	# say so (kills their false "not automated — apply manually" notices).
	assert_int(int(RulesRegistry.param("gf", "battle_brothers", "Versatile Attack", "ap_bonus", 0))).is_equal(1)
	assert_float(float(RulesRegistry.param("gf", "battle_brothers", "Versatile Attack", "over_in", 0.0))).is_equal_approx(9.0, 0.001)
	assert_str(str(RulesRegistry.param("gf", "alien_hives", "Infiltrate", "counts_as", ""))).is_equal("Ambush")
	assert_float(float(RulesRegistry.param("gf", "alien_hives", "Infiltrate", "min_enemy_dist_in", 0.0))).is_equal_approx(3.0, 0.001)
	for r in ["Versatile Attack", "Infiltrate"]:
		assert_bool(RulesRegistry.modeled_tokens("gf").has(r)).override_failure_message("%s not modeled" % r).is_true()
	# Grill round 2 cut A: Unpredictable (the generic "when attacking" die — 1-3 AP(+1), 4-6 +1 hit).
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Unpredictable", "ap_bonus", 0))).is_equal(1)
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Unpredictable", "low_roll_max", 0))).is_equal(3)
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Unpredictable")).is_true()
	# Sim-wave finding: an ALIASED rule (Ferocious -> Surge) must be modeled under its own NAME too —
	# the not-automated notice matches unit rule names, so a primitives-only set still printed it.
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Ferocious")).is_true()
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Surge")).is_true()
	# Unpredictable Shooter (autonomous wave): the shooting-only half of the attack die.
	assert_int(int(RulesRegistry.param("gf", "goblin_reclaimers", "Unpredictable Shooter", "ap_bonus", 0))).is_equal(1)
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Unpredictable Shooter")).is_true()
	# Hit & Run halves (after-shoot only / after-melee only).
	assert_str(str(RulesRegistry.param("gf", "custodian_brothers", "Hit & Run Shooter", "after", ""))).is_equal("shoot")
	assert_str(str(RulesRegistry.param("gf", "alien_hives", "Hit & Run Fighter", "after", ""))).is_equal("melee")
	# Range-gated conditional AP (Piercing Hunter / Slayer).
	assert_str(str(RulesRegistry.param("gf", "blessed_sisters", "Piercing Marksman", "condition", ""))).is_equal("ranged_over")
	assert_str(str(RulesRegistry.param("gf", "dao_union", "Slayer", "gate", ""))).is_equal("ranged_over_or_charge")
	# Heavy Impact(X): rated second impact pool at AP(1).
	assert_int(int(RulesRegistry.param("gf", "ratmen_clans", "Heavy Impact", "ap", 0))).is_equal(1)
	# Ravage(X): direct wounds on 6+ during the bearer's melee turn (rated, no save).
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Ravage", "wound_target", 0))).is_equal(6)
	assert_bool(bool(RulesRegistry.param("gf", "alien_hives", "Ravage", "no_save", false))).is_true()
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Ravage")).is_true()
	# Quick Shot: shoot after Rush (decision-level band swap).
	assert_bool(bool(RulesRegistry.param("gf", "goblin_reclaimers", "Quick Shot", "shoot_after_rush", false))).is_true()
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Quick Shot")).is_true()
	# Mend: pre-attack D3 heal on a friendly Tough model within 3".
	assert_float(float(RulesRegistry.param("gf", "battle_brothers", "Mend", "range_in", 0.0))).is_equal_approx(3.0, 0.001)
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Mend")).is_true()
	# Breath Attack: pre-attack 2+ for one Blast(3)/AP(1) hit at 6"/LOS.
	assert_int(int(RulesRegistry.param("gf", "alien_hives", "Breath Attack", "blast", 0))).is_equal(3)
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Breath Attack")).is_true()
	# Repel Ambushers: enemy Ambushers must arrive over 12" away from the bearer's unit.
	assert_float(float(RulesRegistry.param("gf", "human_defense_force", "Repel Ambushers", "min_dist_in", 0.0))).is_equal_approx(12.0, 0.001)
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Repel Ambushers")).is_true()
	# Movement trio (cut C): Bounding / Teleport / Hit & Run.
	assert_float(float(RulesRegistry.param("gf", "eternal_dynasty", "Teleport", "rush_bonus_in", 0.0))).is_equal_approx(6.0, 0.001)
	assert_float(float(RulesRegistry.param("gf", "custodian_brothers", "Hit & Run", "move_in", 0.0))).is_equal_approx(3.0, 0.001)
	for r in ["Bounding", "Teleport", "Hit & Run"]:
		assert_bool(RulesRegistry.modeled_tokens("gf").has(r)).override_failure_message("%s not modeled" % r).is_true()
	# Wahl-effect wave: Versatile Reach (+4" range OR +2" charge) and Versatile Defense (def half
	# played consistently — Guarded machinery; default_mode is data for the future EV switch).
	assert_float(float(RulesRegistry.param("gf", "battle_brothers", "Versatile Reach", "range_bonus_in", 0.0))).is_equal_approx(4.0, 0.001)
	assert_float(float(RulesRegistry.param("gf", "battle_brothers", "Versatile Reach", "charge_bonus_in", 0.0))).is_equal_approx(2.0, 0.001)
	assert_str(str(RulesRegistry.param("gf", "change_disciples", "Versatile Defense", "default_mode", ""))).is_equal("def")
	for r in ["Versatile Reach", "Versatile Defense"]:
		assert_bool(RulesRegistry.modeled_tokens("gf").has(r)).override_failure_message("%s not modeled" % r).is_true()
	# Vanguard: post-deploy 9" placement (pushed toward the enemy side by the AI).
	assert_float(float(RulesRegistry.param("gf", "dark_elf_raiders", "Vanguard", "place_in", 0.0))).is_equal_approx(9.0, 0.001)
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Vanguard")).is_true()


func test_retaliate_modeled_with_rating_params() -> void:
	# Wave 7: Retaliate(X) — "attacker takes X hits per wound taken" (melee-reaktiv).
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Retaliate")).is_true()
	assert_str(str(RulesRegistry.param("gf", "alien_hives", "Retaliate", "hits_per_wound", ""))).is_equal("X")


func test_redeployment_modeled_with_max_units() -> void:
	# Wave 7: Re-Deployment — "remove up to two friendly units ... deploy them again".
	assert_bool(RulesRegistry.modeled_tokens("gf").has("Re-Deployment")).is_true()
	assert_int(int(RulesRegistry.param("gf", "battle_brothers", "Re-Deployment", "max_units", 0))).is_equal(2)


# === Coverage wave (2026-07-23): the generic alias layer ===

func test_rule_rating_parses_and_falls_back() -> void:
	assert_int(RulesRegistry.rule_rating("Retaliate(3)")).is_equal(3)
	assert_int(RulesRegistry.rule_rating("Crossing Attack(2)")).is_equal(2)
	assert_int(RulesRegistry.rule_rating("Fearless", 7)).is_equal(7)
	assert_int(RulesRegistry.rule_rating("Weird(x)", 5)).is_equal(5)


func test_typed_printed_rules_and_grants_keep_their_order_and_rating() -> void:
	var printed: Array[String] = ["Tough(1)", "Piercing Growth(3)"]
	var granted: Array[String] = ["Piercing Growth(9)", "Regenerative Strength"]
	var items: Dictionary[String, Array] = {"first": granted}
	var unit := _unit_with(printed, "gf", "alien_hives")
	unit.unit_properties["item_grants"] = items
	var rows := RulesRegistry.unit_rules_of_primitive(unit, "Growth Markers")
	assert_array(rows.map(func(row: Dictionary) -> Array: return [row.name, row.rating])).is_equal(
		[["Piercing Growth", 3], ["Regenerative Strength", 0]])
	assert_array(printed).is_equal(["Tough(1)", "Piercing Growth(3)"])


func test_unit_rules_of_primitive_resolves_data_aliases() -> void:
	# A synthetic map: "Plaguebound" aliases the Regeneration primitive at 6+; "Courage Aura"
	# aliases Banner. The layer must surface BOTH direct and item-granted rules, once each.
	RulesRegistry.reset_cache()
	RulesRegistry._cache["gf"] = {"factions": {"testfac": {
		"Plaguebound": {"primitive": "Regeneration", "params": {"ignore_target": 6, "all_models": true}},
		"Courage Aura": {"primitive": "Banner", "params": {"morale_bonus": 1}},
		"Fluffword": {"primitive": null},
	}}, "common": {}}
	var u := GameUnit.new()
	u.unit_properties = {"game_system": "gf", "faction_folder": "testfac",
		"special_rules": ["Plaguebound", "Fluffword", "Plaguebound"],
		"item_grants": {"Standard": ["Courage Aura"]}}
	var regen := RulesRegistry.unit_rules_of_primitive(u, "Regeneration")
	assert_int(regen.size()).is_equal(1)   # deduped
	assert_int(int(((regen[0] as Dictionary)["params"] as Dictionary)["ignore_target"])).is_equal(6)
	var banner := RulesRegistry.unit_rules_of_primitive(u, "Banner")
	assert_int(banner.size()).is_equal(1)  # item-granted counts
	RulesRegistry.reset_cache()


func _inject_gf_map(fac: Dictionary) -> void:
	RulesRegistry.reset_cache()
	RulesRegistry._cache["gf"] = {"factions": {"testfac": fac}, "common": {}}


func test_regen_alias_params_flow_from_emitted_maps() -> void:
	# The REAL emitted map must carry the per-rule alias params (exporter precedence fix): a
	# Plaguebound unit regenerates at 6+, never at the Regeneration default 5+.
	RulesRegistry.reset_cache()
	var e := RulesRegistry.lookup("gf", "lust_disciples", "Lustbound")
	assert_str(str(e.get("primitive"))).is_equal("Quick")
	assert_int(int((e.get("params", {}) as Dictionary).get("advance_mod", 0))).is_equal(1)
	var plague := RulesRegistry.lookup("gf", "plague_disciples", "Plaguebound")
	if plague.is_empty():   # faction slug probe — the rule lives in several chaos books
		for fac in ["plague_disciples", "wormhole_daemons_of_plague", "havoc_brothers"]:
			plague = RulesRegistry.lookup("gf", fac, "Plaguebound")
			if not plague.is_empty():
				break
	assert_bool(not plague.is_empty()).is_true()
	assert_int(int((plague.get("params", {}) as Dictionary).get("ignore_target", 0))).is_equal(6)
	RulesRegistry.reset_cache()


func test_second_wind_candidate_and_cap() -> void:
	_inject_gf_map({"Inquisitorial Agent": {"primitive": "Second Wind",
		"params": {"uses_per_game": 1, "army_cap_fraction": 3}}})
	var a := GameUnit.new()
	a.unit_id = "a"
	a.unit_properties = {"game_system": "gf", "faction_folder": "testfac", "player_id": 2,
		"special_rules": ["Inquisitorial Agent"], "name": "A", "quality": 4, "defense": 4}
	var m := ModelInstance.new()
	m.is_alive = true
	var n := Node3D.new()
	add_child(n)
	m.node = n
	a.models.append(m)
	a.is_activated = true
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {a.unit_id: a}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var cand := solo.second_wind_candidate()
	assert_object(cand).is_equal(a)                       # activated carrier, unused → candidate
	assert_str(solo.spend_second_wind(a)).is_equal("Inquisitorial Agent")
	assert_bool(a.is_activated).is_false()                # may act again
	assert_bool(a.is_fatigued).is_false()                 # fatigue cleared per text
	a.is_activated = true
	assert_object(solo.second_wind_candidate()).is_null() # once per game — used
	RulesRegistry.reset_cache()


func test_growth_marker_state_math() -> void:
	_inject_gf_map({"Defensive Frenzy": {"primitive": "Growth Markers",
		"params": {"on_kill": true, "max_markers": 2, "defense_per_marker": 1}},
		"Piercing Growth": {"primitive": "Growth Markers",
		"params": {"per_round": true, "max_markers": 4, "ap_per_two": 1}}})
	var u := GameUnit.new()
	u.unit_properties = {"game_system": "gf", "faction_folder": "testfac",
		"special_rules": ["Defensive Frenzy", "Piercing Growth"],
		"growth_defensive_frenzy": 2, "growth_piercing_growth": 3}
	var rules := RulesRegistry.unit_rules_of_primitive(u, "Growth Markers")
	assert_int(rules.size()).is_equal(2)
	RulesRegistry.reset_cache()


func test_shot_modifier_and_stealth_alias_entries_resolve() -> void:
	_inject_gf_map({"Bad Shot": {"primitive": "Shot Modifier", "params": {"hit_bonus": -1}},
		"Machine-Fog": {"primitive": "Stealth", "params": {"hit_penalty": 1, "over_in": 9, "applies_charged": true}}})
	var u := GameUnit.new()
	u.unit_properties = {"game_system": "gf", "faction_folder": "testfac",
		"special_rules": ["Bad Shot", "Machine-Fog"]}
	var st := RulesRegistry.unit_rules_of_primitive(u, "Stealth")
	assert_int(st.size()).is_equal(1)
	assert_bool(bool(((st[0] as Dictionary)["params"] as Dictionary).get("applies_charged", false))).is_true()
	RulesRegistry.reset_cache()


## Resolver wave A (2026-07-24): the 17 planned combat mechanics flipped to automated — the
## EMITTED maps must resolve them with primitive + params intact (real book/faction pairs).
func test_wave_a_flipped_rules_resolve_from_emitted_maps() -> void:
	var cases: Array = [
		["gf", "human_inquisition", "Takedown Shot", "Takedown", "extra_attack_q", 2],
		["gf", "alien_hives", "Takedown Strike", "Takedown", "ap", 2],
		["gf", "orc_marauders", "Rending Mark", "Utility Buff", "vs_target", true],
		["gf", "daemons_of_war", "Fatigue Debuff", "Mind Control", "effect", "fatigue"],
		["gf", "ratmen_clans", "Hazardous", "Hazardous", "ap", 4],
		["gf", "goblin_reclaimers", "Instinctive", "Instinctive", "hit_bonus", 1],
		["gf", "eternal_dynasty", "Vengeance", "Vengeance", "hit_bonus_per_marker", 1],
		["gf", "alien_hives", "Self-Destruct", "Self-Destruct", "trigger", "death_in_melee_or_post_m"],
		["gf", "high_elf_fleets", "Unwieldy", "Unwieldy", "strikes_last", true],
		["aof", "daemons_of_war", "Reckless Piercing", "Reckless Piercing", "roll_target", 2],
		["aof", "war_disciples", "Bloodthirsty Fighter", "Bloodthirsty Fighter", "melee_only", true],
		["aof", "dark_elves", "Retreating Strike", "Ravage", "trigger", "post_melee_move"],
	]
	for c in cases:
		var entry := RulesRegistry.lookup(str(c[0]), str(c[1]), str(c[2]))
		assert_str(str(entry.get("primitive", ""))) \
			.override_failure_message("%s/%s/%s lost its primitive" % [c[0], c[1], c[2]]).is_equal(str(c[3]))
		var params: Dictionary = entry.get("params", {})
		# JSON numbers parse as float — compare with the ".0" stripped so 2 == 2.0.
		assert_str(str(params.get(str(c[4]))).trim_suffix(".0")) \
			.override_failure_message("%s/%s/%s param %s" % [c[0], c[1], c[2], c[4]]).is_equal(str(c[5]).trim_suffix(".0"))


## Wave A: the alias layer resolves the flipped rules through unit_rules_of_primitive (the seam
## every resolver queries) — one book-true unit per family leg.
func test_wave_a_unit_primitive_resolution() -> void:
	var u := _unit_with(["Takedown Strike", "Vengeance", "Unwieldy"], "gf", "alien_hives")
	assert_int(RulesRegistry.unit_rules_of_primitive(u, "Takedown").size()).is_equal(1)
	var v := _unit_with(["Vengeance"], "gf", "eternal_dynasty")
	assert_int(RulesRegistry.unit_rules_of_primitive(v, "Vengeance").size()).is_equal(1)
	var r := _unit_with(["Retreating Strike"], "aof", "dark_elves")
	var rr := RulesRegistry.unit_rules_of_primitive(r, "Ravage")
	assert_int(rr.size()).is_equal(1)
	assert_str(str(((rr[0] as Dictionary).get("params", {}) as Dictionary).get("trigger", ""))).is_equal("post_melee_move")


## Wave 5 — Delayed Action rides the NEW "Pass Turn" primitive (the alternation's pass step;
## Combat Hesitation, GF Advanced v3.5.1 p.41, is the dice-gated sister of the same primitive).
## The rule sits in 21 books across all five game systems with word-identical text, so the emitted
## maps are checked per system, not once: a system that lost the entry would silently drop the rule
## back onto the manual list for a whole game line.
func test_delayed_action_resolves_through_the_pass_turn_primitive() -> void:
	var cases: Array = [
		["gf", "human_inquisition"],
		["gf", "titan_lords"],
		["gff", "city_runners"],
		["aof", "giant_tribes"],
		["aofr", "giant_tribes"],
		["aofs", "hired_guards"],
	]
	for c in cases:
		var entry := RulesRegistry.lookup(str(c[0]), str(c[1]), "Delayed Action")
		assert_str(str(entry.get("primitive", ""))) \
			.override_failure_message("%s/%s lost the Pass Turn primitive" % [c[0], c[1]]).is_equal("Pass Turn")
		var params: Dictionary = entry.get("params", {})
		assert_str(str(params.get("uses_per_round")).trim_suffix(".0")) \
			.override_failure_message("%s/%s: uses_per_round" % [c[0], c[1]]).is_equal("1")
		assert_bool(bool(params.get("requires_opponent_surplus", false))) \
			.override_failure_message("%s/%s: requires_opponent_surplus" % [c[0], c[1]]).is_true()
	# The alias seam every resolver queries, and the modeled/decision sets that stop the battle log
	# from calling the rule manual work.
	var u := _unit_with(["Delayed Action"], "gf", "human_inquisition")
	assert_int(RulesRegistry.unit_rules_of_primitive(u, "Pass Turn").size()).is_equal(1)
	for system in ["gf", "gff", "aof", "aofs", "aofr"]:
		assert_array(RulesRegistry.modeled_tokens(system)) \
			.override_failure_message("%s still lists Delayed Action as manual work" % system) \
			.contains(["Delayed Action", "Pass Turn"])
		assert_array(RulesRegistry.decision_tokens(system)) \
			.override_failure_message("%s does not count the pass as a decision" % system) \
			.contains(["Pass Turn"])
	RulesRegistry.reset_cache()


## v3.5.3 audit (NML-936) — Speed Feat prints TWO different numbers: "+2\" when using Advance
## actions and +4\" when using Rush/Charge actions". The map encoded +2/+2, so the AI threw away
## 2\" every time it spent its once-per-game push (scripts/solo/solo_controller.gd reads
## advance_mod / rush_mod straight from these params). Every carrier of the rule — the plain rule
## and the aura that grants it — must read 2 / 4.
const SPEED_FEAT_ADVANCE_MOD: int = 2
const SPEED_FEAT_RUSH_MOD: int = 4

func test_speed_feat_grants_the_printed_two_and_four_inches() -> void:
	RulesRegistry.reset_cache()
	var checked := 0
	for system in RulesRegistry.SYSTEMS:
		var factions: Dictionary = (RulesRegistry.map_for(str(system)) as Dictionary).get("factions", {})
		for faction in factions.keys():
			var rules: Dictionary = factions[faction]
			for name in rules.keys():
				if not str(name).begins_with("Speed Feat"):
					continue
				var params: Dictionary = (rules[name] as Dictionary).get("params", {})
				if not params.has("rush_mod"):
					continue   # the aura carriers that only expand the pick list carry no numbers
				checked += 1
				assert_int(int(params.get("advance_mod", 0))) \
					.override_failure_message("%s/%s/%s: advance_mod" % [system, faction, name]) \
					.is_equal(SPEED_FEAT_ADVANCE_MOD)
				assert_int(int(params.get("rush_mod", 0))) \
					.override_failure_message("%s/%s/%s: rush_mod (the printed rule says +4\")" % [
						system, faction, name]) \
					.is_equal(SPEED_FEAT_RUSH_MOD)
	# A silent zero would make the loop above pass without asserting anything.
	assert_int(checked).override_failure_message("no Speed Feat entry carries move numbers").is_greater(9)
	RulesRegistry.reset_cache()


## v3.5.3 audit (NML-936) — `book_version` is UPSTREAM PROVENANCE, not our encoding's version: the
## exporter copies each army book's own `versionString` verbatim. Twelve books are still published
## at 3.5.2 upstream, so their entries carry a 3.5.2 stamp even though the mechanics we encode for
## them are identical to their 3.5.3 sibling books (proved below). This test pins that divergence so
## it can never drift silently — and so nobody ever gates a MECHANIC on this field: gate on params.
const LAGGING_BOOKS: Array = [
	["aof", "giant_tribes_change_disciples"], ["aof", "giant_tribes_lust_disciples"],
	["aof", "giant_tribes_plague_disciples"], ["aof", "giant_tribes_war_disciples"],
	["aofr", "giant_tribes_change_disciples"], ["aofr", "giant_tribes_lust_disciples"],
	["aofr", "giant_tribes_plague_disciples"], ["aofr", "giant_tribes_war_disciples"],
	["gf", "titan_lords_change_disciples"], ["gf", "titan_lords_lust_disciples"],
	["gf", "titan_lords_plague_disciples"], ["gf", "titan_lords_war_disciples"],
]

func test_only_the_known_upstream_lagging_books_carry_a_stale_version_stamp() -> void:
	RulesRegistry.reset_cache()
	var expected := {}
	for b in LAGGING_BOOKS:
		expected["%s/%s" % [str((b as Array)[0]), str((b as Array)[1])]] = true
	var found := {}
	for system in RulesRegistry.SYSTEMS:
		var factions: Dictionary = (RulesRegistry.map_for(str(system)) as Dictionary).get("factions", {})
		for faction in factions.keys():
			var rules: Dictionary = factions[faction]
			for name in rules.keys():
				var stamp := str((rules[name] as Dictionary).get("book_version", ""))
				# An entry re-read from a rules 3.6 book carries a 3.6 stamp: current, not lagging.
				if stamp != "3.5.3" and not stamp.begins_with("3.6"):
					found["%s/%s" % [system, faction]] = true
					assert_str(stamp) \
						.override_failure_message("%s/%s/%s: unexpected stamp" % [system, faction, name]) \
						.is_equal("3.5.2")
	assert_array(found.keys()).override_failure_message(
		"the set of books stamped below 3.5.3 changed — re-check the audit before editing this list") \
		.contains_exactly_in_any_order(expected.keys())
	RulesRegistry.reset_cache()


func test_the_lagging_books_encode_the_same_mechanics_as_their_current_siblings() -> void:
	# The stamp lags; the ENCODING does not. Warbound / Warbound Boost is the pair the audit flagged:
	# byte-identical params in the 3.5.2-stamped sub-book and its 3.5.3 parent book.
	RulesRegistry.reset_cache()
	var pairs: Array = [
		["aof", "giant_tribes_war_disciples", "war_disciples"],
		["aofr", "giant_tribes_war_disciples", "war_disciples"],
		["gf", "titan_lords_war_disciples", "war_disciples"],
	]
	for p in pairs:
		for rule_name in ["Warbound", "Enhanced Warbound"]:
			var lagging := RulesRegistry.lookup(str((p as Array)[0]), str((p as Array)[1]), rule_name)
			var current := RulesRegistry.lookup(str((p as Array)[0]), str((p as Array)[2]), rule_name)
			assert_str(str(lagging.get("primitive", ""))) \
				.override_failure_message("%s/%s/%s: primitive" % [p[0], p[1], rule_name]) \
				.is_equal(str(current.get("primitive", "")))
			assert_str(JSON.stringify(lagging.get("params", {}))) \
				.override_failure_message("%s/%s/%s: params drifted from the 3.5.3 sibling" % [
					p[0], p[1], rule_name]) \
				.is_equal(JSON.stringify(current.get("params", {})))
	RulesRegistry.reset_cache()


## EPOCH_109_SKIRMISH_SHOT_MODS: a catalogue row with `since_epoch` answers only from that recorder epoch on (the core's
## `Entry::since_epoch`). RED: `_live` returning true -> the 108 leg finds the row.
func test_a_since_epoch_row_answers_only_from_its_epoch() -> void:
	var was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 108
	var below := RulesRegistry.lookup("gff", "orc_marauders", "Precision Charge")
	AiActRecorder.rules_epoch = 109
	var from := RulesRegistry.lookup("gff", "orc_marauders", "Precision Charge")
	AiActRecorder.rules_epoch = was
	assert_dict(below).override_failure_message("gff at 108: %s" % [below]).is_empty()
	assert_str(str(from.get("primitive", ""))).override_failure_message("gff at 109: %s" % [from]).is_equal("Shot Modifier")


## EPOCH_110_EDITION_361: a row's `"next"` (its later army-book edition) answers from its own `since_epoch` on, the row
## itself below it (twin of the core's `RulesMap::answer`). RED: `_edition` returning the row -> the 110 leg reads 5.
func test_a_rows_next_edition_answers_only_from_its_epoch() -> void:
	var row := {"primitive": "Bane", "params": {"reroll_save_low": 5},
		"next": {"since_epoch": 110, "primitive": "Bane", "params": {"reroll_save_low": 4}}}
	var was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 109
	var below := RulesRegistry._edition(row)
	AiActRecorder.rules_epoch = 110
	var from := RulesRegistry._edition(row)
	AiActRecorder.rules_epoch = was
	assert_int(int(below["params"]["reroll_save_low"])).override_failure_message("at 109: %s" % [below]).is_equal(5)
	assert_int(int(from["params"]["reroll_save_low"])).override_failure_message("at 110: %s" % [from]).is_equal(4)


func test_book_chain_does_not_repeat_the_startup_check() -> void:
	var source := FileAccess.get_file_as_string("res://scripts/solo/rules_registry.gd")
	var body := source.get_slice("static func book_chain_in(", 1).get_slice("\nstatic func ", 0)
	assert_str(body).contains('call("book_chain_in"')
	assert_bool(body.contains('class_exists("NmlCore")')).is_false()


class ActiveProbe:
	var readings := []

	func printed_rule_active(printed: bool, missing: bool, registered: bool) -> bool:
		readings.append([printed, missing, registered])
		return not printed


func test_split_uses_its_own_book_and_only_falls_back_when_the_map_is_absent() -> void:
	var carrier := _unit_with([{"name": "Split(Hatchlings [3])"}], "gf", "daemons_of_change")
	var other := _unit_with(["Split"], "gf", "human_defense_force")
	var absent := _unit_with(["Split Aura"], "gf", "daemons_of_change")
	RulesRegistry.reset_cache()
	assert_bool(RulesRegistry.unit_rule_active(absent, "Split")).is_false()
	assert_bool(RulesRegistry._cache.has("gf")).is_false()
	assert_bool(RulesRegistry.unit_rule_active(carrier, "Split")).is_true()
	assert_bool(RulesRegistry.unit_rule_active(other, "Split")).is_false()
	assert_bool(RulesRegistry.unit_rule_active(_unit_with(["Split"], "unknown", "human_defense_force"), "Split")).is_false()
	var real := AiEv.core
	var probe := ActiveProbe.new()
	AiEv.core = probe
	var answers := [RulesRegistry.unit_rule_active(absent, "Split"),
		RulesRegistry.unit_rule_active(carrier, "Split"), RulesRegistry.unit_rule_active(other, "Split")]
	RulesRegistry._cache["gf"] = {}
	answers.append(RulesRegistry.unit_rule_active(other, "Split"))
	AiEv.core = real
	assert_bool(RulesRegistry.unit_rule_active(other, "Split")).is_true()
	assert_bool(RulesRegistry.unit_rule_active(absent, "Split")).is_false()
	RulesRegistry.reset_cache()
	assert_array(probe.readings).contains_exactly([[false, false, false], [true, false, true],
		[true, false, false], [true, true, false]])
	assert_array(answers).contains_exactly([true, false, false, false])


func test_aofr_counter_brace_parry_are_gated_at_their_pending_epochs() -> void:
	var saved := AiActRecorder.rules_epoch
	RulesRegistry.reset_cache()
	AiActRecorder.rules_epoch = 210
	assert_dict(RulesRegistry.lookup("aofr", "", "Brace")).is_empty()
	assert_dict(RulesRegistry.lookup("aofr", "", "Parry")).is_empty()
	assert_dict(RulesRegistry.lookup("aofr", "", "Counter").get("params", {})).is_equal(
		{"strikes_first": true, "impact_reduction_per_model": 1.0})
	AiActRecorder.rules_epoch = 211
	assert_dict(RulesRegistry.lookup("aofr", "", "Brace").get("params", {})).is_equal(
		{"rating": "X", "front_rows": 2.0, "front_only": true, "not_fatigued": true})
	assert_dict(RulesRegistry.lookup("aofr", "", "Parry")).is_empty()
	AiActRecorder.rules_epoch = 212
	assert_dict(RulesRegistry.lookup("aofr", "", "Parry").get("params", {})).is_equal(
		{"rating": "X", "front_only": true})
	AiActRecorder.rules_epoch = 215
	assert_dict(RulesRegistry.lookup("aofr", "", "Counter").get("params", {})).is_equal(
		{"strikes_first": true, "impact_reduction_per_model": 1.0})
	AiActRecorder.rules_epoch = 216
	assert_dict(RulesRegistry.lookup("aofr", "", "Counter").get("params", {})).is_equal(
		{"strikes_first": true})
	AiActRecorder.rules_epoch = saved
