extends GdUnitTestSuite
## CC-12: the cast door's table side. The same planned cast runs twice on fresh units and the same tray seed: once through the
## table's `_solo_resolve_ai_casts` (the old path), once through `CoreActivation.run_ai` with the report marked `cast_door`
## (the core resolves the cast from one capture, the door shows and lands it). Both must leave the same lines, tray rolls with
## their legs (12c), unit state, spell records and tokens, caster tokens, `pre` block (12c) and the same combat-stage cards in
## the same order (12b); a hit buff / debuff is on the table before the volley starts (12a), the next capture carries it.
## Real: the main scene, NmlCore, the table's resolver, tray, stage and landing code. Constructed: alien_hives units with a
## real spell book (Terror Seeker, Infuse Bloodthirst, Psychic Blast). Nothing sets `cast_door` outside this suite yet (CC-13a).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

const MYSTIC := {"key": "my", "player": 1, "name": "Mystic", "models": 1, "quality": 4, "defense": 4, "tough": 1,
	"x_in": 0.0, "z_step_in": 1.2, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives",
	"rules": ["Caster"]}
const FOE := {"key": "foe", "player": 2, "name": "Foe", "models": 6, "quality": 4, "defense": 4, "tough": 1,
	"x_in": 8.0, "z_step_in": 1.3, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives",
	"rules": []}
const STAFF := {"name": "Staff", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const TERROR_SEEKER := {"name": "Terror Seeker", "threshold": 1, "range_in": 12,
	"target": {"side": "friendly", "count": 1, "kind": "unit"},
	"effect": {"kind": "buff", "grants_rule": "Hit & Run Fighter", "duration": "once"}}
const BLOODTHIRST := {"name": "Infuse Bloodthirst", "threshold": 1, "range_in": 12,
	"target": {"side": "enemy", "count": 3, "kind": "unit"},
	"effect": {"kind": "debuff", "grants_rule": "Unpredictable Fighter", "duration": "once", "beneficiary": "attackers"}}
const PSYCHIC_BLAST := {"name": "Psychic Blast", "threshold": 1, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["AP(2)"]}}
## A spell the core's spell book does not hold: its probe refuses it before any die (the table casts it from the planner's entry).
const UNKNOWN_BOLT := {"name": "Unknown Bolt", "threshold": 1, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 3, "weapon_rules": []}}
const TERRIFYING_FURY := {"name": "Terrifying Fury", "threshold": 1, "range_in": 18, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "utility"}}
const SEEDS: Array[int] = [0, 1, 2, 3, 8, 11]


## The recording stub (the presentation test's): the real stage, every call written down with what the table shows then.
class StageRec extends CombatStage:
	var main: Node
	var calls: Array = []

	func activation_begin(headline: String) -> void:
		calls.append("begin %s" % headline)
		super.activation_begin(headline)

	func phase(title: String) -> void:
		var toast: String = main._solo_toast.text if is_instance_valid(main._solo_toast) else ""
		if not _pending.is_empty():
			calls.append("phase %s | announce %d | toast %s | lines %s" % [title, (main._solo_live_announce as Array).size(), toast, " / ".join(_pending)])
		await super.phase(title)

	func activation_end() -> void:
		calls.append("end")
		super.activation_end()


static var _CONSUMED := RegEx.create_from_string(" / \"[^\"]+\" on [^ ]+ is consumed \\(applies once\\)")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _rec: StageRec
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 1)
	_main.solo_controller.last_move_paths = []
	_main._solo_both_ai = true
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	GraphicsSettings.combat_stage_hold_s = 0.0
	_rec = StageRec.new()
	_rec.main = _main
	_rec.force_for_tests = true
	_main.add_child(_rec)
	_main.combat_stage = _rec
	CoreActivation._env = 1
	CoreActivation._cast_env = -1
	CoreActivation.cast_probe_refusals = 0
	CoreActivation.cast_probe_reasons.clear()


