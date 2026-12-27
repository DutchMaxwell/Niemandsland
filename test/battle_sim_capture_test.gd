extends GdUnitTestSuite
## BattleSim.capture — phase-1 planner substrate, step 1. The snapshot must
## (a) map the dynamic game state faithfully (alive models only, wounds, flags,
## objective owners) and (b) be a COPY: editing it never touches the scene, and
## later scene changes never leak into an already-taken snapshot.

const IN2M := 0.0254


func _unit(pid: int, positions: Array, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": []}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func _army(units: Array) -> OPRArmyManager:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var gu := {}
	for u in units:
		gu[(u as GameUnit).unit_id] = u
	army.game_units = gu
	return army


func test_capture_maps_units_flags_and_objectives() -> void:
	var grunts := _unit(2, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "Grunts")
	grunts.models[1].is_alive = false          # dead models never enter the snapshot
	grunts.models[2].wounds_current = 3
	grunts.is_shaken = true
	grunts.is_activated = true
	var tank := _unit(1, [Vector3(10.0 * IN2M, 0, 0)], "Tank")
	tank.casts_current = 2
	var objs := [Vector3(5.0 * IN2M, 0, 0), Vector3(15.0 * IN2M, 0, 0)]
	var owners := [0, 1]
	var state := BattleSim.capture(_army([grunts, tank]),
		func() -> Array: return objs, func(i: int) -> int: return owners[i], 2, 4)
	assert_int(state["round"]).is_equal(2)
	var g: Dictionary = state["units"]["Grunts"]
	assert_int(g["alive"]).is_equal(2)
	assert_that(g["positions"][1]).is_equal(Vector3(2.0 * IN2M, 0, 0))
	assert_int(g["wounds"][1]).is_equal(3)
	assert_bool(g["shaken"]).is_true()
	assert_bool(g["activated"]).is_true()
	assert_object(g["unit"]).is_same(grunts)
	var t: Dictionary = state["units"]["Tank"]
	assert_int(t["player"]).is_equal(1)
	assert_int(t["casts"]).is_equal(2)
	assert_that((state["objectives"][1] as Dictionary)["owner"]).is_equal(1)


## Gap 18a: capture stamps the Banner morale bonus once, so the rollout's morale never
## has to ask the rules registry again. Plain units stamp 0.
func test_capture_stamps_the_morale_bonus() -> void:
	var plain := _unit(1, [Vector3.ZERO], "Plain")
	var bearer := _unit(2, [Vector3(10.0 * IN2M, 0, 0)], "Bearer")
	bearer.unit_properties["special_rules"] = ["Banner"]
	var state := BattleSim.capture(_army([plain, bearer]))
	var b: Dictionary = state["units"]["Bearer"]
	assert_bool(b.has("morale_bonus")).is_true()
	assert_int(int(b.get("morale_bonus", 0))).is_equal(1)
	assert_int(int((state["units"]["Plain"] as Dictionary).get("morale_bonus", -1))).is_equal(0)


## T1: cover_of stamps per-unit in_cover at capture time; no callable keeps
## the pre-T1 default (false) byte-identically.
func test_capture_stamps_in_cover_via_cover_of() -> void:
	var grunts := _unit(1, [Vector3.ZERO], "Grunts")
	var tank := _unit(2, [Vector3(10.0 * IN2M, 0, 0)], "Tank")
	var army := _army([grunts, tank])
	var state := BattleSim.capture(army, Callable(), Callable(), 1, 4,
		func(u: GameUnit) -> bool: return u.unit_id == "Grunts")
	assert_bool((state["units"]["Grunts"] as Dictionary)["in_cover"]).is_true()
	assert_bool((state["units"]["Tank"] as Dictionary)["in_cover"]).is_false()
	assert_bool((BattleSim.capture(army)["units"]["Grunts"] as Dictionary)["in_cover"]).is_false()


## T2: los_of stamps a capture-time enemy-pair matrix; allies never appear in
## it; no callable leaves the key out entirely (= all-true, pre-T2 behaviour).
func test_capture_stamps_enemy_los_matrix() -> void:
	var a := _unit(1, [Vector3.ZERO], "A")
	var b := _unit(2, [Vector3(10.0 * IN2M, 0, 0)], "B")
	var c := _unit(2, [Vector3(20.0 * IN2M, 0, 0)], "C")
	var army := _army([a, b, c])
	var state := BattleSim.capture(army, Callable(), Callable(), 1, 4, Callable(),
		func(_u: GameUnit, t: GameUnit) -> bool: return t.unit_id != "C")
	assert_that((state["units"]["A"] as Dictionary)["los"]).is_equal({"B": true, "C": false})
	assert_that((state["units"]["B"] as Dictionary)["los"]).is_equal({"A": true})
	assert_bool((BattleSim.capture(army)["units"]["A"] as Dictionary).has("los")).is_false()


func test_snapshot_is_a_copy_in_both_directions() -> void:
	var grunts := _unit(2, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0)], "Grunts")
	var army := _army([grunts])
	var state := BattleSim.capture(army)
	var g: Dictionary = state["units"]["Grunts"]
	g["positions"][0] = Vector3(99, 0, 0)      # rollout edits...
	g["wounds"][0] = 7
	assert_that(grunts.models[0].node.global_position).is_equal(Vector3.ZERO)
	assert_int(grunts.models[0].wounds_current).is_equal(1)
	grunts.models[1].is_alive = false          # ...and later scene changes
	assert_int(int((BattleSim.capture(army)["units"]["Grunts"] as Dictionary)["alive"])).is_equal(1)
	assert_int(g["alive"]).is_equal(2)


