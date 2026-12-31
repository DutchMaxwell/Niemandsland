extends GdUnitTestSuite
## one-core-move MV-9b: the charge declaration gate (`charge_path_probe`, `charge_illegal_why`, `_act`, `player_intent`)
## asks the rules core through `NmlCore.charge_reach` (`MoveRules::charge_reaches_contact`) and prints the core's band.
## The movement lane's gate door (`NmlCore.charge_gate`) judges the rule clauses (Aircraft, the band, the p.11 difficult
## cap) and runs that same corridor predicate; `charge_illegal_why` and `_act` read it.
##
## RED on main: `NmlCore.charge_reach` is missing, and a stub core that disagrees with the table probe (refusing a clean
## lane or accepting a wall-blocked lane) is ignored because `charge_path_probe` runs the GDScript corridor probe.

const IN2M := 0.0254
const FULL_HEIGHT_WALL := [[Vector2(0.18, -0.60), Vector2(0.18, 0.60)]]
const NO_BAND := "band_in must be a finite nonnegative number of inches"


## Minimal stub core forwarding header/capture to the real core and answering `charge_reach` with a scripted verdict.
class StubReachCore extends RefCounted:
	var real: Object = ClassDB.instantiate("NmlCore")
	var reaches := false
	var band_in_used := 6.0
	var invert_probe := false
	var blocked := ""   # a target this core's corridor never reaches
	var asked := 0
	var last_unit := ""
	var last_target := ""
	var last_band := -1.0
	func set_repo_root(p: String) -> void: real.set_repo_root(p)
	func set_seams(a: bool, b: bool) -> void: real.set_seams(a, b)
	func set_game_header(h: Dictionary) -> bool: return real.set_game_header(h)
	func set_terrain(t: Dictionary) -> bool: return real.set_terrain(t)
	func statics_builds() -> int: return real.statics_builds()
	func header_missing(k: PackedStringArray) -> PackedStringArray: return real.header_missing(k)
	func add_header_profiles(p: Dictionary) -> int: return real.add_header_profiles(p)
	func capture_plain(p: Dictionary) -> int: return real.capture_plain(p)
	func release(h: int) -> void: real.release(h)
	func roll_start_inches(_h: int, _unit: String, _state: int, _epoch: int) -> Dictionary:
		return {}   # one roll holds for the unit
	func activation_bands(h: int, unit: String, target: String, bounding_in: float, feat_adv: float, feat_rush: float, vr_in: float,
			epoch: int) -> Dictionary:
		return real.activation_bands(h, unit, target, bounding_in, feat_adv, feat_rush, vr_in, epoch)
	func reach_board_adopt(h: int) -> bool: return real.reach_board_adopt(h)
	func shoot_reach_board(s: String, t: String, r: float, b: bool, e: int) -> Dictionary:
		return real.shoot_reach_board(s, t, r, b, e)
	func charge_vs_board(u: String, t: String, band: float, e: int) -> Dictionary:
		return real.charge_vs_board(u, t, band, e)
	func last_error() -> String: return real.last_error()
	func plan_unit_step(c: Dictionary, fast: bool, guard: int) -> Dictionary: return real.plan_unit_step(c, fast, guard)
	func move_difficult(h: int, unit: String, drop: Dictionary) -> Dictionary:
		return real.move_difficult(h, unit, drop)
	func unit_move(h: int, unit: String, kind: int, dest: Vector3, target: String, band: float, fast: bool, guard: int,
			epoch: int, player := false) -> Dictionary:
		return real.unit_move(h, unit, kind, dest, target, band, fast, guard, epoch, player)
	func charge_reach(_h: int, unit: String, target: String, band_in: float, _epoch: int) -> Dictionary:
		asked += 1
		last_unit = unit
		last_target = target
		last_band = band_in
		if reaches and target != blocked:
			return {"ok": true, "reaches": true, "band_in_used": band_in_used, "arc_in": 4.0,
				"remaining_in": maxf(0.0, band_in_used - 4.0), "residual_in": 0.0, "failed_clauses": "", "reason": ""}
		return {"ok": true, "reaches": false, "band_in_used": band_in_used, "arc_in": band_in_used,
			"remaining_in": 0.0, "residual_in": 2.0, "failed_clauses": "residual_over_engage",
			"reason": "executable corridor cannot reach base contact within %.1f\"" % band_in_used}
	func charge_needs_probe(h: int, unit: String, target: String) -> bool:
		var needs_probe: bool = real.charge_needs_probe(h, unit, target)
		return not needs_probe if invert_probe else needs_probe
	## The gate door: the real core's rule clauses, the corridor from the scripted `charge_reach` verdict above.
	func charge_gate(h: int, unit: String, target: String, band_in: float, gap_in: float, from: Vector3, to: Vector3,
			probe: bool, epoch: int) -> Dictionary:
		var r: Dictionary = real.charge_gate(h, unit, target, band_in, gap_in, from, to, false, epoch)
		if not probe or str(r.get("clause", "")) != "":
			return r
		var c := charge_reach(h, unit, target, band_in, epoch)
		r.merge({"probed": true, "reachable": c["reaches"], "effective_band_in": c["band_in_used"], "arc_in": c["arc_in"],
			"remaining_in": c["remaining_in"], "residual_in": c["residual_in"], "failed_clauses": c["failed_clauses"],
			"reason": c["reason"], "clause": "" if bool(c["reaches"]) else "corridor"}, true)
		return r


