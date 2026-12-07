extends GdUnitTestSuite
## CC-12 / one-core-cast K2: the AI cast door through the rules core (`run_ai` one-call, body seams, and `run_casts`
## casts-alone sub-call). Every AI cast runs in the core; a refusal before any die is held with one battle-log line naming
## the core's reason, census key `held_cast`, and `push_error` (no table fallback; planned spend stands).
## Real: the main scene, NmlCore, tray, stage and landing code. Constructed: alien_hives / daemons_of_war units with
## real book spells (Terror Seeker, Infuse Bloodthirst, Psychic Blast, Terrifying Fury).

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
## A spell the core's spell book does not hold: its probe and casts-alone call refuse it before any die (held, no table dice).
const UNKNOWN_BOLT := {"name": "Unknown Bolt", "threshold": 1, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 3, "weapon_rules": []}}
const UNKNOWN_HELD_ERR := "CoreActivation.run_casts: Mystic - held (cast 0: Mystic has no spell named Unknown Bolt)"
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
	CoreActivation.cast_probe_refusals = 0
	CoreActivation.cast_probe_reasons.clear()


func after_test() -> void:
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


## One activation on fresh units: the caster (a rifle when `shoot`), the foe (six models, or gone for `fizzle`). `mode`:
## "run_ai" = `CoreActivation.run_ai` with the report marked `cast_door`; "body" = the AI body's seams (`takes_ai_activation`,
## `_solo_ai_casts`, `_solo_ai_core_call`); "sub" = the same seams for an activation the one call does not take (`opts.charge`,
## `opts.rules`), whose casts go through `run_casts`. `opts.dangerous` = a Dangerous block under the caster.
func _run(spell: Dictionary, seed: int, mode: String, opts := {}) -> Dictionary:
	var shoot: bool = bool(opts.get("shoot", false))
	var spec: Dictionary = MYSTIC.merged({"faction_folder": str(opts["faction"])}, true) if opts.has("faction") else MYSTIC
	if opts.has("rules"):
		spec = spec.merged({"rules": opts["rules"]}, true)
	var caster := ParityTable._make_unit(_main, spec, RIFLE if shoot else STAFF)
	var foe := ParityTable._make_unit(_main, FOE.merged({"models": int(opts.get("foe_models", 6))}, true), {})
	if bool(opts.get("fizzle", false)):
		Harness._kill_models(foe, foe.models.size())
	var painted := {}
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
	if bool(opts.get("rush", false)):
		report["action"] = AiDecision.Action.RUSH
		report["moved"] = true
	if bool(opts.get("charge", false)):
		report["action"] = AiDecision.Action.CHARGE
		report["target"] = foe
	var out_takes := false
	var out_marked := false
	var runs_before := CoreActivation.ai_runs
	var subs_before := CoreActivation.cast_sub_taken
	var shots: Array = []
	if shoot:
		for pr in AiShooting.profiles_in_range([(caster.source_data as OPRApiClient.OPRUnit).weapons[0]], float(FOE["x_in"])):
			shots.append({"member": caster, "quality": caster.get_quality(), "alive": caster.get_alive_count(),
				"max": caster.models.size(), "reach": float(RIFLE["range_in"]), "profile": pr})
	_main._solo_spell_tokens_active.clear()
	caster.casts_current = 1 if shoot else 3
	var h := CoreActivation.capture(_main)   # the tokens BEFORE the plan's spend: the core pays them itself
	caster.spend_caster_points(1)   # the planner pays the attempt at plan time
	if bool(opts.get("rush", false)):
		for m in caster.models:
			(m as ModelInstance).node.global_position += Vector3(-8.0 * 0.0254, 0.0, 0.0)
		caster.unit_properties["moved_round"] = _main.opr_army_manager.current_round
	_main._solo_act_flags = _main._solo_unit_flags()
	var pre_path := "user://cast_door_pre_%s.jsonl" % mode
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
	if dangerous > 0:
		report["dangerous_dice"] = dangerous
	if mode == "run_ai":
		report["cast_door"] = true
		var ran: bool = await CoreActivation.run_ai(_main, caster, report, foe if shoot else null, h, shots, not shoot)
		assert_bool(ran).override_failure_message("the door refused the cast activation").is_true()
		_main.solo_controller._core_node_ready().release(h)
	else:
		_main._solo_core_ai_h = h
		var takes: bool = CoreActivation.takes_ai_activation(_main, caster, report)
		out_takes = takes
		if dangerous > 0 and takes:
			report["core_dangerous"] = dangerous
		elif dangerous > 0:
			await _main._run_ai_dangerous(caster, dangerous)
		await _main._solo_ai_casts(caster, report, takes)
		if opts.get("no_core_call", false):
			_main._solo_core_ai_h = 0
		await _main._solo_ai_core_call(caster, report, foe if shoot else null, shots)
		out_marked = report.has("cast_door")
		SoloHarness.release_ai_board(_main, h)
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
	var cards: Array = _rec.calls.map(func(c: String) -> String:
		return _CONSUMED.sub(c, "", true))
	var out := {"lines": lines, "rolls": rolls, "final": Harness._final([caster, foe]), "rng": Harness._rng_state(_main),
		"mods": Harness._spell_state(_main, [caster, foe]), "tokens": caster.casts_current, "pre": pre,
		"takes": out_takes, "marked": out_marked, "core_ran": CoreActivation.ai_runs - runs_before, "cards": cards,
		"sub_taken": CoreActivation.cast_sub_taken - subs_before,
		"ledger": AiActRecorder._ledger_of(caster).get("buffs", []).size() + AiActRecorder._ledger_of(foe).get("buffs", []).size()}
	for gu in [caster, foe]:
		_main._solo_spell_mods.erase((gu as GameUnit).get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._unpaint_cover(_main, painted)
	Harness._free_units(_main, [caster, foe])
	await _main.get_tree().process_frame
	return out


## The first field two runs differ in, as text; "" = equal.
func _diff(ref: Dictionary, got: Dictionary) -> String:
	for k in ["lines", "rolls", "final", "rng", "mods", "tokens", "pre", "ledger", "cards"]:
		if ref[k] != got[k]:
			var a: Array = ref[k] if ref[k] is Array else [ref[k]]
			var b: Array = got[k] if got[k] is Array else [got[k]]
			return "%s\n ref %s\n got %s" % [k, "\n     ".join(PackedStringArray(a.map(func(v: Variant) -> String: return str(v)))),
				"\n     ".join(PackedStringArray(b.map(func(v: Variant) -> String: return str(v))))]
	return ""


## Compares `mode` ("body" or "sub") against `run_ai` on the exact same seeds (stripping sub-only options like `charge` /
## `rules` from the `run_ai` reference so both resolve the same cast leg).
func _grid(spell: Dictionary, opts := {}, mode := "body") -> Array:
	var bad: Array = []
	var landed := 0
	var ref_opts: Dictionary = opts.duplicate(true)
	ref_opts.erase("charge")
	ref_opts.erase("rules")
	ref_opts.erase("no_core_call")
	for s in (opts.get("seeds", SEEDS) as Array):
		var ref := await _run(spell, s, "run_ai", ref_opts)
		var door := await _run(spell, s, mode, opts)
		landed += 1 if (door["rolls"] as Array).size() > 0 else 0
		var d := _diff(ref, door)
		if d != "":
			bad.append("%s seed %d: %s" % [spell["name"], s, d])
		if mode == "body" and not bool(opts.get("no_core_call", false)) \
				and (not bool(door["takes"]) or bool(door["marked"]) or int(door["core_ran"]) != 1):
			bad.append("%s seed %d: takes %s, mark left %s, core ran %d (must be 1)" % [
				spell["name"], s, door["takes"], door["marked"], door["core_ran"]])
		if mode == "sub" and (bool(door["takes"]) or int(door["sub_taken"]) != 1):
			bad.append("%s seed %d: takes %s, casts-alone calls %d (must be 0 / 1)" % [
				spell["name"], s, door["takes"], door["sub_taken"]])
	if not bool(opts.get("fizzle", false)):
		assert_int(landed).override_failure_message("no activation rolled a die").is_greater(0)
	return bad


## 12a + 12b + 12c + CC-13a: the AI body's seams take buffs, debuffs, damage spells, fizzles and Dangerous-first casts
## through the core's one call, matching direct `run_ai` on lines, rolls, legs, units, records, tokens, pre block and cards.
func test_the_body_takes_a_cast_through_the_door(timeout := 600000) -> void:
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {}, "body"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"foe_models": 10}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {"fizzle": true}, "body"))
	bad.append_array(await _grid(TERROR_SEEKER, {"dangerous": true, "seeds": [0, 1, 2, 8, 11]}, "body"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message("a probe refused: %s" % str(CoreActivation.cast_probe_reasons)).is_equal(0)


## 12a: a hit buff is on the table when the activation is done and the NEXT capture of the board carries it; a miss lands
## nothing.
func test_a_hit_buff_is_on_the_table_and_in_the_next_capture() -> void:
	var hit := 0
	for s in SEEDS:
		var door := await _run(TERROR_SEEKER, s, "run_ai")
		var passed: bool = int(str((door["rolls"] as Array)[0]).get_slice("|", 4)) >= 4
		hit += 1 if passed else 0
		assert_int(int(door["ledger"])).override_failure_message("seed %d: rolls %s ledger %s" % [s, door["rolls"], door["ledger"]]) \
			.is_equal(1 if passed else 0)
	assert_int(hit).override_failure_message("no seed passed the 4+ die: the test proved nothing").is_greater(0)


## 12a: the delta's `buffs_gained` lands what the stage did not (a drive with no presentation of its own), once; a cast the
## stage landed already is no news.
func test_the_delta_lands_a_gained_buff_once() -> void:
	var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
	_main._solo_spell_tokens_active.clear()
	var cast := {"caster": caster, "caster_unit": caster, "name": "Terror Seeker", "spell": TERROR_SEEKER, "targets": [caster]}
	var cx := CoreActivation.cast_context(_main, {"casts": [cast]})
	var done := {"cx": cx}
	CoreActivation._land_spell_buffs(_main, caster, {"buffs_gained": ["Terror Seeker"]}, done)
	CoreActivation._land_spell_buffs(_main, caster, {"buffs_gained": ["Terror Seeker"]}, done)
	assert_int((_main._solo_spell_mods.get(caster.get_instance_id(), []) as Array).size()).override_failure_message("one record").is_equal(1)
	assert_int(_main._solo_spell_tokens_active.size()).override_failure_message("one token").is_equal(1)
	_main._solo_spell_mods.erase(caster.get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._free_units(_main, [caster])


## CC-13f: a UTILITY spell (Terrifying Fury of a Daemons of War caster) is taken by the door through the body's seams.
func test_a_utility_spell_is_taken_by_the_door(timeout := 600000) -> void:
	var bad: Array = await _grid(TERRIFYING_FURY, {"faction": "daemons_of_war"}, "body")
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message("a probe refused: %s" % str(CoreActivation.cast_probe_reasons)).is_equal(0)


## CC-13a / K2 (D4): a spell the core refuses before any die pays the owed Dangerous test first and then holds the cast
## (one held battle-log line naming the reason, census key `held_cast`, `push_error`, zero table cast/spell dice, spend stands).
func test_a_refused_probe_pays_dangerous_and_holds_the_cast() -> void:
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	CoreActivation.cast_sub_refusals = 0
	for s in [0, 1, 2]:
		var box := {}
		await assert_error(func() -> void:
			box["body"] = await _run(UNKNOWN_BOLT, s, "body", {"dangerous": true})).is_push_error(UNKNOWN_HELD_ERR)
		var body: Dictionary = box["body"]
		assert_bool(bool(body["takes"]) and not bool(body["marked"])).override_failure_message("taken by predicate, refused by probe").is_true()
		var rolls: Array = body["rolls"]
		assert_bool(not rolls.is_empty() and str(rolls[0]).begins_with("dangerous|")).override_failure_message(
			"Dangerous test must come first: %s" % str(rolls)).is_true()
		var cast_or_spell := rolls.filter(func(r: Variant) -> bool: return str(r).begins_with("cast|") or str(r).begins_with("spell|"))
		assert_array(cast_or_spell).override_failure_message("table rolled cast/spell dice: %s" % str(cast_or_spell)).is_empty()
		assert_int(int(body["tokens"])).override_failure_message("planned spend must stand").is_equal(2)
		var held := (body["lines"] as Array).filter(func(l: Variant) -> bool: return str(l).contains("held") and str(l).contains("has no spell named"))
		assert_int(held.size()).override_failure_message("seed %d: expected one held line: %s" % [s, str(body["lines"])]).is_equal(1)
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message(str(CoreActivation.cast_probe_reasons)).is_equal(3)
	assert_int(CoreActivation.cast_sub_refusals).is_equal(3)
	assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))).is_equal(3)


