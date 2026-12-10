extends GdUnitTestSuite
## Shared morale test routed through NmlCore.step_morale: verifies that solo, hotseat Automatic, and
## online Automatic tables resolve `_solo_morale_test` through NmlCore without leaking handles, that
## the 16 golden morale witness cases pass byte-for-byte on the core path, and that core and table
## agree across Shaken auto-fail, Rout, Banner/Bravery Aura/Valiant, Fearless, No Retreat, Hero
## quality (accept & decline), and lone-hero epoch gating.
## Real: scenes/main.tscn, NmlCore, _solo_morale_test, battle_log. Constructed: minimal units and a
## transport stub for the online seat check.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "x_in": 0.0, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": [], "models": 4}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: Node
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.lesson_paused(_main, true)


func after_test() -> void:
	_end_session()
	AiActRecorder.rules_epoch = _epoch0
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _clear_units() -> void:
	for u in _main.opr_army_manager.game_units.values():
		MoraleHarness.clear_spell_mods(_main, u as GameUnit)
		for m in (u as GameUnit).models:
			(m as ModelInstance).node.queue_free()
	_main.opr_army_manager.game_units.clear()


func _fake_online_host() -> void:
	_end_session()
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn 1\n" \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n" \
		+ "func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:\n" \
		+ "\tsent.append({\"m\": method, \"a\": args})\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append({\"cmd\": type, \"a\": [payload, target_peer]})\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	_net = src.new()
	_net.is_host = true
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net


func _end_session() -> void:
	if _main != null and _real_net != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null


func _seed_faces(want: Array) -> void:
	for cand in range(10000):
		var rng := RandomNumberGenerator.new()
		rng.seed = cand
		var ok := true
		for w in want:
			if rng.randi_range(1, 6) != int(w):
				ok = false
				break
		if ok:
			_main.seed_tray_rng(cand)
			return
	fail("no seed for faces %s" % str(want))


func _run_seat(seat: String) -> Dictionary:
	_end_session()
	_clear_units()
	MoraleHarness.clear_controller(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	CoreActivation._env = 1
	if seat == "solo":
		SoloHarness.start(_main, [2], 1)
	elif seat == "hotseat":
		_main.solo_ai_slots = {}
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		SoloHarness.controller(_main)
	else:
		_fake_online_host()
		_main.solo_ai_slots = {}
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		SoloHarness.controller(_main)
	var pid := 2 if seat == "solo" else 1
	var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": "Squad", "quality": 4}, true), {})
	_seed_faces([3])
	var passed := await MoraleHarness.morale_test(_main, u, "AI (Squad)" if pid == 2 else "P1 (Squad)", false)
	var out := {
		"passed": passed,
		"shaken": u.is_shaken,
		"core_used": MoraleHarness.core_header_done(_main),
		"handles": MoraleHarness.core_live_handles(_main),
	}
	_end_session()
	return out


func test_morale_routes_through_core_on_every_seat_type(timeout := 120000) -> void:
	for seat in ["solo", "hotseat", "online"]:
		var r := await _run_seat(seat)
		assert_bool(bool(r["core_used"])).override_failure_message(
			"%s morale test bypassed NmlCore" % seat).is_true()
		assert_int(int(r["handles"])).override_failure_message(
			"%s morale test leaked core handle(s)" % seat).is_equal(0)
		assert_bool(bool(r["passed"])).override_failure_message("%s expected fail on 3 vs Q4+" % seat).is_false()
		assert_bool(bool(r["shaken"])).override_failure_message("%s expected Shaken" % seat).is_true()
	await E2EBoot.settle(get_tree())


func test_golden_morale_fixture_matches_through_core(timeout := 120000) -> void:
	_clear_units()
	MoraleHarness.clear_controller(_main)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	CoreActivation._env = 1
	var want := Harness.load_fixture(Harness.fixture_path(Harness.MORALE_FAMILY))
	assert_bool(want.is_empty()).is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MORALE_FAMILY)
	var problems := Harness.compare(want, got)
	assert_array(problems).override_failure_message(
		"core morale diverged from golden_morale.json:\n%s" % "\n".join(problems)).is_empty()
	assert_bool(MoraleHarness.core_header_done(_main)).override_failure_message(
		"golden morale capture bypassed NmlCore").is_true()
	assert_int(MoraleHarness.core_live_handles(_main)).is_equal(0)
	await E2EBoot.settle(get_tree())


