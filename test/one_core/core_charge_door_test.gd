extends GdUnitTestSuite
## One core P4.D-48 / M1: the AI charge door. Every AI charge goes through the core's step path: the core lands the charge (`charge_move`
## from the board recaptured with the charger on its route starts, the snap, the pile-in), the strikes, the melee result, the loser's morale
## and the consolidation; the table lands Shaken, Fatigue and the end positions from the delta. Seed for seed against the FROZEN record
## of the table's `_run_ai_melee` (test/fixtures/one_core/charge_table_halves_114.txt; the table's AI melee is gone, one-core-melee M1):
## survivors, wounds, positions (within 0.01"), Shaken, Fatigue, the tray RNG after and the battle-log lines in order (strict), and the
## 3.6.1 alias legs by D-PAR1.
## Real: the main scene, NmlCore, the planner's own charge move (`SoloController._charge_move`), the door's `run_ai_charge`.
## Constructed: OPR units (ParityTable) at both seats AI. NML_ONE_CORE_SEEDS overrides 16.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.3, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 10, "rules": []}
## The D-PAR1 cases' dice tap (`RosterSweep.arm`): the table's dice recorder file, read back per half.
const DICE := "user://charge_door_dpar1_dice"
## FINDINGS of the alias pairs pinned by name (D-PAR1 LOG-MISSING: the table says the line, the core applies the rule silently); a fixed
## line fails the leg until its pin goes. M1 fixed the two found on main (the core's melee to-hit line names Changebound, its Warding gate
## line names Knightborn (Warding)), so none is pinned: every leg is EQUAL. RED on main: Changebound unmoved and both Knightborn legs.
const LOG_GAPS := {}
## The one illegal kind the D-PAR1 compare lets both ends share (`RosterSweep.DPAR1_PENDING_ILLEGAL`, ticket SEPARATE-1IN), pinned by
## name: a wider exemption fails every alias test, and so does one whose legs show it shared on no seed (settled: drop the pin then).
const ILLEGAL_PINS := ["enemy_within_1in"]
## The strike-back test's tray seed (NML_STRIKE_BACK_SEED overrides). Unseeded, a rare roll (9 hits, 1 block) wiped the
## defender before it could strike back, so no prompt came up; seed 1207 replays exactly that, seed 1 leaves it standing.
const STRIKE_BACK_SEED := 1

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _armed := false
var _pending_seen := 0
var _table_illegal_seen := 0
var _ledger_seen := 0


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	_main._autosave_controller.set_lesson_paused(true)
	CoreActivation.ai_charges = 0
	_pending_seen = 0


func after_test() -> void:
	if _armed:
		RosterSweep.disarm(_main)
		_armed = false
	CoreActivation._charge_landing = false
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## One AI charge pair (table vs door): `Att` (seat 2, `models`) from x = 0 at `Def` (seat 1, `foe_models`) at `gap_in`.
func _pair(s: int, models: int, foe_models: int, gap_in: float, foe_attacks := 1) -> Dictionary:
	var att_fn := func() -> GameUnit:
		return ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": models, "x_in": 0.0}, true),
			BLADE.merged({"count": models}))
	var foe_fn := func() -> GameUnit:
		var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": foe_models, "x_in": gap_in, "z_step_in": 1.4}, true),
			BLADE.merged({"count": foe_models, "attacks": foe_attacks}))
		# Ties in the casualty pick break on the last float bit (table node vs core): nudge every defender by its own few thousandths.
		for i in foe.models.size():
			(foe.models[i] as ModelInstance).node.global_position.z += float((i * 7) % 5) * 0.0001
		return foe
	return await RosterSweep.charge(_main, att_fn, foe_fn, s, {"key": "pair|%d|%d|%d|%.1f|%d" % [s, models, foe_models, gap_in, foe_attacks],
		"bypass_slice": true})


func _sweep(name: String, models: int, foe_models: int, gap_in: float, foe_attacks := 1) -> void:
	var seeds := int(OS.get_environment("NML_ONE_CORE_SEEDS")) if OS.has_environment("NML_ONE_CORE_SEEDS") else 16
	var bad: Array = []
	var hurt := 0
	for s in seeds:
		var res := await _pair(s, models, foe_models, gap_in, foe_attacks)
		hurt += foe_models - int(res["core"]["alive"][1])
		if not bool(res["taken"]):
			bad.append("seed %d: the door took it %d times (table run %d)" % [s, res["core"]["core"], res["table"]["core"]])
		for d in res["diffs"]:
			bad.append("seed %d: %s" % [s, d])
	print("CHARGE_DOOR %s seeds=%d hurt=%d mismatches=%d" % [name, seeds, hurt, bad.size()])
	assert_int(hurt).override_failure_message("no seed hurt the defender: the sweep compares nothing").is_greater(0)
	assert_array(bad).override_failure_message("core vs table:\n" + "\n".join(bad.slice(0, 8))).is_empty()


