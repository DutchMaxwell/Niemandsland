extends GdUnitTestSuite
## Aircraft consumers share the registry encoding across system maps.

const IN2M := 0.0254


func _unit(pid: int, positions: Array, rules: Array = [], uid: String = "") -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid if uid != "" else "p%d_%d" % [pid, positions.size()]
	u.unit_properties = {"player_id": pid, "name": (uid if uid != "" else "U%d" % pid),
		"quality": 4, "defense": 4, "special_rules": rules}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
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
	army.current_round = 1
	return army


func _controller(units: Array) -> SoloController:
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(_army(units), null, null, 1, 2)
	return sc


func _arm(u: GameUnit, weapons: Array) -> void:
	var opr := OPRApiClient.OPRUnit.new()
	for w in weapons:
		var ow := OPRApiClient.OPRWeapon.new()
		ow.name = str((w as Dictionary).get("name", "W"))
		ow.range_value = int((w as Dictionary).get("range", 0))
		ow.attacks = int((w as Dictionary).get("attacks", 2))
		ow.count = 1
		for r in (w as Dictionary).get("rules", []):
			ow.special_rules.append(str(r))
		opr.weapons.append(ow)
	u.source_type = "opr"
	u.source_data = opr


# === System scoping (the registry pattern: the rule fires only where the book fields it) ===

func test_is_aircraft_requires_the_named_rule_in_each_system() -> void:
	var gf_air := _unit(1, [Vector3.ZERO], ["Aircraft", "Tough(6)"])
	assert_bool(SoloController.is_aircraft(gf_air)).is_true()   # default system resolves to gf
	var aof_air := _unit(1, [Vector3.ZERO], ["Aircraft"])
	aof_air.unit_properties["game_system"] = "aof"
	assert_bool(SoloController.is_aircraft(aof_air)).is_true()
	var ground := _unit(1, [Vector3.ZERO], ["Fast"])
	assert_bool(SoloController.is_aircraft(ground)).is_false()
	assert_bool(SoloController.is_aircraft(null)).is_false()


# === Rulebook example: the mandatory straight move — full 30", even Shaken ===

func test_compulsory_start_matches_the_live_activation_before_target_selection() -> void:
	# GF 3.6.1 pp.1–2 Shaken, Aircraft and Transport. GF Advanced p.60 Solo Transport.
	var core := CoreActivation.rules_core()
	for row in [
		# Shaken, Aircraft, embarked, placed, expected start
		[true, false, false, true, "idle"],
		[true, false, true, true, "idle"],
		[false, false, true, true, "disembark"],
		[true, true, false, true, "flight"],
		[false, true, false, true, "flight"],
		[false, true, false, false, "empty"],
		[true, true, false, false, "empty"],
		[false, false, false, true, "ground"],
	]:
		var actor := _unit(2, [Vector3(-0.45, 0, 0)], ["Aircraft"] if row[1] else [], "Actor")
		actor.unit_properties["game_system"] = "gf"
		actor.is_shaken = row[0]
		if not row[3]:
			actor.models[0].node = null
		var units := [actor]
		if row[2]:
			var ride := _unit(2, [Vector3.ZERO], ["Transport(6)"], "Ride")
			ride.is_activated = true
			actor.unit_properties["embarked_in"] = ride.unit_id
			units.append(ride)
			units.append(_unit(1, [Vector3(0.45, 0, 0)], [], "Target"))
		var sc := _controller(units)
		var flying := SoloController.is_aircraft(actor)
		var aboard := sc.army_manager.transport_of(actor) != null
		var placed := not SoloController.alive_positions(actor).is_empty()
		var inches := SoloController.aircraft_move_in(actor)
		var door := CoreActivation.solo_activation_start(sc, actor)
		assert_object(sc.activate_next_ai_unit()).is_same(actor)
		var report := sc.last_report
		var flight: bool = row[4] == "flight"
		var exited: bool = row[4] == "disembark"
		assert_bool(report.get("aircraft", false)).is_equal(flight)
		assert_bool(report.get("disembarked", false)).is_equal(exited)
		assert_bool(sc.army_manager.transport_of(actor) != null).is_equal(aboard and not exited)
		assert_bool(report.get("idle_shaken", false)).is_equal(row[0])
		if row[4] in ["ground", "empty"]:
			assert_bool(str(report.rule_notes).contains("no enemy unit to act against")).is_equal(row[4] == "ground")
		assert_int(report.action).is_equal(AiDecision.Action.ADVANCE if flight or exited else AiDecision.Action.HOLD)
		assert_int(sc.last_move_paths.size()).is_equal(1 if flight else 0)
		assert_float(sc.last_move_budget_in).is_equal(30.0 if flight else 0.0)
		assert_bool(core.has_method("solo_activation_start")).override_failure_message(str(row)).is_true()
		if not core.has_method("solo_activation_start"):
			continue
		var answer: Dictionary = core.solo_activation_start(row[0], flying, aboard, placed, inches)
		assert_str(answer.route).is_equal(row[4])
		# The live caller's door packs the same inputs the observation above read.
		assert_dict(door).override_failure_message(str(row)).is_equal(answer)
		assert_bool(answer.idle_shaken).is_equal(report.get("idle_shaken", false))
		assert_float(answer.flight_in).is_equal(sc.last_move_budget_in)
		assert_bool(answer.has("action")).is_equal(row[4] not in ["ground", "disembark"])
		if answer.has("action"):
			assert_int(answer.action).is_equal(report.action)


