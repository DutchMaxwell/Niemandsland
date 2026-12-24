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


## Begin a round. `opener` = the side that finished activating first last round. The side
## on turn is the rules core's `first_turn`, asked after the round-start arrivals: the
## opener, the other side when the opener has no unit, NONE when neither side has one.
func start_round(opener: int, eligible_counts: Dictionary) -> void:
	_last_activator = NONE
	name_side(opener, eligible_counts)


## The core's `first_turn` alone: who took the round's last activation so far stays known.
func name_side(opener: int, eligible_counts: Dictionary) -> void:
	var has_opener := _count(eligible_counts, opener) > 0
	var has_other := _count(eligible_counts, other(opener)) > 0
	var core: Object = ClassDB.instantiate("NmlCore")
	var first := int(core.call("first_turn", opener, has_opener, has_other))
	side_on_turn = first if first != 0 else NONE


## Only the side on turn may activate.
func can_activate(slot: int) -> bool:
	return side_on_turn != NONE and slot == side_on_turn


## Record that `slot` activated (counts are post-activation); the next side on turn is the
## rules core's `next_on_turn` (other side, else `slot` again = TAIL, else NONE = round
## over). A refused out-of-turn call changes nothing and returns the side on turn.
func after_activation(slot: int, eligible_counts: Dictionary) -> int:
	if not can_activate(slot):
		return side_on_turn
	_last_activator = slot
	var own := _count(eligible_counts, slot)
	var rest := _count(eligible_counts, other(slot))
	var next := int(ClassDB.instantiate("NmlCore").call("next_on_turn", slot, own, rest))
	side_on_turn = next if next != 0 else NONE
	return side_on_turn


## `slot` activated on a table played by hand. Nobody is on turn there, but the next round still
## needs to know who acted last.
func note_activation(slot: int) -> void:
	_last_activator = slot


## The slot that opens the next round: the one that did NOT take this round's last activation
## (NONE if nobody activated).
func next_round_opener() -> int:
	return NONE if _last_activator == NONE else other(_last_activator)


## What a save file keeps: [the side on turn, the side that activated last].
func to_save() -> Array:
	return [side_on_turn, _last_activator]


func from_save(saved: Array) -> void:
	side_on_turn = int(saved[0])
	_last_activator = int(saved[1])


func _count(eligible_counts: Dictionary, slot: int) -> int:
	return int(eligible_counts.get(slot, 0))