func test_capture_marks_reserve_units_dormant() -> void:
	# Arrivals wave S1: a unit still on the tray (ambush_reserve) must enter the
	# snapshot DORMANT — zero table presence (alive=0, no positions, so every
	# existing dead-unit guard excludes it from eligibility/targeting/scoring)
	# while its strength survives in dormant_* for the later arrival step.
	var amb := _unit(2, [Vector3(30.0 * IN2M, 0, 0)], "Ambushers")
	amb.unit_properties["ambush_reserve"] = true   # tray node position must NOT leak
	var tank := _unit(1, [Vector3.ZERO], "Tank")
	var state := BattleSim.capture(_army([amb, tank]),
		func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	var a: Dictionary = state["units"]["Ambushers"]
	assert_bool(a.get("dormant", false)).is_true()
	assert_int(a["alive"]).is_equal(0)
	assert_array(a["positions"]).is_empty()
	assert_int(a["dormant_models"]).is_equal(1)
	assert_int(a["earliest_arrival_round"]).is_equal(2)
	var t: Dictionary = state["units"]["Tank"]
	assert_bool(t.get("dormant", false)).is_false()
	assert_int(t["alive"]).is_equal(1)


## D7 (M2): the snapshot's arrival round is the window the rules core opens, not "2 unless Rapid Ambush". Ambush
## Re-Deployment (army books 3.6): "deploy it as if it had Ambush at the beginning of the next round" - its return
## date; a mission reserve arrives in the round its roll succeeded and has no date before that roll.
func test_capture_writes_the_true_arrival_round() -> void:
	var back := _unit(2, [Vector3(30.0 * IN2M, 0, 0)], "Back")
	back.unit_properties.merge({"ambush_reserve": true, "ambush_return_round": 4}, true)
	var rolled := _unit(2, [Vector3(32.0 * IN2M, 0, 0)], "Rolled")
	rolled.unit_properties.merge({"ambush_reserve": true, "mission_reserve": true, "mission_arrival_round": 3}, true)
	var waiting := _unit(2, [Vector3(34.0 * IN2M, 0, 0)], "Waiting")
	waiting.unit_properties.merge({"ambush_reserve": true, "mission_reserve": true}, true)
	var units: Dictionary = BattleSim.capture(_army([back, rolled, waiting, _unit(1, [Vector3.ZERO], "Tank")]),
		func() -> Array: return [], func(_i: int) -> int: return 0, 3, 4)["units"]
	assert_int(int(units["Back"]["earliest_arrival_round"])) \
		.override_failure_message("a Re-Deployment unit returns in round 4, its return date").is_equal(4)
	assert_int(int(units["Rolled"]["earliest_arrival_round"])).is_equal(3)
	assert_int(int(units["Waiting"]["earliest_arrival_round"])) \
		.override_failure_message("no winning roll yet: no arrival date").is_equal(-1)


func _opr_source(selection_id: String, join_to_unit: String) -> OPRApiClient.OPRUnit:
	var opr := OPRApiClient.OPRUnit.new()
	opr.selection_id = selection_id
	opr.join_to_unit = join_to_unit
	return opr


## NML-1081: an imported/AI army never calls EquipmentDistributor.attach_hero_to_unit
## (MP-only), so runtime attached/attached_to are always empty — capture must fall back
## to the list's join_to_unit/selectionId. Hero captured BEFORE its host on purpose.
func test_capture_links_a_joined_hero_by_join_to_unit_when_runtime_attachment_is_empty() -> void:
	var hero := _unit(1, [Vector3(1.0 * IN2M, 0, 0)], "Hero")
	hero.source_type = "opr"
	hero.source_data = _opr_source("HeroSel", "H1")
	var host := _unit(1, [Vector3.ZERO], "Host")
	host.source_type = "opr"
	host.source_data = _opr_source("H1", "")
	var control := _unit(1, [Vector3(2.0 * IN2M, 0, 0)], "Control")
	control.source_type = "opr"
	control.source_data = _opr_source("C1", "")
	var state := BattleSim.capture(_army([hero, host, control]))
	var h: Dictionary = state["units"]["Hero"]
	assert_str(str(h["attached_to"])).is_equal("Host")
	var o: Dictionary = state["units"]["Host"]
	assert_array(o["attached"]).is_equal(["Hero"])
	var c: Dictionary = state["units"]["Control"]
	assert_str(str(c["attached_to"])).is_equal("")
	assert_array(c["attached"]).is_equal([])


## NML-1073 M2-5: state_to_plain(state, false) -> state_from_plain is a ROUND
## TRIP on every dynamic field, and it puts the LIVE GameUnit back on
## su["unit"] — the leaf decision record reaches the unit through that ref
## (AiMissionEval.features :530), so a plain leaf on its own cannot serve.
func test_state_from_plain_round_trips_the_dynamic_layer() -> void:
	var grunts := _unit(2, [Vector3.ZERO, Vector3(2.0 * IN2M, 0, 0)], "Grunts")
	grunts.models[1].wounds_current = 2
	grunts.is_shaken = true
	grunts.casts_current = 1
	var tank := _unit(1, [Vector3(10.0 * IN2M, 0, 0)], "Tank")
	var army := _army([grunts, tank])
	var objs := [Vector3(5.0 * IN2M, 0, 0)]
	var state := BattleSim.capture(army, func() -> Array: return objs,
		func(_i: int) -> int: return 1, 2, 4)
	var back := CoreResolve.state_from_plain(BattleSim.state_to_plain(state, false), army)
	assert_int(int(back["round"])).is_equal(int(state["round"]))
	assert_int(int(back["rounds_total"])).is_equal(int(state["rounds_total"]))
	assert_str(str(back["scoring"])).is_equal(str(state["scoring"]))
	assert_that((back["objectives"][0] as Dictionary)["pos"]).is_equal(objs[0])
	assert_int(int((back["objectives"][0] as Dictionary)["owner"])).is_equal(1)
	assert_int((back["units"] as Dictionary).size()).is_equal((state["units"] as Dictionary).size())
	for k in state["units"]:
		var src: Dictionary = state["units"][k]
		var dst: Dictionary = back["units"][k]
		assert_object(dst["unit"]).is_same(src["unit"])
		for f in ["alive", "player", "casts", "shaken", "fatigued", "activated", "in_cover"]:
			assert_that(dst[f]).is_equal(src[f])
		assert_that(dst["wounds"]).is_equal(src["wounds"])
		assert_that(dst["radii"]).is_equal(src["radii"])
		assert_that(dst["positions"]).is_equal(src["positions"])


## The round trip is a COPY, not an alias: writing the rebuilt state must never
## reach back into the snapshot it came from (same contract as capture itself).
func test_state_from_plain_is_a_copy() -> void:
	var grunts := _unit(2, [Vector3.ZERO], "Grunts")
	var army := _army([grunts])
	var state := BattleSim.capture(army, func() -> Array: return [], Callable(), 1, 4)
	var back := CoreResolve.state_from_plain(BattleSim.state_to_plain(state, false), army)
	(back["units"]["Grunts"] as Dictionary)["alive"] = 99
	(back["units"]["Grunts"] as Dictionary)["positions"][0] = Vector3(9, 9, 9)
	assert_int(int((state["units"]["Grunts"] as Dictionary)["alive"])).is_equal(1)
	assert_that((state["units"]["Grunts"] as Dictionary)["positions"][0]).is_equal(Vector3.ZERO)


## M6: from PENDING_EPOCH_TURNED_OVAL_BASE (240) capture writes each living oval model's turn, slot-aligned
## with radii; below it, or for a non-oval base, the key is absent.
func test_capture_writes_base_turns_only_for_oval_bases_from_epoch_240() -> void:
	var epoch0: int = AiActRecorder.rules_epoch
	var oval := _unit(1, [Vector3.ZERO, Vector3(2.0 * IN2M, 0, 0)], "Oval")
	oval.unit_properties.merge({"base_is_oval": true, "base_width_mm": 60, "base_depth_mm": 35}, true)
	(oval.models[0] as ModelInstance).node.rotation.y = 0.25
	(oval.models[1] as ModelInstance).node.rotation.y = -0.75
	var square := _unit(2, [Vector3(10.0 * IN2M, 0, 0)], "Square")
	square.unit_properties.merge({"base_is_square": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	(square.models[0] as ModelInstance).node.rotation.y = 0.7
	var army := _army([oval, square])
	AiActRecorder.rules_epoch = BattleSim.TURNED_OVAL_BASE_EPOCH - 1
	var old := BattleSim.capture(army)
	assert_bool((old["units"]["Oval"] as Dictionary).has("base_turns")).is_false()
	assert_bool((old["units"]["Square"] as Dictionary).has("base_turns")).is_false()
	AiActRecorder.rules_epoch = BattleSim.TURNED_OVAL_BASE_EPOCH
	var state := BattleSim.capture(army)
	AiActRecorder.rules_epoch = epoch0
	assert_array((state["units"]["Oval"] as Dictionary).get("base_turns", []) as Array).is_equal([0.25, -0.75])
	assert_bool((state["units"]["Square"] as Dictionary).has("base_turns")).is_false()
	var plain := BattleSim.state_to_plain(state, false)
	assert_array((plain["units"]["Oval"] as Dictionary).get("base_turns", []) as Array).is_equal([0.25, -0.75])
	assert_bool((plain["units"]["Square"] as Dictionary).has("base_turns")).is_false()
