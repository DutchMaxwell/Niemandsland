extends GdUnitTestSuite
## One-core Effects (Secret Trap hits) witness and door suite.
## Compares `CoreActivation.run_effect_hits` (`NmlCore.step_effect_hits`) against the frozen 7-case table
## golden recorded on origin/main (`test/fixtures/one_core/golden_effects_trap_table.json`) under D-PAR1,
## and pins interactive human wound allocation (`wound_alloc:effect:<unit>:0`) across solo, hotseat,
## AI-never-probed, online host-authority remote peer answer, and online peer-drop mid-prompt fallback.
##
## Record golden on unmodified origin/main: NML_RECORD_TRAP_GOLDEN=1.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const GOLDEN_PATH := "res://test/fixtures/one_core/golden_effects_trap_table.json"
const GUEST_PEER := 42
const BASE_SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2,
	"game_system": "gf", "faction_folder": "battle_brothers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}


class FakeTrapNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var wounds_sent: Array = []
	var my_slot := 1

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return my_slot

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func slot_has_human_peer(slot: int) -> bool:
		return peer_to_slot.values().has(slot)

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func broadcast_model_wounds(m: ModelInstance) -> void:
		wounds_sent.append({"index": m.model_index, "alive": m.is_alive, "wounds": m.wounds_current})


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Variant
var _saved_epoch: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_saved_epoch = AiActRecorder.rules_epoch
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	var asc: Variant = _main.get("_autosave_controller")
	if asc != null:
		asc.call("set_lesson_paused", true)
	CoreActivation._choice_on = {}


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch
	CoreActivation._choice_on = {}
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.solo_ai_slots = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _clear_board() -> void:
	for u in _main.opr_army_manager.game_units.values():
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()
	_main.opr_army_manager.game_units.clear()
	_main.battle_log.clear()
	CoreActivation.reset_all(_main)
	if _main.solo_controller != null:
		_main.solo_controller._core_header_done = false


func _seed_faces(want: Array) -> void:
	for cand in range(500000):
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


func _make_victim(spec: Dictionary) -> Dictionary:
	var count := int(spec.get("models", 5))
	var tough := int(spec.get("tough", 1))
	var side: Dictionary = BASE_SIDE.merged({
		"player": int(spec.get("player", 2)),
		"name": str(spec.get("unit_name", "Victim")),
		"models": count,
		"defense": int(spec.get("defense", 4)),
		"tough": tough,
		"x_in": float(spec.get("x_in", 0.0)),
		"faction_folder": str(spec.get("faction", "battle_brothers")),
		"rules": spec.get("rules", []),
	}, true)
	var u: GameUnit = ParityTable._make_unit(_main, side, RIFLE.merged({"count": count}, true))
	for i in range(count):
		var m := u.models[i] as ModelInstance
		m.model_index = i
		m.wounds_max = tough
		m.wounds_current = tough
		m.is_alive = true
	if bool(spec.get("regen_grant", false)):
		u.unit_properties["regen_grant_used"] = false
		_main.call("_solo_record_spell_mod", u, "Regen Blessing", {"grants_rule": "Regeneration", "duration": "once"})
	var hero: GameUnit = null
	if spec.has("hero_tough"):
		var ht := int(spec["hero_tough"])
		hero = ParityTable._make_unit(_main, side.merged({
			"name": "Hero", "models": 1, "tough": ht, "x_in": float(spec.get("x_in", 0.0)) - 1.5,
			"rules": ["Hero"],
		}, true), RIFLE.merged({"count": 1}, true))
		var hm := hero.models[0] as ModelInstance
		hm.model_index = 0
		hm.wounds_max = ht
		hm.wounds_current = ht
		hm.is_alive = true
		u.unit_properties["attached_heroes"] = [hero]
	return {"unit": u, "hero": hero}


