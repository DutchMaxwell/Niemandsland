class_name RoundHarness
## Test facade for round-end e2e suites across all seat types (solo, both-AI, hotseat Automatic,
## online Automatic), keeping direct accesses to main.gd privates inside test/support/.


## Remove any existing SoloController on `main` so a test starts with either a null controller or a
## fresh core instance whose `_core_header_done` is false.
static func clear_controller(main: Node) -> void:
	if main.solo_controller != null:
		main.remove_child(main.solo_controller)
		main.solo_controller.free()
		main.solo_controller = null


static func reset_round_state(main: Node) -> void:
	main._hotseat_turn = null
	main._solo_both_ai = false
	main._solo_game_finished = false
	main._solo_ai_took_last_activation = false
	main._solo_pending_replies = 0
	main.solo_round_done = Callable()


static func set_ai_took_last(main: Node, took_last: bool) -> void:
	main._solo_ai_took_last_activation = took_last


static func set_game_finished(main: Node, finished: bool) -> void:
	main._solo_game_finished = finished


static func is_game_finished(main: Node) -> bool:
	return bool(main._solo_game_finished)


static func is_alternation_active(main: Node) -> bool:
	return bool(main._solo_alternation_active())


static func hotseat_side_on_turn(main: Node) -> int:
	return int(main._hotseat_side_on_turn())


static func end_solo_round(main: Node) -> void:
	await main._solo_end_round()


static func run_both_ai(main: Node, first_opener := 1) -> void:
	await main._solo_run_both_ai_game(first_opener)


static func core_header_done(main: Node) -> bool:
	return main.solo_controller != null and bool(main.solo_controller._core_header_done)


static func core_live_handles(main: Node) -> int:
	if main.solo_controller == null:
		return -1
	var core: Object = main.solo_controller._core_node_ready()
	return int(core.live_handles()) if core != null else -1
