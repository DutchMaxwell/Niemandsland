class_name RegimentExitTable
extends RefCounted
## AoF: Regiments: where a ranked block may leave its transport. This packs the table's pieces (the transport's base,
## the block's seats, every other base, the board); the rules core judges them (`NmlCore.regiment_exit`).


## {"fits": false}, or {"fits": true, "at": Vector2} - the tray's centre in world x/z metres. `yaw` is the tray's yaw.
## With `at` that one spot is judged, without it the core looks for the first that fits. {} = `unit` is no block.
static func ask(main, unit: GameUnit, transport: GameUnit, yaw: float, at := Vector2.INF) -> Dictionary:
	var q: Dictionary = main.object_manager.read_at_rest(query.bind(main, unit, transport, yaw, at), true) if main != null and main.object_manager != null else query(main, unit, transport, yaw, at)
	return {} if q.is_empty() else judge(q, board_of(main))


static func board_of(main) -> Variant:
	return AiActRecorder.terrain_line_of(main.terrain_overlay) if main.terrain_overlay != null else null


## The core's answer to `query`, which it carries: the seats and the front belong to the spot.
static func judge(q: Dictionary, board: Variant) -> Dictionary:
	var core: Object = CoreActivation.rules_core()
	var res: Dictionary = core.call("regiment_exit", JSON.stringify(q, "", false, true), board)
	if not res.has("fits"):
		push_error("NmlCore.regiment_exit refused the query: %s" % str(core.call("last_error")))
		return {}
	return res.merged({"query": q})


## Does `unit` leave a transport as one ranked block? The Hero of a fallen block has no ranks left and gets out as a loose model.
static func is_block(army: OPRArmyManager, unit: GameUnit) -> bool:
	var block: Regiment = army.regiments.get(unit.unit_id)
	var ranked := block != null and is_instance_valid(block.tray) and unit.get_alive_count() > 0
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE and ranked


## Where the transport's base rests. A living one reads through `main.object_manager` with local drags at rest;
## a destroyed one is already parked beside the table and remembers its last place on it.
static func carrier_place(transport: GameUnit, main = null) -> Vector3:
	var model := _carrier(transport)
	if model == null:
		return Vector3.ZERO
	if not model.is_alive:
		return (model.node.get_meta("revive_transform", model.node.global_transform) as Transform3D).origin
	return main.object_manager.rest_of(model.node, true) if main != null and main.object_manager != null else model.node.global_position


static func _carrier(transport: GameUnit) -> ModelInstance:
	var lying := transport.models.filter(func(m: ModelInstance) -> bool: return m.node != null and is_instance_valid(m.node))
	return (lying.filter(func(m: ModelInstance) -> bool: return m.is_alive) + lying + [null])[0]


## The way out by choice, a player's or the computer's: `stand`, and without room the reason in the battle log and on the toast.
static func leave(main, unit: GameUnit, transport: GameUnit, toward := Vector3.INF) -> Array:
	return [] if no_room(main, unit, transport, toward) else stand(main, unit, transport, toward)


## Does `unit`'s block have to stay inside `transport`? Then the log and the toast say why. Nothing moves.
static func no_room(main, unit: GameUnit, transport: GameUnit, toward := Vector3.INF) -> bool:
	if main == null or transport == null or not is_block(main.opr_army_manager, unit) or not first_spot(main, unit, transport, toward).is_empty():
		return false
	var why := "%s stays inside %s: there is no room for the whole block fully within 6\" of it (%s)." % [
		unit.get_name(), transport.get_name(), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))]
	main._log_rule_event(BattleLog.Category.MOVEMENT, why)
	main._show_toast(why)
	return true


## Where `unit`'s block could stand beside `transport`: the core's answer (`judge`), {} without room. The rules
## leave the front after an exit open: the computer looks `toward` its enemy first, then comes the front the tray has, then a
## quarter turn.
static func first_spot(main, unit: GameUnit, transport: GameUnit, toward := Vector3.INF) -> Dictionary:
	if main == null or not is_block(main.opr_army_manager, unit) or _carrier(transport) == null:
		return {}
	var from := carrier_place(transport, main)
	var yaw: float = main.opr_army_manager.regiments[unit.unit_id].tray.global_rotation.y
	var fronts := [yaw, yaw + PI / 2]
	if toward != Vector3.INF:
		fronts.push_front(atan2(toward.x - from.x, toward.z - from.z))
	for front: float in fronts:
		var reply := ask(main, unit, transport, front)
		if reply.get("fits", false):
			return reply
	return {}


## Stands `unit`'s block at that spot: the tray moves there, and the places of its models come back in the chain's order. [] = no
## room anywhere, nothing moves.
static func stand(main, unit: GameUnit, transport: GameUnit, toward := Vector3.INF) -> Array:
	var spot := first_spot(main, unit, transport, toward)
	return [] if spot.is_empty() else put(main, unit, transport, spot)


## Stands `unit`'s block at the `spot` the core has judged, and gives the places of its models back.
static func put(main, unit: GameUnit, transport: GameUnit, spot: Dictionary) -> Array:
	var tray := main.opr_army_manager.regiments[unit.unit_id].tray as RegimentTray
	tray.global_rotation.y = spot["query"]["yaw"]
	tray.global_position = Vector3(spot["at"].x, carrier_place(transport, main).y, spot["at"].y)
	return (spot["query"]["slots"] as Array).map(func(s: Array) -> Vector3: return tray.to_global(Vector3(s[0], 0.0, s[1])))


static func query(main, unit: GameUnit, transport: GameUnit, yaw: float, at := Vector2.INF) -> Dictionary:
	var army: OPRArmyManager = main.opr_army_manager
	var block: Regiment = army.regiments.get(unit.unit_id)
	if block == null or not is_instance_valid(block.tray) or _carrier(transport) == null:
		return {}
	# The carrier's footprint as it lies: in a forced exit it stays in the way, also when the transport is destroyed.
	var lies := carrier_place(transport, main)
	var carrier: Array = [lies.x, lies.z] + (main._judged_base(_carrier(transport)) as Array).slice(2)
	var shaped: bool = carrier[4] > 0.0   # an oval or a square base has its own half width and depth
	var tray := block.tray as RegimentTray
	var host := RegimentTray.collect_members(unit)
	if host.footprints.is_empty():   # its last living model has gone: no block any more
		return {}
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
		if other == unit or unit.get_attached_heroes().has(other):
			continue
		var alive := other.get_alive_models().filter(func(m: ModelInstance) -> bool: return m.node != null and m != _carrier(transport))
		if alive.any(DeployRest.over_table.bind(main)):
			others.append_array(alive.map(func(m: ModelInstance) -> Array: return main._judged_base(m)))
	return {"from": [carrier[0], carrier[1], carrier[4] if shaped else carrier[2], carrier[5] if shaped else carrier[2], carrier[6]],
		"slots": slots.map(func(s: Vector2) -> Array: return [s.x, s.y]),
		"half": sizes.map(func(s: Vector2) -> Array: return [s.x * 0.5, s.y * 0.5]),
		"others": others, "table_ft": [main.table.table_size.x, main.table.table_size.y], "yaw": yaw, "at": null if at == Vector2.INF else [at.x, at.y]}