func test_aircraft_flies_its_full_straight_lane() -> void:
	# Aircraft at mid-west of the default 48"x48" table; one enemy to the east. The activation must
	# displace the model by EXACTLY the fixed 30" (the mandatory move), in a straight line.
	var air := _unit(2, [Vector3(-0.45, 0, 0)], ["Aircraft"], "Gunship")
	_arm(air, [{"name": "Minigun", "range": 24, "attacks": 4, "rules": ["AP(1)"]}])
	var enemy := _unit(1, [Vector3(0.45, 0, 0)], [], "Grunts")
	var sc := _controller([air, enemy])
	var start: Vector3 = (air.models[0] as ModelInstance).node.global_position
	var unit := sc.activate_next_ai_unit()
	assert_object(unit).is_same(air)
	var end: Vector3 = (air.models[0] as ModelInstance).node.global_position
	var flown_in := start.distance_to(end) / IN2M
	assert_float(flown_in).is_equal_approx(30.0, 0.1)
	assert_bool(bool(sc.last_report.get("aircraft", false))).is_true()
	# Advance-only: the report's action is ADVANCE, never Rush/Charge/Hold.
	assert_int(int(sc.last_report.get("action", -1))).is_equal(AiDecision.Action.ADVANCE)


func test_aircraft_lane_keeps_the_whole_move_on_the_table() -> void:
	# Rulebook note: an aircraft can't move into the table edges to move less than its mandatory move.
	# Parked 4" from the east edge with the only enemy due EAST, the straight 30" lane must pick a
	# direction whose FULL length stays on the table — the move is never shortened by the edge.
	var half_m := 2.0 * 0.3048   # default table 4x4 feet
	var air := _unit(2, [Vector3(half_m - 4.0 * IN2M, 0, 0)], ["Aircraft"], "Gunship")
	_arm(air, [{"name": "Minigun", "range": 24, "attacks": 4, "rules": []}])
	var enemy := _unit(1, [Vector3(half_m - 1.0 * IN2M, 0, 0)], [], "BaitAtEdge")
	var sc := _controller([air, enemy])
	var start: Vector3 = (air.models[0] as ModelInstance).node.global_position
	sc.activate_next_ai_unit()
	var end: Vector3 = (air.models[0] as ModelInstance).node.global_position
	assert_float(start.distance_to(end) / IN2M).is_equal_approx(30.0, 0.1)
	assert_float(absf(end.x)).is_less(half_m)
	assert_float(absf(end.z)).is_less(half_m)


