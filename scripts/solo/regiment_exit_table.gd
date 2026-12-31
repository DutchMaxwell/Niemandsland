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


## Does `unit` leave a transport as one ranked block?
static func is_block(army: OPRArmyManager, unit: GameUnit) -> bool:
	var block: Regiment = army.regiments.get(unit.unit_id)
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE and block != null and is_instance_valid(block.tray)


## Where the transport's base lies. A destroyed one is already parked beside the table and remembers its last place on it.
static func carrier_place(transport: GameUnit) -> Vector3:
	var model := _carrier(transport)
	return model.node.global_position if model.is_alive else (model.node.get_meta("revive_transform", model.node.global_transform) as Transform3D).origin


static func _carrier(transport: GameUnit) -> ModelInstance:
	var lying := transport.models.filter(func(m: ModelInstance) -> bool: return m.node != null and is_instance_valid(m.node))
	return (lying.filter(func(m: ModelInstance) -> bool: return m.is_alive) + lying + [null])[0]


## The way out by choice, a player's or the computer's: `stand`, and without room the reason in the battle log and on the toast.
static func leave(main, unit: GameUnit, transport: GameUnit, toward := Vector3.INF) -> Array:
	var spots := stand(main, unit, transport, toward)
	if spots.is_empty() and main != null:
		var why := "%s stays inside %s: there is no room for the whole block fully within 6\" of it (%s)." % [
			unit.get_name(), transport.get_name(), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))]
		main._log_rule_event(BattleLog.Category.MOVEMENT, why)
		main._show_toast(why)
	return spots


## Stands `unit`'s block beside `transport`: the tray moves there, and the spots of its models come back in the chain's order.
## The rules leave the front after an exit open: the computer looks `toward` its enemy first, then comes the front the tray
## has, then a quarter turn. [] = no room anywhere, nothing moves.
static func stand(main, unit: GameUnit, transport: GameUnit, toward := Vector3.INF) -> Array:
	if main == null or not is_block(main.opr_army_manager, unit) or _carrier(transport) == null:
		return []
	var tray := main.opr_army_manager.regiments[unit.unit_id].tray as RegimentTray
	var from := carrier_place(transport)
	var fronts := [tray.global_rotation.y, tray.global_rotation.y + PI / 2]
	if toward != Vector3.INF:
		fronts.push_front(atan2(toward.x - from.x, toward.z - from.z))
	for front: float in fronts:
		var reply := ask(main, unit, transport, front)
		if reply.get("fits", false):
			tray.global_rotation.y = front
			tray.global_position = Vector3(reply["at"].x, from.y, reply["at"].y)
			return (reply["slots"] as Array).map(func(s: Array) -> Vector3: return tray.to_global(Vector3(s[0], 0.0, s[1])))
	return []


static func query(main, unit: GameUnit, transport: GameUnit, yaw: float, at := Vector2.INF) -> Dictionary:
	var army: OPRArmyManager = main.opr_army_manager
	var block: Regiment = army.regiments.get(unit.unit_id)
	if block == null or not is_instance_valid(block.tray) or _carrier(transport) == null:
		return {}
	# The carrier's footprint as it lies: in a forced exit it stays in the way, also when the transport is destroyed.
	var carrier: Array = main._judged_base(_carrier(transport))
	var lies := carrier_place(transport)
	carrier[0] = lies.x
	carrier[1] = lies.z
	var shaped: bool = carrier[4] > 0.0   # an oval or a square base has its own half width and depth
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
	return {"from": [carrier[0], carrier[1], carrier[4] if shaped else carrier[2], carrier[5] if shaped else carrier[2], carrier[6]],
		"slots": slots.map(func(s: Vector2) -> Array: return [s.x, s.y]),
		"half": sizes.map(func(s: Vector2) -> Array: return [s.x * 0.5, s.y * 0.5]),
		"others": others, "table_ft": [feet.x, feet.y], "yaw": yaw, "at": null if at == Vector2.INF else [at.x, at.y]}
