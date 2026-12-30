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
	await main.begin_activation(unit)


## Test oracle, independent of the game: a base at `p` (radius `r`) stands on the table and FULLY within `margin_m`
## of some edge of `table` ("fully within X of edge E" = the point of the base farthest from E is still within X).
static func spot_in_edge_strip(p: Vector3, r: float, table: Rect2, margin_m: float) -> bool:
	if p.x - r < table.position.x or p.x + r > table.end.x:
		return false
	if p.z - r < table.position.y or p.z + r > table.end.y:
		return false
	return (p.x + r) - table.position.x <= margin_m \
		or table.end.x - (p.x - r) <= margin_m \
		or (p.z + r) - table.position.y <= margin_m \
		or table.end.y - (p.z - r) <= margin_m


## The AI Ambush / Infiltrate arrival line (main._solo_ambush_arrival_text): the ring and, where the book sets one, the
## edge band the rules core read for `unit`.
static func ambush_arrival_text(main: Node, unit: GameUnit) -> String:
	return main._solo_ambush_arrival_text(unit)


## The solo round start (Ambush arrivals, then the Reinforcement beat through the rules core).
static func round_start(main: Node, round_number: int) -> void:
	await main._solo_round_start(round_number)


## The Reinforcement beat of a round start (main._reinforcement_round_start: the rules core's arrivals, losses and the
## AI seats' withdrawals).
static func reinforcement_round_start(main: Node, round_number: int) -> void:
	await main._reinforcement_round_start(round_number)


## The computer's own Reinforcement withdrawal, which the round-start beat calls directly.
static func computer_withdrawal(main: Node, unit: GameUnit) -> void:
	await main._reinforcement_sacrifice(unit)


## The hot-seat / online "Next Round" (main._do_next_round): the round advance with its Reinforcement beat.
static func next_round(main: Node) -> void:
	await main._do_next_round()


## The automatic hot-seat / agreed-automatic online round start (main._hotseat_start_round), Reinforcement beat included.
static func hotseat_start_round(main: Node, next_turn: int) -> void:
	await main._hotseat_start_round(next_turn)


## The lost-return landing of the Reinforcement door (its battle-log line travels like every rule line).
static func reinforcement_lost(main: Node, unit: GameUnit, round_number: int) -> void:
	main._reinforcement_lost(unit, round_number)


## The human Ambush arrival warning (`main._solo_warn_ambush_proximity`) for a unit just placed from the tray.
static func warn_ambush_proximity(main: Node, gu: GameUnit) -> void:
	main._solo_warn_ambush_proximity(gu)


## Enter placement with an already chosen model, as for a pending Spawn.
static func place_spawn(main: Node, carrier: GameUnit, anchor: ModelInstance, rule: String) -> bool:
	return await main._solo_create_rule_unit(carrier, anchor, rule, 6.0, "spawn")


## Use the player's card and ghost even when the runner has no display.
static func ask_spawn(main: Node, cut: Callable) -> bool:
	if not await main._solo_confirm_rule_unit("Spawn", "Hatchlings", 3, cut):
		return false
	var shape := SoloController.reinforcement_shape([0.012, 0.012, 0.012], OPRArmyManager.BASE_EDGE_GAP_M)
	var zone := PlacementGhost.circle_zone(Vector3.ZERO, 0.16)
	var spots: Array = await main._solo_rule_unit_ghost(shape, zone, [], Rect2(-1, -1, 2, 2), cut)
	return not spots.is_empty()


## Rejected placements have no live unit to inspect.
static func creation(origin: String, alive: bool, size: int, accepted: bool, points: PackedVector3Array,
		round_number: int) -> Dictionary:
	var core := ClassDB.instantiate("NmlCore") as Object
	return core.call("rule_unit_creation", {"origin": origin, "anchor_alive": alive,
		"profile_size": size, "accepted": accepted}, points, round_number, AiActRecorder.rules_epoch)


static func created_unit(unit: GameUnit) -> Dictionary:
	var props := unit.unit_properties
	var points := PackedVector3Array()
	for model in unit.models:
		points.append(model.import_position)
	return {"positions": points, "origin": props.origin, "origin_round": props.origin_round,
		"activated": unit.is_activated, "arrived": props.get("ambush_arrived_round", -1)}


## Headless normally chooses the automatic spots. Exercise the player's ghost instead,
## then give its result to the same copy factory that consumes the round-start spots.
static func reinforcement_from_ghost(main: Node, unit: GameUnit) -> void:
	var radii := []
	for i in unit.models.size():
		radii.append(reinforcement_model_radius(main, unit, i))
	var margin_m := float(SoloController.reinforcement_zone_of(unit)["edge_m"])
	var chosen: Array = await main._reinforcement_human_ghost(unit, radii, table_rect(main), margin_m,
		reinforcement_blockers(main, unit), [])
	if not chosen.is_empty():
		var spots := chosen.map(func(p: Vector3) -> Vector2: return Vector2(p.x, p.z))
		await main._reinforcement_arrive_one(unit, SoloController.reinforcement_due_round(unit), spots)
