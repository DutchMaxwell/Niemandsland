extends GdUnitTestSuite
## The cast door's own side: a planned cast runs through `CoreActivation.run_ai` (the report marked `cast_door`), through the AI
## body's seams (`takes_ai_activation`, the probe, the one call) or through the casts-alone call (`run_casts`), and the door shows
## and lands it: lines, tray rolls with their legs (12c), unit state, spell records and tokens, caster tokens, `pre` block (12c)
## and the combat-stage cards in the same order (12b); a hit buff / debuff is on the table before the volley starts (12a), the
## next capture carries it. Real: the main scene, NmlCore, tray, stage and landing code. Constructed: alien_hives units with a
## real spell book (Terror Seeker, Infuse Bloodthirst, Psychic Blast). The table's own resolver is gone (one-core-cast DROP).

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
const BLOODTHIRST := {"name": "Infuse Bloodthirst", "threshold": 3, "range_in": 24, "needs_los": true,
	"target": {"side": "enemy", "count": 3, "kind": "unit"},
	"effect": {"kind": "debuff", "grants_rule": "Unpredictable Fighter", "duration": "once", "beneficiary": "attackers"}}
const PSYCHIC_BLAST := {"name": "Psychic Blast", "threshold": 3, "range_in": 18, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["AP(2)"]}}
## A spell the core's spell book does not hold: its probe refuses it before any die, and the door holds the cast.
const UNKNOWN_BOLT := {"name": "Unknown Bolt", "threshold": 1, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 3, "weapon_rules": []}}
const TERRIFYING_FURY := {"name": "Terrifying Fury", "threshold": 1, "range_in": 18, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "utility"}}
const SEEDS: Array[int] = [0, 1, 2, 3, 8, 11]
const DEEP_HYPNOSIS := {"name": "Deep Hypnosis", "threshold": 1, "range_in": 18, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "utility"}}
## The core's frozen `EPOCH_169_MORALE_TEST_SPELLS` (acts.rs): live from epoch 169.
const MORALE_TEST_SPELLS_EPOCH := 169