func _unit(pid: int, unit_name: String, positions: Array) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = unit_name.to_lower().replace(" ", "_")
	unit.unit_properties = {
		"player_id": pid, "name": unit_name, "quality": 4, "defense": 4, "special_rules": [],
		"base_is_oval": false, "base_width_mm": 32, "base_depth_mm": 32, "base_size_round": 32,
	}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.wounds_current = 1
		m.wounds_max = 1
		m.unit = unit
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		unit.models.append(m)
	var src := OPRApiClient.OPRUnit.new()
	var ccw := OPRApiClient.OPRWeapon.new()
	ccw.name = "CCW"
	ccw.range_value = 0
	ccw.attacks = 2
	ccw.count = 1
	src.weapons.append(ccw)
	unit.source_type = "opr"
	unit.source_data = src
	return unit


func _controller(units: Array, walls: Array = []) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for u in units:
		army.game_units[(u as GameUnit).unit_id] = u
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	if not walls.is_empty():
		solo.walls_provider = func() -> Array: return walls
	return solo


func _board_state(x_target_in: float) -> Dictionary:
	var prof := func(uid: String) -> Dictionary:
		return {"unit_id": uid, "name": uid, "quality": 4, "defense": 4, "model_count": 1, "wounds_max": [1],
			"base_shape": "round", "base_w_mm": 32, "base_d_mm": 32, "game_system": "gf", "special_rules": [], "weapons": []}
	var units := {
		"u0": {"player": 2, "positions": [[0.0, 0.0, 0.0]], "radii": [0.016], "alive": 1, "wounds": [1],
			"activated": false, "attached": [], "attached_to": "", "dormant": false, "aircraft": false,
			"charge_no_difficult": false, "charge_probe_r": 0.016, "profile": prof.call("u0")},
		"u1": {"player": 1, "positions": [[x_target_in * IN2M, 0.0, 0.0]], "radii": [0.016], "alive": 1, "wounds": [1],
			"activated": false, "attached": [], "attached_to": "", "dormant": false, "aircraft": false,
			"charge_no_difficult": false, "charge_probe_r": 0.016, "profile": prof.call("u1")},
	}
	return {"units": units, "round": 1, "rounds_total": 4, "scoring": "end_of_round", "objectives": []}


func _terrain(walls: Array = [], cells: Array = []) -> Dictionary:
	return {"cells": cells, "sandbox": [], "walls": walls,
		"cell_params": {"table_size_feet": [4.0, 4.0], "grid_rotation_degrees": 0.0,
			"grid_size_inches": 3.0, "inches_to_meters": IN2M}}