## Both sides survive: the strikes, the strike back, the result, the loser's morale and the charger's 1" step back.
func test_a_plain_charge_both_sides_standing() -> void:
	await _sweep("standing", 5, 8, 7.0)


## A small defender the charge wipes out: the winner's consolidation move.
func test_a_plain_charge_that_wipes_the_defender_out() -> void:
	await _sweep("wipe", 8, 2, 6.0)


## M1: a 10-model unit on either side is the door's (the size cap `MELEE_MAX_MODELS` is gone; the 10+ consolidation is the core's, the
## named accepted difference of #3025: where the winner stands is a free choice). RED on main: refused `size`, the table fights it.
func test_a_ten_model_unit_is_the_doors() -> void:
	for sides in [[10, 2], [5, 10]]:
		var res := await _pair(0, sides[0], sides[1], 6.0)
		assert_int(int(res["core"]["core"])).override_failure_message("the door did not take a %d v %d charge" % sides).is_equal(1)
		assert_array(res["refusals"]).is_empty()
		for k in ["wounds", "alive", "shaken", "fatigued"]:
			assert_that(res["core"][k]).override_failure_message("%d v %d %s: core %s, table %s" % [sides[0], sides[1], k, res["core"][k],
				res["table"][k]]).is_equal(res["table"][k])


## M1: a charge under a rules epoch older than 73 is the door's too: the core keeps its old legs (ADR 0002), no table melee is left to
## take it. RED on main: refused `old_epoch` below 73.
func test_a_charge_under_an_old_epoch_is_the_doors_too() -> void:
	var before: int = AiActRecorder.rules_epoch
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 5, "x_in": 0.0}, true), BLADE.merged({"count": 5}, true))
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": 8, "x_in": 7.0}, true), BLADE.merged({"count": 8, "attacks": 1}, true))
	var report := {"unit": att, "target": foe, "action": AiDecision.Action.CHARGE, "moved": true}
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	assert_array(CoreActivation.charge_refusals(_main, att, report)).override_failure_message("epoch 72 is the door's").is_empty()
	AiActRecorder.rules_epoch = before
	assert_array(CoreActivation.charge_refusals(_main, att, report)).override_failure_message("the current epoch is the door's").is_empty()
	RosterSweep.free_units(_main, [att, foe])


## Plan E-25: an AI charge at a HUMAN defender is the door's too: the core asks the strike-back (E-24) and `drive` answers it with
## the table's own prompt, asked once; `strike` and `hold` both land, the one line is said once. RED: the `human_defender`
## clause back in `charge_refusals`, or no probe in `pending_choices` -> no prompt, the charger always struck back.
func test_a_human_defender_answers_the_strike_back_once() -> void:
	_main.solo_ai_slots = {2: true}
	for answer in [true, false]:
		var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 5, "x_in": 0.0}, true), BLADE.merged({"count": 5}, true))
		var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": 8, "x_in": 7.0}, true), BLADE.merged({"count": 8, "attacks": 1}, true))
		att.unit_properties["moved_round"] = 1   # the AI body stamps it before the hand-over (roster sweep)
		var report := {"unit": att, "target": foe, "action": AiDecision.Action.CHARGE, "moved": true}
		assert_array(CoreActivation.charge_refusals(_main, att, report)).override_failure_message("a human defender is the door's").is_empty()
		var n: int = _main.battle_log.entries().size()
		var alive_before := att.get_alive_models().size()
		_main.seed_tray_rng(int(OS.get_environment("NML_STRIKE_BACK_SEED")) if OS.has_environment("NML_STRIKE_BACK_SEED") else STRIKE_BACK_SEED)
		CoreActivation.reset_all(_main)   # the door captures its own board (run_ai_charge)
		var out: Array = []
		(func() -> void: out.append(await CoreActivation.run_ai_charge(_main, att, report))).call()
		var asked := 0
		for _i in 600:
			if not out.is_empty():
				break
			for node: Node in _main.get_tree().root.find_children("*", "", true, false):
				if node is PromptCard and not node.is_queued_for_deletion() and (node as PromptCard)._outcome.is_empty():
					asked += 1
					(node as PromptCard).resolve(answer)
			await get_tree().process_frame
		assert_bool(not out.is_empty() and bool(out[0])).override_failure_message("the door did not resolve the charge").is_true()
		assert_int(asked).override_failure_message("the strike-back prompt must come up exactly once").is_equal(1)
		var text := ""
		for i in range(n, _main.battle_log.entries().size()):
			text += str((_main.battle_log.entries()[i] as Dictionary)["text"]) + "\n"
		var line := "Def strikes back" if answer else "Def holds — no strike back"
		assert_int(text.count(line)).override_failure_message("'%s' once in:\n%s" % [line, text]).is_equal(1)
		if not answer:
			assert_int(att.get_alive_models().size()).override_failure_message("a held strike-back kills nobody").is_equal(alive_before)
		CoreActivation.reset_all(_main)   # releases the door's board
		RosterSweep.free_units(_main, [att, foe])