## The recording stub (the presentation test's): the real stage, every call written down with what the table shows then.
class StageRec extends CombatStage:
	var main: Node
	var calls: Array = []
	var hold_title := ""
	var when_held: Callable

	func activation_begin(headline: String) -> int:
		calls.append("begin %s" % headline)
		return super.activation_begin(headline)

	func phase(title: String) -> void:
		var toast: String = main._solo_toast.text if is_instance_valid(main._solo_toast) else ""
		if not _pending.is_empty():
			calls.append("phase %s | announce %d | toast %s | lines %s" % [title, (main._solo_live_announce as Array).size(), toast, " / ".join(_pending)])
		if title == hold_title:
			hold_title = ""
			_paused = true
			when_held.call()
		await super.phase(title)

	func activation_end(run := -1) -> void:
		calls.append("end")
		super.activation_end(run)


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
	CoreActivation.cast_probe_refusals = 0
	CoreActivation.cast_probe_reasons.clear()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	AiActRecorder._stream = null
	AiActRecorder._checked = false
	AiActRecorder._header_written = false
	CoreActivation.reset_all(_main)
	GraphicsSettings.combat_stage_hold_s = 2.5
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## One activation on fresh units: the caster (a rifle when `shoot`), the foe (six models, or gone for `fizzle`). `mode`: "run_ai" =
## `CoreActivation.run_ai` with the report marked `cast_door`; "body" = the AI body's own seams behind the door: `takes_ai_activation`,
## `_solo_ai_casts` (the probe), `_solo_ai_core_call`; "sub" = the same seams for an activation the one call does not take
## (`opts.charge`: a Charge; `opts.rules`: the caster's rules, e.g. a pre-attack beat), whose casts go through the casts-alone call
## (`run_casts`, one-core-cast K1). `opts.dangerous` = a Dangerous block under the caster (the test the body owes; the core's when it
## takes the activation); `opts.no_roller` = no dice roller for the casts only. Returns what the door did and what the table now holds.
func _run(spell: Dictionary, seed: int, mode: String, opts := {}) -> Dictionary:
	var shoot: bool = bool(opts.get("shoot", false))
	var spec: Dictionary = MYSTIC.merged({"faction_folder": str(opts["faction"])}, true) if opts.has("faction") else MYSTIC
	if opts.has("rules"):
		spec = spec.merged({"rules": opts["rules"]}, true)
	if opts.has("caster_tough"):   # a Tough caster: its Dangerous test can wound it without killing it
		spec = spec.merged({"tough": int(opts["caster_tough"])}, true)
	var caster := ParityTable._make_unit(_main, spec, RIFLE if shoot else STAFF)   # `faction`: the book the caster's spell comes from (utility spells live in other factions)
	if opts.has("caster_wounds"):   # a wounded caster: Mend has a patient, the wounds count for the end-of-activation morale test
		(caster.models[0] as ModelInstance).wounds_current = int(opts["caster_wounds"])
	var foe := ParityTable._make_unit(_main, FOE.merged({"models": int(opts.get("foe_models", 6)),
		"tough": int(opts.get("foe_tough", 1))}, true), {})
	if bool(opts.get("fizzle", false)):
		Harness._kill_models(foe, foe.models.size())
	var foe_start: Vector3 = (foe.models[0] as ModelInstance).node.global_position
	var painted := {}   # a Dangerous block under the caster: the core rolls the test from the captured board
	var dangerous := 0
	var advance := bool(opts.get("advance", false))
	if advance:   # paint the Dangerous ground where the Advance ends, then put the caster back for the capture
		for m in caster.models:
			(m as ModelInstance).node.global_position += Vector3(5.0 * 0.0254, 0.0, 0.0)
	if bool(opts.get("dangerous", false)):
		painted = Harness._paint_cover(_main, caster, _main.terrain_overlay.TerrainType.DANGEROUS)
		dangerous = OPRArmyManager.dangerous_dice_for(caster)
	if advance:
		for m in caster.models:
			(m as ModelInstance).node.global_position -= Vector3(5.0 * 0.0254, 0.0, 0.0)
	var on_self: bool = str((spell["target"] as Dictionary)["side"]) == "friendly"
	var cast := {"caster": caster, "caster_unit": caster, "name": str(spell["name"]), "spell": spell,
		"targets": [caster] if on_self else [foe], "boost": 0, "interference": 0, "base_target": 4, "threshold": int(spell["threshold"]),
		"owner_label": "AI (Mystic)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	if bool(opts.get("rush", false)):   # the planner's Rush: 8 in away from the foe (the table has moved it; the capture below is the start)
		report["action"] = AiDecision.Action.RUSH
		report["moved"] = true
	if bool(opts.get("advance", false)):   # the planner's Advance: 5 in toward the foe (the capture below is the start)
		report["action"] = AiDecision.Action.ADVANCE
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
	caster.casts_current = maxi(1 if shoot else 3, int(spell["threshold"]))   # a spare token would feed the core's modelled spell rider on the volley (#3110, pending epoch 93)
	var h := CoreActivation.capture(_main, bool(opts.get("remove_first", false)))   # the tokens BEFORE the plan's spend: the core pays them itself
	caster.spend_caster_points(int(spell["threshold"]))   # the planner pays the attempt at plan time
	if bool(opts.get("remove_first", false)):
		(foe.models[0] as ModelInstance).is_alive = false
	if bool(opts.get("rush", false)):
		for m in caster.models:
			(m as ModelInstance).node.global_position += Vector3(-8.0 * 0.0254, 0.0, 0.0)
		caster.unit_properties["moved_round"] = _main.opr_army_manager.current_round   # the table's own stamp of a move
	if bool(opts.get("advance", false)):
		for m in caster.models:
			(m as ModelInstance).node.global_position += Vector3(5.0 * 0.0254, 0.0, 0.0)
		caster.unit_properties["moved_round"] = _main.opr_army_manager.current_round
	_main._solo_act_flags = _main._solo_unit_flags()   # the AI body's own, taken before the Dangerous test
	var pre_path := "user://cast_door_pre.jsonl"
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
	else:
		_main._solo_core_ai_h = 0 if bool(opts.get("no_board", false)) else h   # no board: the body captured none, so it never asks the one call
		if dangerous > 0:
			report["dangerous_dice"] = dangerous
		var takes: bool = CoreActivation.takes_ai_activation(_main, caster, report)
		var fail_recapture := bool(opts.get("fail_recapture", false))
		if fail_recapture:
			takes = false
			report["table_paid"] = true
		out_takes = takes
		if dangerous > 0 and takes:
			report["core_dangerous"] = dangerous   # the body's deferral: the core's one call pays it
		elif dangerous > 0:
			await CoreActivation.run_dangerous(_main, caster, dangerous)
		var roller = _main.dice_roller_control
		if bool(opts.get("no_roller", false)):
			_main.dice_roller_control = null   # the casts' guard holds the list (`no_roller`); the Dangerous test above was rolled
		await _main._solo_ai_casts(caster, report, takes)
		_main.dice_roller_control = roller
		if fail_recapture:
			report["unit"] = caster
			var sc: SoloController = _main.solo_controller
			var manager := sc.army_manager
			sc.ai_slot = 1
			sc.human_slot = 2
			sc.army_manager = null   # the paid cast ran, but the next capture must return zero
			await SoloHarness.ai_shoot_on_board(_main, report)
			sc.army_manager = manager
			sc.ai_slot = 2
			sc.human_slot = 1
			assert_bool(report.has("volley_fired")).is_false()
			assert_int(_main._solo_core_ai_h).is_equal(h)
		else:
			await _main._solo_ai_core_call(caster, report, foe if shoot else null, shots)
		out_marked = report.has("cast_door")
		var core: Object = _main.solo_controller._core_node_ready()
		if opts.get("no_board", false):
			core.release(h)   # this fixture never installed its capture
		else:
			SoloHarness.release_ai_board(_main)
		assert_str(str(core.last_error())).not_contains("is not live")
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
	var disc: Node = (caster.models[0] as ModelInstance).node.get_node_or_null("CasterMarker/NumberLabel")
	# The consume line of a once record the volley spent is the volley door's own (`_land_buffs` at the delta, inside the stage's
	# last card; the table writes it outside the cards): not a cast difference, the lines list above still compares it.
	var cards: Array = _rec.calls.map(func(c: String) -> String:
		return _CONSUMED.sub(c, "", true))
	var out := {"lines": lines, "rolls": rolls, "final": Harness._final([caster, foe]), "rng": Harness._rng_state(_main),
		"mods": Harness._spell_state(_main, [caster, foe]), "tokens": caster.casts_current, "pre": pre,
		"takes": out_takes, "marked": out_marked, "ids": [caster.unit_id, foe.unit_id], "flags_left": SoloHarness.flags_handed_over(_main),
		"marker": str((disc as Label3D).text) if disc is Label3D else "", "caster_wounds": Harness._final([caster]),
		"foe_moved_in": ((foe.models[0] as ModelInstance).node.global_position - foe_start).length() / 0.0254, "core_ran": CoreActivation.ai_runs - runs_before, "cards": cards, "shots": shots.size(),
		"sub_taken": CoreActivation.cast_sub_taken - int(subs_before[0]), "fallbacks": CoreActivation.cast_fallbacks - int(subs_before[1]), "ledger": AiActRecorder._ledger_of(caster).get("buffs", []).size()
			+ AiActRecorder._ledger_of(foe).get("buffs", []).size()}
	for gu in [caster, foe]:
		_main._solo_spell_mods.erase((gu as GameUnit).get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._unpaint_cover(_main, painted)
	Harness._free_units(_main, [caster, foe])
	await _main.get_tree().process_frame
	return out


## Runs `spell` over the seeds and returns the door invariants each run broke; "" = all good.
func _grid(spell: Dictionary, opts := {}, mode := "run_ai") -> Array:
	var bad: Array = []
	var landed := 0
	for s in (opts.get("seeds", SEEDS) as Array):
		var door := await _run(spell, s, mode, opts)
		landed += 1 if (door["rolls"] as Array).size() > 0 else 0
		if mode == "run_ai" and int(door["core_ran"]) != 1:
			bad.append("%s seed %d: the core did not resolve the cast (one call ran %d times)" % [
				spell["name"], s, door["core_ran"]])
		if mode == "body" and (not bool(door["takes"]) or bool(door["marked"]) or int(door["core_ran"]) != 1):
			bad.append("%s seed %d: takes %s, mark left %s, core ran %d (must be 1: the core resolved the casts)" % [
				spell["name"], s, door["takes"], door["marked"], door["core_ran"]])
		if mode == "sub" and (bool(door["takes"]) or int(door["sub_taken"]) != 1 or int(door["fallbacks"]) != 0):
			bad.append("%s seed %d: takes %s, casts-alone calls %d, fallbacks %d (must be 0 / 1 / 0: the core resolved the casts)" % [
				spell["name"], s, door["takes"], door["sub_taken"], door["fallbacks"]])
	if not bool(opts.get("fizzle", false)):
		assert_int(landed).override_failure_message("no activation rolled a die").is_greater(0)
	return bad


## 12a + 12b + 12c: a buff on the caster itself, a debuff on the foe, a damage spell, a fizzle, each over seeds that pass and
## fail the 4+ die, resolved by the core's one call.
func test_a_cast_through_the_door_is_resolved_by_the_core(timeout := 600000) -> void:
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


## CC-13a: the AI body's own seams take the cast: `takes_ai_activation`, the probe, the core's one call. The Dangerous test the
## body owes rides the core's call and is thrown BEFORE the cast die.
func test_the_body_takes_a_cast_through_the_door(timeout := 600000) -> void:
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {}, "body"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"foe_models": 10}, "body"))
	bad.append_array(await _grid(BLOODTHIRST, {"fizzle": true}, "body"))
	bad.append_array(await _grid(TERROR_SEEKER, {"dangerous": true}, "body"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message("a probe refused: %s" % str(CoreActivation.cast_probe_reasons)).is_equal(0)


## CC-13f: a UTILITY spell (announce + token + the book's manual note, nothing mechanical) is taken by the door: Terrifying
## Fury of a Daemons of War caster, through the body's seams, resolved by the core, over seeds that pass and fail the 4+ die.
func test_a_utility_spell_is_taken_by_the_door(timeout := 600000) -> void:
	var bad: Array = await _grid(TERRIFYING_FURY, {"faction": "daemons_of_war"}, "body")
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message("a probe refused: %s" % str(CoreActivation.cast_probe_reasons)).is_equal(0)


## A spell's own ordinary morale roll (Terrifying Fury) is not the end of the cast leg: the core goes on to the joined
## Hero's spell, whose stage, lines and die must still be shown before the cast leg ends at the core's done.
func test_a_spells_morale_die_does_not_end_the_cast_leg_before_a_joined_heros_spell(timeout := 300000) -> void:
	var fury: Dictionary = SpellsRegistry.entry_for("gf", "daemons_of_war", "Terrifying Fury")
	var flame: Dictionary = SpellsRegistry.entry_for("gf", "daemons_of_war", "Flame of Destruction")
	assert_bool(fury.is_empty() or flame.is_empty()).override_failure_message("fixture: the daemons_of_war book lacks a spell").is_false()
	if fury.is_empty() or flame.is_empty():
		return
	var bad: Array = []
	var seen_morale := false
	for seed in SEEDS:
		var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "dg", "name": "Daemon",
			"faction_folder": "daemons_of_war", "rules": ["Caster"]}, true), STAFF)
		var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "dh", "name": "Herald", "x_in": -1.5,
			"faction_folder": "daemons_of_war", "rules": ["Hero", "Caster(3)"]}, true), STAFF)
		var foe := ParityTable._make_unit(_main, FOE, {})
		EquipmentDistributor.attach_hero_to_unit(hero, host)
		host.casts_current = 3
		hero.casts_current = 3
		var casts: Array = [
			{"caster": host, "caster_unit": host, "name": "Terrifying Fury", "spell": fury, "targets": [foe],
				"boost": 0, "interference": 0, "base_target": 4, "threshold": int(fury["threshold"]), "owner_label": "AI (Daemon)",
				"interference_open": false, "boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []},
			{"caster": hero, "caster_unit": host, "name": "Flame of Destruction", "spell": flame, "targets": [foe],
				"boost": 0, "interference": 0, "base_target": 4, "threshold": int(flame["threshold"]), "owner_label": "AI (Herald)",
				"interference_open": false, "boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []},
		]
		host.spend_caster_points(int(fury["threshold"]))
		hero.spend_caster_points(int(flame["threshold"]))
		RoundSpellHelper.clear_spell_tokens(_main)
		var lines: Array = []
		var tap := Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		CoreShadow.tap.clear()
		CoreShadow.tapping = true
		_rec.calls.clear()
		_main.seed_tray_rng(seed)
		var ok: bool = await CoreActivation.run_casts(_main, host, {"casts": casts})
		CoreShadow.tapping = false
		_main.battle_log.entry_added.disconnect(tap)
		var rolls: Array = CoreShadow.tap.duplicate()
		CoreShadow.tap.clear()
		if rolls.any(func(r: Dictionary) -> bool: return str(r["kind"]) == "morale"):
			seen_morale = true
		var hero_stage: bool = _rec.calls.any(func(c: String) -> bool: return c.begins_with("begin Herald (with Daemon) casts Flame of Destruction"))
		var cast_dice := rolls.filter(func(r: Dictionary) -> bool: return str(r["leg"]) == "cast").size()
		if not ok or not hero_stage or cast_dice != 2:
			bad.append("seed %d: ok %s, hero stage %s, cast dice %d, calls %s, rolls %s, lines %s" % [
				seed, ok, hero_stage, cast_dice, str(_rec.calls), str(rolls), str(lines)])
		for gu in [host, hero, foe]:
			SoloHarness.set_spell_mods(_main, gu as GameUnit, [])
		RoundSpellHelper.clear_spell_tokens(_main)
		Harness._free_units(_main, [host, hero, foe])
		await _main.get_tree().process_frame
	assert_bool(seen_morale).override_failure_message("fixture: no seed asked the Terrifying Fury morale die").is_true()
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()


## The Dangerous wounds' end-of-activation morale test is not part of the cast show: a Tough(3) caster moves through Dangerous
## terrain, survives two ones and a six on one wound, casts its buff, and the cast closes before the morale test is shown.
func test_the_cast_closes_before_the_dangerous_morale_test(timeout := 300000) -> void:
	var seed := 496
	var trace_tap := func(line: Dictionary) -> void: _rec.calls.append("log " + str(line["text"]))
	_main.battle_log.entry_added.connect(trace_tap)
	var door := await _run(TERROR_SEEKER, seed, "run_ai", {"dangerous": true, "caster_tough": 3, "advance": true})
	_main.battle_log.entry_added.disconnect(trace_tap)
	var danger: Array = (door["rolls"] as Array).filter(func(r: String) -> bool:
		if not r.contains("|dangerous|"):
			return false
		var f: Array = r.get_slice("|", 4).split(",")
		f.sort()
		return f == ["1", "1", "6"])
	var cast_ok: bool = (door["rolls"] as Array).any(func(r: String) -> bool:
		if not r.begins_with("cast|"):
			return false
		var p := r.split("|")
		return p.size() >= 5 and int(p[4].split(",")[0]) >= int(p[2].get_slice("x", 1).trim_suffix("+"))
	)
	assert_bool(not danger.is_empty() and cast_ok).override_failure_message("fixture seed %d: rolls %s" % [seed, str(door["rolls"])]).is_true()
	if danger.is_empty() or not cast_ok:
		return
	var calls: Array = door["cards"]
	var begin_i: int = calls.find("begin Mystic casts Terror Seeker")
	var end_i := -1
	if begin_i >= 0:
		for i in range(begin_i + 1, calls.size()):
			if str(calls[i]) == "end":
				end_i = i
				break
	var morale_i := -1
	for i in calls.size():
		if str(calls[i]).begins_with("log ") and str(calls[i]).to_lower().contains("morale"):
			morale_i = i
			break
	assert_bool(begin_i >= 0 and end_i >= 0 and morale_i >= 0 and end_i < morale_i).override_failure_message(
		"seed %d: cast begin %d end %d, morale line %d, calls %s" % [seed, begin_i, end_i, morale_i, str(calls)]).is_true()


## A spell's own ordinary morale die belongs under the cast; it must not be presented as the volley's result and eat its toast.
func test_a_spell_morale_die_keeps_the_volleys_result_toast(timeout := 300000) -> void:
	var seed := 5
	var door := await _run(TERRIFYING_FURY, seed, "run_ai", {"faction": "daemons_of_war", "shoot": true})
	var morale: Array = (door["rolls"] as Array).filter(func(r: String) -> bool: return r.contains("|morale|"))
	var attacks: Array = (door["rolls"] as Array).filter(func(r: String) -> bool:
		return r.contains("|attack|") and not r.begins_with("cast|"))
	var hit := false
	for r: String in attacks:
		var parts: PackedStringArray = r.split("|")
		if parts.size() < 5:
			continue
		var target := int(parts[2].get_slice("x", 1).trim_suffix("+"))
		for face: String in parts[4].split(","):
			hit = hit or int(face) >= target
	assert_bool(not morale.is_empty() and hit).override_failure_message("fixture seed %d: rolls %s" % [seed, str(door["rolls"])]).is_true()
	if morale.is_empty() or not hit:
		return
	var result: Array = (door["cards"] as Array).filter(func(c: String) -> bool: return c.begins_with("phase Result"))
	var kept: bool = result.any(func(c: String) -> bool:
		return c.contains("toast Foe: ") and not c.contains("toast Foe: 0 hits"))
	var spell_leg: bool = morale.all(func(r: String) -> bool: return r.begins_with("spell|"))
	assert_bool(kept and spell_leg).override_failure_message(
		"seed %d: shots %s, morale %s, result cards %s, cards %s, rolls %s" % [seed, str(door["shots"]), str(morale), str(result), str(door["cards"]), str(door["rolls"])]).is_true()


## Deep Hypnosis (GF Soul-Snatcher Cults v3.6.1: the target must take a Morale Test; if it fails, you
## may move it up to 6" in a straight line in any direction): from the core's morale-test spells epoch a hit forces the test on the table's foe - a
## failed one leaves it Shaken and pushes it 6" away from the caster, a passed one leaves it standing - and the battle log names
## the test and its result. Below the epoch (the recorder's live one) a hit lands no test, no Shaken, no move.
func test_deep_hypnosis_forces_a_morale_test_from_the_morale_test_spells_epoch(timeout := 900000) -> void:
	var epoch0 := AiActRecorder.rules_epoch
	var bad: Array = []
	var seen := {"FAILED": 0, "passed": 0}
	for epoch in [epoch0, MORALE_TEST_SPELLS_EPOCH - 1]:
		AiActRecorder.rules_epoch = epoch
		_main.solo_controller._core_header_done = false   # the core takes the epoch from the game header, sent once per game
		for s in SEEDS:
			var door := await _run(DEEP_HYPNOSIS, s, "body", {"faction": "soul_snatcher_cults"})
			var foe_row: Dictionary = (door["final"] as Array)[1]
			var tested: Array = (door["lines"] as Array).filter(func(l: Variant) -> bool:
				return str(l).contains("Deep Hypnosis: Mystic forces a morale test on Foe"))
			var moved: float = float(door["foe_moved_in"])
			if epoch < MORALE_TEST_SPELLS_EPOCH:
				if not tested.is_empty() or bool(foe_row["shaken"]) or moved > 0.01:
					bad.append("epoch %d seed %d: below the epoch the hit must land nothing (test %s, shaken %s, moved %.2f)" % [
						epoch, s, tested, foe_row["shaken"], moved])
				continue
			if tested.is_empty():
				continue   # the cast die failed: no test
			var failed := str(tested[0]).ends_with("FAILED")
			seen["FAILED" if failed else "passed"] += 1
			if failed != bool(foe_row["shaken"]) or (failed and absf(moved - 6.0) > 0.05) or (not failed and moved > 0.01):
				bad.append("seed %d: %s -> shaken %s, moved %.2f in" % [s, tested[0], foe_row["shaken"], moved])
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	_main.solo_controller._core_header_done = false
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 3))).is_empty()
	assert_int(int(seen["FAILED"])).override_failure_message("no seed failed the morale test: %s" % seen).is_greater(0)