## Why each of the five doors that read a charge distance refuses `band` for `me` against u1 on the board `st`, "" where it reads it.
func _doors_say(st: Dictionary, band: Variant, epoch: int, me := "u0") -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var profiles := {}
	for uid: String in st["units"]:
		profiles[uid] = st["units"][uid]["profile"]
	assert_bool(core.set_game_header({"profiles": profiles, "terrain": _terrain(), "knobs": {"rules_epoch": epoch}})).is_true()
	var h: int = core.capture_plain(st)
	assert_bool(core.reach_board_adopt(h)).is_true()
	var to := Vector3(8.0 * IN2M, 0.0, 0.0)
	var origins := PackedVector3Array()
	for uid: String in [me, "u2"]:
		for at: Array in (st["units"][uid]["positions"] if st["units"].has(uid) else []):
			origins.append(Vector3(at[0], at[1], at[2]))
	var answers := {
		"charge_vs_board": core.charge_vs_board(me, "u1", band, epoch),
		"charge_reach": core.charge_reach(h, me, "u1", band, epoch),
		"charge_gate": core.charge_gate(h, me, "u1", band, 8.0, Vector3.ZERO, to, true, epoch),
		"unit_move": core.unit_move(h, me, CoreActivation.CAP_CHARGE, to, "u1", band, false, 40, epoch, false),
		"charge_close_in": core.charge_close_in(h, me, "u1", origins, band, epoch)}
	core.release(h)
	var said := {}
	for door: String in answers:
		var why := str(answers[door].get("reason", ""))
		var about_the_distance := ["band_in must be", "no distance for", "more than one distance", "does not charge with"].any(
			func(start: String) -> bool: return why.contains(start))
		said[door] = why if about_the_distance else ""
	return said


func _all_say(why: String) -> Dictionary:
	return {"charge_vs_board": why, "charge_reach": why, "charge_gate": why, "unit_move": why, "charge_close_in": why}


## A charge distance is one number, or one per member of a joined unit ({unit key: inches}); a unit alone may name itself. A
## table without an entry, with a stranger or with something that is no distance is refused: it never reads as "no limit".
@warning_ignore("unused_parameter")
func test_a_distance_the_charge_doors_cannot_read_is_refused(band: Variant, why: String, test_parameters := [
		[12.0, ""], [12, ""], [{"u0": 12.0}, ""], [{"u0": 12}, ""], [{}, "no distance for u0"],
		[{"nobody": 12.0}, "nobody does not charge with u0"], [{"u0": 12.0, "nobody": 12.0}, "nobody does not charge with u0"],
		[{"u1": 12.0}, "u1 does not charge with u0"], [{"u0": -1.0}, NO_BAND], [{"u0": INF}, NO_BAND], [{"u0": "far"}, NO_BAND],
		["far", NO_BAND], [null, NO_BAND]]) -> void:
	assert_dict(_doors_say(_board_state(8.0), band, AiActRecorder.rules_epoch)).is_equal(_all_say(why))


## The table counts for one attacker at one epoch: exactly the living members of his unit. Nobody is lent another one's distance,
## also not where all the entries are the same number.
@warning_ignore("unused_parameter")
func test_a_table_of_distances_names_exactly_the_living_members(band: Dictionary, epoch: int, hero_lives: bool, why: String,
		test_parameters := [
		[{"u0": 12.0, "u2": 16.0}, 248, true, ""], [{"u0": 12.0, "u2": 12.0}, 248, true, ""],
		[{"u2": 16.0}, 248, true, "no distance for u0"], [{"u0": 12.0}, 248, true, "no distance for u2"],
		[{"u0": 12.0, "u1": 12.0}, 248, true, "u1 does not charge with u0"],
		[{"u0": 12.0, "u1": 12.0, "u2": 12.0}, 248, true, "u1 does not charge with u0"],
		[{"u0": 12.0, "u2": 16.0}, 248, false, "u2 does not charge with u0"], [{"u0": 12.0}, 248, false, ""],
		[{"u0": 12.0, "u2": 16.0}, 247, true, "u2 does not charge with u0"], [{"u0": 12.0}, 247, true, ""]]) -> void:
	var st := _board_state(8.0)
	var hero: Dictionary = (st["units"]["u0"] as Dictionary).duplicate(true)
	hero.merge({"attached_to": "u0", "positions": [[0.0, 0.0, 1.5 * IN2M]]}, true)
	hero["profile"].merge({"unit_id": "u2", "name": "u2", "special_rules": ["Hero"]}, true)
	if not hero_lives:
		hero.merge({"positions": [], "radii": [], "alive": 0, "wounds": [0]}, true)
	st["units"]["u0"]["attached"] = ["u2"]
	st["units"]["u2"] = hero
	assert_dict(_doors_say(st, band, epoch)).is_equal(_all_say(why))


