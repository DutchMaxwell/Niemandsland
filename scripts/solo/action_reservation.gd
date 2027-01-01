class_name ActionReservation
extends RefCounted
## One activation at a time on an online table that automates the rules: a start asks the host before it throws or spends
## anything. Who plays is read from what the host has already: the starts it was told, its own open activation, the attack it
## finishes for a player who was lost. Kept here is only what none of these knows: a start that is granted and not told yet,
## and an activation of the computer.

const WAITING := "Waiting for the host"
const UNREACHED := "The host cannot be reached"
const NOT_NEEDED := -1   # nobody else can start here
const NOT_NOW := "This unit cannot be activated now."
const COMPUTER := 0      # in the place of a seat: the computer's turn, whoever's table plays it
const COMPUTER_PLAYS := "Wait for the computer to finish its activation."
const ROUND_TURNS := "Wait until the next round has begun."


## The one start that waits for the host's answer.
class Asked:
	signal answered
	var nr := 0
	var granted := false
	var computer := false


static var stamp := 0   # counts what a start must not outlive: see `reset`
static var _count := 0
static var _asked: Asked = null
static var open_grant: Dictionary = {}   # at the host, until that start is told: {peer, nr, why: what the others read}


## Waits until `gu` (null: the next unit of the computer) may start: the number of the grant, for `give_back`, or 0. The player
## reads why not.
## `any_time`: what a player may do on any side's turn and with a spent unit; it waits only for who plays.
static func ask(main, gu: GameUnit, any_time := false) -> int:
	var nm: Node = main.network_manager
	if nm == null or not nm.table_number.known() or not CoreActivation.applies(main):   # no number: no room, nobody to ask
		return NOT_NEEDED
	var no: String = main.only_to_look_at() if _asked == null else WAITING
	_count += 1
	var start := {"nr": _count, "unit": gu.unit_id if gu != null else "", "round": main.opr_army_manager.current_round,
		"table": nm.table_number.wire(), "any_time": any_time}
	if no == "" and nm.is_host:
		no = _judge(main, start, nm.host_seat if gu != null else COMPUTER, 1)
	if no != "" and gu != null:
		main._show_toast(no)
	if no != "" or nm.is_host:
		return start["nr"] if no == "" else 0
	var mine := Asked.new()
	mine.nr = _count
	mine.computer = gu == null
	_asked = mine
	if gu != null:
		_say_waiting(main, mine)
	if not nm.send_command("activation_ask", start, 1):
		if gu != null:
			main._show_toast(UNREACHED)
		close_asked()
	if _asked == mine:
		await mine.answered
	return mine.nr if mine.granted else 0


## The start is told to the host or did not come to pass, or the computer's activation is over. One that is returned twice, or
## late, frees nothing else.
static func give_back(main, nr: int) -> void:
	if nr != NOT_NEEDED and main.network_manager.is_host:
		_free(1, nr)
	elif nr != NOT_NEEDED:
		main.network_manager.send_command("activation_ask", {"over": nr}, 1)


## The start that waits is granted, or void: refused, or the link or the table is gone.
static func close_asked(granted := false) -> void:
	var mine := _asked
	_asked = null
	if mine != null:
		mine.granted = granted
		mine.answered.emit()


## A start and a turn of the computer belong to one table, one round, one room and one unbroken link. One of them is over: what
## was asked, granted or is under way is void, here and at the host, and nobody is told.
static func reset() -> void:
	stamp += 1
	open_grant = {}
	close_asked()
	(Engine.get_main_loop() as SceneTree).call_group(&"start_landing", "_abort", "", true)   # nobody answers it any more


## The start of `gu` that began under the number `mine` may still go on: asked after the host's word and after every wait.
static func stands(main, gu: GameUnit, mine: int) -> bool:
	return mine == stamp and main.opr_army_manager.get_game_unit_by_id(gu.unit_id) == gu and not main._start_refused(gu) \
			and CoreActivation.can_begin(main, gu) and not CoreActivation.result_pending(main)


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
		var no := _judge(main, start, nm.slot_for_peer(peer) if start.get("unit", "") != "" else COMPUTER, peer)
		if not nm.send_command("activation_answer", {"nr": start.get("nr"), "no": no}, peer):
			_free(peer, int(start.get("nr", 0)))   # a word that cannot leave this table holds nobody


static func on_answer(main, answer: Dictionary) -> void:
	var no := str(answer.get("no", ""))
	if _asked != null and _asked.nr == int(answer.get("nr", 0)):
		if no != "" and not _asked.computer:
			main._show_toast(no)
		close_asked(no == "")
	elif no == "":
		give_back(main, int(answer.get("nr", 0)))   # nobody waits for it any more: it must not hold the others


static func _free(peer: int, nr: int) -> void:
	if open_grant.get("peer") == peer and open_grant.get("nr") == nr:
		open_grant = {}