## one-core-cast DOOR (OD-C1, AI half): a planned spell the core refuses before any die (its book lacks it) is HELD, never cast:
## the Dangerous test the body pays still comes first, no cast die is thrown, one line names the core's reason, the census counts
## it (`held_cast`) and the planner's spend stands.
func test_a_refused_cast_is_held_not_cast_on_the_table() -> void:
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


## R-RULES F2 (retargeted from v36/g4_h1a_test): the `pre` block the door writes for a cast leg names the units the
## casts changed - the survivors of a damage cast (`alive`, `keep`, `of`, `wounds`) and the rule a buff granted
## (`grants`) - so the replay gates can start the core from the state the volley started from.
func test_the_pre_block_names_the_cast_legs_survivors_and_its_grants() -> void:
	var rec := {}
	var hit := {}
	for s in SEEDS:   # the 4+ throws pass on some seeds and fizzle on others: take the first leg that changed a unit
		var damaged: Dictionary = await _run(PSYCHIC_BLAST, s, "run_ai")
		var lines: Array = damaged["pre"]
		assert_int(lines.size()).override_failure_message("one pre line per cast leg: %s" % str(lines)).is_equal(1)
		if lines.is_empty():
			continue
		rec = JSON.parse_string(str(lines[0]))
		for uid in ((rec as Dictionary).get("units", {}) as Dictionary):
			if (((rec["units"] as Dictionary)[uid]) as Dictionary).has("keep"):
				hit = (rec["units"] as Dictionary)[uid]
		if not hit.is_empty():
			break
	assert_bool(hit.has("alive")).override_failure_message("the damage leg's survivor count: %s" % str(rec)).is_true()
	assert_bool(hit.has("of")).override_failure_message("F-PRE-SURV's start list length: %s" % str(rec)).is_true()
	assert_array(hit.get("keep", [])).override_failure_message("F-PRE-SURV's survivors: %s" % str(rec)).is_not_empty()
	assert_int(int(hit.get("alive", -1))).is_equal((hit.get("keep", []) as Array).size())
	var grec := {}
	var keys: Array = []
	for s in SEEDS:
		var granted: Dictionary = await _run(TERROR_SEEKER, s, "run_ai")
		if (granted["pre"] as Array).is_empty():
			continue
		grec = JSON.parse_string(str((granted["pre"] as Array)[0]))
		keys.clear()
		for uid in (grec.get("units", {}) as Dictionary):
			keys.append_array(((grec["units"] as Dictionary)[uid] as Dictionary).keys())
		if keys.has("grants"):
			break
	assert_bool(keys.has("grants")).override_failure_message("F-PRE-TOKENS' granted rule: %s" % str(grec)).is_true()


## Round 3 (R3-1): from epoch 73 a host wiped by its own Dangerous test goes on while its joined hero lives ("is destroyed but
## its joined hero lives"), and the body hands the hero's planned cast to the casts-alone call. That call must ask the body's
## own question (`_solo_activation_unit_gone`: host AND joined heroes), not the host's models: the hero's cast is resolved by
## the core (a cast die) or held (one line, one count), never dropped with its plan-time token spent.
## RED before the fix: no cast die, no held line, no count - the call wrote the tail and returned.
func test_a_living_joined_caster_hero_of_a_wiped_host_still_casts(timeout := 300000) -> void:
	AiActRecorder.rules_epoch = maxi(AiActRecorder.rules_epoch, AiActRecorder.EPOCH_73_V36)
	var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "bz", "name": "Boyz", "models": 3, "rules": []}, true), STAFF)
	var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "sh", "name": "Shaman", "x_in": -1.5,
		"rules": ["Hero", "Caster"]}, true), STAFF)
	var foe := ParityTable._make_unit(_main, FOE, {})
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	hero.casts_current = 3
	hero.spend_caster_points(3)   # the planner pays the attempt at plan time
	Harness._kill_models(host, host.models.size())   # the host's own Dangerous test took every model of the host
	assert_bool(host.is_destroyed() and not SoloHarness.unit_gone(_main, host)) \
		.override_failure_message("fixture: the host must be down and the unit must go on with its hero").is_true()
	var cast := {"caster": hero, "caster_unit": host, "name": "Psychic Blast", "spell": PSYCHIC_BLAST, "targets": [foe],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": int(PSYCHIC_BLAST["threshold"]), "owner_label": "AI (Shaman)", "interference_open": false,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.CHARGE, "moved": false, "target": foe, "casts": [cast]}
	var held_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))
	var taken_before := CoreActivation.cast_sub_taken
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	CoreShadow.tap.clear()
	CoreShadow.tapping = true
	_main.seed_tray_rng(0)
	await SoloHarness.ai_casts_untaken(_main, host, report)   # the body's cast slot for an activation the one call does not take
	CoreShadow.tapping = false
	_main.battle_log.entry_added.disconnect(tap)
	var dice: Array = CoreShadow.tap.filter(func(r: Dictionary) -> bool: return str(r["leg"]) == "cast")
	CoreShadow.tap.clear()
	var held := lines.filter(func(l: Variant) -> bool: return str(l).contains("the rules core cannot resolve its cast"))
	var counted := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0)) - held_before
	var tokens := hero.casts_current
	Harness._free_units(_main, [host, hero, foe])
	assert_bool(dice.size() == 1 or (held.size() == 1 and counted == 1)) \
		.override_failure_message("the hero's cast was dropped: %d cast dice, %d held lines, %d held counts: %s" % [
			dice.size(), held.size(), counted, str(lines)]).is_true()
	assert_int(dice.size()).override_failure_message("the core did not throw the hero's cast die: %s" % str(lines)).is_equal(1)
	var declarations := lines.filter(func(line: String) -> bool: return line.contains(" casts Psychic Blast at "))
	assert_array(declarations).is_equal(["COMBAT|Shaman (with Boyz) casts Psychic Blast at Foe — needs 4+ (3 tokens)"])
	assert_int(lines.filter(func(line: String) -> bool: return line.contains("Psychic Blast: cast roll ")).size()).is_equal(1)
	assert_int(CoreActivation.cast_sub_taken - taken_before).override_failure_message("the casts-alone call did not take it").is_equal(1)
	assert_int(held.size() + counted).override_failure_message("a resolved cast is not held as well: %s" % str(lines)).is_equal(0)
	assert_int(tokens).override_failure_message("the attempt is paid once, at plan time").is_equal(0)


