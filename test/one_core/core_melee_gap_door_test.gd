extends GdUnitTestSuite
## Code Red targeting group - parity witness of the melee-gap door. The table's measure as it stood before the door,
## FROZEN verbatim below (`SoloController.nearest_melee_pair_info` + `_moving_models`, only renamed `frozen_*`), against
## the rules core's answer every call site now asks: `CoreActivation.melee_gap` (`NmlCore.melee_gap`,
## nml_core::combat::contact_gap_in; GF/AoF Advanced Rulebook v3.6.0 p.5: closest model to closest model, base to base;
## p.9 Who Can Strike: the vertical reach). Domain: two units of 1-6 models (some dead) with 0-2 joined heroes each (some
## dead), round bases of six sizes and oval bases of four footprints at random yaw, standing at random heights around
## the 3" and 4" vertical reach, clustered so that touching, overlapping and far pairs all occur; half the draws move
## models of the first unit through `start_xz` (FAB-B4); both reads (`in_reach` true and false) at epochs 72, 73 and
## the game's live one. Gap and height must match EXACTLY (no tolerance); any difference is red.
## `test_a_planted_difference_turns_the_witness_red` proves the sweep can see one (the frozen vertical reach held at the
## 3.5 value of 4").

const DRAWS := 1500
const ROUND_MM := [25, 32, 40, 50, 60, 100]
const OVALS_MM := [[60, 35], [75, 42], [90, 52], [120, 92]]

var _pool: Array = []   # [GameUnit] per slot, nodes reused between draws


func before_test() -> void:
	_pool.clear()   # the last test's nodes are auto-freed


# ===== frozen table code (scripts/solo/solo_controller.gd before the door) =====

## SoloController._moving_models, verbatim.
func frozen_moving_models(unit: GameUnit) -> Array:
	var raw: Array = unit.get_alive_models_with_attached() if unit.has_method("get_alive_models_with_attached") \
		else unit.get_alive_models()
	var out: Array = []
	for m in raw:
		var node := (m as ModelInstance).node
		if node != null and is_instance_valid(node):
			out.append(m)
	return out


## SoloController.within_melee_height, verbatim (its `melee_vertical_in` gate inlined). `plant` holds the 3.5 reach (4") at every epoch.
static func frozen_within_melee_height(y_a_m: float, y_b_m: float, plant := false) -> bool:
	var v := 4.0 if plant else (SoloController.MELEE_VERTICAL_IN_V36 \
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else SoloController.MELEE_VERTICAL_IN)
	return absf(y_a_m - y_b_m) <= v * SoloController.INCHES_TO_METERS


## SoloController.nearest_melee_pair_info, verbatim.
func frozen_pair_info(a: GameUnit, b: GameUnit, honor_height_reach: bool, start_xz: Dictionary = {},
		plant := false) -> Dictionary:
	var a_models := frozen_moving_models(a)
	var b_models := frozen_moving_models(b)
	var out := {"gap_in": INF, "height_in": 0.0}
	if a_models.is_empty() or b_models.is_empty():
		return out
	for am in a_models:
		var ashape := SeparationChecker.shape_for_model(am as ModelInstance)
		if ashape == null:
			continue
		var was: Variant = start_xz.get(int((am as ModelInstance).node.get_meta("network_id", 0)))
		if was != null:
			ashape.center = was
		var ay: float = (am as ModelInstance).node.global_position.y
		for bm in b_models:
			var bshape := SeparationChecker.shape_for_model(bm as ModelInstance)
			if bshape == null:
				continue
			var by: float = (bm as ModelInstance).node.global_position.y
			if honor_height_reach and not frozen_within_melee_height(ay, by, plant):
				continue
			var gap := SeparationChecker.edge_distance(ashape, bshape)
			if gap < out["gap_in"]:
				out["gap_in"] = gap
				out["height_in"] = absf(ay - by) / SoloController.INCHES_TO_METERS
	return out


# ===== fixtures =====

## Slot `k`'s unit with 6 models (nodes reused); network ids are unique over the pool.
func _unit(k: int) -> GameUnit:
	while _pool.size() <= k:
		var u := GameUnit.new()
		u.unit_id = "g%d" % _pool.size()
		u.unit_properties = {"player_id": 1 + _pool.size() % 2, "name": "G%d" % _pool.size(), "quality": 4, "defense": 4}
		for i in 6:
			var m := ModelInstance.new()
			m.unit = u
			var n: Node3D = auto_free(Node3D.new())
			add_child(n)
			n.set_meta("network_id", 1000 + _pool.size() * 10 + i)
			m.node = n
			u.models.append(m)
		_pool.append(u)
	return _pool[k]


