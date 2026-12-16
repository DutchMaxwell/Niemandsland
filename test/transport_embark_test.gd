extends GdUnitTestSuite
## Transport(X) embark STATE layer (NML-105 S1): capacity gate, save-stable id state, model
## parking metas and the choke-point signal — without trays (the slot allocator has its own
## suite; with no tray registered the models keep their spot, which is exactly the warn path).


var _mgr: OPRArmyManager
var _signals: Array = []


func before_test() -> void:
	_mgr = auto_free(OPRArmyManager.new())
	_signals = []
	_mgr.unit_embark_changed.connect(func(u, t, e): _signals.append([u, t, e]))


func _unit(id: String, n: int, rules: Array, pid: int = 1) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = id
	u.unit_properties = {"player_id": pid, "special_rules": rules, "name": id}
	for i in range(n):
		var m: ModelInstance = ModelInstance.new()
		m.unit = u
		m.node = auto_free(Node3D.new())
		add_child(m.node)   # global_transform needs the tree (stash/restore path)
		u.models.append(m)
	_mgr.game_units[id] = u
	return u


func test_book_squad_fills_the_apc_exactly() -> void:
	var apc := _unit("apc", 1, ["Transport(11)", "Tough(6)"])
	var squad := _unit("squad", 10, [])
	var hero := _unit("hero", 1, ["Hero", "Tough(3)"])
	squad.unit_properties["attached_heroes"] = [hero]
	assert_int(_mgr.unit_embark_spaces(squad)).is_equal(11)   # book example: 10 + Tough(3) hero
	assert_bool(bool(_mgr.can_embark(squad, apc).get("ok"))).is_true()
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	assert_int(_mgr.transport_used_spaces(apc)).is_equal(11)
	# Full: not even a single extra model fits.
	var one := _unit("one", 1, [])
	var gate: Dictionary = _mgr.can_embark(one, apc)
	assert_bool(bool(gate.get("ok"))).is_false()
	assert_str(str(gate.get("reason"))).contains("not enough space")


func test_the_gate_refuses_a_non_hero_unit_above_tough_three() -> void:
	# Rules 3.6 (GF Beginner's Guide v3.6.0 p.15): non-Heroes ride up to Tough(3) only.
	var apc := _unit("apc", 1, ["Transport(12)", "Tough(6)"])
	var brute := _unit("brute", 1, ["Tough(4)"])
	var gate: Dictionary = _mgr.can_embark(brute, apc)
	assert_bool(bool(gate.get("ok"))).override_failure_message("a Tough(4) non-Hero got a seat: %s" % str(gate)).is_false()
	assert_str(str(gate.get("reason"))).contains("cannot be transported")
	# CONTROL: a Tough(3) non-Hero fits (3 of 12 seats) and a Tough(4) Hero fits (1 seat).
	var big := _unit("big", 1, ["Tough(3)"])
	assert_bool(bool(_mgr.can_embark(big, apc).get("ok"))).is_true()
	var hero := _unit("hero4", 1, ["Hero", "Tough(4)"])
	assert_bool(bool(_mgr.can_embark(hero, apc).get("ok"))).is_true()


func test_state_roundtrip_sets_and_clears_everything() -> void:
	var apc := _unit("apc", 1, ["Transport(6)"])
	var squad := _unit("squad", 3, [])
	var spot: Vector3 = Vector3(1.0, 0.0, 2.0)
	(squad.models[0] as ModelInstance).node.global_position = spot
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	assert_object(_mgr.transport_of(squad)).is_same(apc)
	assert_bool(_mgr.cargo_units(apc).has(squad)).is_true()
	assert_bool(bool((squad.models[0] as ModelInstance).node.get_meta("embarked", false))).is_true()
	# Double-embark blocked; embark into a second transport blocked.
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_false()
	var apc2 := _unit("apc2", 1, ["Transport(6)"])
	assert_str(str(_mgr.can_embark(squad, apc2).get("reason"))).contains("already embarked")
	# Disembark clears state + metas; the 6" placer owns the exit position (near the APC's
	# node at the origin — NOT the old table spot).
	assert_bool(_mgr.set_unit_embarked(squad, null, false)).is_true()
	assert_object(_mgr.transport_of(squad)).is_null()
	assert_int(_mgr.transport_used_spaces(apc)).is_equal(0)
	assert_bool((squad.models[0] as ModelInstance).node.has_meta("embarked")).is_false()
	assert_bool((squad.models[0] as ModelInstance).node.has_meta("embark_return_transform")).is_false()
	var exit_p: Vector3 = (squad.models[0] as ModelInstance).node.global_position
	assert_float(exit_p.distance_to((apc.models[0] as ModelInstance).node.global_position)).is_less(
		6.0 * 0.0254 + 0.08)
	# Signal fired once per flip, with the right direction.
	assert_int(_signals.size()).is_equal(2)
	assert_bool(bool(_signals[0][2])).is_true()
	assert_bool(bool(_signals[1][2])).is_false()


