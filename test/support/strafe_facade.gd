extends RefCounted
## Test facade for human move-through Strafing tests so new suites never add private accesses on main.gd.


static func human_strafing(main: Node, moves: Array) -> void:
	await main._solo_human_strafing(moves)


static func apply_strafing(main: Node, unit: GameUnit, trails: Array) -> void:
	await main._solo_apply_strafing(unit, trails)


static func drop(main: Node, moves: Array) -> void:
	await main._on_units_dropped(moves)


static func human_attack(main: Node, att: GameUnit, foe: GameUnit, melee: bool = false) -> void:
	await main._run_human_attack(att, foe, melee)


static func pause_autosave(main: Node) -> void:
	main._autosave_controller.set_lesson_paused(true)
