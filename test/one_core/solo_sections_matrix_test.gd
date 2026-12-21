extends GdUnitTestSuite
## The solo opponent's activation pick by deployment-edge sections at the sections epoch (188), across the table: all
## four AI edges, both seat orders, all four systems, the exact third boundaries, the clockwise fallback, Shaken-only and
## mixed pools, the end of the v3.5.1 Counter overlay, the large-bases preference, the fast paths that draw nothing, and
## the decision record. The controller's table is the 48" x 48" default (no table node), so the thirds of every edge
## lie at -8" and +8" from the centre line. Constructed: bare one-model units at fixed positions (inches), no board.

const IN2M := 0.0254
const SECTIONS_EPOCH := 188
## Seeds whose first draw, a D3, shows 1, 2 and 3 (`randi_range(1, 3)` on a fresh stream).
var _seed_for_face := {}
var _saved_epoch: int
var _rng_records: Array = []
var _lines: Array = []


func before() -> void:
	for seed in range(1, 64):
		var r := RandomNumberGenerator.new()
		r.seed = seed
		var face := r.randi_range(1, 3)
		if not _seed_for_face.has(face):
			_seed_for_face[face] = seed


func before_test() -> void:
	_saved_epoch = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = SECTIONS_EPOCH


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch
	SoloController.ai_deploy_edge = ""


func _unit(uid: String, x_in: float, z_in: float, pid := 2, system := "gf", weapon_rules := [], base_mm := 0) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": [],
		"game_system": system, "faction_folder": "battle_brothers"}
	if base_mm > 0:
		u.unit_properties["base_size_round"] = base_mm
	var m := ModelInstance.new()
	m.is_alive = true
	m.wounds_current = 1
	m.unit = u
	var n := Node3D.new()
	add_child(n)
	n.global_position = Vector3(x_in * IN2M, 0, z_in * IN2M)
	m.node = n
	u.models.append(m)
	var opr := OPRApiClient.OPRUnit.new()
	var ow := OPRApiClient.OPRWeapon.new()
	ow.name = "Spear"
	ow.range_value = 0
	ow.attacks = 1
	ow.count = 1
	ow.special_rules.assign(weapon_rules)
	opr.weapons.append(ow)
	u.source_type = "opr"
	u.source_data = opr
	return u


## A controller with the AI on `ai_slot` over `units`, its edge, tracing on, its rng records and log lines collected.
func _controller(units: Array, edge: String, ai_slot := 2) -> SoloController:
	var by_name := {}
	for u: GameUnit in units:
		by_name[u.unit_id] = u
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = by_name
	army.current_round = 1
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 3 - ai_slot, ai_slot)
	SoloController.ai_deploy_edge = edge
	sc._rng_trace_enabled = true
	_rng_records = []
	_lines = []
	sc.decision_sink = func(rec: Dictionary) -> void: _rng_records.append(rec)
	sc.activation_log = func(line: String) -> void: _lines.append(line)
	return sc


func _pick(sc: SoloController, units: Array, face: int) -> GameUnit:
	sc._rng.seed = _seed_for_face[face]
	return sc._select_ai_unit(units)


func _pick_record() -> Dictionary:
	for rec: Dictionary in _rng_records:
		if str(rec.get("kind", "")) == "pick":
			return rec
	return {}


## Each edge's section 1 is the AI's left as it faces the table: a unit 20" toward that side of the edge's centre is
## the one a D3 of 1 picks, and a D3 of 3 picks its mirror. Both seat orders, all four systems.
func test_every_edge_numbers_its_sections_from_the_ais_left() -> void:
	var left_dir := {"neg_z": Vector2(1, 0), "pos_z": Vector2(-1, 0), "neg_x": Vector2(0, -1), "pos_x": Vector2(0, 1)}
	for edge: String in left_dir:
		for ai_slot in [1, 2]:
			for system in ["gf", "gff", "aof", "aofs"]:
				var d: Vector2 = left_dir[edge] * 20.0
				var units := [_unit("Left", d.x, d.y, ai_slot, system), _unit("Mid", 0, 0, ai_slot, system),
					_unit("Right", -d.x, -d.y, ai_slot, system)]
				var sc := _controller(units, edge, ai_slot)
				var tag := "%s seat %d %s" % [edge, ai_slot, system]
				assert_str(_pick(sc, units, 1).unit_id).override_failure_message(tag + ": D3 1").is_equal("Left")
				assert_str(_pick(sc, units, 2).unit_id).override_failure_message(tag + ": D3 2").is_equal("Mid")
				assert_str(_pick(sc, units, 3).unit_id).override_failure_message(tag + ": D3 3").is_equal("Right")


## The thirds of a 48" edge at -8" and +8": half-open sections, the far end closed. On +z the AI's left is -x.
func test_the_third_boundaries_fall_on_the_half_open_side() -> void:
	var cases := [[-24.0, 1], [-8.001, 1], [-8.0, 2], [7.999, 2], [8.0, 3], [24.0, 3]]
	for c: Array in cases:
		var units := [_unit("Probe", c[0], 0)]
		var sc := _controller(units, "pos_z")
		var other := _unit("Far", 0.0 if int(c[1]) != 2 else -20.0, 0)
		var pool := [units[0], other]
		_pick(sc, pool, int(c[1]))
		assert_dict(_pick_record().get("data", {})).override_failure_message("x = %s\"" % c[0]) \
			.contains_key_value("used", int(c[1]))
		assert_str(str(_pick_record()["unit"])).override_failure_message("x = %s\"" % c[0]).is_equal("Probe")


