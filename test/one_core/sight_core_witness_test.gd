extends GdUnitTestSuite
## Sight file port witness: the core's `NmlSight` (TerrainOverlay.sight) answers every sight question the table's own
## module answered, on a corpus of seeded positions over three boards - painted forest/container/ruin cells, a rotated
## grid with placed container boxes over their own painted cells (the double-block trap), and a busy mixed board. Per
## pair: line of sight with blockers and an exclude list, the terrain-only line, the first blocking unit and the
## standing surface. Red before the door: no `NmlSight` class.
##
## The table side (VolumetricLos over the overlay's `los_volumes()`) is the retiring oracle; it is deleted with the
## module, and this file with it. The boards carry no generated tiers and no free shelf pieces: those are the two
## places the core reads the board differently on purpose (the dice already read the core's way).

const OverlayScript := preload("res://scripts/terrain_overlay.gd")
const K := 0.0254
const PAIRS := 200
const BASES_MM := [25.0, 32.0, 40.0, 50.0, 60.0, 100.0]


func _overlay(rotation_deg: float) -> Node3D:
	var o: Node3D = auto_free(OverlayScript.new())
	o.table_size_feet = Vector2(6, 4)
	o.grid_rotation_degrees = rotation_deg
	return o


func _paint(o: Node3D, rng: RandomNumberGenerator, patches: int) -> void:
	var kinds := [OverlayScript.TerrainType.FOREST, OverlayScript.TerrainType.CONTAINER, OverlayScript.TerrainType.RUINS]
	for _p in range(patches):
		var kind: int = kinds[rng.randi_range(0, kinds.size() - 1)]
		var at := Vector3(rng.randf_range(-0.7, 0.7), 0.0, rng.randf_range(-0.45, 0.45))
		for dx in range(rng.randi_range(1, 3)):
			for dz in range(rng.randi_range(1, 3)):
				o.grid_cells[o.world_to_cell(at + Vector3(dx * 3.0 * K, 0.0, dz * 3.0 * K))] = kind
	o._los_volumes_dirty = true


func _boards() -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var a := _overlay(0.0)
	_paint(a, rng, 10)
	var b := _overlay(30.0)
	_paint(b, rng, 6)
	for i in range(3):   # placed containers: the exact box, its painted cells drop out of the zones
		var c := Vector2(-0.5 + 0.5 * i, 0.1 * i)
		b._blocker_obbs.append({"c": c, "he": Vector2(3.0, 1.5) * K, "yaw": 0.4 * i})
		b.grid_cells[b.world_to_cell(Vector3(c.x, 0.0, c.y))] = OverlayScript.TerrainType.CONTAINER
	b._los_volumes_dirty = true
	var c3 := _overlay(0.0)
	_paint(c3, rng, 25)
	return [a, b, c3]


## A model at a random spot: [flat centre, standing y, base mm].
func _spot(rng: RandomNumberGenerator, o: Node3D) -> Array:
	var p := Vector2(rng.randf_range(-0.8, 0.8), rng.randf_range(-0.55, 0.55))
	return [p, VolumetricLos.surface_y_at(p, o.los_volumes()), float(BASES_MM[rng.randi_range(0, BASES_MM.size() - 1)])]


func _h(mm: float) -> float:
	return VolumetricLos.height_in_for_base_mm(mm) * K


