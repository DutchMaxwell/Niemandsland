extends GdUnitTestSuite
## E2E — the solo "apply it manually" notes must not send a player to do by hand what the table
## already does (release week 25.09.2026, docpass report section 8).
##
## Driven on the real main.tscn: the real _solo_log_unmodeled_rules (the once-per-rule note) and the
## real _solo_modeled_rules_for (the list both the note and the handoff inventory read).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const NOTE_TAIL := "is not automated in solo — apply it manually"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main._solo_unmodeled_logged = {}


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(system: String, faction: String, rules: Array, item_grants: Dictionary = {}) -> GameUnit:
	var u := GameUnit.new()
	u.unit_properties = {"name": "Test Unit", "game_system": system, "faction_folder": faction,
		"special_rules": rules, "item_grants": item_grants}
	return u


## The rule names the battle log told the player to apply by hand.
func _noted_rules() -> Array:
	var out: Array = []
	for e in _main.battle_log.entries():
		var t := str((e as Dictionary)["text"])
		if t.ends_with(NOTE_TAIL):
			out.append(t.get_slice(char(34), 1))   # the rule name sits between the first pair of double quotes
	return out


# === Fix 1: the modeled list is the registry, not a lagging hand export ===

## Brutal (Surge), Courageous (Banner) and Vicious (Bane) resolve on the table through their
## primitives, but were missing from the committed GF `modeled` list — so the game told the player
## to apply them manually.
func test_registry_resolved_gf_rules_get_no_manual_note() -> void:
	var carriers := {"orc_marauders": "Brutal", "alien_hives": "Courageous", "jackals": "Vicious"}
	for faction in carriers:
		var rule_name := str(carriers[faction])
		assert_bool(RulesRegistry.has_primitive("gf", str(faction), rule_name)) \
			.override_failure_message("fixture drift: %s no longer has a primitive in gf/%s" % [rule_name, faction]) \
			.is_true()
		_main._solo_log_unmodeled_rules(_unit("gf", str(faction), [rule_name]))
	assert_array(_noted_rules()) \
		.override_failure_message("the table resolves these rules, yet the log says 'apply manually': %s" % [_noted_rules()]) \
		.is_empty()


## One map section (of a faction, or the common one for faction ""): every name the registry gives a
## primitive there that the modeled list of such a unit lacks.
func _collect_unmodeled(system: String, faction: String, section: Dictionary, missing: Array) -> void:
	var modeled: Array = _main._solo_modeled_rules_for(_unit(system, faction, []))
	for rule_name in section:
		if RulesRegistry.has_primitive(system, faction, str(rule_name)) and not modeled.has(rule_name):
			missing.append("%s/%s: %s" % [system, faction, rule_name])


## The invariant, for every system map: every rule name the registry gives a primitive (for the
## faction of the unit or the common section of its system) is in the list the note reads.
func test_modeled_list_covers_every_registry_name_with_a_primitive() -> void:
	var missing: Array = []
	for system in RulesRegistry.SYSTEMS:
		var m: Dictionary = RulesRegistry.map_for(str(system))
		_collect_unmodeled(str(system), "", m.get("common", {}), missing)
		var factions: Dictionary = m.get("factions", {})
		for faction in factions:
			_collect_unmodeled(str(system), str(faction), factions[faction], missing)
	assert_array(missing) \
		.override_failure_message("%d registry names with a primitive are not in the modeled list, e.g. %s" % [
			missing.size(), missing.slice(0, 12)]) \
		.is_empty()


## A 3.6 renamed folder resolves through SpellsRegistry.FACTION_ALIASES. The modeled list must
## follow that alias too, or the note sends the player to apply by hand a rule the table resolves.
func test_renamed_folders_get_their_faction_rules_in_the_modeled_list() -> void:
	var cases := [
		["gf", "wormhole_daemons_of_war", "Purge"],
		["aof", "rift_daemons_of_war", "Purge"],
		["gff", "daemons_of_war", "Purge"],
		["aofs", "daemons_of_plague", "Decimate"],
	]
	for c in cases:
		var system := str(c[0])
		var folder := str(c[1])
		var rule_name := str(c[2])
		assert_bool(RulesRegistry.has_primitive(system, folder, rule_name)) \
			.override_failure_message("fixture drift: %s/%s has no primitive for %s" % [
				system, folder, rule_name]) \
			.is_true()
		var modeled: Array = SoloHarness.modeled_rules_for(_main, _unit(system, folder, []))
		assert_bool(modeled.has(rule_name)) \
			.override_failure_message("%s/%s: %s missing from the modeled list" % [
				system, folder, rule_name]) \
			.is_true()
		SoloHarness.log_unmodeled_rules(_main, _unit(system, folder, [rule_name]))
	assert_array(_noted_rules()) \
		.override_failure_message("aliased faction rules the table resolves were logged as manual: %s" % [
			_noted_rules()]) \
		.is_empty()


# === Fix 2: an Army Forge ITEM is not a rule ===