func _golden_specs() -> Array[Dictionary]:
	return [
		# Pre-155 frozen table golden (D6+1): D6=3 -> 4 hits, 4+ saves [6, 5, 2, 1] -> 2 wounds -> 3/5 alive
		{"name": "plain_ai_victim", "epoch": 154, "models": 5, "defense": 4, "faces": [3, 6, 5, 2, 1]},
		# Shielded (+1 def -> 2+): D6=4 -> 5 hits, saves [6, 5, 2, 1, 1] -> only 1s fail -> 2 wounds -> 3/5 alive
		{"name": "high_defense_shielded", "epoch": 154, "models": 5, "defense": 3, "rules": ["Shielded"], "faces": [4, 6, 5, 2, 1, 1]},
		# Regeneration (5+) at EPOCH_73+: D6=2 -> 3 hits, 5+ saves [1, 1, 6] -> 2 unsaved, regen [6, 2] -> 1 wound -> 4/5 alive
		{"name": "regen_epoch73", "epoch": AiActRecorder.EPOCH_73_V36, "models": 5, "defense": 5,
			"rules": ["Regeneration"], "faces": [2, 1, 1, 6, 6, 2]},
		# Regeneration (5+) pre-73: D6=2 -> 3 hits, 5+ saves [1, 1, 6] -> 2 unsaved, regen [6, 2] -> 1 wound -> 4/5 alive
		{"name": "regen_pre73", "epoch": 70, "models": 5, "defense": 5,
			"rules": ["Regeneration"], "faces": [2, 1, 1, 6, 6, 2]},
		# Tough(3) partial: D6=2 -> 3 hits, 4+ saves [1, 2, 6] -> 2 wounds -> [1, 3, 3]
		{"name": "tough3_partial", "epoch": 154, "models": 3, "tough": 3, "defense": 4, "faces": [2, 1, 2, 6]},
		# Lethal wipe + hero spill at EPOCH_73+: 2x 1W host + Tough(3) hero; D6=4 -> 5 hits, 5+ saves [1, 1, 1, 1, 6] -> 4 wounds -> host 0, hero 1/3
		{"name": "lethal_wipe_hero_spill_e73", "epoch": AiActRecorder.EPOCH_73_V36, "models": 2, "defense": 5,
			"hero_tough": 3, "faces": [4, 1, 1, 1, 1, 6]},
		# Zero wounds: D6=1 -> 2 hits, 2+ saves [6, 5] -> 0 wounds -> 5/5 alive
		{"name": "zero_wounds_all_saved", "epoch": 154, "models": 5, "defense": 2, "faces": [1, 6, 5]},
	]


func _wounds_of(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		var mi := m as ModelInstance
		out.append(mi.wounds_current if mi.is_alive else 0)
	return out


func _run_golden_case(spec: Dictionary) -> Dictionary:
	_clear_board()
	AiActRecorder.rules_epoch = int(spec.get("epoch", _saved_epoch))
	var built := _make_victim(spec)
	var u: GameUnit = built["unit"]
	var hero: GameUnit = built["hero"]
	_seed_faces(spec["faces"])
	await _main.call("_solo_secret_trap_hits", u)
	var lines: Array = []
	for e in _main.battle_log.entries():
		lines.append(str((e as Dictionary)["text"]))
	var ws := _wounds_of(u)
	ws.sort()
	return {
		"alive": u.get_alive_count(),
		"wounds_sum": ws.reduce(func(a: int, b: int) -> int: return a + b, 0),
		"wounds_sorted": ws,
		"hero_alive": hero.get_alive_count() if hero != null else -1,
		"hero_wounds": (hero.models[0] as ModelInstance).wounds_current if (hero != null and hero.get_alive_count() > 0) else 0,
		"lines": lines,
	}


func test_frozen_table_golden_matches_core_trap_door(timeout := 180000) -> void:
	if OS.get_environment("NML_RECORD_TRAP_GOLDEN") == "1":
		var out := {}
		for spec in _golden_specs():
			out[str(spec["name"])] = await _run_golden_case(spec)
		var f := FileAccess.open(GOLDEN_PATH, FileAccess.WRITE)
		assert_bool(f != null).is_true()
		f.store_string(JSON.stringify(out, "  ", true) + "\n")
		f.close()
		await E2EBoot.settle(get_tree())
		return
	assert_bool(FileAccess.file_exists(GOLDEN_PATH)).override_failure_message("missing frozen golden %s" % GOLDEN_PATH).is_true()
	var core: Object = _main.solo_controller._core_node_ready()
	assert_bool(core.has_method("step_effect_hits")).override_failure_message("NmlCore.step_effect_hits missing").is_true()
	var golden: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GOLDEN_PATH))
	for spec in _golden_specs():
		var cname := str(spec["name"])
		var want: Dictionary = golden[cname]
		var got := await _run_golden_case(spec)
		var want_ws: Array = (want["wounds_sorted"] as Array).map(func(v: Variant) -> int: return int(v))
		assert_int(int(got["alive"])).override_failure_message("%s alive: got %s want %s\nlines=%s" % [cname, got["alive"], want["alive"], got["lines"]]).is_equal(int(want["alive"]))
		assert_int(int(got["wounds_sum"])).override_failure_message("%s wounds_sum: got %s want %s\nlines=%s" % [cname, got["wounds_sum"], want["wounds_sum"], got["lines"]]).is_equal(int(want["wounds_sum"]))
		assert_array(got["wounds_sorted"]).override_failure_message("%s wounds_sorted: got %s want %s" % [cname, got["wounds_sorted"], want_ws]).is_equal(want_ws)
		assert_int(int(got["hero_alive"])).override_failure_message("%s hero_alive: got %s want %s" % [cname, got["hero_alive"], want["hero_alive"]]).is_equal(int(want["hero_alive"]))
		assert_int(int(got["hero_wounds"])).override_failure_message("%s hero_wounds: got %s want %s" % [cname, got["hero_wounds"], want["hero_wounds"]]).is_equal(int(want["hero_wounds"]))
		assert_bool((got["lines"] as Array).any(func(s: String) -> bool: return s.contains("Trap: Victim takes"))).override_failure_message("%s missing Trap hits line: %s" % [cname, got["lines"]]).is_true()
		assert_int(int(core.live_handles())).override_failure_message("%s leaked core handle" % cname).is_equal(0)
	await E2EBoot.settle(get_tree())


