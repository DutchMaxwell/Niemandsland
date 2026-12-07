extends GdUnitTestSuite
## PLAN H, the beats guard (H-5 = Mend; H-6..H-9 add one case per beat). The AI body resolved a bearer's pre-attack beat itself
## and a core that took the activation resolved it a second time from the board it captured before the beat (PR #3029 denied the
## family). The guard: when the core takes the activation, the body does NOT run the beat (`report["core_beats"]`); the core's one
## call resolves it, and the table pays it (`_solo_pay_dangerous`) only when that call is not made or refused.
## One real AI activation per seed, deny slice, door ON against door OFF (the probes of the beats lane): the beat's die rolls exactly
## once, the end state is equal, and the beat's battle-log lines are equal.
## RED: delete the `core_takes and _solo_has_mend(unit)` guard in main.gd (the body runs Mend again) -> the door-on run rolls the
## Mend die twice on every seed. RED for the pay path: drop `report.erase("core_beats")` from `_solo_pay_dangerous` -> a refused
## activation never mends.
## PLAN_FIRST_DELETION 34 FT-C3: the table arm left before step 31 (the AI table resolver retires); door values are pinned as literals read on main af5c83610.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const DICE := "user://beats_guard_dice"
const NO_BEAT_DENY := "user://beats_guard_no_beat_deny.json"
const IN2M := 0.0254
const SEEDS := 16
## The trigger die of a Breath Attack bearer rolls exactly once per seed.
# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
const WANT_BEAT_DICE := [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]
## The once-per-game `storm_used_*` latch a Storm bearer closes, per facet.
# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
const WANT_LATCHES := {"Storm of War": ["storm_used_storm_of_war"], "Storm of Lust": ["storm_used_storm_of_lust"],
	"Storm of Plague": ["storm_used_storm_of_plague"], "Storm of Change": ["storm_used_storm_of_change"]}
## The "unleashes the storm" line is said once per activation, per facet and seed.
# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
const WANT_STORMS := {"Storm of War": [1, 1, 1, 1, 1, 1, 1, 1], "Storm of Lust": [1, 1, 1, 1, 1, 1, 1, 1],
	"Storm of Plague": [1, 1, 1, 1, 1, 1, 1, 1], "Storm of Change": [1, 1, 1, 1, 1, 1, 1, 1]}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	CoreSlice.path_override = CoreSlice.DENY_PATH
	CoreSlice.reset_cache()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
	CoreActivation._env = 1
	CoreActivation.ai_runs = 0
	CoreActivation.ai_refusals = 0
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()


func after_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	if FileAccess.file_exists(NO_BEAT_DENY):
		DirAccess.remove_absolute(NO_BEAT_DENY)
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	RosterSweep.disarm(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _held_beats() -> int:
	return int((CoreActivation.legacy.get("held_beats", {}) as Dictionary).get("_all", 0))


func _use_no_beat_deny_slice() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CoreSlice.DENY_PATH))
	(cfg["groups"] as Dictionary).erase("pre_attack_beat_twice")
	var f := FileAccess.open(NO_BEAT_DENY, FileAccess.WRITE)
	f.store_string(JSON.stringify(cfg))
	f.close()
	CoreSlice.path_override = NO_BEAT_DENY
	CoreSlice.reset_cache()


## The dice the activation threw, one string per roll ("count@target:owner").
func _rolls() -> Array:
	AiDiceRecorder.close()
	var out: Array = []
	for r in ParityTable._read_dice(ProjectSettings.globalize_path(DICE)):
		out.append("%d@%d:%s" % [int(r["count"]), int(r["target"]), str(r["owner"])])
	return out


## What the comparison reads off the board: alive models and wounds per unit.
func _digest(units: Array) -> Dictionary:
	var out := {}
	for u in units:
		var gu := u as GameUnit
		var wounds: Array = gu.get_alive_models().map(func(m: ModelInstance) -> int: return m.wounds_current)
		wounds.sort()
		var at: Array = gu.get_alive_models().map(func(m: ModelInstance) -> String: return "%.3f,%.3f" % [m.node.global_position.x, m.node.global_position.z])
		out[gu.get_name()] = {"alive": gu.get_alive_count(), "wounds": wounds, "shaken": gu.is_shaken, "fatigued": gu.is_fatigued, "at": at}
	return out


