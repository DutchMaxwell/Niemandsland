extends GdUnitTestSuite
## Count the real command channel calls, including frontage and pose traffic from a reform.


class CountingNet:
	extends "res://scripts/network_manager.gd"
	var sent: Array = []

	func is_multiplayer_active() -> bool:
		return true

	func send_command(type: String, payload: Variant = {}, _target_peer: int = 0) -> bool:
		if type == "rpc" and str(payload.m).begins_with("sync_regiment_"):
			sent.append(payload)
		return true


var _net: CountingNet
var _army: OPRArmyManager
var _unit: GameUnit


func before_test() -> void:
	_net = auto_free(CountingNet.new())
	_army = auto_free(OPRArmyManager.new())
	_army.network_manager = _net
	_net.army_manager = _army
	var objects: Node3D = auto_free(Node3D.new())
	add_child(objects)
	_army.object_manager = objects
	_unit = GameUnit.new()
	_unit.unit_id = "block"
	_unit.unit_properties = {"base_width_mm": 25, "base_depth_mm": 25, "regiment_mode": true}
	for i in 5:
		var model := ModelInstance.new()
		model.unit = _unit
		model.model_index = i
		model.wounds_max = 1
		model.wounds_current = 1
		model.is_alive = true
		model.node = Node3D.new()
		objects.add_child(model.node)
		_unit.models.append(model)


func after_test() -> void:
	# The unit and its models hold references to each other.
	_unit.models.clear()


func test_restoring_a_snapshot_applies_casualties_without_sending() -> void:
	var reg := _army.restore_regiment(_unit, 5, Vector3.ZERO, 0.0, 1, 42)
	assert_int(reg.wounds_taken).is_equal(1)
	assert_int(_unit.get_alive_count()).is_equal(4)
	assert_array(_net.sent).is_empty()


func test_received_casualty_reforms_without_sending_even_on_repeat() -> void:
	var reg := _army.restore_regiment(_unit, 5, Vector3.ZERO, 0.0, 0, 42)
	_net.sent.clear()
	var deltas := []
	_army.regiment_wounds_applied.connect(
		func(_unit_name, delta, _remaining, _pool): deltas.append(delta)
	)
	_net.sync_regiment_frontage(_unit.unit_id, 3)
	var first_slot: Vector3 = _unit.models[0].node.position
	_net.sync_regiment_wounds(_unit.unit_id, 1, {0: 1})
	assert_int(reg.wounds_taken).is_equal(1)
	assert_int(_unit.get_alive_count()).is_equal(4)
	assert_bool(_unit.models[0].is_alive).is_false()
	assert_vector(_unit.models[1].node.position).is_equal(first_slot)
	assert_int(reg.frontage).is_equal(3)
	assert_array(_net.sent).is_empty()
	_net.sync_regiment_wounds(_unit.unit_id, 1, {0: 1})
	_net.sync_regiment_wounds(_unit.unit_id, 1, {1: 1})
	assert_bool(_unit.models[0].is_alive).is_true()
	assert_bool(_unit.models[1].is_alive).is_false()
	assert_array(_net.sent).is_empty()
	assert_array(deltas).is_equal([1])
	_army.regiment_revive_casualty(reg.tray)
	assert_array(_net.sent).is_equal(
		[{"m": "sync_regiment_wounds", "a": [_unit.unit_id, 0, {}, false]}]
	)


func test_local_casualty_sends_once() -> void:
	var reg := _army.restore_regiment(_unit, 5, Vector3.ZERO, 0.0, 0, 42)
	_net.sent.clear()
	_army.regiment_take_casualty(reg.tray)
	assert_int(_unit.get_alive_count()).is_equal(4)
	assert_array(_net.sent).is_equal(
		[{"m": "sync_regiment_wounds", "a": [_unit.unit_id, 1, {}, false]}]
	)
