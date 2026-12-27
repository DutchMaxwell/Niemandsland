extends GdUnitTestSuite
## Cancel after a regiment block has walked: tray and figures go back together, on the own table and on the other one.
## Real: the main scene, NmlCore, the Start door, `CoreActivation.cancel`, `NetworkManager`'s receivers. Constructed: the
## units, a recording network, and the walk (the tray is set aside as a drag leaves it).

const TOL_M := 0.001   # 1 mm


## The other table shows the walked block and gets back from the messages alone.
func test_cancel_puts_the_whole_block_back_on_both_tables() -> void:
	var t: SkirmishTable = await SkirmishTable.boot(self, "O")
	var block := t.unit("aofr", 1, "Block", 10, 1, 0.0, -12.0, {})
	t.unit("aofr", 2, "Foe", 1, 1, 0.0, 14.0)
	block.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	var tray: Node3D = t.main.opr_army_manager.form_regiment(block).tray
	var pieces: Array = [tray] + block.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var start: Array = pieces.map(func(n: Node3D) -> Transform3D: return n.global_transform)
	assert_bool(await t.start(block)).override_failure_message("fixture: the activation did not open").is_true()
	tray.global_position += Vector3(0.05, 0.0, 0.08)
	tray.rotation.y += 0.3
	var walked := tray.transform
	t.net.wire.clear()
	CoreActivation.cancel(t.main, block)
	_assert_back(pieces, start, "own table")
	tray.transform = walked   # what the other table shows until the messages arrive
	for f: Dictionary in t.net.wire.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "rpc"):
		if str(f["p"]["m"]) in ["move_object_networked", "rotate_object_networked", "move_objects_batch_networked",
				"rotate_objects_batch_networked", "sync_regiment_pose"]:
			t.real_net().callv(str(f["p"]["m"]), f["p"]["a"])
	_assert_back(pieces, start, "other table")
	t.teardown()


func _assert_back(pieces: Array, start: Array, where: String) -> void:
	for i in pieces.size():
		var now: Transform3D = (pieces[i] as Node3D).global_transform
		assert_float(now.origin.distance_to((start[i] as Transform3D).origin)).override_failure_message(
			"%s: %s is %.3f m from its start" % [where, "the tray" if i == 0 else "figure %d" % i, now.origin.distance_to((start[i] as Transform3D).origin)]).is_less(TOL_M)
		assert_float(now.basis.z.angle_to((start[i] as Transform3D).basis.z)).override_failure_message("%s: piece %d is turned" % [where, i]).is_less(0.001)
