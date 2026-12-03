extends GdUnitTestSuite
## The town's silhouette pieces (maintainer 21.11.: "still too blocky from above") on real town boards from the core: the look may break the outline, never the play space - every
## walkable top stays exact and free in its middle, no piece leaves its cell or strip, a ladder's top stays clear, the wall is drawn at most REACH_IN inside its collider.

const SEEDS := [3, 7, 11, 25, 41]
const EPS := 0.0005


func _towns() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var core: Object = ClassDB.instantiate("NmlCore")
	for s: int in SEEDS:
		out.append(core.boardgen_layout_themed(s, "ruintown"))
	return out


func _origin(layout: Dictionary) -> Vector2:
	return Vector2(layout["nx"], layout["nz"]) * float(layout["cell_in"]) * -0.5


func _cell_rect(layout: Dictionary, i: int) -> Rect2:
	var c := float(layout["cell_in"])
	return Rect2(_origin(layout) + Vector2(i % int(layout["nx"]), i / int(layout["nx"])) * c, Vector2(c, c))


## Index of the cell a board point (inches) lies in.
func _cell_at(layout: Dictionary, p: Vector2) -> int:
	var q := ((p - _origin(layout)) / float(layout["cell_in"])).floor()
	return int(q.y) * int(layout["nx"]) + int(q.x)


func test_the_core_gives_town_boards_here() -> void:
	assert_bool(ClassDB.class_exists("NmlCore")).is_true()
	for l in _towns():
		assert_str(str(l["theme"])).is_equal("RuinTown")


func test_a_wall_or_tower_cell_is_drawn_inside_its_cell_at_most_reach_in_thinner_and_its_walk_is_exact() -> void:
	for layout in _towns():
		var parts := BoardgenTownSilhouette.wall_parts(layout)
		var own := BoardgenTownSilhouette.drawn_cells(layout)
		assert_int(own.size()).is_greater(0)
		var caps := {}
		for b: Dictionary in parts:
			var r := _cell_rect(layout, b["cell"])
			var lo := Vector2(b["lo"].x, b["lo"].z)
			var hi := Vector2(b["hi"].x, b["hi"].z)
			assert_bool(lo.x >= r.position.x - EPS and lo.y >= r.position.y - EPS and hi.x <= r.end.x + EPS and hi.y <= r.end.y + EPS).override_failure_message("a wall piece leaves its cell").is_true()
			var gap := maxf(maxf(lo.x - r.position.x, lo.y - r.position.y), maxf(r.end.x - hi.x, r.end.y - hi.y))
			assert_float(gap).override_failure_message("a wall face %f in inside its collider" % gap).is_less_equal(BoardgenTownSilhouette.REACH_IN + EPS)
			var top: float = float(layout.get("tower_in", 12.0)) if layout["cells"][b["cell"]]["lot_kind"] == "Tower" else float(layout["level_in"][layout["cells"][b["cell"]]["level"]])   # (towers plan L1: a tall tower walks nobody, its top is tower_in)
			if is_equal_approx(b["hi"].y, top):
				assert_float(gap).is_less(EPS)   # the walk: the whole cell, at its exact height
				caps[b["cell"]] = true
			assert_float(b["hi"].y).is_less_equal(top + EPS)
		assert_int(caps.size()).is_equal(own.size())


func test_the_greybox_keeps_the_collider_of_a_wall_cell_but_draws_it_no_more() -> void:
	for layout in _towns():
		var own := BoardgenTownSilhouette.drawn_cells(layout)
		var hidden := BoardgenGreybox.plan(layout).filter(func(b: Dictionary) -> bool: return b.get("hidden", false))
		assert_int(hidden.size()).is_equal(own.size())
		for b: Dictionary in hidden:
			assert_bool(b["solid"]).is_true()
			assert_bool(BoardgenGreybox.draws_itself(b)).is_false()
			assert_float(b["hi"].x - b["lo"].x).is_equal_approx(float(layout["cell_in"]), EPS)   # one cell each, never merged into a run