func test_shaken_aircraft_still_makes_its_mandatory_move_and_recovers_idle() -> void:
	# GF v3.5.1: the mandatory move happens even Shaken and does not break the staying-idle recovery.
	var air := _unit(2, [Vector3(-0.45, 0, 0)], ["Aircraft"], "Gunship")
	_arm(air, [{"name": "Minigun", "range": 24, "attacks": 4, "rules": []}])
	air.is_shaken = true
	var enemy := _unit(1, [Vector3(0.45, 0, 0)], [], "Grunts")
	var sc := _controller([air, enemy])
	var start: Vector3 = (air.models[0] as ModelInstance).node.global_position
	sc.activate_next_ai_unit()
	var end: Vector3 = (air.models[0] as ModelInstance).node.global_position
	assert_float(start.distance_to(end) / IN2M).is_equal_approx(30.0, 0.1)
	assert_bool(bool(sc.last_report.get("idle_shaken", false))).is_true()
	assert_bool(bool(sc.last_report.get("can_shoot", true))).is_false()   # idle = no attacks
	assert_bool(bool(sc.last_report.get("shoot", true))).is_false()
	assert_object(sc.last_report.get("target")).is_null()
	# The table's recovery verdict after the flight is the core's (GF 3.6.1 pp. 1–2): idle, unless it shot.
	var core: Object = CoreActivation.rules_core()
	assert_bool(core.idle_shaken_recovery(true, AiDecision.Action.ADVANCE, false, true)).is_true()
	assert_bool(core.idle_shaken_recovery(true, AiDecision.Action.ADVANCE, false, false)).is_false()


# === Can never seize or contest objectives ===

func test_aircraft_never_seizes_and_never_contests() -> void:
	var objectives: Array = [Vector3.ZERO]
	# Alone within 3": an aircraft seizes nothing — the marker stays neutral.
	var air_alone := [{"player": 2, "shaken": false, "aircraft": true, "positions": [Vector3(0.02, 0, 0)]}]
	var res: Dictionary = RoundHarness.seize(air_alone, objectives, [0])
	assert_int(int((res["owners"] as Array)[0])).is_equal(0)
	# An enemy holder within 3" PLUS the aircraft: no contest — the enemy seizes it cleanly.
	var both := [
		{"player": 2, "shaken": false, "aircraft": true, "positions": [Vector3(0.02, 0, 0)]},
		{"player": 1, "shaken": false, "positions": [Vector3(-0.02, 0, 0)]},
	]
	res = RoundHarness.seize(both, objectives, [0])
	assert_int(int((res["owners"] as Array)[0])).is_equal(1)


# === Can never be charged ===

func test_melee_only_unit_never_targets_an_aircraft() -> void:
	# A pure melee unit can neither charge (rule) nor ever attack an aircraft — the nearest-target key
	# must skip it: the further GROUND unit is the valid target; with only aircraft left, none.
	var melee := _unit(2, [Vector3.ZERO], [], "Claws")
	_arm(melee, [{"name": "Claws", "range": 0, "attacks": 4, "rules": []}])
	var air_near := _unit(1, [Vector3(0.10, 0, 0)], ["Aircraft"], "AirNear")
	var ground_far := _unit(1, [Vector3(0.50, 0, 0)], [], "GroundFar")
	var sc := _controller([melee, air_near, ground_far])
	assert_str(sc.nearest_human_unit(melee).get_name()).is_equal("GroundFar")
	var melee2 := _unit(2, [Vector3.ZERO], [], "Claws2")
	_arm(melee2, [{"name": "Claws", "range": 0, "attacks": 4, "rules": []}])
	var air_only := _unit(1, [Vector3(0.10, 0, 0)], ["Aircraft"], "AirOnly")
	var sc2 := _controller([melee2, air_only])
	assert_object(sc2.nearest_human_unit(melee2)).is_null()


func test_hybrid_unit_in_charge_range_of_aircraft_never_charges_it() -> void:
	# A HYBRID unit (guns + melee) base-to-base close to an aircraft: the tree must not see
	# "enemy in charge range" — it advances/shoots instead of declaring an impossible charge.
	var hybrid := _unit(2, [Vector3.ZERO], [], "Bikers")
	_arm(hybrid, [{"name": "Rifle", "range": 24, "attacks": 2, "rules": []},
		{"name": "CCW", "range": 0, "attacks": 2, "rules": []}])
	var air := _unit(1, [Vector3(6.0 * IN2M, 0, 0)], ["Aircraft"], "Gunship")
	var sc := _controller([hybrid, air])
	var unit := sc.activate_next_ai_unit()
	assert_object(unit).is_same(hybrid)
	assert_int(int(sc.last_report.get("action", -1))).is_not_equal(AiDecision.Action.CHARGE)


# === -12" to units targeting an aircraft ===

