extends GdUnitTestSuite
## #183: a charge may only be declared when the production movement corridor can
## reach base contact inside the granted band. A rejected declaration must leave
## the board untouched and let the normal action tree choose a useful fallback.

const IN2M := 0.0254
const FULL_HEIGHT_WALL := [[Vector2(0.18, -0.60), Vector2(0.18, 0.60)]]


func before_test() -> void:
	SoloController.fast_planner = false
	SoloController.fast_planner_guard = SoloController.FAST_PLANNER_GUARD


func after_test() -> void:
	OS.unset_environment("NML_AIFIX")
	OS.unset_environment("NML_EVAL_VARIANT")
	AiPlanner.opener_by_finish = false
	AiPlanner.no_end_threat = false
	BattleSim.morale_by_probability = false
	BattleSim.reply_v2 = false
	BattleSim.reply_skip_activated = false
	BattleSim.reply_hold_gate = false


func _unit(pid: int, unit_name: String, positions: Array, base: Dictionary = {}) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = unit_name.to_lower().replace(" ", "_")
	unit.unit_properties = {
		"player_id": pid,
		"name": unit_name,
		"quality": 4,
		"defense": 4,
		"special_rules": [],
		"base_is_oval": bool(base.get("oval", false)),
		"base_width_mm": int(base.get("width_mm", 32)),
		"base_depth_mm": int(base.get("depth_mm", 32)),
		"base_size_round": int(base.get("round_mm", 32)),
	}
	for position in positions:
		var model := ModelInstance.new()
		model.is_alive = true
		model.unit = unit
		var node := Node3D.new()
		add_child(node)
		node.global_position = position
		model.node = node
		unit.models.append(model)
	return unit


func _arm(unit: GameUnit, weapons: Array) -> void:
	var source := OPRApiClient.OPRUnit.new()
	for spec in weapons:
		var weapon := OPRApiClient.OPRWeapon.new()
		weapon.name = str(spec.get("name", "Weapon"))
		weapon.range_value = int(spec.get("range", 0))
		weapon.attacks = int(spec.get("attacks", 1))
		weapon.count = 1
		source.weapons.append(weapon)
	unit.source_type = "opr"
	unit.source_data = source


func _controller(units: Array, walls: Array = []) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for unit in units:
		army.game_units[(unit as GameUnit).unit_id] = unit
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	if not walls.is_empty():
		solo.walls_provider = func() -> Array: return walls
	return solo


func _probe(solo: SoloController, attacker: GameUnit, target: GameUnit,
		band_in: float = 12.0) -> Dictionary:
	if not solo.has_method("charge_path_probe"):
		return {"reachable": true, "missing": true}
	return solo.call("charge_path_probe", attacker, target, band_in) as Dictionary


func _texts(report: Dictionary) -> String:
	var texts := PackedStringArray()
	for note in report.get("rule_notes", []):
		texts.append(str(note.get("text", note)) if note is Dictionary else str(note))
	return "\n".join(texts)


func _corridor_records(solo: SoloController) -> Array:
	return solo.decision_log.filter(func(record: Dictionary) -> bool:
		return str(record.get("rule", "")).begins_with("#183 charge declaration"))


func test_issue_183_blocked_corridor_is_rejected_before_activation_is_spent() -> void:
	var attacker := _unit(2, "Melee", [Vector3.ZERO])
	_arm(attacker, [{"name": "CCW", "range": 0, "attacks": 2}])
	var target := _unit(1, "Target", [Vector3(0.28, 0, 0)])
	var solo := _controller([attacker, target], FULL_HEIGHT_WALL)
	assert_float(CoreActivation.melee_gap_in(attacker, target)).is_less(12.0)
	assert_str(solo.charge_illegal_why(attacker, target, 12.0)).contains("corridor")
	var position_before := attacker.models[0].node.global_position
	var report := solo._act(attacker)
	assert_int(int(report.get("action", -1))).is_equal(AiDecision.Action.RUSH)
	assert_float(attacker.models[0].node.global_position.distance_to(position_before) / IN2M).is_greater(1.0)
	assert_str(_texts(report)).contains("rejected")
	assert_str(_texts(report)).contains("instead")
	assert_int(_corridor_records(solo).size()).is_equal(1)


