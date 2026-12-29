class_name CasterGroupPick
extends RefCounted
## The Caster Group caster on the table. Only the owner's choice and the first cast die's lock are stored; while
## neither stands the core ranks the living carriers on the board as it is each time it is asked, so the card shows
## a suggested caster and nothing is written, sent or logged for it. The owner may preview, cancel and redesignate
## until the group's first cast die locks the bearer. The unit keeps its single token pool; only the cast origin and
## the visible aimable model move with the designation.



## The live slot of the living durable model `durable` in `u`, or -1 when it no longer stands.
static func slot_of(u: GameUnit, durable: int) -> int:
	if durable < 0:
		return -1
	var live := 0
	for m in u.models:
		if not m.is_alive or m.node == null:
			continue
		if int(m.model_index) == durable:
			return live
		live += 1
	return -1


## The durable `ModelInstance.model_index` of the living model in `slot` (the capture order), or -1 when none stands there.
static func model_at(u: GameUnit, slot: int) -> int:
	if slot < 0:
		return -1
	var live := 0
	for m in u.models:
		if not m.is_alive or m.node == null:
			continue
		if live == slot:
			return int(m.model_index)
		live += 1
	return -1


## The core's live slot for `u`'s stored Caster Group bearer, or -1 when no choice is stored or the model no longer stands.
static func bearer_slot(u: GameUnit) -> int:
	return slot_of(u, u.caster_group_bearer())