# ---- D-PAR1 (docs/one_core/PARITY_RULING.md): the charge compare by the parity ruling, and the 3.6.1 alias pairs through the AI door ----


func _seeds() -> int:
	return int(OS.get_environment("NML_ONE_CORE_SEEDS")) if OS.has_environment("NML_ONE_CORE_SEEDS") else 16


## The dice tap and the sweep's arming (AI seats, batch tray, table fidelity), once per test.
func _arm() -> void:
	if not _armed:
		RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
		_armed = true


## One AI charge, door vs table, read by D-PAR1: `Att` (5 models, `att_rules` of `att_faction`) at `Def` (8 models, `foe_rules` of
## `foe_faction`) 7" away. `nearer`: a one-model enemy 4.8" off the charger's start (inside its charge band, nearer than `Def`), so
## `Def` is not the closest valid target. `foe_moved`: `Def` activated and moved this round (its own-activation stamp). The slice is
## bypassed (the door takes every unit, as the sweep's core half) and the charge move is recorded in the movement ledger as the AI
## body records it (`body_move`; false only for the control that shows the closest legs need it).
func _dpar1_pair(s: int, att_rules: Array, att_faction: String, foe_rules: Array, foe_faction: String, nearer := false,
		foe_moved := false, body_move := true) -> Dictionary:
	_arm()
	var att_fn := func() -> GameUnit:
		return ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 5, "x_in": 0.0, "rules": att_rules,
			"faction_folder": att_faction}, true), BLADE.merged({"count": 5}, true))
	var foe_fn := func() -> GameUnit:
		var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": 8, "x_in": 7.0, "z_step_in": 1.4,
			"rules": foe_rules, "faction_folder": foe_faction}, true), BLADE.merged({"count": 8, "attacks": 1}, true))
		for i in foe.models.size():   # the casualty-pick tie break, as `_pair`
			(foe.models[i] as ModelInstance).node.global_position.z += float((i * 7) % 5) * 0.0001
		if foe_moved:
			foe.unit_properties["act_moved_round"] = _main.opr_army_manager.current_round
		return foe
	var opts := {"bypass_slice": true, "body_move": body_move, "dump_dir": ProjectSettings.globalize_path(DICE),
		"key": "dpar1|%d|%s|%s|%s|%s|%s|%s|%s" % [s, att_rules, att_faction, foe_rules, foe_faction, nearer, foe_moved, body_move]}
	if nearer:
		opts["extra_spec"] = func() -> Array:
			return [ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Near", "models": 1, "x_in": -4.0}, true),
				BLADE.merged({"count": 1, "attacks": 1}, true))]
	return await RosterSweep.charge(_main, att_fn, foe_fn, s, opts)