func test_shooter_range_gate_shrinks_by_twelve_inches_against_aircraft() -> void:
	# 24" gun vs an aircraft 20" away: effective range 12", an Advance (6") cannot bridge it → NO shot
	# this activation. The same distance to a ground target advances and shoots fine (the control run).
	var shooter := _unit(2, [Vector3.ZERO], [], "Shooter")
	_arm(shooter, [{"name": "Rifle", "range": 24, "attacks": 2, "rules": []}])
	var air := _unit(1, [Vector3(20.0 * IN2M, 0, 0)], ["Aircraft"], "Gunship")
	var sc := _controller([shooter, air])
	sc.activate_next_ai_unit()
	assert_bool(bool(sc.last_report.get("can_shoot", true))).is_false()
	var shooter2 := _unit(2, [Vector3.ZERO], [], "Shooter2")
	_arm(shooter2, [{"name": "Rifle", "range": 24, "attacks": 2, "rules": []}])
	var ground := _unit(1, [Vector3(20.0 * IN2M, 0, 0)], [], "Grunts")
	var sc2 := _controller([shooter2, ground])
	sc2.activate_next_ai_unit()
	assert_bool(bool(sc2.last_report.get("can_shoot", false))).is_true()


func test_aircrafts_own_guns_suffer_no_penalty() -> void:
	# The -12" applies to units TARGETING the aircraft — never the aircraft's own shooting: after its
	# 30" lane it shoots a ground target within its printed range.
	var air := _unit(2, [Vector3(-0.45, 0, 0)], ["Aircraft"], "Gunship")
	_arm(air, [{"name": "Minigun", "range": 24, "attacks": 4, "rules": []}])
	var enemy := _unit(1, [Vector3(0.45, 0, 0)], [], "Grunts")   # ~35" away; the lane closes in
	var sc := _controller([air, enemy])
	sc.activate_next_ai_unit()
	assert_bool(bool(sc.last_report.get("can_shoot", false))).is_true()


# === The battle-log move record: the lane is auditable ===

func test_aircraft_move_record_carries_the_straight_lane() -> void:
	var air := _unit(2, [Vector3(-0.45, 0, 0)], ["Aircraft"], "Gunship")
	_arm(air, [{"name": "Minigun", "range": 24, "attacks": 4, "rules": []}])
	var enemy := _unit(1, [Vector3(0.45, 0, 0)], [], "Grunts")
	var sc := _controller([air, enemy])
	sc.activate_next_ai_unit()
	var move_rec := {}
	for rec in sc.drain_decisions():
		if str((rec as Dictionary).get("kind", "")) == "move":
			move_rec = rec
	assert_bool(move_rec.is_empty()).is_false()
	var data := move_rec.get("data", {}) as Dictionary
	assert_bool(bool(data.get("straight", false))).is_true()
	assert_bool(bool(data.get("aircraft", false))).is_true()
	assert_float(float(data.get("achieved_in", 0.0))).is_equal_approx(30.0, 0.1)
	assert_float(float(data.get("band_in", 0.0))).is_equal_approx(30.0, 0.001)


func test_aircraft_common_entries_select_the_real_flight_and_targeting_gates() -> void:
	for system in ["gf", "gff", "aof", "aofr", "aofs"]:
		var air := _unit(2, [Vector3(-0.45, 0, 0)], ["Aircraft"], "Aircraft Fixture")
		air.unit_properties["game_system"] = system
		_arm(air, [{"name": "Gun", "range": 24, "attacks": 4, "rules": []}])
		var enemy := _unit(1, [Vector3(0.45, 0, 0)], [], "Target Fixture")
		var controller := _controller([air, enemy])
		assert_bool(SoloController.is_aircraft(air)).is_true()
		var start: Vector3 = (air.models[0] as ModelInstance).node.global_position
		assert_object(controller.activate_next_ai_unit()).is_same(air)
		assert_bool(bool(controller.last_report.get("aircraft", false))).is_true()
		var finish: Vector3 = (air.models[0] as ModelInstance).node.global_position
		assert_float(start.distance_to(finish) / IN2M).is_equal_approx(30.0, 0.1)


class FlightPeer extends Node:
	var batches: Array = []

	func broadcast_move_batch(batch: Array) -> void:
		batches.append(batch)