## The host's Next Round waits while a start is granted and not told yet, while its computer has a turn, played or still
## asked for, and while a round closes or begins (a question of it may be open on another screen); the player reads which.
static func holds_the_round(main) -> bool:
	var why: String = open_grant.get("why", COMPUTER_PLAYS if main._solo_ai_busy and main._online_ai_room() \
			else ROUND_TURNS if main._solo_round_flow > 0 else "")
	if why != "":
		main._show_toast(why)
	return why != ""


## Why the start may not begin, as the host's table stands now; "" grants it.
static func _judge(main, start: Dictionary, seat: int, peer: int) -> String:
	var army: OPRArmyManager = main.opr_army_manager
	if int(start.get("round", -1)) != army.current_round or army.game_phase != OPRArmyManager.GamePhase.PLAYING \
			or main._solo_game_finished or not CoreActivation.applies(main):   # first: whoever is told to wait asks again
		return NOT_NOW
	var no := _who_plays(main, seat, peer)
	if no == "" and seat == COMPUTER:
		open_grant = {"peer": peer, "nr": start.get("nr"), "why": COMPUTER_PLAYS}
	if no != "" or seat == COMPUTER:
		return no
	var gu := army.get_game_unit_by_id(str(start.get("unit", "")))
	if start.get("any_time") == true and gu != null and main.unit_owner_slot(gu.unit_properties) == seat:
		open_grant = {"peer": peer, "nr": start.get("nr"), "why": _wait_for(main, seat, gu.get_name())}
		return no
	if gu == null or gu.is_activated or main.unit_owner_slot(gu.unit_properties) != seat or main._reserve_refusal_text(gu) != "" \
			or main._solo_coordinate_hold_active() and main._solo_coordinate_hold_id != gu.get_instance_id() \
			and main._solo_peer_for_slot(main.unit_owner_slot(instance_from_id(main._solo_coordinate_hold_id).unit_properties)) != 0:   # its player is there
		return NOT_NOW
	no = main.hotseat_turn_refusal(seat)
	if no == "":
		open_grant = {"peer": peer, "nr": start.get("nr"), "why": _wait_for(main, seat, gu.get_name())}
	return no


## Who keeps the host's computer from beginning now, for the player to read; "" = nobody.
static func who_plays(main) -> String:
	return _who_plays(main, COMPUTER, 1)


## A seat's own older entry does not hold it: its table refuses a second start itself.
static func _who_plays(main, seat: int, peer: int) -> String:
	for other: int in CoreActivation._told_starts:
		var told := CoreActivation.told_start(other)
		var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(told.get("unit", "")))
		# A start whose end was never heard holds nobody once its unit is spent, gone or of a round before.
		if other != seat and gu != null and not gu.is_activated and told.get("round") == main.opr_army_manager.current_round:
			return _wait_for(main, other, gu.get_name())
	var hosts := CoreActivation.open_unit_name(main, null)
	if hosts == "" and main._solo_target_mode.has("coordinate"):   # its activation goes on until the host has chosen who acts next
		hosts = main._solo_target_mode["unit"].get_name()
	if hosts != "" and seat != main.network_manager.host_seat:
		return _wait_for(main, main.network_manager.host_seat, hosts)
	var own: bool = seat == COMPUTER and peer == 1   # the host's computer: it is busy with this turn, and it may open a round
	if main._solo_ai_busy and not own:
		return COMPUTER_PLAYS
	if main._solo_round_flow > 0 and not own:   # it closes or begins: its dice and questions come first, and who opens the next one
		return ROUND_TURNS
	return open_grant.get("why", "" if CoreActivation.settling.is_empty() else "Wait until the interrupted attack is settled.")


static func _wait_for(main, seat: int, unit: String) -> String:
	var peer: int = main._solo_peer_for_slot(seat)
	if peer == 0:   # their name went with the connection
		return "Wait. %s: its player is away." % unit
	return "Wait. %s is playing %s." % [main._peer_display_name(peer), unit]


## The player takes `unit` off the table for a copy (Reinforcement) through `leave` when nobody plays. One that may not leave
## hears why at once, and a unit whose own activation is open has the host's word already.
static func reinforcement(main, unit: GameUnit, leave: Callable) -> void:
	var at_once: bool = unit == null or CoreActivation.session_open(unit.unit_id) \
			or SoloController.reinforcement_refusal(unit) != ""
	var grant: int = NOT_NEEDED if at_once else await ask(main, unit, true)
	if grant != 0:
		await leave.call()
	give_back(main, grant)


static func _say_waiting(main, mine: Asked) -> void:
	await main.get_tree().create_timer(1.0).timeout
	while _asked == mine and is_instance_valid(main):
		main._show_toast(WAITING)
		await main.get_tree().create_timer(3.0).timeout