func after_test() -> void:
	CoreActivation._cast_env = -1
	AiActRecorder.rules_epoch = _epoch_before
	AiActRecorder._stream = null
	AiActRecorder._checked = false
	AiActRecorder._header_written = false
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	GraphicsSettings.combat_stage_hold_s = 2.5
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## One activation on fresh units: the caster (a rifle when `shoot`), the foe (six models, or gone for `fizzle`). `mode`: "table" =
## the table's resolvers; "run_ai" = `CoreActivation.run_ai` with the report marked `cast_door` (CC-12); "body" = the AI body's own
## seams behind the switch (CC-13a): `takes_ai_activation`, `_solo_ai_casts` (the probe), `_solo_ai_core_call`; "sub" = the same seams
## for an activation the one call does not take (`opts.charge`: a Charge; `opts.rules`: the caster's rules, e.g. a pre-attack beat), whose
## casts go through the casts-alone call (`run_casts`, one-core-cast K1). `opts.dangerous`
## = a Dangerous block under the caster (the test the body owes) (the core's when it takes the activation, else the table pays it before the casts).
## Returns everything both paths must agree on.
func _run(spell: Dictionary, seed: int, mode: String, opts := {}) -> Dictionary:
	var door := mode != "table"
	var shoot: bool = bool(opts.get("shoot", false))
	var spec: Dictionary = MYSTIC.merged({"faction_folder": str(opts["faction"])}, true) if opts.has("faction") else MYSTIC
	if opts.has("rules"):
		spec = spec.merged({"rules": opts["rules"]}, true)
	var caster := ParityTable._make_unit(_main, spec, RIFLE if shoot else STAFF)   # `faction`: the book the caster's spell comes from (utility spells live in other factions)
	var foe := ParityTable._make_unit(_main, FOE.merged({"models": int(opts.get("foe_models", 6))}, true), {})
	if bool(opts.get("fizzle", false)):
		Harness._kill_models(foe, foe.models.size())
	var painted := {}   # a Dangerous block under the caster: the core rolls the test from the captured board, the table's forced dice match
	var dangerous := 0
	if bool(opts.get("dangerous", false)):
		painted = Harness._paint_cover(_main, caster, _main.terrain_overlay.TerrainType.DANGEROUS)
		dangerous = OPRArmyManager.dangerous_dice_for(caster)
	var on_self: bool = str((spell["target"] as Dictionary)["side"]) == "friendly"
	var cast := {"caster": caster, "caster_unit": caster, "name": str(spell["name"]), "spell": spell,
		"targets": [caster] if on_self else [foe], "boost": 0, "interference": 0, "base_target": 4, "threshold": 1,
		"owner_label": "AI (Mystic)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	if bool(opts.get("rush", false)):   # the planner's Rush: 8 in away from the foe (the table has moved it; the capture below is the start)
		report["action"] = AiDecision.Action.RUSH
		report["moved"] = true
	if bool(opts.get("charge", false)):   # a charging caster: casts before its charge, an action the one call does not take
		report["action"] = AiDecision.Action.CHARGE
		report["target"] = foe
	var out_takes := false
	var out_marked := false
	var runs_before := CoreActivation.ai_runs
	var subs_before := [CoreActivation.cast_sub_taken, CoreActivation.cast_fallbacks]
	var shots: Array = []
	if shoot:
		for pr in AiShooting.profiles_in_range([(caster.source_data as OPRApiClient.OPRUnit).weapons[0]], float(FOE["x_in"])):
			shots.append({"member": caster, "quality": caster.get_quality(), "alive": caster.get_alive_count(),
				"max": caster.models.size(), "reach": float(RIFLE["range_in"]), "profile": pr})
	_main._solo_spell_tokens_active.clear()
	caster.casts_current = 1 if shoot else 3   # a spare token would feed the core's modelled spell rider on the volley (#3110, pending epoch 93)
	var h := CoreActivation.capture(_main) if door else 0   # the tokens BEFORE the plan's spend: the core pays them itself
	caster.spend_caster_points(1)   # the planner pays the attempt at plan time
	if bool(opts.get("rush", false)):
		for m in caster.models:
			(m as ModelInstance).node.global_position += Vector3(-8.0 * 0.0254, 0.0, 0.0)
		caster.unit_properties["moved_round"] = _main.opr_army_manager.current_round   # the table's own stamp of a move
	_main._solo_act_flags = _main._solo_unit_flags()   # the AI body's own, taken before the Dangerous test
	var pre_path := "user://cast_door_pre_%s.jsonl" % ("door" if door else "table")
	AiActRecorder._stream = FileAccess.open(pre_path, FileAccess.WRITE)
	AiActRecorder._checked = true
	AiActRecorder._header_written = true
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	CoreShadow.tap.clear()
	CoreShadow.tapping = true
	_rec.calls.clear()
	_main.seed_tray_rng(seed)
	if mode == "run_ai":
		report["cast_door"] = true
		var ran: bool = await CoreActivation.run_ai(_main, caster, report, foe if shoot else null, h, shots, not shoot)
		assert_bool(ran).override_failure_message("the door refused the cast activation").is_true()
		_main.solo_controller._core_node_ready().release(h)
	elif mode == "body" or mode == "sub":
		_main._solo_core_ai_h = h
		if dangerous > 0:
			report["dangerous_dice"] = dangerous
		var takes: bool = CoreActivation.takes_ai_activation(_main, caster, report)
		out_takes = takes
		if dangerous > 0 and takes:
			report["core_dangerous"] = dangerous   # the body's deferral: the core's one call pays it
		elif dangerous > 0:
			await _main._run_ai_dangerous(caster, dangerous)
		await _main._solo_ai_casts(caster, report, takes)
		if opts.get("no_core_call", false):
			_main._solo_core_ai_h = 0   # the call cannot run (no board): the fallback owes the casts
		await _main._solo_ai_core_call(caster, report, foe if shoot else null, shots)
		out_marked = report.has("cast_door")
		SoloHarness.release_ai_board(_main, h)   # a recapture (`table_paid`) replaced the body's board: both go
	else:
		if dangerous > 0:
			await _main._run_ai_dangerous(caster, dangerous)
		await _main._solo_resolve_ai_casts(report)
	CoreShadow.tapping = false
	_main.battle_log.entry_added.disconnect(tap)
	(AiActRecorder._stream as FileAccess).close()
	AiActRecorder._stream = null
	var pre: Array = []
	for l in FileAccess.get_file_as_string(pre_path).split("\n", false):
		pre.append(l)
	var rolls: Array = CoreShadow.tap.map(func(r: Dictionary) -> String: return "%s|%s|%dx%d+|%s|%s" % [
		str(r["leg"]), str(r["kind"]), int(r["count"]), int(r["target"]), str(r["owner"]),
		",".join((r["faces"] as Array).map(func(f: Variant) -> String: return str(int(f))))])
	CoreShadow.tap.clear()
	# The consume line of a once record the volley spent is the volley door's own (`_land_buffs` at the delta, inside the stage's
	# last card; the table writes it outside the cards): not a cast difference, the lines list above still compares it.
	var cards: Array = _rec.calls.map(func(c: String) -> String:
		return _CONSUMED.sub(c, "", true))
	var out := {"lines": lines, "rolls": rolls, "final": Harness._final([caster, foe]), "rng": Harness._rng_state(_main),
		"mods": Harness._spell_state(_main, [caster, foe]), "tokens": caster.casts_current, "pre": pre,
		"takes": out_takes, "marked": out_marked, "core_ran": CoreActivation.ai_runs - runs_before, "cards": cards,
		"sub_taken": CoreActivation.cast_sub_taken - int(subs_before[0]), "fallbacks": CoreActivation.cast_fallbacks - int(subs_before[1]), "ledger": AiActRecorder._ledger_of(caster).get("buffs", []).size()
			+ AiActRecorder._ledger_of(foe).get("buffs", []).size()}
	for gu in [caster, foe]:
		_main._solo_spell_mods.erase((gu as GameUnit).get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._unpaint_cover(_main, painted)
	Harness._free_units(_main, [caster, foe])
	await _main.get_tree().process_frame
	return out


## The first field two runs differ in, as text; "" = equal.
func _diff(table: Dictionary, door: Dictionary) -> String:
	for k in ["lines", "rolls", "final", "rng", "mods", "tokens", "pre", "ledger", "cards"]:   # `takes` / `marked` are the switch's own
		if table[k] != door[k]:
			var a: Array = table[k] if table[k] is Array else [table[k]]
			var b: Array = door[k] if door[k] is Array else [door[k]]
			return "%s\n table %s\n door  %s" % [k, "\n       ".join(PackedStringArray(a.map(func(v: Variant) -> String: return str(v)))),
				"\n       ".join(PackedStringArray(b.map(func(v: Variant) -> String: return str(v))))]
	return ""


func _grid(spell: Dictionary, opts := {}, mode := "run_ai") -> Array:
	var bad: Array = []
	var landed := 0
	for s in (opts.get("seeds", SEEDS) as Array):
		var table := await _run(spell, s, "table", opts)
		var door := await _run(spell, s, mode, opts)
		landed += 1 if (door["rolls"] as Array).size() > 0 else 0
		var d := _diff(table, door)
		if d != "":
			bad.append("%s seed %d: %s" % [spell["name"], s, d])
		if mode == "body" and (not bool(door["takes"]) or bool(door["marked"]) or int(door["core_ran"]) != 1):
			bad.append("%s seed %d: takes %s, mark left %s, core ran %d (must be 1: the core resolved the casts, not the table's fallback)" % [
				spell["name"], s, door["takes"], door["marked"], door["core_ran"]])
		if mode == "sub" and (bool(door["takes"]) or int(door["sub_taken"]) != 1 or int(door["fallbacks"]) != 0):
			bad.append("%s seed %d: takes %s, casts-alone calls %d, fallbacks %d (must be 0 / 1 / 0: the core resolved the casts)" % [
				spell["name"], s, door["takes"], door["sub_taken"], door["fallbacks"]])
	if not bool(opts.get("fizzle", false)):
		assert_int(landed).override_failure_message("no activation rolled a die").is_greater(0)
	return bad


## 12a + 12b + 12c: a buff on the caster itself, a debuff on the foe, a damage spell, a fizzle, each over seeds that pass and
## fail the 4+ die. (The cast-then-volley case left with the table's AI volley: the table side has no volley to compare.)
func test_a_cast_through_the_door_is_the_table_cast(timeout := 600000) -> void:
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER))
	bad.append_array(await _grid(BLOODTHIRST))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"foe_models": 10}))
	bad.append_array(await _grid(BLOODTHIRST, {"fizzle": true}))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()