## A member under two spellings of his key has two distances: refused, also where both are the same number.
@warning_ignore("unused_parameter")
func test_a_member_named_twice_is_refused(second: float, test_parameters := [[16.0], [12.0]]) -> void:
	var st := _board_state(8.0)
	st["units"]["1"] = st["units"]["u0"]
	st["units"]["1"]["profile"].merge({"unit_id": "1", "name": "1"}, true)
	st["units"].erase("u0")
	assert_dict(_doors_say(st, {"1": 12.0, 1: second}, AiActRecorder.rules_epoch, "1")) \
		.is_equal(_all_say("more than one distance for a member of 1"))


func test_core_charge_reach_door_judges_open_wall_and_difficult_corridors() -> void:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_object(core).override_failure_message("NmlCore extension is not loaded").is_not_null()
	assert_bool(core.has_method("charge_reach")).override_failure_message("NmlCore.charge_reach is missing").is_true()
	var st := _board_state(8.0)
	var profiles := {"u0": st["units"]["u0"]["profile"], "u1": st["units"]["u1"]["profile"]}
	var epoch := AiActRecorder.rules_epoch
	# 1) Clean open corridor: reaches within 12.0".
	assert_bool(core.set_game_header({"profiles": profiles, "terrain": _terrain(), "knobs": {"rules_epoch": epoch}})).is_true()
	var h: int = core.capture_plain(st)
	var open_r: Dictionary = core.charge_reach(h, "u0", "u1", 12.0, epoch)
	assert_bool(bool(open_r.get("ok", false))).is_true()
	assert_bool(bool(open_r.get("reaches", false))).is_true()
	assert_float(float(open_r.get("band_in_used", -1.0))).is_equal_approx(12.0, 0.01)
	# Bad arguments fail cleanly.
	assert_bool(bool((core.charge_reach(h, "nobody", "u1", 12.0, epoch) as Dictionary).get("ok", true))).is_false()
	assert_bool(bool((core.charge_reach(h, "u0", "nobody", 12.0, epoch) as Dictionary).get("ok", true))).is_false()
	assert_bool(bool((core.charge_reach(h, "u0", "u1", -1.0, epoch) as Dictionary).get("ok", true))).is_false()
	core.release(h)
	# 2) Full-height wall blocking the corridor: refused.
	assert_bool(core.set_terrain(_terrain([[[0.10, -0.60], [0.10, 0.60]]]))).is_true()
	h = core.capture_plain(st)
	var wall_r: Dictionary = core.charge_reach(h, "u0", "u1", 12.0, epoch)
	core.release(h)
	assert_bool(bool(wall_r.get("ok", false))).is_true()
	assert_bool(bool(wall_r.get("reaches", true))).is_false()
	assert_float(float(wall_r.get("band_in_used", -1.0))).is_equal_approx(12.0, 0.01)
	assert_str(str(wall_r.get("failed_clauses", ""))).is_not_empty()
	# 3) Difficult ground across the whole board: capped at 6.0", cannot reach 8" target.
	var forest_cells: Array = []
	for gx in 24:
		for gz in 24:
			forest_cells.append([gx, gz, TerrainRules.TerrainType.FOREST])
	assert_bool(core.set_terrain(_terrain([], forest_cells))).is_true()
	h = core.capture_plain(st)
	var diff_r: Dictionary = core.charge_reach(h, "u0", "u1", 12.0, epoch)
	core.release(h)
	assert_bool(bool(diff_r.get("ok", false))).is_true()
	assert_bool(bool(diff_r.get("reaches", true))).is_false()
	assert_float(float(diff_r.get("band_in_used", -1.0))).is_equal_approx(6.0, 0.01)