## Round 3 (R3-3): the cast-leg tail (`_casts_tail`) for a caster that DIES to the Dangerous test the table pays after a refused
## probe: no cast die, no held line and no count (a dead caster casts nothing, as on the table), but the caster discs are
## refreshed and the `pre` block is written from the flags taken before the test, so it names the caster's own loss.
## PLANT: drop the tail from `run_casts`' died-caster branch -> no pre line.
func test_a_caster_that_dies_to_its_dangerous_test_leaves_the_cast_leg_tail(timeout := 300000) -> void:
	var seen := false
	for s in range(0, 24):
		var held_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))
		var body := await _run(UNKNOWN_BOLT, s, "body", {"dangerous": true})
		if int(((body["caster_wounds"] as Array)[0] as Dictionary)["alive"]) > 0:
			continue   # the caster passed its test on this seed (the held case below)
		seen = true
		var rolls: Array = body["rolls"]
		assert_bool(rolls.any(func(r: String) -> bool: return r.begins_with("cast|"))).override_failure_message("a dead caster cast: %s" % str(rolls)).is_false()
		assert_bool((body["lines"] as Array).any(func(l: Variant) -> bool: return str(l).contains("the rules core cannot resolve its cast"))) \
			.override_failure_message("a dead caster's list is not a hold: %s" % str(body["lines"])).is_false()
		assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))).is_equal(held_before)
		_assert_tail(body, 0)
		break
	assert_bool(seen).override_failure_message("fixture: no seed killed the caster in its Dangerous test").is_true()


## Round 3 (R3-3): the same tail on a HELD list (no dice roller for the casts, the guard's own reason): the Tough caster loses a wound to
## the Dangerous test the table rolled, the list is held, and the tail still refreshes the discs and writes the `pre` block
## with that loss. PLANT: drop the tail from `_hold_casts` -> no pre line, the disc keeps the old count.
func test_a_held_cast_list_leaves_the_cast_leg_tail(timeout := 300000) -> void:
	var seen := false
	for s in range(0, 24):
		var held_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))
		var door := await _run(PSYCHIC_BLAST, s, "sub", {"no_board": true, "dangerous": true, "caster_tough": 3, "no_roller": true})
		var left := int(((door["caster_wounds"] as Array)[0] as Dictionary)["wounds"])
		if left <= 0 or left >= 3:
			continue   # unhurt or dead: not the case under test
		seen = true
		_assert_held(door, held_before, "no_roller", "no tray", 0)
		_assert_tail(door, left, 0)
		break
	assert_bool(seen).override_failure_message("fixture: no seed wounded the caster without killing it").is_true()


## Round 3 (R3-5): a cast list the CORE refuses before any die (its book lacks the spell) is held with the same tail: the `pre`
## block is written on the refusal too, with the wound the Dangerous test (paid by the table after the refused probe) took.
## PLANT: drop the tail from `_hold_casts` -> no pre line.
func test_a_core_refusal_writes_the_pre_block(timeout := 300000) -> void:
	var seen := false
	for s in range(0, 24):
		var body := await _run(UNKNOWN_BOLT, s, "body", {"dangerous": true, "caster_tough": 3})
		var left := int(((body["caster_wounds"] as Array)[0] as Dictionary)["wounds"])
		if left <= 0 or left >= 3:
			continue
		seen = true
		assert_bool((body["lines"] as Array).any(func(l: Variant) -> bool: return str(l).contains("the rules core cannot resolve its cast") and str(l).ends_with("held"))) \
			.override_failure_message("seed %d: the refused list is not held: %s" % [s, str(body["lines"])]).is_true()
		_assert_tail(body, left)
		break
	assert_bool(seen).override_failure_message("fixture: no seed wounded the caster without killing it").is_true()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message("the core's probe did not refuse").is_greater(0)


## The cast-leg tail of one run: ONE `pre` line whose block names the caster with what the Dangerous test left of it
## (`wounds_left` = 0: dead, `alive` 0), the hand-over flags are used up, and the caster's disc shows the tokens after the
## planner's spend (`tokens_after`).
func _assert_tail(door: Dictionary, wounds_left: int, tokens_after: int = 2) -> void:
	var pre: Array = door["pre"]
	assert_int(pre.size()).override_failure_message("one pre line per cast leg: %s" % str(pre)).is_equal(1)
	if pre.is_empty():
		return
	var units: Dictionary = (JSON.parse_string(str(pre[0])) as Dictionary).get("units", {})
	var rec: Dictionary = units.get(str((door["ids"] as Array)[0]), {})
	assert_bool(rec.is_empty()).override_failure_message("the caster's own Dangerous loss is not in pre: %s" % str(pre[0])).is_false()
	assert_int(int(rec.get("alive", -1))).override_failure_message("pre: %s" % str(rec)).is_equal(1 if wounds_left > 0 else 0)
	var wounds: Array = (rec.get("wounds", []) as Array).map(func(v: Variant) -> int: return int(v))   # JSON numbers are floats
	assert_array(wounds).override_failure_message("pre: %s" % str(rec)).is_equal([wounds_left] if wounds_left > 0 else [])
	assert_int(int(door["flags_left"])).override_failure_message("the hand-over flags were not used up").is_equal(0)
	if wounds_left > 0:
		assert_str(str(door["marker"])).override_failure_message("the caster disc was not refreshed").is_equal(str(tokens_after))


## R-RULES F1: a planned burst of casts that fails the casts-alone call's opening guard must not vanish: the door holds the
## list with one line naming the reason, counts it as `held_cast`, throws no cast die and leaves the planner's spend standing.
## The guard's reason is reachable from the switches: no dice roller. RED before F1: the guard returned false with nothing
## written.
func test_a_cast_without_a_dice_roller_is_held() -> void:
	var held_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))
	var roller = _main.dice_roller_control
	_main.dice_roller_control = null
	var door := await _run(TERROR_SEEKER, 0, "sub")
	_main.dice_roller_control = roller
	_assert_held(door, held_before, "no_roller", "no tray")


## The F1 invariants of one held cast list: one held line naming the reason, one `held_cast` count, no cast die, the planned
## spend unspent by the door (`tokens_after`: the planner paid its attempt at plan time).
func _assert_held(door: Dictionary, held_before: int, why: String, note: String, tokens_after: int = 2) -> void:
	var lines: Array = door["lines"]
	var held := lines.filter(func(l: Variant) -> bool: return str(l).contains("the rules core cannot resolve its cast (%s) - held" % why))
	assert_int(held.size()).override_failure_message("%s: no held line with %s: %s" % [note, why, str(lines)]).is_equal(1)
	assert_bool((door["rolls"] as Array).any(func(r: String) -> bool: return r.begins_with("cast|"))) 		.override_failure_message("%s: a cast die was thrown: %s" % [note, str(door["rolls"])]).is_false()
	assert_int(int(door["tokens"])).override_failure_message("%s: the door spent tokens" % note).is_equal(tokens_after)
	assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))) 		.override_failure_message("%s: the hold is not counted" % note).is_equal(held_before + 1)
	assert_bool(bool(door["takes"])).override_failure_message("%s: an activation with the door off was taken" % note).is_false()


## A caster that RUSHES is taken too: the door used to take a Rush only for a unit that moves through, so every rushing caster stayed
## on the table (23 of the 25 casting activations never asked of the door in a 10-game soak). The planner's Rush (8 in, inside the 12 in
## allowance) then the casts, through the body's seams. The core must have resolved them (`core_ran`), not a fallback.
func test_a_rushing_caster_is_taken_by_the_door(timeout := 600000) -> void:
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
## slice-refused rule (Unpredictable Fighter Mark) - go through the core's casts-alone call (`run_casts`) on the table's board, for a
## buff, a debuff on three foes, a damage spell, a fizzle and a Dangerous test the body paid first.
func test_casts_the_one_call_does_not_take_go_through_the_core(timeout := 900000) -> void:
	var bad: Array = []
	bad.append_array(await _grid(TERROR_SEEKER, {"charge": true}, "sub"))
	_refuse_utility_buff(true)   # one-core-beats DOOR-2b lifted the beat group; a test group keeps this caster slice-refused
	bad.append_array(await _grid(TERROR_SEEKER, {"rules": ["Caster", "Unpredictable Fighter Mark"]}, "sub"))
	_refuse_utility_buff(false)
	bad.append_array(await _grid(BLOODTHIRST, {"charge": true}, "sub"))
	bad.append_array(await _grid(PSYCHIC_BLAST, {"charge": true, "foe_models": 10}, "sub"))
	bad.append_array(await _grid(BLOODTHIRST, {"charge": true, "fizzle": true}, "sub"))
	# seed 3's Dangerous die is a 1 that destroys the one-model caster: no activation is left to cast
	bad.append_array(await _grid(TERROR_SEEKER, {"charge": true, "dangerous": true, "seeds": [0, 1, 2, 8, 11]}, "sub"))
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()