func test_aircraft_trails_match_the_table_over_a_blocker_and_at_the_edge() -> void:
	# GF 3.6.1 p.2 Aircraft. Supply the chosen heading, even in the defensive edge case.
	var heading := Vector2(0.8, 0.6)
	var half := Vector2(4, 4) * 0.3048 * 0.5
	var starts := PackedVector3Array([Vector3(-0.2, 0.1, -0.15), Vector3(0.1, 0.3, 0.05)])
	var air := _unit(2, Array(starts), ["Aircraft"], "Wing")
	var blocker := _unit(1, [Vector3.ZERO], [], "Blocker")
	var sc := _controller([air, blocker])
	var peer: FlightPeer = auto_free(FlightPeer.new())
	sc.network_manager = peer
	for i in starts.size():
		var node: Node3D = air.models[i].node
		node.set_meta("network_id", i + 10)
		node.rotation.y = 0.5
	var live := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 198
	sc._aircraft_move(air, heading, 30.0)
	AiActRecorder.rules_epoch = live
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("aircraft_trails")).is_true()
	if not core.has_method("aircraft_trails"):
		return
	var trails: PackedVector3Array = core.aircraft_trails(starts, heading, 30.0, half)
	assert_int(trails.size()).is_equal(4)
	assert_float(sc.last_move_budget_in).is_equal(30.0)
	assert_int(sc.last_move_paths.size()).is_equal(2)
	assert_int(peer.batches.size()).is_equal(1)
	var batch: Array = []
	for i in starts.size():
		var node: Node3D = air.models[i].node
		var end := trails[2 * i + 1]
		assert_vector(trails[2 * i]).is_equal(starts[i])
		assert_vector(end).is_equal(node.global_position)
		assert_array(sc.last_move_paths[i].path).is_equal([starts[i], end])
		assert_float(node.rotation.y).is_equal_approx(0.5, 0.000001)
		batch.append_array([i + 10, end.x, end.y, end.z])
	assert_array(peer.batches[0]).is_equal(batch)
	assert_float(trails[3].x).is_equal_approx(half.x - 0.02, 0.000001)
	assert_vector(blocker.models[0].node.global_position).is_equal(Vector3.ZERO)


## A table node the controller reads its half extents from (`_table_half_extents`: group "table", `table_size` in feet).
class SizedTable extends Node3D:
	var table_size := Vector2(4, 4)


## The headings the sweep flies: the 16 compass points the core lane search tries, plus off-grid ones.
func _sweep_headings() -> Array:
	var out: Array = []
	for i in 16:
		out.append(Vector2.from_angle(TAU * i / 16.0))
	for d in [Vector2(0.8, 0.6), Vector2(-0.28, 0.96), Vector2(0.6, -0.8), Vector2(-0.96, -0.28)]:
		out.append(d)
	return out


## The bases the army books give (round: 25/32/40/50/60 mm, plus 100 mm; oval width x depth) as unit properties the
## controller reads (`SeparationChecker.shape_for_model` via `model.unit`).
const SWEEP_BASES := [[25], [32], [40], [50], [60], [100], [60, 35], [75, 46], [90, 52], [105, 70], [120, 92]]


## `u`'s models carry `base` (`[mm]` round, `[w, d]` oval): every model points back at its unit.
func _with_base(u: GameUnit, base: Array) -> GameUnit:
	if base.size() == 1:
		u.unit_properties["base_size_round"] = int(base[0])
	else:
		u.unit_properties["base_is_oval"] = true
		u.unit_properties["base_width_mm"] = float(base[0])
		u.unit_properties["base_depth_mm"] = float(base[1])
	for m in u.models:
		(m as ModelInstance).unit = u
	return u


## How far a model's base hangs past the table edge, inches (<= 0 = on the table): the base's own half extents on X
## and Z (the models stand unrotated) against the table's half extents.
func _overhang_in(at: Vector3, base: Array, half: Vector2) -> float:
	var semi := Vector2(float(base[0]), float(base[base.size() - 1])) * 0.0005
	return maxf(absf(at.x) + semi.x - half.x, absf(at.z) + semi.y - half.y) / IN2M