## A caster that RUSHES is taken too: the planner's Rush (8 in, inside the 12 in allowance) then the casts, through the
## body's seams, resolved by the core's one call.
func test_a_rushing_caster_is_taken_by_the_door(timeout := 600000) -> void:
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {"rush": true}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {"rush": true}, "body"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"rush": true, "foe_models": 10}, "body"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
	assert_bool(CoreActivation.takes_action(caster, AiDecision.Action.RUSH)).override_failure_message("a Rush without casts is taken").is_false()
	assert_bool(CoreActivation.takes_action(caster, AiDecision.Action.RUSH, true)).is_true()
	assert_bool(CoreActivation.takes_action(caster, AiDecision.Action.CHARGE, true)).override_failure_message("a Charge caster is another door").is_false()
	Harness._free_units(_main, [caster])


## one-core-cast K1.2: the casts of an AI activation the one call does not take - a charging caster, a caster carrying a
## pre-attack beat (Furious Buff) - go through `run_casts` on the table's board and match the one-call core path.
func test_casts_the_one_call_does_not_take_go_through_the_core(timeout := 900000) -> void:
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {"charge": true}, "sub"))
	bad.append_array(await _grid(TERROR_SEEKER, {"rules": ["Caster", "Furious Buff"]}, "sub"))
	bad.append_array(await _grid(BLOODTHIRST, {"charge": true}, "sub"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"charge": true, "foe_models": 10}, "sub"))
	bad.append_array(await _grid(BLOODTHIRST, {"charge": true, "fizzle": true}, "sub"))
	bad.append_array(await _grid(TERROR_SEEKER, {"charge": true, "dangerous": true, "seeds": [0, 1, 2, 8, 11]}, "sub"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	var caster := ParityTable._make_unit(_main, MYSTIC.merged({"rules": ["Caster", "Furious Buff"]}, true), STAFF)
	assert_bool(CoreActivation.cast_chain_clear(caster)).override_failure_message("Furious Buff is not a pre-attack beat").is_false()
	Harness._free_units(_main, [caster])


## one-core-cast C1 / K2: a caster with a rifle on a Dangerous block plans a spell the core refuses. The probe refuses the
## cast, the table pays the Dangerous test, `run_casts` holds the cast (no table dice), and the volley is still the core's
## on a recapture (`table_paid`).
func test_a_refused_probe_leaves_the_volley_to_the_core(timeout := 300000) -> void:
	for s in [0, 1, 2]:
		var box := {}
		await assert_error(func() -> void:
			box["body"] = await _run(UNKNOWN_BOLT, s, "body", {"dangerous": true, "shoot": true})).is_push_error(UNKNOWN_HELD_ERR)
		var body: Dictionary = box["body"]
		var rolls: Array = body["rolls"]
		assert_bool(bool(body["takes"]) and not bool(body["marked"])).override_failure_message("seed %d: refused by probe" % s).is_true()
		assert_bool(str(rolls[0]).begins_with("dangerous|")).override_failure_message("seed %d: Dangerous first: %s" % [s, str(rolls)]).is_true()
		assert_int(int(body["core_ran"])).override_failure_message("seed %d: core did not fire volley: %s" % [s, str(rolls)]).is_equal(1)
		var cast_or_spell := rolls.filter(func(r: Variant) -> bool: return str(r).begins_with("cast|") or str(r).begins_with("spell|"))
		assert_array(cast_or_spell).override_failure_message("seed %d: held cast rolled dice: %s" % [s, str(rolls)]).is_empty()
		var hit := rolls.any(func(r: Variant) -> bool: return str(r).begins_with("main|attack|1x4+|AI (Mystic)|"))
		assert_bool(hit).override_failure_message("seed %d: no volley hit die after held cast: %s" % [s, str(rolls)]).is_true()


## one-core-cast K1.5 through the door: the AoF rows and the AI-body rows the table recorded in golden_cast_more.json
## replayed through `run_casts` on the same seeds: every case is taken and matches the frozen table record.
func test_the_body_and_aof_rows_through_the_casts_alone_call_equal_the_tables_record(timeout := 900000) -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.CAST_MORE_FAMILY))
	var names: Array = Harness.CAST_BODY_ROWS + Harness.CAST_AOF_ROWS
	var sub := want.duplicate(true)
	sub["cases"] = (want["cases"] as Array).filter(func(c: Variant) -> bool: return names.has(str((c as Dictionary)["scenario"])))
	var got := {"schema": want["schema"], "family": want["family"], "provenance": Harness.provenance(), "cases": []}
	var untaken: Array = []
	for sc in Harness.cast_more_scenarios().filter(func(sc: Variant) -> bool: return names.has(str((sc as Dictionary)["name"]))):
		for seed in sc["seeds"]:
			var rec: Dictionary = await Harness._run_ai_cast_case(_main, sc, int(seed))
			if rec.has("error"):
				untaken.append("%s:%d (%s)" % [sc["name"], seed, str(rec["error"])])
			(got["cases"] as Array).append(rec)
	assert_int((sub["cases"] as Array).size()).override_failure_message("the fixture lacks the K1.5 rows").is_equal(names.size() * 4)
	assert_array(untaken).override_failure_message("the core did not take: %s" % str(untaken)).is_empty()
	var problems := Harness.compare(sub, got)
	assert_array(problems).override_failure_message("\n".join(problems.slice(0, 6))).is_empty()


