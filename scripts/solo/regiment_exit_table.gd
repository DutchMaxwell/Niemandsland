class_name RegimentExitTable
extends RefCounted
## AoF: Regiments: where a ranked block may leave its transport. This packs the table's pieces (the transport's base,
## the block's seats, every other base, the board); the rules core judges them (`NmlCore.regiment_exit`).


## {"fits": false}, or {"fits": true, "at": Vector2} - the tray's centre in world x/z metres. `yaw` is the tray's yaw.
## With `at` that one spot is judged, without it the core looks for the first that fits. {} = `unit` is no block.
static func ask(main, unit: GameUnit, transport: GameUnit, yaw: float, at := Vector2.INF) -> Dictionary:
	var q := query(main, unit, transport, yaw, at)
	if q.is_empty():
		return {}
	var core: Object = CoreActivation.rules_core()
	var board: Variant = null
	if main.terrain_overlay != null:
		board = AiActRecorder.terrain_line_of(main.terrain_overlay)
	var res: Dictionary = core.call("regiment_exit", JSON.stringify(q, "", false, true), board)
	if not res.has("fits"):
		push_error("NmlCore.regiment_exit refused the query: %s" % str(core.call("last_error")))
		return {}
	res["slots"] = q["slots"]
	return res


## Stands `unit`'s block beside `transport` with the front its tray has: the tray moves there, and the spots of its models
## come back in the chain's order. [] = no block, or no spot: nothing moves then.
static func stand(main, unit: GameUnit, transport: GameUnit) -> Array:
	var block: Regiment = main.opr_army_manager.regiments.get(unit.unit_id)
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_AOFR_BLOCK_MOVE or block == null or not is_instance_valid(block.tray):
		return []
	var tray := block.tray as RegimentTray
	var reply := ask(main, unit, transport, tray.global_rotation.y)
	if not reply.get("fits", false):
		return []
	var at: Vector2 = reply["at"]
	tray.global_position = Vector3(at.x, tray.global_position.y, at.y)
	return (reply["slots"] as Array).map(func(s: Array) -> Vector3: return tray.to_global(Vector3(s[0], 0.0, s[1])))


static func query(main, unit: GameUnit, transport: GameUnit, yaw: float, at := Vector2.INF) -> Dictionary:
	var army: OPRArmyManager = main.opr_army_manager
	var block: Regiment = army.regiments.get(unit.unit_id)
	var carriers := transport.models.filter(func(m: ModelInstance) -> bool: return m.node != null and is_instance_valid(m.node))
	if block == null or not is_instance_valid(block.tray) or carriers.is_empty():
		return {}
	# The carrier's footprint as it lies: in a forced exit it stays in the way, also when the transport is destroyed.
	var carrier: Array = main._judged_base(carriers[0])
	var oval: bool = carrier[3]
	var tray := block.tray as RegimentTray
	var host := RegimentTray.collect_members(unit)
	var riders := PackedVector2Array()
	for hero: GameUnit in unit.get_attached_heroes():
		riders.append_array(PackedVector2Array(RegimentTray.collect_members(hero).footprints))
	var seats: Dictionary = CoreActivation.rules_core().call("regiment_block_seats", host.footprints[0], host.nodes.size(),
		tray.start_models, riders, tray.frontage, AiActRecorder.rules_epoch)
	var sizes: Array = host.footprints + Array(riders)
	var slots: Array = Array(seats.get("slots", PackedVector2Array()))
	if slots.size() != sizes.size():
		return {}
	var others: Array = [carrier]
	for other: GameUnit in army.get_all_game_units():
		if other == unit or other == transport or unit.get_attached_heroes().has(other):
			continue
		var alive := other.get_alive_models().filter(func(m: ModelInstance) -> bool: return m.node != null)
		if alive.any(DeployRest.over_table.bind(main)):
			others.append_array(alive.map(func(m: ModelInstance) -> Array: return main._judged_base(m)))
	var feet: Vector2 = main.table.table_size
	return {"from": [carrier[0], carrier[1], carrier[4] if oval else carrier[2], carrier[5] if oval else carrier[2], carrier[6]],
		"slots": slots.map(func(s: Vector2) -> Array: return [s.x, s.y]),
		"half": sizes.map(func(s: Vector2) -> Array: return [s.x * 0.5, s.y * 0.5]),
		"others": others, "table_ft": [feet.x, feet.y], "yaw": yaw, "at": null if at == Vector2.INF else [at.x, at.y]}
