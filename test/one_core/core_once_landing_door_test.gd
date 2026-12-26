extends GdUnitTestSuite
## One real AI activation per seed. The core places the record before the attack and reports each spent Mark.
## Check both the battle log and the records left on the table after the result lands.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const DICE := "user://once_landing_dice"
const SLICE := "user://deny_without_utility_buff_beat.json"
const SEEDS := 5
## [rule, system, faction folder]: the first (system, faction) whose map fields the rule.
const NAMES := [["Furious Buff", "gf", "alien_hives"], ["Shred Mark", "gf", "custodian_brothers"], ["Slayer Mark", "gf", "elven_jesters"],
	["Indirect Mark", "gf", "robot_legions"], ["Quick Shot Mark", "gf", "daemons_of_lust"], ["Increased Shooting Range Mark", "gf", "eternal_dynasty"]]
## [half gap, friend distance] in inches: a foe 14 in away (the AI advances and shoots) and a foe 7 in away (the AI holds and shoots), the friend close behind.
const PLACEMENTS := [[7.0, 3.0], [3.5, 1.5]]
## A spent Mark names its target. The volley leaves the melee buff active.
# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
const WANT_CONSUMED := {
	"Furious Buff": [],
	"Shred Mark": ["COMBAT|\"Shred Mark\" on Def is consumed (applies once)"],
	"Slayer Mark": ["COMBAT|\"Slayer Mark\" on Def is consumed (applies once)"],
	"Indirect Mark": ["COMBAT|\"Indirect Mark\" on Def is consumed (applies once)"],
	"Quick Shot Mark": ["COMBAT|\"Quick Shot Mark\" on Def is consumed (applies once)"],
	"Increased Shooting Range Mark": ["COMBAT|\"Increased Shooting Range Mark\" on Def is consumed (applies once)"],
}
## No once-record is left behind on any unit after the landing spent it.
# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
const WANT_MODS := {"Att": [], "Def": [], "Friend": []}
## Furious counts only in melee (GF 3.6.1 p. 2, Furious), so the volley leaves a Furious Buff on its unit.
const WANT_FURIOUS := {"Att": ["Furious Buff//once"], "Def": [], "Friend": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	var committed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CoreSlice.DENY_PATH))
	# one-core-beats DOOR-2b (8.1): the beat group left the committed deny file, so the committed slice takes Utility Buff as is.
	var f := FileAccess.open(SLICE, FileAccess.WRITE)
	f.store_string(JSON.stringify(committed))
	f.close()
	CoreSlice.path_override = SLICE
	CoreSlice.reset_cache()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
	CoreActivation.ai_runs = 0
	CoreActivation.ai_refusals = 0


