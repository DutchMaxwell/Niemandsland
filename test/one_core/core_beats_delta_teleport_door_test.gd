extends GdUnitTestSuite
## Red-first & parity door proof for pre-attack beat buff delta landing (`beat_buffs_left` -> `_land_beat_buffs`)
## and AI intent Teleport / Ethereal destination (`intent.teleport` -> `teleport_beat` -> `_land_teleport`).
##
## 1) Utility Buff family (Courage Buff, Defense Buff, Precision Debuff, Speed Debuff):
##    With the beats guard live, the AI body skips `_solo_apply_utility_buffs`
##    (`held_beats == 0`); the core resolves the beat and returns the standing record in `delta.beat_buffs_left`,
##    which `_land_beat_buffs` lands through the shared `_solo_utility_record` writer. The landed record signature
##    (`CoreActivation.rec_sig`) matches the frozen table record except for the epoch 199 movement penalty.
## 2) Teleport & Ethereal across 8 seeds:
##    With the beats guard live, the AI body plans `report["teleport_to"]` and skips
##    `_solo_apply_teleport` (`held_beats == 0`); `ai_transcript` sends `intent["teleport"]`; the core moves the
##    chain rigidly by the centroid delta, emits the rule line, and `land_delta` stamps `teleport_used_this_activation` /
##    `teleport_activation` / `teleport_to` with the shared writer. End positions match the door-off table run within 0.01",
##    the reposition line matches exactly, and the post-activation `AiActRecorder` act line is byte-equal.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const DICE := "user://beats_delta_tp_dice"
const IN2M := 0.0254
const TP_SEEDS := 8

const UTILITY_CASES := [
	["Courage Buff", "gf", "blessed_sisters", 3, "Friend"],
	["Defense Buff", "aof", "human_empire", 3, "Friend"],
	["Precision Debuff", "gf", "alien_hives", 3, "Def"],
	["Speed Debuff", "gf", "dwarf_guilds", 1, "Def"],
]

const TELEPORT_CASES := [
	["Teleport", "gf", "daemons_of_change"],
	["Ethereal", "aof", "ghostly_undead"],
]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
	CoreActivation.ai_runs = 0
	CoreActivation.ai_refusals = 0