## The Guardians of the bundled tutorial board carry the item "Teleport Jetpack (Ambush, Flying, Swift)": the
## import keeps the item NAME in special_rules next to the rules it grants, and maps it in
## unit_properties.item_grants. The note said "Jetpacks is not automated" although all three
## granted rules resolve.
func test_item_name_jetpacks_gets_no_manual_note() -> void:
	var board: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/tutorial/tutorial_board.nml"))
	var props: Dictionary = {}
	for gu in (board as Dictionary)["game_units"]:
		var p: Dictionary = (gu as Dictionary).get("unit_properties", {})
		if (p.get("item_grants", {}) as Dictionary).has("Teleport Jetpack"):
			props = p
	assert_bool(props.is_empty()).override_failure_message("fixture drift: no Teleport Jetpack unit on the tutorial board").is_false()
	if props.is_empty():
		return
	assert_array(props["special_rules"]).contains(["Teleport Jetpack"])
	var u := GameUnit.new()
	u.unit_properties = props.duplicate(true)
	_main._solo_log_unmodeled_rules(u)
	assert_array(_noted_rules()) \
		.override_failure_message("an item name reached the manual note: %s" % [_noted_rules()]) \
		.not_contains(["Teleport Jetpack"])


## The item is replaced by what it grants: a granted rule the table does NOT resolve is still named —
## by its own name, never by the item container.
func test_an_item_surfaces_its_unresolved_granted_rule_not_its_name() -> void:
	_main._solo_log_unmodeled_rules(_unit("gf", "robot_legions", ["Made-Up Kit"], {"Made-Up Kit": ["Made-Up Rule"]}))
	assert_array(_noted_rules()).contains(["Made-Up Rule"])
	assert_array(_noted_rules()).not_contains(["Made-Up Kit"])


## An upgrade item whose content holds only a weapon is a weapon container, not a rule; its name
## must not reach the manual-rule note.
func test_weapon_only_item_name_gets_no_manual_note() -> void:
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	var parsed := api._parse_tts_unit({
		"name": "Herald of Lust", "size": 1, "quality": 3, "defense": 3,
		"rules": [{"name": "Hero"}],
		"loadout": [
			{"name": "Song of Banishment", "type": "ArmyBookItem", "count": 1,
				"content": [{"name": "Storm of Lust", "type": "ArmyBookWeapon", "range": 15, "attacks": 3,
					"specialRules": [{"name": "Limited", "type": "ArmyBookRule"}]}]},
		],
	})
	var unit := _unit("gf", "daemons_of_lust", parsed.special_rules, parsed.item_grants)
	SoloHarness.log_unmodeled_rules(_main, unit)
	assert_array(_noted_rules()).not_contains(["Song of Banishment"])


# === Fix 4: the spell note only for spells the table cannot apply ===

const SPELL_NOTE_HEAD := "Note: spell effects other than damage are not auto-applied"


func _spell_notes() -> Array:
	var out: Array = []
	for e in _main.battle_log.entries():
		var t := str((e as Dictionary)["text"])
		if t.begins_with(SPELL_NOTE_HEAD):
			out.append(t.get_slice(char(34), 1))
	return out


## The committed GF spell data of one spell (human_defense_force carries Calculated Foresight).
static func _spell_effect(faction: String, spell_name: String) -> Dictionary:
	var m: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/solo/spells_mechanics_gf.json"))
	for s in ((m as Dictionary)["factions"][faction] as Dictionary)["spells"]:
		if str((s as Dictionary).get("name", "")) == spell_name:
			return (s as Dictionary)["effect"]
	return {}


## Calculated Foresight grants Relentless (a mechanical record the attack sites read), yet the log
## told the player to apply it by hand — the note tested the token library, which
## _solo_place_spell_tokens fills on the fly right after the note.
func test_a_spell_that_grants_a_rule_gets_no_manual_note() -> void:
	var effect := _spell_effect("human_defense_force", "Calculated Foresight")
	assert_str(str(effect.get("grants_rule", ""))).override_failure_message("fixture drift: %s" % [effect]).is_equal("Relentless")
	_main._solo_announce_spell_effect(_unit("gf", "human_defense_force", []), "Calculated Foresight", effect,
		[_unit("gf", "orc_marauders", [])])
	assert_array(_spell_notes()) \
		.override_failure_message("the table applies Calculated Foresight, yet the log says 'apply manually'") \
		.not_contains(["Calculated Foresight"])


## The control: a spell with neither a modifier nor a granted rule is still named for manual play.
func test_a_spell_without_mechanical_data_keeps_the_manual_note() -> void:
	_main._solo_announce_spell_effect(_unit("gf", "human_defense_force", []), "Made-Up Hex", {"kind": "buff"},
		[_unit("gf", "orc_marauders", [])])
	assert_array(_spell_notes()).contains(["Made-Up Hex"])


# === Fix 3: exact names, never a prefix (NML-1112) ===

## "Fearsome Made-Up Rule" is no rule of any book, but it STARTS with the modeled token "Fear": a
## prefix match counts it as automated and the player never hears about it. The rated form of a
## real rule ("Fear(2)") must still count as modeled.
func test_a_name_that_only_starts_with_a_modeled_token_is_noted() -> void:
	assert_bool(_main._solo_modeled_rules_for(_unit("gf", "", [])).has("Fear")).is_true()
	_main._solo_log_unmodeled_rules(_unit("gf", "", ["Fearsome Made-Up Rule", "Fear(2)"]))
	assert_array(_noted_rules()) \
		.override_failure_message("a prefix match hid an unknown rule: %s" % [_noted_rules()]) \
		.contains(["Fearsome Made-Up Rule"])
	assert_array(_noted_rules()).not_contains(["Fear"])