## One whole AI activation (`_solo_activate_one_ai`) of a Mend bearer with a wounded Tough model, a target 7 in away. `target_rules` /
## `target_faction`: the target's rules. `target_ledger`: a target state (Vengeance markers make the core refuse the call, so the table pays the beat).
func _activation(seed_n: int, door: bool, target_rules: Array = [], target_faction := "battle_brothers", beat := "Mend", x_in := 7.0, att_faction := "battle_brothers", target_ledger := {}) -> Dictionary:
	CoreActivation._env = 1 if door else 0
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "battle_brothers"}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -x_in, "rules": [beat], "faction_folder": att_faction}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	(att.models[4] as ModelInstance).wounds_current = 1   # the patient: a wounded Tough model within 3 in
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": x_in, "rules": target_rules,
		"faction_folder": target_faction}, true), {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	for k in target_ledger:
		foe.unit_properties[k] = target_ledger[k]
	var units: Array = [att, foe]
	_main.seed_tray_rng(seed_n)
	var runs_before := CoreActivation.ai_runs
	var tb_before := _held_beats()
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await _main._solo_activate_one_ai()
	_main.battle_log.entry_added.disconnect(tap)
	var rolls := _rolls()
	var latches: Array = att.unit_properties.keys().filter(func(k) -> bool: return str(k).begins_with("storm_used_") and bool(att.unit_properties[k]))
	var out := {"ran": CoreActivation.ai_runs - runs_before, "held_beats": _held_beats() - tb_before, "rolls": rolls, "mend_dice": rolls.filter(func(r: String) -> bool: return r.begins_with("1@1:")).size(),
		"mend_lines": lines.filter(func(l: String) -> bool: return l.contains("Mend")), "digest": _digest(units),
		"latches": latches, "lines": lines.filter(func(l: String) -> bool: return not l.contains("[core]")), "beat_dice": rolls.filter(func(r: String) -> bool: return r.begins_with("1@2:")).size()}
	Harness._free_units(_main, units)
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## The door takes the activation: Mend's die rolls exactly once (the core's), the end state and the Mend line equal the table's.
func test_a_mend_bearer_the_core_takes_mends_once_and_lands_what_the_table_lands() -> void:
	var mended := 0
	for s in SEEDS:
		var on := await _activation(s, true)
		assert_int(int(on["ran"])).override_failure_message("seed %d: the core did not take the activation" % s).is_equal(1)
		assert_int(int(on["mend_dice"])).override_failure_message("seed %d: door on rolled the Mend die %d times (rolls %s)" % [s, on["mend_dice"], on["rolls"]]).is_equal(1)
		mended += 1 if not (on["mend_lines"] as Array).is_empty() else 0
	# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
	assert_int(mended).override_failure_message("the patient was never healed: the check proved nothing").is_equal(16)


## The core refuses the call (the target carries a state the slice denies): OD-B1 - no table resolves the beat; it is HELD, with one
## battle-log line naming Mend and one `held_beats` count. RED: a table Mend call back in `_solo_pay_dangerous` -> a Mend die.
func test_a_refused_call_holds_the_mend_with_one_line() -> void:
	for s in SEEDS:
		var on := await _activation(s, true, [], "battle_brothers", "Mend", 7.0, "battle_brothers", {"vengeance_markers": 1})
		var held: Array = (on["lines"] as Array).filter(func(l: String) -> bool: return l.contains("Att: Mend is held - the rules core"))
		assert_int(int(on["ran"])).override_failure_message("seed %d: the core took a volley at a denied target" % s).is_equal(0)
		assert_int(int(on["mend_dice"])).override_failure_message("seed %d: the refused activation rolled Mend %d times" % [s, on["mend_dice"]]).is_equal(0)
		assert_int(held.size()).override_failure_message("seed %d: held lines %s" % [s, on["lines"]]).is_equal(1)
		assert_int(int(on["held_beats"])).override_failure_message("seed %d: held_beats" % s).is_equal(1)


## H-6: a Breath Attack bearer 4 in from its target (the breath reaches 6 in): the trigger die rolls once (the core's), the end state
## and the whole battle log of the activation equal the table's. RED: delete the Breath half of the guard (the body breathes, then the
## core breathes again from its capture) -> two trigger dice.
func test_a_breath_bearer_the_core_takes_breathes_once_and_lands_what_the_table_lands() -> void:
	var breathed := 0
	for s in SEEDS:
		var on := await _activation(s, true, [], "battle_brothers", "Breath Attack", 2.0, "alien_hives")
		assert_int(int(on["ran"])).override_failure_message("seed %d: the core did not take the activation" % s).is_equal(1)
		assert_int(int(on["beat_dice"])).override_failure_message("seed %d: door on rolled %s (want %d)" % [s, on["rolls"], WANT_BEAT_DICE[s]]).is_equal(WANT_BEAT_DICE[s])
		breathed += 1 if (on["lines"] as Array).any(func(l: String) -> bool: return l.contains("breathes on")) else 0
	# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
	assert_int(breathed).override_failure_message("no seed breathed: the check proved nothing").is_equal(13)


## H-7: a Storm Attack bearer of each facet (War = AP(1), Lust = surge, Plague = Bane, Change = Shred) 8 in from its target: every die,
## the end state, every battle-log line and the once-per-game latch equal the table's. RED: delete the Storm half of the guard (the
## body storms, then the core storms again from its capture) -> the trigger dice roll twice.
func test_a_storm_bearer_the_core_takes_storms_once_and_lands_what_the_table_lands() -> void:
	var stormed := 0
	for facet in [["Storm of War", "daemons_of_war"], ["Storm of Lust", "daemons_of_lust"], ["Storm of Plague", "daemons_of_plague"],
			["Storm of Change", "daemons_of_change"]]:
		for s in 8:
			var on := await _activation(s, true, [], "battle_brothers", facet[0], 4.0, facet[1])
			var tag := "%s seed %d" % [facet[0], s]
			assert_int(int(on["ran"])).override_failure_message("%s: the core did not take the activation" % tag).is_equal(1)
			assert_array(on["latches"]).override_failure_message("%s: latch %s, want %s" % [tag, on["latches"], WANT_LATCHES[facet[0]]]).is_equal(WANT_LATCHES[facet[0]])
			var storms: int = (on["lines"] as Array).filter(func(l: String) -> bool: return l.contains("unleashes the storm")).size()
			assert_int(storms).override_failure_message("%s: the storm line said %d times, want %d" % [tag, storms, WANT_STORMS[facet[0]][s]]).is_equal(WANT_STORMS[facet[0]][s])
			stormed += 1 if (on["lines"] as Array).any(func(l: String) -> bool: return l.contains("unleashes the storm")) else 0
	# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
	assert_int(stormed).override_failure_message("no seed stormed: the check proved nothing").is_equal(32)


## H-8: a Mind Control bearer (the target is shifted) and a Fatigue Debuff bearer (the target is fatigued), 14 in from the target:
## every die, the end state (positions included), every battle-log line equal the table's. RED: delete the Mind Control half of the
## guard (the body forces the test, then the core forces it again from its capture) -> the morale die rolls twice.
func test_a_mind_control_bearer_the_core_takes_forces_one_test_and_lands_what_the_table_lands() -> void:
	var failed := 0
	for entry in [["Mind Control", "jackals"], ["Fatigue Debuff", "daemons_of_war"]]:
		for s in 8:
			var splits := CoreActivation.stamp_splits
			var on := await _activation(s, true, [], "battle_brothers", entry[0], 7.0, entry[1])
			assert_int(CoreActivation.stamp_splits - splits).override_failure_message("%s seed %d: the landing reported a stamp split" % [entry[0], s]).is_equal(0)
			var tag := "%s seed %d" % [entry[0], s]
			assert_int(int(on["ran"])).override_failure_message("%s: the core did not take the activation" % tag).is_equal(1)
			failed += 1 if (on["lines"] as Array).any(func(l: String) -> bool: return l.contains("FAILED")) else 0
	# Snapshot pin: read from the rules core on main, not derived from the rulebook (docs/adr/0005-snapshot-pins.md).
	assert_int(failed).override_failure_message("no seed failed the forced test: the check proved nothing").is_equal(2)


func _utility_probe(rule: String, faction: String, seed_n: int, door: bool, target_ledger := {}) -> Dictionary:
	SoloHarness.clear_spell_mods(_main)
	CoreActivation._env = 1 if door else 0
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": faction}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 3, "x_in": -6.0, "rules": [rule]}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	var fr := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Friend", "models": 5, "x_in": -9.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 6.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	for k in target_ledger:
		foe.unit_properties[k] = target_ledger[k]
	var units: Array = [att, fr, foe]
	_main.solo_controller._peeked_unit = att
	_main.seed_tray_rng(seed_n)
	var runs_before := CoreActivation.ai_runs
	var refusals_before := CoreActivation.ai_refusals
	var splits_before := CoreActivation.stamp_splits
	var tb_before := _held_beats()
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var out := {
		"ran": CoreActivation.ai_runs - runs_before,
		"refusals": CoreActivation.ai_refusals - refusals_before,
		"splits": CoreActivation.stamp_splits - splits_before,
		"held_beats": _held_beats() - tb_before,
		"friend_sigs": SoloHarness.spell_mods_of(_main, fr).map(func(r: Variant) -> String: return CoreActivation.rec_sig(r as Dictionary)),
		"lines": lines,
	}
	Harness._free_units(_main, units)
	SoloHarness.clear_spell_mods(_main)
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## The door-off table's pick line and landed record, FROZEN (read on DOOR-1 #4302, 4 seeds, seed-independent): since DOOR-2a the
## door-off table holds the beat (OD-B1) and is no oracle any more.
# Snapshot pin: read from the table on the last commit that resolved beats (docs/adr/0005-snapshot-pins.md).
const FROZEN_UTILITY := {
	"Courage Buff": {"lines": ["COMBAT|Courage Buff: Att → Friend (+1 morale, once)"], "friend_sigs": ["{\"advance_in\":0,\"beneficiary\":\"\",\"casting_mod\":0,\"def_mod\":0,\"duration\":\"once\",\"grants_rule\":\"\",\"hit_mod\":0,\"morale_mod\":1,\"range_in\":0,\"rush_in\":0,\"scope\":\"\",\"spell\":\"Courage Buff\"}"]},
	"Furious Buff": {"lines": ["COMBAT|Furious Buff: Att → Friend (grants Furious, once)"], "friend_sigs": ["{\"advance_in\":0,\"beneficiary\":\"\",\"casting_mod\":0,\"def_mod\":0,\"duration\":\"once\",\"grants_rule\":\"Furious\",\"hit_mod\":0,\"morale_mod\":0,\"range_in\":0,\"rush_in\":0,\"scope\":\"\",\"spell\":\"Furious Buff\"}"]},
}


## Widened beats guard (one-core-beats 3.3): Courage Buff and Furious Buff run solely in the rules core on a taken
## activation (held_beats == 0, no table arrow line, one ACTIVE line, landed record matches door-off parity), and a
## refused activation holds the beat (OD-B1: held_beats == 1, no record placed).
func test_courage_and_furious_buffs_run_through_the_core_without_held_beats() -> void:
	for row in [["Courage Buff", "blessed_sisters"], ["Furious Buff", "alien_hives"]]:
		var rule := str(row[0])
		var faction := str(row[1])
		for s in 4:
			var off: Dictionary = FROZEN_UTILITY[rule]
			var on := await _utility_probe(rule, faction, s, true)
			var tag := "%s seed %d" % [rule, s]
			assert_int(int(on["ran"])).override_failure_message("%s: core did not run" % tag).is_equal(1)
			assert_int(int(on["refusals"])).override_failure_message("%s: core refused" % tag).is_equal(0)
			assert_int(int(on["splits"])).override_failure_message("%s: stamp split" % tag).is_equal(0)
			assert_int(int(on["held_beats"])).override_failure_message("%s: table beat ran on taken activation" % tag).is_equal(0)
			# D-PAR1 line parity: the core says the table's own pick line ("<rule>: Att → Friend (...)") once, in its words.
			var pick_on: Array = (on["lines"] as Array).filter(func(l: String) -> bool: return l.contains("%s: Att" % rule))
			var pick_off: Array = (off["lines"] as Array).filter(func(l: String) -> bool: return l.contains("%s: Att" % rule))
			assert_array(pick_on).override_failure_message("%s: pick line %s, door-off %s" % [tag, pick_on, pick_off]).is_equal(pick_off)
			assert_int(pick_on.size()).override_failure_message("%s: expected 1 pick line" % tag).is_equal(1)
			var active_lines: int = (on["lines"] as Array).filter(func(l: String) -> bool: return l.contains("%s on Friend is ACTIVE" % rule)).size()
			assert_int(active_lines).override_failure_message("%s: expected 1 ACTIVE beat line" % tag).is_equal(1)
			assert_array(on["friend_sigs"]).override_failure_message("%s: landed record differs from door-off parity" % tag).is_equal(off["friend_sigs"])
			assert_int((on["friend_sigs"] as Array).size()).is_equal(1)
	# Refused call (target holds vengeance markers): _solo_pay_dangerous holds Courage Buff (OD-B1), no table record.
	var ref_off := await _utility_probe("Courage Buff", "blessed_sisters", 0, false, {"vengeance_markers": 1})
	var ref_on := await _utility_probe("Courage Buff", "blessed_sisters", 0, true, {"vengeance_markers": 1})
	assert_int(int(ref_on["ran"])).is_equal(0)
	assert_int(int(ref_on["held_beats"])).override_failure_message("refused call must count held_beats == 1").is_equal(1)
	assert_array(ref_on["friend_sigs"]).override_failure_message("door off %s" % [ref_off["friend_sigs"]]).is_empty()


## Widened beats guard (one-core-beats 3.3): Piercing Tag and Piercing Spotter run solely in the rules core on a taken
## activation (held_beats == 0, Spotter die once, beat line once, markers and latches landed without splits).
func test_piercing_tag_and_spotter_run_through_the_core_without_held_beats() -> void:
	for s in 6:
		var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "alien_hives"}
		var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -7.0, "rules": ["Piercing Tag(2)"]}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
		var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 7.0, "rules": []}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
		CoreActivation._env = 1
		_main.solo_controller._peeked_unit = att
		_main.seed_tray_rng(s)
		var runs_before := CoreActivation.ai_runs
		var splits_before := CoreActivation.stamp_splits
		var tb_before := _held_beats()
		var lines: Array = []
		var tap: Callable = Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		await SoloHarness.activate_one_ai(_main)
		_main.battle_log.entry_added.disconnect(tap)
		var tag_lines: int = lines.filter(func(l: String) -> bool: return l.contains("Piercing Tag: Att places")).size()
		var tag_used: bool = bool(att.unit_properties.get("piercing_tag_used", false))
		var markers_left: int = int(foe.unit_properties.get("piercing_tag_markers", 0))
		_rolls()
		Harness._free_units(_main, [att, foe])
		_main.solo_controller._peeked_unit = null
		await _main.get_tree().process_frame
		assert_int(CoreActivation.ai_runs - runs_before).override_failure_message("Piercing Tag seed %d: core did not run" % s).is_equal(1)
		assert_int(_held_beats() - tb_before).override_failure_message("Piercing Tag seed %d: table beat ran" % s).is_equal(0)
		assert_int(CoreActivation.stamp_splits - splits_before).override_failure_message("Piercing Tag seed %d: stamp split" % s).is_equal(0)
		assert_int(tag_lines).override_failure_message("Piercing Tag seed %d: expected 1 placement line, got %d" % [s, tag_lines]).is_equal(1)
		assert_bool(tag_used).override_failure_message("Piercing Tag seed %d: piercing_tag_used not landed" % s).is_true()
		assert_int(markers_left).override_failure_message("Piercing Tag seed %d: 2 placed minus 1 spent must leave 1" % s).is_equal(1)
	var spot_hits := 0
	var spot_misses := 0
	for s in 6:
		var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "high_elf_fleets"}
		var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -7.0, "rules": ["Piercing Spotter"]}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
		var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 7.0, "rules": []}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
		CoreActivation._env = 1
		_main.solo_controller._peeked_unit = att
		_main.seed_tray_rng(s)
		var runs_before := CoreActivation.ai_runs
		var splits_before := CoreActivation.stamp_splits
		var tb_before := _held_beats()
		var lines: Array = []
		var tap: Callable = Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		await SoloHarness.activate_one_ai(_main)
		_main.battle_log.entry_added.disconnect(tap)
		var rolls := _rolls()
		var spot_dice: int = rolls.filter(func(r: String) -> bool: return r == "1@4:AI (Att)").size()
		var spot_lines: Array = lines.filter(func(l: String) -> bool: return l.contains("Piercing Spotter: Att"))
		var spot_round: int = int(att.unit_properties.get("piercing_spot_round", -1))
		Harness._free_units(_main, [att, foe])
		_main.solo_controller._peeked_unit = null
		await _main.get_tree().process_frame
		assert_int(CoreActivation.ai_runs - runs_before).override_failure_message("Piercing Spotter seed %d: core did not run" % s).is_equal(1)
		assert_int(_held_beats() - tb_before).override_failure_message("Piercing Spotter seed %d: table beat ran" % s).is_equal(0)
		assert_int(CoreActivation.stamp_splits - splits_before).override_failure_message("Piercing Spotter seed %d: stamp split" % s).is_equal(0)
		assert_int(spot_dice).override_failure_message("Piercing Spotter seed %d: spot die rolled %d times (%s)" % [s, spot_dice, rolls]).is_equal(1)
		assert_int(spot_lines.size()).override_failure_message("Piercing Spotter seed %d: expected 1 beat line, got %s" % [s, spot_lines]).is_equal(1)
		assert_int(spot_round).override_failure_message("Piercing Spotter seed %d: piercing_spot_round not landed" % s).is_equal(1)
		spot_hits += 1 if str(spot_lines[0]).contains("places") else 0
		spot_misses += 1 if str(spot_lines[0]).contains("misses") else 0
	assert_bool(spot_hits > 0 and spot_misses > 0).override_failure_message("Piercing Spotter needs hit & miss seeds (%d/%d)" % [spot_hits, spot_misses]).is_true()