func after_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	RosterSweep.disarm(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _held_beats() -> int:
	return int((CoreActivation.legacy.get("held_beats", {}) as Dictionary).get("_all", 0))


func _unit_sigs(gu: GameUnit) -> Array:
	return SoloHarness.spell_mods_of(_main, gu).map(func(r: Variant) -> String: return CoreActivation.rec_sig(r as Dictionary))


func _run_utility(rule: String, sys: String, faction: String, foe_models: int, seed_n: int) -> Dictionary:
	SoloHarness.clear_spell_mods(_main)
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": sys, "faction_folder": faction}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 3, "x_in": -6.0, "rules": [rule]}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	var fr := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Friend", "models": 5, "x_in": -9.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": foe_models, "x_in": 8.0 if rule == "Speed Debuff" else 6.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": foe_models, "rules": []})
	var units: Array = [att, fr, foe]
	if rule == "Speed Debuff":
		# Multi-model closer target takes the volley so Def (1 model, the sole legal 3.6 Speed Debuff pick) keeps its movement penalty.
		var decoy := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Decoy", "models": 3, "x_in": 4.0, "rules": []}, true),
			{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
		# Off the Att -> Def line (6" up the table): "models can't see through ... the perimeter of other units", and from
		# rules epoch 119 the Speed Debuff pick asks that sight, so a decoy in the line would hide Def.
		for m in decoy.models:
			(m as ModelInstance).node.global_position.z += 6.0 * IN2M
		units.append(decoy)
	_main.solo_controller._peeked_unit = att
	_main.seed_tray_rng(seed_n)
	var runs_before := CoreActivation.ai_runs
	var refusals_before := CoreActivation.ai_refusals
	var tb_before := _held_beats()
	await SoloHarness.activate_one_ai(_main)
	var out := {
		"ran": CoreActivation.ai_runs - runs_before,
		"refusals": CoreActivation.ai_refusals - refusals_before,
		"held_beats": _held_beats() - tb_before,
		"sigs": {"Att": _unit_sigs(att), "Friend": _unit_sigs(fr), "Def": _unit_sigs(foe)},
		"def_has_slow": foe.has_special_rule("Slow"),
	}
	Harness._free_units(_main, units)
	SoloHarness.clear_spell_mods(_main)
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## The record the table's beat placed, per rule: a FROZEN witness read from the door-off table on DOOR-1 (#4302, 07.12., 4 seeds,
## seed-independent). DOOR-2a: the door-off table no longer resolves a beat (OD-B1: held, one line, `held_beats`), so the table is
## no oracle any more.
# Snapshot pin: read from the table on the last commit that resolved beats (docs/adr/0005-snapshot-pins.md).
const WANT_RECORD := {"Courage Buff": {"morale_mod": 1}, "Defense Buff": {"def_mod": 1}, "Precision Debuff": {"hit_mod": -1}}


func _want_sig(rule: String) -> String:
	var rec := {"advance_in": 0, "beneficiary": "", "casting_mod": 0, "def_mod": 0, "duration": "once", "grants_rule": "", "hit_mod": 0,
		"morale_mod": 0, "range_in": 0, "rush_in": 0, "scope": "", "spell": rule}
	# GF Dwarf Guilds 3.6.1, Speed Debuff. Epoch 199 replaces the lone model's Slow grant.
	rec.merge({"advance_in": -2, "rush_in": -4} if rule == "Speed Debuff" else WANT_RECORD[rule], true)
	return JSON.stringify(rec, "", true)


func test_speed_debuff_uses_the_computers_charge_even_with_advance_selected() -> void:
	var blade := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "dwarf_guilds"}
	var mover := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Guard", "models": 1, "x_in": -4.1, "rules": []}, true), blade)
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Foe", "models": 1, "x_in": -3.0, "rules": []}, true), blade)
	RoundSpellHelper.record_utility_spell(_main, mover, "Speed Debuff", {"move_mod": -2, "rush_in": -4})
	_main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	# At contact, the core resolves the charge with the spell still on the unit.
	mover.unit_properties["moved_round"] = _main.opr_army_manager.current_round
	var report := {"unit": mover, "target": foe, "action": AiDecision.Action.CHARGE, "charge_from_in": 7.0, "moved": true}
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var resolved := await CoreActivation.run_ai_charge(_main, mover, report)
	_main.battle_log.entry_added.disconnect(tap)
	assert_bool(resolved).override_failure_message(str(lines)).is_true()
	assert_int(_unit_sigs(mover).size()).override_failure_message(str(lines)).is_equal(0)
	assert_int(lines.count("MOVEMENT|Speed Debuff: Guard moves -4\" (spent)")).override_failure_message(str(lines)).is_equal(1)
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, [mover, foe])
	SoloHarness.clear_spell_mods(_main)


func test_speed_debuff_uses_the_computers_rush_even_with_advance_selected() -> void:
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "dwarf_guilds"}
	var mover := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Guard", "models": 1, "x_in": -10.0, "rules": ["Swift"]}, true), {})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Foe", "models": 1, "x_in": 10.0, "rules": []}, true), {})
	RoundSpellHelper.record_utility_spell(_main, mover, "Speed Debuff", {"move_mod": -2, "rush_in": -4})
	_main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	var sc: SoloController = _main.solo_controller
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	sc._peeked_unit = mover
	# Ask for all 12 inches. The computer must stop at 8, even with Swift.
	var dest := Vector3(2.0 * IN2M, 0.0, 0.0)
	sc._planner_intent = {
		"unit": mover, "round": sc._current_round(), "target": foe,
		"action": {"kind": AiDecision.Action.RUSH, "unit": mover.unit_id, "dest": dest},
		"expectation": {"before": 0.4, "after": 0.5}, "why": "Rush",
	}
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var pos: Vector3 = (mover.models[0] as ModelInstance).node.global_position
	assert_int(int(sc.last_report.get("action", -1))).override_failure_message(str(lines)).is_equal(AiDecision.Action.RUSH)
	assert_float(pos.x / IN2M).override_failure_message(str(lines)).is_equal_approx(-2.0, 0.2)
	assert_int(_unit_sigs(mover).size()).is_equal(0)
	assert_int(lines.count("MOVEMENT|Speed Debuff: Guard moves -4\" (spent)")).override_failure_message(str(lines)).is_equal(1)
	Harness._free_units(_main, [mover, foe])
	SoloHarness.clear_spell_mods(_main)
	sc._peeked_unit = null
	sc._planner_intent = {}


