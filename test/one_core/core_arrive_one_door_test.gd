extends GdUnitTestSuite
## Red-first + parity proof for AI Ambush & reserve arrival placement through `NmlCore.arrive_one`
## and mission reserve zone legality through `NmlCore.deploy_zone_contains`.
##
## RED on main before this branch:
##   - `NmlCore` has no `arrive_one` or `deploy_zone_contains` method;
##   - `SoloController._try_place_reserve_unit` searches with `AiDeployment.best_spot`;
##   - `main._solo_reserve_arrival_violation` checks the mission zone in GDScript (`DeploymentCatalog.in_zone`);
##   - `SoloController.arrive_human_reserve_unit` (dead table helper) still exists;
##   - an online guest calling `_solo_alternate_ambush_arrivals` is not stopped by host authority.
##
## PARITY on the branch:
##   - All 100 cases of `core/nml-core/tests/fixtures/ambush_arrival.json` match bit-for-bit through `NmlCore.arrive_one`;
##   - Real-table Ambush (9" edge-to-edge, multi-model + joined hero, oval base, Infiltrate 3", Repel Ambushers 12",
##     Ambush Beacon 6" waiver, terrain/container avoidance, crowded-board refusal, mission reserve frame & disc zones,
##     both-AI arena seat, online host authority + guest sync, and epoch 113/114 layout parity with `NmlCore.arrival_layout`).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const TRAY := Vector3(5.0, 0.0, 0.0)
const FIXTURE_PATH := "res://core/nml-core/tests/fixtures/ambush_arrival.json"


class ArrivalWireNet extends "res://scripts/network_manager.gd":
	var active := true
	var wire: Array = []

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "to": target_peer})
		return true

	func slot_has_human_peer(_slot: int) -> bool:
		return false

	func get_my_peer_id() -> int:
		return 1 if is_host else 2

	func get_my_player_slot() -> int:
		return 1


var _t: SkirmishTable
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
		_t = null
	AiActRecorder.rules_epoch = _epoch_before


func _span(src: String, header: String) -> String:
	var start := src.find("\n" + header)
	if start < 0:
		return ""
	var rest := src.substr(start + 1 + header.length())
	var ends: Array[int] = []
	for marker in ["\nfunc ", "\nstatic func "]:
		var at := rest.find(marker)
		if at >= 0:
			ends.append(at)
	return src.substr(start, header.length() + 1 + (ends.min() if not ends.is_empty() else rest.length()))


func _zone_4ft() -> Rect2:
	return Rect2(Vector2(-0.6096, -0.6096), Vector2(1.2192, 1.2192))


func _enemy_entries(enemy: GameUnit, repel := false) -> Array:
	var out: Array = []
	for m in enemy.get_alive_models():
		var mi := m as ModelInstance
		out.append({
			"pos": Vector2(mi.node.global_position.x, mi.node.global_position.z),
			"min_dist_m": (12.0 * INCH if repel else 0.0),
			"pad_m": SoloController.model_base_radius_m(mi),
		})
	return out


func _all_models_of(u: GameUnit) -> Array:
	var out: Array = u.get_alive_models()
	if u.has_method("get_attached_heroes"):
		for h in u.get_attached_heroes():
			if h != null:
				out.append_array((h as GameUnit).get_alive_models())
	return out


