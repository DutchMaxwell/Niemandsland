class_name DeploymentRollOff
extends RefCounted
## The deployment roll-off as a visible, player-triggered step (core rules: each player rolls one die, the higher
## die wins, tied dice roll again; the winner picks a table edge, deploys first and takes round 1's first turn).
## Nothing is rolled until a player presses "Roll off". Online the HOST rolls for both players and sends the one
## result to every table; a guest's press only asks the host; every press after the result is ignored.

const CMD_REQUEST := "request_roll_off"   # guest -> host: a player pressed "Roll off"
const CMD_RESULT := "roll_off_result"     # host -> every guest: the one result

## The applied result, empty until rolled: {"p1": int, "p2": int, "ties": [[p1, p2], ...], "winner": 1 or 2}.
var result: Dictionary = {}

var _send: Callable      # (type: String, payload: Dictionary, target_peer: int) -> bool, the command channel
var _is_host: Callable   # () -> bool
var _apply: Callable     # (result: Dictionary) -> void: this table shows the dice, logs, takes the deployment order


func _init(send: Callable, is_host: Callable, apply: Callable) -> void:
	_send = send
	_is_host = is_host
	_apply = apply


## The roll-off on a stream the rules core seeds from `seed_value` (`NmlCore.roll_off_seeded`): the table hands a seed,
## never a generator, and the dice are the ones `rng.seed = seed_value` drew before. Returns {"a": first player's die,
## "b": second player's die, "ties": the tied pairs rolled before, "winner": 1 or 2, the core's}.
static func from_seed(seed_value: int) -> Dictionary:
	var r: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("roll_off_seeded", seed_value)
	var pairs := _pairs(r["attempts"])
	var last: Array = pairs.back()
	return {"a": last[0], "b": last[1], "ties": pairs.slice(0, pairs.size() - 1), "winner": int(r["winner"])}


## A fresh roll-off seed per game for the online/hotseat host: the wall clock (sub-second) and the engine's
## microsecond tick counter hashed together, so every roll-off draws new entropy (the engine's own reseed read the
## clock too).
static func mint_seed() -> int:
	return hash([Time.get_unix_time_from_system(), Time.get_ticks_usec()])


## The core's flat dice list [d1, d2, d1, d2, ...] as [[d1, d2], ...].
static func _pairs(flat: PackedInt64Array) -> Array:
	var pairs: Array = []
	for i in range(0, flat.size() - 1, 2):
		pairs.append([int(flat[i]), int(flat[i + 1])])
	return pairs


## The roll-off through the rules core (`NmlCore.roll_off`) on `rng`'s own stream: the same dice, in the same order,
## the table drew itself, and `rng` goes on after the last die. Returns {"attempts": [[d1, d2], ...], "winner": 1 or 2}.
## The arena's `SoloController.roll_off` comes here (it goes on drawing from the same game stream); the guided and the
## online roll-off hand a seed to `from_seed`, the core's `objectives::generate` rolls its own: no table code draws
## roll-off dice.
static func core_roll(rng: RandomNumberGenerator) -> Dictionary:
	var r: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("roll_off", rng.state)
	rng.state = int(r["state"])
	return {"attempts": _pairs(r["attempts"]), "winner": int(r["winner"])}


## Either player pressed "Roll off". The host rolls; a guest asks the host once; after the result it does nothing.
func press() -> void:
	if not result.is_empty():
		return
	if _is_host.call():
		_host_roll()
	else:
		_send.call(CMD_REQUEST, {}, 1)   # the host rolls once; a repeated request finds the result and is ignored


## A command from the wire: a guest's request reaches the host, the host's result reaches every guest.
func on_command(type: String, payload: Variant, from_peer: int) -> void:
	if type == CMD_REQUEST and _is_host.call() and result.is_empty():
		_host_roll()
	elif type == CMD_RESULT and from_peer == 1 and result.is_empty() and payload is Dictionary and _valid(payload) \
			and payload.get("ties") is Array:
		result = (payload as Dictionary).duplicate(true)
		_apply.call(result)


## A new deployment (a cleared table) rolls off again.
func reset() -> void:
	result = {}


func _host_roll() -> void:
	var r := from_seed(mint_seed())
	result = {"p1": r["a"], "p2": r["b"], "ties": r["ties"], "winner": r["winner"]}
	_send.call(CMD_RESULT, result, 0)
	_apply.call(result)


## The guest accepts the host's result only when its winner is the one the rules core names for those two dice
## (`NmlCore.roll_off_winner`: the higher die, 0 for a tie or a value that is no die result).
static func _valid(p: Dictionary) -> bool:
	var winner := int((ClassDB.instantiate("NmlCore") as Object).call("roll_off_winner", int(p.get("p1", 0)), int(p.get("p2", 0))))
	return winner != 0 and int(p.get("winner", 0)) == winner