func test_a_paid_cast_with_a_failed_recapture_holds_the_volley_and_names_the_reason() -> void:
	var before := int(CoreActivation.legacy.get("held", {}).get("no_handle", 0))
	var body := await _run(TERROR_SEEKER, 5, "body", {"shoot": true, "fail_recapture": true})
	assert_int(body.sub_taken).is_equal(1)
	assert_int(body.core_ran).is_zero()
	assert_str(str(body.lines)).contains("no_handle")
	assert_int(int(CoreActivation.legacy.get("held", {}).get("no_handle", 0))).is_equal(before + 1)


## one-core-cast C1: a caster with a rifle on a Dangerous block plans a spell the core refuses (its book lacks it). The
## probe refuses the casts, so the body pays the test and the cast is held (one-core-cast DOOR) - and the volley is still the core's:
## `_solo_ai_casts` marks the report `table_paid`, the one call recaptures the board and throws the volley's hit die.
func test_a_refused_probe_leaves_the_volley_to_the_core(timeout := 300000) -> void:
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
## call (`run_casts`) on the same seeds: every case is taken and leaves the recorded lines, rolls with their legs, units, rng and spell
## records.
func test_the_body_and_aof_rows_through_the_casts_alone_call_equal_the_tables_record(timeout := 900000) -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.CAST_MORE_FAMILY))
	var names: Array = Harness.CAST_BODY_ROWS + Harness.CAST_AOF_ROWS
	var sub := want.duplicate(true)
	sub["cases"] = (sub["cases"] as Array).filter(func(c: Variant) -> bool: return names.has(str((c as Dictionary)["scenario"])))
	var got := {"schema": want["schema"], "family": want["family"], "provenance": Harness.provenance(), "cases": []}
	# The archived cast die used the attack label. Keep its face, threshold and separate verdict.
	for sample in sub["cases"]:
		var recorded: Array = sample["lines"]
		for i in range(1, recorded.size()):
			if str(recorded[i]).contains(": cast roll "):
				recorded[i - 1] = str(recorded[i - 1]).replace(" → 1 hit (", " → casting attempt (").replace(" → 0 hits (", " → casting attempt (")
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
	# The archived rows repeat a short declaration before the one with cost and threshold.
	# Spell Blast(X) logs its hit multiplier before the defender's save line from epoch 199.
	for sample in sub["cases"]:
		var lines: Array = sample["lines"]
		if str(lines[0]).contains(" casts ") and str(lines[1]).begins_with(str(lines[0]) + " — needs "):
			lines.pop_front()
		if str(sample["scenario"]) == "aof_blast":
			var save_at := lines.find_custom(func(l: Variant) -> bool: return str(l).begins_with("COMBAT|Foe saves on "))
			if save_at >= 0:
				lines.insert(save_at, "COMBAT|Blast(3): 2 hits ×3 → 6 hits")
	var problems := Harness.compare(sub, got)
	assert_array(problems).override_failure_message("\n".join(problems.slice(0, 6))).is_empty()


## CC-15 prep: the door's census for the soak. Casting activations seen at the body's cast slot, the probe's takes and its refusals
## (with the core's reason), and the casts the one call did not take but the casts-alone call did, all in the census file the soak reads.
func test_the_door_counts_what_it_takes_refuses_and_falls_back_for_the_soak() -> void:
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
	await _run(TERROR_SEEKER, 0, "body", {"charge": true})   # taken by the predicate, its casts by the casts-alone call
	var path := ProjectSettings.globalize_path("user://cc15_census.json")
	var saved := OS.get_environment("NML_TABLE_CENSUS")
	OS.set_environment("NML_TABLE_CENSUS", path)
	CoreActivation.dump_legacy()
	OS.set_environment("NML_TABLE_CENSUS", saved)
	var door: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string(path)) as Dictionary).get("cast_door", {})
	assert_int(int(door.get("seen", -1))).is_equal(3)
	assert_int(int(door.get("taken", -1))).is_equal(1)
	assert_int(int(door.get("fallbacks", -1))).is_equal(0)
	assert_int(int(door.get("probe_refusals", -1))).is_equal(1)
	assert_int((door.get("reasons", []) as Array).size()).is_equal(1)
	assert_str(str((door["reasons"] as Array)[0])).contains("has no spell named")
	# one-core-cast K1: the casts the one call could not run went through the casts-alone call; the refused spell was refused there too
	assert_int(int(door.get("sub_taken", -1))).is_equal(1)
	assert_int(int(door.get("sub_refusals", -1))).is_equal(1)
	assert_str(str(door.get("sub_reasons", []))).contains("has no spell named")
	# why a casting activation is not asked: no board, a unit the slice refuses (a test group refuses Precision Tag since one-core-beats
	# DOOR-2b lifted the beat group), an action the door does not take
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
	SoloHarness.release_ai_board(_main)
	assert_dict(CoreActivation.cast_not_asked).is_equal({"no_handle": 1, "unit:unit_rule:Precision Tag": 1, "action:%d" % AiDecision.Action.CHARGE: 1})


## One-core-beats 3.5b: a casting activation carrying a pre-attack beat (Mend here) is taken by the AI door's single
## core call (no `beat_primitive` refusal in `cast_not_asked`) and runs casts then Mend in core order.
func test_a_casting_unit_with_a_pre_attack_beat_is_taken_in_core_order() -> void:
	CoreActivation.cast_not_asked = {}
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "battle_brothers", "Protective Dome")
	var mender := ParityTable._make_unit(_main, MYSTIC.merged({
		"key": "mn", "name": "Mender", "faction_folder": "battle_brothers", "models": 2, "tough": 3, "rules": ["Caster", "Mend"]
	}, true), STAFF)
	var foe := ParityTable._make_unit(_main, FOE, {})
	(mender.models[1] as ModelInstance).wounds_current = 1
	mender.casts_current = 2
	var cast := {"caster": mender, "caster_unit": mender, "name": str(spell["name"]), "spell": spell,
		"targets": [mender], "boost": 0, "interference": 0, "base_target": 4, "threshold": int(spell["threshold"]),
		"owner_label": "AI (Mender)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	var h := CoreActivation.capture(_main)
	mender.spend_caster_points(int(spell["threshold"]))
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_rec.calls.clear()
	var trace_tap := func(line: Dictionary) -> void: _rec.calls.append("log " + str(line["text"]))
	_main.battle_log.entry_added.connect(trace_tap)
	CoreShadow.tap.clear()
	CoreShadow.tapping = true
	_main.seed_tray_rng(0)
	var runs_before := CoreActivation.ai_runs
	var res: Dictionary = await SoloHarness.ai_cast_and_beats(_main, mender, report, h)
	CoreShadow.tapping = false
	_main.battle_log.entry_added.disconnect(tap)
	_main.battle_log.entry_added.disconnect(trace_tap)
	var calls: Array = _rec.calls.duplicate()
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
	var mend_leg := str((rolls[mend_idx] as Dictionary).get("leg", "")) if mend_idx >= 0 else ""
	assert_bool(mend_leg != "spell").override_failure_message("Mend's die is not part of the cast: %s" % str(rolls)).is_true()
	var begin_i: int = calls.find("begin Mender casts Protective Dome")
	var end_i := -1
	if begin_i >= 0:
		for i in range(begin_i + 1, calls.size()):
			if str(calls[i]) == "end":
				end_i = i
				break
	var mend_line_i := -1
	for i in calls.size():
		if str(calls[i]).begins_with("log ") and str(calls[i]).contains("Mend:"):
			mend_line_i = i
			break
	assert_bool(begin_i >= 0 and end_i >= 0 and mend_line_i > end_i).override_failure_message("the cast must close before Mend: begin %d end %d Mend line %d calls %s" % [begin_i, end_i, mend_line_i, str(calls)]).is_true()
	assert_int(lines.filter(func(l: String) -> bool: return l.contains("Mend:")).size()).is_equal(1)
	assert_int(wounds_after).override_failure_message("Mend must heal the wounded Tough model").is_greater(1)


const MORTAR := {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Indirect"]}
const INDIRECT_NOTE := "Indirect: Mystic did not Hold \u2014 its Indirect weapons need line of sight"


## The volley body's own call (`_run_ai_shooting`) after the cast slot: an Advancing caster with an Indirect weapon, whose casts
## the door resolves. Returns the lines.
func _run_note(seed: int) -> Array:
	var caster := ParityTable._make_unit(_main, MYSTIC, MORTAR)
	var foe := ParityTable._make_unit(_main, FOE, {})
	var cast := {"caster": caster, "caster_unit": caster, "name": str(BLOODTHIRST["name"]), "spell": BLOODTHIRST, "targets": [foe],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": int(BLOODTHIRST["threshold"]), "owner_label": "AI (Mystic)", "interference_open": false,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"unit": caster, "action": AiDecision.Action.ADVANCE, "moved": true, "can_shoot": true, "casts": [cast]}
	_main.solo_controller.ai_slot = 1   # the caster (player 1) is the AI's: `_run_ai_shooting` picks the other side's Foe as its target
	_main.solo_controller.human_slot = 2
	_main._solo_spell_tokens_active.clear()
	caster.casts_current = 3
	var h := CoreActivation.capture(_main)
	caster.spend_caster_points(3)
	_main._solo_act_flags = _main._solo_unit_flags()
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(seed)
	_main._solo_core_ai_h = h
	var takes: bool = CoreActivation.takes_ai_activation(_main, caster, report)
	await _main._solo_ai_casts(caster, report, takes)
	assert_bool(report.has("cast_door")).override_failure_message("the probe did not take the activation: %s" % str(CoreActivation.cast_probe_reasons)).is_true()
	await _main._run_ai_shooting(report)
	assert_bool(report.has("volley_note")).override_failure_message("the held note outlived the call").is_false()
	SoloHarness.release_ai_board(_main)
	_main.battle_log.entry_added.disconnect(tap)
	_main.solo_controller.ai_slot = 2
	_main.solo_controller.human_slot = 1
	for gu in [caster, foe]:
		_main._solo_spell_mods.erase((gu as GameUnit).get_instance_id())
	_main._solo_spell_tokens_active.clear()
	Harness._free_units(_main, [caster, foe])
	await _main.get_tree().process_frame
	return lines


## The Indirect note is the volley body's line, written before its core call; with the cast door the note waits and lands after
## the casts. The note is written exactly once, and the casts' lines come before it.
func test_the_indirect_note_keeps_the_tables_place_behind_the_casts() -> void:
	var bad: Array = []
	for s in SEEDS:
		var door := await _run_note(s)
		var texts := door.map(func(l: Variant) -> String: return str(l).get_slice("|", 1))
		var results := texts.filter(func(t: String) -> bool: return t.begins_with("Infuse Bloodthirst: cast roll "))
		if results.size() != 1 or texts.count(INDIRECT_NOTE) != 1 or texts.find(INDIRECT_NOTE) <= texts.find(results[0]):
			bad.append("seed %d: the note is not written once after the casts: %s" % [s, str(texts)])
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 2))).is_empty()