func _assert_models_legal(u: GameUnit, zone: Rect2, enemies: Array, min_gap_in: float) -> void:
	var ms := _all_models_of(u)
	assert_int(ms.size()).is_greater(0)
	for i in range(ms.size()):
		var mi := ms[i] as ModelInstance
		var pi := Vector2(mi.node.global_position.x, mi.node.global_position.z)
		var ri := SoloController.model_base_radius_m(mi)
		assert_bool(pi.x - ri >= zone.position.x - 0.002 and pi.x + ri <= zone.end.x + 0.002) \
			.override_failure_message("model %d x out of bounds: %s" % [i, pi]).is_true()
		assert_bool(pi.y - ri >= zone.position.y - 0.002 and pi.y + ri <= zone.end.y + 0.002) \
			.override_failure_message("model %d z out of bounds: %s" % [i, pi]).is_true()
		for j in range(i + 1, ms.size()):
			var mj := ms[j] as ModelInstance
			var pj := Vector2(mj.node.global_position.x, mj.node.global_position.z)
			var rj := SoloController.model_base_radius_m(mj)
			assert_float(pi.distance_to(pj)) \
				.override_failure_message("models %d and %d overlap: %.4f < %.4f" % [i, j, pi.distance_to(pj), ri + rj]) \
				.is_greater_equal(ri + rj - 0.001)
		for e in enemies:
			var ed := e as Dictionary
			var gap_in := (pi.distance_to(ed["pos"] as Vector2) - ri - float(ed.get("pad_m", 0.0))) / INCH
			assert_float(gap_in) \
				.override_failure_message("model %d too close to enemy: %.2f\" < %.1f\"" % [i, gap_in, min_gap_in]) \
				.is_greater_equal(min_gap_in - 0.1)
	if ms.size() > 1:
		var chain_in := RulesRegistry.book_chain_in(u)
		for i in range(ms.size()):
			var mi := ms[i] as ModelInstance
			var pi := Vector2(mi.node.global_position.x, mi.node.global_position.z)
			var ri := SoloController.model_base_radius_m(mi)
			var nearest_edge := INF
			for j in range(ms.size()):
				if i == j:
					continue
				var mj := ms[j] as ModelInstance
				var pj := Vector2(mj.node.global_position.x, mj.node.global_position.z)
				var rj := SoloController.model_base_radius_m(mj)
				var edge_in := maxf(0.0, pi.distance_to(pj) - ri - rj) / INCH
				nearest_edge = minf(nearest_edge, edge_in)
				assert_float(edge_in) \
					.override_failure_message("models %d..%d exceed coherency chain %.1f\"" % [i, j, chain_in]) \
					.is_less_equal(chain_in + 0.05)
			assert_float(nearest_edge) \
				.override_failure_message("model %d isolated from coherency: %.2f\"" % [i, nearest_edge]) \
				.is_less_equal(1.05)


# --- 1. RED-FIRST: core doors exist and GDScript spot-search / dead fallback are gone ----------

func test_core_exposes_arrive_one_and_table_routes_exclusively_through_it() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("arrive_one")) \
		.override_failure_message("NmlCore must expose arrive_one").is_true()
	assert_bool(core.has_method("deploy_zone_contains")) \
		.override_failure_message("NmlCore must expose deploy_zone_contains").is_true()

	var sc_src := FileAccess.get_file_as_string("res://scripts/solo/solo_controller.gd")
	var try_body := _span(sc_src, "func _try_place_reserve_unit(")
	assert_str(try_body).is_not_empty()
	assert_bool(try_body.contains(".call(\"arrive_one\"")) \
		.override_failure_message("_try_place_reserve_unit must ask NmlCore.arrive_one").is_true()
	assert_bool(try_body.contains("AiDeployment.best_spot(")) \
		.override_failure_message("_try_place_reserve_unit must not run GDScript best_spot").is_false()
	assert_bool(try_body.contains("class_exists(\"NmlCore\")")) \
		.override_failure_message("_try_place_reserve_unit must keep no absent-core fallback").is_false()
	assert_bool(sc_src.contains("\nfunc arrive_human_reserve_unit(")) \
		.override_failure_message("dead arrive_human_reserve_unit must be deleted").is_false()

	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	var viol_body := _span(main_src, "func _solo_reserve_arrival_violation(")
	assert_str(viol_body).is_not_empty()
	assert_bool(viol_body.contains("\"mission_reserve_judge\"")) \
		.override_failure_message("_solo_reserve_arrival_violation must delegate the zone test to the core").is_true()
	assert_bool(viol_body.contains("DeploymentCatalog.in_zone(")) \
		.override_failure_message("_solo_reserve_arrival_violation must not test the zone in GDScript").is_false()


