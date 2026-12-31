extends GdUnitTestSuite
## The solo seat's rings and firing vector join the photo_mark group when main.gd builds them.

var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()
	t = null


func _marked(node: Node) -> void:
	assert_object(node).is_not_null()
	if node != null:
		(
			assert_bool(node.is_in_group(PhotoView.MARK_GROUP))
			. override_failure_message("%s is not marked" % node.name)
			. is_true()
		)


func test_solo_rings_and_firing_vector_are_marked() -> void:
	t = await SkirmishTable.boot(self, "H")
	var pulse: MeshInstance3D = t.main._solo_spawn_pulse_ring(Vector3.ZERO, Color.RED)
	_marked(pulse)
	var picked: MeshInstance3D = t.main._solo_spawn_picked_ring(Vector3.ZERO)
	_marked(picked)
	var a: GameUnit = t.unit("gff", 1, "Leader", 1, 3, -6, 0)
	var b: GameUnit = t.unit("gff", 2, "Leader", 1, 3, 6, 0)
	await t.runner.simulate_frames(3)
	var pair: Array = t.main._solo_spawn_fire_vector(a, b, "test", Color.RED)
	assert_array(pair).is_not_empty()
	for node in pair:
		_marked(node)