func test_clean_lane_and_in_band_detour_remain_reachable() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])
	var target := _unit(1, "Target", [Vector3(0.28, 0, 0)])
	var clean := _controller([attacker, target])
	assert_bool(bool(_probe(clean, attacker, target)["reachable"])).is_true()

	var detour_attacker := _unit(2, "Detour Attacker", [Vector3.ZERO])
	var detour_target := _unit(1, "Detour Target", [Vector3(0.23, 0, 0)])
	var short_wall := [[Vector2(0.12, -0.035), Vector2(0.12, 0.035)]]
	var detour := _controller([detour_attacker, detour_target], short_wall)
	var probe := _probe(detour, detour_attacker, detour_target)
	assert_bool(bool(probe["reachable"])).is_true()
	var report := detour._act(detour_attacker)
	assert_int(int(report.get("action", -1))).is_equal(AiDecision.Action.CHARGE)
	assert_float(CoreActivation.melee_gap_in(detour_attacker, detour_target)) \
		.is_less_equal(SeparationChecker.BASE_CONTACT_EPSILON_INCHES)


func test_oval_target_uses_live_base_shape_in_corridor_probe() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])
	var target := _unit(1, "Land Train", [Vector3(0.31, 0, 0)],
		{"oval": true, "width_mm": 50, "depth_mm": 100})
	var solo := _controller([attacker, target], FULL_HEIGHT_WALL)
	assert_float(CoreActivation.melee_gap_in(attacker, target)).is_less(12.0)
	var probe := _probe(solo, attacker, target)
	assert_bool(bool(probe.get("missing", false))).is_false()
	assert_bool(bool(probe["reachable"])).is_false()


func test_rejected_probe_is_pure() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])
	var target := _unit(1, "Target", [Vector3(0.28, 0, 0)])
	var solo := _controller([attacker, target], FULL_HEIGHT_WALL)
	solo.last_flow_order = [3, 1]
	solo.last_move_paths = [{"sentinel": true}]
	solo.decision_log = [{"kind": "sentinel"}]
	solo._rng.seed = 183
	var digest_before := solo.state_digest()
	var decisions_before := solo.decision_log.duplicate(true)
	var flow_before := solo.last_flow_order.duplicate()
	var paths_before := solo.last_move_paths.duplicate(true)
	var rng_before: int = solo._rng.state
	var probe := _probe(solo, attacker, target)
	assert_bool(bool(probe.get("missing", false))).is_false()
	assert_bool(bool(probe["reachable"])).is_false()
	assert_str(solo.state_digest()).is_equal(digest_before)
	assert_array(solo.decision_log).is_equal(decisions_before)
	assert_array(solo.last_flow_order).is_equal(flow_before)
	assert_array(solo.last_move_paths).is_equal(paths_before)
	assert_int(solo._rng.state).is_equal(rng_before)


func test_rejected_charge_keeps_a_legal_ranged_volley() -> void:
	var attacker := _unit(2, "Hybrid", [Vector3.ZERO])
	_arm(attacker, [
		{"name": "Rifle", "range": 24, "attacks": 2},
		{"name": "CCW", "range": 0, "attacks": 3},
	])
	var target := _unit(1, "Target", [Vector3(0.28, 0, 0)])
	var solo := _controller([attacker, target], FULL_HEIGHT_WALL)
	var report := solo._act(attacker)
	assert_int(int(report.get("action", -1))).is_not_equal(AiDecision.Action.CHARGE)
	assert_bool(bool(report.get("can_shoot", false))).is_true()
	assert_str(_texts(report)).contains("instead")
	assert_int(_corridor_records(solo).size()).is_equal(1)


