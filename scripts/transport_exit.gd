class_name TransportExit
extends RefCounted
## A unit that got out of its transport, as the one message the other tables get of it (`NetworkManager.broadcast_unit_embark`):
## a broken link loses the whole exit or nothing of it, and no other table looks for a place of its own.

## What the round remembers of an exit, on the unit and on every Hero that has joined it.
const MARKS := ["disembarked_round", "exit_move_round", "moved_round", "act_moved_round"]


## `places`, and `marks`: unit id -> its marks. `start`: where a guest's open activation begins from now on (`CoreActivation.note_exit`);
## every table gets it with the exit, only the host keeps it (`CoreActivation.on_start_told`).
static func of(unit: GameUnit, start := {}) -> Dictionary:
	var marks := {}
	for member: GameUnit in [unit] + unit.get_attached_heroes():
		marks[member.unit_id] = {}
		for key in MARKS:
			if member.unit_properties.has(key):
				marks[member.unit_id][key] = member.unit_properties[key]
	return places(unit.get_alive_models_with_attached()).merged({"marks": marks, "start": start})


## Where `models` stand, for a message. `at`: [network id, x, y, z, ...] in their order, for a move batch. `poses`: a block's tray
## with its members, which a move batch cannot reach, as `sync_regiment_pose` takes it.
static func places(models: Array) -> Dictionary:
	var at: Array = []
	for m: ModelInstance in models:
		if is_instance_valid(m.node) and m.node.has_meta("network_id"):
			at.append_array([m.node.get_meta("network_id"), m.node.global_position.x, m.node.global_position.y, m.node.global_position.z])
	var poses: Array = []
	for tray in RegimentTray.trays_of(models).filter(func(t: RegimentTray) -> bool: return t.has_meta("regiment")):
		tray.landed.emit()
		poses.append([tray.get_meta("regiment").game_unit.unit_id, tray.stood.origin, tray.stood.basis.get_euler().y, tray.member_offsets()])
	return {"at": at, "poses": poses}


## The places alone, in the chain's order. An exit without any leaves `unit` where it had got in: a message never has a table search.
static func spots(exit: Dictionary, unit: GameUnit) -> Array:
	var at: Array = exit.get("at", [])
	if at.is_empty() and not exit.is_empty():
		return unit.unit_properties.get("embark_return_spots", []).map(func(s: Array) -> Vector3: return Vector3(s[0], s[1], s[2]))
	return range(0, at.size() - 3, 4).map(func(i: int) -> Vector3: return Vector3(at[i + 1], at[i + 2], at[i + 3]))
