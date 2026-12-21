extends GdUnitTestSuite
## E2E: the solo "not automated - apply it manually" note must not name a rule that a carried aura grants when the
## table and the core play that aura's entry. A player who follows such a note applies the bonus a second time
## (Firefight: Bravery from Bravery Aura, +1 morale twice).
##
## Real: main.tscn, the import's aura pass (OPRArmyManager.expand_auras_of -> NmlCore.ev_aura_grants), the
## mechanics maps, the real note (_solo_log_unmodeled_rules, through the SoloHarness facade) and its modeled list.
## Constructed: only the units (system, faction folder, rule list).
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const NOTE_TAIL := "is not automated in solo — apply it manually"
## Faction-name pairs where a map "<X> Aura" entry grants a name that misses the modeled list, per system: the
## denominator of the count test (84 pairs at the live epoch; from EPOCH_189_SKIRMISH_AURA_RECIPIENTS the skirmish rows
## that reach their picked units model 1 gff and 3 aofs names more). A change to a map or to the aura read moves it on
## purpose; update it then.
## Not counted here: the Utility Buff entries that grant a rule to an ENEMY at play time; see ENEMY_GRANT_PAIRS.
const GRANTED_PAIRS := {"gf": 18, "gff": 40, "aof": 6, "aofs": 20}
## The same count for the map Utility Buff entries that grant a rule to an ENEMY and whose grant lands on the target as a
## live "<rule> (spell)": 13 Dangerous Terrain Debuff + 3 Difficult Terrain Debuff pairs. The 2 Increased Shooting Range
## Marks are attackers-side records that put no rule on their target, so no note can name them.
const ENEMY_GRANT_PAIRS := {"gf": 7, "gff": 1, "aof": 7, "aofs": 1}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A unit as the import leaves it: its own rules, then the aura pass's grants.
func _unit(system: String, faction: String, rules: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_properties = {"name": "Test Unit", "game_system": system, "faction_folder": faction,
		"special_rules": rules.duplicate()}
	OPRArmyManager.expand_auras_of([u], {u: u})
	return u


## The names the note told the player to apply by hand for `u` alone (a fresh once-per-session memory).
func _noted(u: GameUnit) -> Array:
	SoloHarness.clear_unmodeled_notes(_main)
	var before: int = _main.battle_log.entries().size()
	SoloHarness.log_unmodeled_rules(_main, u)
	var out: Array = []
	for e in _main.battle_log.entries().slice(before):
		var t := str((e as Dictionary)["text"])
		if t.ends_with(NOTE_TAIL):
			out.append(t.get_slice(char(34), 1))   # the rule name sits between the first pair of double quotes
	return out


func _modeled(u: GameUnit, rule_name: String) -> bool:
	for known in SoloHarness.modeled_rules_for(_main, u):
		if GameUnit.rule_name_matches(rule_name, str(known)):
			return true
	return false


@warning_ignore('unused_parameter')
func test_a_firefight_bravery_aura_gets_no_bravery_note(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var u := _unit("gff", "battle_brothers", ["Bravery Aura"])
	assert_array(u.get_special_rules()).override_failure_message("the aura pass granted no Bravery: %s" % [
		u.get_special_rules()]).contains(["Bravery"])
	assert_bool(_modeled(u, "Bravery")).override_failure_message("fixture drift: bare Bravery is modeled now").is_false()
	assert_array(_noted(u)).override_failure_message("the core plays Bravery Aura, yet the log says to apply Bravery " +
		"by hand: %s" % [_noted(u)]).not_contains(["Bravery"])


## The check can still fail: a rule nothing plays keeps its note, also beside a modeled aura.
@warning_ignore('unused_parameter')
func test_a_truly_unmodeled_rule_keeps_its_note(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var planted := "Planted Unplayed Rule"
	var u := _unit("gff", "battle_brothers", ["Bravery Aura", planted])
	assert_array(_noted(u)).override_failure_message("the planted rule lost its note").contains([planted])


## Every faction-name pair of the four maps where a map aura entry grants a name the modeled list lacks: the pairs are
## counted per system (the denominator), and none of them gets the note.
@warning_ignore('unused_parameter')
func test_no_aura_granted_name_gets_the_note_in_any_system(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var counts := {}
	var noted: Array = []
	for system: String in GRANTED_PAIRS:
		var m: Dictionary = RulesRegistry.map_for(system)
		var factions: Dictionary = m.get("factions", {})
		var pairs := {}
		for faction: String in factions:
			var carriers: Array = (m.get("common", {}) as Dictionary).keys() + (factions[faction] as Dictionary).keys()
			for carrier in carriers:
				if not str(carrier).ends_with(" Aura"):
					continue
				var u := _unit(system, faction, [str(carrier)])
				var said := _noted(u)
				for g in u.unit_properties.get("aura_granted", []):
					var gname := RulesRegistry.base_rule_name(str(g))
					if _modeled(u, gname) or pairs.has("%s|%s" % [faction, gname]):
						continue
					pairs["%s|%s" % [faction, gname]] = true
					if said.has(gname):
						noted.append("%s/%s: %s (from %s)" % [system, faction, gname, carrier])
		counts[system] = pairs.size()
	assert_dict(counts).override_failure_message("the denominator moved: %s" % [counts]).is_equal(GRANTED_PAIRS)
	assert_array(noted).override_failure_message("%d aura-granted names still get the note: %s" % [
		noted.size(), noted]).is_empty()


## A unit a skirmish aura picked, at `epoch`: what the note tells the player to apply by hand.
func _noted_recipient_at(system: String, faction: String, grant: String, epoch: int) -> Array:
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var said := _noted(_unit(system, faction, [grant]))
	AiActRecorder.rules_epoch = before   # statics leak across gdUnit tests: restore
	return said


## A picked unit's "<X> (aura)" grant (the bearer's unit and up to two picked units get X): from the pending epoch the
## core plays it through the bearer's own aura row and says so (NmlCore.picked_aura_grant_read), so the note goes
## silent there; below it the recipient played nothing and the note stays true. Rapid Charge is listed as modeled, so
## its note was silent while nothing played: silent at both epochs, and from the epoch it is played.
@warning_ignore('unused_parameter')
func test_a_picked_aura_recipient_is_noted_only_below_the_recipient_epoch(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var e := 189   # EPOCH_189_SKIRMISH_AURA_RECIPIENTS (core/nml-core/src/acts.rs)
	for x in ["Bravery", "Courage"]:
		assert_array(_noted_recipient_at("gff", "battle_brothers", x + " (aura)", e - 1)).override_failure_message(
			"below the epoch the core plays no picked %s, so the note must stay" % x).contains([x])
		assert_array(_noted_recipient_at("gff", "battle_brothers", x + " (aura)", e)).override_failure_message(
			"from the epoch the core plays the picked %s, yet the log says to apply it by hand" % x).not_contains([x])
	for epoch in [e - 1, e]:
		assert_array(_noted_recipient_at("gff", "alien_hives", "Rapid Charge (aura)", epoch)).not_contains(["Rapid Charge"])
	assert_str(str(CoreActivation.rules_core().picked_aura_grant_read("gff", "alien_hives", "Rapid Charge (aura)", e))) \
		.override_failure_message("the core reads the picked Rapid Charge through its aura row").is_equal("Rapid Charge Aura")


## A picked unit of an aura the core plays under the bare name (the Firefight "Indirect when Shooting" row comes with the
## same epoch, and a live map row counts as modeled): noted below the epoch, where nothing played it, silent from it.
@warning_ignore('unused_parameter')
func test_a_picked_grant_played_by_its_bare_row_is_noted_only_below_the_epoch(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var e := 189   # EPOCH_189_SKIRMISH_AURA_RECIPIENTS (core/nml-core/src/acts.rs)
	var x := "Indirect when Shooting"
	assert_array(_noted_recipient_at("gff", "wormhole_daemons_of_change", x + " (aura)", e - 1)).override_failure_message(
		"below the epoch nothing plays the picked %s, so the note must stay" % x).contains([x])
	assert_array(_noted_recipient_at("gff", "wormhole_daemons_of_change", x + " (aura)", e)).override_failure_message(
		"from the epoch the core plays the picked %s, yet the log says to apply it by hand" % x).not_contains([x])


## A map Utility Buff entry's record as the table lays it on its target (`_solo_utility_record`'s shape).
func _utility_effect(params: Dictionary) -> Dictionary:
	return {"modifier": {}, "grants_rule": str(params.get("grants_rule", "")), "scope": str(params.get("scope", "")),
		"beneficiary": str(params.get("beneficiary", "")), "duration": "once" if bool(params.get("once", true)) else "round"}


## AoF: Skirmish, Trade Federations' Dangerous Terrain Debuff on a Halflings unit (seen in release testing): the
## core plays the granted Dangerous Terrain on the recipient (its dangerous terrain test), so no note.
@warning_ignore('unused_parameter')
func test_a_debuff_granted_dangerous_terrain_gets_no_note(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var entry: Dictionary = RulesRegistry.map_for("aofs")["factions"]["trade_federations"]["Dangerous Terrain Debuff"]
	var foe := _unit("aofs", "halflings", ["Slow"])
	SoloHarness.record_spell_mod(_main, foe, "Dangerous Terrain Debuff", _utility_effect(entry["params"]))
	assert_array(foe.get_special_rules()).override_failure_message("the debuff granted nothing: %s" % [
		foe.get_special_rules()]).contains(["Dangerous Terrain (spell)"])
	assert_array(_noted(foe)).override_failure_message("the core plays the granted Dangerous Terrain, yet the log " +
		"says to apply it by hand").not_contains(["Dangerous Terrain"])


## The check can still fail: a live grant the core does not ask by name keeps its note.
@warning_ignore('unused_parameter')
func test_a_live_grant_the_core_does_not_ask_keeps_its_note(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var foe := _unit("aofs", "halflings", ["Slow"])
	SoloHarness.record_spell_mod(_main, foe, "Planted Debuff", _utility_effect({"grants_rule": "Planted Unplayed Rule"}))
	assert_array(_noted(foe)).override_failure_message("the planted grant lost its note").contains(["Planted Unplayed Rule"])


## Every map Utility Buff entry that hands an ENEMY a rule, in all four systems: the grants that land on the target
## and miss its modeled list are counted (the denominator), and none of them gets the note.
@warning_ignore('unused_parameter')
func test_no_enemy_debuff_grant_the_core_plays_gets_the_note(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var counts := {}
	var noted: Array = []
	for system: String in GRANTED_PAIRS:
		var factions: Dictionary = RulesRegistry.map_for(system).get("factions", {})
		var pairs := 0
		for faction: String in factions:
			for entry_name: String in factions[faction]:
				var e: Variant = factions[faction][entry_name]
				var params: Dictionary = (e as Dictionary).get("params", {}) if e is Dictionary else {}
				if str((e as Dictionary).get("primitive", "")) != "Utility Buff" or str(params.get("target", "")) != "enemy" \
						or str(params.get("grants_rule", "")).is_empty():
					continue
				var foe := _unit(system, faction, [])
				SoloHarness.record_spell_mod(_main, foe, entry_name, _utility_effect(params))
				var gname := RulesRegistry.base_rule_name(str(params["grants_rule"]))
				if not foe.get_special_rules().has(str(params["grants_rule"]) + " (spell)") or _modeled(foe, gname):
					continue
				pairs += 1
				if _noted(foe).has(gname):
					noted.append("%s/%s: %s (from %s)" % [system, faction, gname, entry_name])
		counts[system] = pairs
	assert_dict(counts).override_failure_message("the denominator moved: %s" % [counts]).is_equal(ENEMY_GRANT_PAIRS)
	assert_array(noted).override_failure_message("%d debuff-granted names the core plays still get the note: %s" % [
		noted.size(), noted]).is_empty()
