extends RefCounted
## What the host knows of a guest's attack while it runs: the board it was declared on, the dice and choices in their order,
## and what has landed. After a lost connection an attack with a die in it is made: nobody throws its dice again. The guest
## writes (`begin`, `step`, `end`), the host keeps one record per seat.

static var _writing: GameUnit = null      # this guest's own attack
static var _number := 0                   # counts this guest's own attacks
static var _kept: Dictionary = {}         # the host: seat -> record
static var at_host := 0                   # a guest: its attack that the lost connection cut and the host has dice of, 0 = none


## This table is gone, or this player leaves the room: nothing of it is told or answered at the next one.
static func forget() -> void:
	_writing = null
	at_host = 0
	_kept.clear()


## The number that the next attack writes under. Its caller closes that one (`end`) and never a newer one.
static func next() -> int:
	return _number + 1


static func begin(main, h: int, unit: GameUnit, charge: bool, start_models: Array) -> void:
	if main.network_manager == null or not main.network_manager.follows_a_host():
		return
	_writing = unit
	_number += 1
	_tell(main, {"unit": unit.unit_id, "charge": charge, "board": _board(main, h),
		"models": start_models.map(func(e: Dictionary) -> Array: return _name(e["model"]) + [e["at"]])})


## The board of handle `h` in the form the core takes, packed: a tenth of its size on the wire.
static func _board(main, h: int) -> PackedByteArray:
	var board: Dictionary = CoreActivation.last_plain.duplicate()
	var now: Dictionary = (main.solo_controller as SoloController)._core_node_ready().plain_of(h)
	board.merge(now, true)
	board["units"] = {}
	for id: String in now["units"]:
		board["units"][id] = (CoreActivation.last_plain["units"].get(id, {}) as Dictionary).merged(now["units"][id], true)
	return var_to_bytes(board).compress(FileAccess.COMPRESSION_DEFLATE)


## After every answer of the core and every throw. `tape` holds the dice and the choices in their order; in `counts`, `given`
## holds what this table gave the core beside it: its own switch for the movement limit, and whom the attacker spots.
static func step(main, unit: GameUnit, tape: Array, landed: Dictionary, counts: Dictionary, owing: Array) -> void:
	if unit != _writing:
		return
	var hit := {}
	var rest := {}
	for key: Variant in landed:
		if landed[key] is ModelInstance:
			hit[key] = _name(landed[key])
		else:
			rest[key] = landed[key]
	var pools := {}
	for id: String in main.opr_army_manager.regiments:
		pools[id] = [main.opr_army_manager.regiments[id].wounds_taken, main.opr_army_manager.regiments[id].picked]
	_tell(main, {"tape": tape, "hit": hit, "rest": rest, "pools": pools,
		"owing": owing.filter(func(u: GameUnit) -> bool: return u != null).map(func(u: GameUnit) -> String: return u.unit_id)}.merged(counts))


static func end(main, number: int) -> void:
	if _writing == null or number != _number:
		return
	_tell(main, {"over": true})
	_writing = null


static func _tell(main, part: Dictionary) -> void:
	main.network_manager.send_command("attack_record", part.merged({"attack": _number, "table": main.network_manager.table_number.wire()}), 1)


static func _name(m: ModelInstance) -> Array:
	return [(m.unit as GameUnit).unit_id, (m.unit as GameUnit).models.find(m)]


const FIRST := {"attack": TYPE_INT, "unit": TYPE_STRING, "charge": TYPE_BOOL, "board": TYPE_PACKED_BYTE_ARRAY, "models": TYPE_ARRAY}
const LATER := {"tape": TYPE_ARRAY, "hit": TYPE_DICTIONARY, "rest": TYPE_DICTIONARY, "pools": TYPE_DICTIONARY,
	"owing": TYPE_ARRAY, "probes": TYPE_ARRAY, "given": TYPE_DICTIONARY, "printed": TYPE_INT, "fallen": TYPE_INT, "attacked": TYPE_BOOL}


## The host keeps what a guest tells. A record for a table that is gone, one with a missing or strange part, or a late word of
## another attack than the one it holds, counts nothing.
static func keep(main, part: Dictionary, seat: int) -> void:
	if not main.network_manager.is_host or part.get("table") != main.network_manager.table_number.wire():
		return
	var told := func(shape: Dictionary) -> bool: return shape.keys().all(func(k: String) -> bool: return typeof(part.get(k)) == shape[k])
	var held := _held(seat)
	if told.call(FIRST):
		if part["attack"] > held:
			_kept[seat] = part
	elif held != 0 and part.get("attack") == held and part.has("over"):
		_kept.erase(seat)
	elif held != 0 and part.get("attack") == held and told.call(LATER) and part["given"].get("enforce") is bool and part["given"].get("spot") is Dictionary:
		(_kept[seat] as Dictionary).merge(part, true)


## The number of `seat`'s attack that the host holds, 0 = none.
static func _held(seat: int) -> int:
	return int((_kept.get(seat, {}) as Dictionary).get("attack", 0))


## What a returning guest hears: the number of its attack that this table still closes, 0 = none.
static func open_attack(main, seat: int) -> int:
	return _held(seat) if attacked(main, seat) else 0


## Whether a die of `seat`'s open attack at this table is recorded: from then on the attack is made.
static func attacked(main, seat: int) -> bool:
	var a: Dictionary = _kept.get(seat, {})
	return bool(a.get("attacked", false)) and a["table"] == main.network_manager.table_number.wire() \
		and not CoreActivation.told_start(seat).is_empty()


## The player of `seat` may go on: nothing of their attack `number` is open at this table.
static func tell_finished(main, seat: int, number: int) -> void:
	var peer: int = main._solo_peer_for_slot(seat)
	if peer != 0 and number != 0:
		main.network_manager.send_command("attack_finished", number, peer)


## No more of `seat`'s cut attack comes: `gu` has made it when a die was thrown, landed or not. Returns its number.
static func close(main, seat: int, gu: GameUnit) -> int:
	var a: Dictionary = _kept.get(seat, {})
	_kept.erase(seat)
	if gu != null and bool(a.get("attacked", false)) and str(a["unit"]) == gu.unit_id:
		main._sync_unit_property(gu, "fought_round" if a["charge"] else "shot_round", main.opr_army_manager.current_round)
	return int(a.get("attack", 0))
