extends GdUnitTestSuite
## A Dangerous Terrain field placed from the sandbox shelf draws its GLB hazard props (sinkhole, stone circle, lava
## crater, carnivore plant) apart: no two props overlap and each lies wholly on the field's oval pad. A pad too small
## for two separate props shows one intact prop. The thorn field is a thicket: its props tangle on purpose, each still
## wholly on the pad. Mines (grimdark minefields) are not affected.

## How far a fitted prop's rim reaches from its centre, in footprint radii, measured on the three fantasy GLBs
## (sinkhole 1.133, stone_circle 1.130, thorn_field 1.166 of the bounding-box half-width they are fit by).
const MEASURED_REACH := 1.17
const FOOTPRINTS := [Vector2(6, 4), Vector2(4, 6), Vector2(6, 6), Vector2(8, 5), Vector2(3, 3), Vector2(2, 2)]
const SEEDS := [1, 7, 42, 99, 1234]


func _field(model: String, footprint: Vector2, seed_val: int) -> TerrainGroupBase:
	var base: TerrainGroupBase = auto_free(TerrainGroupBase.new())
	var fantasy := model in ["sinkhole", "stone_circle", "thorn_field"]
	var prefix: String = {"sinkhole": "desert_", "stone_circle": "tundra_", "thorn_field": "", "lava_crater": "volcanic_",
		"carnivore_plant": "jungle_"}[model]
	base.configure(prefix + "minefield", TerrainGroupBase.KIND_HAZARD_CLUSTER, footprint, prefix)
	base.table_setting = GameSystem.SETTING_FANTASY if fantasy else GameSystem.SETTING_GRIMDARK
	add_child(base)
	base.build(seed_val, null, null, null)
	assert_str(TerrainGroupBase.hazard_model_for(prefix, base.table_setting)).is_equal(model)
	return base


func _members(base: TerrainGroupBase) -> Array:
	return base.get_children().filter(func(c: Node) -> bool: return c.has_meta(TerrainGroupBase.MEMBER_META))


func test_hazard_props_never_overlap_and_stay_on_the_pad() -> void:
	for model: String in TerrainGroupBase.HAZARD_MODEL_DIAMETER_INCHES:
		var reach_m := float(TerrainGroupBase.HAZARD_MODEL_DIAMETER_INCHES[model]) * 0.5 * MEASURED_REACH * 0.0254
		for fp: Vector2 in FOOTPRINTS:
			for s: int in SEEDS:
				var members := _members(_field(model, fp, s))
				var tag := "%s %s seed %d" % [model, fp, s]
				assert_int(members.size()).override_failure_message(tag + ": at least one prop").is_greater(0)
				for i in members.size():
					var p := Vector2((members[i] as Node3D).position.x, (members[i] as Node3D).position.z)
					for j in range(i + 1, members.size() if not model in TerrainGroupBase.THICKET_HAZARD_MODELS else 0):
						var q := Vector2((members[j] as Node3D).position.x, (members[j] as Node3D).position.z)
						assert_float(p.distance_to(q)).override_failure_message(tag + ": props %d and %d overlap" % [i, j]) \
							.is_greater_equal(2.0 * reach_m)
					if members.size() > 1:   # one intact prop may overhang a pad too small for it
						var semi := fp * 0.5 * 0.0254
						var edge_m := reach_m if not model in TerrainGroupBase.THICKET_HAZARD_MODELS \
							else float(TerrainGroupBase.HAZARD_MODEL_DIAMETER_INCHES[model]) * 0.5 * 0.0254   # a thicket: the base
						for k in 16:
							var e := p + Vector2(cos(TAU * k / 16.0), sin(TAU * k / 16.0)) * edge_m
							assert_float(e.x * e.x / (semi.x * semi.x) + e.y * e.y / (semi.y * semi.y)) \
								.override_failure_message(tag + ": prop %d leaves the pad" % i).is_less_equal(1.0001)


## The standard 6 x 4 in shelf field fits two separate props; a small pad gets one intact prop in its middle.
func test_the_shelf_field_fits_two_and_a_small_pad_one() -> void:
	assert_int(_members(_field("sinkhole", Vector2(6, 4), 7)).size()).is_equal(2)
	var small := _members(_field("sinkhole", Vector2(3, 3), 7))
	assert_int(small.size()).is_equal(1)
	assert_float((small[0] as Node3D).position.x).is_equal_approx(0.0, 0.0001)
	assert_float((small[0] as Node3D).position.z).is_equal_approx(0.0, 0.0001)


## Every peer and the async GLB upgrade build the same field: the same seed gives the same spots and facings.
func test_the_same_seed_builds_the_same_field() -> void:
	var a := _members(_field("stone_circle", Vector2(6, 4), 42))
	var b := _members(_field("stone_circle", Vector2(6, 4), 42))
	assert_int(a.size()).is_equal(b.size())
	for i in a.size():
		assert_vector((a[i] as Node3D).position).is_equal((b[i] as Node3D).position)
		assert_float((a[i] as Node3D).rotation.y).is_equal((b[i] as Node3D).rotation.y)


## The thorn field and the carnivore plant are thickets (a tangle, a nest): on the 6 x 4 in shelf field all three props
## tangle across the middle, every base on the pad; a small pad gets one intact prop in its middle.
func test_the_thorn_field_and_the_plant_are_thickets_of_three() -> void:
	for model: String in ["thorn_field", "carnivore_plant"]:
		var d_m := float(TerrainGroupBase.HAZARD_MODEL_DIAMETER_INCHES[model]) * 0.0254
		for s: int in SEEDS:
			var members := _members(_field(model, Vector2(6, 4), s))
			assert_int(members.size()).override_failure_message("%s seed %d" % [model, s]).is_equal(TerrainGroupBase.HAZARD_PROP_COUNT)
			var near := 0
			for i in members.size():
				for j in range(i + 1, members.size()):
					if (members[i] as Node3D).position.distance_to((members[j] as Node3D).position) < d_m:
						near += 1
			assert_int(near).override_failure_message("%s seed %d: the props tangle" % [model, s]).is_greater(0)
		var small := _members(_field(model, Vector2(3, 3), 7))
		assert_int(small.size()).override_failure_message(model + ": one on a small pad").is_equal(1)
		assert_float(Vector2((small[0] as Node3D).position.x, (small[0] as Node3D).position.z).length()).is_equal_approx(0.0, 0.0001)