## The movement lane's gate door (`NmlCore.charge_gate`): every rule clause on its own, the corridor only when they pass.
## RED on main: the door is missing (the table judged Aircraft, the band and the difficult cap itself).
func test_core_charge_gate_door_judges_each_clause() -> void:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_object(core).override_failure_message("NmlCore extension is not loaded").is_not_null()
	assert_bool(core.has_method("charge_gate")).override_failure_message("NmlCore.charge_gate is missing").is_true()
	var epoch := AiActRecorder.rules_epoch
	var from := Vector3.ZERO
	var to := Vector3(8.0 * IN2M, 0, 0)
	var gap := 8.0 - 2.0 * 0.016 / IN2M   # ~6.74": over the 6" cap
	var ask := func(st: Dictionary, terrain: Dictionary, band: float) -> Dictionary:
		var profiles := {"u0": st["units"]["u0"]["profile"], "u1": st["units"]["u1"]["profile"]}
		assert_bool(core.set_game_header({"profiles": profiles, "terrain": terrain, "knobs": {"rules_epoch": epoch}})).is_true()
		var h: int = core.capture_plain(st)
		var r: Dictionary = core.charge_gate(h, "u0", "u1", band, gap, from, to, true, epoch)
		core.release(h)
		assert_bool(bool(r.get("ok", false))).override_failure_message(str(r)).is_true()
		return r
	var forest_cells: Array = []
	for gx in 24:
		for gz in 24:
			forest_cells.append([gx, gz, TerrainRules.TerrainType.FOREST])
	var forest := _terrain([], forest_cells)
	# 1) Open ground: legal, the corridor ran and reaches.
	var r := ask.call(_board_state(8.0), _terrain(), 12.0) as Dictionary
	assert_str(str(r["clause"])).is_empty()
	assert_bool(bool(r["probed"]) and bool(r["reachable"])).is_true()
	# 2) The band: the gap over it fails alone, the corridor is not run.
	r = ask.call(_board_state(8.0), _terrain(), 6.0)
	assert_str(str(r["clause"])).is_equal("band")
	assert_bool(bool(r["out_of_band"]) and not bool(r["probed"])).is_true()
	# 3) GF / AoF 3.6 p.11: forest on every corridor and a gap over 6" - capped, the corridor is not run.
	r = ask.call(_board_state(8.0), forest, 12.0)
	assert_str(str(r["clause"])).is_equal("difficult")
	assert_bool(bool(r["difficult"]) and not bool(r["out_of_band"]) and not bool(r["probed"])).is_true()
	# 4) Strider ignores difficult terrain: no cap, and its corridor reaches.
	var strider := _board_state(8.0)
	strider["units"]["u0"]["charge_no_difficult"] = true
	strider["units"]["u0"]["profile"]["special_rules"] = ["Strider"]
	r = ask.call(strider, forest, 12.0)
	assert_bool(bool(r["difficult"])).is_false()
	assert_str(str(r["clause"])).is_empty()
	# 5) An Aircraft cannot be charged.
	var air := _board_state(8.0)
	air["units"]["u1"]["aircraft"] = true
	r = ask.call(air, _terrain(), 12.0)
	assert_str(str(r["clause"])).is_equal("aircraft")
	# 6) A full-height wall across the lane: the rule clauses pass, the executable corridor does not reach.
	r = ask.call(_board_state(8.0), _terrain([[[0.10, -0.60], [0.10, 0.60]]]), 12.0)
	assert_str(str(r["clause"])).is_equal("corridor")
	assert_bool(bool(r["probed"]) and not bool(r["reachable"])).is_true()
	assert_str(str(r["reason"])).is_not_empty()


## The move-to-point difficult cap (`NmlCore.reach_capped`, GF / AoF 3.6 Difficult Terrain: over 6" with every corridor
## through difficult ground the move is held to 6"; Strider / Flying exempt). RED on main: the door is missing.
func test_core_reach_capped_door_judges_the_move_to_point_cap() -> void:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_object(core).override_failure_message("NmlCore extension is not loaded").is_not_null()
	assert_bool(core.has_method("reach_capped")).override_failure_message("NmlCore.reach_capped is missing").is_true()
	var epoch := AiActRecorder.rules_epoch
	var forest_cells: Array = []
	for gx in 24:
		for gz in 24:
			forest_cells.append([gx, gz, TerrainRules.TerrainType.FOREST])
	var ask := func(st: Dictionary, terrain: Dictionary, dist_in: float) -> bool:
		var profiles := {"u0": st["units"]["u0"]["profile"], "u1": st["units"]["u1"]["profile"]}
		assert_bool(core.set_game_header({"profiles": profiles, "terrain": terrain, "knobs": {"rules_epoch": epoch}})).is_true()
		var h: int = core.capture_plain(st)
		var r: Dictionary = core.reach_capped(h, "u0", dist_in, Vector3.ZERO, Vector3(dist_in * IN2M, 0, 0))
		core.release(h)
		assert_bool(bool(r.get("ok", false))).override_failure_message(str(r)).is_true()
		return bool(r["capped"])
	assert_bool(ask.call(_board_state(20.0), _terrain([], forest_cells), 8.0)).is_true()
	assert_bool(ask.call(_board_state(20.0), _terrain([], forest_cells), 5.0)).override_failure_message("within 6\"").is_false()
	assert_bool(ask.call(_board_state(20.0), _terrain(), 8.0)).override_failure_message("open ground").is_false()
	var strider := _board_state(20.0)
	strider["units"]["u0"]["charge_no_difficult"] = true
	assert_bool(ask.call(strider, _terrain([], forest_cells), 8.0)).override_failure_message("Strider").is_false()
	var h0: int = core.capture_plain(_board_state(20.0))
	assert_bool(bool((core.reach_capped(h0, "nobody", 8.0, Vector3.ZERO, Vector3.ONE) as Dictionary).get("ok", true))).is_false()
	core.release(h0)


