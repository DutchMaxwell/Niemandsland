class_name DeploymentRollOffFlow
extends RefCounted
## The deployment roll-off relay: each player rolls their OWN single die in turn. Online the host still draws every
## number from the rules core and sends each die to all tables as it is rolled, then the final result; a guest's
## press only asks the host for its own die. A command from a newer table (the per-die step) or a stray frame is
## ignored, so an old guest still applies the final result and never hangs.

## The applied result, empty until the deciding pair is rolled: {"p1": int, "p2": int, "ties": [[p1, p2], ...], "winner": 1 or 2}.
var result: Dictionary = {}
## The dice revealed so far, in order: [{"side": 1 or 2, "die": int}, ...].
var shown: Array = []

var _send: Callable      # (type: String, payload: Dictionary, target_peer: int) -> bool, the command channel
var _is_host: Callable   # () -> bool
var _apply: Callable     # (result: Dictionary) -> void: this table finishes the roll-off with the deciding pair
var _reveal: Callable    # (side: int, die: int, tie: bool) -> void: one die is shown on this table
var _my_slot: Callable   # () -> int: this table's side (1 or 2), 0 = shared hot-seat screen

var _roll_pairs: Array = []     # host: every pair the core drew, in order (ties first, then the deciding pair)
var _final_winner: int = 0      # the core's winner after the whole seeded stream (its cap fallback included)
var _seed_override: int = 0
var _has_seed_override: bool = false
var _next_side: int = 1
var _next_pair: int = 0
var _pair_dice: Array = [0, 0]
var _ties: Array = []
var _late: Variant = null   # what the host sent while this guest builds the table ([type, payload] each), null = not building


func _init(send: Callable, is_host: Callable, apply: Callable, reveal: Callable = Callable(),
		my_slot: Callable = Callable()) -> void:
	_send = send
	_is_host = is_host
	_apply = apply
	_reveal = reveal
	_my_slot = my_slot


## Test seam: the next host roll-off draws from this seed instead of minting one.
func seed_with(seed_value: int) -> void:
	_seed_override = seed_value
	_has_seed_override = true


## Whose die is next (1 or 2), or 0 once the deciding pair has finished.
func next_side() -> int:
	return 0 if not result.is_empty() else _next_side


## A player pressed for their own die. Online a guest asks the host; the host rolls one die for the side whose
## turn it is (in hot-seat one shared button presses for whichever player is next). After the result it does nothing.
func press() -> void:
	if not result.is_empty():
		return
	var side := _own_side()
	if _is_host.call():
		_host_press(_next_side if side == 0 else side)
	elif side == 0 or side == _next_side:
		_send.call(DeploymentRollOff.CMD_REQUEST, {"side": side if side != 0 else _next_side}, 1)


## A command from the wire: a guest's request reaches the host, each die and the final result reach every guest.
func on_command(type: String, payload: Variant, from_peer: int) -> void:
	if _late is Array and from_peer == 1 and not _is_host.call():
		(_late as Array).append([type, payload])
		return
	if type == DeploymentRollOff.CMD_REQUEST:
		if _is_host.call() and result.is_empty():
			_on_request(payload)
		return
	if type == DeploymentRollOff.CMD_DIE:
		if from_peer == 1 and not _is_host.call():
			_guest_die(payload)
		return
	if type == DeploymentRollOff.CMD_RESULT:
		if from_peer == 1 and result.is_empty() and payload is Dictionary and DeploymentRollOff._valid(payload) \
				and payload.get("ties") is Array:
			result = (payload as Dictionary).duplicate(true)
			_backfill(result)
			_apply.call(result)
		return
	# An unknown command (a newer peer's step, or a stray frame) is ignored: a later CMD_RESULT still applies.


## A new deployment (a cleared table) rolls off again.
func reset() -> void:
	result = {}
	shown.clear()
	_roll_pairs = []
	_final_winner = 0
	_next_side = 1
	_next_pair = 0
	_pair_dice = [0, 0]
	_ties = []


## A loaded file brings the finished roll-off back (a file knows no whole numbers); nothing is thrown or logged again.
func restore(saved: Dictionary) -> bool:
	if not DeploymentRollOff._valid(saved) or not (saved.get("ties") is Array) \
			or not (saved["ties"] as Array).all(func(t: Variant) -> bool: return t is Array and t.size() == 2):
		return false
	result = {"p1": int(saved["p1"]), "p2": int(saved["p2"]), "winner": int(saved["winner"]),
		"ties": (saved["ties"] as Array).map(func(t: Array) -> Array: return [int(t[0]), int(t[1])])}
	shown = _events_of(result)
	return true


## A guest begins to build the host's table: a die thrown meanwhile waits for the dice before it.
func hold() -> void:
	_late = []


## The waiting table expired. None of its later dice belong to the current game.
func discard_hold() -> void:
	_late = null


## The table stands: its finished roll-off or the dice so far first, then what came in since `hold`.
func take(res: Variant, dice: Array) -> void:
	var late: Array = _late if _late is Array else []
	_late = null
	on_command(DeploymentRollOff.CMD_RESULT, res, 1)
	_take_dice(dice)
	for frame: Array in late:
		on_command(frame[0], frame[1], 1)


