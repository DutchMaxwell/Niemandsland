extends RefCounted
## "New board" in an online room. The host settles a proposal once for everybody: a guest's proposal and every answer go to
## the host, one No ends it, the last Yes lays the board, first at the host and then at all others on the host's word.
## A proposal is for the players who are at the table. It ends when one of them leaves or another one joins, when a newer one
## is made, and with the table or the connection; the board stays then. Who only watches asks for none, is not asked and gets the board.

const HOST := 1
const AWAY := "A player is on the way back"

var _main: Node
var _count := 0                 # host only: how many proposals this room has seen
var _open := {}                 # host only: the open proposal: "id", "board", "by" (a peer), "asked" (peers who owe an answer),
                                # "players" (who was at the table when it was made)
var _card: PromptCard = null    # the question on this screen


func _init(main: Node) -> void:
	_main = main


## This player asks for `board`, a record with its layout.
func propose(board: Dictionary) -> void:
	if _net().is_host:
		_ask_everybody(board, HOST)
	else:
		_net().send_command("propose_new_board", {"board": board}, HOST)


func on_command(type: String, payload: Dictionary, from_peer: int) -> void:
	if _net().is_host:
		if type == "propose_new_board" and payload.get("board") is Dictionary and not _net().watches(_net().slot_for_peer(from_peer)):
			_ask_everybody(payload["board"], from_peer)
		elif type == "answer_new_board":
			_count_answer(from_peer, int(payload.get("id", 0)), str(payload.get("why", "")))
	elif from_peer == HOST and type == "ask_new_board":
		_ask(payload)
	elif from_peer == HOST and type == "settle_new_board":
		_settled(payload)


## Host only: somebody came or left. When the players at the table are not the ones who were asked any more, it ends.
func players_changed(what: String) -> void:
	if not _open.is_empty() and _players() != _open.get("players"):
		_settle(what)


## Host only: the peers who play here, the host last.
func _players() -> Array:
	return _net().connected_peers.filter(func(peer: int) -> bool:
		return _net().is_peer_validated(peer) and not _net().watches(_net().slot_for_peer(peer))) + [HOST]


## The table or the connection is gone: nobody waits for an answer, and none is sent from here.
func forget() -> void:
	_open = {}
	_close_card()


func _ask_everybody(board: Dictionary, by: int) -> void:
	var asked := _players()
	asked.erase(by)
	_count += 1
	_open = {"id": _count, "board": board, "by": by, "asked": asked, "players": _players()}
	var question := {"id": _count, "board": board, "by": by}
	if asked.is_empty() or not _net().seats_away.is_empty():
		_settle("" if _net().seats_away.is_empty() else AWAY)
		return
	_net().send_command("ask_new_board", question)
	_ask(question)


## The question on this screen, in place of an older one. A table that may lay no board says so without asking its player.
func _ask(question: Dictionary) -> void:
	_close_card()
	if int(question["by"]) == _net().get_my_peer_id() or _net().watches(_net().get_my_player_slot()):
		return
	var why: String = _main.new_board_refusal()
	if why.is_empty():
		var card := PromptCard.new("Lay a new board?", "%s asks for a new board (%s). Everybody must agree; the board on the table goes."
				% [_main._peer_display_name(int(question["by"])), GeneratedBoard.code(question["board"])], "Agree", "Not now")
		_card = card
		card.add_to_group(&"table_question")
		_main.add_child(card)
		if not await card.answer(false):   # a card that is taken away never comes back from here
			why = "%s did not agree" % _main._peer_display_name(_net().get_my_peer_id())
	if _net().is_host:
		_count_answer(HOST, int(question["id"]), why)
	else:
		_net().send_command("answer_new_board", {"id": question["id"], "why": why}, HOST)


## `why` is empty for a Yes. An answer to a proposal that is not open any more counts nowhere.
func _count_answer(peer: int, id: int, why: String) -> void:
	if id != _open.get("id", 0) or not _open["asked"].has(peer):
		return
	_open["asked"].erase(peer)
	if not why.is_empty() or _open["asked"].is_empty():
		_settle(why)


## The host's word, once: `why` the board stays, or empty.
func _settle(why: String) -> void:
	var word := {"why": why if not why.is_empty() else _main.new_board_refusal(), "board": _open["board"], "by": _open["by"]}
	_open = {}
	_settled(word)
	_net().send_command("settle_new_board", word)


func _settled(word: Dictionary) -> void:
	_close_card()
	if not str(word["why"]).is_empty():
		_main.battle_log.log_event(BattleLog.Category.GENERAL, "%s — the board stays" % word["why"])
		return
	_main.restore_generated_board(word["board"])   # the join's door: the digest check, the layout it carries
	if GeneratedBoard.code(_main.generated_board()) != GeneratedBoard.code(word["board"]):
		return   # it could not be laid here, and that door has said why
	_main.battle_log.log_event(BattleLog.Category.GENERAL, "New board: %s (agreed by all players, asked by %s)"
			% [GeneratedBoard.code(_main.generated_board()), _main._peer_display_name(int(word["by"]))])


func _close_card() -> void:
	if is_instance_valid(_card):
		_card.queue_free()
	_card = null


func _net() -> Node:
	return _main.network_manager