func test_gables_stand_in_the_edge_strip_of_a_ruined_house_and_keep_a_ladder_top_clear() -> void:
	var total := 0
	for layout in _towns():
		var gables := BoardgenTownSilhouette.ruin_gables(layout)
		total += gables.size()
		var tops := []
		for c: Dictionary in layout["connectors"]:
			tops.append(Vector2(c["edge_in"][0], c["edge_in"][1]) + _origin(layout))
		for b: Dictionary in gables:
			var mid := Vector2(b["lo"].x + b["hi"].x, b["lo"].z + b["hi"].z) * 0.5
			var i := _cell_at(layout, mid)
			var cd: Dictionary = layout["cells"][i]
			assert_array(["Wall", "Roofed", "Tower"]).not_contains([str(cd["lot_kind"])])   # (LOOK5 T2) a ruined shell: Block, Deck, Terrace or a free raised run
			assert_float(b["lo"].y).is_equal_approx(float(layout["level_in"][cd["level"]]), EPS)   # stands ON the top
			assert_float(b["hi"].y - b["lo"].y).is_less_equal(BoardgenTownSilhouette.GABLE_PEAK_IN.y + EPS)
			assert_float(b["hi"].y).is_less(9.0)   # never as high as the tower crown
			assert_float(minf(b["hi"].x - b["lo"].x, b["hi"].z - b["lo"].z)).is_less_equal(BoardgenTownSilhouette.GABLE_T_IN + EPS)
			var r := _cell_rect(layout, i)
			var to_edge := minf(minf(b["lo"].x - r.position.x, r.end.x - b["hi"].x), minf(b["lo"].z - r.position.y, r.end.y - b["hi"].z))
			assert_float(to_edge).override_failure_message("a gable off the edge strip").is_less(EPS)
			for t: Vector2 in tops:
				var d := Rect2(Vector2(b["lo"].x, b["lo"].z), Vector2(b["hi"].x - b["lo"].x, b["hi"].z - b["lo"].z)).grow(BoardgenTownSilhouette.LADDER_GAP_IN - 0.05)
				assert_bool(d.has_point(t)).override_failure_message("a gable at a ladder top").is_false()
	assert_int(total).is_greater(10)


func test_rafters_lean_in_from_the_edge_of_a_ruined_house_and_stay_inside_the_strip() -> void:
	var total := 0
	for layout in _towns():
		for r: Dictionary in BoardgenTownSilhouette.rafters(layout):
			total += 1
			var basis := Basis(Vector3.UP, r["yaw"]) * Basis(Vector3.RIGHT, -float(r["pitch"]))
			var half_len: Vector3 = basis * Vector3(0, 0, float(r["size"].z) * 0.5)
			var top: Vector3 = r["centre"] + half_len
			var foot: Vector3 = r["centre"] - half_len
			var i := _cell_at(layout, Vector2(foot.x, foot.z))
			var cd: Dictionary = layout["cells"][i]
			assert_array(["Wall", "Roofed", "Tower"]).not_contains([str(cd["lot_kind"])])   # (LOOK5 T2) a ruined shell: Block, Deck, Terrace or a free raised run
			assert_int(_cell_at(layout, Vector2(top.x, top.z))).is_equal(i)
			var rect := _cell_rect(layout, i)
			var to_edge := minf(minf(top.x - rect.position.x, rect.end.x - top.x), minf(top.z - rect.position.y, rect.end.y - top.z))
			assert_float(to_edge).override_failure_message("a rafter reaches %f in into the top" % to_edge).is_less_equal(BoardgenTownSilhouette.STRIP_IN)
			assert_float(top.y - float(layout["level_in"][cd["level"]])).is_less(0.9)
	assert_int(total).is_greater(10)


func test_turrets_stand_inside_their_intact_house_and_carry_a_cone() -> void:
	var total := 0
	for layout in _towns():
		for t: Dictionary in BoardgenTownSilhouette.turrets(layout):
			total += 1
			var c: Vector2 = t["centre"]
			for k in 8:
				var p := c + Vector2.from_angle(TAU * k / 8.0) * float(t["radius"])
				assert_str(str(layout["cells"][_cell_at(layout, p)]["lot_kind"])).is_equal("Roofed")   # nobody stands on a turret: it is on a solid house
			assert_float(t["cone"]).is_greater(1.5)
	assert_int(total).is_greater(0)


func test_the_town_dressing_builds_the_silhouette_on_the_board_material() -> void:
	var layout: Dictionary = _towns()[0]
	var node: BoardgenTownDressing = auto_free(BoardgenTownDressing.new())
	var mat := ShaderMaterial.new()
	node.build(layout, mat)
	var mmi := node.get_node("Silhouette") as MultiMeshInstance3D
	assert_int(mmi.multimesh.instance_count).is_equal(BoardgenTownSilhouette.wall_parts(layout).size() + BoardgenTownSilhouette.ruin_gables(layout).size() + BoardgenTownSilhouette.rafters(layout).size())
	assert_object(mmi.material_override).is_same(mat)
	assert_int(node.find_children("*", "CollisionShape3D", true, false).size()).is_equal(0)