## 12a: a hit buff is on the table when the activation is done and the NEXT capture of the board carries it; a miss lands
## nothing. RED without the landing (neither the stage's nor the delta's): no record, no token, the ledger of the capture empty.
func test_a_hit_buff_is_on_the_table_and_in_the_next_capture() -> void:
	var hit := 0
	for s in SEEDS:
		var door := await _run(TERROR_SEEKER, s, "run_ai")
		var passed: bool = int(str((door["rolls"] as Array)[0]).get_slice("|", 4)) >= 4   # the cast die's face against its 4+
		hit += 1 if passed else 0
		assert_int(int(door["ledger"])).override_failure_message("seed %d: rolls %s ledger %s" % [s, door["rolls"], door["ledger"]]) \
			.is_equal(1 if passed else 0)
	assert_int(hit).override_failure_message("no seed passed the 4+ die: the test proved nothing").is_greater(0)


## 12a: the delta's `buffs_gained` lands what the stage did not (a drive with no presentation of its own), once; a name no
## planned cast explains is reported (push_error) and writes nothing; a cast the stage landed already is no news.
func test_the_delta_lands_a_gained_buff_once() -> void:
	var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
	_main._solo_spell_tokens_active.clear()
	var cast := {"caster": caster, "caster_unit": caster, "name": "Terror Seeker", "spell": TERROR_SEEKER, "targets": [caster]}
	var cx := CoreActivation.cast_context(_main, {"casts": [cast]})
	var done := {"cx": cx}
	CoreActivation._land_spell_buffs(_main, caster, {"buffs_gained": ["Terror Seeker"]}, done)
	CoreActivation._land_spell_buffs(_main, caster, {"buffs_gained": ["Terror Seeker"]}, done)   # no news the second time
	assert_int((_main._solo_spell_mods.get(caster.get_instance_id(), []) as Array).size()).override_failure_message("one record").is_equal(1)
	assert_int(_main._solo_spell_tokens_active.size()).override_failure_message("one token").is_equal(1)
	_main._solo_spell_mods.erase(caster.get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._free_units(_main, [caster])


## CC-13a: with the switch ON the AI body's own seams take the cast: `takes_ai_activation`, the probe, the core's one call. The same
## cases as the door grid above, through `_solo_ai_casts` + `_solo_ai_core_call` instead of a hand-marked `run_ai`; the Dangerous
## test the body owes rides the core's call and is thrown BEFORE the cast die, as the table pays it. Equal to the table path.
func test_the_body_takes_a_cast_through_the_switch(timeout := 600000) -> void:
	CoreActivation._cast_env = 1
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {}, "body"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"foe_models": 10}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {"fizzle": true}, "body"))
	# seed 3's Dangerous die is a 1 that destroys the one-model caster: the door's destroyed-unit lines differ from the table's there
	# (the volley door's own, `e2e_one_core_ai_dangerous_test`), not a cast matter
	bad.append_array(await _grid(TERROR_SEEKER, {"dangerous": true, "seeds": [0, 1, 2, 8, 11]}, "body"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message("a probe refused: %s" % str(CoreActivation.cast_probe_reasons)).is_equal(0)


## CC-13f: a UTILITY spell (the table: announce + token + the book's manual note, nothing mechanical) is taken by the door: Terrifying
## Fury of a Daemons of War caster, through the body's seams, equal to the table (lines incl. the manual note, rolls, records, tokens,
## stage cards) and resolved by the core, over seeds that pass and fail the 4+ die.
func test_a_utility_spell_is_taken_by_the_door(timeout := 600000) -> void:
	CoreActivation._cast_env = 1
	var bad: Array = await _grid(TERRIFYING_FURY, {"faction": "daemons_of_war"}, "body")
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message("a probe refused: %s" % str(CoreActivation.cast_probe_reasons)).is_equal(0)


## one-core-cast DOOR (OD-C1, AI half): a planned spell the core refuses before any die (its book lacks it) is HELD, never cast on
## the table: the Dangerous test the table pays still comes first, no cast die is thrown, one line names the core's reason, the
## census counts it (`held_cast`) and the planner's spend stands. RED on main: the table casts it (a cast die, no held line).
## With `NML_ONE_CORE_CAST=0` the table still casts it (the A/B lever until the DROP).
func test_a_refused_cast_is_held_not_cast_on_the_table() -> void:
	CoreActivation._cast_env = 1
	for s in [0, 1, 2]:
		var held_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))
		var body := await _run(UNKNOWN_BOLT, s, "body", {"dangerous": true})
		var rolls: Array = body["rolls"]
		assert_bool(bool(body["takes"]) and not bool(body["marked"])).override_failure_message("taken by the predicate, not by the probe").is_true()
		assert_bool(str(rolls[0]).begins_with("dangerous|")).override_failure_message("the Dangerous test comes first: %s" % str(rolls)).is_true()
		assert_bool(rolls.any(func(r: String) -> bool: return r.begins_with("cast|"))).override_failure_message("seed %d: a cast die was thrown: %s" % [s, str(rolls)]).is_false()
		assert_bool((body["lines"] as Array).any(func(l: Variant) -> bool: return str(l).contains("the rules core cannot resolve its cast") and str(l).ends_with("held"))) \
			.override_failure_message("seed %d: no held line: %s" % [s, str(body["lines"])]).is_true()
		assert_int(int(body["tokens"])).override_failure_message("seed %d: the planned spend does not stand" % s).is_equal(2)
		assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))).is_equal(held_before + 1)
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message(str(CoreActivation.cast_probe_reasons)).is_equal(3)
	CoreActivation._cast_env = 0
	var table := await _run(UNKNOWN_BOLT, 0, "body", {"dangerous": true})
	assert_bool((table["rolls"] as Array).any(func(r: String) -> bool: return r.begins_with("cast|"))).override_failure_message("the lever OFF no longer casts on the table").is_true()


