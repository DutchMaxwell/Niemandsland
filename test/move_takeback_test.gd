extends GdUnitTestSuite
## #162 — MoveTakebackAction: restores position AND facing, erases the drop's chalk +
## ledger proof, is NOT redoable (a redone take-back would re-place models without
## their proof), and expires when the window closes — while plain Move/Rotate actions
## (terrain bookkeeping) survive the expiry untouched.


func _node_at(pos: Vector3, rot: float) -> Node3D:
	var n: Node3D = auto_free(Node3D.new())
	add_child(n)
	n.global_position = pos
	n.rotation.y = rot
	return n


class OtherTable extends Node:
	var sent := []
	func is_multiplayer_active() -> bool: return true
	func broadcast_move(_id: int, pos: Vector3) -> void: sent.append(pos)
	func broadcast_rotation(_id: int, _rot: float) -> void: pass
	func broadcast_move_trails_undo(_owner: int, _unit: String, _drop: int) -> void: pass
	func broadcast_unit_property(unit: GameUnit, key: String, value: Variant) -> void:
		if key == VanguardPlacement.FROM:
			sent.append([unit, value])


func test_taking_back_a_joined_hero_sends_the_squads_deployment_after_its_position(
		both: bool, _test_parameters := [[false], [true]]) -> void:
	var peer: OtherTable = auto_free(OtherTable.new())
	var um: UndoManager = auto_free(UndoManager.new())
	add_child(um)
	var hero := GameUnit.new()
	var squad := GameUnit.new()
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var n := _node_at(Vector3(0.3, 0, 0), 0.0)
	n.set_meta("network_id", 1)
	var old := [[0.0, 0.0], [0.2, 0.0]]
	squad.unit_properties[VanguardPlacement.FROM] = old
	var pos := Vector3(0.2, 0, 0)
	if both:
		var base := _node_at(Vector3(0.1, 0, 0), 0.0)
		base.set_meta("network_id", 2)
		um.push(UndoManager.MoveTakebackAction.new([base], [Vector3.ZERO], [0.0],
			1, "squad", "Squad", 1, null, peer, null, 0, squad))
	um.push(UndoManager.MoveTakebackAction.new([n], [pos], [0.0],
		1, "hero", "Hero", 1, null, peer, null, 0, hero))
	squad.unit_properties[VanguardPlacement.FROM] = [[0.1 if both else 0.0, 0.0], [0.3, 0.0]]
	um.undo_for(0)
	await get_tree().process_frame
	assert_array(squad.unit_properties[VanguardPlacement.FROM]).is_equal(old)
	var expected := [pos, Vector3.ZERO, [squad, old]] if both else [pos, [squad, old]]
	assert_array(peer.sent).is_equal(expected)
	assert_bool(hero.unit_properties.has(VanguardPlacement.FROM)).is_false()
	squad.unit_properties.erase("attached_heroes")


func test_takeback_restores_position_facing_and_erases_the_proof() -> void:
	var um: UndoManager = auto_free(UndoManager.new())
	add_child(um)
	var trails: MoveTrails = auto_free(MoveTrails.new())
	add_child(trails)
	trails.commit_trail(1, "u1", "Unit 1", 7,
		PackedVector2Array([Vector2(0, 0), Vector2(1, 1)]), 0.02, 1, 100)
	var n := _node_at(Vector3(1, 0, 1), 0.5)   # post-drop pose (auto-faced)
	var nodes: Array[Node3D] = [n]
	var from_pos: Array[Vector3] = [Vector3.ZERO]
	var from_rot: Array[float] = [0.0]
	um.push(UndoManager.MoveTakebackAction.new(nodes, from_pos, from_rot,
		1, "u1", "Unit 1", 100, trails, null, null, 0))
	assert_str(um.undo_for(0)).contains("Take back")
	# Model back at its pre-drop spot AND pre-drop facing (auto-face is reverted).
	assert_vector(n.global_position).is_equal(Vector3.ZERO)
	assert_float(n.rotation.y).is_equal_approx(0.0, 0.001)
	# The drop's chalk + ledger proof are gone — the move never happened.
	assert_int(trails._trails.size()).is_equal(0)
	assert_int(trails.ledger.entries.size()).is_equal(0)
	# NOT redoable: the redo stack stays empty.
	assert_bool(um.can_redo()).is_false()


func test_expire_clears_takebacks_but_keeps_plain_moves() -> void:
	var um: UndoManager = auto_free(UndoManager.new())
	add_child(um)
	var n := _node_at(Vector3(2, 0, 0), 0.0)
	var nodes: Array[Node3D] = [n]
	var from_pos: Array[Vector3] = [Vector3.ZERO]
	var from_rot: Array[float] = [0.0]
	um.push(UndoManager.MoveTakebackAction.new(nodes, from_pos, from_rot,
		1, "u1", "Unit 1", 1, null, null, null, 0))
	var to_pos: Array[Vector3] = [Vector3(2, 0, 0)]
	um.push(UndoManager.MoveAction.new(nodes, from_pos, to_pos, null, 0))
	um.expire_move_takebacks()
	# The plain MoveAction (terrain) survives the expiry; the take-back is gone.
	assert_bool(um.can_undo()).is_true()
	assert_str(um.undo_for(0)).contains("Move")
	assert_str(um.undo_for(0)).is_equal("")

func test_one_take_back_undoes_two_units_dragged_together() -> void:
	var um: UndoManager = auto_free(UndoManager.new())
	add_child(um)
	var trails: MoveTrails = auto_free(MoveTrails.new())
	add_child(trails)
	trails.commit_trail(1, "u1", "Unit 1", 7,
		PackedVector2Array([Vector2(0, 0), Vector2(1, 1)]), 0.02, 1, 100)
	trails.commit_trail(1, "u2", "Unit 2", 8,
		PackedVector2Array([Vector2(1, 0), Vector2(2, 1)]), 0.02, 1, 100)
	var a := _node_at(Vector3(1, 0, 1), 0.5)
	var b := _node_at(Vector3(2, 0, 2), 0.5)
	um.push(UndoManager.MoveTakebackAction.new([a], [Vector3.ZERO], [0.0],
		1, "u1", "Unit 1", 100, trails, null, null, 0))
	um.push(UndoManager.MoveTakebackAction.new([b], [Vector3(1, 0, 0)], [0.0],
		1, "u2", "Unit 2", 100, trails, null, null, 0))
	assert_str(um.undo_for(0)).contains("Take back")
	assert_vector(a.global_position).is_equal(Vector3.ZERO)
	assert_vector(b.global_position).is_equal(Vector3(1, 0, 0))
	assert_int(trails._trails.size()).is_equal(0)
	assert_int(trails.ledger.entries.size()).is_equal(0)
