class_name TeamSides
extends RefCounted
## Pure team-side mapping for co-op tables (two human partners against the computer).


## Side for `owner_slot`: 0 for neutral; outside co-op the owner slot itself; in co-op 1 for
## every human partner and 2 for every computer seat.
static func side_for(owner_slot: int, coop: bool, ai_slots: Array) -> int:
	if owner_slot <= 0:
		return 0
	if not coop:
		return owner_slot
	for slot in ai_slots:
		if int(slot) == owner_slot:
			return 2
	return 1