func test_beat_buffs_left_lands_table_identical_records_for_utility_buff_family() -> void:
	for row in UTILITY_CASES:
		var rule := str(row[0])
		var sys := str(row[1])
		var faction := str(row[2])
		var foe_models := int(row[3])
		var holder := str(row[4])
		for s in 4:
			var core_run := await _run_utility(rule, sys, faction, foe_models, s)
			var tag := "%s seed %d" % [rule, s]
			assert_int(int(core_run["ran"])).override_failure_message("%s: core did not run" % tag).is_equal(1)
			assert_int(int(core_run["refusals"])).override_failure_message("%s: core refused" % tag).is_equal(0)
			assert_int(int(core_run["held_beats"])).override_failure_message("%s: door-on run must not hold beats" % tag).is_equal(0)
			var got_sigs: Array = (core_run["sigs"] as Dictionary)[holder]
			assert_array(got_sigs).override_failure_message("%s: landed record sig differs from expected" % tag).is_equal([_want_sig(rule)])
			if rule == "Speed Debuff":
				assert_bool(bool(core_run["def_has_slow"])).override_failure_message("%s: Speed Debuff gave Def a Slow rule" % tag).is_false()


## Captures the acting unit's post-activation entry through `AiActRecorder`'s own serialization path (with normalized
## unit keys so two independent scene setups with different random unit_ids produce byte-identical JSON).
func _act_unit_snapshot(units: Array, target_name: String) -> String:
	var id_map := {}
	for u in units:
		var gu := u as GameUnit
		id_map[gu.unit_id] = gu.get_name()
	var st: Dictionary = _main.solo_controller.capture_board()
	var plain: Dictionary = BattleSim.state_to_plain(st, false)
	AiActRecorder._stamp_gate_reads(st, plain)
	for uid in plain.get("units", {}):
		if str(id_map.get(uid, uid)) != target_name:
			continue
		var entry: Dictionary = (plain["units"][uid] as Dictionary).duplicate(true)
		entry["attached"] = (entry.get("attached", []) as Array).map(func(k): return str(id_map.get(k, k)))
		var at_to := str(entry.get("attached_to", ""))
		entry["attached_to"] = str(id_map.get(at_to, at_to)) if not at_to.is_empty() else ""
		# `core_run` also resolves the volley and lands `act_moved_round`, whereas `table_run` holds it.
		(entry.get("ledger", {}) as Dictionary).erase("act_moved_round")
		return JSON.stringify(entry, "", true, true)
	return ""


func _run_teleport(rule: String, sys: String, faction: String, seed_n: int) -> Dictionary:
	var prev_terrain: Callable = _main.solo_controller.terrain_type_at
	# Cover band at [-6", 0"] sits 2" past Att's 6" Advance from -14" (max x = -8"), so both Teleport (+3" -> -5") and
	# Ethereal (+6" -> -2") gain +4.0 cover/exposure EV (>> 0.5 margin) while staying well inside 24" Rifle range of Def (+12").
	_main.solo_controller.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.RUINS if (p.x >= -6.0 * IN2M and p.x <= 0.0) else TerrainRules.TerrainType.NONE
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": sys, "faction_folder": faction}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -14.0, "rules": [rule]}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 12.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var units: Array = [att, foe]
	_main.solo_controller._peeked_unit = att
	_main.seed_tray_rng(seed_n)
	var runs_before := CoreActivation.ai_runs
	var refusals_before := CoreActivation.ai_refusals
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var pos: Array = att.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var tp_lines: Array = lines.filter(func(l: String) -> bool: return l.contains("repositions within"))
	var act_line := _act_unit_snapshot(units, "Att")
	var out := {
		"ran": CoreActivation.ai_runs - runs_before,
		"refusals": CoreActivation.ai_refusals - refusals_before,
		"positions": pos,
		"tp_lines": tp_lines,
		"used": bool(att.unit_properties.get("teleport_used_this_activation", false)),
		"activation": int(att.unit_properties.get("teleport_activation", -1)),
		"expected_serial": AiActRecorder.activation_serial,
		"to": att.unit_properties.get("teleport_to", Vector2.INF),
		"act_line": act_line,
	}
	_main.solo_controller.terrain_type_at = prev_terrain
	Harness._free_units(_main, units)
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## The door-off table's Teleport / Ethereal outcome, FROZEN (test/parity/golden/beats/teleport_table.json, read on DOOR-1 #4302):
## since DOOR-2a the door-off table holds the beat (OD-B1) and is no oracle any more.
func _frozen_teleport(rule: String, s: int) -> Dictionary:
	var all: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://test/parity/golden/beats/teleport_table.json"))
	var c: Dictionary = all["cases"]["%s/%d" % [rule, s]]
	return {"positions": (c["positions"] as Array).map(func(v: Array) -> Vector3: return Vector3(v[0], v[1], v[2])),
		"tp_lines": c["tp_lines"], "act_line": c["act_line"]}