## one-core-move MV-6, bit identity through epoch 198: the move door's Aircraft run lands every model EXACTLY where the
## table's own straight move put it (`NmlCore.aircraft_trails` on the table's positions, heading and half extents), for
## every base the books give, on every table size the size chooser offers, over 20 headings from the centre and from
## starts that clamp at the X edge, at the Z edge and at both, with an enemy inside 1" of a landing (an Aircraft ignores
## units while stopping). Prints the largest overhang past the table edge the straight move leaves per base.
func test_the_door_lands_the_aircraft_run_bit_identical_to_the_straight_trails() -> void:
	var live := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 198
	var core := CoreActivation.rules_core()
	var cases := 0
	var clamped := {"x": 0, "z": 0}
	for base in SWEEP_BASES:
		var gap_m := float(base[0]) * 0.001 + 0.01
		var worst := -INF
		for feet in [TableSizeDialog.FEET_4X4, TableSizeDialog.FEET_6X4]:
			var table: SizedTable = auto_free(SizedTable.new())
			table.table_size = feet
			add_child(table)
			table.add_to_group("table")
			var half: Vector2 = feet * 0.3048 * 0.5
			var origins := [Vector2.ZERO, Vector2(half.x - 0.1, 0.0), Vector2(0.0, -(half.y - 0.1)),
				Vector2(-(half.x - 0.12), half.y - 0.12)]
			var air := _with_base(_unit(2, [Vector3.ZERO, Vector3.ZERO], ["Aircraft"], "Wing"), base)
			var foe := _with_base(_unit(1, [Vector3(0, 0, 0.5)], [], "Grunts"), [25])
			var sc := _controller([air, foe])
			for o in origins:
				for heading in _sweep_headings():
					var starts := PackedVector3Array([Vector3(o.x - gap_m * 0.5, 0.1, o.y - 0.02),
						Vector3(o.x + gap_m * 0.5 + 0.001, 0.3, o.y + 0.017)])
					for i in starts.size():
						air.models[i].node.global_position = starts[i]
					var want: PackedVector3Array = core.aircraft_trails(starts, heading, 30.0, half)
					var end1 := want[1]
					foe.models[0].node.global_position = Vector3(end1.x - (0.04 + gap_m) * signf(end1.x + 0.0001), 0.0, end1.z)
					var r := CoreActivation.aircraft_move(sc, air, heading, 30.0)
					assert_bool(bool(r.get("ok", false))).override_failure_message("door refused %s mm on %s ft from %s heading %s: %s" % [
						base, feet, o, heading, r]).is_true()
					for i in starts.size():
						var got: Vector3 = air.models[i].node.global_position
						var end: Vector3 = want[2 * i + 1]
						assert_bool(got == end).override_failure_message("%s mm on %s ft from %s heading %s model %d: door %s vs trails %s" % [
							base, feet, o, heading, i, var_to_str(got), var_to_str(end)]).is_true()
						if i < sc.last_move_paths.size():   # a refused run publishes no paths (the refusal fails above)
							assert_array(sc.last_move_paths[i].path).is_equal([starts[i], end])
						worst = maxf(worst, _overhang_in(end, base, half))
					var free := starts[1] + Vector3(heading.x, 0, heading.y) * 30.0 * IN2M
					clamped["x"] += int(absf(free.x) > half.x - 0.02)
					clamped["z"] += int(absf(free.z) > half.y - 0.02)
					cases += 1
			table.remove_from_group("table")
			remove_child(table)
		print("AIRCRAFT_OVERHANG base %s mm: the straight move leaves at most %.3f in past the table edge" % [
			"x".join(PackedStringArray(base.map(func(v): return str(v)))), worst])
	assert_int(cases).is_equal(SWEEP_BASES.size() * 2 * 4 * 20)
	# the sweep reaches both edge clamps, so a half-extent or clamp mismatch cannot hide
	assert_int(int(clamped["x"])).is_greater(100)
	assert_int(int(clamped["z"])).is_greater(100)
	AiActRecorder.rules_epoch = live