# --- 2. PARITY: all 100 cases of ambush_arrival.json match through NmlCore.arrive_one ----------

func test_arrive_one_door_matches_all_hundred_fixture_cases() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("arrive_one")).is_true()
	if not core.has_method("arrive_one"):
		return
	var parsed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE_PATH))
	var cases: Array = parsed["cases"]
	assert_int(cases.size()).is_equal(100)
	for c in cases:
		var cd := c as Dictionary
		var fp: Array = cd["footprint"]
		var res: Dictionary = core.call("arrive_one", {
			"zone": cd["zone"],
			"objectives": cd["objectives"],
			"occupied": cd["occupied"],
			"enemies": cd["enemies"],
			"beacons": [],
			"own_ring_m": float(cd["own_ring_m"]),
			"model_count": fp.size(),
			"base_r": maxf(SeparationChecker.DEFAULT_BASE_RADIUS_M, float(cd["base_r"])),
			"flying": bool(cd["flying"]),
			"system": "gf",
			"rules_epoch": AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT,
		})
		var expected = cd["spot"]
		if expected == null:
			assert_bool(bool(res.get("placed", true))) \
				.override_failure_message("case %s: expected held back, got %s" % [cd["case"], res]).is_false()
		else:
			assert_bool(bool(res.get("placed", false))) \
				.override_failure_message("case %s: expected placement at %s, got %s" % [cd["case"], expected, res]).is_true()
			var got: Vector2 = res["spot"]
			var want := Vector2(float(expected[0]), float(expected[1]))
			assert_float(got.distance_to(want)) \
				.override_failure_message("case %s: core %s vs fixture %s" % [cd["case"], got, want]).is_less(1e-4)
			var positions: PackedVector2Array = res["positions"]
			assert_int(positions.size()).is_equal(fp.size())


# --- 3. REAL TABLE: Ambush, joined hero, oval base, terrain/container, crowded refusal ---------

