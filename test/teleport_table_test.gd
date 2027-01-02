extends GdUnitTestSuite
## Teleport / Ethereal — the table-side PR 1 (design #816, docs/archive/plans/TELEPORT_DESIGN_2026-09-08.md).
## RED-GREEN without boxes: these tests are pushed FIRST (this commit) and must FAIL against a main
## that has no teleport seam; the handler commit turns them green.
## Covered (brief §6):
##   1. a Teleport bearer after an Advance can land within 3" but not at 3.5" (cap + candidate clamp);
##   2. after a Rush within 6";
##   3. Ethereal flat 6" regardless of band (keyed by the NAME, not its 0.0 bonus params);
##   4. a second reposition in the same activation is refused (latch);
##   5. a unit WITHOUT the name never repositions;
##   6. the recorder emits the landing centroid ({"used": true, "to": Vector2}).

const IN2M := 0.0254
const CONTROLLER := preload("res://scripts/solo/solo_controller.gd")


## A bare GameUnit with the given special-rule names — no map data (RulesRegistry answers from the
## unit's own rules when the system map is empty, the same read the band approximation uses).
## NOTE: an unknown game_system would normalize to the DEFAULT system ("gf"), whose mechanics map
## IS present and scopes Teleport to specific factions — so the bearer must carry a (system,
## faction) pair whose map actually resolves the Teleport name; a name-only read would violate the
## (system, faction, name) lookup invariant (rules fire only where the book fields them).
func _bearer(rule_names: Array, props: Dictionary = {}) -> GameUnit:
	var u := GameUnit.new()
	u.unit_properties = {"player_id": 1, "name": "Teleporter", "special_rules": rule_names,
		"game_system": "gf", "faction_folder": "daemons_of_change"}
	u.unit_properties.merge(props, true)
	return u


# --- 1. Advance cap: within 3", never 3.5" ---------------------------------------------------
func test_teleport_cap_advance_is_3_and_candidates_clamp_to_cap() -> void:
	assert_float(CoreActivation.rules_core().teleport_cap_in("Teleport", false)).is_equal(3.0)
	# An objective 3.5" beyond the post-move centre is a LAND AT 3"-TOWARD-IT candidate, never 3.5".
	var obj := Vector2(3.5, 0.0) * IN2M
	var cands: Array = CONTROLLER.teleport_candidates(Vector2.ZERO, 3.0 * IN2M, obj, true,
		Vector2.ZERO, false, Callable())
	var from: Vector2 = cands[0]
	for i in range(1, cands.size()):
		assert_float(from.distance_to(cands[i] as Vector2) / IN2M).is_less_equal(3.001)

func test_live_teleport_caps_the_cover_pick_without_spending_the_latch() -> void:
	var ctl: SoloController = auto_free(CONTROLLER.new())
	add_child(ctl)
	ctl.terrain_type_at = func(at: Vector3) -> int:
		return TerrainRules.TerrainType.FOREST if at.x > 0.02 else TerrainRules.TerrainType.NONE
	for row: Array in [
		["Teleport", AiDecision.Action.ADVANCE, 3.0],
		["Teleport", AiDecision.Action.CHARGE, 3.0],
		["Teleport", AiDecision.Action.RUSH, 6.0],
		["Ethereal", AiDecision.Action.ADVANCE, 6.0],
		["Ethereal", AiDecision.Action.RUSH, 6.0],
	]:
		var rule: String = row[0]
		var rush: bool = row[1] == AiDecision.Action.RUSH
		var u := _bearer([rule])
		if rule == "Ethereal":
			u.unit_properties.merge({"game_system": "aof", "faction_folder": "ghostly_undead"}, true)
		var mi := ModelInstance.new()
		mi.unit = u
		mi.is_alive = true
		mi.node = Node3D.new()
		add_child(mi.node)
		var start := Vector3(-0.02, 0, 0.12)
		mi.node.global_position = start
		u.models.append(mi)
		var origin := Vector2(start.x, start.z)
		var offset := Vector2.RIGHT * float(row[2]) * IN2M
		var decision := ctl.teleport_decision(u, row[1])
		assert_str(decision.rule).is_equal(rule)
		assert_bool(decision.used).is_true()
		assert_vector(decision.get("to", Vector2.INF)).is_equal_approx(origin + offset, Vector2.ONE * 0.000001)
		assert_bool(u.unit_properties.has("teleport_used_this_activation")).is_false()
		assert_vector(mi.node.global_position).is_equal(start)
		var mask := []
		for delta in [Vector2.ZERO, offset, offset + Vector2.RIGHT * 0.002 * IN2M]:
			mask.append(CoreActivation.rules_core().teleport_candidate_in_range(
					CoreActivation.rules_core().teleport_cap_in(rule, rush), origin, origin + delta))
		assert_array(mask).is_equal([false, true, false])
		mi.node.queue_free()