## Disagree with the nearest pair in both directions. Exercise a borrowed board and a fresh capture.
func test_charge_gate_passes_the_core_probe_permission_through() -> void:
	for coincident in [false, true]:
		var attacker := _unit(2, "Raiders", [Vector3.ZERO])
		var target := _unit(1, "Guards", [Vector3.ZERO if coincident else Vector3(0.1, 0, 0)])
		var solo := _controller([attacker, target])
		var stub := StubReachCore.new()
		stub.invert_probe = true
		solo._core_node = stub
		var h := CoreActivation.capture_sc(solo)
		assert_int(h).is_not_equal(0)
		var gap := CoreActivation.melee_gap_in(attacker, target)
		var gate := CoreActivation.charge_gate(solo, attacker, target, 12.0, gap, h)
		stub.release(h)
		assert_bool(gate["ok"]).is_true()
		assert_bool(gate["probed"]).is_equal(coincident)
		assert_bool(gate["reachable"]).is_equal(not coincident)
		assert_str(gate["clause"]).is_equal("corridor" if coincident else "")
		var why := solo.charge_illegal_why(attacker, target, 12.0)
		assert_bool(why.contains("corridor")).is_equal(coincident)
		assert_int(stub.asked).is_equal(2 if coincident else 0)


func test_charge_gate_follows_core_over_table_in_both_directions() -> void:
	# Direction A: clean 4" lane (table probe would accept) where the core refuses with band 6.0".
	var attacker := _unit(2, "Raiders", [Vector3.ZERO])
	var target := _unit(1, "Guards", [Vector3(4.0 * IN2M, 0, 0)])
	var solo := _controller([attacker, target])
	var stub := StubReachCore.new()
	stub.reaches = false
	stub.band_in_used = 6.0
	solo._core_node = stub
	var probe := solo.charge_path_probe(attacker, target, 12.0)
	assert_int(stub.asked).override_failure_message("charge_path_probe never asked NmlCore.charge_reach").is_greater(0)
	assert_bool(bool(probe.get("reachable", true))).is_false()
	assert_float(float(probe.get("effective_band_in", -1.0))).is_equal_approx(6.0, 0.01)
	assert_str(solo.charge_illegal_why(attacker, target, 12.0)).contains("6.0\"")
	var pi := solo.player_intent(attacker, AiDecision.Action.CHARGE, target)
	assert_str(str(pi.get("refused", ""))).contains("6.0\"")
	var report := solo._act(attacker)
	assert_int(int(report.get("action", -1))).is_not_equal(AiDecision.Action.CHARGE)
	var notes := "\n".join((report.get("rule_notes", []) as Array).map(func(n: Variant) -> String:
		return str((n as Dictionary).get("text", n)) if n is Dictionary else str(n)))
	assert_str(notes).contains("6.0\"")
	var corr := solo.decision_log.filter(func(r: Dictionary) -> bool:
		return str(r.get("rule", "")).begins_with("#183 charge declaration"))
	assert_int(corr.size()).is_equal(1)
	assert_float(float((corr[0]["data"] as Dictionary).get("effective_band_in", -1.0))).is_equal_approx(6.0, 0.01)

	# Direction B: wall-blocked lane (table probe would refuse) where the core accepts.
	var att2 := _unit(2, "Breachers", [Vector3.ZERO])
	var tgt2 := _unit(1, "Defenders", [Vector3(0.28, 0, 0)])
	var solo2 := _controller([att2, tgt2], FULL_HEIGHT_WALL)
	var stub2 := StubReachCore.new()
	stub2.reaches = true
	stub2.band_in_used = 12.0
	solo2._core_node = stub2
	var probe2 := solo2.charge_path_probe(att2, tgt2, 12.0)
	assert_int(stub2.asked).override_failure_message("charge_path_probe never asked NmlCore.charge_reach").is_greater(0)
	assert_bool(bool(probe2.get("reachable", false))).is_true()
	assert_str(solo2.charge_illegal_why(att2, tgt2, 12.0)).is_empty()