func test_teleport_and_ethereal_through_core_intent_match_table_positions_line_and_act_record() -> void:
	for row in TELEPORT_CASES:
		var rule := str(row[0])
		var sys := str(row[1])
		var faction := str(row[2])
		for s in TP_SEEDS:
			var core_run := await _run_teleport(rule, sys, faction, s)
			var tag := "%s seed %d" % [rule, s]
			var table_run: Dictionary = _frozen_teleport(rule, s)
			assert_int(int(core_run["ran"])).override_failure_message("%s: core did not run" % tag).is_equal(1)
			assert_int(int(core_run["refusals"])).override_failure_message("%s: core refused" % tag).is_equal(0)
			assert_bool(bool(core_run["used"])).override_failure_message("%s: core landing did not stamp teleport_used_this_activation" % tag).is_true()
			assert_int(int(core_run["activation"])).override_failure_message("%s: core teleport_activation mismatch" % tag).is_equal(int(core_run["expected_serial"]))
			var t_pos: Array = table_run["positions"]
			var c_pos: Array = core_run["positions"]
			assert_int(c_pos.size()).is_equal(t_pos.size())
			for i in t_pos.size():
				var gap_in: float = Vector2((t_pos[i] as Vector3).x, (t_pos[i] as Vector3).z).distance_to(
					Vector2((c_pos[i] as Vector3).x, (c_pos[i] as Vector3).z)) / IN2M
				assert_float(gap_in).override_failure_message("%s model %d: end pos differs by %.4f in" % [tag, i, gap_in]).is_less_equal(0.01)
			assert_int((core_run["tp_lines"] as Array).size()).override_failure_message("%s: expected 1 reposition line" % tag).is_equal(1)
			assert_array(core_run["tp_lines"]).override_failure_message("%s: reposition battle-log line differs" % tag).is_equal(table_run["tp_lines"])
			assert_str(str(core_run["act_line"])).override_failure_message("%s: AiActRecorder act snapshot differs" % tag).is_equal(str(table_run["act_line"]))


func test_malformed_intent_teleport_is_refused() -> void:
	# Direct binding check: malformed or non-finite `intent.teleport` is refused rather than silently dropped.
	var side := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "daemons_of_change"}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 1, "x_in": -6.0, "rules": ["Teleport"]}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 1, "x_in": 6.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var h: int = CoreActivation.capture(_main, true, att)
	var core: Object = _main.solo_controller._core_node_ready()
	for bad_val in ["invalid", [0.5], Vector2(NAN, 0.0)]:
		var bad: Dictionary = core.step_activation(h, att.unit_id, [{"t": "begin"}, {"t": "intent", "kind": 1, "teleport": bad_val}], true)
		assert_str(str(bad.get("step", ""))).override_failure_message("bad teleport %s must be refused" % [bad_val]).is_equal("refused")
		assert_int(int(bad.get("index", -1))).is_equal(1)
	core.release(h)
	Harness._free_units(_main, [att, foe])
	await _main.get_tree().process_frame


