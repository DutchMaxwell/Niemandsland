class_name TableNumber
extends RefCounted
## Which table an online room plays on: the room's identity and the host's count of the tables that stood in it. A load,
## the same save again and Clear Table each raise the count; a lost link and a return do not. Never saved.
## The host sends the number with every full table and every clear, a guest keeps the last one it took over.

const IDENTITY_BYTES := 8
## What a Sort Table leaves as it is: only this still counts when a player wrote it before they saw the sort. All else is dropped (`overtaken`), a
## name nobody has listed too. A sort is the host's word, so what the host sends is never late.
const PASSES_A_SORT: PackedStringArray = [
	"sync_sort_table", "request_cancelled", "sync_log_event", "sync_move_log", "sync_dice_roll", "sync_dice_composition", "sync_dice_color_tag",
	"pin_ruler_networked", "clear_ruler_networked", "clear_rulers_by_owner_networked", "clear_all_rulers_networked",
	# Terrain and other pieces; one that belongs to a unit stays at home (`NetworkManager._overtaken`).
	"move_object_networked", "move_objects_batch_networked", "rotate_object_networked", "rotate_objects_batch_networked",
	"spawn_object_networked", "spawn_object_data_networked", "sync_object_visibility", "sync_object_lock", "sync_table_settings",
	"sync_objective_owner", "objective_edit", "objective_capture", "sync_token_define", "sync_token_edit",
	# Who plays: an army on its way, a unit that is new or gone for good, in reserve or not, and what a sort leaves on it. Their
	# handlers drop the rest of such a word (`NetworkManager.before_the_sort`).
	"sync_army_header", "sync_army_unit", "sync_army_complete", "sync_unit_created", "sync_unit_delete", "sync_unit_visible",
	"sync_unit_property",
	# The round, the side on turn, the deployment and what the players vote on.
	"sync_round_advance", "sync_turn_state", "_rpc_report_ready", "request_roll_off", "redeploy_step", "aura_ready", "aura_picks", "ask_ai_seat",
	"propose_new_board", "answer_new_board"]

## How many Sort Tables this table has seen, its own included; the next table of the room starts at 0. Every message for a table carries it
## (`stamp`), so a message says itself whether its sender knew of the last sort. A guest takes over the host's with the full table.
var sorts := 0
var _room := ""   # empty outside a room, and at a guest until the host's first number
var _count := 0
var _attempts := 0               # the full tables this host has sent
var _building: Dictionary = {}   # peer id -> the attempt it has not reported as standing
var _given_up: Dictionary = {}   # peer id -> the attempt this host waits for no longer
var _newest := ["", 0, 0]        # at a guest: room, count and attempt of the newest table or clear that came in


## The host has a room. The identity is drawn by chance, no clock and no file decides it; a room that is only returned
## to, also when the relay has to open it again, keeps its number.
func open_room() -> void:
	if _room.is_empty():
		_room = Crypto.new().generate_random_bytes(IDENTITY_BYTES).hex_encode()


## The session is over, or another room is about to be opened or joined: the old number counts nowhere.
func leave_room() -> void:
	_room = ""
	_count = 0
	sorts = 0
	_building.clear()


func known() -> bool:
	return not _room.is_empty()


## The host's table is replaced.
func raise() -> void:
	_count += 1
	sorts = 0


## The number as it travels: [identity, count], or [] outside a room.
func wire() -> Array:
	return [_room, _count] if known() else []


## What a message carries: the table it is written for, and behind it the sorts its sender has seen, if there were any.
func stamp() -> Array:
	return wire() + [sorts] if known() and sorts > 0 else wire()


## A full table (its `attempt`, from 1) or a clear (0) comes in at a guest. False for one that names no table, for a clear of
## another room than the one this guest knows (a full table of another room counts: its host has started the game again), and
## for one that comes late or a second time: within a room the count and the attempts only grow, and a full table with a count
## holds the clear of that count already.
func arrives(number: Array, attempt := 0) -> bool:
	if number.size() != 2 or (attempt == 0 and place_of(number) < 0) or (number[0] == _newest[0] and number + [attempt] <= _newest):
		print("[TableNumber] Of no table, of another room, older than what came before it, or a copy: %s" % str(number + [attempt]))
		return false
	_newest = number + [attempt]
	return true


## At a guest: the newest table or clear that came in, [room, count, attempt].
func newest() -> Array:
	return _newest


## Which table a message was written for, seen from this one: 0 this one, 1 one that is still on its way to this guest,
## -1 one that is gone, one of another room, or none at all.
func place_of(number: Array) -> int:
	if number == wire():
		return 0
	if number.size() != 2 or (known() and number[0] != _room):
		return -1
	return 1 if not known() or number[1] > _count else -1


## Whether `what`, written with this number for this table, is lost to a Sort Table that its sender had not seen.
func overtaken(number: Array, what: String) -> bool:
	return (int(number[2]) if number.size() > 2 else 0) < sorts and not PASSES_A_SORT.has(what)


## A guest takes over the number that came with the host's table or clear. True when it names another table than the one
## that stood here; the first number of a room replaces none.
func take_over(number: Array) -> bool:
	if number.size() != 2 or not number[0] is String or not number[1] is int:
		push_warning("[TableNumber] The host's message names no table: %s" % str(number))
		return false
	var other := known() and number != wire()
	if number != wire():
		sorts = 0
	_room = number[0]
	_count = number[1]
	return other


## The host sends its full table to `peers`: the attempt this table belongs to. Only the report for the newest counts.
func sent_to(peers: Array) -> int:
	_attempts += 1
	for peer: int in peers:
		_building[peer] = _attempts
	return _attempts


## The host's own link is lost, it cannot hear a report any more: no wait for a table that is still being built runs out. The
## one that is sent on the host's return has its own time.
func host_lost() -> void:
	sent_to(_building.keys().filter(func(peer: int) -> bool: return not given_up(peer)))


## Whether `peer` still builds the newest full table it was sent.
func builds(peer: int) -> bool:
	return _building.has(peer)


## The wait for the table of `attempt` is over: until `peer` reports it, nothing that player still ends counts. False when it
## stands already or a newer one is on its way.
func give_up(peer: int, attempt: int) -> bool:
	if _building.get(peer) == attempt:
		_given_up[peer] = attempt
	return given_up(peer)


func given_up(peer: int) -> bool:
	return builds(peer) and _building[peer] == _given_up.get(peer)


## The link of `peer` is lost: a late report of it says nothing about the table it comes back to.
func lost(peer: int) -> void:
	_building.erase(peer)


## A guest reports that the table of `attempt` stands. False for an attempt that a newer one has overtaken.
func stands(peer: int, attempt: int) -> bool:
	return int(_building.get(peer, 0)) == attempt and _building.erase(peer)