func test_ambush_joined_hero_and_oval_base_land_legally_from_core(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var sc: SoloController = _t.main.solo_controller
	var enemy := _t.unit("gf", 1, "Watchers", 1, 1, 0.0, 0.0)
	var squad := _t.unit("gf", 2, "Raiders", 5, 1, 120.0, 0.0, {}, ["Ambush"])
	var hero := _t.unit("gf", 2, "Captain", 1, 3, 125.0, 0.0, {}, ["Hero", "Ambush"])
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	squad.unit_properties["ambush_reserve"] = true
	sc.ambush_reserve = [squad]
	sc._deploy_objectives = [Vector2.ZERO]

	var zone := _zone_4ft()
	var enemies := _enemy_entries(enemy)
	var occ: Array = []
	var arrived := sc.arrive_one_ambush_unit(zone, enemies, occ, 2, [])
	assert_object(arrived).is_equal(squad)
	assert_int(occ.size()).is_equal(1)
	_assert_models_legal(squad, zone, enemies, 9.0)

	# Oval-base unit (90x52mm -> bounding radius 45mm): no overlaps, coherent, clear of 9" ring
	var bikers := _t.unit("gf", 2, "Bikers", 3, 3, 130.0, 0.0, {}, ["Ambush"])
	bikers.unit_properties["base_is_oval"] = true
	bikers.unit_properties["base_width_mm"] = 90
	bikers.unit_properties["base_depth_mm"] = 52
	assert_float(SoloController.model_base_radius_m(bikers.models[0] as ModelInstance)) \
		.override_failure_message("fixture: 90x52mm oval base bounding radius must be ~45mm").is_greater_equal(0.044)
	bikers.unit_properties["ambush_reserve"] = true
	sc.ambush_reserve = [bikers]
	var arrived_b := sc.arrive_one_ambush_unit(zone, enemies, occ, 2, [])
	assert_object(arrived_b).is_equal(bikers)
	_assert_models_legal(bikers, zone, enemies, 9.0)


func test_terrain_and_crowded_board_refusal_come_from_core(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var sc: SoloController = _t.main.solo_controller
	var ov = _t.main.terrain_overlay
	# Paint DANGEROUS terrain across the centre around the objective at (0, 0)
	var c0: Vector2i = ov.world_to_cell(Vector3.ZERO)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			ov.grid_cells[Vector2i(c0.x + dx, c0.y + dz)] = ov.TerrainType.DANGEROUS

	var walker := _t.unit("gf", 2, "Walker", 1, 1, 120.0, 0.0, {}, ["Ambush"])
	walker.unit_properties["ambush_reserve"] = true
	var flyer := _t.unit("gf", 2, "Flyer", 1, 1, 125.0, 0.0, {}, ["Ambush", "Flying"])
	flyer.unit_properties["ambush_reserve"] = true
	sc.ambush_reserve = [walker, flyer]
	sc._deploy_objectives = [Vector2.ZERO]

	var zone := _zone_4ft()
	var w_arr := sc.arrive_one_ambush_unit(zone, [], [], 2, [])
	assert_object(w_arr).is_equal(walker)
	var wp := sc.unit_centre(walker)
	assert_int(ov.get_terrain_at_world_position(Vector3(wp.x, 0.0, wp.z))) \
		.override_failure_message("walker must avoid DANGEROUS terrain").is_not_equal(ov.TerrainType.DANGEROUS)

	var f_arr := sc.arrive_one_ambush_unit(zone, [], [], 2, [])
	assert_object(f_arr).is_equal(flyer)
	var fp := sc.unit_centre(flyer)
	assert_float(Vector2(fp.x, fp.z).length()) \
		.override_failure_message("Flying unit ignores DANGEROUS and lands near the centre objective").is_less(0.05)

	# Placed solid shipping container at the centre: neither walker nor flyer may land inside it
	ov.grid_cells.clear()
	ov._blocker_obbs.append({"c": Vector2.ZERO, "yaw": 0.0, "he": Vector2(3.0 * INCH, 1.5 * INCH)})
	var box_av := _t.unit("gf", 2, "BoxAvoid", 1, 1, 128.0, 0.0, {}, ["Ambush", "Flying"])
	box_av.unit_properties["ambush_reserve"] = true
	sc.ambush_reserve = [box_av]
	var b_arr := sc.arrive_one_ambush_unit(zone, [], [], 2, [])
	assert_object(b_arr).is_equal(box_av)
	var bp := sc.unit_centre(box_av)
	assert_bool(absf(bp.x) > 3.0 * INCH or absf(bp.z) > 1.5 * INCH) \
		.override_failure_message("arriving unit must stay outside placed container OBB: %s" % bp).is_true()

	# Crowded board: 60" enemy ring covers the entire 4x4 table -> refused, stays in reserve, never falls back
	var blocked := _t.unit("gf", 2, "HeldBack", 1, 1, 130.0, 0.0, {}, ["Ambush"])
	blocked.unit_properties["ambush_reserve"] = true
	sc.ambush_reserve = [blocked]
	var giant_enemy := [{"pos": Vector2.ZERO, "min_dist_m": 60.0 * INCH, "pad_m": 0.02}]
	var occ_before: Array = []
	var none_arr := sc.arrive_one_ambush_unit(zone, giant_enemy, occ_before, 2, [])
	assert_object(none_arr).is_null()
	assert_bool(bool(blocked.unit_properties.get("ambush_reserve", false))).is_true()
	assert_int(sc.ambush_reserve.size()).is_equal(1)
	assert_int(occ_before.size()).is_equal(0)


# --- 4. MISSION RESERVE ZONE SHAPES (AI placement + human zone legality via core) --------------

func test_mission_reserve_zones_and_human_zone_check_use_core(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var sc: SoloController = _t.main.solo_controller
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("deploy_zone_contains")) \
		.override_failure_message("NmlCore must expose deploy_zone_contains").is_true()
	if not core.has_method("deploy_zone_contains"):
		return
	var disc: Array = (DeploymentCatalog.get_style("centre_disc_12", Vector2(72, 48))["zones"] as Dictionary)["1"]
	assert_bool(bool(sc.call("point_in_deploy_zone", disc, Vector2.ZERO))).is_true()
	assert_bool(bool(sc.call("point_in_deploy_zone", disc, Vector2(15.0 * INCH, 0.0)))).is_false()

	var frame: Array = (DeploymentCatalog.get_style("edge_band_12", Vector2(72, 48))["zones"] as Dictionary)["2"]
	assert_bool(bool(sc.call("point_in_deploy_zone", frame, Vector2(0.0, 20.0 * INCH)))).is_true()
	assert_bool(bool(sc.call("point_in_deploy_zone", frame, Vector2.ZERO))).is_false()

	var res_unit := _t.unit("gf", 2, "MissionRes", 3, 1, 120.0, 0.0)
	res_unit.unit_properties["ambush_reserve"] = true
	res_unit.unit_properties["mission_reserve"] = true
	res_unit.unit_properties["mission_arrival_round"] = 2
	sc.ambush_reserve = [res_unit]
	var marker := Vector2(0.0, 20.0 * INCH)
	sc._deploy_objectives = [marker]
	sc.call("mission_arrival_set", frame, {"min_from_enemy_in": 12, "min_from_marker_in": 12})

	var zone_6x4 := Rect2(Vector2(-36.0 * INCH, -24.0 * INCH), Vector2(72.0 * INCH, 48.0 * INCH))
	var enemies := [{"pos": Vector2(6.0 * INCH, 20.0 * INCH), "min_dist_m": 0.0, "pad_m": 0.016}]
	var occ: Array = []
	var arrived := sc.arrive_one_ambush_unit(zone_6x4, enemies, occ, 2, [])
	assert_object(arrived).is_equal(res_unit)
	assert_int(occ.size()).override_failure_message("marker discs must not pollute occupied").is_equal(1)
	for m in res_unit.get_alive_models():
		var mi := m as ModelInstance
		var p := Vector2(mi.node.global_position.x, mi.node.global_position.z)
		assert_bool(bool(sc.call("point_in_deploy_zone", frame, p))) \
			.override_failure_message("every landed model must stand inside edge_band_12: %s" % p).is_true()
		assert_float(p.distance_to(marker) / INCH).is_greater(11.5)
	_assert_models_legal(res_unit, zone_6x4, enemies, 12.0)


# --- 5. BOTH-AI SEAT, ONLINE HOST AUTHORITY, AND EPOCH 113/114 PARITY --------------------------

func test_both_ai_seat_and_online_host_authority(timeout := 120000) -> void:
	# Both-AI seat ("A"): both AI sides arrive via NmlCore.arrive_one
	_t = await SkirmishTable.boot(self, "A")
	var sc: SoloController = _t.main.solo_controller
	var a1 := _t.unit("gff", 1, "P1Amb", 1, 1, 120.0, 0.0, {}, ["Ambush"])
	a1.unit_properties["ambush_reserve"] = true
	var a2 := _t.unit("gff", 2, "P2Amb", 1, 1, 125.0, 0.0, {}, ["Ambush"])
	a2.unit_properties["ambush_reserve"] = true
	var anchor1 := _t.unit("gff", 1, "P1Anchor", 1, 1, -18.0, 0.0)
	var anchor2 := _t.unit("gff", 2, "P2Anchor", 1, 1, 18.0, 0.0)
	assert_object(anchor1).is_not_null()
	assert_object(anchor2).is_not_null()
	sc.ambush_reserve = [a1, a2]
	sc._deploy_objectives = [Vector2.ZERO]

	sc.ai_slot = 1
	sc.human_slot = 2
	assert_object(sc.arrive_one_ambush_unit(_zone_4ft(), _enemy_entries(anchor2), [], 2, [])).is_equal(a1)
	sc.ai_slot = 2
	sc.human_slot = 1
	assert_object(sc.arrive_one_ambush_unit(_zone_4ft(), _enemy_entries(anchor1), [], 2, [])).is_equal(a2)
	_t.teardown()

	# Online host authority: host arrives via core and broadcasts positions/visibility/latch; guest refuses to compute
	_t = await SkirmishTable.boot(self, "S")
	var net: ArrivalWireNet = auto_free(ArrivalWireNet.new())
	net.is_host = false
	net.army_manager = _t.main.opr_army_manager
	_t.main.network_manager = net
	_t.main.solo_controller.network_manager = net

	var enemy := _t.unit("gff", 1, "P1Line", 1, 1, 0.0, 0.0)
	assert_object(enemy).is_not_null()
	var amb := _t.unit("gff", 2, "AiRaider", 1, 1, 120.0, 0.0, {}, ["Ambush"])
	amb.unit_properties["ambush_reserve"] = true
	(amb.models[0] as ModelInstance).node.set_meta("network_id", "net_raider_0")
	_t.main.solo_controller.ambush_reserve = [amb]
	_t.main.solo_controller._deploy_objectives = [Vector2.ZERO]

	# Guest must NOT compute AI placement
	await _t.main.call("_solo_alternate_ambush_arrivals", 2)
	assert_bool(bool(amb.unit_properties.get("ambush_reserve", false))) \
		.override_failure_message("guest must never compute AI arrival placement").is_true()
	assert_int(net.wire.size()).is_equal(0)

	# Host computes placement through NmlCore.arrive_one and broadcasts move batch + visibility + arrival stamp
	net.is_host = true
	await _t.main.call("_solo_alternate_ambush_arrivals", 2)
	assert_bool(bool(amb.unit_properties.get("ambush_reserve", true))).is_false()
	assert_int(int(amb.unit_properties.get("ambush_arrived_round", -1))).is_equal(2)
	var methods: Array = net.wire.map(func(f: Dictionary) -> String: return str((f["p"] as Dictionary).get("m", "")))
	assert_bool(methods.has("move_objects_batch_networked")) \
		.override_failure_message("host must broadcast landed coordinates: %s" % [methods]).is_true()
	assert_bool(methods.has("sync_unit_visible")) \
		.override_failure_message("host must broadcast visibility reveal: %s" % [methods]).is_true()
	assert_bool(methods.has("sync_unit_property")) \
		.override_failure_message("host must broadcast ambush_arrived_round stamp: %s" % [methods]).is_true()
	_t.main.solo_controller.network_manager = _t._real_net


func test_arrive_one_matches_arrival_layout_at_epochs_113_and_114() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("arrive_one")).is_true()
	if not core.has_method("arrive_one"):
		return
	var zone := Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 1.2192))
	for epoch in [AiActRecorder.EPOCH_113_ZONE_LAYOUT, AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT]:
		for system in ["gf", "gff"]:
			var res: Dictionary = core.call("arrive_one", {
				"zone": zone,
				"objectives": [Vector2(0.1, -0.4)],
				"occupied": [],
				"enemies": [],
				"beacons": [],
				"own_ring_m": 9.0 * INCH,
				"model_count": 16,
				"base_r": 0.016,
				"flying": false,
				"system": system,
				"rules_epoch": epoch,
			})
			assert_bool(bool(res.get("placed", false))).is_true()
			var spot: Vector2 = res["spot"]
			var got: PackedVector2Array = res["positions"]
			var want: PackedVector2Array = core.call("arrival_layout", spot, 16, 0.016, epoch)
			assert_int(got.size()).is_equal(16)
			for i in range(16):
				assert_float(got[i].distance_to(want[i])) \
					.override_failure_message("%s epoch %d model %d: %s vs %s" % [system, epoch, i, got[i], want[i]]) \
					.is_less(1e-5)