## A caster that RUSHES is taken too: the door used to take a Rush only for a unit that moves through, so every rushing caster stayed on
## the table (23 of the 25 casting activations never asked of the door in a 10-game soak). The planner's Rush (8 in, inside the 12 in
## allowance) then the casts, through the body's seams, equal to the table: lines, rolls, units (positions included), records, tokens.
## The core must have resolved them (`core_ran`), not the fallback.
func test_a_rushing_caster_is_taken_by_the_door(timeout := 600000) -> void:
	CoreActivation._cast_env = 1
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {"rush": true}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {"rush": true}, "body"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"rush": true, "foe_models": 10}, "body"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
	assert_bool(CoreActivation.takes_action(caster, AiDecision.Action.RUSH)).override_failure_message("every Rush is taken by the AI door").is_true()
	assert_bool(CoreActivation.takes_action(caster, AiDecision.Action.RUSH, true)).is_true()
	assert_bool(CoreActivation.takes_action(caster, AiDecision.Action.CHARGE, true)).override_failure_message("a Charge caster is another door").is_false()
	Harness._free_units(_main, [caster])


## A copy of the shipped deny slice with a test group that refuses the Utility Buff primitive (`on`), or the shipped slice back.
func _refuse_utility_buff(on: bool) -> void:
	CoreSlice.path_override = ""
	if on:
		var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CoreSlice.DENY_PATH))
		cfg["groups"]["test_refused_utility_buff"] = {"primitives": ["Utility Buff"], "kind": "test"}
		var f := FileAccess.open("user://cast_door_refused_slice.json", FileAccess.WRITE)
		f.store_string(JSON.stringify(cfg))
		f.close()
		CoreSlice.path_override = "user://cast_door_refused_slice.json"
	CoreSlice.reset_cache()