## One leg of an alias pair over every seed: each charge must be D-PAR1 EQUAL and taken by the door. `on` must be in the TABLE's lines
## on at least one seed, `off` on none (the leg exercises what it names: the rule acts, or stays shut). `gaps`: a FINDING pinned by name
## (LOG_GAPS): the core applies the rule with the table's dice and state but names it in no line. A seed whose only class is LOG-MISSING
## of exactly pinned names is not counted bad; the pin must show on some seed (the core naming it fails the leg: drop the pin then).
## Every seed where the table fought (a melee result line) must have read at least one roll on each half. `morale_target` > 0: on every
## seed whose table lines say `on`, Def's morale rolls on both halves are rolled against exactly that target.
func _dpar1_leg(leg: String, att_rules: Array, att_faction: String, foe_rules: Array, foe_faction: String, nearer: bool, foe_moved: bool,
		on: String, off: String, morale_target := 0) -> Array:
	var bad: Array = []
	var seen_on := 0
	var gaps: Array = LOG_GAPS.get(leg, [])
	var seen_gap := 0
	var pend := 0
	for s in _seeds():
		var res := await _dpar1_pair(s, att_rules, att_faction, foe_rules, foe_faction, nearer, foe_moved)
		var text := "\n".join(res["table"]["lines"])
		seen_on += 1 if on != "" and text.contains(on) else 0
		pend += 0 if (res["dpar1"]["pending"] as Dictionary).is_empty() else 1
		for half in ["table", "core"]:
			if text.contains("Melee result:") and (res[half]["rolls"] as Array).is_empty():
				bad.append("%s seed %d: the table fought and the tap read no %s roll" % [leg, s, half])
			var morale: Array = (res[half]["rolls"] as Array).filter(func(r: Dictionary) -> bool:
				return str(r["kind"]) == "morale" and RosterSweep._side_of(res[half], str(r["owner"])) == "foe")
			if morale_target > 0 and text.contains(on) and (morale.is_empty() or morale.any(func(r: Dictionary) -> bool: return int(r["target"]) != morale_target)):
				bad.append("%s seed %d: %s Def morale %s, not against %d+" % [leg, s, half, morale, morale_target])
		if off != "" and text.contains(off):
			bad.append("%s seed %d: the table says '%s' on a leg that must not" % [leg, s, off])
		if int(res["core"]["core"]) != 1:
			bad.append("%s seed %d: the door did not take the charge (%s)" % [leg, s, res["core"]["core"]])
		var d: Dictionary = res["dpar1"]
		_table_illegal_seen += 0 if (d.get("table_illegal", {}) as Dictionary).is_empty() else 1   # TABLE-ILLEGAL: reported, never the core's verdict
		_ledger_seen += 0 if (d.get("ledger", []) as Array).is_empty() else 1
		var pinned: bool = str(d["verdict"]) == "LOG-MISSING" and (d["classes"] as Dictionary).size() == 1 \
			and (d["classes"]["LOG-MISSING"] as Array).all(func(n: String) -> bool: return gaps.has(n))
		seen_gap += 1 if pinned else 0
		if str(d["verdict"]) != "EQUAL" and not pinned:
			bad.append("%s seed %d: %s %s" % [leg, s, d["verdict"], d["classes"]])
	if on != "" and seen_on == 0:
		bad.append("%s: no seed's table lines say '%s' - the leg compares nothing" % [leg, on])
	if not gaps.is_empty() and seen_gap == 0:
		bad.append("%s: the pinned LOG-MISSING %s shows on no seed - the core names it now, drop the pin" % [leg, gaps])
	_pending_seen += pend
	print("CHARGE_DPAR1 %s seeds=%d on=%d log_gap=%d %s pending=%d table_illegal=%d ledger=%d bad=%d" % [leg, _seeds(), seen_on, seen_gap, gaps,
		pend, _table_illegal_seen, _ledger_seen, bad.size()])
	_table_illegal_seen = 0
	_ledger_seen = 0
	return bad


func _assert_legs(bad: Array) -> void:
	if RosterSweep.DPAR1_PENDING_ILLEGAL != ILLEGAL_PINS:
		bad.append("the compare exempts %s, pinned %s" % [RosterSweep.DPAR1_PENDING_ILLEGAL, ILLEGAL_PINS])
	if _pending_seen == 0:
		bad.append("the pinned shared %s shows on no seed of these legs - drop the pin" % [ILLEGAL_PINS])
	assert_array(bad).override_failure_message("door vs table by D-PAR1:\n" + "\n".join(bad.slice(0, 10))).is_empty()