## The reviewers' probes (PR review 21.12.): a 50 mm and a 100 mm Aircraft from the centre of a 4x4 table, where a due east
## 30" run clamps (24" half width), land exactly at the straight move's clamped spot through epoch 198, base hanging
## 0.197" / 1.181" past the edge as before the door - not refused as off the board.
func test_a_large_base_aircraft_lands_its_clamped_run_like_the_straight_move() -> void:
	var live := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 198
	var half := Vector2(4, 4) * 0.3048 * 0.5
	for probe in [[50, 0.197], [100, 1.181]]:
		var starts := PackedVector3Array([Vector3.ZERO])
		var air := _with_base(_unit(2, Array(starts), ["Aircraft"], "Wing"), [probe[0]])
		var sc := _controller([air])
		var want: Vector3 = CoreActivation.rules_core().aircraft_trails(starts, Vector2(1, 0), 30.0, half)[1]
		var r := CoreActivation.aircraft_move(sc, air, Vector2(1, 0), 30.0)
		assert_bool(bool(r.get("ok", false))).override_failure_message("%d mm refused: %s" % [probe[0], r]).is_true()
		assert_bool(air.models[0].node.global_position == want).override_failure_message("%d mm: %s vs %s" % [
			probe[0], var_to_str(air.models[0].node.global_position), var_to_str(want)]).is_true()
		assert_float(_overhang_in(want, [probe[0]], half)).is_equal_approx(float(probe[1]), 0.001)
	AiActRecorder.rules_epoch = live


## A refused run ends the activation where the unit stands: no shot from the old spot (one hold line, no target).
func test_a_refused_aircraft_run_does_not_shoot_from_its_start() -> void:
	var air := _unit(2, [Vector3(-0.45, 0, 0)], ["Aircraft"], "Gunship")
	_arm(air, [{"name": "Minigun", "range": 24, "attacks": 4, "rules": []}])
	var enemy := _unit(1, [Vector3(0.45, 0, 0)], [], "Grunts")
	var escort := _unit(2, [Vector3(0, 0, 0.9)], [], "Escort")   # a friend, so it does not move the lane's pick
	var sc := _controller([air, enemy, escort])
	var pick := sc._aircraft_heading(air, sc.unit_centre(air), 30.0, sc._unit_weapons(air))
	var lands: Vector3 = CoreActivation.rules_core().aircraft_trails(PackedVector3Array([Vector3(-0.45, 0, 0)]),
		pick.get("dir", Vector2(0, 1)), 30.0, Vector2(4, 4) * 0.3048 * 0.5)[1]
	escort.models[0].node.global_position = Vector3(lands.x, 0, lands.z)   # the run would stop on the friend's base
	var live := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 153   # below EPOCH_154_AIRCRAFT_PASSAGE the checker refuses a stop on a base
	var report := sc._act_aircraft(air, ActIntent.blank_report(air))
	AiActRecorder.rules_epoch = live
	assert_vector(air.models[0].node.global_position).is_equal(Vector3(-0.45, 0, 0))
	assert_bool(bool(report.get("aircraft", false))).is_true()
	assert_bool(report.get("target") == null).is_true()
	assert_bool(bool(report.get("moved", false))).is_false()
	assert_int(int(report.get("action", -1))).is_equal(int(AiDecision.Action.HOLD))
	assert_str(" ".join(PackedStringArray(sc.board_clamp_notes))).contains("Gunship holds: the rules core refused the Aircraft run")


## The door's verdict reaches the run: below `EPOCH_154_AIRCRAFT_PASSAGE` the core's legality checker does not yet let an
## Aircraft stop on another unit, so a landing on the enemy's base is refused and the table holds the unit with one line
## (the table itself plays at the live epoch, where the run above lands).
func test_a_refused_aircraft_run_holds_the_unit_with_a_log_line() -> void:
	var heading := Vector2(0.8, 0.6)
	var starts := PackedVector3Array([Vector3(-0.2, 0.1, -0.15)])
	var landing: Vector3 = CoreActivation.rules_core().aircraft_trails(starts, heading, 30.0, Vector2(4, 4) * 0.3048 * 0.5)[1]
	var air := _unit(2, Array(starts), ["Aircraft"], "Wing")
	var foe := _unit(1, [Vector3(landing.x, 0.0, landing.z)], [], "Grunts")
	var sc := _controller([air, foe])
	var live := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 153
	sc._aircraft_move(air, heading, 30.0)
	AiActRecorder.rules_epoch = live
	assert_vector(air.models[0].node.global_position).is_equal(starts[0])
	assert_str(" ".join(PackedStringArray(sc.board_clamp_notes))).contains("Wing holds: the rules core refused the Aircraft run")
	sc._aircraft_move(air, heading, 30.0)   # at the live epoch the same run lands on the enemy's spot
	assert_vector(air.models[0].node.global_position).is_equal(landing)


