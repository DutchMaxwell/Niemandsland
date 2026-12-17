extends GdUnitTestSuite
## Overhang fixes: the two assets flagged by the model audit get a VERIFIED oval-base long-axis
## facing that survives a live-manifest refresh (the live manifest replaces the bundled entries
## wholesale). Fixtures carry the measured mesh AABB shape (bike X-long; winged steed X-wingspan /
## Z-horse body — the overhang is the wings, NOT a sideways horse).

const OPRMgrScript := preload("res://scripts/opr_army_manager.gd")

## Measured ctex mesh footprint of `havoc_brothers/havoc_bikers` (raw GLB units; X is the longest).
const BIKE_SIZE := Vector3(0.8521, 0.6051, 0.4953)
## Measured winged-steed footprint: X = wingspan, Z = horse body facing (+Z), X is the longest.
const STEED_SIZE := Vector3(5.3847, 4.5465, 3.6587)
## OPR oval bases of the affected options (metres, long side on Z as the AF parse delivers them).
const BIKE_BASE_W := 0.04667
const BIKE_BASE_D := 0.080
const STEED_BASE_W := 0.04907
const STEED_BASE_D := 0.080


func _mgr() -> Object:
	return auto_free(OPRMgrScript.new())


func _fixture(size: Vector3) -> Node3D:
	var root := Node3D.new()
	add_child(root)
	auto_free(root)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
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
	var glb := _fixture(BIKE_SIZE)
	var aabb: AABB = mgr._get_model_aabb(glb)
	assert_float(aabb.size.x).is_greater(aabb.size.z)
	var axis: String = lib.long_axis_override("havoc_brothers", "Havoc Bikers")
	assert_str(axis).is_equal("x")
	mgr._align_to_oval_long_axis(glb, aabb, true, BIKE_BASE_W, BIKE_BASE_D, false, axis)
	assert_float(absf(glb.rotation.y)).is_equal_approx(PI / 2.0, 0.001)
	var placed: AABB = glb.transform * mgr._get_model_aabb(glb)
	# The mesh AABB long axis now runs along the base's long axis (Z).
	assert_float(placed.size.z).is_greater(placed.size.x)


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
