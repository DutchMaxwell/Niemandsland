class_name DeploymentRollOffTable
extends RefCounted
## The table's own side of the hand-placed roll-off: shows and logs each die the wire reveals, applies the deciding
## pair and reads this table's side from the network seam defensively (a FakeNet without a slot call, or an
## out-of-tree manager with a null multiplayer, must not crash the phase UI).

var _is_host: Callable     # () -> bool
var _show_faces: Callable  # (faces: Array, purpose: String) -> void
var _log_rule: Callable    # (text: String, is_ai: bool) -> void
var _cite: Callable        # () -> String
var _mark_first: Callable  # (side: int) -> void
var _refresh: Callable     # () -> void
var _face1: int = 0        # player 1's die of the pair being rolled


func _init(is_host: Callable, show_faces: Callable, log_rule: Callable, cite: Callable,
		mark_first: Callable, refresh: Callable) -> void:
	_is_host = is_host
	_show_faces = show_faces
	_log_rule = log_rule
	_cite = cite
	_mark_first = mark_first
	_refresh = refresh


## A new deployment clears the tray's first die.
func reset() -> void:
	_face1 = 0


## One die of the roll-off landed: one battle-log line (the host writes it; it reaches the guests over the log
## sync), its face in the tray (player 1's single die, then both dice once player 2 rolls) and the next turn.
func die_rolled(side: int, die: int, tie: bool) -> void:
	if _is_host.call():
		_log_rule.call("Deployment roll-off: Player %d rolls a %d." % [side, die], side == 2)
	if side == 1:
		_face1 = die
	var faces: Array = [die] if side == 1 else ([_face1, die] if _face1 > 0 else [die])
	var purpose := "Roll-off: Player %d rolls a %d%s" % [side, die, " (tie, roll again)" if tie else ""]
	_show_faces.call(faces, purpose)
	_refresh.call()


## One table finishes the roll-off: the winner deploys first (the order warning of a hand-placed table counts
## from it) and the host writes the winner's battle-log line after the per-die lines.
func result_applied(res: Dictionary) -> void:
	_mark_first.call(int(res["winner"]))
	_face1 = int(res["p1"])
	if _is_host.call():
		var winner := int(res["winner"])
		var winner_roll := int(res["p1"]) if winner == 1 else int(res["p2"])
		var loser_roll := int(res["p2"]) if winner == 1 else int(res["p1"])
		_log_rule.call("Deployment roll-off: P%d wins %d to %d. It picks a table edge and deploys first (%s)" % [
			winner, winner_roll, loser_roll, _cite.call()], false)
	_refresh.call()


## The core's roll-off winner for one pair of dice (`NmlCore.roll_off_winner`): 1 or 2, 0 for a tie.
static func winner_of(a: int, b: int) -> int:
	return int((ClassDB.instantiate("NmlCore") as Object).call("roll_off_winner", a, b))


## The pair at `attempt` the core drew for a seeded roll-off: "a", "b", whether it ties (only before the core's
## last pair) and the winner (the core fallback on a tie at the 100-pair cap, as both online and solo use).
static func outcome(pairs: Array, fallback: int, attempt: int) -> Dictionary:
	if pairs.is_empty():
		return {"a": 0, "b": 0, "winner": fallback, "tie": false, "attempt": 0}
	var at := clampi(attempt, 0, pairs.size() - 1)
	var pair: Array = pairs[at]
	var a := int(pair[0])
	var b := int(pair[1])
	var raw := winner_of(a, b)
	var last := at >= pairs.size() - 1
	return {"a": a, "b": b, "winner": fallback if raw == 0 and last else raw,
		"tie": raw == 0 and not last, "attempt": at}


## This table's side in the roll-off: 1 or 2 online, 0 on the shared hot-seat screen (one button for both players).
static func my_slot(net: Node) -> int:
	if net == null or not net.has_method("is_multiplayer_active") or not net.is_multiplayer_active():
		return 0
	var slot := 0
	if net.has_method("get_my_player_slot"):
		slot = int(net.get_my_player_slot())
	if slot == 1 or slot == 2:
		return slot
	return 1 if net.get("is_host") == true else 2
