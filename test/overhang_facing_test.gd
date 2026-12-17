extends GdUnitTestSuite
## Overhang fixes: the two assets flagged by the model audit get a VERIFIED oval-base long-axis
## facing that survives a live-manifest refresh (the live manifest replaces the bundled entries
## wholesale). Fixtures carry the measured mesh AABB shape (bike X-long; winged steed X-wingspan /
## Z-horse body — the overhang is the wings, NOT a sideways horse).

const OPRMgrScript := preload("res://scripts/opr_army_manager.gd")

## Measured ctex mesh footprint of `havoc_brothers/havoc_bikers` (raw GLB units; X is the longest).
const BIKE_SIZE := Vector3(0.8521, 0.6051, 0.4953)
## Its mesh sits off the model origin (raw GLB AABB centre), so placement must recentre the footprint.
const BIKE_MESH_OFFSET := Vector3(-0.07406, 0.0, -0.06735)
## Measured winged-steed footprint: X = wingspan, Z = horse body facing (+Z), X is the longest.
const STEED_SIZE := Vector3(5.3847, 4.5465, 3.6587)
## OPR oval bases of the affected options (metres, long side on Z as the AF parse delivers them).
const BIKE_BASE_W := 0.04667
const BIKE_BASE_D := 0.080
const STEED_BASE_W := 0.04907
const STEED_BASE_D := 0.080


func _mgr() -> Object:
	return auto_free(OPRMgrScript.new())


func _fixture(size: Vector3, mesh_offset: Vector3 = Vector3.ZERO) -> Node3D:
	var root := Node3D.new()
	add_child(root)
	auto_free(root)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.position = mesh_offset
	root.add_child(mesh)
	return root


func _lib_with_live_manifest() -> ModelLibrary:
	var lib := ModelLibrary.new()
	auto_free(lib)
	# Live manifest shape: the entries exist, but carry no long_axis (it replaces bundled data).
	lib.apply_manifest_text(JSON.stringify({
		"version": 1, "base_url": "",
		"models": {
			"havoc_brothers/havoc_bikers": {"url": "bike.glb", "sha256": "b", "size": 1},
			"vampiric_undead/vampire master#dual+winged_steed": {"url": "steed.glb", "sha256": "s", "size": 1},
		},
	}))
	return lib


func test_havoc_bike_turns_lengthwise_on_its_oval_base() -> void:
	var lib := _lib_with_live_manifest()
	var mgr := _mgr()
	var glb := _fixture(BIKE_SIZE, BIKE_MESH_OFFSET)
	var aabb: AABB = mgr._get_model_aabb(glb)
	assert_float(aabb.size.x).is_greater(aabb.size.z)
	var axis: String = lib.long_axis_override("havoc_brothers", "Havoc Bikers")
	assert_str(axis).is_equal("x")
	var fit: Dictionary = mgr._compute_model_fit(aabb, int(BIKE_BASE_D * 1000.0), 0, 0.0,
		int(BIKE_BASE_W * 1000.0), false, AABB(), true, 1.0)
	var s: float = float(fit["scale"])
	glb.scale = Vector3(s, s, s)
	glb.position.y = float(fit["y_offset"])
	mgr._align_to_oval_long_axis(glb, aabb, true, BIKE_BASE_W, BIKE_BASE_D, false, axis)
	assert_float(absf(glb.rotation.y)).is_equal_approx(PI / 2.0, 0.001)
	var placed: AABB = glb.transform * mgr._get_model_aabb(glb)
	# The mesh AABB long axis now runs along the base's long axis (Z).
	assert_float(placed.size.z).is_greater(placed.size.x)
	# Translation only (scale unchanged) and the footprint centre sits on the base centre (1 mm).
	var centre: Vector3 = placed.get_center()
	assert_float(absf(centre.x)).is_less_equal(0.001)
	assert_float(absf(centre.z)).is_less_equal(0.001)
	assert_float(glb.scale.x).is_equal_approx(s, 0.0001)


func test_winged_steed_is_pinned_z_and_faces_along_its_oval_base() -> void:
	var lib := _lib_with_live_manifest()
	var mgr := _mgr()
	var glb := _fixture(STEED_SIZE)
	var aabb: AABB = mgr._get_model_aabb(glb)
	assert_float(aabb.size.x).is_greater(aabb.size.z)   # wingspan crosses X; that is the accepted overhang
	var axis: String = lib.long_axis_override(
		"vampiric_undead", "Vampire Master#dual+winged_steed")
	assert_str(axis).is_equal("z")
	mgr._align_to_oval_long_axis(glb, aabb, true, STEED_BASE_W, STEED_BASE_D, false, axis)
	# No turn: the horse's +Z body/facing runs along the base's long axis (Z); only the wings span X.
	assert_float(glb.rotation.y).is_equal_approx(0.0, 0.001)
	var placed: AABB = glb.transform * mgr._get_model_aabb(glb)
	assert_float(placed.size.x).is_greater(placed.size.z)
	var centre: Vector3 = placed.get_center()
	assert_float(absf(centre.x)).is_less_equal(0.001)
	assert_float(absf(centre.z)).is_less_equal(0.001)