## At pending epoch 157 (Indirect requires declared Hold), the rules core emits the Indirect note itself right before
## the volley announce even for a stationary Advance; the cast door must finish the cast before it and drop the
## buffered table copy so the note appears once, after the cast's effect lines and before the volley announce.
func test_the_indirect_note_is_written_once_after_casts_at_epoch_157() -> void:
	var saved := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 157
	var bad: Array = []
	for s in [0, 1]:
		var door := await _run_note(s)
		var texts := door.map(func(l: Variant) -> String: return str(l).get_slice("|", 1))
		var note_at := texts.find(INDIRECT_NOTE)
		var fires_at := texts.find("Mystic fires at Foe")
		var active_at := texts.find("Infuse Bloodthirst on Foe is ACTIVE: grants Unpredictable Fighter — applies ONCE")
		if texts.count(INDIRECT_NOTE) != 1 or note_at <= active_at or note_at >= fires_at:
			bad.append("seed %d: count=%d note=%d active=%d fires=%d lines=%s" % [
				s, texts.count(INDIRECT_NOTE), note_at, active_at, fires_at, str(texts)])
	AiActRecorder.rules_epoch = saved
	assert_array(bad).override_failure_message("\n".join(bad)).is_empty()


## Casting Buff picks a model: the record the core leaves on the host counts for the host's cast alone, its joined caster
## Hero keeps the plain target. The record goes the table's own way (the delta's `beat_buffs_left`) and is asked like a cast.
func test_a_casting_buff_record_counts_for_its_own_model_alone() -> void:
	var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "lead", "name": "Elder"}, true), STAFF)
	var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "sh", "name": "Shaman", "x_in": -1.5,
		"rules": ["Hero", "Caster"]}, true), STAFF)
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	CoreActivation._land_beat_buffs(_main, host, {"beat_buffs_left": [
		{"name": "Casting Buff", "casting_mod": 1, "duration": "once", "model": true}]})
	var nets := [int(SoloController.caster_casting_net(host)["net"]), int(SoloController.caster_casting_net(hero)["net"])]
	SoloHarness.set_spell_mods(_main, host, [])
	Harness._free_units(_main, [host, hero])
	assert_array(nets).override_failure_message("host, Hero: %s" % str(nets)).is_equal([1, 0])


const CEREBRAL_TRAUMA := {"name": "Cerebral Trauma", "threshold": 3, "range_in": 24, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["AP(1)", "Smash"]}}
const ROT_WAVE := {"name": "Rot Wave", "threshold": 2, "range_in": 18, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 4, "weapon_rules": []}}


## The first seed (from 1) whose tray dice open with `want`: an int is an exact face, a Callable(face) -> bool a condition.
## `_run` reseeds the tray with it, so a case's roll sequence is exact instead of searched seed by seed.
func _seed_where(want: Array) -> int:
	for s in range(1, 500000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		var ok := true
		for w in want:
			var d := rng.randi_range(1, 6)
			ok = (d == int(w)) if w is int else bool((w as Callable).call(d))
			if not ok:
				break
		if ok:
			return s
	return 0


## The toast a stage card was recorded with (`phase <title> | announce <n> | toast <text> | lines <..>`).
func _toast_of(card: String) -> String:
	var i := card.find(" | toast ")
	if i < 0:
		return ""
	var rest := card.substr(i + " | toast ".length())
	var j := rest.find(" | ")
	return rest if j < 0 else rest.substr(0, j)


## The Effect cards' toasts of `spell`'s damage cast, in order.
func _effect_toasts(cards: Array, spell: String) -> Array:
	var out: Array = []
	for c in cards:
		var card := str(c)
		if card.begins_with("phase Effect") and _toast_of(card).begins_with(spell + ": "):
			out.append(_toast_of(card))
	return out


## The battle-log lines that show a dead model landing a second time under the dice (a cast landing landed twice).
func _twice_landed(lines: Array) -> Array:
	return lines.filter(func(l: Variant) -> bool: return str(l).contains("left the table under the dice"))


## The reader's board: a damage cast that ends its reply (no line follows the cast) still shows the real loss in its toast -
## the core marks the reply's cast landings (`cast_landings`) and the close lands exactly those before the toast.
func test_a_cast_that_ends_its_reply_shows_its_losses_in_the_toast() -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 6, 6, 6, 6, 6, 6])   # cast passes; of 6 saves at 6+ (AP 2) one fails (1..5), five are sixes
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var door := await _run(PSYCHIC_BLAST, seed, "run_ai", {"foe_models": 10})
	var why := "seed %d: rolls %s\nlines %s\ncards %s" % [seed, str(door["rolls"]), str(door["lines"]), str(door["cards"])]
	assert_int(int((door["final"] as Array)[1]["alive"])).override_failure_message("fixture, one model falls:\n" + why).is_equal(9)
	var toasts: Array = _effect_toasts(door["cards"], "Psychic Blast")
	assert_int(toasts.size()).override_failure_message("one Effect card:\n" + why).is_equal(1)
	if toasts.size() == 1:
		assert_str(str(toasts[0])).override_failure_message(why).is_equal("Psychic Blast: 6 hits → 1 wound land — Foe loses 1 model")
	assert_array(_twice_landed(door["lines"])).override_failure_message(why).is_empty()


## A damage cast with every save made still says zero losses (the toast reads the landed models, not a guess).
func test_a_cast_without_a_loss_still_says_zero_models() -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4, func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4, func(f: int) -> bool: return f >= 4])   # cast passes; all 4 saves at 4+ pass
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var door := await _run(ROT_WAVE, seed, "run_ai", {"faction": "plague_disciples", "foe_models": 10})
	var why := "seed %d: rolls %s\nlines %s\ncards %s" % [seed, str(door["rolls"]), str(door["lines"]), str(door["cards"])]
	assert_int(int((door["final"] as Array)[1]["alive"])).override_failure_message("fixture, no model falls:\n" + why).is_equal(10)
	var toasts: Array = _effect_toasts(door["cards"], "Rot Wave")
	assert_int(toasts.size()).override_failure_message("one Effect card:\n" + why).is_equal(1)
	if toasts.size() == 1:
		assert_str(str(toasts[0])).override_failure_message(why).is_equal("Rot Wave: 4 hits → 0 wounds land — Foe loses 0 models")
	assert_array(_twice_landed(door["lines"])).override_failure_message(why).is_empty()


## A Mend heal follows the cast in the same reply (the cast closes inside the line loop): the toast counts the cast's own
## landings alone and the heal still lands, once.
func test_a_mend_heal_after_the_cast_keeps_the_toasts_losses() -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 5, func(f: int) -> bool: return f >= 5, func(f: int) -> bool: return f >= 5,
		func(f: int) -> bool: return f >= 5, func(f: int) -> bool: return f >= 5,
		func(f: int) -> bool: return f >= 5])   # cast passes; one save at 5+ (AP 1) fails, five pass
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var door := await _run(CEREBRAL_TRAUMA, seed, "run_ai", {"faction": "battle_brothers", "rules": ["Caster", "Mend"],
		"caster_tough": 3, "caster_wounds": 1, "foe_models": 10})
	var why := "seed %d: rolls %s\nlines %s\ncards %s" % [seed, str(door["rolls"]), str(door["lines"]), str(door["cards"])]
	var mend: Array = (door["lines"] as Array).filter(func(l: Variant) -> bool: return str(l).contains("Mend: Mystic heals"))
	assert_int(mend.size()).override_failure_message("fixture, one heal line:\n" + why).is_equal(1)
	assert_int(int((door["final"] as Array)[1]["alive"])).override_failure_message("fixture, one model falls:\n" + why).is_equal(9)
	assert_int(int((door["caster_wounds"] as Array)[0]["wounds"])).override_failure_message("the heal lands:\n" + why).is_greater(1)
	var toasts: Array = _effect_toasts(door["cards"], "Cerebral Trauma")
	assert_int(toasts.size()).override_failure_message("one Effect card:\n" + why).is_equal(1)
	if toasts.size() == 1:
		assert_str(str(toasts[0])).override_failure_message(why).is_equal("Cerebral Trauma: 6 hits → 1 wound land — Foe loses 1 model")
	assert_array(_twice_landed(door["lines"])).override_failure_message(why).is_empty()


