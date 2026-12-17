extends RefCounted
## Test facade for human move-through Strafing tests so new suites never add private accesses on main.gd.


static func human_strafing(main: Node, moves: Array) -> void:
	await CoreActivation.human_strafing(main, moves)


static func apply_strafing(main: Node, unit: GameUnit, trails: Array) -> void:
	var moves: Array = []
	var models: Array = unit.get_alive_models()
	for i in trails.size():
		var path: Array = trails[i]
		var points := PackedVector2Array()
		var inches := 0.0
		var prev := Vector3.ZERO
		for j in path.size():
			var p := path[j] as Vector3
			points.append(Vector2(p.x, p.z))
			if j > 0:
				inches += prev.distance_to(p) / 0.0254
			prev = p
		var node: Node3D = (models[mini(i, models.size() - 1)] as ModelInstance).node if not models.is_empty() else null
		moves.append({"node": node, "inches": inches, "path": points})
	await CoreActivation.human_strafing(main, moves)


static func drop(main: Node, moves: Array) -> void:
	await main._on_units_dropped(moves)


static func human_attack(main: Node, att: GameUnit, foe: GameUnit, melee: bool = false) -> void:
	await main._run_human_attack(att, foe, melee)


static func pause_autosave(main: Node) -> void:
	main._autosave_controller.set_lesson_paused(true)
