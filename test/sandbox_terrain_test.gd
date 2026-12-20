extends GdUnitTestSuite
## Tests the free-placed casual-sandbox terrain pieces: SandboxTerrainProp (walkable multi-
## storey ruin colliders) and TerrainGroupBase (tree/mine clusters on a shared movable base).
## No physics scene / network involved — structure only.

const INCHES_TO_METERS := 0.0254

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests - restore


func _prop(prop_id: String, kind: int, footprint: Vector2, floors: Array) -> SandboxTerrainProp:
	var prop := SandboxTerrainProp.new()
	prop.configure(prop_id, kind, footprint, floors)
	add_child(prop)
	return auto_free(prop)


func _group(prop_id: String, kind: int, footprint: Vector2) -> TerrainGroupBase:
	var base := TerrainGroupBase.new()
	base.configure(prop_id, kind, footprint)
	add_child(base)
	return auto_free(base)


# === SandboxTerrainProp ===

func test_prop_is_selectable_terrain() -> void:
	var prop := _prop("ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, Vector2(3, 3), [0.0])
	assert_bool(prop.is_in_group("selectable")).is_true()
	assert_bool(prop.is_in_group("terrain")).is_true()
	assert_bool(prop.is_in_group("sandbox_terrain")).is_true()


func test_prop_collision_layer_is_ground_plus_movable() -> void:
	var prop := _prop("ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, Vector2(3, 3), [0.0])
	var expected := SandboxTerrainProp.GROUND_COLLISION_LAYER | SandboxTerrainProp.MOVABLE_TERRAIN_COLLISION_LAYER
	assert_int(prop.collision_layer).is_equal(expected)
	# Mask 0: a terrain prop never settles on anything (it carries the table; minis settle on it).
	assert_int(prop.collision_mask).is_equal(0)


func test_prop_builds_two_arm_colliders_per_storey() -> void:
	# L-shaped ruin: each storey has two walkable arm slabs (an L) anchored at the corner.
	var prop := _prop("ruin_large_3f", ObjectManager.SandboxPropKind.RUIN, Vector2(9, 6), [0.0, 3.0, 6.0])
	var colliders := prop.find_children("*", "CollisionShape3D", true, false)
	assert_int(colliders.size()).is_equal(6)
	assert_int(prop.level_count()).is_equal(3)


func test_top_floor_collider_top_sits_at_storey_height() -> void:
	var prop := _prop("ruin_large_3f", ObjectManager.SandboxPropKind.RUIN, Vector2(9, 6), [0.0, 3.0, 6.0])
	var highest_top := -1.0
	for col in prop.find_children("*", "CollisionShape3D", true, false):
		var shape := (col as CollisionShape3D).shape as BoxShape3D
		var top: float = (col as CollisionShape3D).position.y + shape.size.y * 0.5
		highest_top = maxf(highest_top, top)
	# Walkable top floor of a 3-storey ruin = 6 inches above the table.
	assert_float(highest_top).is_equal_approx(6.0 * INCHES_TO_METERS, 0.0005)


func test_upper_floors_inset_so_lower_floors_stay_reachable() -> void:
	var prop := _prop("ruin_medium_2f", ObjectManager.SandboxPropKind.RUIN, Vector2(6, 4), [0.0, 3.0])
	var widths: Array = []
	for col in prop.find_children("*", "CollisionShape3D", true, false):
		widths.append(((col as CollisionShape3D).shape as BoxShape3D).size.x)
	widths.sort()
	# The upper floor slab is strictly narrower than the ground floor slab.
	assert_bool(widths[0] < widths[widths.size() - 1]).is_true()


# === Ruin catalogue (code-defined, panel-built — no GLB/model-forge) ===

func test_grassland_ruin_catalogue_has_six_storied_ruins() -> void:
	assert_int(ObjectManager.SANDBOX_RUINS.size()).is_equal(6)
	assert_bool(ObjectManager.SANDBOX_RUINS.has("ruin_large_3f")).is_true()
	var floors: Array = ObjectManager.SANDBOX_RUINS["ruin_large_3f"]["floors"]
	assert_int(floors.size()).is_equal(3)


# === TerrainGroupBase ===

func test_forest_group_builds_tree_members() -> void:
	var base := _group("forest_small", ObjectManager.SandboxPropKind.FOREST, Vector2(6, 6))
	base.build(12345, null)  # null lib → procedural trees
	# Tree count is size-scaled (oval area × FOREST_TREE_DENSITY, clamped to
	# [1, FOREST_TREE_MAX]) — _build_forest must create exactly that many member trees.
	var expected := base._forest_tree_count()
	assert_int(expected).is_between(1, TerrainGroupBase.FOREST_TREE_MAX)
	assert_int(_member_count(base)).is_equal(expected)
	assert_bool(base.is_in_group("sandbox_terrain")).is_true()
	assert_int(base.collision_layer).is_equal(TerrainGroupBase.MOVABLE_TERRAIN_COLLISION_LAYER)


func test_hazard_group_builds_mine_members() -> void:
	var base := _group("minefield", ObjectManager.SandboxPropKind.HAZARD_CLUSTER, Vector2(6, 6))
	base.build(999, null)
	assert_int(_member_count(base)).is_equal(TerrainGroupBase.HAZARD_MINE_COUNT)


## A dangerous-terrain cluster now builds the SAME oval ground pad the forests use (a non-member
## floor mesh) and lifts its mines onto the pad top — not bare props on the table.
func test_hazard_cluster_has_ground_pad_and_mines_sit_on_it() -> void:
	var base := _group("minefield", ObjectManager.SandboxPropKind.HAZARD_CLUSTER, Vector2(6, 6))
	base.build(123, null)
	var pad_count := 0
	for child in base.get_children():
		if child is MeshInstance3D and not child.has_meta(TerrainGroupBase.MEMBER_META):
			pad_count += 1
	assert_int(pad_count).is_greater(0)  # the oval ground pad
	var pad_top := TerrainGroupBase.FOREST_BASE_THICKNESS_INCHES * TerrainGroupBase.INCHES_TO_METERS
	for child in base.get_children():
		if child.has_meta(TerrainGroupBase.MEMBER_META):
			assert_float((child as Node3D).position.y).is_equal_approx(pad_top, 0.0001)


## A GLB-prop biome (volcanic lava / jungle plant) places fewer, larger props (at most HAZARD_PROP_COUNT, as many as
## fit apart on the pad: two on the 6 x 4 in shelf field) than a plain minefield (HAZARD_MINE_COUNT). The count is set
## by the biome and the pad, not the asset, so it holds even with no hazards library (the procedural fallback fills in).
func test_glb_hazard_biomes_place_fewer_props() -> void:
	var v := _group("volcanic_minefield", ObjectManager.SandboxPropKind.HAZARD_CLUSTER, Vector2(6, 4))
	v.biome_prefix = "volcanic_"
	v.build(7, null)
	assert_int(_member_count(v)).is_equal(2)
	assert_int(TerrainGroupBase.HAZARD_PROP_COUNT).is_less(TerrainGroupBase.HAZARD_MINE_COUNT)


## Terrain locking is now MANUAL only: toggling terrain edit mode must NOT lock or unlock placed
## pieces (regression guard for the old auto-lock-all that made a freshly placed piece immovable the
## moment the shelf closed). A piece stays draggable until the player locks it (select + L).
func test_terrain_edit_mode_toggle_does_not_lock_pieces() -> void:
	var om: ObjectManager = auto_free(ObjectManager.new())
	var prop := _prop("ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, Vector2(3, 3), [0.0])
	om.set_terrain_edit_mode(false)
	assert_bool(prop.is_in_group("locked")).is_false()
	assert_bool(prop.get_meta("locked", false)).is_false()
	om.set_terrain_edit_mode(true)
	assert_bool(prop.is_in_group("locked")).is_false()


func test_group_members_carry_back_pointer_to_base() -> void:
	var base := _group("forest_small", ObjectManager.SandboxPropKind.FOREST, Vector2(6, 6))
	base.build(7, null)
	for child in base.get_children():
		if child.has_meta(TerrainGroupBase.MEMBER_META):
			assert_object(child.get_meta(TerrainGroupBase.MEMBER_META)).is_same(base)


func test_cluster_scatter_is_deterministic_for_same_seed() -> void:
	var a := _group("forest_small", ObjectManager.SandboxPropKind.FOREST, Vector2(6, 6))
	var b := _group("forest_small", ObjectManager.SandboxPropKind.FOREST, Vector2(6, 6))
	a.build(4242, null)
	b.build(4242, null)
	assert_bool(_first_member_pos(a).is_equal_approx(_first_member_pos(b))).is_true()


# === per-biome forests (biome encoded in prop_id; no save/wire signature change) ===

func test_sandbox_catalog_prefixes_forests_and_hazards_per_biome() -> void:
	var om: ObjectManager = auto_free(ObjectManager.new())
	var desert: Array = []
	for e in om.sandbox_catalog("desert_"):
		desert.append(e.get("prop_id", ""))
	# Forests AND hazard fields carry their biome prefix (their oval pad crops the biome battlemap).
	assert_bool(desert.has("desert_forest_small")).is_true()
	assert_bool(desert.has("desert_forest_large")).is_true()
	assert_bool(desert.has("desert_minefield")).is_true()
	# Grassland pieces stay bare (no prefix).
	var grass: Array = []
	for e in om.sandbox_catalog(""):
		grass.append(e.get("prop_id", ""))
	assert_bool(grass.has("forest_small")).is_true()
	assert_bool(grass.has("minefield")).is_true()


func test_sandbox_biome_prefix_split() -> void:
	var om: ObjectManager = auto_free(ObjectManager.new())
	assert_array(om._split_sandbox_biome_prefix("desert_forest_small")).is_equal(["desert_", "forest_small"])
	assert_array(om._split_sandbox_biome_prefix("volcanic_forest_large")).is_equal(["volcanic_", "forest_large"])
	assert_array(om._split_sandbox_biome_prefix("forest_small")).is_equal(["", "forest_small"])
	assert_array(om._split_sandbox_biome_prefix("minefield")).is_equal(["", "minefield"])


func test_forest_group_stores_biome_and_floor_falls_back() -> void:
	var base := _group("desert_forest_small", ObjectManager.SandboxPropKind.FOREST, Vector2(6, 4))
	base.biome_prefix = "desert_"
	assert_str(base.biome_prefix).is_equal("desert_")
	# A missing per-biome floor tile must fall back to the grassland floor, never a null material.
	assert_object(base._forest_floor_material()).is_not_null()


func _member_count(base: TerrainGroupBase) -> int:
	var count := 0
	for child in base.get_children():
		if child.has_meta(TerrainGroupBase.MEMBER_META):
			count += 1
	return count


func _first_member_pos(base: TerrainGroupBase) -> Vector3:
	for child in base.get_children():
		if child.has_meta(TerrainGroupBase.MEMBER_META):
			return (child as Node3D).position
	return Vector3.ZERO


# ===== per-biome ruins + forest-floor battlemap crop =====

func test_sandbox_catalog_lists_themed_ruins_in_every_biome() -> void:
	var om: ObjectManager = auto_free(ObjectManager.new())
	# A ruin now appears in every biome with the biome prefix on its prop_id (themed walls).
	var has_desert_ruin := false
	for e in om.sandbox_catalog("desert_"):
		if int(e.get("kind", -1)) == ObjectManager.SandboxPropKind.RUIN and str(e.get("prop_id", "")).begins_with("desert_"):
			has_desert_ruin = true
	assert_bool(has_desert_ruin).is_true()
	# Grassland ruins stay unprefixed.
	var has_grass_ruin := false
	for e in om.sandbox_catalog(""):
		if int(e.get("kind", -1)) == ObjectManager.SandboxPropKind.RUIN and not str(e.get("prop_id", "")).begins_with("desert_"):
			has_grass_ruin = true
	assert_bool(has_grass_ruin).is_true()


func test_split_handles_prefixed_ruin_id() -> void:
	var om: ObjectManager = auto_free(ObjectManager.new())
	assert_array(om._split_sandbox_biome_prefix("desert_ruin_small_1f")).is_equal(["desert_", "ruin_small_1f"])
	assert_array(om._split_sandbox_biome_prefix("ruin_small_1f")).is_equal(["", "ruin_small_1f"])


func test_ruin_prop_stores_theme_prefix() -> void:
	var prop: SandboxTerrainProp = auto_free(SandboxTerrainProp.new())
	prop.configure("volcanic_ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, Vector2(6, 6), [0.0], "volcanic_")
	assert_str(prop._theme_prefix).is_equal("volcanic_")


func test_forest_floor_battlemap_key_map() -> void:
	var m: Dictionary = TerrainGroupBase.FOREST_FLOOR_BATTLEMAP_KEY_BY_PREFIX
	assert_str(str(m.get("desert_", ""))).is_equal("arid_desert")
	assert_str(str(m.get("volcanic_", ""))).is_equal("volcanic_ash")
	# Grassland now crops its own battlemap too (like the other biomes), not the bundled tile.
	assert_str(str(m.get("", ""))).is_equal("temperate_grassland")


## Dangerous terrain uses the biome's GLB prop where one exists (volcanic lava crater, jungle/alien
## carnivore plant); other biomes have no entry and fall back to the procedural anti-tank mine.
func test_biome_hazard_model_map() -> void:
	var m: Dictionary = TerrainGroupBase.BIOME_HAZARD_MODEL_BY_PREFIX
	assert_str(str(m.get("volcanic_", ""))).is_equal("lava_crater")
	assert_str(str(m.get("jungle_", ""))).is_equal("carnivore_plant")
	assert_bool(m.has("")).is_false()         # grassland → procedural mine
	assert_bool(m.has("desert_")).is_false()  # desert → procedural mine


# ===== 3D volume registry: shelf pieces feed the volumetric sight truth (NML-972) =====

const OverlayScript := preload("res://scripts/terrain_overlay.gd")


## An overlay (never added to the tree, so _ready() stays out of it) fed a fixed shelf-piece list.
func _overlay_fed(shapes: Array) -> Node3D:
	var o: Node3D = auto_free(OverlayScript.new())
	o.sandbox_shapes_provider = func() -> Array: return shapes
	return o


func _shape(terrain_type: int, footprint: Vector2, slabs: Array) -> Dictionary:
	return {"type": terrain_type, "c": Vector2.ZERO, "he": footprint * INCHES_TO_METERS * 0.5,
		"yaw": 0.0, "slabs": slabs}


## The free pieces as the core reads them: the `sandbox` entries of the terrain line the game header carries.
func _line_pieces(o: Node3D) -> Array:
	return AiActRecorder.terrain_line_of(o)["sandbox"]


## Terrain-only sight across the table centre along x, `half_in` inches each side, 1"-tall models standing `y_in` up.
func _clear_across(o: Node3D, half_in: float, y_in: float = 0.0) -> bool:
	var k := INCHES_TO_METERS
	return bool(o.sight().terrain_los(PackedFloat64Array([-half_in * k, y_in * k, 0.0, 0.0125, k]),
		PackedFloat64Array([half_in * k, y_in * k, 0.0, 0.0125, k]), false))


func _tops_inches(volumes: Array) -> Array:
	var out: Array = []
	for v: Dictionary in volumes:
		var top: float = snappedf(float(v.get("y1", 0.0)) / INCHES_TO_METERS, 0.001)
		if not out.has(top):
			out.append(top)
	out.sort()
	return out


func test_multi_storey_ruin_exposes_a_floor_slab_per_arm_above_the_table() -> void:
	# Floors at 3" and 6" are real platforms a mini stands on, so they are real slabs in the sight
	# truth; the ground floor IS the table and never blocks. Two arms per storey (the L) -> 4 slabs.
	var prop := _prop("ruin_large_3f", ObjectManager.SandboxPropKind.RUIN, Vector2(9, 6), [0.0, 3.0, 6.0])
	var slabs: Array = prop.floor_slabs_world()
	assert_int(slabs.size()).is_equal(4)
	assert_array(_tops_inches(slabs)).is_equal([3.0, 6.0])
	for s: Dictionary in slabs:
		# Thin: the platform's REAL collider thickness, so slab and collider cannot disagree.
		assert_float(float(s["y1"]) - float(s["y0"])) \
			.is_equal_approx(SandboxTerrainProp.FLOOR_THICKNESS_M, 1e-9)


func test_overlay_hands_the_core_the_shelf_floor_slabs() -> void:
	var prop := _prop("ruin_large_3f", ObjectManager.SandboxPropKind.RUIN, Vector2(9, 6), [0.0, 3.0, 6.0])
	var o := _overlay_fed([_shape(OverlayScript.TerrainType.RUINS, Vector2(9, 6), prop.floor_slabs_world())])
	var pieces := _line_pieces(o)
	assert_int(pieces.size()).is_equal(1)
	var slabs: Array = (pieces[0] as Dictionary).get("slabs", [])
	assert_int(slabs.size()).is_equal(4)
	assert_array(_tops_inches(slabs)).is_equal([3.0, 6.0])


func test_shelf_ruin_hull_is_area_terrain_six_inches_tall() -> void:
	# The piece itself stays AREA terrain (see in/out, not through) at the two-storey ruin height (before rules 3.6).
	var o := _overlay_fed([_shape(OverlayScript.TerrainType.RUINS, Vector2(9, 6), [])])
	assert_int(int((_line_pieces(o)[0] as Dictionary)["type"])).is_equal(OverlayScript.TerrainType.RUINS)
	assert_bool(_clear_across(o, 8.0)).is_false()
	assert_bool(_clear_across(o, 8.0, OverlayScript.RUIN_ZONE_HEIGHT_INCHES + 0.2)).is_true()


func test_shelf_forest_hull_is_area_terrain_of_tree_height() -> void:
	var o := _overlay_fed([_shape(OverlayScript.TerrainType.FOREST, Vector2(6, 6), [])])
	assert_bool(_clear_across(o, 6.0)).is_false()
	assert_bool(_clear_across(o, 6.0, OverlayScript.TREE_HEIGHT_INCHES + 0.2)).is_true()


# === Free-placed pieces are typed by kind and listed once (main._sandbox_terrain_shapes) ===

func test_free_pieces_are_typed_by_kind_and_listed_exactly_once() -> void:
	var ruin := _prop("ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, Vector2(3, 3), [0.0])
	var forest := _group("forest_a", ObjectManager.SandboxPropKind.FOREST, Vector2(6, 6))
	var hazard := _group("mines_a", ObjectManager.SandboxPropKind.HAZARD_CLUSTER, Vector2(6, 6))
	var pieces := ObjectManager.sandbox_pieces(get_tree())
	for n in [ruin, forest, hazard]:
		assert_int(pieces.count(n)).is_equal(1)   # TerrainGroupBase is in two groups — never listed twice
	var want := {ruin: TerrainRules.TerrainType.RUINS, forest: TerrainRules.TerrainType.FOREST,
		hazard: TerrainRules.TerrainType.DANGEROUS}
	for n in want:
		assert_int(ObjectManager.sandbox_terrain_type(int(n.prop_kind))).is_equal(int(want[n]))   # a forest is difficult, not RUINS


# === A free shelf solid is a CONTAINER: impassable + solid sight, 6x3x2.5" (the grid Blocker's profile) ===

## The free solid's SandboxPropKind value. Saves and the MP spawn RPC carry the int, so it stays 3:
## appended after HAZARD_CLUSTER, never renumbered.
const SOLID_KIND := 3


func _solid_shape(yaw: float) -> Dictionary:
	return {"type": ObjectManager.sandbox_terrain_type(SOLID_KIND), "c": Vector2.ZERO,
		"he": Vector2(6, 3) * INCHES_TO_METERS * 0.5, "yaw": yaw, "slabs": []}


## World point of a local (along, across) offset in inches, in the node rotation.y convention
## TerrainRules.point_in_obb reads (local +X -> (cos, -sin)).
func _local_to_world(yaw: float, along_in: float, across_in: float) -> Vector3:
	var p := Vector2(cos(yaw), -sin(yaw)) * along_in + Vector2(sin(yaw), cos(yaw)) * across_in
	return Vector3(p.x, 0.0, p.y) * INCHES_TO_METERS


func test_free_solid_is_typed_container() -> void:
	assert_int(ObjectManager.sandbox_terrain_type(SOLID_KIND)).is_equal(TerrainRules.TerrainType.CONTAINER)


func test_free_solid_is_one_solid_box_of_container_height() -> void:
	var o := _overlay_fed([_solid_shape(0.0)])
	assert_int(_line_pieces(o).size()).is_equal(1)
	assert_bool(_clear_across(o, 6.0)).is_false()
	assert_float(o.surface_y_at(Vector2.ZERO)).is_equal_approx(OverlayScript.CONTAINER_HEIGHT_INCHES * INCHES_TO_METERS, 1e-6)
	# Solid, never area terrain: a model standing inside the footprint cannot see out of it.
	assert_bool(bool(o.sight().terrain_los(PackedFloat64Array([0.0, 0.0, 0.0, 0.0125, 0.0254]),
		PackedFloat64Array([6.0 * INCHES_TO_METERS, 0.0, 0.0, 0.0125, 0.0254]), false))).is_false()


func test_free_solid_footprint_is_exact_at_any_yaw() -> void:
	var inside := TerrainRules.TerrainType.CONTAINER
	var outside := TerrainRules.TerrainType.NONE
	for deg in [0.0, 45.0, 90.0]:
		var yaw := deg_to_rad(deg)
		var o := _overlay_fed([_solid_shape(yaw)])
		assert_int(o.get_terrain_at_world_position(_local_to_world(yaw, 2.9, 1.4))).is_equal(inside)
		assert_int(o.get_terrain_at_world_position(_local_to_world(yaw, -2.9, -1.4))).is_equal(inside)
		assert_int(o.get_terrain_at_world_position(_local_to_world(yaw, 3.1, 0.0))).is_equal(outside)
		assert_int(o.get_terrain_at_world_position(_local_to_world(yaw, 0.0, 1.6))).is_equal(outside)