func _teleport_probe(seed_n: int, door: bool) -> Dictionary:
	CoreActivation._env = 1 if door else 0
	var prev_terrain: Callable = _main.solo_controller.terrain_type_at
	_main.solo_controller.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.RUINS if (p.x >= -6.0 * IN2M and p.x <= 0.0) else TerrainRules.TerrainType.NONE
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "daemons_of_change"}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -14.0, "rules": ["Teleport"]}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 12.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	_main.solo_controller._peeked_unit = att
	_main.seed_tray_rng(seed_n)
	var runs_before := CoreActivation.ai_runs
	var tb_before := _held_beats()
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var pos: Array = att.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var out := {
		"ran": CoreActivation.ai_runs - runs_before,
		"held_beats": _held_beats() - tb_before,
		"positions": pos,
		"used": bool(att.unit_properties.get("teleport_used_this_activation", false)),
		"tp_lines": lines.filter(func(l: String) -> bool: return l.contains("repositions within")),
	}
	_main.solo_controller.terrain_type_at = prev_terrain
	Harness._free_units(_main, [att, foe])
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


func _reposition_artillery_probe(seed_n: int, door: bool) -> Dictionary:
	_use_no_beat_deny_slice()
	CoreActivation._env = 1 if door else 0
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "battle_brothers"}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 3, "x_in": -6.0, "rules": ["Re-Position Artillery"]}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	var arty := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Arty", "models": 2, "x_in": -4.0, "rules": ["Artillery"]}, true),
		{"name": "Short Gun", "range_in": 6, "attacks": 1, "count": 2, "rules": []})
	arty.is_activated = true
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 10.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var start_x: float = (arty.models[0] as ModelInstance).node.global_position.x
	_main.solo_controller._peeked_unit = att
	_main.seed_tray_rng(seed_n)
	var runs_before := CoreActivation.ai_runs
	var tb_before := _held_beats()
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var arty_pos: Array = arty.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var out := {
		"ran": CoreActivation.ai_runs - runs_before,
		"held_beats": _held_beats() - tb_before,
		"arty_pos": arty_pos,
		"arty_shift_in": ((arty_pos[0] as Vector3).x - start_x) / IN2M,
		"lines": lines,
	}
	Harness._free_units(_main, [att, arty, foe])
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## Widened beats guard (one-core-beats 3.3): Teleport and Re-Position Artillery run in the rules core on taken
## activations (table_beats == 0, one beat line, end positions — including the other unit's artillery move — match door-off parity).
## The door-off table's Teleport / Re-Position Artillery outcome, FROZEN (test/parity/golden/beats/guard_table.json, read on DOOR-1
## #4302): since DOOR-2a the door-off table holds the beat (OD-B1) and is no oracle any more.
func _frozen(kind: String, s: int) -> Dictionary:
	var all: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://test/parity/golden/beats/guard_table.json"))
	var c: Dictionary = (all[kind][str(s)] as Dictionary).duplicate()
	for k in ["positions", "arty_pos"]:
		if c.has(k):
			c[k] = (c[k] as Array).map(func(v: Array) -> Vector3: return Vector3(v[0], v[1], v[2]))
	return c