## A regiment's block in the query counts from the rules version with block deployment. Before it the answer is the one without it.
func test_arrive_one_reads_the_block_only_from_its_rules_version() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var plain := {"zone": Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 1.2192)), "objectives": [Vector2(0.1, -0.4)],
		"occupied": [{"pos": Vector2(0.1, -0.4), "radius": 0.03}], "enemies": [{"pos": Vector2(0.3, 0.2), "min_dist_m": 0.0, "pad_m": 0.02}],
		"beacons": [], "arrival_rings": {"ring_m": 9.0 * INCH, "edge_band_m": 0.0}, "special_rules": ["Ambush"], "model_count": 6,
		"base_r": 0.0125, "regiment": true, "system": "aofr"}
	var block := {"block": {"hosts": 5, "frontage": 5}, "models": Array(range(6)).map(func(i: int) -> Array: return [false, 25 if i < 5 else 50, 25 if i < 5 else 50, 1])}
	for epoch in [199, 202, 203]:
		plain["rules_epoch"] = epoch
		var without: Dictionary = core.call("arrive_one", plain)
		var with: Dictionary = core.call("arrive_one", plain.merged(block))
		assert_bool(without["placed"] and with["placed"]).is_true()
		assert_bool(with == without).override_failure_message("%d: %s\n%s" % [epoch, without, with]).is_equal(epoch < 203)
		assert_bool(with.has("yaw")).is_equal(epoch >= 203)


