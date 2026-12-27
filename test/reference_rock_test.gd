extends GdUnitTestSuite
## The rock of the menu's landscape: read from its file once per program.

const Props := preload("res://scripts/visual/reference_props.gd")


func _rock_file() -> String:
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 1.0, 1.0)
	box.material = StandardMaterial3D.new()
	body.mesh = box
	root.add_child(body)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	document.append_from_scene(root, state)
	var path := "user://rock_%d.glb" % Time.get_ticks_usec()
	assert_int(document.write_to_filesystem(state, path)).is_equal(OK)
	root.free()
	return path


func test_the_rock_is_read_once() -> void:
	var path := _rock_file()
	var first := Props.rock_from(path)
	assert_vector((first.bounds as AABB).size).is_equal_approx(Vector3(2.0, 1.0, 1.0), Vector3.ONE * 0.001)
	DirAccess.remove_absolute(path)   # reading it again would find nothing
	var second := Props.rock_from(path)
	assert_object(second.get("scene")).is_same(first.scene)
	var rock: Node3D = auto_free((second.scene as PackedScene).instantiate())
	assert_int(rock.find_children("*", "MeshInstance3D", true, false).size()).is_equal(1)


func test_a_file_that_is_no_rock_is_asked_for_again() -> void:
	var path := "user://no_rock_%d.glb" % Time.get_ticks_usec()
	assert_dict(Props.rock_from(path)).is_empty()
	var there := _rock_file()
	DirAccess.rename_absolute(there, path)
	assert_dict(Props.rock_from(path)).contains_keys(["scene", "bounds"])
	DirAccess.remove_absolute(path)