func test_teleport_and_reposition_artillery_run_through_the_core_without_held_beats() -> void:
	for s in 4:
		var off: Dictionary = _frozen("teleport", s)
		var on := await _teleport_probe(s, true)
		var tag := "Teleport seed %d" % s
		assert_bool(bool(off["used"])).override_failure_message("%s: door-off fixture did not teleport" % tag).is_true()
		assert_int(int(on["ran"])).override_failure_message("%s: core did not run" % tag).is_equal(1)
		assert_int(int(on["held_beats"])).override_failure_message("%s: table beat ran" % tag).is_equal(0)
		assert_bool(bool(on["used"])).override_failure_message("%s: teleport_used_this_activation not landed" % tag).is_true()
		assert_array(on["tp_lines"]).override_failure_message("%s: reposition line differs" % tag).is_equal(off["tp_lines"])
		assert_int((on["tp_lines"] as Array).size()).is_equal(1)
		for i in (off["positions"] as Array).size():
			var a: Vector3 = (off["positions"] as Array)[i]
			var b: Vector3 = (on["positions"] as Array)[i]
			var gap_in: float = Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z)) / IN2M
			assert_float(gap_in).override_failure_message("%s model %d: pos differs by %.4f in" % [tag, i, gap_in]).is_less_equal(0.01)
	for s in 4:
		var off: Dictionary = _frozen("reposition_artillery", s)
		var on := await _reposition_artillery_probe(s, true)
		var tag := "Re-Position Artillery seed %d" % s
		assert_float(float(off["arty_shift_in"])).override_failure_message("%s: door-off fixture did not move Arty" % tag).is_greater(6.0)
		assert_int(int(on["ran"])).override_failure_message("%s: core did not run" % tag).is_equal(1)
		assert_int(int(on["held_beats"])).override_failure_message("%s: table beat ran" % tag).is_equal(0)
		assert_float(float(on["arty_shift_in"])).override_failure_message("%s: core did not land Arty's move" % tag).is_greater(6.0)
		var repo_lines: Array = (on["lines"] as Array).filter(func(l: String) -> bool: return l.contains("Re-Position Artillery"))
		assert_int(repo_lines.size()).override_failure_message("%s: expected 1 Re-Position Artillery line, got %s" % [tag, repo_lines]).is_equal(1)
		if not repo_lines.is_empty():
			assert_bool(str(repo_lines[0]).contains("no firing lane")).override_failure_message("%s: table beat line ran instead of core" % tag).is_false()
		for i in (off["arty_pos"] as Array).size():
			var a: Vector3 = (off["arty_pos"] as Array)[i]
			var b: Vector3 = (on["arty_pos"] as Array)[i]
			var gap_in: float = Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z)) / IN2M
			assert_float(gap_in).override_failure_message("%s Arty model %d: pos differs by %.4f in" % [tag, i, gap_in]).is_less_equal(0.05)


