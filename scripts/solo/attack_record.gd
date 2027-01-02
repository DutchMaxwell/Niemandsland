extends RefCounted
## What the host knows of a guest's attack while it runs: the board it was declared on, the dice and choices in their order,
## and what has landed. After a lost connection the host's table goes on from there. An attacker who is back throws what is
## still open; for one who stays away it is not thrown. The strike back, who won, the Morale Tests and the step back follow
## as after every attack. The guest writes (`begin`, `step`, `end`); the host keeps one record per seat and closes it (`finish`).

## What an attacker owes in its own attack, dice and choices; the rest is up to its player.
const OWED: PackedStringArray = ["defense", "regeneration", "dangerous", "morale", "fearless", "no_retreat", "wound_alloc", "hero_morale",
	"versatile_defense", "reanimation"]
const MAX_BOARD := 4 * 1024 * 1024   # bytes a packed board may unfold to

static var _writing: GameUnit = null      # this guest's own attack
static var _number := 0                   # counts this guest's own attacks
static var _kept: Dictionary = {}         # the host: seat -> record
static var at_host := 0                   # a guest: its attack that the lost connection cut and the host still closes, 0 = none
static var _unread: Dictionary = {}       # the host: token of a player who was away -> their unit whose attack this table went on with


## This table is gone, or this player leaves the room: nothing of it is told or answered at the next one.
static func forget() -> void:
	_writing = null
	at_host = 0
	_kept.clear()
	_unread.clear()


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
	_tell(main, {"tape": tape, "hit": hit, "rest": rest,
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


static func _model(main, named: Array) -> ModelInstance:
	var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(named[0]))
	return gu.get_model(int(named[1])) if gu != null else null


const FIRST := {"attack": TYPE_INT, "unit": TYPE_STRING, "charge": TYPE_BOOL, "board": TYPE_PACKED_BYTE_ARRAY, "models": TYPE_ARRAY}
const LATER := {"tape": TYPE_ARRAY, "hit": TYPE_DICTIONARY, "rest": TYPE_DICTIONARY,
	"owing": TYPE_ARRAY, "probes": TYPE_ARRAY, "given": TYPE_DICTIONARY, "printed": TYPE_INT, "fallen": TYPE_INT, "attacked": TYPE_BOOL}


## The host keeps what a guest tells. A record for a table that is gone, one with a missing or strange part, or a late word of
## another attack than the one it holds, counts nothing.
static func keep(main, part: Dictionary, seat: int) -> void:
	if seat <= 0 or not main.network_manager.is_host or part.get("table") != main.network_manager.table_number.wire():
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


## A guest who is here has an attack open, as far as this host knows. One who was cut off is not here, and what the host settles for them
## after the attack leaves the wounds card free: its last figure may still be given back. A guest whose table was sent to it anew does not
## tell the end: the first die may be on its way. That attack counts until this guest attacks again, ends the activation or leaves.
static func guest_attacks(main) -> bool:
	return _kept.keys().any(func(seat: int) -> bool: return main._solo_peer_for_slot(seat) != 0 and not CoreActivation.settling.has(seat) \
		and _kept[seat]["table"] == main.network_manager.table_number.wire())


## The number of `seat`'s attack that the host holds, 0 = none.
static func _held(seat: int) -> int:
	return int((_kept.get(seat, {}) as Dictionary).get("attack", 0))


## What a returning guest hears: the number of its attack that this table still closes, 0 = none.
static func open_attack(main, seat: int) -> int:
	return _held(seat) if attacked(main, seat) else 0


static func _round_mark(a: Dictionary) -> String:
	return "fought_round" if a["charge"] else "shot_round"


## A first die spends the attack even if the guest later plays on alone. Mark only the guest's copy.
## The host still finishes the rolls and tells the guest when the wait is over.
static func put_open_attack(main, seat: int, state: Dictionary) -> void:
	state["open_attack"] = open_attack(main, seat)
	if not state["open_attack"]:
		return
	var a: Dictionary = _kept[seat]
	if a["unit"] != state["open_start"].get("unit"):
		return
	for unit: Dictionary in state["game_units"]:
		if unit["unit_id"] == a["unit"]:
			unit["unit_properties"][_round_mark(a)] = main.opr_army_manager.current_round
			return


## Whether a die of `seat`'s open attack at this table is recorded: from then on the attack is made.
static func attacked(main, seat: int) -> bool:
	var a: Dictionary = _kept.get(seat, {})
	return bool(a.get("attacked", false)) and a["table"] == main.network_manager.table_number.wire() \
		and not CoreActivation.told_start(seat).is_empty()


## Nothing of `seat`'s attack is open at this table any more: its player, who may wait for that, may go on.
static func close(main, seat: int) -> void:
	var number := _held(seat)
	_kept.erase(seat)
	var peer: int = main._solo_peer_for_slot(seat)
	if peer != 0 and number != 0:
		main.network_manager.send_command("attack_finished", number, peer)


## The host's table goes on with `gu`'s cut attack to its end. Nothing happens without a record.
static func finish(main, seat: int, gu: GameUnit) -> void:
	var a: Dictionary = _kept.get(seat, {})
	if not attacked(main, seat) or str(a["unit"]) != gu.unit_id:
		return
	main._sync_unit_property(gu, _round_mark(a), main.opr_army_manager.current_round)
	main._ensure_solo_controller()
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	core.release(CoreActivation.capture(main, true))   # the core knows this table's units and ground before it takes the board
	var board: Variant = bytes_to_var((a["board"] as PackedByteArray).decompress_dynamic(MAX_BOARD, FileAccess.COMPRESSION_DEFLATE))
	var h := CoreActivation.capture_plain(core, board) if board is Dictionary else 0
	if h == 0:
		push_warning("AttackRecord.finish: %s" % core.last_error())
		return
	var landed: Dictionary = (a["rest"] as Dictionary).merged({"again": true})
	for key: Variant in a["hit"]:
		landed[key] = _model(main, a["hit"][key])
	main._log_rule_event(BattleLog.Category.COMBAT, "%s: its attack goes on from where the connection was lost." % gu.get_name())
	var who: Variant = main.network_manager.token_to_slot.find_key(seat)
	var peer: int = main._solo_peer_for_slot(seat)
	if who != null and (peer == 0 or main.network_manager.table_number.builds(peer)):   # no table of theirs stands to read it
		_unread[who] = gu.get_name()
	CoreActivation.set_attacker(gu, bool(a["charge"]))
	var r: Dictionary = await CoreActivation.drive(main, h, gu, a["tape"], false, Callable(), false, Callable(), {}, Callable(), {
		"seat": seat, "landed": landed, "printed": a["printed"], "fallen": a["fallen"], "attacked": true, "probes": a["probes"],
		"owing": (a["owing"] as Array).map(func(id: String) -> GameUnit: return main.opr_army_manager.get_game_unit_by_id(id)),
		"models": (a["models"] as Array).map(func(e: Array) -> Dictionary: return {"model": _model(main, e), "at": e[2]})}.merged(a["given"]))
	if str(r["step"]) == "cancelled": return   # this table is gone, and `reset_all` has freed the attacker with it
	CoreActivation.set_attacker(null, bool(a["charge"]))
	core.release(h)
	main._solo_stage_end()
	if str(r["step"]) == "done":
		CoreActivation._note_resolved(main, gu, r)
	else:
		push_warning("AttackRecord.finish: %s stopped at %s: %s" % [gu.get_name(), r["step"], r.get("reason", "")])


## The player of `seat` is back and their table stands. The line above went out before that, and a full table brings no log.
static func tell_back(main, seat: int) -> void:
	var who: Variant = main.network_manager.token_to_slot.find_key(seat)
	if _unread.has(who):
		main._log_rule_event(BattleLog.Category.COMBAT,
			"%s: its player was away, so the host's table went on with its attack. Those rolls count." % _unread[who])
		_unread.erase(who)


## The seat to ask through `ask` when `what`, a kind of dice or the id of a choice, is up to the attacker in an attack that goes
## on (`resume`): `gu`'s player, who need not do it. 0 = asked like everything else.
static func seat_of(resume: Dictionary, gu: GameUnit, what: String) -> int:
	var seat := int(resume.get("seat", 0))
	return seat if seat == int(gu.unit_properties.get("player_id", 0)) and what.get_slice(":", 0) not in OWED else 0


## Asked again when the link breaks once more. {} = the time of the first loss is over, or the room or the table is: nobody does
## it, also when that player is back by now.
static func ask(main, seat: int, question: Dictionary) -> Dictionary:
	while CoreActivation.settling.get(seat, CoreActivation.GONE) != CoreActivation.GONE:
		var peer: int = main._solo_peer_for_slot(seat)
		if peer != 0 and CoreActivation.settling.get(seat) == CoreActivation.THERE and main.network_manager.is_multiplayer_active():
			var reply: Dictionary = await main._owner_request(peer, question.merged({"again": true}))
			if bool(reply.get("done", false)) or (main._solo_peer_for_slot(seat) == peer and main.network_manager.is_multiplayer_active()):
				return reply   # answered, or there and silent for its whole time
		await main.get_tree().create_timer(0.2).timeout
	return {}


static func not_thrown(main, roller: GameUnit, count: int, kind: String) -> Array:
	main._log_rule_event(BattleLog.Category.COMBAT, "%s: its player is away, %s." % [roller.get_name(),
		"%d of its attacks are not made" % count if kind == "attack" else "its roll for %s is not made" % kind])
	return range(count).map(func(_i: int) -> int: return 0)   # the face of a die that is not thrown: no hit, and no unmodified 1
