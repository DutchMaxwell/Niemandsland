extends GdUnitTestSuite
## Online, a figure is named by its number (network_id). The figures of a regiment block are children of their tray, not of
## the ObjectManager: a message that names one must reach it there, as it reaches a loose figure.
## Real: the main scene, the block formed on its tray, `NetworkManager`'s receivers. Constructed: the units; the message
## bodies are called as the wire calls them.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const NET0 := 9800
const TOL_M := 0.001   # 1 mm

var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	_main = runner.scene()
	await runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _unit(title: String, x_in: float, first_number: int) -> GameUnit:
	var gu := ParityTable._make_unit(_main, {"game_system": "aofr", "faction_folder": "vampiric_undead", "defense": 5,
		"tough": 1, "z_step_in": 1.0, "player": 2, "name": title, "quality": 5, "models": 5, "x_in": x_in, "rules": []}, {})
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	for i in gu.models.size():
		var n: Node3D = (gu.models[i] as ModelInstance).node
		n.set_meta("network_id", first_number + i)
		if n.get_parent() != _main.object_manager:   # a loose figure stands below the ObjectManager, as an imported one does
			n.reparent(_main.object_manager)
	return gu


func _figure(gu: GameUnit, i: int) -> Node3D:
	return (gu.models[i] as ModelInstance).node


func test_a_message_reaches_a_figure_below_its_tray() -> void:
	var block := _unit("Block", 0.0, NET0)
	var loose := _unit("Loose", 12.0, NET0 + 100)
	var reg: Regiment = _main.opr_army_manager.form_regiment(block)
	var net: Node = _main.network_manager
	assert_object(_figure(block, 1).get_parent()).override_failure_message("the block has no tray").is_same(reg.tray)
	var to := Vector3(0.20, _figure(block, 1).global_position.y, -0.10)
	net.move_objects_batch_networked([NET0 + 1, to.x, to.y, to.z, NET0 + 101, 0.5, to.y, 0.1])
	assert_float(_figure(block, 1).global_position.distance_to(to)).override_failure_message(
		"the figure below the tray stayed at %s" % _figure(block, 1).global_position).is_less(TOL_M)
	assert_float(_figure(loose, 1).global_position.x).is_equal_approx(0.5, TOL_M)
	net.move_object_networked(NET0 + 2, 0.24, to.y, -0.10)
	assert_float(_figure(block, 2).global_position.x).is_equal_approx(0.24, TOL_M)
	net.rotate_object_networked(NET0 + 2, 0.5)
	net.rotate_objects_batch_networked([NET0 + 1, 0.25])
	assert_float(_figure(block, 2).rotation.y).is_equal_approx(0.5, 0.001)
	assert_float(_figure(block, 1).rotation.y).is_equal_approx(0.25, 0.001)
	assert_object(_main.object_manager.find_by_network_id(NET0 + 3)).override_failure_message(
		"a figure that arrives a second time would be built twice").is_same(_figure(block, 3))


## The numbers start again with a new list: the old block, on its way out, must not take what is meant for the new one.
func test_a_block_on_its_way_out_answers_to_no_number() -> void:
	var old := _unit("Old", 0.0, NET0)
	_main.opr_army_manager.form_regiment(old)
	var was := _figure(old, 0).global_position
	_figure(old, 0).get_parent().queue_free()
	var fresh := _unit("New", 6.0, NET0)
	_main.opr_army_manager.form_regiment(fresh)
	_main.network_manager.move_objects_batch_networked([NET0, 0.3, was.y, 0.2])
	assert_float(_figure(fresh, 0).global_position.x).is_equal_approx(0.3, TOL_M)
	assert_float(_figure(old, 0).global_position.x).is_equal_approx(was.x, TOL_M)