## The instrument can fail: one real charge (Brutal at the closest target, a seed whose table lines name it), equal unplanted, then each
## planted fault on the CORE half alone. RED with a faces-only / target-reading / strict-lines / name-blind compare: (d2) passes a
## faces-only compare, (d) fails one that reads the printed target, (b) fails the strict one, (i) passes one that finds a rule name
## inside a unit's own name or a longer rule name.
func test_the_dpar1_compare_reports_each_planted_fault() -> void:
	# The base: a seed whose table names Brutal and a loser, both sides strike (two different charger rolls, a target roll after the first).
	var base: Dictionary = {}
	for s in _seeds():
		var res := await _dpar1_pair(s, ["Brutal"], "orc_marauders", [], "robot_legions")
		var said := "\n".join(res["table"]["lines"])
		var rs: Array = res["core"]["rolls"]
		var mine: Array = range(rs.size()).filter(func(i: int) -> bool: return str(rs[i]["owner"]).contains("Att"))
		var theirs: Array = range(rs.size()).filter(func(i: int) -> bool: return str(rs[i]["owner"]).contains("Def"))
		if not (said.contains("Brutal: charged the closest enemy") and said.contains(" loses the melee") and mine.size() >= 2
				and rs[mine[0]] != rs[mine[1]] and _foe_roll_between(mine, theirs) >= 0):
			continue
		base = res
		break
	assert_bool(base.is_empty()).override_failure_message("no seed whose table lines name Brutal and a loser with both sides striking").is_false()
	if base.is_empty():
		return
	var t: Dictionary = base["table"]
	var c: Dictionary = base["core"]
	assert_str(str(RosterSweep.compare_charge_dpar1(t, c)["verdict"])).override_failure_message("unplanted: %s" % [base["dpar1"]]).is_equal("EQUAL")
	assert_int((c["rolls"] as Array).size()).override_failure_message("the tap read no core roll").is_greater(0)
	# (a) A core line removed: the rule the table names is LOG-MISSING.
	var a := c.duplicate(true)
	a["lines"] = (a["lines"] as Array).filter(func(l: String) -> bool: return not l.contains("Brutal"))
	var va := RosterSweep.compare_charge_dpar1(t, a)
	assert_str(str(va["verdict"])).override_failure_message("(a) removed line: %s" % [va]).is_equal("LOG-MISSING")
	assert_array((va["classes"] as Dictionary).get("LOG-MISSING", [])).contains(["Brutal"])
	# (b) A core line reworded (the rule still named) and the lines reordered: equal.
	var b := c.duplicate(true)
	b["lines"] = (b["lines"] as Array).map(func(l: String) -> String:
		return l.replace("charged the closest enemy — bonus hits on unmodified 6s", "extra hits on natural sixes (closest target)"))
	(b["lines"] as Array).reverse()
	var vb := RosterSweep.compare_charge_dpar1(t, b)
	assert_bool(b["lines"] != c["lines"]).override_failure_message("(b) the rewording changed no line").is_true()
	assert_str(str(vb["verdict"])).override_failure_message("(b) reworded line: %s" % [vb]).is_equal("EQUAL")
	assert_str(str(RosterSweep.compare_charge(t, b)["first_diff"])).override_failure_message("(b) the strict compare reads lines").is_equal("lines")
	# (c) One face of the charger's first roll swapped: RULE-UNEQUAL.
	var cc := c.duplicate(true)
	var r0: Dictionary = (cc["rolls"] as Array)[0]
	(r0["faces"] as Array)[0] = int(r0["faces"][0]) % 6 + 1
	var vc := RosterSweep.compare_charge_dpar1(t, cc)
	assert_str(str(vc["verdict"])).override_failure_message("(c) swapped face: %s" % [vc]).is_equal("RULE-UNEQUAL")
	# (d) A roll's printed target moved, the faces and every die's success unchanged: a roll label (D-PAR1 item 5), EQUAL with a note.
	var dd := c.duplicate(true)
	var label := _retarget(dd["rolls"], 0)
	assert_array(label).override_failure_message("(d) no roll whose target can move with every success kept").is_not_empty()
	var vd := RosterSweep.compare_charge_dpar1(t, dd)
	print("CHARGE_DPAR1 plant (d) label %s: %s" % [label, vd])
	assert_str(str(vd["verdict"])).override_failure_message("(d) label %s: %s" % [label, vd]).is_equal("EQUAL")
	assert_bool(label.is_empty() or (vd["free"] as Array).any(func(x: String) -> bool: return x.ends_with("label: table %d+, core %d+" % label))) \
		.override_failure_message("(d) no label note: %s" % [vd]).is_true()
	# (d2) A roll's target moved so that exactly one die's success flips, the faces unchanged: RULE-UNEQUAL.
	var d2 := c.duplicate(true)
	var flip := _retarget(d2["rolls"], 1)
	assert_array(flip).override_failure_message("(d2) no roll with one die on the edge").is_not_empty()
	var vd2 := RosterSweep.compare_charge_dpar1(t, d2)
	assert_str(str(vd2["verdict"])).override_failure_message("(d2) one success flipped %s: %s" % [flip, vd2]).is_equal("RULE-UNEQUAL")
	# (e) The core names a rule of the units the table does not: wording (D-PAR1 FREE-CHOICE), EQUAL with a note.
	var extra_name := ""
	for n in c["rule_names"]:   # the same two units: the frozen table half does not repeat the universe
		if not RosterSweep._named_in(t["lines"], str(n)):
			extra_name = str(n)
			break
	assert_str(extra_name).override_failure_message("(e) every rule name is in the table's lines").is_not_empty()
	var e := c.duplicate(true)
	(e["lines"] as Array).append("COMBAT|%s: a line the table does not say" % extra_name)
	var ve := RosterSweep.compare_charge_dpar1(t, e)
	assert_str(str(ve["verdict"])).override_failure_message("(e) core-only name: %s" % [ve]).is_equal("EQUAL")
	assert_array(ve["free"]).contains(["core-only name: %s" % extra_name])
	# (f) Roll order: two different rolls of one side swapped is RULE-UNEQUAL; the other side's roll moved between them is free.
	var rolls: Array = c["rolls"]
	var mine: Array = range(rolls.size()).filter(func(i: int) -> bool: return str(rolls[i]["owner"]).contains("Att"))
	var theirs: Array = range(rolls.size()).filter(func(i: int) -> bool: return str(rolls[i]["owner"]).contains("Def"))
	if mine.size() >= 2 and rolls[mine[0]] != rolls[mine[1]]:
		var f1 := c.duplicate(true)
		var tmp: Variant = f1["rolls"][mine[0]]
		f1["rolls"][mine[0]] = f1["rolls"][mine[1]]
		f1["rolls"][mine[1]] = tmp
		var vf1 := RosterSweep.compare_charge_dpar1(t, f1)
		assert_str(str(vf1["verdict"])).override_failure_message("(f) one side's rolls swapped: %s" % [vf1]).is_equal("RULE-UNEQUAL")
	var j := _foe_roll_between(mine, theirs)
	if j >= 0:
		# The charger's first roll moved past the target's next one: each side's own order unchanged, only the interleaving.
		var f2 := c.duplicate(true)
		var moved: Variant = (f2["rolls"] as Array).pop_at(mine[0])
		(f2["rolls"] as Array).insert(j, moved)
		var vf2 := RosterSweep.compare_charge_dpar1(t, f2)
		assert_str(str(vf2["verdict"])).override_failure_message("(f) the sides' rolls interleaved otherwise: %s" % [vf2]).is_equal("EQUAL")
	# (g) The melee's loser flipped in the result line: RULE-UNEQUAL (the outcome, not the wording).
	var g := c.duplicate(true)
	g["lines"] = (g["lines"] as Array).map(func(l: String) -> String:
		return l.replace("Def loses the melee", "Att loses the melee") if l.contains("Def loses the melee") else l.replace("Att loses the melee", "Def loses the melee"))
	assert_bool(g["lines"] != c["lines"]).override_failure_message("(g) no loser in the result line").is_true()
	if g["lines"] != c["lines"]:
		var vg := RosterSweep.compare_charge_dpar1(t, g)
		assert_str(str(vg["verdict"])).override_failure_message("(g) loser flipped: %s" % [vg]).is_equal("RULE-UNEQUAL")
	# (h) State, legality and the RNG: a flipped Shaken is RULE-UNEQUAL, a core-only overlap ILLEGAL-CHOICE, the RNG elsewhere UNKNOWN.
	var h1 := c.duplicate(true)
	h1["shaken"] = (h1["shaken"] as Array).map(func(x: bool) -> bool: return not x)
	assert_str(str(RosterSweep.compare_charge_dpar1(t, h1)["verdict"])).is_equal("RULE-UNEQUAL")
	var h2 := c.duplicate(true)
	(h2["illegal"] as Array).append({"kind": "overlap", "model": 0, "other_model": 1, "by_in": 0.3})
	assert_str(str(RosterSweep.compare_charge_dpar1(t, h2)["verdict"])).is_equal("ILLEGAL-CHOICE")
	var t2 := t.duplicate(true)   # an overlap the table's end shares is still the core's illegal end
	(t2["illegal"] as Array).append({"kind": "overlap", "model": 0, "other_model": 1, "by_in": 0.3})
	assert_str(str(RosterSweep.compare_charge_dpar1(t2, h2)["verdict"])).override_failure_message("(h) shared overlap").is_equal("ILLEGAL-CHOICE")
	var near := {"kind": "enemy_within_1in", "model": 0, "other_model": 1, "by_in": 0.2}   # the pinned kind: shared only as often
	(t2["illegal"] as Array).append(near)
	var c2 := c.duplicate(true)
	(c2["illegal"] as Array).append(near)
	assert_str(str(RosterSweep.compare_charge_dpar1(t, c2)["verdict"])).override_failure_message("(h) core-only 1in").is_equal("ILLEGAL-CHOICE")
	t2["illegal"] = (t2["illegal"] as Array).filter(func(x: Dictionary) -> bool: return str(x["kind"]) != "overlap")
	var v2 := RosterSweep.compare_charge_dpar1(t2, c2)
	assert_str(str(v2["verdict"])).override_failure_message("(h) shared 1in: %s" % [v2]).is_equal("EQUAL")
	assert_bool((v2["pending"] as Dictionary).has("enemy_within_1in")).is_true()
	var h3 := c.duplicate(true)
	h3["rng"] = int(h3["rng"]) + 1
	assert_str(str(RosterSweep.compare_charge_dpar1(t, h3)["verdict"])).is_equal("UNKNOWN")
	# A half without the dice tap is refused, never read as equal.
	var u := c.duplicate(true)
	u["tapped"] = false
	assert_str(str(RosterSweep.compare_charge_dpar1(t, u)["verdict"])).is_equal("INSTRUMENT")
	# (i) A rule name inside a unit's own name or a longer rule name names nothing: the charger called "Brutal Boyz" and the core's Brutal
	# line dropped is LOG-MISSING Brutal; "Havocbound" said only inside the core's "Enhanced Havocbound" line is LOG-MISSING Havocbound.
	var ti := t.duplicate(true)
	var ci := a.duplicate(true)
	for x: Dictionary in [ti, ci]:
		x["owners"]["att"] = ["Brutal Boyz"]
		x["rule_names"] = (x.get("rule_names", []) as Array) + ["Enhanced Havocbound", "Havocbound"]   # the frozen half carries none
		(x["lines"] as Array).append_array(["COMBAT|Brutal Boyz strikes Def", "COMBAT|Enhanced Havocbound: AP(+1)"])
	(ti["lines"] as Array).append("COMBAT|Havocbound: AP(+1) at the closest target")
	var vi := RosterSweep.compare_charge_dpar1(ti, ci)
	assert_array((vi["classes"] as Dictionary).get("LOG-MISSING", [])).override_failure_message("(i) names: %s" % [vi]).contains(["Brutal", "Havocbound"])


