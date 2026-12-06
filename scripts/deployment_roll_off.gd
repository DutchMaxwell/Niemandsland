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
var _rng := RandomNumberGenerator.new()


func _init(send: Callable, is_host: Callable, apply: Callable) -> void:
	_send = send
	_is_host = is_host
	_apply = apply
	_rng.randomize()


## The roll itself, in the draw order the solo flow has always used: one die each, both again on a tie.
## Returns {"a": first player's die, "b": second player's die, "ties": the tied pairs rolled before}.
static func roll(rng: RandomNumberGenerator) -> Dictionary:
	var pairs: Array = core_roll(rng)["attempts"]
	if pairs.is_empty():
		return {"a": 2, "b": 1, "ties": []}   # no core, no dice: player 1 opens, as the core's own fallback does
	var last: Array = pairs.back()
	return {"a": last[0], "b": last[1], "ties": pairs.slice(0, pairs.size() - 1)}


## The roll-off through the rules core (`NmlCore.roll_off`) on `rng`'s own stream: the same dice, in the same order,
## the table drew itself, and `rng` goes on after the last die. Returns {"attempts": [[d1, d2], ...], "winner": 1 or 2}.
## The deployment roll-off (this one) and the arena's `SoloController.roll_off` come here. `ObjectiveLayout._roll_off`
## still draws its own: the objective layout must not move one byte when the core extension is absent (the dormant
## check). Without the core extension no die is drawn here and player 1 opens, with an error line.
static func core_roll(rng: RandomNumberGenerator) -> Dictionary:
	if not ClassDB.class_exists("NmlCore"):
		push_error("[ROLL-OFF] the NmlCore extension is absent - no roll-off dice drawn, player 1 opens")
		return {"attempts": [], "winner": 1}
	var r: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("roll_off", rng.state)
	rng.state = int(r["state"])
	var flat: PackedInt64Array = r["attempts"]
	var pairs: Array = []
	for i in range(0, flat.size() - 1, 2):
		pairs.append([int(flat[i]), int(flat[i + 1])])
	return {"attempts": pairs, "winner": int(r["winner"])}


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
	var r := roll(_rng)
	result = {"p1": r["a"], "p2": r["b"], "ties": r["ties"], "winner": 1 if r["a"] > r["b"] else 2}
	_send.call(CMD_RESULT, result, 0)
	_apply.call(result)


static func _valid(p: Dictionary) -> bool:
	var a := int(p.get("p1", 0))
	var b := int(p.get("p2", 0))
	return clampi(a, 1, 6) == a and clampi(b, 1, 6) == b and a != b and int(p.get("winner", 0)) == (1 if a > b else 2)