func test_untransportable_and_non_transport_gates() -> void:
	var apc := _unit("apc", 1, ["Transport(11)"])
	var walker := _unit("walker", 1, ["Tough(12)"])
	var gate: Dictionary = _mgr.can_embark(walker, apc)
	assert_bool(bool(gate.get("ok"))).is_false()
	assert_str(str(gate.get("reason"))).contains("cannot be transported")
	var grunt := _unit("grunt", 1, [])
	var not_a_bus := _unit("tank", 1, ["Tough(6)"])
	assert_str(str(_mgr.can_embark(grunt, not_a_bus).get("reason"))).contains("not a transport")
	# A transport that is itself embarked may not receive cargo.
	var big := _unit("big", 1, ["Transport(20)"])
	var small_bus := _unit("bus", 1, ["Transport(6)", "Tough(3)", "Hero"])
	assert_bool(_mgr.set_unit_embarked(small_bus, big, true)).is_true()
	assert_str(str(_mgr.can_embark(grunt, small_bus).get("reason"))).contains("itself embarked")


class BoundaryExit extends RefCounted:
	var core := CoreActivation.rules_core()
	var radius_m := 0.07020001
	var calls := 0

	func passenger_exit(origin: Vector3, transport_r: float, heading: float,
			radii: PackedFloat64Array, blockers: PackedFloat64Array) -> PackedVector3Array:
		calls += 1
		# Scene bases have whole millimetres. Supply the fractional boundary at the core call.
		radii[0] = radius_m
		return core.passenger_exit(origin, transport_r, heading, radii, blockers)

	func passenger_action(fits: bool, placed: bool, has_foe: bool, preferred_move: int) -> Dictionary:
		return core.passenger_action(fits, placed, has_foe, preferred_move)


func test_solo_uses_the_complete_core_exit_at_the_six_inch_boundary() -> void:
	var apc := _unit("apc", 1, ["Transport(6)"], 2)
	var squad := _unit("squad", 1, [], 2)
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	var sc: SoloController = auto_free(SoloController.new())
	sc.setup(_mgr, null, null, 1, 2)
	var probe := BoundaryExit.new()
	AiEv.core = probe
	var refused := sc._act_disembark(squad)
	AiEv.core = probe.core
	assert_int(probe.calls).is_equal(1)
	assert_bool(refused.disembarked).is_false()
	assert_object(_mgr.transport_of(squad)).is_same(apc)
	assert_bool(squad.models[0].node.get_meta("embarked", false)).is_true()
	# GF 3.6.1 p.2 Transport. Diameter 140.4 mm plus the 12 mm gap is exactly 6 inches.
	probe.radius_m = 0.0702
	AiEv.core = probe
	var allowed := sc._act_disembark(squad)
	AiEv.core = probe.core
	assert_int(probe.calls).is_equal(2)
	assert_bool(allowed.disembarked).is_true()
	assert_vector(squad.models[0].node.global_position).is_equal_approx(Vector3.FORWARD * 0.0982, Vector3.ONE * 0.000001)


func test_passenger_exit_matches_the_ordered_slots_around_a_blocker() -> void:
	var apc := _unit("apc", 1, ["Transport(11)"])
	var squad := _unit("squad", 10, [])
	var obstacle := _unit("blocker", 1, [])
	var centre := Vector3(0.25, 0.1, -0.5)
	apc.models[0].node.global_position = centre
	_unit("target", 1, [], 2).models[0].node.global_position = centre + Vector3.RIGHT
	var sc: SoloController = auto_free(SoloController.new())
	sc.setup(_mgr, null, null, 2, 1)
	var core := CoreActivation.rules_core()
	var radii := PackedFloat64Array()
	radii.resize(10)
	radii.fill(0.016)
	for block in [false, true]:
		assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
		var pos := centre + Vector3(0.044, 0, 0) if block else centre + Vector3.UP
		obstacle.models[0].node.global_position = pos
		var live := _mgr.disembark_positions(apc, squad, centre + Vector3.RIGHT)
		assert_int(live.size()).is_equal(10)
		assert_bool(live[0] == centre + Vector3(0.044, 0, 0)).is_equal(not block)
		assert_bool(core.has_method("passenger_exit")).is_true()
		if core.has_method("passenger_exit"):
			var blockers := PackedFloat64Array([centre.x, centre.y, centre.z, 0.016, pos.x, pos.y, pos.z, 0.016])
			var slots: PackedVector3Array = core.passenger_exit(centre, 0.016, 0.0, radii, blockers)
			assert_array(Array(slots)).is_equal(live)
		assert_bool(sc._act_disembark(squad).disembarked).is_true()
		for i in live.size():
			assert_vector(squad.models[i].node.global_position).is_equal(live[i])