## Towers plan L1: a 2 x 2 block of tall scenery tower cells (lot kind "Tower", level 0, `tower_in` 12) is drawn as a stone body up to 12 in inside its own footprint, crowned with
## merlons on its OUTER edges only (none on the seam between its cells, the highest top <= 13.5 in), and the greybox keeps one solid 12 in collider per cell. Red before L1: no part.
func _with_tower(seed_: int) -> Dictionary:
	var layout: Dictionary = ClassDB.instantiate("NmlCore").boardgen_layout_themed(seed_, "ruintown").duplicate(true)
	layout["tower_in"] = 12.0
	for i: int in [6 * 16, 6 * 16 + 1, 7 * 16, 7 * 16 + 1]:
		layout["cells"][i]["lot_kind"] = "Tower"
		layout["cells"][i]["level"] = 0
	return layout


func test_a_tall_tower_is_a_twelve_inch_body_in_its_footprint_with_merlons_on_its_outer_edges_and_a_twelve_inch_collider() -> void:
	var layout := _with_tower(41)
	var block := Rect2(_origin(layout) + Vector2(0, 6) * 3.0, Vector2(6.0, 6.0))
	var tower := {96: true, 97: true, 112: true, 113: true}
	var parts := BoardgenTownSilhouette.wall_parts(layout).filter(func(b: Dictionary) -> bool: return tower.has(b["cell"]))
	assert_int(parts.size()).is_equal(16)
	var top := 0.0
	for b: Dictionary in parts:
		top = maxf(top, b["hi"].y)
		assert_bool(block.grow(EPS).encloses(Rect2(Vector2(b["lo"].x, b["lo"].z), Vector2(b["hi"].x - b["lo"].x, b["hi"].z - b["lo"].z)))).override_failure_message("a tower part leaves the footprint").is_true()
	assert_float(top).is_equal_approx(12.0, EPS)
	var crown := BoardgenTownDressing.merlons(layout).filter(func(m: Dictionary) -> bool: return block.has_point(Vector2(m["lo"].x, m["lo"].z) + Vector2(0.01, 0.01)))
	# seed 41 already has a Tower at (0,5)/(1,5) north of the planted block, so 6 open edges x 3 = 18 merlon slots;
	# the 0.22 break rate over _hash(x * 16 + z, 0, 10 + side * 3 + i) keeps exactly 12 of them (second pass: about one in five broken)
	assert_int(crown.size()).override_failure_message("a tall tower's crown: 12 of its 18 merlon slots survive the break rate").is_equal(12)
	for m: Dictionary in crown:
		assert_float(m["hi"].y).is_less_equal(13.5)
		assert_float(m["hi"].y - m["lo"].y).override_failure_message("a tall tower's merlon is as slight as a wall's").is_greater(0.8)
		var outer: bool = m["lo"].x <= block.position.x + EPS or m["hi"].x >= block.end.x - EPS or m["lo"].z <= block.position.y + EPS or m["hi"].z >= block.end.y - EPS
		assert_bool(outer).override_failure_message("a merlon on the seam inside the tower").is_true()
	var colliders := BoardgenGreybox.plan(layout).filter(func(b: Dictionary) -> bool: return b["solid"] and tower.has(_cell_at(layout, Vector2(b["lo"].x, b["lo"].z) + Vector2(0.01, 0.01))))
	assert_int(colliders.size()).is_equal(4)
	for b: Dictionary in colliders:
		assert_float(b["hi"].y).is_equal_approx(12.0, EPS)
		assert_bool(b.get("hidden", false)).is_true()