func test_blocked_corridor_does_not_claim_a_shooting_tree_charge_refusal() -> void:
	var attacker := _unit(2, "Shooter", [Vector3.ZERO])
	_arm(attacker, [
		{"name": "Rifle", "range": 24, "attacks": 2},
		{"name": "CCW", "range": 0, "attacks": 2},
	])
	var target := _unit(1, "Target", [Vector3(0.28, 0, 0)])
	var solo := _controller([attacker, target], FULL_HEIGHT_WALL)
	assert_bool(bool(_probe(solo, attacker, target)["reachable"])).is_false()
	var report := solo._act(attacker)
	assert_int(int(report.get("action", -1))).is_not_equal(AiDecision.Action.CHARGE)
	assert_bool(bool(report.get("can_shoot", false))).is_true()
	assert_str(_texts(report)).not_contains("rejected")
	assert_array(_corridor_records(solo)).is_empty()


func test_rejected_charge_record_says_which_clause_refused() -> void:
	# A refusal must name WHY: the measured arc/remaining/residual and the failed clause(s),
	# not only gap and band (the play-test Hounds refusal could not be attributed).
	var attacker := _unit(2, "Melee", [Vector3.ZERO])
	_arm(attacker, [{"name": "CCW", "range": 0, "attacks": 2}])
	var target := _unit(1, "Target", [Vector3(0.28, 0, 0)])
	var solo := _controller([attacker, target], FULL_HEIGHT_WALL)
	solo._act(attacker)
	var records := _corridor_records(solo)
	assert_int(records.size()).is_equal(1)
	var data: Dictionary = (records[0] as Dictionary)["data"]
	for key in ["arc_in", "remaining_in", "residual_in", "failed_clauses"]:
		assert_bool(data.has(key)).is_true()
	assert_float(float(data.get("arc_in", -1.0))).is_greater_equal(0.0)
	assert_float(float(data.get("residual_in", -1.0))).is_greater(0.0)
	var failed := str(data.get("failed_clauses", "")).split(",")
	assert_array(failed).is_not_empty()
	for name in failed:
		assert_array(["arc_over_band", "residual_over_engage", "residual_over_remaining"]).contains([name])


## Stop at intent dispatch so the declaration comparison leaves the board untouched.
class DeclProbe extends SoloController:
	func execute_intent(intent: Dictionary, _report: Dictionary) -> Dictionary:
		return intent