## CC-13a / K2: a marked activation whose one-call cannot run (no board) pays the Dangerous test and resolves the owed casts
## through `run_casts` (core, never table), matching `run_ai`.
func test_a_core_call_that_cannot_run_resolves_owed_casts_through_run_casts() -> void:
	for s in [0, 1]:
		var ref := await _run(TERROR_SEEKER, s, "run_ai", {"dangerous": true})
		var body := await _run(TERROR_SEEKER, s, "body", {"dangerous": true, "no_core_call": true})
		assert_str(_diff(ref, body)).override_failure_message("seed %d: %s" % [s, _diff(ref, body)]).is_empty()
		assert_bool(bool(body["takes"]) and not bool(body["marked"])).is_true()
		assert_int(int(body["sub_taken"])).is_equal(1)


## one-core-cast K2 (D4): `probe_casts` with no captured board (`h == 0`) reports a defect and counts `"no_handle"`, never
## silently returning false.
func test_probe_casts_with_no_handle_reports_and_refuses() -> void:
	CoreActivation.cast_probe_refusals = 0
	CoreActivation.cast_probe_reasons = []
	var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
	var cast := {"caster": caster, "caster_unit": caster, "name": "Terror Seeker", "spell": TERROR_SEEKER, "targets": [caster]}
	_main._solo_core_ai_h = 0
	var box := {"ok": true}
	await assert_error(func() -> void:
		box["ok"] = CoreActivation.probe_casts(_main, caster, {"action": AiDecision.Action.HOLD, "casts": [cast]})).is_push_error(
		"CoreActivation.probe_casts: Mystic - no captured core board")
	assert_bool(bool(box["ok"])).is_false()
	assert_int(CoreActivation.cast_probe_refusals).is_equal(1)
	assert_array(CoreActivation.cast_probe_reasons).is_equal(["no_handle"])
	Harness._free_units(_main, [caster])