## Plants (d) and (d2): moves the target of the first roll whose success changes on exactly `flips` dice for some other target in
## [2, 6], the faces unchanged. Returns [the printed target before, after], or [] when no roll allows it.
func _retarget(rolls: Array, flips: int) -> Array:
	for r: Dictionary in rolls:
		var t := clampi(int(r["target"]), 2, 6)
		for to in range(2, 7):
			if to != t and (r["faces"] as Array).filter(func(f: Variant) -> bool: return (int(f) >= t) != (int(f) >= to)).size() == flips:
				var before := int(r["target"])
				r["target"] = to
				return [before, to]
	return []


## The index of the target's first roll after the charger's first one, when no other charger roll lies between them (-1 when none):
## moving the charger's first roll past it changes the interleaving and neither side's own order.
func _foe_roll_between(mine: Array, theirs: Array) -> int:
	var later: Array = theirs.filter(func(i: int) -> bool: return i > int(mine[0]))
	if later.is_empty() or (mine.size() >= 2 and int(mine[1]) < int(later[0])):
		return -1
	return int(later[0])


## 3.6.1 (epoch 110, #4089): a Surge alias pays on a charge at the closest valid target only (judged on the board before the move).
func test_a_surge_alias_pair_is_equal_at_the_closest_and_beside_a_nearer_enemy() -> void:
	var bad := await _dpar1_leg("Brutal closest", ["Brutal"], "orc_marauders", [], "robot_legions", false, false,
		"Brutal: charged the closest enemy", "")
	bad += await _dpar1_leg("Brutal nearer", ["Brutal"], "orc_marauders", [], "robot_legions", true, false, "", "Brutal: charged")
	_assert_legs(bad)