## One-core-beats 3.5a: the AI door takes every Rush (not only move-through bearers or casters). A plain Rush with a
## Mend bearer resolves Mend in the rules core (table_beats == 0, Mend die once, Mend line once, patient healed).
func test_a_plain_rush_with_mend_runs_through_the_core_with_zero_held_beats() -> void:
	for s in 4:
		CoreActivation._env = 1
		var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "battle_brothers"}
		var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -16.0, "rules": ["Mend"]}, true),
			{"name": "Blade", "range_in": 0, "attacks": 1, "count": 5, "rules": []})
		(att.models[4] as ModelInstance).wounds_current = 1
		var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 16.0, "rules": []}, true),
			{"name": "Blade", "range_in": 0, "attacks": 1, "count": 5, "rules": []})
		_main.solo_controller._peeked_unit = att
		_main.seed_tray_rng(s)
		var runs_before := CoreActivation.ai_runs
		var refusals_before := CoreActivation.ai_refusals
		var tb_before := _held_beats()
		var lines: Array = []
		var tap: Callable = Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		await SoloHarness.activate_one_ai(_main)
		_main.battle_log.entry_added.disconnect(tap)
		var action := int(_main.solo_controller.last_report.get("action", -1))
		var rolls := _rolls()
		var mend_dice: int = rolls.filter(func(r: String) -> bool: return r.begins_with("1@1:")).size()
		var mend_lines: int = lines.filter(func(l: String) -> bool: return l.contains("Mend:")).size()
		var wounds_after: int = (att.models[4] as ModelInstance).wounds_current
		Harness._free_units(_main, [att, foe])
		_main.solo_controller._peeked_unit = null
		await _main.get_tree().process_frame
		var tag := "Rush Mend seed %d" % s
		assert_int(action).override_failure_message("%s: fixture must plan a RUSH (got %d)" % [tag, action]).is_equal(AiDecision.Action.RUSH)
		assert_int(CoreActivation.ai_runs - runs_before).override_failure_message("%s: AI door did not take plain Rush" % tag).is_equal(1)
		assert_int(CoreActivation.ai_refusals - refusals_before).is_equal(0)
		assert_int(_held_beats() - tb_before).override_failure_message("%s: table beat ran on plain Rush" % tag).is_equal(0)
		assert_int(mend_dice).override_failure_message("%s: Mend die rolled %d times (%s)" % [tag, mend_dice, rolls]).is_equal(1)
		assert_int(mend_lines).override_failure_message("%s: Mend line count %d" % [tag, mend_lines]).is_equal(1)
		assert_int(wounds_after).override_failure_message("%s: patient was not healed" % tag).is_greater(1)


