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


## Where `unit` had got in, in the chain's order. From there a message moves each model by its number: one that it does not name stays
## there, and no other table searches a place of its own.
static func boarding_spots(unit: GameUnit) -> Array:
	return unit.unit_properties.get("embark_return_spots", []).map(func(s: Array) -> Vector3: return Vector3(s[0], s[1], s[2]))


## The places of `at` whose model lives at this table: one that has fallen here meanwhile lies on the army tray and stays there.
static func of_the_living(unit: GameUnit, at: Array) -> Array:
	var living := unit.get_alive_models_with_attached().filter(func(m: ModelInstance) -> bool: return is_instance_valid(m.node))
	var numbers := living.map(func(m: ModelInstance) -> int: return int(m.node.get_meta("network_id", -1)))
	var out: Array = []
	for i in range(0, at.size(), 4):
		if numbers.has(int(at[i])):
			out.append_array(at.slice(i, i + 4))
	return out