## 3.6.1 (#4091): a Shred alias pays only against the closest valid target.
func test_a_shred_alias_pair_is_equal_at_the_closest_and_beside_a_nearer_enemy() -> void:
	var bad := await _dpar1_leg("Warbound closest", ["Warbound"], "war_disciples", [], "robot_legions", false, false, "Warbound: ", "")
	bad += await _dpar1_leg("Warbound nearer", ["Warbound"], "war_disciples", [], "robot_legions", true, false, "", "Warbound: ")
	_assert_legs(bad)


## 3.6.1 (#4093): a not-moved Stealth alias holds on a charge while the target has not activated and moved this round.
func test_a_stealth_alias_pair_is_equal_with_the_target_unmoved_and_moved() -> void:
	var bad := await _dpar1_leg("Changebound unmoved", [], "robot_legions", ["Changebound"], "change_disciples", false, false,
		"Changebound -1", "")
	bad += await _dpar1_leg("Changebound moved", [], "robot_legions", ["Changebound"], "change_disciples", false, true, "", "Changebound -1")
	_assert_legs(bad)


## 3.6.1 (#4002): the Guarded family holds while the unit has not moved this round.
func test_a_guarded_pair_is_equal_with_the_target_unmoved_and_moved() -> void:
	var bad := await _dpar1_leg("Guarded unmoved", [], "robot_legions", ["Guarded"], "blessed_sisters", false, false, "+1 Defense", "")
	bad += await _dpar1_leg("Guarded moved", [], "robot_legions", ["Guarded"], "blessed_sisters", false, true, "", "+1 Defense")
	_assert_legs(bad)


## The same five Warding dice in the recorded table and the live core charge.
func test_warding_dice_report_ignored_wounds_in_both_charge_logs() -> void:
	var pair := await _dpar1_pair(0, [], "robot_legions", ["Knightborn"], "knight_brothers")
	for half in ["table", "core"]:
		assert_str("\n".join(pair[half]["lines"])).contains("6 4 3 2 1 → 1 wound ignored (6+)")