## A cast that wipes its target: the loss asks no morale die, so the reply that lands it is the one that ends the cast, and
## the early landing at the mark is what puts the loss in the toast (red with that landing taken out).
func test_a_cast_that_wipes_its_target_shows_the_losses_in_the_toast() -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 6, func(f: int) -> bool: return f < 6, func(f: int) -> bool: return f < 6,
		func(f: int) -> bool: return f < 6, func(f: int) -> bool: return f < 6, func(f: int) -> bool: return f < 6])   # cast passes; all six saves at 6+ (AP 2) fail
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var door := await _run(PSYCHIC_BLAST, seed, "run_ai", {"foe_models": 1})
	var why := "seed %d: rolls %s\nlines %s\ncards %s" % [seed, str(door["rolls"]), str(door["lines"]), str(door["cards"])]
	var morale: Array = (door["lines"] as Array).filter(func(l: Variant) -> bool: return str(l).contains("morale"))
	assert_array(morale).override_failure_message("fixture, a dead target asks no morale die:\n" + why).is_empty()
	assert_int(int((door["final"] as Array)[1]["alive"])).override_failure_message("fixture, the last model falls:\n" + why).is_equal(0)
	var toasts: Array = _effect_toasts(door["cards"], "Psychic Blast")
	assert_int(toasts.size()).override_failure_message("one Effect card:\n" + why).is_equal(1)
	if toasts.size() == 1:
		assert_str(str(toasts[0])).override_failure_message(why).is_equal("Psychic Blast: 6 hits → 1 wound land — Foe loses 1 model")
	assert_array(_twice_landed(door["lines"])).override_failure_message(why).is_empty()


