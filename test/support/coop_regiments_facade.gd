extends RefCounted
## Test facade for the co-op Regiments sides proof (keeps main.gd private calls inside test/support/).


static func set_table_size(main: Node, size_feet: Vector2) -> void:
	main._set_table_size(size_feet)


static func set_game_finished(main: Node, finished: bool) -> void:
	main._solo_game_finished = finished


static func clear_pending_replies(main: Node) -> void:
	main._solo_pending_replies = 0


static func total_rounds(main: Node) -> int:
	return int(main._solo_total_rounds())


static func run_human_attack(main: Node, attacker: GameUnit, target: GameUnit, charge := false) -> void:
	await main._run_human_attack(attacker, target, charge, charge)


static func owner_choice(main: Node, unit: GameUnit, id: String, options: Array, purpose: String,
		wounds: int, ctx: Dictionary) -> String:
	return await main._owner_choice(unit, id, options, purpose, wounds, ctx)


static func core_round_end(main: Node) -> int:
	return int(main._solo_core_round_end())


static func show_game_summary(main: Node) -> void:
	main._solo_show_game_summary()


static func owner_answers(main: Node) -> int:
	return main._solo_owner_answers.size()
