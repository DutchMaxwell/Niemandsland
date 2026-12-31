extends GdUnitTestSuite
## The exact centre of the table is a point ON the table: a screen ray that meets it must not read as "off the table".


func test_a_ray_at_the_exact_centre_meets_the_table() -> void:
	var manager: ObjectManager = auto_free(ObjectManager.new())
	add_child(manager)
	var camera: Camera3D = auto_free(Camera3D.new())
	add_child(camera)
	# Straight down from 1 m above the centre, written as a basis: a rotation in degrees would miss zero by a hair.
	camera.global_transform = Transform3D(Basis(Vector3.RIGHT, Vector3(0, 0, -1), Vector3.UP), Vector3(0, 1, 0))
	camera.make_current()
	await get_tree().process_frame
	await get_tree().process_frame
	var middle := manager.get_viewport().get_visible_rect().size * 0.5
	# the ray itself must hit exactly zero, or this case would not be about the centre
	var hit: Variant = Plane(Vector3.UP, 0).intersects_ray(camera.project_ray_origin(middle), camera.project_ray_normal(middle))
	assert_str(var_to_str(hit)).is_equal(var_to_str(Vector3.ZERO))
	assert_vector(manager._get_table_position_at_screen(middle)).is_equal(Vector3.ZERO)