## Two casters in one activation (a host and its joined hero): each cast's toast shows its own loss, the first cast's
## landing is not landed again at the second close, and the last close lands the last cast's casualties before its toast.
func test_two_casters_in_one_activation_each_show_their_own_losses() -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f >= 4, func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4])   # cast 1 passes and kills one, cast 2 passes and kills two (saves at 4+)
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "lead", "name": "Elder",
		"faction_folder": "plague_disciples"}, true), STAFF)
	var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "sh", "name": "Shaman", "x_in": -1.5,
		"faction_folder": "plague_disciples", "rules": ["Hero", "Caster"]}, true), STAFF)
	var foe := ParityTable._make_unit(_main, FOE.merged({"models": 10}, true), {})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	host.casts_current = 3
	hero.casts_current = 3
	var casts: Array = []
	for c in [host, hero]:
		casts.append({"caster": c, "caster_unit": host, "name": "Rot Wave", "spell": ROT_WAVE, "targets": [foe],
			"boost": 0, "interference": 0, "base_target": 4, "threshold": int(ROT_WAVE["threshold"]),
			"owner_label": "AI (%s)" % (c as GameUnit).get_name(), "interference_open": false, "boost_sources": [],
			"interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []})
	host.spend_caster_points(int(ROT_WAVE["threshold"]))
	hero.spend_caster_points(int(ROT_WAVE["threshold"]))
	RoundSpellHelper.clear_spell_tokens(_main)
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	CoreShadow.tap.clear()
	CoreShadow.tapping = true
	_rec.calls.clear()
	_main.seed_tray_rng(seed)
	var ok: bool = await CoreActivation.run_casts(_main, host, {"casts": casts})
	CoreShadow.tapping = false
	_main.battle_log.entry_added.disconnect(tap)
	var rolls: Array = CoreShadow.tap.duplicate()
	CoreShadow.tap.clear()
	var cards: Array = _rec.calls.duplicate()
	var foe_alive := foe.get_alive_count()
	for gu in [host, hero, foe]:
		SoloHarness.set_spell_mods(_main, gu as GameUnit, [])
	RoundSpellHelper.clear_spell_tokens(_main)
	Harness._free_units(_main, [host, hero, foe])
	await _main.get_tree().process_frame
	var why := "seed %d: ok %s\nrolls %s\nlines %s\ncards %s" % [seed, ok, str(rolls), str(lines), str(cards)]
	assert_bool(ok).override_failure_message("the casts did not run:\n" + why).is_true()
	assert_int(foe_alive).override_failure_message("fixture, three models fall:\n" + why).is_equal(7)
	var toasts: Array = _effect_toasts(cards, "Rot Wave")
	assert_int(toasts.size()).override_failure_message("one Effect card per cast:\n" + why).is_equal(2)
	if toasts.size() == 2:
		assert_str(str(toasts[0])).override_failure_message(why).is_equal("Rot Wave: 4 hits → 1 wound land — Foe loses 1 model")
		assert_str(str(toasts[1])).override_failure_message(why).is_equal("Rot Wave: 4 hits → 2 wounds land — Foe loses 2 models")
	assert_array(_twice_landed(lines)).override_failure_message(why).is_empty()

## A profile lookup that waits: the Split placement asks for the new unit's profile while the test swaps the table.
class SlowProfile extends OPRApiClient:
	var profile: OPRApiClient.OPRUnit
	var on_wait: Callable

	func named_unit_profile(_book_id: String, _system: String, _faction: String, _unit_name: String, _count: int) -> OPRApiClient.OPRUnit:
		await on_wait.call()
		return profile


## The last model of a human Split unit falls to the first of two casts; the table is replaced while the Split placement is
## asked (the profile lookup waits): the new table gets no loss toast, no "resolves" and no next caster.
func test_a_split_placement_that_waits_through_a_table_replacement_shows_nothing_on_the_new_table() -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4, func(f: int) -> bool: return f < 4, 1, 1, 1,
		func(f: int) -> bool: return f >= 4, 1, 1, 1, 1])   # cast 1 passes and one save at 4+ fails; cast 2 passes, its saves fail
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "lead", "name": "Elder",
		"faction_folder": "plague_disciples"}, true), STAFF)
	var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "sh", "name": "Shaman", "x_in": -1.5,
		"faction_folder": "plague_disciples", "rules": ["Hero", "Caster"]}, true), STAFF)
	var splitter := ParityTable._make_unit(_main, FOE.merged({"key": "sp", "name": "Carrier", "models": 1,
		"faction_folder": "daemons_of_change", "rules": ["Split(Hatchlings [3])"]}, true), {})
	var foe := ParityTable._make_unit(_main, FOE.merged({"models": 10}, true), {})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	host.casts_current = 3
	hero.casts_current = 3
	var casts: Array = []
	for pair in [[host, splitter], [hero, foe]]:
		casts.append({"caster": pair[0], "caster_unit": host, "name": "Rot Wave", "spell": ROT_WAVE, "targets": [pair[1]],
			"boost": 0, "interference": 0, "base_target": 4, "threshold": int(ROT_WAVE["threshold"]),
			"owner_label": "AI (%s)" % (pair[0] as GameUnit).get_name(), "interference_open": false, "boost_sources": [],
			"interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []})
	RoundSpellHelper.clear_spell_tokens(_main)
	var h := CoreActivation.capture(_main)
	host.spend_caster_points(int(ROT_WAVE["threshold"]))
	hero.spend_caster_points(int(ROT_WAVE["threshold"]))
	var hatch := OPRApiClient.OPRUnit.new()
	hatch.name = "Hatchlings"
	hatch.size = 3
	hatch.quality = 5
	hatch.defense = 5
	hatch.game_system = "gf"
	hatch.base_size_round = 25
	hatch.special_rules.assign([])
	var at_load := [-1]
	var slow := SlowProfile.new()
	slow.profile = hatch
	slow.on_wait = func() -> void:
		at_load[0] = _rec.calls.size()
		CoreActivation.reset_all(_main)   # another table is loaded: the core's sessions close and `_tables` goes up
		_main.opr_army_manager.game_units.erase(splitter.unit_id)   # the old table's carrier is not on the loaded one
		await _main.get_tree().process_frame
	var real_api = _main.opr_army_manager.api_client
	var slots_before: Dictionary = _main.solo_ai_slots.duplicate()
	_main.solo_ai_slots = {}   # the carrier is a human seat's unit: its Split placement waits for its owner
	_main.opr_army_manager.api_client = slow
	_rec.calls.clear()
	_main.seed_tray_rng(seed)
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": casts, "cast_door": true}
	var ok: bool = await CoreActivation.run_ai(_main, host, report, null, h, [], true)
	_main.opr_army_manager.api_client = real_api
	slow.free()
	_main.solo_ai_slots = slots_before
	var calls: Array = _rec.calls.duplicate()
	var after: Array = calls.slice(at_load[0]) if at_load[0] >= 0 else []
	for gu in [host, hero, splitter, foe]:
		SoloHarness.set_spell_mods(_main, gu as GameUnit, [])
	RoundSpellHelper.clear_spell_tokens(_main)
	Harness._free_units(_main, [host, hero, splitter, foe])
	await _main.get_tree().process_frame
	var why := "seed %d: ok %s, at_load %d, calls %s" % [seed, ok, at_load[0], str(calls)]
	assert_bool(ok).override_failure_message("the activation did not run:\n" + why).is_true()
	assert_int(splitter.get_alive_count()).override_failure_message("fixture, the carrier's last model falls:\n" + why).is_equal(0)
	assert_int(at_load[0]).override_failure_message("fixture, the Split placement was never asked:\n" + why).is_greater_equal(0)
	var shown: Array = after.filter(func(c: Variant) -> bool:
		return str(c).contains("resolves") or str(c).contains("loses") or str(c).begins_with("begin "))
	assert_array(shown).override_failure_message("the new table got the old table's cast show: %s" % str(after)).is_empty()


## Polls until `cond` holds or `seconds` pass.
func _until(cond: Callable, seconds := 20.0) -> void:
	var waited := 0.0
	while not cond.call() and waited < seconds:
		await _main.get_tree().create_timer(0.01).timeout
		waited += 0.01


## Two casters in one cast-only call; the table is replaced while the first caster's Effect card is
## paused. The hand-over opens no next caster's stage on the new table and writes no "held" line there.
## Without the cure the hand-over opens "begin Shaman casts Rot Wave" on the replaced table.
func test_a_table_replaced_during_the_first_casters_finish_opens_no_next_stage(timeout := 300000) -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f >= 4, func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4])
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "lead", "name": "Elder",
		"faction_folder": "plague_disciples"}, true), STAFF)
	var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "sh", "name": "Shaman", "x_in": -1.5,
		"faction_folder": "plague_disciples", "rules": ["Hero", "Caster"]}, true), STAFF)
	var foe := ParityTable._make_unit(_main, FOE.merged({"models": 10}, true), {})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	host.casts_current = 3
	hero.casts_current = 3
	var casts: Array = []
	for c in [host, hero]:
		casts.append({"caster": c, "caster_unit": host, "name": "Rot Wave", "spell": ROT_WAVE, "targets": [foe],
			"boost": 0, "interference": 0, "base_target": 4, "threshold": int(ROT_WAVE["threshold"]),
			"owner_label": "AI (%s)" % (c as GameUnit).get_name(), "interference_open": false, "boost_sources": [],
			"interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []})
	host.spend_caster_points(int(ROT_WAVE["threshold"]))
	hero.spend_caster_points(int(ROT_WAVE["threshold"]))
	RoundSpellHelper.clear_spell_tokens(_main)
	_rec.calls.clear()
	_rec.hold_title = "Effect"
	var at_load := [-1]
	_rec.when_held = func() -> void:
		at_load[0] = _rec.calls.size()
		CoreActivation.reset_all(_main)   # another table is loaded: the core's sessions close and `_tables` goes up
		_main.opr_army_manager.game_units.erase(foe.unit_id)   # the old table's foe is not on the loaded one
	_main.seed_tray_rng(seed)
	var done := [false]
	var run := func() -> void:
		await CoreActivation.run_casts(_main, host, {"casts": casts})
		done[0] = true
	run.call()
	await _until(func() -> bool: return at_load[0] >= 0)
	(
		assert_int(at_load[0])
		. override_failure_message("fixture, the first cast's Effect card was never paused")
		. is_greater_equal(0)
	)
	_rec._paused = false   # the paused card is advanced
	_rec.skip()
	await _until(func() -> bool: return done[0])
	var calls: Array = _rec.calls.duplicate()
	var after: Array = calls.slice(at_load[0]) if at_load[0] >= 0 else []
	for gu in [host, hero, foe]:
		SoloHarness.set_spell_mods(_main, gu as GameUnit, [])
	RoundSpellHelper.clear_spell_tokens(_main)
	Harness._free_units(_main, [host, hero, foe])
	await _main.get_tree().process_frame
	var why := "seed %d: at_load %d, calls %s" % [seed, at_load[0], str(calls)]
	assert_bool(done[0]).override_failure_message("the cast-only call did not end:\n" + why).is_true()
	var opened: Array = after.filter(func(c: Variant) -> bool: return str(c).begins_with("begin "))
	assert_array(opened).override_failure_message("the next caster's stage opened on the replaced table: %s" % str(after)).is_empty()
	var held: Array = after.filter(func(c: Variant) -> bool: return str(c).contains("held"))
	assert_array(held).override_failure_message("the cast-only call wrote a 'held' line on the replaced table: %s" % str(after)).is_empty()


## The first die has not fallen yet when the table is replaced (the first caster's "Cast" card
## is paused): the cast-only call ends, no die is rolled and the battle log gets no "held" line on the new table.
func test_a_table_replaced_before_the_first_die_writes_no_held_line(timeout := 300000) -> void:
	var seed := _seed_where([func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f >= 4, func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f < 4, func(f: int) -> bool: return f >= 4,
		func(f: int) -> bool: return f >= 4])
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "lead", "name": "Elder",
		"faction_folder": "plague_disciples"}, true), STAFF)
	var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "sh", "name": "Shaman", "x_in": -1.5,
		"faction_folder": "plague_disciples", "rules": ["Hero", "Caster"]}, true), STAFF)
	var foe := ParityTable._make_unit(_main, FOE.merged({"models": 10}, true), {})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	host.casts_current = 3
	hero.casts_current = 3
	var casts: Array = []
	for c in [host, hero]:
		casts.append({"caster": c, "caster_unit": host, "name": "Rot Wave", "spell": ROT_WAVE, "targets": [foe],
			"boost": 0, "interference": 0, "base_target": 4, "threshold": int(ROT_WAVE["threshold"]),
			"owner_label": "AI (%s)" % (c as GameUnit).get_name(), "interference_open": false, "boost_sources": [],
			"interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []})
	host.spend_caster_points(int(ROT_WAVE["threshold"]))
	hero.spend_caster_points(int(ROT_WAVE["threshold"]))
	RoundSpellHelper.clear_spell_tokens(_main)
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_rec.calls.clear()
	_rec.hold_title = "Cast"
	var at_load := [-1]
	_rec.when_held = func() -> void:
		at_load[0] = _rec.calls.size()
		CoreActivation.reset_all(_main)   # another table is loaded: the core's sessions close and `_tables` goes up
		_main.opr_army_manager.game_units.erase(foe.unit_id)   # the old table's foe is not on the loaded one
	_main.seed_tray_rng(seed)
	CoreShadow.tap.clear()
	CoreShadow.tapping = true
	var done := [false]
	var run := func() -> void:
		await CoreActivation.run_casts(_main, host, {"casts": casts})
		done[0] = true
	run.call()
	await _until(func() -> bool: return at_load[0] >= 0)
	(
		assert_int(at_load[0])
		. override_failure_message("fixture, the first caster's Cast card was never paused")
		. is_greater_equal(0)
	)
	_rec._paused = false   # the paused card is advanced
	_rec.skip()
	await _until(func() -> bool: return done[0])
	CoreShadow.tapping = false
	_main.battle_log.entry_added.disconnect(tap)
	var rolls: Array = CoreShadow.tap.duplicate()
	CoreShadow.tap.clear()
	var calls: Array = _rec.calls.duplicate()
	for gu in [host, hero, foe]:
		SoloHarness.set_spell_mods(_main, gu as GameUnit, [])
	RoundSpellHelper.clear_spell_tokens(_main)
	Harness._free_units(_main, [host, hero, foe])
	await _main.get_tree().process_frame
	var why := "seed %d: at_load %d, rolls %s, lines %s, calls %s" % [seed, at_load[0], str(rolls), str(lines), str(calls)]
	assert_bool(done[0]).override_failure_message("the cast-only call did not end:\n" + why).is_true()
	assert_array(rolls).override_failure_message("a die fell on the new table:\n" + why).is_empty()
	var held: Array = lines.filter(func(l: Variant) -> bool:
		return str(l).contains("held") or str(l).contains("cannot resolve its cast"))
	assert_array(held).override_failure_message("the replaced table got a 'held' line:\n" + why).is_empty()
	var opened: Array = (calls.slice(at_load[0]) if at_load[0] >= 0 else []).filter(func(c: Variant) -> bool:
		return str(c).begins_with("begin ") or str(c).begins_with("phase "))
	assert_array(opened).override_failure_message("the replaced table got another stage card: %s" % str(calls)).is_empty()


func test_a_loss_keeps_one_token_for_the_planned_cast_before_shooting() -> void:
	var door := await _run(TERRIFYING_FURY, 5, "run_ai", {"faction": "daemons_of_war", "shoot": true, "remove_first": true})
	assert_int(int(door["tokens"])).is_zero()
	assert_int(int(door["core_ran"])).is_equal(1)
	assert_bool((door["rolls"] as Array).any(func(r: String) -> bool:
		return r.contains("|attack|") and not r.begins_with("cast|"))).is_true()


func test_a_joined_cast_and_an_earned_advance_leave_the_surviving_rifle_its_shot() -> void:
	var strict := GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var host := ParityTable._make_unit(_main, MYSTIC.merged({"key": "bz", "name": "Rifles", "models": 3,
		"rules": [], "z_step_in": 1.3}, true), RIFLE.merged({"count": 3}, true))
	var hero := ParityTable._make_unit(_main, MYSTIC.merged({"key": "sh", "name": "Shaman", "x_in": -1.5,
		"faction_folder": "daemons_of_war", "rules": ["Hero", "Caster"]}, true), STAFF)
	var foe := ParityTable._make_unit(_main, FOE.merged({"x_in": 16.0}, true), {})
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	hero.casts_current = 1
	var cast := {"caster": hero, "caster_unit": host, "name": "Terrifying Fury", "spell": TERRIFYING_FURY, "targets": [foe],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "owner_label": "AI (Shaman)", "interference_open": false,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"unit": host, "action": AiDecision.Action.ADVANCE, "moved": true, "target": foe, "casts": [cast]}
	SoloHarness.record_spell_mod(_main, host, "Great Musician", {"modifier": {"advance_in": 2, "rush_in": 2}, "duration": "once"})
	var h := CoreActivation.capture(_main, true)
	hero.spend_caster_points(1)
	for model: ModelInstance in host.models + hero.models:
		var start: Vector3 = model.node.global_position
		model.node.global_position += Vector3(8.0 * 0.0254, 0, 0)
		_main.solo_controller.last_move_paths.append({"model": model, "path": [start, model.node.global_position]})
	(host.models[0] as ModelInstance).is_alive = false
	(host.models[2] as ModelInstance).is_alive = false
	for member: GameUnit in [host, hero]:
		member.unit_properties["moved_round"] = _main.opr_army_manager.current_round
		member.unit_properties["act_moved_round"] = _main.opr_army_manager.current_round
	SoloHarness.spend_once_kind(_main, host, ["speed"])
	_main.seed_tray_rng(5)
	var runs_before := CoreActivation.ai_runs
	var result := await SoloHarness.ai_cast_slot(_main, host, report, h, true)
	GraphicsSettings.enforce_movement_limit = strict
	assert_bool(result.marked).is_true()
	assert_int(CoreActivation.cast_probe_refusals).override_failure_message(str(CoreActivation.cast_probe_reasons)).is_zero()
	assert_int(CoreActivation.ai_runs - runs_before).is_equal(1)
	assert_bool(bool(report.get("volley_fired", false))).is_true()