func test_a_joined_model_without_an_exit_keeps_the_whole_unit_aboard() -> void:
	var apc := _unit("apc", 1, ["Transport(6)"], 2)
	var squad := _unit("squad", 1, [], 2)
	var hero := _unit("hero", 1, ["Hero"], 2)
	hero.unit_properties["base_size_round"] = 141
	squad.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = squad
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	apc.is_activated = true
	_mgr.current_round = 1
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(_mgr, null, null, 1, 2)
	assert_object(sc.activate_next_ai_unit()).is_same(squad)
	assert_bool(sc.last_report.disembarked).is_false()
	assert_object(_mgr.transport_of(squad)).is_same(apc)
	for member in [squad, hero]:
		assert_bool(member.models[0].node.get_meta("embarked", false)).is_true()
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("passenger_exit")).is_true()
	if core.has_method("passenger_exit"):
		var blockers := PackedFloat64Array([0, 0, 0, 0.016])
		var radii := PackedFloat64Array([0.016, 0.0705])
		assert_int(core.passenger_exit(Vector3.ZERO, 0.016, -PI / 2, radii, blockers).size()).is_zero()


func test_disembark_placer_forms_legally_within_six_inches() -> void:
	var apc := _unit("apc", 1, ["Transport(11)"])
	(apc.models[0] as ModelInstance).node.global_position = Vector3(2.0, 0.0, 2.0)
	var squad := _unit("squad", 6, [])
	for i in range(6):
		(squad.models[i] as ModelInstance).node.global_position = Vector3(0.1 * i, 0.0, 0.0)
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	assert_bool(_mgr.set_unit_embarked(squad, null, false)).is_true()
	var zone: float = 6.0 * 0.0254
	var t_pos: Vector3 = (apc.models[0] as ModelInstance).node.global_position
	var pts: Array = []
	for m in squad.models:
		var p: Vector3 = (m as ModelInstance).node.global_position
		pts.append(p)
		# Fully within 6" of the transport (bounding-circle contract; radii add slack, so gate
		# on centre distance <= zone + a generous transport-base allowance).
		assert_float(p.distance_to(t_pos)).is_less(zone + 0.08)
	# No two placed bases overlap (default base radius pair distance).
	for i in range(pts.size()):
		for j in range(i + 1, pts.size()):
			assert_float((pts[i] as Vector3).distance_to(pts[j] as Vector3)).is_greater(
				2.0 * SeparationChecker.DEFAULT_BASE_RADIUS_M - 0.002)


func test_disembark_placer_avoids_a_blocking_base() -> void:
	var apc := _unit("apc", 1, ["Transport(6)"])
	(apc.models[0] as ModelInstance).node.global_position = Vector3.ZERO
	var enemy := _unit("enemy", 1, [], 2)
	# The enemy stands exactly on the default exit bearing (transport facing -Z).
	(enemy.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, -0.06)
	var grunt := _unit("grunt", 1, [])
	assert_bool(_mgr.set_unit_embarked(grunt, apc, true)).is_true()
	assert_bool(_mgr.set_unit_embarked(grunt, null, false)).is_true()
	var p: Vector3 = (grunt.models[0] as ModelInstance).node.global_position
	assert_float(p.distance_to((enemy.models[0] as ModelInstance).node.global_position)).is_greater(
		2.0 * SeparationChecker.DEFAULT_BASE_RADIUS_M - 0.002)