func test_aircraft_edge_uses_each_turned_oval_and_one_shared_translation() -> void:
	var starts := [Vector3(-0.08, 0, 0), Vector3(0.08, 0, 0)]
	var air := _with_base(_unit(2, starts, ["Aircraft"], "Wing"), [120, 92])
	var sc := _controller([air])
	air.models[1].node.rotation.y = PI / 4
	assert_bool(sc._aircraft_move(air, Vector2.RIGHT, 30.0)).is_true()
	var extent := sqrt((0.060 ** 2 + 0.046 ** 2) / 2)
	for i in 2:
		var end: Vector3 = air.models[i].node.global_position
		assert_float(end.x).is_equal_approx(0.6096 - extent - (1 - i) * 0.16, 0.000001)
		assert_vector(sc.last_move_paths[i].end).is_equal(end)
	assert_int(sc.board_clamp_notes.size()).is_equal(1)
	assert_str(" ".join(sc.board_clamp_notes)).contains("table edge")


func test_aircraft_prefers_full_diagonal_and_only_shortens_when_none_fit() -> void:
	var single := _with_base(_unit(2, [Vector3.ZERO], ["Aircraft"], "Solo"), [120, 92])
	var solo := _controller([single])
	var full := solo._act_aircraft(single, ActIntent.blank_report(single))
	assert_bool(full.get("flight_logged", false)).is_false()
	assert_float(single.models[0].node.global_position.length()).is_equal_approx(30 * IN2M, 0.000001)
	assert_array(solo.board_clamp_notes).is_empty()
	var wing := _with_base(_unit(2, [Vector3(-0.06, 0, 0), Vector3(0.06, 0, 0)], ["Aircraft"], "Wing"), [100])
	var sc := _controller([wing])
	var short_run := sc._act_aircraft(wing, ActIntent.blank_report(wing))
	assert_bool(short_run.get("flight_logged", false)).is_true()
	# Both diagonals fit equally far. The first of the 16 compass headings wins.
	var end: Vector3 = wing.models[1].node.global_position
	assert_float(end.x).is_equal_approx(0.6096 - 0.05, 0.000001)
	assert_float(end.z).is_equal_approx(0.6096 - 0.05 - 0.06, 0.000001)
	assert_int(sc.board_clamp_notes.size()).is_equal(1)


## Same 1,760 combinations as the legacy sweep. Start both bases fully on the table.
func test_live_aircraft_run_keeps_both_bases_inside_every_edge() -> void:
	var cases := 0
	for feet in [TableSizeDialog.FEET_4X4, TableSizeDialog.FEET_6X4]:
		var table: SizedTable = auto_free(SizedTable.new())
		table.table_size = feet
		add_child(table)
		table.add_to_group("table")
		var half: Vector2 = feet * 0.3048 * 0.5
		var origins := [Vector2.ZERO, Vector2(half.x - 0.14, 0), Vector2(0, 0.1 - half.y),
			Vector2(0.14 - half.x, half.y - 0.12)]
		for base in SWEEP_BASES:
			var gap := float(base[0]) * 0.001 + 0.01
			var air := _with_base(_unit(2, [Vector3.ZERO, Vector3.ZERO], ["Aircraft"], "Wing"), base)
			var sc := _controller([air])
			for o in origins:
				for heading in _sweep_headings():
					var start := Vector3(o.x - gap / 2, 0, o.y)
					air.models[0].node.global_position = start
					air.models[1].node.global_position = start + Vector3.RIGHT * gap
					var r := CoreActivation.aircraft_move(sc, air, heading, 30.0)
					assert_bool(r.ok).override_failure_message("%s at %s heading %s: %s" % [base, o, heading, r]).is_true()
					var first: Vector3 = air.models[0].node.global_position
					var second: Vector3 = air.models[1].node.global_position
					assert_float(_overhang_in(first, base, half)).is_less(0.00001)
					assert_float(_overhang_in(second, base, half)).is_less(0.00001)
					assert_float((second - first).distance_to(Vector3.RIGHT * gap)).is_less(0.000001)
					cases += 1
		table.remove_from_group("table")
		remove_child(table)
	assert_int(cases).is_equal(1760)
