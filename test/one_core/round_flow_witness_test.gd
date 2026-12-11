extends GdUnitTestSuite
## Round-flow parity witness: the table's round-flow decisions as they stood before the rules core took them (frozen
## below, copied verbatim from scripts/main.gd and scripts/two_human_turn.gd at 3b814c55c) against the doors the table
## asks now (`NmlCore.final_round`, `first_turn`, `marker_walks`, and TwoHumanTurn.start_round itself) over the whole
## case grid. 0 differences = the doors changed no outcome. The one known difference is outside the game: a DESTROYED
## mobile marker (the core keeps it still, the frozen table walked it); only destructible markers are ever destroyed
## (mission::apply_destroy_step) and the only mobile-marker mission (vip_escort) carries none, so it is counted apart.

const TT := preload("res://scripts/two_human_turn.gd")

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore")


# --- frozen table code (3b814c55c), verbatim apart from the function frames ------------------------------------------


## main.gd _solo_end_round / _hotseat_end_round: `if opr_army_manager.current_round >= _solo_total_rounds():`,
## _solo_run_both_ai_game: `if round_no >= _solo_total_rounds():`
## (and _solo_final_round_active: `opr_army_manager.current_round >= solo_controller.game_rounds`).
static func _frozen_game_ends(current_round: int, total: int) -> bool:
	return current_round >= total


## main.gd _solo_end_round, the AI-opens read after the round-start arrivals.
static func _frozen_ai_opens(core: Object, hf: bool, human_slot: int, ai_slot: int, human_has: bool, ai_has: bool) -> bool:
	var opener := int((core as Object).call("round_opener",
		human_slot if hf else ai_slot, human_has if hf else ai_has, ai_has if hf else human_has))
	return ai_has and opener == ai_slot


## main.gd _hotseat_start_round (the round_opener read) + two_human_turn.gd start_round.
static func _frozen_side_on_turn(core: Object, opener: int, counts: Dictionary) -> int:
	var t = TT.new(1, 2)
	opener = int((core as Object).call("round_opener", opener,
		int(counts.get(opener, 0)) > 0, int(counts.get(t.other(opener), 0)) > 0))
	return opener if int(counts.get(opener, 0)) > 0 else TT.NONE


## main.gd _solo_mobile_marker_round_start: the markers that walk.
static func _frozen_marker_walks(markers: Array, owners: Array, roles: Dictionary) -> Array:
	var out: Array = []
	if not roles.has("defender"):
		return out
	var defender := int(roles["defender"])
	for i in range(markers.size()):
		var mk: Dictionary = markers[i]
		var edge := int(mk.get("deploy_edge", 0))
		if not bool(mk.get("mobile", false)) or edge == 0 or i >= owners.size() or int(owners[i]) != defender:
			continue
		out.append(i)
	return out


# --- the table now ----------------------------------------------------------------------------------------------------


## main.gd _solo_mobile_marker_round_start as it asks the core now (same guard, same packing).
func _door_marker_walks(markers: Array, owners: Array, roles: Dictionary) -> Array:
	var out: Array = []
	if not roles.has("defender"):
		return out
	var attacker := int(roles.get("attacker", 0))
	for i in range(markers.size()):
		var mk: Dictionary = markers[i]
		var edge := int(mk.get("deploy_edge", 0))
		if i >= owners.size() or not bool(_core.call("marker_walks", bool(mk.get("mobile", false)),
				bool(mk.get("destroyed", false)), edge, int(owners[i]), attacker)):
			continue
		out.append(i)
	return out


func test_the_round_flow_doors_change_no_outcome() -> void:
	var cases := 0
	var diffs: Array = []
	for r in range(0, 13):
		for total in range(0, 13):
			cases += 1
			if _frozen_game_ends(r, total) != bool(_core.call("final_round", r, total)):
				diffs.append("game end r%d/%d" % [r, total])
	for slots in [[1, 2], [2, 1]]:
		for hf in [false, true]:
			for human_has in [false, true]:
				for ai_has in [false, true]:
					cases += 1
					var first := int(_core.call("first_turn", slots[0] if hf else slots[1],
						human_has if hf else ai_has, ai_has if hf else human_has))
					if _frozen_ai_opens(_core, hf, slots[0], slots[1], human_has, ai_has) != (first == slots[1]):
						diffs.append("ai opens %s hf=%s %s/%s" % [slots, hf, human_has, ai_has])
	for opener in [1, 2]:
		for c1 in [0, 1, 2]:
			for c2 in [0, 1, 2]:
				cases += 1
				var counts := {1: c1, 2: c2}
				var t = TT.new(1, 2)
				t.start_round(opener, counts)
				if _frozen_side_on_turn(_core, opener, counts) != t.side_on_turn:
					diffs.append("side on turn opener %d counts %s" % [opener, counts])
	var unreachable := 0
	for roles in [{}, {"attacker": 1, "defender": 2}, {"attacker": 2, "defender": 1}]:
		for mobile in [null, false, true]:
			for edge in [null, -1, 1]:
				for destroyed in [null, false, true]:
					for owner in [0, 1, 2]:
						var mk := {}
						if mobile != null:
							mk["mobile"] = mobile
						if edge != null:
							mk["deploy_edge"] = edge
						if destroyed != null:
							mk["destroyed"] = destroyed
						var markers := [mk, {"mobile": true, "deploy_edge": 1}]   # the second has no owner entry
						var same: bool = _frozen_marker_walks(markers, [owner], roles) == _door_marker_walks(markers, [owner], roles)
						if destroyed == true:
							unreachable += 0 if same else 1
							continue
						cases += 1
						if not same:
							diffs.append("marker %s owner %d roles %s" % [mk, owner, roles])
	print("ROUND_FLOW_WITNESS cases %d diffs %d unreachable_destroyed_diffs %d" % [cases, diffs.size(), unreachable])
	assert_array(diffs).override_failure_message("the doors changed an outcome: %s" % [diffs]).is_empty()
	assert_int(unreachable).override_failure_message("the destroyed-marker difference moved").is_equal(4)
