class_name DeploymentRollOff
extends RefCounted
## The deployment roll-off's rules-core door: each player rolls one die, the higher die wins, tied dice roll again;
## the winner picks a table edge, deploys first and takes round 1's first turn. The table hands a seed, never a
## generator, and reads the core's dice and winner. The relay half lives in DeploymentRollOffFlow.

const CMD_REQUEST := "request_roll_off"   # guest -> host: a player pressed to roll their own die
const CMD_DIE := "roll_off_die"           # host -> every guest: one revealed die (side 1 or 2)
const CMD_RESULT := "roll_off_result"     # host -> every guest: the final result (old guests ignore CMD_DIE)


## The roll-off on a stream the rules core seeds from `seed_value` (`NmlCore.roll_off_seeded`): the table hands a seed,
## never a generator, and the dice are the ones `rng.seed = seed_value` drew before. Returns {"a": first player's die,
## "b": second player's die, "ties": the tied pairs rolled before, "winner": 1 or 2, the core's, "pairs": every pair}.
static func from_seed(seed_value: int) -> Dictionary:
	var r: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("roll_off_seeded", seed_value)
	var pairs := _pairs(r["attempts"])
	var last: Array = pairs.back()
	return {"a": last[0], "b": last[1], "ties": pairs.slice(0, pairs.size() - 1), "winner": int(r["winner"]), "pairs": pairs}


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


## The guest accepts the host's result only when its winner is the one the rules core names for those two dice
## (`NmlCore.roll_off_winner`: the higher die, 0 for a tie or a value that is no die result).
static func _valid(p: Dictionary) -> bool:
	var winner := int((ClassDB.instantiate("NmlCore") as Object).call("roll_off_winner", int(p.get("p1", 0)), int(p.get("p2", 0))))
	return winner != 0 and int(p.get("winner", 0)) == winner