func test_teleport_cap_rush_is_6() -> void:
	assert_float(CoreActivation.rules_core().teleport_cap_in("Teleport", true)).is_equal(6.0)

# --- 3. Ethereal: flat 6" regardless of band --------------------------------------------------
func test_ethereal_cap_is_flat_6() -> void:
	assert_float(CoreActivation.rules_core().teleport_cap_in("Ethereal", false)).is_equal(6.0)
	assert_float(CoreActivation.rules_core().teleport_cap_in("Ethereal", true)).is_equal(6.0)

# --- 4. second reposition in the same activation is refused -----------------------------------
func test_latch_refuses_second_reposition() -> void:
	var u := _bearer(["Teleport"], {"teleport_used_this_activation": true})
	var ctl: SoloController = auto_free(CONTROLLER.new())
	var dec: Dictionary = ctl.teleport_decision(u, AiDecision.Action.ADVANCE)
	assert_bool(bool(dec.get("used", true))).is_false()
	assert_str(str(dec.get("why", ""))).contains("once per activation")

# --- 5. a unit WITHOUT the name never repositions ---------------------------------------------
func test_unit_without_name_never_repositions() -> void:
	var u := _bearer([])
	var ctl: SoloController = auto_free(CONTROLLER.new())
	var dec: Dictionary = ctl.teleport_decision(u, AiDecision.Action.ADVANCE)
	assert_bool(bool(dec.get("used", true))).is_false()
	assert_str(str(dec.get("rule", "x"))).is_empty()

# --- 6. the recorder emits the landing centroid -----------------------------------------------
func test_recorder_ledger_carries_teleport_block() -> void:
	var u := _bearer(["Teleport"], {"teleport_used_this_activation": true,
		"teleport_to": Vector2(0.42, -0.17)})
	var ledger := AiActRecorder._ledger_of(u)
	assert_that(ledger.has("teleport")).is_true()
	var t: Dictionary = ledger.get("teleport", {})
	assert_bool(bool(t.get("used", false))).is_true()
	assert_vector((t.get("to", Vector2.INF) as Vector2)).is_equal_approx(Vector2(0.42, -0.17), Vector2(0.0001, 0.0001))


# === A joined unit, each member by his own rule (rules epoch 249) ===

var _epoch := AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch


## A member of the computer's unit: one model per spot (inches), with `rule` from a book that knows it.
func _member(title: String, spots: Array, rule: String) -> GameUnit:
	var u := _bearer([rule] if not rule.is_empty() else [], {"name": title, "game_system": "aof",
		"faction_folder": "halflings" if rule == "Teleport" else "shadow_stalkers"})
	u.unit_id = title
	for at: Vector2 in spots:
		var m := ModelInstance.new()
		m.unit = u
		m.is_alive = true
		m.node = auto_free(Node3D.new())
		add_child(m.node)
		m.node.global_position = Vector3(at.x, 0.0, at.y) * IN2M
		u.models.append(m)
	return u


## What the computer decides for its Squad at 0 and -1.4 in (along z) with the Captain 1.4 in beside it, when everything beyond `cover_z`
## inches along z gives cover. {} entries of `rules` have no rule.
func _joined_decision(rules: Dictionary, mode: int, cover_z: float, epoch := AiActRecorder.EPOCH_JOINED_EXTRA_MOVES) -> Dictionary:
	AiActRecorder.rules_epoch = epoch
	var squad := _member("Squad", [Vector2(0, 0), Vector2(0, -1.4)], rules.get("Squad", ""))
	EquipmentDistributor.attach_hero_to_unit(_member("Captain", [Vector2(1.4, 0)], rules.get("Captain", "")), squad)
	var ctl: SoloController = auto_free(CONTROLLER.new())
	add_child(ctl)
	ctl.terrain_type_at = func(at: Vector3) -> int:
		return TerrainRules.TerrainType.FOREST if at.z > cover_z * IN2M else TerrainRules.TerrainType.NONE
	var out := ctl.teleport_decision(squad, mode).merged({"space": {"from": Vector2.INF}, "jump_in": 0.0, "together": false, "cover": false})
	if out.used:
		var by: Vector2 = out.to - out.space.from
		var ends := {}
		for m: ModelInstance in squad.get_alive_models_with_attached():
			if not out.space.has("who") or out.space.who.has(m.unit.unit_id):
				ends[m] = m.node.global_position + Vector3(by.x, 0.0, by.y)
		out["jump_in"] = by.length() / IN2M
		out["together"] = CoreActivation.unit_together_at(ctl, squad, ends)
		out["cover"] = out.to.y > cover_z * IN2M
	return out