func test_the_core_answers_every_sight_question_the_table_module_did() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var misses: PackedStringArray = []
	var blocked := 0
	for bi in range(3):
		var o: Node3D = _boards()[bi]
		var volumes: Array = o.los_volumes()
		var sight: Object = o.sight()
		for n in range(PAIRS):
			var f := _spot(rng, o)
			var t := _spot(rng, o)
			var rows := PackedFloat64Array()
			var keys := PackedInt64Array()
			var air := PackedByteArray()
			var table_blockers: Array = []
			for _i in range(rng.randi_range(0, 8)):
				var s := _spot(rng, o)
				var key: int = 11 + rng.randi_range(0, 3)
				var flies := rng.randf() < 0.1
				var p: Vector2 = s[0]
				var mm: float = s[2]
				rows.append_array(PackedFloat64Array([p.x, s[1], p.y, mm / 2000.0, 0.0, 0.0]))
				keys.append(key)
				air.append(1 if flies else 0)
				table_blockers.append({"c": p, "r": mm / 2000.0, "y0": s[1], "y1": float(s[1]) + _h(mm),
					"unit_key": key, "is_aircraft": flies})
			var view: Object = sight.with_blockers(rows, keys, air)
			var exclude: Array = [] if rng.randf() < 0.5 else [11 + rng.randi_range(0, 3)]
			var to_air := rng.randf() < 0.05
			var fc := {"c": f[0], "r": float(f[2]) / 2000.0, "y0": f[1], "y1": float(f[1]) + _h(f[2])}
			var tc := {"c": t[0], "r": float(t[2]) / 2000.0, "y0": t[1], "y1": float(t[1]) + _h(t[2]), "is_aircraft": to_air}
			var fr := PackedFloat64Array([fc["c"].x, fc["y0"], fc["c"].y, fc["r"], _h(f[2])])
			var tr := PackedFloat64Array([tc["c"].x, tc["y0"], tc["c"].y, tc["r"], _h(t[2])])
			var want := VolumetricLos.has_los(fc, tc, volumes, table_blockers, exclude)
			var got := bool(view.has_los(fr, tr, to_air, PackedInt64Array(exclude)))
			blocked += 0 if want else 1
			if want != got:
				misses.append("board %d pair %d has_los table %s core %s" % [bi, n, want, got])
			var want_t := VolumetricLos.has_los(fc, tc, volumes)
			if want_t != bool(view.terrain_los(fr, tr, to_air)):
				misses.append("board %d pair %d terrain table %s" % [bi, n, want_t])
			var want_k := VolumetricLos.first_blocking_unit_key(VolumetricLos.eye(fc), VolumetricLos.eye(tc),
				table_blockers, exclude)
			var got_k := int(view.first_blocker(fr, tr, PackedInt64Array(exclude)))
			if want_k != got_k:
				misses.append("board %d pair %d blocker table %d core %d" % [bi, n, want_k, got_k])
			var p0: Vector2 = f[0]
			if not is_equal_approx(float(f[1]), float(sight.surface_y(p0))):
				misses.append("board %d pair %d surface table %f core %f" % [bi, n, f[1], sight.surface_y(p0)])
	assert_int(blocked).override_failure_message("corpus too open: %d of %d pairs blocked" % [blocked, 3 * PAIRS]) \
		.is_greater(3 * PAIRS / 10)
	assert_array(Array(misses)).override_failure_message("core vs table:\n%s" % "\n".join(misses)).is_empty()


## O1 before/after on a GENERATED board (seed 7, deepworks): the core's sight, which the dice read, blocks lines with the
## board's tier blocks; the table module, fed the overlay's volumes (which never carried tiers), saw straight through
## them. The door points the gate, ruler, fan and AI at the core, so they now refuse what the dice refuse. Counted over
## 300 seeded table-level pairs; at least one tier-blocked line must exist (the fixture really has ledges).
func test_on_a_generated_board_the_gate_now_reads_the_tiers_the_dice_read() -> void:
	var o := _overlay(0.0)
	var line: Dictionary = AiActRecorder.terrain_line_of(o)
	var tiers: Dictionary = AiActRecorder.tiers_of_board({"seed": 7, "theme": "deepworks"})
	assert_bool(tiers.has("tiers")).override_failure_message("fixture: no tiers for seed 7").is_true()
	line.merge(tiers)
	var sight: Object = ClassDB.instantiate("NmlSight")
	sight.load_terrain(line, AiActRecorder.rules_epoch)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var h := _h(32.0)
	var flipped := 0
	var example := ""
	for n in range(300):
		var a := Vector2(rng.randf_range(-0.8, 0.8), rng.randf_range(-0.55, 0.55))
		var b := Vector2(rng.randf_range(-0.8, 0.8), rng.randf_range(-0.55, 0.55))
		var ya := float(sight.surface_y(a))
		var yb := float(sight.surface_y(b))
		var table := VolumetricLos.has_los({"c": a, "r": 0.016, "y0": 0.0, "y1": h}, {"c": b, "r": 0.016, "y0": 0.0, "y1": h},
			o.los_volumes())
		var core := bool(sight.terrain_los(PackedFloat64Array([a.x, ya, a.y, 0.016, h]), PackedFloat64Array([b.x, yb, b.y, 0.016, h]), false))
		if table and not core:
			flipped += 1
			if example.is_empty():
				example = "pair %d: %s (stands %.3f m) -> %s (stands %.3f m): table clear, core blocked by a tier" % [n, a, ya, b, yb]
	print("[SIGHT-WITNESS] generated board seed 7: %d of 300 table-clear lines are tier-blocked in the core; e.g. %s" % [flipped, example])
	assert_int(flipped).override_failure_message("no tier-blocked line: the fixture board has no ledges in reach").is_greater(0)