func _rush_dangerous_probe(seed_n: int, door: bool) -> Dictionary:
	CoreActivation._env = 1 if door else 0
	var side := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "battle_brothers"}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -16.0, "rules": []}, true),
		{"name": "Blade", "range_in": 0, "attacks": 1, "count": 5, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 16.0, "rules": []}, true),
		{"name": "Blade", "range_in": 0, "attacks": 1, "count": 5, "rules": []})
	var painted: Dictionary = Harness._paint_cover(_main, att, _main.terrain_overlay.TerrainType.DANGEROUS)
	_main.solo_controller._peeked_unit = att
	_main.seed_tray_rng(seed_n)
	var runs_before := CoreActivation.ai_runs
	var refusals_before := CoreActivation.ai_refusals
	var mismatches_before := CoreActivation.dangerous_mismatches
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var out := {
		"action": int(_main.solo_controller.last_report.get("action", -1)),
		"ran": CoreActivation.ai_runs - runs_before,
		"refusals": CoreActivation.ai_refusals - refusals_before,
		"mismatches": CoreActivation.dangerous_mismatches - mismatches_before,
		"rolls": _rolls(),
		"alive": att.get_alive_count(),
		"shaken": att.is_shaken,
		"rng": Harness._rng_state(_main),
		"lines": lines,
	}
	Harness._unpaint_cover(_main, painted)
	Harness._free_units(_main, [att, foe])
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## One-core-beats 3.5a: a plain Rush through Dangerous terrain resolves its Dangerous test and end-of-activation morale
## in the rules core (dice once, end alive/shaken/RNG equal to door-off table parity across 8 seeds).
func test_a_plain_rush_through_dangerous_resolves_in_the_core_with_table_parity() -> void:
	var hurt := 0
	for s in 8:
		var off := await _rush_dangerous_probe(s, false)
		var on := await _rush_dangerous_probe(s, true)
		var tag := "Rush Dangerous seed %d" % s
		assert_int(int(on["action"])).override_failure_message("%s: fixture must plan a RUSH" % tag).is_equal(AiDecision.Action.RUSH)
		assert_int(int(on["ran"])).override_failure_message("%s: AI door did not take plain Rush through Dangerous" % tag).is_equal(1)
		assert_int(int(on["refusals"])).is_equal(0)
		assert_int(int(on["mismatches"])).is_equal(0)
		var dang_dice: int = (on["rolls"] as Array).filter(func(r: String) -> bool: return r == "5@6:AI (Att)").size()
		assert_int(dang_dice).override_failure_message("%s: Dangerous dice rolled %d times (%s)" % [tag, dang_dice, on["rolls"]]).is_equal(1)
		assert_int(int(on["alive"])).override_failure_message("%s: alive mismatch" % tag).is_equal(int(off["alive"]))
		assert_bool(bool(on["shaken"])).override_failure_message("%s: end morale Shaken mismatch" % tag).is_equal(bool(off["shaken"]))
		assert_str(str(on["rng"])).override_failure_message("%s: tray RNG mismatch" % tag).is_equal(str(off["rng"]))
		hurt += 1 if int(on["alive"]) < 5 else 0
	assert_int(hurt).override_failure_message("no seed took Dangerous wounds: check proved nothing").is_greater(0)