func test_destroyed_transport_spills_cargo_shaken_at_its_last_table_spot() -> void:
	var spills: Array = []
	_mgr.transport_cargo_spilled.connect(func(t, s): spills.append([t, s]))
	var apc := _unit("apc", 1, ["Transport(11)", "Tough(6)"])
	var apc_model := apc.models[0] as ModelInstance
	var wreck_spot := Vector3(3.0, 0.0, -1.0)
	apc_model.node.global_position = wreck_spot
	apc_model.node.set_meta("model_instance", apc_model)
	var squad := _unit("squad", 4, [])
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	# The killing blow: the model dies and runs through the dead-parking choke point.
	apc_model.is_alive = false
	_mgr.set_loose_model_dead(apc_model.node, 1, true, "apc")
	# Cargo spilled: disembarked, Shaken, placed near the WRECK spot (not the tray), signal fired.
	assert_object(_mgr.transport_of(squad)).is_null()
	assert_bool(squad.is_shaken).is_true()
	assert_int(spills.size()).is_equal(1)
	for m in squad.models:
		var p: Vector3 = (m as ModelInstance).node.global_position
		assert_float(p.distance_to(wreck_spot)).is_less(6.0 * 0.0254 + 0.08)
		assert_bool((m as ModelInstance).node.has_meta("embarked")).is_false()


func test_restore_after_load_reparks_and_spots_survive_the_save() -> void:
	var apc := _unit("apc", 1, ["Transport(6)"])
	var squad := _unit("squad", 2, [])
	var spot := Vector3(1.5, 0.0, 0.5)
	(squad.models[0] as ModelInstance).node.global_position = spot
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	# The pre-embark spots ride unit_properties — exactly what a save serializes.
	var spots: Array = squad.unit_properties.get("embark_return_spots", [])
	assert_int(spots.size()).is_equal(2)
	assert_float(float((spots[0] as Array)[0])).is_equal_approx(spot.x, 0.001)
	# Simulate the load: runtime metas are gone, props survived.
	for m in squad.models:
		(m as ModelInstance).node.remove_meta("embarked")
	_mgr.restore_embarked_after_load()
	for m in squad.models:
		assert_bool(bool((m as ModelInstance).node.get_meta("embarked", false))).is_true()
	assert_object(_mgr.transport_of(squad)).is_same(apc)
	# And the state still unwinds cleanly after the restore.
	assert_bool(_mgr.set_unit_embarked(squad, null, false)).is_true()
	assert_bool(squad.unit_properties.has("embark_return_spots")).is_false()


# ===== S1.5 (community #160): loading an AMBUSH transport during deployment =====

func test_embark_clears_the_cargos_own_ambush_reserve() -> void:
	# Cargo rides its TRANSPORT's reserve — never its own. A unit flagged for Ambush that
	# embarks must lose the flag, or both arrival loops would ALSO place it on the table
	# (double arrival); the transport keeps its reserve and carries the cargo inside.
	var apc := _unit("apc", 1, ["Transport(6)", "Ambush"])
	var squad := _unit("squad", 3, ["Ambush"])
	squad.unit_properties["ambush_reserve"] = true
	apc.unit_properties["ambush_reserve"] = true
	assert_bool(_mgr.set_unit_embarked(squad, apc, true)).is_true()
	assert_bool(bool(squad.unit_properties.get("ambush_reserve", false))).is_false()
	assert_bool(bool(apc.unit_properties.get("ambush_reserve", false))).is_true()
	assert_object(_mgr.transport_of(squad)).is_same(apc)


func test_reserve_transport_is_offered_only_during_deployment() -> void:
	# The radial's embark resolver: a transport waiting in Ambush reserve is loadable WITHOUT
	# the 1" table reach while deploying ("Transports may deploy with units inside") — and
	# NOT in play, where a reserve-embark would be a free un-deploy teleport.
	var apc := _unit("apc", 1, ["Transport(6)"])
	apc.unit_properties["ambush_reserve"] = true
	var squad := _unit("squad", 3, [])
	# The squad stands far from the (tray-parked) transport — the 1" reach path must NOT
	# fire; only the reserve door may offer the embark.
	for m in squad.models:
		(m as ModelInstance).node.global_position = Vector3(2.0, 0, 0)
	var radial: RadialMenuController = auto_free(RadialMenuController.new())
	radial.army_manager = _mgr
	_mgr.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	# Two-truck-choice wave: the singular helper became _embark_targets_for (Array).
	assert_array(radial._embark_targets_for(squad)).contains([apc])
	_mgr.game_phase = OPRArmyManager.GamePhase.PLAYING
	assert_array(radial._embark_targets_for(squad)).is_empty()