## one-core-cast K1.2: the casts of an AI activation the one call does not take - a charging caster, a caster whose unit carries a
## slice-refused rule (Unpredictable Fighter Mark) - go through the core's casts-alone call (`run_casts`) on the table's board: equal to
## the table (lines, rolls with their legs, units, records, tokens, stage cards, `pre` block) over the seeds that pass and fail the die,
## for a buff, a debuff on three foes, a damage spell, a fizzle and a Dangerous test the table paid first. RED on main: the table casts
## (no casts-alone call exists).
func test_casts_the_one_call_does_not_take_go_through_the_core(timeout := 900000) -> void:
	CoreActivation._cast_env = -1   # the default: ON
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {"charge": true}, "sub"))
	_refuse_utility_buff(true)   # one-core-beats DOOR-2b lifted the beat group; a test group keeps this caster slice-refused
	bad.append_array(await _grid(TERROR_SEEKER, {"rules": ["Caster", "Unpredictable Fighter Mark"]}, "sub"))
	_refuse_utility_buff(false)
	bad.append_array(await _grid(BLOODTHIRST, {"charge": true}, "sub"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"charge": true, "foe_models": 10}, "sub"))
	bad.append_array(await _grid(BLOODTHIRST, {"charge": true, "fizzle": true}, "sub"))
	bad.append_array(await _grid(TERROR_SEEKER, {"charge": true, "dangerous": true, "seeds": [0, 1, 2, 8, 11]}, "sub"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()


## one-core-cast C1: a caster with a rifle on a Dangerous block plans a spell the core refuses (its book lacks it). The
## probe refuses the casts, so the table pays the test and the cast is held (one-core-cast DOOR) - and the volley is still the core's: `_solo_ai_casts` marks the report
## `table_paid`, the one call recaptures the board and throws the volley's hit die. RED on main: `run_ai` refuses the volley of a casting
## report the probe refused (`cast and not cast_taken and not paid`), the volley is held and no hit die is thrown.
func test_a_refused_probe_leaves_the_volley_to_the_core(timeout := 300000) -> void:
	CoreActivation._cast_env = -1
	for s in [0, 1, 2]:
		var body := await _run(UNKNOWN_BOLT, s, "body", {"dangerous": true, "shoot": true})
		var rolls: Array = body["rolls"]
		assert_bool(bool(body["takes"]) and not bool(body["marked"])).override_failure_message("seed %d: taken by the predicate, refused by the probe" % s).is_true()
		assert_bool(str(rolls[0]).begins_with("dangerous|")).override_failure_message("seed %d: the Dangerous test comes first: %s" % [s, str(rolls)]).is_true()
		assert_int(int(body["core_ran"])).override_failure_message("seed %d: the core did not fire the volley: %s" % [s, str(rolls)]).is_equal(1)
		var cast_at := -1
		var hit_at := -1
		for i in rolls.size():
			if cast_at < 0 and str(rolls[i]).begins_with("cast|"):
				cast_at = i
			if hit_at < 0 and str(rolls[i]).begins_with("main|attack|1x4+|AI (Mystic)|"):
				hit_at = i
		assert_bool(cast_at < 0 and hit_at > 0).override_failure_message(
			"seed %d: the cast is not held or no volley hit die follows: %s" % [s, str(rolls)]).is_true()


## one-core-cast K1.5 through the door: the AoF rows and the AI-body rows the table recorded in golden_cast_more.json (a caster
## carrying a pre-attack beat, a Surprise Attack bearer, a moved caster, a Dangerous test first) replayed through the core's casts-alone
## call (`run_casts`) on the same seeds: every case is taken and leaves the table's lines, rolls with their legs, units, rng and spell
## records. RED on main: there is no casts-alone call.
func test_the_body_and_aof_rows_through_the_casts_alone_call_equal_the_tables_record(timeout := 900000) -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.CAST_MORE_FAMILY))
	var names: Array = Harness.CAST_BODY_ROWS + Harness.CAST_AOF_ROWS
	var sub := want.duplicate(true)
	sub["cases"] = (want["cases"] as Array).filter(func(c: Variant) -> bool: return names.has(str((c as Dictionary)["scenario"])))
	var got := {"schema": want["schema"], "family": want["family"], "provenance": Harness.provenance(), "cases": []}
	var untaken: Array = []
	for sc in Harness.cast_more_scenarios().filter(func(sc: Variant) -> bool: return names.has(str((sc as Dictionary)["name"]))):
		for seed in sc["seeds"]:
			var rec: Dictionary = await Harness._run_ai_cast_case(_main, sc, int(seed), true)
			if not bool(rec.get("door", false)):
				untaken.append("%s:%d" % [sc["name"], seed])
			rec.erase("door")
			(got["cases"] as Array).append(rec)
	assert_int((sub["cases"] as Array).size()).override_failure_message("the fixture lacks the K1.5 rows").is_equal(names.size() * 4)
	assert_array(untaken).override_failure_message("the core did not take: %s" % str(untaken)).is_empty()
	var problems := Harness.compare(sub, got)
	assert_array(problems).override_failure_message("\n".join(problems.slice(0, 6))).is_empty()


