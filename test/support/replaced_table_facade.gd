extends RefCounted
## Test facade: what a replaced table drops (load, Clear Table, lost link), reached through main.gd.


## The HUD menu's Clear Table, confirmed.
static func clear_table(main: Node) -> void:
	main._do_clear_all()


## The board this table proposed and the other one has not answered yet.
static func new_board_asked(main: Node) -> Dictionary:
	return main._new_board_asked


static func set_new_board_asked(main: Node, record: Dictionary) -> void:
	main._new_board_asked = record


## This table proposed Automatic and waits for the other one.
static func rules_proposal_pending(main: Node) -> bool:
	return main._rules_proposal_pending


## The link is lost for good, the table stays: the failed rejoin, or leaving the online session.
static func lose_the_link(main: Node, how: String) -> void:
	if how == "rejoin fails":
		main._on_relay_reconnect_failed("room gone")
	else:
		main._end_online_session(false)


## The records whose rule grant was revoked (noted beside the spell list, never on the record).
static func note_ended_record(main: Node, record: Dictionary) -> void:
	main._solo_ended_records.append(record)


static func ended_records(main: Node) -> Array:
	return main._solo_ended_records


## The other table asks to turn Rules automation on.
static func receive_rules_proposal(main: Node, from_peer: int) -> void:
	main._on_rules_proposal(from_peer)


## The round-start recovery rolls of every Shaken unit that has such a rule.
static func battleborn_recovery(main: Node) -> void:
	await main._solo_battleborn_recovery()