## One unit of 1-6 live-or-dead models around `at`, with a random base (round or oval at a random yaw) and heights
## picked around the vertical reaches (0, 2.9", 3", 3.1", 3.9", 4", 4.2", 6" above the ground, in metres).
func _dress(u: GameUnit, rng: RandomNumberGenerator, at: Vector3) -> void:
	var p := u.unit_properties
	p.erase("attached_heroes")
	if rng.randf() < 0.35:
		var o: Array = OVALS_MM[rng.randi_range(0, OVALS_MM.size() - 1)]
		p["base_is_oval"] = true
		p["base_width_mm"] = o[0]
		p["base_depth_mm"] = o[1]
	else:
		p["base_is_oval"] = false
		p["base_size_round"] = ROUND_MM[rng.randi_range(0, ROUND_MM.size() - 1)]
	var live := rng.randi_range(1, 6)
	var heights := [0.0, 2.9, 3.0, 3.1, 3.9, 4.0, 4.2, 6.0]
	for i in u.models.size():
		var m := u.models[i] as ModelInstance
		m.is_alive = i < live and rng.randf() < 0.9
		var y: float = float(heights[rng.randi_range(0, heights.size() - 1)]) * 0.0254 if rng.randf() < 0.5 else 0.0
		m.node.global_position = at + Vector3(rng.randf_range(-0.12, 0.12), y, rng.randf_range(-0.12, 0.12))
		m.node.rotation = Vector3(0.0, rng.randf_range(-PI, PI), 0.0)


## A side: a host unit plus 0-2 joined heroes (single models), all dressed around one spot.
func _side(rng: RandomNumberGenerator, first: int, at: Vector3) -> GameUnit:
	var host := _unit(first)
	_dress(host, rng, at)
	var heroes: Array = []
	for h in rng.randi_range(0, 2):
		var hero := _unit(first + 1 + h)
		_dress(hero, rng, at)
		for i in range(1, hero.models.size()):
			(hero.models[i] as ModelInstance).is_alive = false
		heroes.append(hero)
	host.unit_properties["attached_heroes"] = heroes
	return host


## Runs the sweep and returns [draws compared, differences, finite in-reach gaps, in-reach INF with a finite pair].
func _sweep(plant: bool) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4531
	var compared := 0
	var diffs := 0
	var finite := 0
	var cut := 0
	var keep := AiActRecorder.rules_epoch
	var epochs := [72, AiActRecorder.EPOCH_73_V36, keep]
	for d in DRAWS:
		var spot := Vector3(rng.randf_range(-0.3, 0.3), 0.0, rng.randf_range(-0.3, 0.3))
		var a := _side(rng, 0, spot)
		var b := _side(rng, 3, spot + Vector3(rng.randf_range(-0.35, 0.35), 0.0, rng.randf_range(-0.35, 0.35)))
		var start_xz := {}
		if d % 2 == 1:
			for m in a.get_alive_models_with_attached():
				if rng.randf() < 0.5:
					var g := (m as ModelInstance).node.global_position
					start_xz[int((m as ModelInstance).node.get_meta("network_id"))] = Vector2(g.x, g.z) \
						+ Vector2(rng.randf_range(-0.1, 0.1), rng.randf_range(-0.1, 0.1))
		AiActRecorder.rules_epoch = int(epochs[d % epochs.size()])
		for in_reach in [true, false]:
			var want := frozen_pair_info(a, b, in_reach, start_xz, plant)
			var got := CoreActivation.melee_gap(a, b, in_reach, start_xz)
			compared += 1
			if float(want["gap_in"]) != float(got["gap_in"]) or float(want["height_in"]) != float(got["height_in"]):
				diffs += 1
				if diffs <= 5 and not plant:
					push_warning("melee gap differs (draw %d, reach %s): table %s core %s" % [d, in_reach, want, got])
			if in_reach and is_finite(float(got["gap_in"])):
				finite += 1
			if in_reach and is_inf(float(got["gap_in"])) and is_finite(float(frozen_pair_info(a, b, false, start_xz)["gap_in"])):
				cut += 1
	AiActRecorder.rules_epoch = keep
	return [compared, diffs, finite, cut]


func test_the_core_melee_gap_matches_the_frozen_table_measure() -> void:
	var r := _sweep(false)
	print("WITNESS melee_gap: compared %d, differences %d, finite in-reach %d, height-cut %d" % r)
	assert_int(int(r[0])).is_equal(DRAWS * 2)
	assert_int(int(r[2])).is_greater(DRAWS / 3)   # the domain holds real contact gaps ...
	assert_int(int(r[3])).is_greater(10)          # ... and pairs only the vertical reach removes
	assert_int(int(r[1])).override_failure_message("the core's melee gap differs from the frozen table measure").is_equal(0)


func test_a_planted_difference_turns_the_witness_red() -> void:
	var r := _sweep(true)
	print("WITNESS melee_gap planted: compared %d, differences %d" % [r[0], r[1]])
	assert_int(int(r[1])).override_failure_message("the planted 4\" reach went unseen").is_greater(0)