## CC-13a: with the switch OFF nothing changes: the activation is not taken (CC-2c's line), no mark, the table casts.
func test_the_switch_off_keeps_the_old_path() -> void:
	CoreActivation._cast_env = 0
	var table := await _run(TERROR_SEEKER, 0, "table")
	var body := await _run(TERROR_SEEKER, 0, "body")
	assert_str(_diff(table, body)).is_empty()
	assert_bool(bool(body["takes"]) or bool(body["marked"])).is_false()
	assert_int(CoreActivation.cast_probe_refusals).is_equal(0)


## CC-13a: a marked activation whose core call cannot run (no board) owes the casts: the fallback pays the test and casts on the
## table, the activation's old order.
func test_a_core_call_that_cannot_run_leaves_the_casts_to_the_table() -> void:
	CoreActivation._cast_env = 1
	for s in [0, 1]:
		var table := await _run(TERROR_SEEKER, s, "table", {"dangerous": true})
		var body := await _run(TERROR_SEEKER, s, "body", {"dangerous": true, "no_core_call": true})
		assert_str(_diff(table, body)).override_failure_message("seed %d: %s" % [s, _diff(table, body)]).is_empty()
		assert_bool(bool(body["takes"]) and not bool(body["marked"])).is_true()


## CC-15 prep: the door's census for the soak. Casting activations seen at the body's cast slot, the probe's takes, its refusals (with
## the core's reason) and the marked activations whose core call could not run, all in the census file the soak reads.
func test_the_door_counts_what_it_takes_refuses_and_falls_back_for_the_soak() -> void:
	CoreActivation._cast_env = 1
	CoreActivation.cast_seen = 0
	CoreActivation.cast_taken = 0
	CoreActivation.cast_fallbacks = 0
	CoreActivation.cast_probe_refusals = 0
	CoreActivation.cast_probe_reasons = []
	CoreActivation.cast_not_asked = {}
	CoreActivation.cast_sub_taken = 0
	CoreActivation.cast_sub_refusals = 0
	CoreActivation.cast_sub_reasons = []
	await _run(TERROR_SEEKER, 0, "body")   # taken
	await _run(UNKNOWN_BOLT, 0, "body")   # refused by the probe before any die
	await _run(TERROR_SEEKER, 0, "body", {"no_core_call": true})   # taken, the core call cannot run: the table casts after all
	CoreActivation._cast_env = 0
	await _run(TERROR_SEEKER, 0, "body")   # the switch is off: seen, not asked
	var path := ProjectSettings.globalize_path("user://cc15_census.json")
	var saved := OS.get_environment("NML_TABLE_CENSUS")
	OS.set_environment("NML_TABLE_CENSUS", path)
	CoreActivation.dump_legacy()
	OS.set_environment("NML_TABLE_CENSUS", saved)
	var door: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string(path)) as Dictionary).get("cast_door", {})
	assert_int(int(door.get("seen", -1))).is_equal(4)
	assert_int(int(door.get("taken", -1))).is_equal(2)
	assert_int(int(door.get("fallbacks", -1))).is_equal(1)
	assert_int(int(door.get("probe_refusals", -1))).is_equal(1)
	assert_int((door.get("reasons", []) as Array).size()).is_equal(1)
	assert_str(str((door["reasons"] as Array)[0])).contains("has no spell named")
	assert_int(int((door.get("not_asked", {}) as Dictionary).get("switch_off", -1))).is_equal(1)
	# one-core-cast K1: the casts the one call could not run went through the casts-alone call; the refused spell was refused there too
	assert_int(int(door.get("sub_taken", -1))).is_equal(1)
	assert_int(int(door.get("sub_refusals", -1))).is_equal(1)
	assert_str(str(door.get("sub_reasons", []))).contains("has no spell named")
	# why a casting activation is not asked: no board, a unit the slice refuses (a test group refuses Precision Tag since one-core-beats
	# DOOR-2b lifted the beat group), an action the door does not take
	CoreActivation._cast_env = 1
	CoreActivation.cast_not_asked = {}
	var plain := ParityTable._make_unit(_main, MYSTIC, STAFF)
	var mender := ParityTable._make_unit(_main, MYSTIC.merged({"key": "mn", "name": "Mender", "faction_folder": "jackals", "rules": ["Caster", "Precision Tag"]}, true), STAFF)
	var report := {"action": AiDecision.Action.HOLD, "casts": [{}]}
	CoreActivation.note_cast_not_asked(_main, plain, report)   # no handle
	_main._solo_core_ai_h = CoreActivation.capture(_main)
	_refuse_utility_buff(true)
	CoreActivation.note_cast_not_asked(_main, mender, report)   # a Precision Tag carrier: the slice refuses it first
	_refuse_utility_buff(false)
	CoreActivation.note_cast_not_asked(_main, plain, {"action": AiDecision.Action.CHARGE, "casts": [{}]})
	_main.solo_controller._core_node_ready().release(_main._solo_core_ai_h)
	_main._solo_core_ai_h = 0
	assert_dict(CoreActivation.cast_not_asked).is_equal({"no_handle": 1, "unit:unit_rule:Precision Tag": 1, "action:%d" % AiDecision.Action.CHARGE: 1})