## An empty rolled section passes clockwise (3 -> 2 -> 1 -> 3) without another roll, and the log line says so.
func test_an_empty_section_passes_clockwise_and_the_log_names_it() -> void:
	var units := [_unit("RightA", 20, 0), _unit("RightB", 22, 0)]
	var sc := _controller(units, "pos_z")
	_pick(sc, units, 1)
	var rngs := _rng_records.filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "rng")
	assert_int(rngs.size()).override_failure_message("one D3 and one die: %s" % [rngs]).is_equal(2)
	assert_dict(_pick_record()["data"]).contains_key_value("rolled", 1).contains_key_value("used", 3)
	assert_str(str(_pick_record()["why"])).is_equal("passes clockwise")
	assert_array(_lines).has_size(1)
	assert_str(str(_lines[0])).contains("section 1 of 3 along NACHTMAHR's table edge (0/0/2 eligible), empty, passes clockwise to section 3")


## Shaken units go last across the whole table, before the roll: a D3 on a section holding only a Shaken unit passes
## on to a fresh unit's section. A pool of only Shaken units is rolled like any other and recorded as such.
func test_shaken_precedence_is_global_and_comes_before_the_roll() -> void:
	var shaken := _unit("ShakenLeft", -20, 0)
	shaken.is_shaken = true
	var fresh := _unit("FreshRight", 20, 0)
	var sc := _controller([shaken, fresh], "pos_z")
	for face in [1, 2, 3]:
		assert_str(_pick(sc, [shaken, fresh], face).unit_id).is_equal("FreshRight")
	var s2 := _unit("ShakenRight", 20, 0)
	s2.is_shaken = true
	sc = _controller([shaken, s2], "pos_z")
	assert_str(_pick(sc, [shaken, s2], 1).unit_id).is_equal("ShakenLeft")
	assert_str(str(_pick_record()["why"])).is_equal("shaken pool")


## The v3.5.1 overlay (Counter units after the section's other units) is in no 3.6 book: from 188 a Counter unit is
## drawn like any other in its section. Below 188 it still waits (the recorded pick).
func test_the_counter_overlay_ends_at_the_sections_epoch() -> void:
	var plain := _unit("Plain", 20, 0)
	var counter := _unit("Counter", 22, 0, 2, "gf", ["Counter"])
	var sc := _controller([plain, counter], "pos_z")
	var drawn := {188: 0, 187: 0}
	for epoch: int in drawn:
		AiActRecorder.rules_epoch = epoch
		for seed in 32:
			sc._rng.seed = seed
			if sc._select_ai_unit([plain, counter]) == counter:
				drawn[epoch] += 1
	assert_int(drawn[187]).override_failure_message("below 188 the Counter unit still waits").is_equal(0)
	assert_int(drawn[188]).override_failure_message("from 188 the Counter unit is never drawn").is_greater(0)


## The AI layer's large-bases-first preference (high coordination) stays: in a section with a large and a small base,
## the die runs over the large one only, and the record says so. A grade without it draws over both.
func test_the_large_bases_preference_narrows_the_die_within_the_section() -> void:
	var big := _unit("Big", 20, 0, 2, "gf", [], 100)
	var small := _unit("Small", 22, 0)
	var sc := _controller([big, small], "pos_z")
	sc.set_difficulty(2, SoloDifficulty.for_grade("finsternis"))
	for seed in 16:
		sc._rng.seed = seed
		assert_object(sc._select_ai_unit([big, small])).is_same(big)
	assert_str(str(_pick_record()["why"])).is_equal("large bases first")
	assert_dict(_pick_record()["data"]).contains_key_value("drawn_from", 1).contains_key_value("large_first", true)
	sc = _controller([big, small], "pos_z")
	var seen := {}
	for seed in 32:
		sc._rng.seed = seed
		seen[sc._select_ai_unit([big, small]).unit_id] = true
	assert_int(seen.size()).override_failure_message("without the preference both are drawn").is_equal(2)


## The paths that decide without the official pick draw nothing from 188 either: one eligible unit, the lookahead grade.
func test_the_fast_paths_draw_nothing_at_the_sections_epoch() -> void:
	var a := _unit("A", -20, 0)
	var b := _unit("B", 20, 0)
	var sc := _controller([a, b], "pos_z")
	sc._rng.seed = 5
	var state := sc._rng.state
	assert_object(sc._select_ai_unit([a])).is_same(a)
	sc.set_difficulty(2, SoloDifficulty.for_grade("nachtmahr"))
	sc._select_ai_unit([a, b])
	assert_int(sc._rng.state).override_failure_message("a fast path drew: %s" % [_rng_records]).is_equal(state)
	assert_array(_lines).is_empty()


## The decision record names the rule, the edge, the eligible units per section and both sections.
func test_the_decision_record_carries_the_sections() -> void:
	var units := [_unit("L", -20, 0), _unit("M1", -2, 0), _unit("M2", 2, 0), _unit("R", 20, 0)]
	var sc := _controller(units, "pos_z")
	var picked := _pick(sc, units, 2)
	var rec := _pick_record()
	assert_str(str(rec["rule"])).is_equal("Solo 3.6 Activation Order: D3 section, clockwise, die")
	assert_str(str(rec["chosen"])).is_equal(picked.unit_id)
	assert_str(str(rec["why"])).is_equal("section roll")
	assert_dict(rec["data"]).is_equal({"edge": "pos_z", "sizes": [1, 2, 1], "rolled": 2, "used": 2, "drawn_from": 2,
		"eligible": 4, "large_first": false})