## CC-15 prep / K2: the door's census for the soak (`dump_legacy`, key "cast_door" + `legacy.held_cast`). No `fallbacks` key
## and no absent-core / switch reasons in `note_cast_not_asked`.
func test_the_door_counts_what_it_takes_refuses_and_holds_for_the_soak() -> void:
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	CoreActivation.cast_seen = 0
	CoreActivation.cast_taken = 0
	CoreActivation.cast_probe_refusals = 0
	CoreActivation.cast_probe_reasons = []
	CoreActivation.cast_not_asked = {}
	CoreActivation.cast_sub_taken = 0
	CoreActivation.cast_sub_refusals = 0
	CoreActivation.cast_sub_reasons = []
	await _run(TERROR_SEEKER, 0, "body")   # taken by one-call
	await assert_error(func() -> void:
		await _run(UNKNOWN_BOLT, 0, "body")).is_push_error(UNKNOWN_HELD_ERR)   # refused -> held
	await _run(TERROR_SEEKER, 0, "body", {"no_core_call": true})   # taken, one-call unrun -> sub_taken
	await _run(TERROR_SEEKER, 0, "sub", {"charge": true})   # Charge: not asked of one-call -> sub_taken
	var path := ProjectSettings.globalize_path("user://cc15_census.json")
	var saved := OS.get_environment("NML_TABLE_CENSUS")
	OS.set_environment("NML_TABLE_CENSUS", path)
	CoreActivation.dump_legacy()
	OS.set_environment("NML_TABLE_CENSUS", saved)
	var raw := JSON.parse_string(FileAccess.get_file_as_string(path)) as Dictionary
	var door: Dictionary = raw.get("cast_door", {})
	assert_bool(door.has("fallbacks")).override_failure_message("fallbacks key must be gone").is_false()
	assert_int(int(door.get("seen", -1))).is_equal(4)
	assert_int(int(door.get("taken", -1))).is_equal(2)
	assert_int(int(door.get("probe_refusals", -1))).is_equal(1)
	assert_int((door.get("reasons", []) as Array).size()).is_equal(1)
	assert_str(str((door["reasons"] as Array)[0])).contains("has no spell named")
	assert_int(int(door.get("sub_taken", -1))).is_equal(2)
	assert_int(int(door.get("sub_refusals", -1))).is_equal(1)
	assert_str(str(door.get("sub_reasons", []))).contains("has no spell named")
	assert_int(int(((raw.get("legacy", {}) as Dictionary).get("held_cast", {}) as Dictionary).get("_all", 0))).is_equal(1)
	# Why a casting activation is not asked of the one-call door: slice refusal, action, beat primitive (never switch_off / no_handle / no_dice_roller).
	CoreActivation.cast_not_asked = {}
	var plain := ParityTable._make_unit(_main, MYSTIC, STAFF)
	var tagged := ParityTable._make_unit(_main, MYSTIC.merged({"key": "tg", "name": "Tagged", "faction_folder": "jackals", "rules": ["Caster", "Precision Tag"]}, true), STAFF)
	var mender := ParityTable._make_unit(_main, MYSTIC.merged({"key": "mn", "name": "Mender", "faction_folder": "robot_legions", "rules": ["Caster", "Mend"]}, true), STAFF)
	var report := {"action": AiDecision.Action.HOLD, "casts": [{}]}
	CoreActivation.note_cast_not_asked(_main, tagged, report)
	CoreActivation.note_cast_not_asked(_main, plain, {"action": AiDecision.Action.CHARGE, "casts": [{}]})
	CoreActivation.note_cast_not_asked(_main, mender, report)
	assert_dict(CoreActivation.cast_not_asked).is_equal({
		"unit:unit_rule:Precision Tag": 1, "action:%d" % AiDecision.Action.CHARGE: 1, "beat_primitive": 1})
	Harness._free_units(_main, [plain, tagged, mender])