## A guest takes the dice the host has thrown so far, so a roll-off half done goes on with the right side.
func _take_dice(dice: Array) -> void:
	if not result.is_empty() or shown.size() >= dice.size():
		return
	reset()
	for i in dice.size():
		var side := int(dice[i]["side"])
		_guest_die({"side": side, "die": dice[i]["die"], "tie": side == 2 and int(dice[i]["die"]) == int(dice[i - 1]["die"])})


func _own_side() -> int:
	if _my_slot.is_valid():
		var slot := int(_my_slot.call())
		if slot == 0 or slot == 1 or slot == 2:
			return slot
	return 1 if _is_host.call() else 2


func _on_request(payload: Variant) -> void:
	if payload is Dictionary and (payload as Dictionary).has("side"):
		var side := int((payload as Dictionary).get("side", 0))
		if side != _own_side():
			_host_press(side)
		return
	# An older guest presses once for the whole roll-off and cannot press per die: finish it for it.
	if _roll_pairs.is_empty():
		_host_roll()
	var guard := 0
	while result.is_empty() and guard < 256:
		_host_reveal_next()
		guard += 1


func _host_press(side: int) -> void:
	if not result.is_empty():
		return
	if _roll_pairs.is_empty():
		_host_roll()
	if side != _next_side:
		return
	_host_reveal_next()


func _host_roll() -> void:
	var seed_value: int = _seed_override if _has_seed_override else DeploymentRollOff.mint_seed()
	var r := DeploymentRollOff.from_seed(seed_value)
	_roll_pairs = (r["pairs"] as Array).duplicate(true)
	_final_winner = int(r["winner"])
	_next_side = 1
	_next_pair = 0
	_pair_dice = [0, 0]
	_ties = []


func _host_reveal_next() -> void:
	if not result.is_empty() or _next_pair >= _roll_pairs.size():
		return
	var side := _next_side
	var pair_index := _next_pair
	var pair: Array = _roll_pairs[pair_index]
	var die := int(pair[side - 1])
	var tie := false
	var winner := 0
	if side == 1:
		_pair_dice[0] = die
		_next_side = 2
	else:
		_pair_dice[1] = die
		var out := DeploymentRollOffTable.outcome(_roll_pairs, _final_winner, pair_index)
		tie = bool(out["tie"])
		winner = int(out["winner"])
		if tie:
			_ties.append([int(_pair_dice[0]), die])
			_next_pair = pair_index + 1
			_next_side = 1
	_send.call(DeploymentRollOff.CMD_DIE, {"side": side, "die": die, "pair": pair_index, "tie": tie}, 0)
	_show_die(side, die, tie)
	if side == 2 and not tie:
		var res := {"p1": int(_pair_dice[0]), "p2": die, "ties": _ties.duplicate(true), "winner": winner}
		result = res
		_send.call(DeploymentRollOff.CMD_RESULT, res, 0)
		_apply.call(res)


func _guest_die(payload: Variant) -> void:
	if not result.is_empty() or not (payload is Dictionary):
		return
	var p: Dictionary = payload
	var side := int(p.get("side", 0))
	var die := int(p.get("die", 0))
	if (side != 1 and side != 2) or die < 1 or die > 6 or side != _next_side:
		return
	var tie := false
	if side == 1:
		_pair_dice[0] = die
		_next_side = 2
	else:
		_pair_dice[1] = die
		tie = bool(p.get("tie", false))
		if tie:
			_ties.append([int(_pair_dice[0]), die])
			_next_pair += 1
			_next_side = 1
	_show_die(side, die, tie)


func _show_die(side: int, die: int, tie: bool) -> void:
	shown.append({"side": side, "die": die})
	if _reveal.is_valid():
		_reveal.call(side, die, tie)


## A guest that only got the final result (an older host, or a state push) still shows and logs every die in order.
func _backfill(res: Dictionary) -> void:
	var events := _events_of(res)
	if shown.size() == events.size():
		return
	var start := 0
	for i in range(mini(shown.size(), events.size())):
		if int(shown[i]["side"]) != int(events[i]["side"]) or int(shown[i]["die"]) != int(events[i]["die"]):
			shown.clear()
			start = 0
			break
		start = i + 1
	if start < shown.size():
		shown.clear()
		start = 0
	for i in range(start, events.size()):
		var e: Dictionary = events[i]
		_show_die(int(e["side"]), int(e["die"]), bool(e["tie"]))


static func _events_of(res: Dictionary) -> Array:
	var events: Array = []
	var ties: Variant = res.get("ties", [])
	if ties is Array:
		for pair in ties:
			if pair is Array and (pair as Array).size() >= 2:
				events.append({"side": 1, "die": int(pair[0]), "tie": false})
				events.append({"side": 2, "die": int(pair[1]), "tie": true})
	events.append({"side": 1, "die": int(res.get("p1", 0)), "tie": false})
	events.append({"side": 2, "die": int(res.get("p2", 0)), "tie": false})
	return events
