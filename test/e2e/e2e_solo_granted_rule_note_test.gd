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
## denominator of the count test (88 pairs). A change to a map or to the aura read moves it on purpose; update it then.
## Not counted here: the Utility Buff entries that grant a rule to an ENEMY at play time ("Dangerous Terrain Debuff",
## "Difficult Terrain Debuff", "Increased Shooting Range Mark"; 18 pairs) - they reach the target as a live record.
const GRANTED_PAIRS := {"gf": 18, "gff": 41, "aof": 6, "aofs": 23}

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