## LOOK5 T1 (R21 "no flat top without a reason"): on seeds 1..40 every ruined house lot (Block / Deck, not a hall) with a level 1-2 cell that drops along its axis carries at least
## one gable stub - at its end or at a step inside it - unless every gable face it has holds a ladder top; every stub stands in its cell's 0.3 in strip, on a 1-2 level top, below the peak.
func test_every_ruin_shell_with_a_drop_along_its_axis_carries_a_gable_stub() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var shells := 0
	for s in range(1, 41):
		var layout: Dictionary = core.boardgen_layout_themed(s, "ruintown")
		var tiers := BoardgenTownDressing.tier_parts(layout)
		var halls := BoardgenTownSilhouette._hall_cells(layout)
		var faces: Array = []
		var boxes := BoardgenTownSilhouette.ruin_gables(layout, {}, faces)
		for b: Dictionary in boxes:
			var i := _cell_at(layout, Vector2(b["lo"].x + b["hi"].x, b["lo"].z + b["hi"].z) * 0.5)
			var level := int(layout["cells"][i]["level"])
			assert_int(level).override_failure_message("a gable on a %d level top" % level).is_between(1, 2)
			assert_float(minf(b["hi"].x - b["lo"].x, b["hi"].z - b["lo"].z)).is_less_equal(BoardgenTownSilhouette.GABLE_T_IN + EPS)
			var r := _cell_rect(layout, i)
			assert_float(minf(minf(b["lo"].x - r.position.x, r.end.x - b["hi"].x), minf(b["lo"].z - r.position.y, r.end.y - b["hi"].z))).is_less(EPS)
			assert_float(b["hi"].y).is_less_equal(float(layout["level_in"][level]) + BoardgenTownSilhouette.GABLE_PEAK_IN.y + EPS)
		for lot: Dictionary in layout["lots"]:
			if not tiers["axis_x"].has(lot["id"]):
				continue
			var d := Vector2i(1, 0) if tiers["axis_x"][lot["id"]] else Vector2i(0, 1)
			var drop := false
			var hall := false
			for dz in int(lot["h"]):
				for dx in int(lot["w"]):
					var x := int(lot["x"]) + dx
					var z := int(lot["z"]) + dz
					hall = hall or halls.has(z * int(layout["nx"]) + x)
					var level := BoardgenTownSilhouette._level(layout, x, z)
					drop = drop or (level >= 1 and level < 3 and (BoardgenTownSilhouette._level(layout, x + d.x, z + d.y) < level or BoardgenTownSilhouette._level(layout, x - d.x, z - d.y) < level))
			if not drop or hall:
				continue
			shells += 1
			var own := faces.filter(func(f: Dictionary) -> bool: return f["lot"] == lot["id"])
			var stubs := boxes.filter(func(b: Dictionary) -> bool: return b["lot"] == lot["id"]).size()
			assert_bool(stubs > 0 or (not own.is_empty() and own.all(func(f: Dictionary) -> bool: return not f["free"]))).override_failure_message("seed %d: ruin lot %d has a drop along its axis and no gable stub" % [s, lot["id"]]).is_true()
	assert_int(shells).is_greater(40)


## LOOK5 T2: Terrace lots and free raised cells are shells too - on seeds 1..40 every island of level 1-2 cells that are not city wall, house or tower and not under a hall
## carries at least one gable stub, unless every gable face it has holds a ladder top; tier_parts (the paint's lots) is unchanged.
func test_every_raised_island_outside_wall_and_hall_carries_a_gable_stub() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var islands := 0
	for s in range(1, 41):
		var layout: Dictionary = core.boardgen_layout_themed(s, "ruintown")
		var nx: int = layout["nx"]
		var halls := BoardgenTownSilhouette._hall_cells(layout)
		var faces: Array = []
		var boxes := BoardgenTownSilhouette.ruin_gables(layout, {}, faces)
		var stub_cells := {}
		for b: Dictionary in boxes:
			stub_cells[_cell_at(layout, Vector2(b["lo"].x + b["hi"].x, b["lo"].z + b["hi"].z) * 0.5)] = true
		var lot_of := {}
		for lot: Dictionary in BoardgenTownSilhouette.shell_lots(layout):
			for i: int in lot["cells"]:
				lot_of[i] = lot["id"]
		var raised := func(i: int) -> bool: return int(layout["cells"][i]["level"]) in [1, 2] and not ["Wall", "Roofed", "Tower"].has(str(layout["cells"][i]["lot_kind"]))
		var seen := {}
		for i in (layout["cells"] as Array).size():
			if seen.has(i) or not raised.call(i):
				continue
			var isl := {i: true}
			var todo: Array[int] = [i]
			while not todo.is_empty():
				var j: int = todo.pop_back()
				for d: Vector2i in BoardgenTownSilhouette.DIRS:
					var k := j + d.y * nx + d.x
					if BoardgenTownSilhouette._level(layout, j % nx + d.x, j / nx + d.y) >= 0 and not isl.has(k) and raised.call(k):
						isl[k] = true
						todo.append(k)
			seen.merge(isl)
			if isl.keys().any(func(c: int) -> bool: return halls.has(c)):
				continue
			islands += 1
			var ids := {}
			for c: int in isl:
				ids[lot_of.get(c, -1)] = true
			var own := faces.filter(func(f: Dictionary) -> bool: return ids.has(f["lot"]))
			var ok := isl.keys().any(func(c: int) -> bool: return stub_cells.has(c)) or (not own.is_empty() and own.all(func(f: Dictionary) -> bool: return not f["free"]))
			assert_bool(ok).override_failure_message("seed %d: raised island at cell %d (%d cells, kinds %s) has no gable stub" % [s, i, isl.size(), str(isl.keys().map(func(c: int) -> String: return str(layout["cells"][c]["lot_kind"])))]).is_true()
	assert_int(islands).is_greater(40)
	var tiers := BoardgenTownDressing.tier_parts(core.boardgen_layout_themed(41, "ruintown"))
	assert_bool(tiers["axis_x"].keys().all(func(id: int) -> bool: return id < 1000)).is_true()   # the paint's lots stay the real Block / Deck lots
