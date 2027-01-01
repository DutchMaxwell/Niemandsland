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


## What the log calls a side of a co-op table: the computer by its name, the partners as the side of whoever reads it.
static func word(side: int) -> String:
	return "NACHTMAHR" if side == 2 else "your side"


## A mission line of the rules core ("P1 3 - P2 1", "of P2 DESTROYED by P1", "player 2 rolls cell 4") with the words of a co-op table.
static func in_words(line: String, coop: bool) -> String:
	for side: int in [1, 2] if coop else []:
		line = line.replace("P%d " % side, word(side) + " ").replace("player %d " % side, word(side) + " ")
	return line