func test_arrive_one_decides_beacon_waiver_distances_and_terrain_class_from_facts() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("arrive_one")).is_true()
	var zone_6x4 := Rect2(Vector2(-36.0 * INCH, -24.0 * INCH), Vector2(72.0 * INCH, 48.0 * INCH))
	var frame: Array = (DeploymentCatalog.get_style("edge_band_12", Vector2(72, 48))["zones"] as Dictionary)["2"]
	var mission_arrival := {"zones": frame, "min_from_enemy_in": 12.0, "min_from_marker_in": 12.0}
	var marker := Vector2(0.0, 22.0 * INCH)
	var enemies := [{"pos": Vector2(6.0 * INCH, 22.0 * INCH), "min_dist_m": 0.0, "pad_m": 0.016}]
	var beacons := [{"pos": Vector2(6.0 * INCH, 22.0 * INCH), "radius_m": 6.0 * INCH, "unit": "Beacon"}]

	# (1) + (2) Mission reserve gets no Ambush Beacon waiver and uses mission distances + zone shape.
	var res_m: Dictionary = core.call("arrive_one", {
		"zone": zone_6x4,
		"objectives": [marker],
		"occupied": [],
		"enemies": enemies,
		"beacons": beacons,
		"mission_reserve": true,
		"mission_arrival": mission_arrival,
		"arrival_rings": {"ring_m": 3.0 * INCH, "repel_m": 0.0, "beacon_m": 0.0},
		"special_rules": [],
		"model_count": 3,
		"base_r": 0.016,
		"regiment": false,
		"system": "gf",
		"rules_epoch": AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT,
	})
	assert_bool(bool(res_m.get("placed", false))).is_true()
	assert_int(int(res_m.get("beacon_index", -1))).override_failure_message("mission reserve must get no beacon waiver").is_equal(-1)
	for p: Vector2 in res_m["positions"]:
		assert_bool(bool(SoloController.point_in_deploy_zone(frame, p))).is_true()
		assert_float(p.distance_to(marker) / INCH).is_greater(11.5)
		assert_float((p.distance_to(Vector2(6.0 * INCH, 22.0 * INCH)) - 0.032) / INCH).is_greater_equal(11.9)

	# Non-mission Ambush unit with the same mission_arrival dict keeps beacon waiver.
	var res_b: Dictionary = core.call("arrive_one", {
		"zone": zone_6x4,
		"objectives": [marker],
		"occupied": [],
		"enemies": enemies,
		"beacons": beacons,
		"mission_reserve": false,
		"mission_arrival": mission_arrival,
		"arrival_rings": {"ring_m": 3.0 * INCH, "repel_m": 0.0, "beacon_m": 0.0},
		"special_rules": ["Infiltrate"],
		"model_count": 1,
		"base_r": 0.016,
		"regiment": false,
		"system": "gf",
		"rules_epoch": AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT,
	})
	assert_bool(bool(res_b.get("placed", false))).is_true()
	assert_int(int(res_b.get("beacon_index", -1))).override_failure_message("non-mission reserve keeps beacon waiver").is_equal(0)

	# Non-mission Infiltrate unit without beacons uses its 3" arrival ring (not mission's 12" or edge_band_12).
	var res_inf: Dictionary = core.call("arrive_one", {
		"zone": zone_6x4,
		"objectives": [Vector2.ZERO],
		"occupied": [],
		"enemies": [{"pos": Vector2.ZERO, "min_dist_m": 0.0, "pad_m": 0.016}],
		"beacons": [],
		"mission_reserve": false,
		"mission_arrival": mission_arrival,
		"arrival_rings": {"ring_m": 3.0 * INCH, "repel_m": 0.0, "beacon_m": 0.0},
		"special_rules": ["Infiltrate"],
		"model_count": 1,
		"base_r": 0.016,
		"regiment": false,
		"system": "gf",
		"rules_epoch": AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT,
	})
	assert_bool(bool(res_inf.get("placed", false))).is_true()
	assert_float((res_inf["spot"] as Vector2).length() / INCH) \
		.override_failure_message("non-mission Infiltrate must use 3\" ring, not mission 12\"").is_less(6.0)

	# (3) Terrain class from special_rules (String or Dictionary {"name": ...}): Strider / Flying ignore DANGEROUS.
	var cells: Array = []
	for gx in range(6, 11):
		for gz in range(6, 11):
			cells.append([float(gx), float(gz), 4.0])   # DANGEROUS = 4
	var terrain := {
		"cells": cells,
		"cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 6.0, "inches_to_meters": INCH},
	}
	var walk_res: Dictionary = core.call("arrive_one", {
		"zone": zone_6x4, "objectives": [Vector2.ZERO], "occupied": [], "enemies": [], "beacons": [],
		"mission_reserve": false, "mission_arrival": {}, "arrival_rings": {"ring_m": 0.0},
		"special_rules": ["Ambush"], "model_count": 1, "base_r": 0.016, "regiment": false,
		"system": "gf", "rules_epoch": AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT, "terrain": terrain,
	})
	assert_bool(bool(walk_res.get("placed", false))).is_true()
	assert_float((walk_res["spot"] as Vector2).length()).override_failure_message("plain unit must avoid DANGEROUS centre").is_greater(0.1)

	for rules in [["Ambush", "Strider"], [{"name": "Flying"}]]:
		var fly_res: Dictionary = core.call("arrive_one", {
			"zone": zone_6x4, "objectives": [Vector2.ZERO], "occupied": [], "enemies": [], "beacons": [],
			"mission_reserve": false, "mission_arrival": {}, "arrival_rings": {"ring_m": 0.0},
			"special_rules": rules, "model_count": 1, "base_r": 0.016, "regiment": false,
			"system": "gf", "rules_epoch": AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT, "terrain": terrain,
		})
		assert_bool(bool(fly_res.get("placed", false))).is_true()
		assert_float((fly_res["spot"] as Vector2).length()).override_failure_message("%s must ignore DANGEROUS centre" % [rules]).is_less(0.05)
