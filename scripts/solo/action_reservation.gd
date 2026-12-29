class_name ActionReservation
extends RefCounted
## One activation at a time on an online table that automates the rules: the host judges a start before it throws or spends
## anything. Who plays is read from what the host has already: the starts it was told, its own open activation, the attack it
## finishes for a player who was lost. Kept here is only what none of these knows: a start that is granted and not told yet.

const NOT_NEEDED := -1   # nobody else can start here
const NOT_NOW := "This unit cannot be activated now."

static var _count := 0
static var open_grant: Dictionary = {}   # at the host, until that start is told: {peer, nr, why: what the others read}


## Asks the host's own table whether `gu` may start: the number of the grant, for `give_back`, or 0. The player reads why not.
static func ask(main, gu: GameUnit) -> int:
	var nm: Node = main.network_manager
	if nm == null or not nm.is_host or not nm.table_number.known() or not CoreActivation.applies(main):   # no number: no room
		return NOT_NEEDED
	_count += 1
	var no := _judge(main, {"nr": _count, "unit": gu.unit_id, "round": main.opr_army_manager.current_round}, nm.host_seat, 1)
	if no != "":
		main._show_toast(no)
	return _count if no == "" else 0


## The start is told to the host or did not come to pass. One that is returned twice, or late, frees nothing else.
static func give_back(main, nr: int) -> void:
	if nr != NOT_NEEDED and main.network_manager.is_host:
		_free(1, nr)


## A grant belongs to one table, one round, one room and one unbroken link. One of them is over: nothing is granted any more.
static func reset() -> void:
	open_grant = {}


## The host has lost a player, or their seat has another connection now: a start they have not told has changed nothing.
static func player_lost(main) -> void:
	if not open_grant.is_empty() and open_grant["peer"] != 1 and not main.network_manager.connected_peers.has(open_grant["peer"]):
		open_grant = {}


static func on_asked(main, start: Dictionary, peer: int) -> void:
	var nm: Node = main.network_manager
	if start.has("over"):
		_free(peer, int(start["over"]))
	elif nm.is_host and start.get("table") == nm.table_number.wire() and nm.peer_to_slot.has(peer):
		# Else another connection has their seat, or another table stands here: what is asked for that one is dropped on the way
		# already, and every new table frees what waits there. Neither needs an answer.
		var no := _judge(main, start, nm.slot_for_peer(peer), peer)
		if not nm.send_command("activation_answer", {"nr": start.get("nr"), "no": no}, peer):
			_free(peer, int(start.get("nr", 0)))   # a word that cannot leave this table holds nobody


static func _free(peer: int, nr: int) -> void:
	if open_grant.get("peer") == peer and open_grant.get("nr") == nr:
		open_grant = {}


## The host's Next Round waits while a start is granted and not told yet; the player reads whose it is.
static func holds_the_round(main) -> bool:
	if not open_grant.is_empty():
		main._show_toast(open_grant["why"])
	return not open_grant.is_empty()


## Why the start may not begin, as the host's table stands now; "" grants it.
static func _judge(main, start: Dictionary, seat: int, peer: int) -> String:
	var army: OPRArmyManager = main.opr_army_manager
	if int(start.get("round", -1)) != army.current_round or army.game_phase != OPRArmyManager.GamePhase.PLAYING \
			or main._solo_game_finished or not CoreActivation.applies(main):   # first: whoever is told to wait asks again
		return NOT_NOW
	var no := _who_plays(main, seat)
	if no != "":
		return no
	var gu := army.get_game_unit_by_id(str(start.get("unit", "")))
	if gu == null or gu.is_activated or main.unit_owner_slot(gu.unit_properties) != seat or main._reserve_refusal_text(gu) != "" \
			or main._solo_coordinate_hold_active() and main._solo_coordinate_hold_id != gu.get_instance_id():
		return NOT_NOW
	no = main.hotseat_turn_refusal(seat)
	if no == "":
		open_grant = {"peer": peer, "nr": start.get("nr"), "why": _wait_for(main, seat, gu.get_name())}
	return no


## A seat's own older entry does not hold it: its table refuses a second start itself.
static func _who_plays(main, seat: int) -> String:
	for other: int in CoreActivation._told_starts:
		var told := CoreActivation.told_start(other)
		var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(told.get("unit", "")))
		# A start whose end was never heard holds nobody once its unit is spent, gone or of a round before.
		if other != seat and gu != null and not gu.is_activated and told.get("round") == main.opr_army_manager.current_round:
			return _wait_for(main, other, gu.get_name())
	var hosts := CoreActivation.open_unit_name(main, null)
	if hosts != "" and seat != main.network_manager.host_seat:
		return _wait_for(main, main.network_manager.host_seat, hosts)
	if main._solo_ai_busy:
		return "Wait for the computer to finish its activation."
	if main._solo_round_flow > 0:   # it closes or begins: its dice and questions come first, and who opens the next one
		return "Wait until the next round has begun."
	return open_grant.get("why", "" if CoreActivation.settling.is_empty() else "Wait until the interrupted attack is settled.")


static func _wait_for(main, seat: int, unit: String) -> String:
	var peer: int = main._solo_peer_for_slot(seat)
	if peer == 0:   # their name went with the connection
		return "Wait. %s: its player is away." % unit
	return "Wait. %s is playing %s." % [main._peer_display_name(peer), unit]