func _run_rule_case(spec: Dictionary) -> Dictionary:
	_clear_units()
	MoraleHarness.clear_controller(_main)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)
	AiActRecorder.rules_epoch = int(spec.get("epoch", _epoch0))
	var pid := int(spec.get("player", 2))
	var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({
		"player": pid, "name": "Squad", "quality": int(spec.get("quality", 4)),
		"models": int(spec.get("models", 4)), "rules": spec.get("rules", []),
	}, true), {})
	for i in range(int(spec.get("dead", 0))):
		(u.models[u.models.size() - 1 - i] as ModelInstance).is_alive = false
	u.is_shaken = bool(spec.get("shaken", false))
	if bool(spec.get("act_moved", false)):
		u.unit_properties["act_moved_round"] = 2
		u.unit_properties["moved_round"] = 2
	if spec.has("use_hero"):
		u.unit_properties["hero_tests_morale"] = bool(spec["use_hero"])
	var hero: GameUnit = null
	if spec.has("hero_quality"):
		hero = ParityTable._make_unit(_main, SIDE.merged({
			"player": pid, "name": "Captain", "quality": int(spec["hero_quality"]),
			"x_in": 1.0, "models": 1, "rules": spec.get("hero_rules", ["Hero"]),
		}, true), {})
		hero.unit_properties["attached_to"] = u
		u.unit_properties["attached_heroes"] = [hero]
		hero.is_shaken = bool(spec.get("hero_shaken", false))
	if spec.has("once_mod"):
		var recs := [{"spell": str(spec["once_mod"]), "morale_mod": int(spec.get("mod_val", 1)), "duration": "once"}]
		MoraleHarness.set_spell_mods(_main, u, recs)
		u.unit_properties["spell_records"] = recs.duplicate(true)
	_seed_faces(spec["faces"])
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append("%d|%s" % [int(e["category"]), str(e["text"])])
	_main.battle_log.entry_added.connect(tap)
	var passed := await MoraleHarness.morale_test(_main, u, "AI (Squad)" if pid == 2 else "You",
		bool(spec.get("melee", false)), str(spec.get("cause", "")))
	_main.battle_log.entry_added.disconnect(tap)
	return {
		"passed": passed,
		"shaken": u.is_shaken,
		"hero_shaken": hero.is_shaken if hero != null else false,
		"alive": u.get_alive_count(),
		"hero_alive": hero.get_alive_count() if hero != null else -1,
		"once_kept": MoraleHarness.has_spell_mods(_main, u),
		"lines": lines,
		"core_used": MoraleHarness.core_header_done(_main),
		"handles": MoraleHarness.core_live_handles(_main),
	}