func test_repeat_round_teleport_restamps_activation_serial_and_target_when_prior_latch_is_true() -> void:
	# Multi-round regression: on round 2+, `teleport_used_this_activation` is still true at `CoreActivation.capture`
	# (cleared only later by `_solo_plan_teleport`). The core must still report `delta.teleport_used = true` so
	# `_land_teleport` updates `teleport_used_this_activation`, `teleport_activation`, and `teleport_to`.
	var prev_terrain: Callable = _main.solo_controller.terrain_type_at
	_main.solo_controller.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.RUINS if (p.x >= -6.0 * IN2M and p.x <= 0.0) else TerrainRules.TerrainType.NONE
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "daemons_of_change"}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 5, "x_in": -14.0, "rules": ["Teleport"]}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 12.0, "rules": []}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})
	var stale_serial: int = AiActRecorder.activation_serial - 1
	var stale_to := Vector2(-99.0, -99.0)
	att.unit_properties["teleport_used_this_activation"] = true
	att.unit_properties["teleport_activation"] = stale_serial
	att.unit_properties["teleport_to"] = stale_to
	_main.solo_controller._peeked_unit = att
	_main.seed_tray_rng(0)
	var runs_before := CoreActivation.ai_runs
	var refusals_before := CoreActivation.ai_refusals
	await SoloHarness.activate_one_ai(_main)
	assert_int(CoreActivation.ai_runs - runs_before).is_equal(1)
	assert_int(CoreActivation.ai_refusals - refusals_before).is_equal(0)
	assert_bool(bool(att.unit_properties.get("teleport_used_this_activation", false))).override_failure_message(
		"repeat-round teleport must restamp teleport_used_this_activation").is_true()
	assert_int(int(att.unit_properties.get("teleport_activation", -1))).override_failure_message(
		"repeat-round teleport must update teleport_activation to the live serial").is_equal(AiActRecorder.activation_serial)
	assert_bool(att.unit_properties.get("teleport_to", stale_to) != stale_to).override_failure_message(
		"repeat-round teleport must update teleport_to").is_true()
	_main.solo_controller.terrain_type_at = prev_terrain
	Harness._free_units(_main, [att, foe])
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame


func test_proposed_teleport_rechecks_the_original_space_before_stamping() -> void:
	var side := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "daemons_of_change"}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 1, "x_in": 0.0, "rules": ["Teleport"]}), {})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 1, "x_in": 12.0, "rules": []}), {})
	var h: int = CoreActivation.capture(_main, true, att)
	var core: Object = _main.solo_controller._core_node_ready()
	var points := PackedVector2Array([Vector2(0, 0.05), Vector2(0.05, 0), Vector2(0, -0.05)])
	var walls := [[Vector2(0.05, -0.1), Vector2(0.05, 0.1)]]
	var mask: Array = core.teleport_clearance(points, 0.01, walls, [])
	assert_array(mask).is_equal([true, false, true])
	var space := {"t": "teleport_space", "from": Vector2.ZERO, "radius": 0.01, "walls": walls, "discs": []}
	for i in points.size():
		var report := {"action": AiDecision.Action.ADVANCE, "teleport_to": points[i], "teleport_space": space}
		var tape := CoreActivation.ai_transcript(_main, att, report, null)
		var r: Dictionary = core.step_activation(h, att.unit_id, tape, true)
		assert_str(r.step).is_equal("done")
		if r.step != "done":
			continue
		assert_bool(r.delta.any(func(d): return d.teleport_used)).override_failure_message(str(points[i])).is_equal(mask[i])
		var moves: Array = r.landings.filter(func(l): return not l.moved_to.is_empty())
		assert_int(moves.size()).is_equal(1 if mask[i] else 0)
		if mask[i] and not moves.is_empty():
			assert_vector(moves[0].moved_to[0]).is_equal_approx(Vector3(points[i].x, 0, points[i].y), Vector3.ONE * 0.000001)
		core.release(r.handle)
	assert_vector(att.models[0].node.global_position).is_equal(Vector3.ZERO)
	core.release(h)
	Harness._free_units(_main, [att, foe])
	await _main.get_tree().process_frame
