extends GdUnitTestSuite
## one-core-deploy 4.1: every human placement pick is judged by the rules core. PlacementGhost.validate asks
## NmlCore.ghost_legal (each base fully in the zone, on the table, off every base); the deployment phase's zone check
## asks NmlCore.deploy_zone_contains. The table's old law is frozen below as the witness: the core answers the same on a
## sweep of spots, rotations and zones, including an AoF: Regiments rank-and-file block (its tray legality).

const TABLE := Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 1.2192))


## The table's law before this door (placement_ghost.gd validate + zone_contains), frozen as the parity witness.
static func _witness(shape: Array, at: Vector3, rot: float, zone: Dictionary, blockers: Array, bounds: Rect2) -> bool:
	for s in shape:
		var off := ((s as Dictionary)["off"] as Vector2).rotated(rot)
		var r := float((s as Dictionary)["r"])
		var p := Vector3(at.x + off.x, 0.0, at.z + off.y)
		match String(zone.get("kind", "")):
			"circle":
				var c := zone["c"] as Vector3
				if p.distance_to(Vector3(c.x, 0.0, c.z)) + r > float(zone["m"]):
					return false
			"edge_strip":
				var m := float(zone["m"])
				if p.x - r < bounds.position.x or p.x + r > bounds.end.x or p.z - r < bounds.position.y or p.z + r > bounds.end.y:
					return false
				if not ((p.x + r) - bounds.position.x <= m or bounds.end.x - (p.x - r) <= m \
						or (p.z + r) - bounds.position.y <= m or bounds.end.y - (p.z - r) <= m):
					return false
		if not bounds.has_point(Vector2(p.x, p.z)):
			return false
		for b in blockers:
			var bp := (b as Dictionary)["p"] as Vector3
			if Vector2(p.x, p.z).distance_to(Vector2(bp.x, bp.z)) < r + float((b as Dictionary)["r"]):
				return false
	return true


func _grid(cols: int, rows: int, pitch: float, r: float) -> Array:
	var out: Array = []
	for i in cols * rows:
		out.append({"off": Vector2((float(i % cols) - (cols - 1) * 0.5) * pitch, (float(i / cols) - (rows - 1) * 0.5) * pitch), "r": r})
	return out


func _sweep(shape: Array, zone: Dictionary, blockers: Array) -> Array:
	var diffs: Array = []
	var legal := 0
	var z := TABLE.position.y - 0.02
	while z <= TABLE.end.y + 0.02:
		var x := TABLE.position.x - 0.02
		while x <= TABLE.end.x + 0.02:
			for rot in [0.0, PI / 4.0, PI / 2.0]:
				var at := Vector3(x, 0.0, z)
				var want := _witness(shape, at, rot, zone, blockers, TABLE)
				legal += int(want)
				if PlacementGhost.validate(shape, at, rot, zone, blockers, TABLE) != want:
					diffs.append([at, rot])
			x += 0.037
		z += 0.037
	assert_int(legal).override_failure_message("the sweep never found a legal spot: the fixture proves nothing").is_greater(0)
	return diffs


func test_the_core_judges_a_circle_pick_like_the_table() -> void:
	var blockers := [{"p": Vector3(0.05, 0.0, 0.0), "r": 0.016}]
	var zone := PlacementGhost.circle_zone(Vector3(0.0, 0.0, 0.0), 6.0 * 0.0254 + 0.02)
	assert_array(_sweep(_grid(3, 1, 0.026, 0.0125), zone, blockers)).is_empty()


func test_the_core_judges_an_edge_strip_pick_like_the_table() -> void:
	var blockers := [{"p": Vector3(-0.8, 0.0, 0.0), "r": 0.016}]
	assert_array(_sweep(_grid(2, 2, 0.026, 0.0125), PlacementGhost.edge_strip_zone(12.0 * 0.0254), blockers)).is_empty()


func test_an_aof_regiment_block_keeps_its_tray_legality() -> void:
	# AoF: Regiments rank-and-file: 5 wide x 2 deep on 20 mm square bases (bounding radius 10 mm * sqrt 2), touching.
	var block := _grid(5, 2, 0.020, 0.010 * sqrt(2.0))
	assert_array(_sweep(block, PlacementGhost.edge_strip_zone(12.0 * 0.0254), [])).is_empty()
	assert_array(_sweep(block, PlacementGhost.circle_zone(Vector3.ZERO, 6.0 * 0.0254), [])).is_empty()


func test_no_zone_judges_only_the_table_and_the_blockers() -> void:
	assert_array(_sweep(_grid(2, 1, 0.03, 0.0125), {}, [{"p": Vector3.ZERO, "r": 0.03}])).is_empty()


func test_the_door_fails_closed() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.call("ghost_legal", {"zone": TABLE, "bases": [[0.0, 0.0, 0.01]]})).is_false()
	assert_str(str(core.call("last_error"))).contains("bounds")
	assert_bool(core.call("ghost_legal", {"zone": TABLE, "bounds": TABLE, "bases": [[0.0, 0.0]]})).is_false()
	assert_str(str(core.call("last_error"))).contains("[x, z, r]")
	assert_bool(core.call("ghost_legal", {"zone": TABLE, "bounds": TABLE, "bases": []})).is_false()
	assert_bool(core.call("ghost_legal", {"zone": TABLE, "zone_kind": "hexagon", "bounds": TABLE, "bases": [[0.0, 0.0, 0.01]]})).is_false()
	assert_bool(core.call("ghost_legal", {"zone": TABLE, "bounds": TABLE, "bases": [[0.0, 0.0, 0.01]]})).is_true()
