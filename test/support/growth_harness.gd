extends RefCounted
## Drive the live award and carrier transitions on a captured comparison board.


static func open_round_one(main: Node) -> void:
	main._solo_ensure_playing_phase()


static func sweep_round(main: Node) -> void:
	main._solo_growth_round_start()


static func apply_shaken(main: Node, carrier: GameUnit, already_shaken: bool) -> void:
	main._solo_apply_morale_outcome(carrier, "shaken", already_shaken)


static func sweep_opening(main: Node) -> void:
	main._solo_growth_round_one()
