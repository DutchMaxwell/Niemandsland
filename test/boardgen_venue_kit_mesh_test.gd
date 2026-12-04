extends GdUnitTestSuite
## The venue kit packer's mesh steps (tools/boardgen/venue_kit_mesh.gd): unused vertices dropped, dense scans cut to their budget,
## the GLB norm (footprint centre on the ground) baked into the vertices.

const KitMesh := preload("res://tools/boardgen/venue_kit_mesh.gd")


func _arrays(mesh: PrimitiveMesh) -> Array:
	return mesh.get_mesh_arrays()


func test_compact_keeps_only_the_used_vertices_renumbered() -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0, 0, 0), Vector3(9, 9, 9), Vector3(1, 0, 0), Vector3(0, 1, 0)])
	var out := KitMesh.compact(arrays, PackedInt32Array([0, 2, 3]))
	assert_int((out[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()).is_equal(3)
	assert_bool((out[Mesh.ARRAY_VERTEX] as PackedVector3Array).has(Vector3(9, 9, 9))).override_failure_message("an unused vertex shipped").is_false()
	assert_array(Array(out[Mesh.ARRAY_INDEX])).is_equal([0, 1, 2])


func test_a_dense_scan_is_cut_towards_its_share() -> void:
	var sphere := SphereMesh.new()
	sphere.radial_segments = 128
	sphere.rings = 64
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, _arrays(sphere))
	var before: int = (_arrays(sphere)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var cut := KitMesh.decimated(im, 0.1)
	var after: int = (cut.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	assert_int(after).override_failure_message("%d -> %d triangles" % [before, after]).is_less(before / 2)
	assert_int(after).is_greater(before / 50)
	assert_int((cut.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()).is_less((_arrays(sphere)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())


func test_the_norm_puts_the_footprint_centre_on_the_ground_origin() -> void:
	var root: Node3D = auto_free(Node3D.new())
	add_child(root)
	var mi := MeshInstance3D.new()
	var box := ArrayMesh.new()
	box.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(BoxMesh.new()))
	mi.mesh = box
	mi.position = Vector3(5, 2, -3)
	root.add_child(mi)
	KitMesh.to_norm(root)
	var aabb := mi.transform * mi.get_aabb()
	assert_vector(aabb.get_center() * Vector3(1, 0, 1)).is_equal_approx(Vector3.ZERO, Vector3.ONE * 0.0001)
	assert_float(aabb.position.y).is_equal_approx(0.0, 0.0001)
	assert_vector(mi.position).is_equal(Vector3.ZERO)
