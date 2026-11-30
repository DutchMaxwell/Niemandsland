extends GdUnitTestSuite
## W1.6c (0.3.15, rules 3.6): batch 3 of the Boost -> Enhanced rename (D-ENH, no alias). Rules 3.6
## books print "Enhanced <X>" where 3.5 books printed "<X> Boost" ("Enhanced <X> Aura" and
## "Enhanced <X> Buff" for the carried forms). The gf and aof maps resolve each 3.6 name to the same
## primitive and params the 3.5 entry had, a carried form hands out the 3.6 base name, and the 3.5
## name is gone from the map. Every case reads the real maps through RulesRegistry.

## DAT-12b-fix spells over_in 0 (no distance condition) on the Enhanced entries it touches.
## The batch's 3.6 names next to the 3.5 names they replace.
const RENAMED := {
	"Enhanced Hive Bond": "Hive Bond Boost",
	"Enhanced Hive Bond Aura": "Hive Bond Boost Aura",
	"Enhanced Hold the Line": "Hold the Line Boost",
	"Enhanced Hold the Line Aura": "Hold the Line Boost Aura",
	"Enhanced Hold the Line Buff": "Hold the Line Boost Buff",
	"Enhanced Infected": "Infected Boost",
	"Enhanced Infected Aura": "Infected Boost Aura",
	"Enhanced Lucky": "Lucky Boost",
	"Enhanced Lucky Aura": "Lucky Boost Aura",
	"Enhanced Lustbound": "Lustbound Boost",
	"Enhanced Lustbound Aura": "Lustbound Boost Aura",
	"Enhanced Machine-Fog": "Machine-Fog Boost",
	"Enhanced Machine-Fog Aura": "Machine-Fog Boost Aura",
}

## [system, faction, 3.6 name, primitive, params] - the params the 3.5 entry carries today, with a
## carried form's grant spelled with the 3.6 base name. JSON numbers read back as floats.
const CASES := [
	["gf", "machine_cults", "Enhanced Machine-Fog", "Evasive", {"hit_penalty": 1.0}],
	["gf", "infected_colonies", "Enhanced Infected", "Shred",
		{"upgrades": "Infected", "extra_wound_per_save_one": 1.0, "save_fail_max": 2.0}],
	["gf", "alien_hives", "Enhanced Hive Bond", "Banner", {"morale_bonus": 2.0, "trigger": "combat"}],
	["aof", "halflings", "Enhanced Lucky", "Surge", {"upgrades": "Lucky", "over_in": 0.0}],
	["aof", "human_empire", "Enhanced Hold the Line Buff", "Utility Buff",
		{"grants_rule": "Enhanced Hold the Line", "target": "friendly", "max_targets": 1.0,
		"range_in": 12.0, "once": true}],
]


func before_test() -> void:
	RulesRegistry.reset_cache()


func test_the_3_6_names_resolve_to_the_primitive_and_params_of_their_3_5_boost() -> void:
	# Checks the 3.6.0 data of a row that carries a 3.6.1 `next` (read from epoch 110, pinned in the Rust edition tests): epoch 109.
	var was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 109
	for c: Array in CASES:
		var entry := RulesRegistry.lookup(c[0], c[1], c[2])
		assert_str(str(entry.get("primitive", ""))).override_failure_message(
			"%s %s: '%s' does not resolve to %s" % [c[0], c[1], c[2], c[3]]).is_equal(c[3])
		assert_dict(entry.get("params", {})).override_failure_message(
			"%s %s: '%s' params differ from its 3.5 entry: %s" % [c[0], c[1], c[2], entry]).is_equal(c[4])
		assert_dict(RulesRegistry.lookup(c[0], c[1], RENAMED[c[2]])).override_failure_message(
			"%s %s: the 3.5 name '%s' still resolves (no alias)" % [c[0], c[1], RENAMED[c[2]]]).is_empty()
	AiActRecorder.rules_epoch = was


## No faction entry, carried grant or modeled token of the gf / aof maps still names a batch 3.5 name.
func test_no_batch_3_5_name_is_left_in_the_gf_and_aof_maps() -> void:
	for system: String in ["gf", "aof"]:
		var m := RulesRegistry.map_for(system)
		var left: Array = []
		for token: Variant in m.get("modeled", []):
			if RENAMED.values().has(str(token)):
				left.append("modeled: %s" % token)
		for faction: String in m.get("factions", {}):
			var fmap: Dictionary = m["factions"][faction]
			for rule: String in fmap:
				var params: Dictionary = (fmap[rule] as Dictionary).get("params", {})
				for named: String in [rule, str(params.get("grants", "")), str(params.get("grants_rule", ""))]:
					if RENAMED.values().has(named):
						left.append("%s/%s: %s" % [faction, rule, named])
		assert_array(left).override_failure_message(
			"%s map still names batch 3.5 names: %s" % [system, left]).is_empty()


## Each 3.6 name the code now reads is a modeled token of the maps that field it.
func test_the_3_6_names_are_modeled_tokens() -> void:
	var gf := RulesRegistry.modeled_tokens("gf")
	var aof := RulesRegistry.modeled_tokens("aof")
	for token: String in ["Enhanced Hive Bond Aura", "Enhanced Infected", "Enhanced Machine-Fog"]:
		assert_bool(gf.has(token)).override_failure_message("gf does not model '%s'" % token).is_true()
	for token: String in ["Enhanced Hold the Line Buff", "Enhanced Lucky Aura", "Enhanced Lustbound"]:
		assert_bool(aof.has(token)).override_failure_message("aof does not model '%s'" % token).is_true()


## The spell maps hand out the 3.6 names too: a gf / aof spell that granted a batch 3.5 name now
## grants its 3.6 name, and that name resolves in the caster's own faction of the live (epoch 73)
## rules map, so the granted upgrade works when the spell lands. No spell grants a 3.5 name.
func test_a_spell_granting_a_renamed_upgrade_resolves_its_3_6_name_at_epoch_73() -> void:
	SpellsRegistry.reset_cache()
	assert_int(AiActRecorder.rules_epoch).is_greater_equal(AiActRecorder.EPOCH_73_V36)
	var picks := [["gf", "machine_cults", "Shrouding Incense", "Enhanced Machine-Fog"],
		["aof", "halflings", "Luck of the Ancients", "Enhanced Lucky"]]
	for pick: Array in picks:
		var effect: Variant = SpellsRegistry.entry_for(pick[0], pick[1], pick[2]).get("effect")
		var grant := str((effect as Dictionary).get("grants_rule", "")) if effect is Dictionary else ""
		assert_str(grant).override_failure_message(
			"%s %s '%s' grants '%s'" % [pick[0], pick[1], pick[2], grant]).is_equal(pick[3])
	var granted := 0
	for system: String in ["gf", "aof"]:
		var factions: Dictionary = SpellsRegistry.map_for(system).get("factions", {})
		for faction: String in factions:
			for sp: Variant in (factions[faction] as Dictionary).get("spells", []):
				var eff: Variant = (sp as Dictionary).get("effect")
				var grant := str((eff as Dictionary).get("grants_rule", "")) if eff is Dictionary else ""
				assert_bool(RENAMED.values().has(grant)).override_failure_message(
					"%s %s: a spell still grants the 3.5 name '%s'" % [system, faction, grant]).is_false()
				if RENAMED.has(grant):
					granted += 1
					assert_bool(RulesRegistry.lookup(system, faction, grant).is_empty()).override_failure_message(
						"%s %s: the granted '%s' does not resolve" % [system, faction, grant]).is_false()
	assert_int(granted).override_failure_message("no spell grants a batch 3.6 name").is_equal(12)
