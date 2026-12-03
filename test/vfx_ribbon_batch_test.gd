extends GdUnitTestSuite
## VfxRibbonBatch: every tracer of a volley is one slot in ONE MultiMesh (one draw call), ticked from packed arrays;
## a slot frees when its life is over, the batch frees itself when empty, and a full ring buffer evicts, never grows.

const BatchScript = preload("res://scripts/vfx/vfx_ribbon_batch.gd")


func _batch() -> VfxRibbonBatch:
	var b: VfxRibbonBatch = BatchScript.new()
	add_child(b)
	return b


func test_a_volley_of_tracers_is_one_node_and_frees_itself(timeout := 3000) -> void:
	var host := auto_free(Node3D.new()) as Node3D
	add_child(host)
	var b: VfxRibbonBatch = BatchScript.new()
	host.add_child(b)
	for i in 10:
		b.push_ribbon(Vector3(0, 0.03, i * 0.05), Vector3(0.3, 0.03, i * 0.05), Color(1.0, 0.6, 0.2), 0.005, 0.2)
	assert_int(host.get_child_count()).override_failure_message("10 tracers, one MultiMesh").is_equal(1)
	assert_int(b.active_count()).is_equal(10)
	assert_int(b.multimesh.instance_count).is_equal(BatchScript.MAX_RIBBONS)
	await get_tree().create_timer(0.5).timeout
	assert_int(host.get_child_count()).override_failure_message("empty batch frees itself").is_equal(0)


func test_a_static_thread_is_marked_and_fades_after_its_life(timeout := 3000) -> void:
	var b := _batch()
	b.auto_free_when_empty = false
	var slot := b.push_ribbon(Vector3.ZERO, Vector3(0.3, 0, 0), Color.WHITE, 0.0036, BatchScript.STATIC_LIFE_S, 0.0, true)
	assert_bool(b.is_slot_static(slot)).is_true()
	await get_tree().create_timer(BatchScript.STATIC_LIFE_S + 0.2).timeout
	assert_int(b.active_count()).is_equal(0)
	assert_bool(b.is_slot_static(slot)).is_false()
	b.free()


func test_a_full_ring_buffer_evicts_instead_of_growing() -> void:
	var b := _batch()
	for i in BatchScript.MAX_RIBBONS + 7:
		b.push_ribbon(Vector3.ZERO, Vector3(0.3, 0, 0), Color.WHITE, 0.005, 5.0)
	assert_int(b.multimesh.instance_count).is_equal(BatchScript.MAX_RIBBONS)
	assert_int(b.active_count()).is_equal(BatchScript.MAX_RIBBONS)
	b.free()