func after_test() -> void:
	CoreActivation.land_late_once = true
	CoreShadow._env = -1
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SLICE))
	RosterSweep.disarm(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _rolls() -> Array:
	AiDiceRecorder.close()
	var path := ProjectSettings.globalize_path(DICE).path_join("dice.jsonl")
	var rolls: Array = []
	if FileAccess.file_exists(path):
		for line in FileAccess.get_file_as_string(path).split("\n", false):
			rolls.append(JSON.parse_string(line))
		DirAccess.remove_absolute(path)
	return rolls


const KEYS := ["piercing_tag_markers", "piercing_tag_source", "piercing_tag_used", "tag_markers", "precision_tag_used", "precision_target_used",
	"utility_buff_round", "reckless_ap_round", "reckless_backfire_round", "reckless_rolled_round", "piercing_spot_round", "spotted_round",
	"mind_control_moved_round", "storm_used_storm_of_war", "mend_round", "breath_round"]


func _digest(units: Array) -> Dictionary:
	var out := {}
	for u in units:
		var gu := u as GameUnit
		var row := {}
		for k in KEYS:
			if gu.unit_properties.has(k):
				row[k] = gu.unit_properties[k]
		var recs: Array = _main._solo_spell_mods.get(gu.get_instance_id(), [])
		row["mods"] = recs.map(func(r: Dictionary) -> String: return "%s/%s/%s" % [r.get("spell", ""), r.get("scope", ""), r.get("duration", "")])
		row["alive"] = gu.get_alive_count()
		row["shaken"] = gu.is_shaken
		row["fatigued"] = gu.is_fatigued
		out[gu.get_name()] = row
	return out


func _probe(sys: String, faction: String, rule: String, seed: int, gap_x: float, friend_rules: Array, friend_dx: float, lent := {}) -> Dictionary:
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": sys, "faction_folder": faction, "rules": [rule]}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -gap_x}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": gap_x, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var units: Array = [att, foe]
	if friend_dx != 0.0:
		var fr := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Friend", "models": 3, "x_in": -gap_x - friend_dx, "rules": friend_rules}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
		units.append(fr)
	for u in units:
		if lent.has(u.get_name()):
			SoloHarness.record_spell_mod(_main, u, "Lent", {"grants_rule": lent[u.get_name()], "duration": "once", "quiet": true})
	var takes := CoreSlice.takes(att)
	_main.seed_tray_rng(seed)
	var runs_before := CoreActivation.ai_runs
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await _main._solo_activate_one_ai()
	_main.battle_log.entry_added.disconnect(tap)
	var rolls := _rolls()
	var out := {"takes": takes, "ran": CoreActivation.ai_runs - runs_before, "lines": lines, "rolls": rolls, "digest": _digest(units)}
	Harness._free_units(_main, units)
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## A roll without its running counters (`act`, `seq` differ between two activations by construction).
func _sig(rolls: Array) -> Array:
	return rolls.map(func(x: Dictionary) -> String: return "%s:%d:%s:%s:%s" % [x.get("roll_kind", "?"), int(x["count"]), str(x["owner"]), str(x.get("leg", "")), str(x["faces"])])


## The units' once-records (name / scope / duration), per unit name.
func _mods(r: Dictionary) -> Dictionary:
	var out := {}
	for u in r["digest"]:
		out[u] = r["digest"][u]["mods"]
	return out


## The table uses the same wording as the core. A second spend would add another line.
func _consumed(r: Dictionary) -> Array:
	return (r["lines"] as Array).filter(func(l: Variant) -> bool: return str(l).contains(" is consumed (applies once)"))


## The core says ACTIVE once when it places a record.
func _active(r: Dictionary, rule: String) -> Array:
	return (r["lines"] as Array).filter(func(l: Variant) -> bool: return str(l).contains(rule + " on ") and str(l).contains(" is ACTIVE"))


## Each Mark is placed once, spent once by the volley and gone after landing. Furious Buff waits for melee.
func test_the_core_places_and_spends_the_beat_record_itself() -> void:
	for row in NAMES:
		var ran := 0
		var unequal: Array = []
		var want: Dictionary = WANT_FURIOUS if row[0] == "Furious Buff" else WANT_MODS
		for placement in PLACEMENTS:
			for s in SEEDS:
				var on := await _probe(row[1], row[2], row[0], s, placement[0], ["Caster(2)"], placement[1])
				ran += int(on["ran"])
				if not bool(on["takes"]):
					unequal.append("seed %d at %s: the slice refuses the bearer" % [s, placement])
				elif _active(on, row[0]).size() != 1:
					unequal.append("seed %d at %s: ACTIVE lines %s, want one" % [s, placement, _active(on, row[0])])
				elif _consumed(on) != WANT_CONSUMED[row[0]]:
					unequal.append("seed %d at %s: spends %s, want %s" % [s, placement, _consumed(on), WANT_CONSUMED[row[0]]])
				elif _mods(on) != want:
					unequal.append("seed %d at %s: records on %s, want %s" % [s, placement, _mods(on), want])
		assert_array(unequal).override_failure_message("%s: %d unequal, e.g. %s" % [row[0], unequal.size(), unequal.slice(0, 2)]).is_empty()
		assert_int(ran).override_failure_message("%s: the door must run the core in every seed" % row[0]).is_equal(SEEDS * PLACEMENTS.size())


## What the AI's volley uses up of a rule lent once, and what it leaves: [case, faction, the shooter's own rule, who carries the
## lent rule before the activation, half gap in inches, the records after it]. The first two rules come from the shooter's own beat.
const LEFT_OR_USED := [
	["Stealth protects its unit, which only shoots", "alien_hives", "Stealth Buff", {}, 4.0, {"Att": ["Stealth Buff//once"], "Def": []}],
	["Regeneration ignores wounds, its unit takes none", "dark_elf_raiders", "Regeneration Buff", {}, 4.0, {"Att": ["Regeneration Buff//once"], "Def": []}],
	["Shielded after the own volley", "battle_brothers", "", {"Att": "Shielded"}, 4.0, {"Att": ["Lent//once"], "Def": []}],
	["Stealth, shot from 8 inches", "alien_hives", "", {"Def": "Stealth"}, 4.0, {"Att": [], "Def": ["Lent//once"]}],
	["Stealth, shot from over 9 inches", "alien_hives", "", {"Def": "Stealth"}, 10.0, {"Att": [], "Def": []}],
	["Grounded Defense in the open", "soul_snatcher_cults", "", {"Def": "Grounded Defense"}, 4.0, {"Att": [], "Def": ["Lent//once"]}],
	["Shielded, shot at", "battle_brothers", "", {"Def": "Shielded"}, 4.0, {"Att": [], "Def": []}],
]


func test_the_ai_volley_leaves_a_lent_rule_it_did_not_use() -> void:
	for row in LEFT_OR_USED:
		var on := await _probe("gf", row[1], row[2], 0, row[4], [], 0.0, row[3])
		var said := "%s: %s\n%s" % [row[0], _mods(on), "\n".join(on["lines"])]
		assert_int(int(on["ran"])).override_failure_message(said).is_equal(1)
		assert_bool((on["lines"] as Array).any(func(l: Variant) -> bool: return str(l).contains("Rifle"))).override_failure_message("no volley: " + said).is_true()
		assert_dict(_mods(on)).override_failure_message(said).is_equal(row[5])


## The shadow (`NML_CORE_SHADOW=1`) captures the same moment a second time through `CoreActivation.capture`: its board must not replace the AI activation's snapshot.
func test_the_landing_holds_with_the_shadow_capture_on() -> void:
	CoreShadow._env = 1
	var on := await _probe("gf", "custodian_brothers", "Shred Mark", 0, 7.0, ["Caster(2)"], 3.0)
	assert_int(int(on["ran"])).is_equal(1)
	assert_dict(_mods(on)).is_equal(WANT_MODS)
	assert_int(_active(on, "Shred Mark").size()).is_equal(1)