## The computer asks each member for his own rule: who goes, from his own middle, and only where the unit still stands together. At his
## full 6 in the Captain would be alone.
func test_the_computer_sets_down_only_the_member_who_has_the_rule() -> void:
	var hero := _joined_decision({"Captain": "Ethereal"}, AiDecision.Action.ADVANCE, 1.0)
	assert_bool(hero.used).override_failure_message(str(hero.why)).is_true()
	assert_str(hero.rule).is_equal("Ethereal")
	assert_array(hero.space.get("who")).is_equal(["Captain"])
	assert_vector(hero.space.from).is_equal_approx(Vector2(1.4, 0) * IN2M, Vector2.ONE * 0.00001)
	assert_array([hero.together, hero.cover, hero.jump_in < 6.0]).override_failure_message(str(hero)).is_equal([true, true, true])
	var squad := _joined_decision({"Squad": "Ethereal"}, AiDecision.Action.ADVANCE, 0.7)
	assert_bool(squad.used).override_failure_message(str(squad.why)).is_true()
	assert_array(squad.space.get("who")).is_equal(["Squad"])
	assert_vector(squad.space.from).is_equal_approx(Vector2(0, -0.7) * IN2M, Vector2.ONE * 0.00001)
	assert_array([squad.together, squad.cover, squad.jump_in < 6.0]).override_failure_message(str(squad)).is_equal([true, true, true])


## Both have a rule: they go together, as far as the shorter reach. A unit that holds has no Teleport: then the Captain goes alone.
func test_the_computers_members_go_together_by_the_shorter_reach() -> void:
	var rules := {"Squad": "Teleport", "Captain": "Ethereal"}
	var both := _joined_decision(rules, AiDecision.Action.ADVANCE, 1.0)
	assert_bool(both.used).override_failure_message(str(both.why)).is_true()
	assert_str(both.rule).is_equal("Teleport")
	assert_array(both.space.get("who")).is_equal(["Squad", "Captain"])
	assert_array([both.together, both.cover]).is_equal([true, true])
	assert_float(both.jump_in).is_equal_approx(3.0, 0.001)
	var middles: Dictionary = both.space.get("middles", {})
	assert_dict(middles).contains_key_value("Squad", Vector2.ZERO)
	assert_vector(middles.get("Captain", Vector2.INF)).is_equal_approx(Vector2(1.4, 0.7) * IN2M, Vector2.ONE * 0.00001)
	var held := _joined_decision(rules, AiDecision.Action.HOLD, 1.0)
	assert_array(held.space.get("who")).is_equal(["Captain"])
	assert_str(held.rule).is_equal("Ethereal")


## Cover lies only where the Captain would stand alone: no landing. Before epoch 249 the unit is asked and placed as a whole.
func test_the_computer_leaves_nobody_alone_and_an_older_game_asks_the_unit() -> void:
	var far := _joined_decision({"Captain": "Ethereal"}, AiDecision.Action.ADVANCE, 2.6)
	assert_str(far.rule).is_equal("Ethereal")
	assert_bool(far.used).is_false()
	assert_str(far.why).contains("no legal landing")
	var before := AiActRecorder.EPOCH_JOINED_EXTRA_MOVES - 1
	assert_str(_joined_decision({"Captain": "Ethereal"}, AiDecision.Action.ADVANCE, 1.0, before).rule).is_empty()
	var old := _joined_decision({"Squad": "Ethereal"}, AiDecision.Action.ADVANCE, 1.0, before)
	assert_float(old.jump_in).is_equal_approx(6.0, 0.001)
	assert_array(old.space.keys()).contains_exactly_in_any_order(["t", "from", "radius", "walls", "discs"])


## Whoever left his transport has made his Advance: 3" are left, also where a Rush was declared (the ring asks with `exited`). The computer's
## exit is reported as an Advance, so it never has the 6" of a Rush.
func test_after_an_exit_nobody_has_the_reach_of_a_rush() -> void:
	var core := CoreActivation.rules_core()
	var epoch := AiActRecorder.rules_epoch
	assert_float(core.teleport_reach_in("Teleport", AiDecision.Action.RUSH, false, epoch)).is_equal(6.0)
	assert_float(core.teleport_reach_in("Teleport", AiDecision.Action.RUSH, true, epoch)).is_equal(3.0)
	var left: Dictionary = core.passenger_action(true, true, true, AiDecision.Action.ADVANCE)
	assert_float(core.teleport_reach_in("Teleport", int(left.action), false, epoch)).is_equal(3.0)