func _run_seeded_local_trap_prompt(u: GameUnit, faces: Array, clicks: Array, seen: Array) -> void:
	SoloHarness.instant(_main, true)
	_seed_faces(faces)
	var rolls := [0]
	var on_roll := func(_total: int) -> void:
		rolls[0] += 1
		if rolls[0] == 2:
			SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_roll)
	var pending := clicks.duplicate()
	var feed := func() -> void:
		while not pending.is_empty():
			if _main == null or not is_instance_valid(_main):
				return
			var pick: Variant = _main.get("_solo_model_pick")
			if pick is Dictionary and not (pick as Dictionary).is_empty():
				seen.append(true)
				((pick as Dictionary)["outcome"] as Array).append(pending.pop_front())
			await get_tree().process_frame
	feed.call()
	await _main.call("_solo_secret_trap_hits", u)
	if _main.dice_roller_control.roll_finnished.is_connected(on_roll):
		_main.dice_roller_control.roll_finnished.disconnect(on_roll)
	SoloHarness.instant(_main, true)


func test_human_wound_alloc_solo_hotseat_and_ai_gate(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_TRAP_GOLDEN") == "1":
		return
	var core: Object = _main.solo_controller._core_node_ready()
	assert_bool(core.has_method("step_effect_hits")).override_failure_message("NmlCore.step_effect_hits missing").is_true()
	# 1. Solo P1 human Tough(3) victim: 2D3=[1, 3] -> 3 hits, 4+ saves [1, 2, 6] -> 2 wounds.
	# Auto puts both wounds on slot 0 ([1, 3, 3]); owner clicks model 1 twice (p.15 Tough: one model at a time) -> [3, 1, 3].
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var u1: GameUnit = _make_victim({"player": 1, "unit_name": "P1Tough", "models": 3, "tough": 3, "defense": 4})["unit"]
	assert_array(CoreActivation.pending_choices(_main, u1, [{"t": "begin"}, {"t": "effect"}])) \
		.override_failure_message("solo human effect must probe wound_alloc:effect:<unit>:0") \
		.contains(["wound_alloc:effect:%s:0" % u1.unit_id])
	var seen1 := []
	await _run_seeded_local_trap_prompt(u1, [1, 3, 1, 2, 6], [{"unit": u1, "index": 1}, {"unit": u1, "index": 1}], seen1)
	assert_bool(not seen1.is_empty()).override_failure_message("solo P1 trap prompt never opened").is_true()
	assert_array(_wounds_of(u1)).override_failure_message("solo P1 picks must land both wounds on slot 1").is_equal([3, 1, 3])
	# 2. Hotseat P2 human victim: seat 2 is human, must also open the prompt.
	_clear_board()
	_main.solo_ai_slots = {}
	var u2: GameUnit = _make_victim({"player": 2, "unit_name": "P2Tough", "models": 3, "tough": 3, "defense": 4})["unit"]
	assert_array(CoreActivation.pending_choices(_main, u2, [{"t": "begin"}, {"t": "effect"}])) \
		.contains(["wound_alloc:effect:%s:0" % u2.unit_id])
	var seen2 := []
	await _run_seeded_local_trap_prompt(u2, [1, 3, 1, 2, 6], [{"unit": u2, "index": 2}, {"unit": u2, "index": 2}], seen2)
	assert_bool(not seen2.is_empty()).override_failure_message("hotseat P2 trap prompt never opened").is_true()
	assert_array(_wounds_of(u2)).override_failure_message("hotseat P2 picks must land both wounds on slot 2").is_equal([3, 3, 1])
	# 3. AI victim: never probed.
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var u_ai: GameUnit = _make_victim({"player": 2, "unit_name": "AiTough", "models": 3, "tough": 3, "defense": 4})["unit"]
	assert_array(CoreActivation.pending_choices(_main, u_ai, [{"t": "begin"}, {"t": "effect"}])).is_empty()
	# 4. EPOCH_73_V36 once-per-game Regeneration grant is spent when Trap wounds come in (even if regen ignores them all).
	_clear_board()
	_main.solo_ai_slots = {2: true}
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var u_rg: GameUnit = _make_victim({"player": 2, "unit_name": "RegenGrant", "models": 5, "defense": 5, "regen_grant": true})["unit"]
	_seed_faces([2, 1, 6, 6, 6])
	await _main.call("_solo_secret_trap_hits", u_rg)
	assert_int(u_rg.get_alive_count()).override_failure_message("all-ignored regen grant must keep 5/5 alive").is_equal(5)
	var recs: Array = u_rg.unit_properties.get("spell_records", [])
	assert_bool(not recs.is_empty() and bool((recs[0] as Dictionary).get("used", false))) \
		.override_failure_message("EPOCH_73_V36 once-Regeneration grant must be marked used on incoming Trap wound: %s" % [recs]).is_true()
	assert_int(int(core.live_handles())).is_equal(0)
	await E2EBoot.settle(get_tree())


func _until(cond: Callable, seconds := 10.0) -> void:
	var waited := 0.0
	while not cond.call() and waited < seconds:
		await get_tree().create_timer(0.05).timeout
		waited += 0.05


func test_online_host_authority_remote_wound_alloc_and_peer_drop(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_TRAP_GOLDEN") == "1":
		return
	var core: Object = _main.solo_controller._core_node_ready()
	assert_bool(core.has_method("step_effect_hits")).override_failure_message("NmlCore.step_effect_hits missing").is_true()
	# Case A: remote guest peer owns seat 2, host resolves Trap via core, sends wound_alloc choice request to GUEST_PEER,
	# guest replies "slot:1,slot:1" (p.15 Tough: one model at a time) -> host lands [3, 1, 3] and broadcasts model wounds.
	_clear_board()
	var net: FakeTrapNet = auto_free(FakeTrapNet.new())
	net.army_manager = _main.opr_army_manager
	net.peer_to_slot = {GUEST_PEER: 2}
	_main.network_manager = net
	_main.solo_ai_slots = {}
	var u: GameUnit = _make_victim({"player": 2, "unit_name": "RemoteTough", "models": 3, "tough": 3, "defense": 4})["unit"]
	_seed_faces([1, 3, 1, 2, 6])
	var done_a := []
	var run_a := func() -> void:
		await _main.call("_solo_secret_trap_hits", u)
		done_a.append(true)
	run_a.call()
	# Wait for save roll request (remote peer rolls defense for seat 2) AND choice request.
	await _until(func() -> bool:
		for f in net.sent:
			var p: Dictionary = f["p"]
			var req := int(p.get("req", 0))
			if req > 0 and not bool(f.get("_answered", false)):
				f["_answered"] = true
				var ask: Dictionary = p.get("ask", {})
				if ask.has("choice"):
					_main.call("_rpc_roll_result", req, ["slot:1,slot:1"])
				else:
					_main.call("_rpc_roll_result", req, [1, 2, 6])
		return not done_a.is_empty())
	assert_bool(not done_a.is_empty()).override_failure_message("online Trap never completed").is_true()
	var choice_reqs := net.sent.filter(func(f: Dictionary) -> bool:
		var ask: Dictionary = (f["p"] as Dictionary).get("ask", {})
		return ask.has("choice") and str((ask["choice"] as Dictionary).get("id", "")) == "wound_alloc:effect:%s:0" % u.unit_id)
	assert_int(choice_reqs.size()).override_failure_message("remote peer was not asked wound_alloc:effect once: %s" % [net.sent]).is_equal(1)
	assert_array(_wounds_of(u)).override_failure_message("remote peer picks must land on slot 1").is_equal([3, 1, 3])
	assert_bool(not net.wounds_sent.is_empty()).override_failure_message("host must broadcast landed wounds to peer").is_true()
	assert_int(int(core.live_handles())).is_equal(0)
	# Case B: remote peer drops mid-prompt (no answer -> timeout fallback) -> host lands automatic order [1, 3, 3] cleanly.
	_clear_board()
	net.sent.clear()
	net.wounds_sent.clear()
	var old_timeout: Variant = _main.get("_owner_roll_timeout_s")
	_main.set("_owner_roll_timeout_s", 0.2)
	var u_drop: GameUnit = _make_victim({"player": 2, "unit_name": "DropTough", "models": 3, "tough": 3, "defense": 4})["unit"]
	_seed_faces([1, 3, 1, 2, 6])
	var done_b := []
	var run_b := func() -> void:
		await _main.call("_solo_secret_trap_hits", u_drop)
		done_b.append(true)
	run_b.call()
	await _until(func() -> bool:
		for f in net.sent:
			var p: Dictionary = f["p"]
			var req := int(p.get("req", 0))
			if req > 0 and not bool(f.get("_answered", false)):
				var ask: Dictionary = p.get("ask", {})
				if not ask.has("choice"):
					f["_answered"] = true
					_main.call("_rpc_roll_result", req, [1, 2, 6])
				# Deliberately do NOT answer choice request (peer dropped mid-prompt!).
		return not done_b.is_empty())
	_main.set("_owner_roll_timeout_s", old_timeout)
	assert_bool(not done_b.is_empty()).override_failure_message("peer-drop Trap hung instead of falling back").is_true()
	assert_array(_wounds_of(u_drop)).override_failure_message("peer-drop fallback must land core automatic order [1, 3, 3]").is_equal([1, 3, 3])
	assert_int(int(core.live_handles())).is_equal(0)
	await E2EBoot.settle(get_tree())


func test_trap_source_owns_hits_and_ap_even_with_stale_options() -> void:
	var victim: GameUnit = _make_victim({"models": 8, "defense": 4})["unit"]
	var core: Object = _main.solo_controller._core_node_ready()
	var h := CoreActivation.capture(_main)
	# The generic effect still honours AP. The mission supplies its own profile.
	var opts := {"ap": 1, "name": "Other", "rules_epoch": AiActRecorder.rules_epoch}
	var generic: Dictionary = core.step_effect_hits(h, victim.unit_id, opts, [[1]], "")
	assert_int(generic["target"]).is_equal(5)
	var trap := opts.merged({"source": "trap"})
	var stale := trap.merged({"hits_dice": "", "hits": 9})
	var start: Dictionary = core.step_effect_hits(h, victim.unit_id, stale, [], "")
	assert_str(start["kind"]).is_equal("effect_hits")
	assert_int(start.get("faces", 0)).is_equal(2)
	for row in [[[1, 1], 2], [[6, 6], 6]]:
		var r: Dictionary = core.step_effect_hits(h, victim.unit_id, trap, [row[0]], "")
		assert_str(r["step"]).is_equal("need_roll")
		assert_int(r.get("faces", 0)).is_equal(row[1])
		assert_int(r.get("target", 0)).is_equal(4)
	core.release(h)


func test_table_trap_uses_the_minimum_and_maximum_hit_die() -> void:
	# 2D3 at the live epoch: [1, 1] -> 2 hits or [6, 6] -> 6 hits, followed by saves. A 4 saves at AP 0.
	for row in [[[1, 1, 1, 4], 7], [[6, 6, 4, 3, 1, 4, 1, 6], 5]]:
		var faces: Array = row[0]
		var got := await _run_golden_case({"models": 8, "defense": 4, "faces": faces})
		assert_int(got["alive"]).is_equal(row[1])


func test_trap_hits_are_2d3_at_the_live_epoch_and_d6_plus_1_at_154() -> void:
	var live := await _run_golden_case({"models": 8, "defense": 4, "faces": [1, 3, 1, 4, 6]})
	assert_int(live.alive).override_failure_message("live epoch (%d) must roll 2D3: %s" % [_saved_epoch, live.lines]).is_equal(7)
	assert_int(live.lines.count("Trap: Victim takes 3 hits (2D3)")).override_failure_message("live epoch (%d) log: %s" % [_saved_epoch, live.lines]).is_equal(1)
	var old := await _run_golden_case({"epoch": 154, "models": 8, "defense": 4, "faces": [6, 4, 3, 1, 4, 1, 6, 6]})
	assert_int(old.alive).is_equal(5)
	assert_int(old.lines.count("Trap: Victim takes 7 hits")).is_equal(1)


func test_trap_155_halves_each_die_and_logs_the_total_once() -> void:
	var got := await _run_golden_case({"epoch": 155, "models": 8, "defense": 4, "faces": [1, 3, 1, 4, 6]})
	assert_int(got.alive).is_equal(7)
	assert_int(got.lines.count("Trap: Victim takes 3 hits (2D3)")).is_equal(1)
	var old := await _run_golden_case({"epoch": 154, "models": 8, "defense": 4, "faces": [6, 4, 3, 1, 4, 1, 6, 6]})
	assert_int(old.alive).is_equal(5)
	assert_int(old.lines.count("Trap: Victim takes 7 hits")).is_equal(1)


func test_trap_155_requests_two_faces_even_when_the_generic_effect_uses_one() -> void:
	var victim: GameUnit = _make_victim({"models": 8, "defense": 4})["unit"]
	var core: Object = _main.solo_controller._core_node_ready()
	var h := CoreActivation.capture(_main)
	var opts := {"ap": 1, "rules_epoch": 155}
	var trap := opts.merged({"source": "trap"})
	assert_int(core.step_effect_hits(h, victim.unit_id, opts, [], "").faces).is_equal(1)
	assert_int(core.step_effect_hits(h, victim.unit_id, trap, [], "").faces).is_equal(2)
	for row in [[[1, 1], 2], [[1, 3], 3], [[6, 6], 6]]:
		var save: Dictionary = core.step_effect_hits(h, victim.unit_id, trap, [row[0]], "")
		assert_str(save.get("kind", "")).is_equal("defense")
		assert_int(save.get("faces", 0)).is_equal(row[1])
		assert_int(save.get("target", 0)).is_equal(4)
	core.release(h)


func test_only_the_trap_names_hits_without_a_victim_roll() -> void:
	for row in [[143, [2, 1, 4, 6], ""], [155, [1, 3, 1, 4, 6], " (2D3)"]]:
		var got := await _run_golden_case({"epoch": row[0], "faces": row[1]})
		var lines: Array = got.lines
		assert_int(got.alive).is_equal(4)
		assert_str(lines[0]).is_equal("Trap: Victim takes 3 hits" + str(row[2]))
		assert_int(lines.count(lines[0])).is_equal(1)
		assert_bool(lines.any(func(s: String) -> bool: return s.begins_with("AI (Victim):"))).is_false()
		assert_bool(lines.any(func(s: String) -> bool: return s.contains("2 blocks (4+)"))).is_true()


func test_peer_mirrors_trap_faces_without_a_second_battle_line() -> void:
	var net: FakeTrapNet = auto_free(FakeTrapNet.new())
	net.army_manager = _main.opr_army_manager
	_main.network_manager = net
	await _run_golden_case({"epoch": 155, "faces": [1, 3, 1, 4, 6]})
	_main.network_manager = _real_net
	_main.battle_log.clear()
	var rolls := 0
	for frame in net.sent:
		if frame.t != "rpc":
			continue
		var args: Array = frame.p.a
		if frame.p.m == "sync_dice_roll":
			_real_net.remote_dice_rolled.emit(GUEST_PEER, args[0], args[1], args[2])
			rolls += 1
			if rolls == 1:
				assert_int(_main.battle_log.entries().size()).is_equal(0)
		elif frame.p.m == "sync_log_event":
			_real_net.sync_log_event.callv(args)
	assert_int(rolls).is_equal(2)
	var lines: Array = _main.battle_log.entries()
	assert_str(lines[0].text).is_equal("Trap: Victim takes 3 hits (2D3)")
	assert_int(lines.filter(func(e): return e.text.begins_with("Trap: Victim takes")).size()).is_equal(1)
