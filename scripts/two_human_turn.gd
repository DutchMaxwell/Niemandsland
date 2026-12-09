class_name TwoHumanTurn
extends RefCounted
## Pure turn state for enforced alternation between two players (rules-automation plan 2.T1).
## One unit per side in turn; a side with no eligible unit is skipped and the other side keeps
## activating (the OPR TAIL); when neither side has an eligible unit the round is over; the side
## that did NOT take the round's last activation opens the next round (GF/AoF v3.5.1 "Rounds,
## Turns & Activations"). No scene access: the caller passes the eligible-unit counts as a
## Dictionary {slot: int}, read AFTER the activation being reported.

const NONE: int = -1

var slot_a: int = 1
var slot_b: int = 2
## The slot whose turn it is, or NONE before start_round() / after the round is over.
var side_on_turn: int = NONE

var _last_activator: int = NONE


func _init(p_slot_a: int = 1, p_slot_b: int = 2) -> void:
	slot_a = p_slot_a
	slot_b = p_slot_b


func other(slot: int) -> int:
	return slot_b if slot == slot_a else slot_a


## Begin a round. `opener` is the rules core's (`round_opener`, asked after the
## round-start arrivals): it already yields to the other side when it has no unit;
## NONE when the opener has no unit either.
func start_round(opener: int, eligible_counts: Dictionary) -> void:
	_last_activator = NONE
	side_on_turn = opener if _count(eligible_counts, opener) > 0 else NONE


## Only the side on turn may activate.
func can_activate(slot: int) -> bool:
	return side_on_turn != NONE and slot == side_on_turn


## Record that `slot` activated (counts are post-activation) and return the next side
## on turn, as the rules core names it (`next_on_turn`: the other side if it has units,
## else `slot` again (TAIL), else the round is over = NONE). A refused out-of-turn
## call changes nothing and returns the unchanged side on turn.
func after_activation(slot: int, eligible_counts: Dictionary) -> int:
	if not can_activate(slot):
		return side_on_turn
	_last_activator = slot
	var own := _count(eligible_counts, slot)
	var rest := _count(eligible_counts, other(slot))
	var next := int(ClassDB.instantiate("NmlCore").call("next_on_turn", slot, own, rest))
	side_on_turn = next if next != 0 else NONE
	return side_on_turn


## The slot that opens the next round: the one that did NOT take this round's last activation
## (NONE if nobody activated).
func next_round_opener() -> int:
	return NONE if _last_activator == NONE else other(_last_activator)


func _count(eligible_counts: Dictionary, slot: int) -> int:
	return int(eligible_counts.get(slot, 0))
