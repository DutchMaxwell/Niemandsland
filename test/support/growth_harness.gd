extends RefCounted
## Drive the live award and carrier transitions on a captured comparison board.


static func credit_kill(main: Node, attacker: GameUnit) -> void:
	main._solo_growth_on_kill(attacker)


static func sweep_round(main: Node) -> void:
	main._solo_growth_round_start()


static func apply_shaken(main: Node, carrier: GameUnit, already_shaken: bool) -> void:
	main._solo_apply_morale_outcome(carrier, "shaken", already_shaken)