## CC-13a: a unit carrying a table-only pre-attack beat (Mend) is not taken by the one-call door; its casts go through `run_casts`.
func test_a_unit_with_a_pre_attack_beat_stays_off_one_call() -> void:
	var plain := ParityTable._make_unit(_main, MYSTIC, STAFF)
	var mender := ParityTable._make_unit(_main, MYSTIC.merged({"key": "mn", "name": "Mender", "faction_folder": "robot_legions", "rules": ["Caster", "Mend"]}, true), STAFF)
	var cast := {"caster": mender, "caster_unit": mender, "name": "Terror Seeker", "spell": TERROR_SEEKER, "targets": [mender]}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	assert_bool(CoreActivation.cast_chain_clear(plain)).is_true()
	assert_bool(CoreActivation.cast_chain_clear(mender)).override_failure_message("Mend is a table-only beat").is_false()
	_main._solo_core_ai_h = CoreActivation.capture(_main)
	assert_bool(CoreActivation.takes_ai_activation(_main, mender, report)).is_false()
	_main.solo_controller._core_node_ready().release(_main._solo_core_ai_h)
	_main._solo_core_ai_h = 0
	Harness._free_units(_main, [plain, mender])


const MORTAR := {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Indirect"]}
const INDIRECT_NOTE := "Indirect: Mystic did not Hold \u2014 its Indirect weapons need line of sight"


## The volley body's call (`_run_ai_shooting`) after the cast slot: an Advancing caster with an Indirect weapon. `no_core`
## tests the one-call-unrun path where `_solo_ai_core_call` runs `run_casts` before flushing the volley note.
func _run_note(seed: int, no_core := false) -> Array:
	var caster := ParityTable._make_unit(_main, MYSTIC, MORTAR)
	var foe := ParityTable._make_unit(_main, FOE, {})
	var cast := {"caster": caster, "caster_unit": caster, "name": str(BLOODTHIRST["name"]), "spell": BLOODTHIRST, "targets": [foe],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "owner_label": "AI (Mystic)", "interference_open": false,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"unit": caster, "action": AiDecision.Action.ADVANCE, "moved": true, "can_shoot": true, "casts": [cast]}
	_main.solo_controller.ai_slot = 1
	_main.solo_controller.human_slot = 2
	_main._solo_spell_tokens_active.clear()
	caster.casts_current = 1
	var h := CoreActivation.capture(_main)
	caster.spend_caster_points(1)
	_main._solo_act_flags = _main._solo_unit_flags()
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(seed)
	_main._solo_core_ai_h = h
	var takes: bool = CoreActivation.takes_ai_activation(_main, caster, report)
	await _main._solo_ai_casts(caster, report, takes)
	assert_bool(report.has("cast_door")).override_failure_message("the probe did not take the activation: %s" % str(CoreActivation.cast_probe_reasons)).is_true()
	if no_core:
		_main._solo_core_ai_h = 0
	await _main._run_ai_shooting(report)
	assert_bool(report.has("volley_note")).override_failure_message("the held note outlived the call").is_false()
	_main._solo_core_ai_h = 0
	_main.solo_controller._core_node_ready().release(h)
	_main.battle_log.entry_added.disconnect(tap)
	_main.solo_controller.ai_slot = 2
	_main.solo_controller.human_slot = 1
	for gu in [caster, foe]:
		_main._solo_spell_mods.erase((gu as GameUnit).get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._free_units(_main, [caster, foe])
	await _main.get_tree().process_frame
	return lines


func _until_note(lines: Array) -> Array:
	var texts := lines.map(func(l: Variant) -> String: return str(l).get_slice("|", 1))
	var at := texts.find(INDIRECT_NOTE)
	return lines.slice(0, at + 1) if at >= 0 else lines


## The Indirect note waits behind the casts on both the one-call path and the `run_casts` path (when the one call does not
## run), appearing exactly once after the cast lines and identical between the two paths.
func test_the_indirect_note_keeps_the_tables_place_behind_the_casts() -> void:
	var bad: Array = []
	for s in SEEDS:
		var one_call := await _run_note(s, false)
		var sub_call := await _run_note(s, true)
		var t1 := one_call.map(func(l: Variant) -> String: return str(l).get_slice("|", 1))
		var t2 := sub_call.map(func(l: Variant) -> String: return str(l).get_slice("|", 1))
		if t1.count(INDIRECT_NOTE) != 1 or t1.find(INDIRECT_NOTE) < 4:
			bad.append("seed %d: one-call note misplaced: %s" % [s, str(t1)])
		elif t2.count(INDIRECT_NOTE) != 1 or _until_note(one_call) != _until_note(sub_call):
			bad.append("seed %d:\n one_call %s\n sub_call %s" % [s, str(_until_note(one_call)), str(_until_note(sub_call))])
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()


## one-core-cast K2 (W2): AI damage casts at Armor and Shielded targets resolve through the core (`cast_sub_refusals == 0`).
func test_k2_ai_damage_cast_at_armor_and_shielded_resolves_in_core() -> void:
	for row in [
		{"name": "armor", "foe": FOE.merged({"defense": 6, "rules": ["Armor(4)"]}, true), "need": "Foe has Armor(4): counts as Defense 4+"},
		{"name": "shielded", "foe": FOE.merged({"rules": ["Shielded"]}, true), "need": "Shielded does not apply to spell damage"},
	]:
		CoreActivation.cast_sub_taken = 0
		CoreActivation.cast_sub_refusals = 0
		CoreActivation.cast_sub_reasons = []
		var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
		var foe := ParityTable._make_unit(_main, row["foe"], {})
		var cast := {"caster": caster, "caster_unit": caster, "name": "Psychic Blast", "spell": PSYCHIC_BLAST,
			"targets": [foe], "boost": 0, "interference": 0, "base_target": 2, "threshold": 1,
			"owner_label": "AI (Mystic)", "interference_open": false, "boost_sources": [], "interference_sources": [],
			"conduit": null, "conduit_shaken": [], "pools": []}
		caster.casts_current = 3
		caster.spend_caster_points(1)
		var lines: Array = []
		var tap := Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		_main.seed_tray_rng(0)
		var took: bool = await CoreActivation.run_casts(_main, caster, {"casts": [cast]})
		_main.battle_log.entry_added.disconnect(tap)
		assert_bool(took).override_failure_message("%s: core refused %s" % [row["name"], str(CoreActivation.cast_sub_reasons)]).is_true()
		assert_int(CoreActivation.cast_sub_refusals).override_failure_message("%s: sub_refusals" % row["name"]).is_equal(0)
		assert_str("\n".join(lines)).override_failure_message("%s lines: %s" % [row["name"], str(lines)]).contains(str(row["need"]))
		Harness._free_units(_main, [caster, foe])
		await _main.get_tree().process_frame


## one-core-cast K2 (D4): a planted core refusal emits one held battle-log line naming the core's reason, records `held_cast`,
## rolls zero table cast/spell dice, and lets the planner's spend stand (no table fallback).
func test_k2_planted_refusal_is_held_without_table_dice() -> void:
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	CoreActivation.cast_sub_refusals = 0
	CoreActivation.cast_sub_reasons = []
	var box := {}
	await assert_error(func() -> void:
		box["body"] = await _run(UNKNOWN_BOLT, 0, "body")).is_push_error(UNKNOWN_HELD_ERR)
	var body: Dictionary = box["body"]
	var cast_or_spell := (body["rolls"] as Array).filter(func(r: Variant) -> bool: return str(r).begins_with("cast|") or str(r).begins_with("spell|"))
	assert_array(cast_or_spell).override_failure_message("table rolled dice on refused cast: %s" % str(cast_or_spell)).is_empty()
	assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))).override_failure_message(
		"held_cast census missing: %s" % str(CoreActivation.legacy)).is_equal(1)
	var held_lines := (body["lines"] as Array).filter(func(l: Variant) -> bool: return str(l).contains("held") and str(l).contains("has no spell named"))
	assert_int(held_lines.size()).override_failure_message("expected one held line naming the reason: %s" % str(body["lines"])).is_equal(1)
	assert_int(int(body["tokens"])).override_failure_message("planned spend must stand").is_equal(2)