## Disagree with the unit's printed rules. The recorder must pass the raw entries
## to the core, even when the table's old terrain verdict would deny the charge.
class TerrainProbe extends GameUnit:
	func has_special_rule(rule: String) -> bool:
		return false if rule in ["Strider", "Flying"] else super.has_special_rule(rule)


func test_the_recorded_charge_exemption_follows_the_current_host_rules() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var u := TerrainProbe.new()
	u.unit_id = "u0"
	u.unit_properties = {"hit_and_run_round": 1, "game_system": "gf", "item_grants": {"unused": ["Flying"]}}
	var cells := []
	for x in 24:
		for z in 24:
			cells.append([x, z, TerrainRules.TerrainType.FOREST])
	var epoch := AiActRecorder.rules_epoch
	var state := {"units": {"u0": {"unit": u}}}
	var st := _board_state(8.0)
	var profiles := {"u0": st.units.u0.profile, "u1": st.units.u1.profile}
	assert_bool(core.set_game_header({"profiles": profiles, "terrain": _terrain([], cells), "knobs": {"rules_epoch": epoch}})).is_true()
	# Live rosters also supply typed arrays, unlike the JSON round trip.
	var roster: Array[String] = ["Strider", "Battleborn", "Fearless", "Melee Shrouding"]
	for row in [[roster, true], [["Strider"], true], [["Flying"], true], [[], false], [["Flying Squad", "Strider Aura"], false],
			[[{"name": "Strider (spell)"}], true]]:
		u.unit_properties["special_rules"] = row[0]
		AiActRecorder._stamp_gate_reads(state, st)
		var ignores: bool = row[1]
		assert_bool(st.units.u0.charge_no_difficult).is_equal(ignores)
		assert_int(st.units.u0.ledger.hit_and_run_round).is_equal(1)
		var h: int = core.capture_plain(st)
		var reach: Dictionary = core.charge_reach(h, "u0", "u1", 12.0, epoch)
		core.release(h)
		assert_bool(reach.reaches).is_equal(ignores)
		assert_float(reach.band_in_used).is_equal_approx(12.0 if ignores else 6.0, 0.01)


## The decision tree probed ITS target and dropped the charge. When the search then orders its own charge, that probe
## says nothing about it: no "rejected ... charges instead" line. Without a search the line stands.
func test_the_trees_rejected_probe_is_not_printed_over_a_searched_charge(searched: bool,
		test_parameters := [[false], [true]]) -> void:
	var attacker := _unit(2, "Raiders", [Vector3.ZERO])
	var walled := _unit(1, "Walled", [Vector3(5.0 * IN2M, 0, 0)])
	var open := _unit(1, "Open", [Vector3(0, 0, 9.0 * IN2M)])
	var solo := _controller([attacker, walled, open])
	var stub := StubReachCore.new()
	stub.reaches = true
	stub.band_in_used = 12.0
	stub.blocked = walled.unit_id
	solo._core_node = stub
	if searched:
		solo.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
		solo._peeked_unit = attacker
		solo._planner_intent = {"unit": attacker, "round": solo._current_round(), "target": open, "why": "test charge",
			"action": {"kind": AiDecision.Action.CHARGE, "charge": open.unit_id}, "expectation": {"before": 0.4, "after": 0.5}}
	assert_object(solo.activate_next_ai_unit()).is_same(attacker)
	var said := str(solo.last_report)
	if searched:
		assert_int(int(solo.last_report.get("action", -1))).override_failure_message(said).is_equal(AiDecision.Action.CHARGE)
	assert_bool(said.contains("rejected")).override_failure_message(said).is_equal(not searched)