## One-core-beats 3.5b: a casting activation carrying a pre-attack beat (Mend here) is taken by the AI door's single
## core call (no `beat_primitive` refusal in `cast_not_asked`) and runs casts then Mend in core order.
func test_a_casting_unit_with_a_pre_attack_beat_is_taken_in_core_order() -> void:
	CoreActivation._cast_env = 1
	CoreActivation.cast_not_asked = {}
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "battle_brothers", "Protective Dome")
	var mender := ParityTable._make_unit(_main, MYSTIC.merged({
		"key": "mn", "name": "Mender", "faction_folder": "battle_brothers", "models": 2, "tough": 3, "rules": ["Caster", "Mend"]
	}, true), STAFF)
	var foe := ParityTable._make_unit(_main, FOE, {})
	(mender.models[1] as ModelInstance).wounds_current = 1
	mender.casts_current = 2
	var cast := {"caster": mender, "caster_unit": mender, "name": str(spell["name"]), "spell": spell,
		"targets": [mender], "boost": 0, "interference": 0, "base_target": 4, "threshold": 1,
		"owner_label": "AI (Mender)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	var h := CoreActivation.capture(_main)
	mender.spend_caster_points(1)
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	CoreShadow.tap.clear()
	CoreShadow.tapping = true
	_main.seed_tray_rng(0)
	var runs_before := CoreActivation.ai_runs
	var res: Dictionary = await SoloHarness.ai_cast_and_beats(_main, mender, report, h)
	CoreShadow.tapping = false
	_main.battle_log.entry_added.disconnect(tap)
	var rolls: Array = CoreShadow.tap.duplicate()
	CoreShadow.tap.clear()
	var wounds_after: int = (mender.models[1] as ModelInstance).wounds_current
	SoloHarness.clear_spell_mods(_main)
	Harness._free_units(_main, [mender, foe])
	assert_bool(bool(res["takes"])).override_failure_message("a Mend caster must be taken by takes_ai_activation").is_true()
	assert_bool(CoreActivation.cast_not_asked.has("beat_primitive")).override_failure_message("beat_primitive refusal must be gone: %s" % [CoreActivation.cast_not_asked]).is_false()
	assert_bool(bool(res["marked"])).override_failure_message("probe_casts must mark cast_door for a Mend caster").is_true()
	assert_int(CoreActivation.ai_runs - runs_before).override_failure_message("core one-call must run for a Mend caster").is_equal(1)
	var cast_idx := -1
	var mend_idx := -1
	for i in rolls.size():
		var r: Dictionary = rolls[i]
		if cast_idx < 0 and str(r.get("leg", "")) == "cast":
			cast_idx = i
		if mend_idx < 0 and int(r.get("count", 0)) == 1 and int(r.get("target", 0)) == 1:
			mend_idx = i
	assert_bool(cast_idx >= 0 and mend_idx > cast_idx).override_failure_message("expected cast roll before Mend roll, got %s" % [rolls]).is_true()
	assert_int(lines.filter(func(l: String) -> bool: return l.contains("Mend:")).size()).is_equal(1)
	assert_int(wounds_after).override_failure_message("Mend must heal the wounded Tough model").is_greater(1)


const MORTAR := {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Indirect"]}
const INDIRECT_NOTE := "Indirect: Mystic did not Hold \u2014 its Indirect weapons need line of sight"


## The volley body's own call (`_run_ai_shooting`) after the cast slot: an Advancing caster with an Indirect weapon. `door` = the cast
## slot's probe marks the report and the core's call resolves casts and volley; else the table casts, then shoots. Returns the lines.
func _run_note(seed: int, door: bool, no_core := false) -> Array:
	var caster := ParityTable._make_unit(_main, MYSTIC, MORTAR)
	var foe := ParityTable._make_unit(_main, FOE, {})
	var cast := {"caster": caster, "caster_unit": caster, "name": str(BLOODTHIRST["name"]), "spell": BLOODTHIRST, "targets": [foe],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "owner_label": "AI (Mystic)", "interference_open": false,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"unit": caster, "action": AiDecision.Action.ADVANCE, "moved": true, "can_shoot": true, "casts": [cast]}
	_main.solo_controller.ai_slot = 1   # the caster (player 1) is the AI's: `_run_ai_shooting` picks the other side's Foe as its target
	_main.solo_controller.human_slot = 2
	_main._solo_spell_tokens_active.clear()
	caster.casts_current = 1
	var h := CoreActivation.capture(_main) if door else 0
	caster.spend_caster_points(1)
	_main._solo_act_flags = _main._solo_unit_flags()
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(seed)
	if door:
		_main._solo_core_ai_h = h
		var takes: bool = CoreActivation.takes_ai_activation(_main, caster, report)
		await _main._solo_ai_casts(caster, report, takes)
		assert_bool(report.has("cast_door")).override_failure_message("the probe did not take the activation: %s" % str(CoreActivation.cast_probe_reasons)).is_true()
		if no_core:
			_main._solo_core_ai_h = 0   # the core call cannot run: the table's fallback casts after the note's line was held
		await _main._run_ai_shooting(report)
		assert_bool(report.has("volley_note")).override_failure_message("the held note outlived the call").is_false()
		_main._solo_core_ai_h = 0
		_main.solo_controller._core_node_ready().release(h)
	else:
		await _main._solo_resolve_ai_casts(report)
		await _main._run_ai_shooting(report)
	_main.battle_log.entry_added.disconnect(tap)
	_main.solo_controller.ai_slot = 2
	_main.solo_controller.human_slot = 1
	for gu in [caster, foe]:
		_main._solo_spell_mods.erase((gu as GameUnit).get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._free_units(_main, [caster, foe])
	await _main.get_tree().process_frame
	return lines


## The lines up to and including the Indirect note ("" -> the whole list when it is missing): what the casts and the note must agree on.
## What follows (the volley's own lines: the table writes "To-hit vs ...: Indirect: no moved penalty", the core "Indirect: no moved penalty:
## <unit> shoots after moving") is a different matter, a volley-door line difference that casts do not touch.
func _until_note(lines: Array) -> Array:
	var texts := lines.map(func(l: Variant) -> String: return str(l).get_slice("|", 1))
	var at := texts.find(INDIRECT_NOTE)
	return lines.slice(0, at + 1) if at >= 0 else lines


## The Indirect note is the volley body's line, written before its core call; the table's order is casts, note, "<unit> fires at": with
## the cast door (taken, or handed back to the table when the core call cannot run) the note waits and lands there too. The note is
## written exactly once, and the casts' lines before it are the table's.
func test_the_indirect_note_keeps_the_tables_place_behind_the_casts() -> void:
	CoreActivation._cast_env = 1
	var bad: Array = []
	for s in SEEDS:
		var table := await _run_note(s, false)
		var texts := table.map(func(l: Variant) -> String: return str(l).get_slice("|", 1))
		if texts.count(INDIRECT_NOTE) != 1 or texts.find(INDIRECT_NOTE) < 4:
			bad.append("seed %d: the table's note is not after its casts (the fixture is wrong): %s" % [s, str(texts)])
			continue
		for variant in [false, true]:
			var door := await _run_note(s, true, variant)
			var d := _until_note(door)
			var t := _until_note(table)
			if d != t or door.map(func(l: Variant) -> String: return str(l).get_slice("|", 1)).count(INDIRECT_NOTE) != 1:
				bad.append("seed %d (core call can run: %s):\n table %s\n door  %s" % [s, not variant, str(t), str(d)])
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