func _probe_controller(units: Array, walls: Array = []) -> DeclProbe:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for unit in units:
		army.game_units[(unit as GameUnit).unit_id] = unit
	army.current_round = 1
	var solo: DeclProbe = auto_free(DeclProbe.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	if not walls.is_empty():
		solo.walls_provider = func() -> Array: return walls
	return solo


func _probe_witness(kind: String) -> Array:
	var attacker: GameUnit
	var target: GameUnit
	var walls: Array = []
	match kind:
		"tied":
			attacker = _unit(2, "Charger", [Vector3(-0.01, 0, 0), Vector3(0.01, 0, 0)])
			target = _unit(1, "Target", [Vector3(0, 0, 0.28)])
		"missing":
			attacker = _unit(2, "Charger", [Vector3.ZERO])
			target = _unit(1, "Target", [Vector3(0.28, 0, 0)])
			target.models[0].node = null
		"coincident":
			attacker = _unit(2, "Charger", [Vector3.ZERO])
			target = _unit(1, "Target", [Vector3.ZERO])
		"tiny":
			attacker = _unit(2, "Charger", [Vector3.ZERO])
			target = _unit(1, "Target", [Vector3(0.000005, 0, 0)])
		"legal":
			attacker = _unit(2, "Charger", [Vector3.ZERO])
			target = _unit(1, "Target", [Vector3(0.28, 0, 0)])
		"blocked":
			attacker = _unit(2, "Charger", [Vector3.ZERO])
			target = _unit(1, "Target", [Vector3(0.28, 0, 0)])
			walls = FULL_HEIGHT_WALL
	_arm(attacker, [{"name": "CCW", "range": 0, "attacks": 2}])
	_arm(target, [{"name": "CCW", "range": 0, "attacks": 2}])
	return [_probe_controller([attacker, target], walls), attacker, target]


## GF 3.6.1 p.1 Movement 107–112, p.1 Difficult Terrain 143–145 and p.1 Melee 152–155.
## The probe permission is the table's `gap != INF and dir != ZERO` over the nearest shape pair.
func test_core_charge_needs_probe_matches_the_table_on_every_witness() -> void:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_object(core).override_failure_message("NmlCore extension is not loaded").is_not_null()
	assert_bool(core.has_method("charge_needs_probe")) \
		.override_failure_message("NmlCore.charge_needs_probe is missing").is_true()
	if not core.has_method("charge_needs_probe"):
		return
	var epoch := AiActRecorder.rules_epoch
	for row in [
		["tied", true, true, "", AiDecision.Action.CHARGE, ""],
		["missing", false, true, "band", AiDecision.Action.RUSH, "out of charge band"],
		["coincident", false, true, "", AiDecision.Action.CHARGE, ""],
		["tiny", false, true, "", AiDecision.Action.CHARGE, ""],
		["legal", true, true, "", AiDecision.Action.CHARGE, ""],
		["blocked", true, false, "corridor", AiDecision.Action.RUSH, "corridor cannot reach contact"],
	]:
		var kind: String = row[0]
		var witness := _probe_witness(kind)
		var solo: DeclProbe = witness[0]
		var attacker: GameUnit = witness[1]
		var target: GameUnit = witness[2]
		var band := 12.0
		var gap := CoreActivation.melee_gap_in(attacker, target)
		var nearest := solo.nearest_charge_vector(attacker, target)
		var live_probe: bool = float(nearest.get("gap", INF)) != INF \
			and nearest.get("dir", Vector2.ZERO) != Vector2.ZERO
		var live_core: Object = solo._core_node_ready()
		var h := CoreActivation.capture_sc(solo)
		assert_int(h).override_failure_message("%s capture failed" % kind).is_not_equal(0)
		var live_gate := CoreActivation.charge_gate(solo, attacker, target, band, gap, h)
		var core_probe: bool = live_core.charge_needs_probe(h, attacker.unit_id, target.unit_id)
		var core_gate: Dictionary = live_core.charge_gate(h, attacker.unit_id, target.unit_id, band, gap,
			solo.unit_centre(attacker), solo.unit_centre(target), core_probe, epoch)
		live_core.release(h)
		assert_bool(core_probe).override_failure_message("%s probe" % kind).is_equal(bool(row[1]))
		assert_bool(core_probe).override_failure_message("%s live probe" % kind).is_equal(live_probe)
		assert_bool(bool(core_gate.get("ok", false))) \
			.override_failure_message("%s gate %s" % [kind, core_gate]).is_true()
		assert_bool(bool(core_gate["reachable"])).override_failure_message("%s reachable" % kind) \
			.is_equal(bool(row[2]))
		assert_str(str(core_gate["clause"])).override_failure_message("%s clause" % kind).is_equal(str(row[3]))
		assert_bool(bool(live_gate["reachable"])).override_failure_message("%s live reachable" % kind) \
			.is_equal(bool(core_gate["reachable"]))
		assert_str(str(live_gate["clause"])).override_failure_message("%s live clause" % kind) \
			.is_equal(str(core_gate["clause"]))
		assert_bool(bool(live_gate["probed"])).override_failure_message("%s live probed" % kind) \
			.is_equal(bool(core_gate["probed"]))
		var live_why := solo.charge_illegal_why(attacker, target, band)
		if str(row[5]).is_empty():
			assert_str(live_why).override_failure_message("%s why" % kind).is_empty()
		else:
			assert_str(live_why).override_failure_message("%s why" % kind).contains(str(row[5]))
		var intent := solo._act(attacker)
		assert_int(int(intent.get("action", -1))).override_failure_message("%s action" % kind) \
			.is_equal(int(row[4]))
		solo.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
		solo._planner_intent = {"unit": attacker, "round": solo._current_round(), "target": target,
			"action": {"kind": AiDecision.Action.CHARGE}, "expectation": {"before": 0.4, "after": 0.5},
			"why": "adopted charge"}
		var adopted := solo._act(attacker)
		assert_int(int(adopted.get("action", -1))).override_failure_message("%s adopted" % kind) \
			.is_equal(int(row[4]))

