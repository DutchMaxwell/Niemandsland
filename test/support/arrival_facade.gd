extends RefCounted
## Test facade for the created-unit landing spots (Reinforcement, Spawn, Split): the private-access gate counts
## `_main._...` outside test/support/ only, so tests ask here instead of calling main.gd's privates.


static func table_rect(main: Node) -> Rect2:
	return main._table_rect()


static func core_arrival_spots(main: Node, query: Dictionary, count: int, base_r: float, blockers: Array) -> Array:
	return main._core_arrival_spots(query, count, base_r, blockers)


static func reinforcement_blockers(main: Node, original: GameUnit) -> Array:
	return main._reinforcement_blockers(original)


static func reinforcement_prefer_point(main: Node, original: GameUnit, trect: Rect2) -> Vector3:
	return main._reinforcement_prefer_point(original, trect)


static func reinforcement_model_radius(main: Node, original: GameUnit, index: int) -> float:
	return main._reinforcement_model_radius(original, index)


static func reinforcement_pick_spots(main: Node, original: GameUnit, radii: Array, ai: bool) -> Array:
	return await main._reinforcement_pick_spots(original, radii, ai)


static func try_reanimation(main: Node, unit: GameUnit) -> void:
	await main._solo_try_reanimation(unit)
