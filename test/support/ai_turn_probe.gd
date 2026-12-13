extends SceneTree
## Fixed two-activation replay for tools/ai_turn_replay_test.py. The main scene's
## ACT_WALL clock starts after the cached pick, so measure outside the driver too.
const Boot := preload("res://test/e2e/e2e_boot.gd")
const SEED := 7


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	Boot.arm_harness_mode()
	var main: Node = load(Boot.MAIN_SCENE).instantiate()
	root.add_child(main)
	for frame in 4:
		await process_frame
	var sc := SoloHarness.start(main, [2], 1)
	SoloHarness.instant(main)
	sc.army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	sc.army_manager.current_round = 1
	for i in 3:
		var u := Boot.make_unit(main, 1 if i == 0 else 2, "Unit%d" % i, [Vector3((i - 1) * 0.4, 0, 0)])
		u.unit_properties.merge({"game_system": "aof", "faction_folder": "dark_elves", "special_rules": []})
		sc.army_manager.game_units[u.unit_id] = u
	seed(SEED)
	sc._rng.seed = SEED
	main.seed_tray_rng(SEED)
	sc.objectives_provider = func() -> Array: return [Vector3(0, 0, 0.25)]
	sc.objective_owner_of = func(_i: int) -> int: return 0
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0", SEED))
	AiPlanner.trace_enabled = true
	var events: Array = []
	sc.decision_sink = func(event: Dictionary) -> void: events.append(event.duplicate(true))
	for index in 2:
		events.clear()
		AiPlanner.trace = {}
		var stamp := [0]
		sc.ai_unit_activated.connect(func(_u): stamp[0] = Time.get_ticks_usec(), CONNECT_ONE_SHOT)
		var start := Time.get_ticks_usec()
		var peek := sc.peek_next_ai_unit()
		var selected := Time.get_ticks_usec()
		var acted := await SoloHarness.activate_one_ai(main)
		var end := Time.get_ticks_usec()
		if acted == null or acted != peek or stamp[0] < selected:
			quit(2)
			return
		var trace := AiPlanner.trace
		var timing: Dictionary = trace.get("deadline", trace.get("tree", {}))
		var row := {"index": index, "unit": acted.unit_id, "action": sc.last_report.action,
			"seed": SEED, "epoch": AiActRecorder.rules_epoch, "events": events, "digest": sc.state_digest(),
			"choice": trace.get("best_idx"), "selection_us": selected - start,
			"preselect_us": timing.get("preselect_us"), "decision_us": stamp[0] - start, "turn_us": end - start}
		print("[TURN_REPLAY] ", JSON.stringify(row, "", true, true))
	main.queue_free()
	await process_frame
	quit()