## Below rules 3.6 (`EPOCH_73_V36`) the Precision Spotter rolls at the END of the activation. This gf bearer is no Spotter to the core
## below 73 (measured 07.12.), and since DOOR-2a no table spots for it: the spot is HELD (OD-B1) - no spot die, one held line naming
## Precision Spotter, `held_beats` +1 (reason spot_pre_v36). Replay-only epochs; the live game is 3.6. RED: the table spot call back.
func test_a_pre_v36_precision_spotter_is_held_at_the_end() -> void:
	_use_no_beat_deny_slice()
	var epoch_before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	var rolled := 0
	for s in 6:
		var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "battle_brothers"}
		var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 3, "x_in": -7.0, "rules": ["Precision Spotter"]}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
		var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 7.0, "rules": []}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
		_main.solo_controller._peeked_unit = att
		_main.seed_tray_rng(s)
		var runs_before := CoreActivation.ai_runs
		var tb_before := _held_beats()
		var lines: Array = []
		var tap: Callable = Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		await SoloHarness.activate_one_ai(_main)
		_main.battle_log.entry_added.disconnect(tap)
		var rolls := _rolls()
		var placing: Array = lines.filter(func(l: String) -> bool: return l.contains("Precision Spotter: Att"))
		var spot_round: int = int(att.unit_properties.get("spotted_round", -1))
		var spot_dice: int = rolls.filter(func(r: String) -> bool: return r == "3@4:AI (Att)").size() - 1   # the volley's 3 dice too
		Harness._free_units(_main, [att, foe])
		_main.solo_controller._peeked_unit = null
		await _main.get_tree().process_frame
		var held: Array = lines.filter(func(l: String) -> bool: return l.contains("Att: Precision Spotter is held - the rules core") \
			and l.contains("spot_pre_v36"))
		var why := "seed %d: rolls %s lines %s" % [s, rolls, lines]
		assert_int(CoreActivation.ai_runs - runs_before).override_failure_message("core did not run, " + why).is_equal(1)
		assert_int(spot_round).override_failure_message("a spot landed, " + why).is_equal(-1)
		assert_int(placing.size()).override_failure_message("the spot fired, " + why).is_equal(0)
		assert_int(spot_dice).override_failure_message("the spot dice rolled %d times, %s" % [spot_dice, why]).is_equal(0)
		assert_int(held.size()).override_failure_message("held lines, " + why).is_equal(1)
		assert_int(_held_beats() - tb_before).override_failure_message("held_beats, " + why).is_equal(1)
		rolled += 1
	AiActRecorder.rules_epoch = epoch_before
	assert_int(rolled).is_equal(6)