## Expected outcomes, unit state, once-mod retention, and exact battle-log lines recorded from the
## deleted GDScript table resolver (`origin/main` 462a4387a) across 16 rule cases.
func test_morale_rule_matrix_matches_table(timeout := 120000) -> void:
	var cases: Array[Dictionary] = [
		{"name": "shaken_autofail_keeps_once", "shaken": true, "once_mod": "Great Banner", "faces": [6],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 4, "once_kept": true,
				"lines": ["1|Squad is already Shaken — automatically fails morale (GF 3.6)", "1|Squad fails morale — Shaken"]}},
		{"name": "melee_rout_at_half", "melee": true, "dead": 2, "quality": 5, "faces": [2],
			"want": {"passed": false, "shaken": false, "hero_shaken": false, "alive": 0, "once_kept": false,
				"lines": ["1|AI (Squad): 2 → failed (5+)", "1|Squad fails morale at half strength — ROUTS", "1|Squad takes 2 wounds (0/4)", "1|Squad destroyed"]}},
		{"name": "shooting_half_shaken_not_rout", "melee": false, "dead": 2, "quality": 5, "faces": [2],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 2, "once_kept": false,
				"lines": ["1|AI (Squad): 2 → failed (5+)", "1|Squad fails morale — Shaken"]}},
		{"name": "banner_dropped_on_cause", "rules": ["Banner"], "cause": "Spell Drain", "quality": 4, "faces": [3],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|Banner: Squad gets no +1 against Spell Drain (only shooting or melee)", "1|AI (Squad): 3 → failed (4+)", "1|Squad fails morale — Shaken"]}},
		{"name": "bravery_aura_kept_on_cause", "rules": ["Bravery Aura"], "cause": "Spell Drain", "quality": 4, "faces": [3],
			"want": {"passed": true, "shaken": false, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|Bravery Aura: Squad gets +1 to morale test rolls (passes on 3+)", "1|AI (Squad): 3 → passed (3+)", "1|Squad passes morale"]}},
		{"name": "valiant_dropped_when_moved", "rules": ["Valiant"], "act_moved": true, "quality": 4, "faces": [3],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|Banner: Squad gets no +1 — it activated and moved this round (Valiant holds only while it has not)", "1|AI (Squad): 3 → failed (4+)", "1|Squad fails morale — Shaken"]}},
		{"name": "fearless_recovers", "rules": ["Fearless"], "quality": 5, "faces": [2, 5],
			"want": {"passed": true, "shaken": false, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|AI (Squad): 2 → failed (5+)", "1|AI (Squad): 5 → 1 hit (4+)", "1|Squad is Fearless — recovery die (4+) holds", "1|Squad passes morale"]}},
		{"name": "fearless_fails", "rules": ["Fearless"], "quality": 5, "faces": [2, 2],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|AI (Squad): 2 → failed (5+)", "1|AI (Squad): 2 → 0 hits (4+)", "1|Squad is Fearless — recovery die (4+) fails", "1|Squad fails morale — Shaken"]}},
		{"name": "no_retreat_self_wounds", "rules": ["No Retreat"], "models": 3, "quality": 5, "faces": [2, 1, 2, 5],
			"want": {"passed": true, "shaken": false, "hero_shaken": false, "alive": 1, "once_kept": false,
				"lines": ["1|AI (Squad): 2 → failed (5+)", "1|AI (Squad): 5 2 1 → 1 hit (4+)", "1|Squad has No Retreat — the test counts as passed; 2 self-wounds (1-3 on 3 dice, can't be ignored)", "1|Squad takes 2 wounds (1/3)", "1|Squad loses 2 models (1/3)", "1|Squad passes morale"]}},
		# The morale door lands No Retreat's self-wounds on the whole unit, the joined hero last (the table's lines, measured on the
		# table's own `_solo_apply_wounds` before the door landed them).
		{"name": "no_retreat_onto_the_joined_hero", "rules": ["No Retreat"], "models": 3, "quality": 5, "hero_quality": 5,
			"faces": [2, 1, 2, 3, 1],
			"want": {"passed": true, "shaken": false, "hero_shaken": false, "alive": 0, "hero_alive": 0, "once_kept": false,
				"lines": ["1|AI (Squad): 2 → failed (5+)", "1|AI (Squad): 3 2 1 1 → 0 hits (4+)", "1|Squad has No Retreat — the test counts as passed; 4 self-wounds (1-3 on 4 dice, can't be ignored)", "1|Squad takes 4 wounds (0/4)", "1|Squad destroyed", "1|Captain destroyed", "1|Squad passes morale"]}},
		{"name": "no_retreat_lone_hero", "rules": ["No Retreat"], "models": 1, "dead": 1, "quality": 5, "hero_quality": 5,
			"hero_rules": ["Hero", "No Retreat"], "faces": [2, 1],
			"want": {"passed": true, "shaken": false, "hero_shaken": false, "alive": 0, "hero_alive": 0, "once_kept": false,
				"lines": ["1|Hero Captain tests on behalf of Squad (Q5+)", "1|AI (Squad): 2 → failed (5+)", "1|AI (Squad): 1 → 0 hits (4+)", "1|Squad has No Retreat — the test counts as passed; 1 self-wound (1-3 on 1 dice, can't be ignored)", "1|Squad takes 1 wound (0/2)", "1|Captain destroyed", "1|Squad passes morale"]}},
		{"name": "hero_quality_used", "player": 1, "quality": 5, "hero_quality": 3, "use_hero": true, "faces": [3],
			"want": {"passed": true, "shaken": false, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|Hero Captain tests on behalf of Squad (Q3+)", "1|You: 3 → passed (3+)", "1|Squad passes morale"]}},
		{"name": "hero_quality_declined", "player": 1, "quality": 5, "hero_quality": 3, "use_hero": false, "faces": [3],
			"want": {"passed": false, "shaken": true, "hero_shaken": true, "alive": 4, "once_kept": false,
				"lines": ["1|You: 3 → failed (5+)", "1|Squad fails morale — Shaken"]}},
		{"name": "lone_hero_shaken_epoch_94", "models": 1, "dead": 1, "shaken": true, "hero_quality": 3,
			"hero_shaken": false, "epoch": AiActRecorder.EPOCH_94_PARITY_BATCH, "faces": [4],
			"want": {"passed": true, "shaken": true, "hero_shaken": false, "alive": 0, "once_kept": false,
				"lines": ["1|Hero Captain tests on behalf of Squad (Q3+)", "1|AI (Squad): 4 → passed (3+)", "1|Squad passes morale"]}},
		{"name": "lone_hero_shaken_pre_94", "models": 1, "dead": 1, "shaken": true, "hero_quality": 3,
			"hero_shaken": false, "epoch": AiActRecorder.EPOCH_94_PARITY_BATCH - 1, "faces": [4],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 0, "once_kept": false,
				"lines": ["1|Squad is already Shaken — automatically fails morale (GF 3.6)", "1|Squad fails morale — Shaken"]}},
		{"name": "own_charge_melee_keeps_banner", "melee": true, "rules": ["Banner"], "cause": "its own charge", "quality": 4, "faces": [3],
			"want": {"passed": true, "shaken": false, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|Banner: Squad gets +1 to morale test rolls (passes on 3+)", "1|AI (Squad): 3 → passed (3+)", "1|Squad passes morale"]}},
		{"name": "great_banner_dropped_on_cause", "once_mod": "Great Banner", "cause": "Spell Drain", "quality": 4, "faces": [3],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 4, "once_kept": true,
				"lines": ["1|Great Banner: Squad gets no +1 against Spell Drain (only shooting or melee)", "1|AI (Squad): 3 → failed (4+)", "1|Squad fails morale — Shaken"]}},
		{"name": "spell_morale_penalty_raises_target", "once_mod": "Dread", "mod_val": -1, "quality": 4, "faces": [4],
			"want": {"passed": false, "shaken": true, "hero_shaken": false, "alive": 4, "once_kept": false,
				"lines": ["1|Dread -1: -1 to morale test rolls — Squad passes on 5+", "1|AI (Squad): 4 → failed (5+)", "1|\"Dread\" on Squad is consumed (applies once)", "1|Squad fails morale — Shaken"]}},
	]
	for spec in cases:
		var core := await _run_rule_case(spec)
		var want: Dictionary = spec["want"]
		var label := str(spec["name"])
		assert_bool(bool(core["core_used"])).override_failure_message(
			"%s bypassed NmlCore" % label).is_true()
		assert_int(int(core["handles"])).override_failure_message(
			"%s leaked core handle(s)" % label).is_equal(0)
		for k in ["passed", "shaken", "hero_shaken", "alive", "once_kept", "lines"] + (["hero_alive"] if want.has("hero_alive") else []):
			assert_that(core[k]).override_failure_message("%s mismatch on %s:\n  core : %s\n  want : %s" % [
				label, k, core[k], want[k]]).is_equal(want[k])
	await E2EBoot.settle(get_tree())


## A human owner places No Retreat's self-wounds ("the defending player may remove models from the target in any order", p.8):
## the door asks `wound_alloc:morale`, and the click puts the one wound on the Tough model the automatic order keeps for last.
## RED with the door off (`land`/`human_owner` false, the table's own wound path): the core never asks `wound_alloc:morale`,
## so its allocation line is missing. The table's own pick would put the click on the same model, so the wounds alone
## cannot tell the two paths apart.
func test_a_human_owner_places_no_retreat_self_wounds(timeout := 120000) -> void:
	_clear_units()
	MoraleHarness.clear_controller(_main)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)
	var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Squad", "quality": 5, "models": 2,
		"rules": ["No Retreat"]}, true), {})
	(u.models[1] as ModelInstance).wounds_max = 2
	(u.models[1] as ModelInstance).wounds_current = 2
	_seed_faces([2, 1, 5, 5])   # the test fails on 2 (5+); No Retreat rolls 3 dice (1 + 2 wounds): one self-wound
	var rolls := [0]
	var on_roll := func(_t: int) -> void:
		rolls[0] += 1
		if rolls[0] == 2:
			SoloHarness.instant(_main, false)   # the owner's choice follows the No Retreat dice
	_main.dice_roller_control.roll_finnished.connect(on_roll)
	var timer := Timer.new()
	timer.wait_time = 0.04
	_main.add_child(timer)
	timer.timeout.connect(func() -> void:
		if SoloHarness.wound_pick(_main, u, 1):
			SoloHarness.instant(_main, true))
	timer.start()
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	await MoraleHarness.morale_test(_main, u, "You", false, "")
	_main.battle_log.entry_added.disconnect(tap)
	timer.queue_free()
	_main.dice_roller_control.roll_finnished.disconnect(on_roll)
	SoloHarness.instant(_main, true)
	var wounds: Array = u.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)
	assert_array(wounds).override_failure_message("the clicked Tough model takes the self-wound: %s" % [wounds]).is_equal([1, 1])
	assert_int(lines.filter(func(t: String) -> bool: return t.ends_with(": the owner allocates 1 wound")).size()) \
		.override_failure_message("the door asked wound_alloc:morale and placed the click (the core's allocation line):\n%s"
			% "\n".join(lines)).is_equal(1)
	await E2EBoot.settle(get_tree())