## 3.6.1 (#4056): Warding (Knightborn) holds its 6+ while the unit has not moved this round.
func test_a_warding_pair_is_equal_with_the_target_unmoved_and_moved() -> void:
	var bad := await _dpar1_leg("Knightborn unmoved", [], "robot_legions", ["Knightborn"], "knight_brothers", false, false,
		"Warding: Def ignores wounds on 6+", "no 6+ ignore")
	bad += await _dpar1_leg("Knightborn moved", [], "robot_legions", ["Knightborn"], "knight_brothers", false, true,
		"Warding: no 6+ ignore", "ignores wounds on 6+")
	_assert_legs(bad)


## A core half that names no alias of the Warding family (Knightborn, Regeneration) still fails the reader: the family bridge only
## accepts the printed alias of a name the table says, it never hides a missing rule.
func test_a_missing_warding_rule_is_still_log_missing() -> void:
	var pair := await _dpar1_pair(0, [], "robot_legions", ["Knightborn"], "knight_brothers")
	var core: Dictionary = pair["core"].duplicate(true)
	core["lines"] = (core["lines"] as Array).map(func(l: String) -> String:
		return l.replace("Knightborn", "it").replace("Regeneration", "it"))
	var v := RosterSweep.compare_charge_dpar1(pair["table"], core)
	assert_str(str(v["verdict"])).override_failure_message("missing Warding family: %s" % [v]).is_equal("LOG-MISSING")
	assert_array((v["classes"] as Dictionary).get("LOG-MISSING", [])).contains(["Regeneration"])


## 3.6.1 (#4099): the Valiant family's morale share holds while the unit has not moved this round.
func test_a_valiant_pair_is_equal_with_the_target_unmoved_and_moved() -> void:
	var bad := await _dpar1_leg("Valiant unmoved", [], "robot_legions", ["Valiant"], "battle_brothers", false, false,
		"Def loses the melee", "Banner: Def gets no +1", int(SIDE["quality"]) - 1)
	# The moved leg's morale is against the plain Quality (no +1): pinned, so a silent +1 kept on one half shows (#4285 review).
	bad += await _dpar1_leg("Valiant moved", [], "robot_legions", ["Valiant"], "battle_brothers", false, true,
		"Banner: Def gets no +1 — it activated and moved this round", "", int(SIDE["quality"]))
	_assert_legs(bad)


## 3.6.1 (#4095): a Versatile Warrior picks on a charge at the closest valid target only.
func test_a_versatile_warrior_pair_is_equal_at_the_closest_and_beside_a_nearer_enemy() -> void:
	var bad := await _dpar1_leg("Versatile closest", ["Versatile Warrior"], "battle_brothers", [], "robot_legions", false, false,
		"Att picks", "")
	bad += await _dpar1_leg("Versatile nearer", ["Versatile Warrior"], "battle_brothers", [], "robot_legions", true, false, "", "Att picks")
	_assert_legs(bad)


## 3.6.1 (#4081/#4088): Havocbound's AP(+1) pays against the closest valid target; the Boost (Enhanced Havocbound) pays always.
func test_a_havocbound_and_boost_pair_is_equal_at_the_closest_and_beside_a_nearer_enemy() -> void:
	var bad := await _dpar1_leg("Havocbound closest", ["Havocbound"], "havoc_brothers", [], "robot_legions", false, false, "Havocbound", "")
	bad += await _dpar1_leg("Havocbound nearer", ["Havocbound"], "havoc_brothers", [], "robot_legions", true, false, "", "Havocbound")
	bad += await _dpar1_leg("Boost nearer", ["Havocbound", "Enhanced Havocbound"], "havoc_brothers", [], "robot_legions", true, false,
		"Enhanced Havocbound", "")
	_assert_legs(bad)


## The closest legs can fail: without the AI body's record of the charge move in the movement ledger (`body_move` off) the table judges
## the closest valid target on the board AFTER the move and pays Brutal beside a nearer enemy, which the core (the board before the move,
## 3.6.1) does not: RULE-UNEQUAL. So an equal nearer leg above is the rule read alike, not a leg that cannot differ.
func test_the_nearer_leg_is_unequal_without_the_bodys_ledger_record() -> void:
	var paid := 0
	for s in _seeds():
		var res := await _dpar1_pair(s, ["Brutal"], "orc_marauders", [], "robot_legions", true, false, false)
		if not "\n".join(res["table"]["lines"]).contains("Brutal: charged the closest enemy"):
			continue   # no unmodified 6: the bonus adds nothing on this seed
		paid += 1
		assert_str(str(res["dpar1"]["verdict"])).override_failure_message("seed %d: %s" % [s, res["dpar1"]]).is_equal("RULE-UNEQUAL")
		if paid == 2:
			break
	assert_int(paid).override_failure_message("the table never paid Brutal beside the nearer enemy without the ledger record").is_equal(2)
