extends GdUnitTestSuite
## Deployment: a drop that leaves a model where it cannot physically stand (past the table edge, on impassable ground, on
## another base with no room beside) goes back to where the drag started, with one battle-log line naming the reason. A
## figure dropped on another figure with room beside slides there and stays. A rule break stands, and so does a unit
## carried back to its tray. The Start gate refuses the same list.
##
## Real: scenes/main.tscn on its 6x4 ft table, ObjectManager's release path with its slide, the rules core's answer, the
## Start button's own function. Constructed: the units (no import, no meshes). Every case but the opponent's is a
## two-human table without an AI seat.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")
const ReserveFacade := preload("res://test/support/reserve_facade.gd")

const EDGE_Z := 0.6096   # half the depth of the 4 ft side
const R := 0.016         # a 32 mm round base
const HOME := Vector3(0.0, 0.0, 0.45)
const TRAY := Vector3(0.0, 0.0, 0.9)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.table_size(_main, Vector2(6, 4))
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A unit whose models stand at `places`, each node naming its model as a spawned miniature does.
func _unit(pid: int, unit_name: String, places: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, places)
	for m: ModelInstance in u.models:
		m.node.set_meta("model_instance", m)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A regiment of `count` bases of 25 x `depth_mm` mm, its tray at `at`.
func _block(pid: int, unit_name: String, count: int, depth_mm: int, at: Vector3) -> Node3D:
	var places: Array = []
	for i in count:
		places.append(at + Vector3(0.025 * i, 0.0, 0.0))
	var u := _unit(pid, unit_name, places)
	u.unit_properties.merge({"regiment_mode": true, "game_system": "aofr", "base_is_square": true, "base_is_oval": false,
		"base_width_mm": 25, "base_depth_mm": depth_mm, "base_size_round": 25}, true)
	var tray: Node3D = _main.opr_army_manager.form_regiment(u).tray
	tray.global_position = at
	return tray


## A regiment host with one attached Hero, its tray at `at`; returns [tray, host, hero].
func _block_with_hero(pid: int, host_name: String, hero_name: String, at: Vector3) -> Array:
	var places: Array = []
	for i in 10:
		places.append(at + Vector3(0.025 * i, 0.0, 0.0))
	var host := _unit(pid, host_name, places)
	host.unit_properties.merge({"regiment_mode": true, "game_system": "aofr", "base_is_square": true,
		"base_is_oval": false, "base_width_mm": 25, "base_depth_mm": 25, "base_size_round": 25}, true)
	var hero := _unit(pid, hero_name, [at])
	hero.unit_properties.merge({"base_is_square": true, "base_is_oval": false, "base_width_mm": 25,
		"base_depth_mm": 25, "base_size_round": 25, "rules": ["Hero"]}, true)
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var tray: Node3D = _main.opr_army_manager.form_regiment(host).tray
	tray.global_position = at
	return [tray, host, hero]


## Drags `nodes` by `by` and lets go: the state a pickup sets, then the real release.
func _drag(nodes: Array[Node3D], by: Vector3) -> void:
	var om: ObjectManager = _main.object_manager
	om._selected_objects = nodes
	for n in nodes:
		om._drag_start_positions[n] = n.global_position
		om._drag_start_rotations[n] = n.rotation.y
	var from := nodes[0].global_position
	om._drag_anchor_object = nodes[0]
	om._drag_anchor_position = from
	om._drag_path_points = PackedVector2Array([Vector2(from.x, from.z), Vector2(from.x + by.x, from.z + by.z)])
	om._is_dragging = true
	for n in nodes:
		n.global_position += by
	om._stop_dragging()
	await E2EBoot.settle(get_tree())


func _drag_unit(u: GameUnit, by: Vector3) -> void:
	var nodes: Array[Node3D] = []
	for m: ModelInstance in u.models:
		nodes.append(m.node)
	await _drag(nodes, by)


func _at(u: GameUnit, i := 0) -> Vector2:
	var p := (u.models[i] as ModelInstance).node.global_position
	return Vector2(p.x, p.z)


func _refusals() -> Array:
	return _main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])) \
		.filter(func(t: String) -> bool: return t.contains("the drop goes back"))


func _assert_back(u: GameUnit, home: Vector3, why: String) -> void:
	assert_float(_at(u).distance_to(Vector2(home.x, home.z))) \
		.override_failure_message("%s stands at %s, not back at %s" % [u.get_name(), _at(u), home]).is_less(0.0005)
	assert_int(_refusals().size()).override_failure_message("one line per refused drop: %s" % [_refusals()]).is_equal(1)
	assert_str(str(_refusals()[0]) if not _refusals().is_empty() else "").contains(u.get_name()).contains(why)


func _assert_stands(u: GameUnit, at: Vector2, i := 0) -> void:
	assert_float(_at(u, i).distance_to(at)) \
		.override_failure_message("%s stands at %s, not where it was dropped, %s" % [u.get_name(), _at(u, i), at]).is_less(0.0005)
	assert_array(_refusals()).is_empty()


func test_a_drop_half_off_the_table_goes_back(timeout := 120000) -> void:
	var u := _unit(1, "Edge Walker", [HOME])
	await _drag_unit(u, Vector3(0.0, 0.0, EDGE_Z - HOME.z))
	_assert_back(u, HOME, "stands past the table edge")


func test_a_drop_onto_impassable_ground_goes_back_with_two_players(timeout := 120000) -> void:
	var o: Node3D = _main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(0.04, 0.0, 0.04))] = o.TerrainType.CONTAINER
	var u := _unit(2, "Climber", [HOME])
	await _drag_unit(u, Vector3(0.04, 0.0, 0.04 - HOME.z))
	_assert_back(u, HOME, "impassable terrain")


## With the switch at false a figure dropped on another figure slides beside it when there is room.
func test_a_model_dropped_on_another_one_slides_beside_it(timeout := 120000) -> void:
	_unit(1, "Stander", [Vector3.ZERO])
	var u := _unit(1, "Newcomer", [HOME])
	await _drag_unit(u, Vector3(2.0 * R - 0.005, 0.0, -HOME.z))
	assert_array(_refusals()).is_empty()
	var at := _at(u)
	assert_float(at.distance_to(Vector2.ZERO)) \
		.override_failure_message("Newcomer slid back to %s instead of beside the stander" % [at]).is_greater(2.0 * R - 0.0005)
	assert_float(at.y).override_failure_message("Newcomer went back to its start at %s" % [at]).is_less(0.05)


## A figure dropped into a full crowd at the table corner has no free place beside and goes back.
func test_a_model_dropped_into_a_full_crowd_goes_back(timeout := 120000) -> void:
	var corner := Vector3(0.9144 - R, 0.0, 0.6096 - R)
	var n := 0
	for ix in range(-3, 1):
		for iz in range(-3, 1):
			if ix == 0 and iz == 0:
				continue
			var p := corner + Vector3(ix * 1.5 * R, 0.0, iz * 1.5 * R)
			if absf(p.x) + R <= 0.9144 and absf(p.z) + R <= 0.6096:
				_unit(1, "Crowd %d" % n, [p])
				n += 1
	var u := _unit(1, "Newcomer", [HOME])
	await _drag_unit(u, corner - HOME)
	_assert_back(u, HOME, "table edge")


## Bases that touch stand: 0.3 mm of overlap is below the 0.5 mm tolerance.
func test_a_model_set_flush_beside_another_one_stands(timeout := 120000) -> void:
	_unit(1, "Stander", [Vector3.ZERO])
	var u := _unit(1, "Neighbour", [HOME])
	await _drag_unit(u, Vector3(2.0 * R - 0.0003, 0.0, -HOME.z))
	_assert_stands(u, Vector2(2.0 * R - 0.0003, 0.0))


## A model on the rim, another one dropped on its far side: whether it slides over the edge or not, it goes back.
func test_a_model_dropped_between_another_one_and_the_edge_goes_back(timeout := 120000) -> void:
	_unit(1, "Rim Guard", [Vector3(0.0, 0.0, EDGE_Z - R - 0.001)])
	var u := _unit(1, "Latecomer", [HOME])
	await _drag_unit(u, Vector3(0.0, 0.0, EDGE_Z - R - HOME.z))
	_assert_back(u, HOME, "Latecomer")


## Two models of one drag that overlap already on their tray were not dropped on each other: the slide parts them.
func test_models_carried_in_on_each_other_are_parted_not_refused(timeout := 120000) -> void:
	var u := _unit(1, "Huddle", [TRAY, TRAY + Vector3(0.02, 0.0, 0.0)])
	await _drag_unit(u, HOME - TRAY)
	assert_float(_at(u).distance_to(_at(u, 1))).is_greater(2.0 * R - 0.0005)
	assert_float(_at(u).distance_to(Vector2(HOME.x, HOME.z))).is_less(0.02)
	assert_array(_refusals()).is_empty()


## A squad placed model by model: its models still on the tray are off the table and hold nothing up.
func test_models_placed_one_by_one_stand(timeout := 120000) -> void:
	var places: Array = range(4).map(func(i: int) -> Vector3: return TRAY + Vector3(0.033 * i, 0.0, 0.0))
	var u := _unit(1, "Squad", places)
	for i in 4:
		await _drag([(u.models[i] as ModelInstance).node] as Array[Node3D], HOME - TRAY)
		_assert_stands(u, Vector2(0.033 * i, HOME.z), i)


func test_a_unit_carried_back_to_its_tray_stands(timeout := 120000) -> void:
	var u := _unit(1, "Second Thoughts", [HOME, HOME + Vector3(0.033, 0.0, 0.0)])
	await _drag_unit(u, TRAY - HOME)
	_assert_stands(u, Vector2(TRAY.x, TRAY.z))


## Warned, never refused: far outside both deployment zones, and out of coherency.
func test_a_rule_break_stands(timeout := 120000) -> void:
	var u := _unit(1, "Eager", [HOME, HOME + Vector3(0.3, 0.0, 0.0)])
	await _drag_unit(u, Vector3(0.0, 0.0, -HOME.z))
	_assert_stands(u, Vector2.ZERO)


## Every unit of one drag is judged, not only the grabbed one.
func test_every_unit_of_one_drag_is_judged(timeout := 120000) -> void:
	var grabbed := _unit(1, "Grabbed", [Vector3(0.0, 0.0, 0.3)])
	var along := _unit(1, "Taken Along", [Vector3(0.2, 0.0, 0.5)])
	await _drag([(grabbed.models[0] as ModelInstance).node, (along.models[0] as ModelInstance).node] as Array[Node3D],
		Vector3(0.0, 0.0, 0.1))
	_assert_back(along, Vector3(0.2, 0.0, 0.5), "stands past the table edge")
	assert_float(_at(grabbed).distance_to(Vector2(0.0, 0.3))).is_less(0.0005)


## A regiment is dragged by its tray; its last file past the edge sends the whole block back.
func test_a_regiment_block_goes_back_as_one(timeout := 120000) -> void:
	var tray := _block(1, "Spears", 10, 25, Vector3(0.0, 0.0, 0.4))
	var max_z := -INF
	for child in tray.get_children():
		if child is Node3D and child.has_meta("model_instance"):
			max_z = maxf(max_z, child.global_position.z - tray.global_position.z)
	var half_depth := 0.0125
	var to_edge := EDGE_Z - max_z - half_depth + 0.001 - tray.global_position.z
	await _drag([tray] as Array[Node3D], Vector3(0.0, 0.0, to_edge))
	assert_float(tray.global_position.distance_to(Vector3(0.0, 0.0, 0.4))) \
		.override_failure_message("the tray stands at %s" % tray.global_position).is_less(0.0005)
	assert_array(_refusals()).has_size(1)
	assert_str(str(_refusals()[0]) if not _refusals().is_empty() else "").contains("Spears").contains("table edge")


## A block turned in place onto a neighbour goes back. Before block movement the table only asks, so no line.
func test_a_block_turned_onto_a_neighbour_goes_back(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE - 1
	var tray := _block(1, "Spears", 10, 25, Vector3.ZERO)
	var max_z := 0.0
	for child in tray.get_children():
		if child is Node3D and child.has_meta("model_instance"):
			max_z = maxf(max_z, absf(child.global_position.z - tray.global_position.z))
	var half_depth := 0.0125
	var neighbour := _unit(1, "Neighbour", [Vector3(0.0, 0.0, max_z + half_depth + R + 0.002)])
	var om: ObjectManager = _main.object_manager
	om.select_objects([tray])
	om.rotate_selected_group(90.0)
	assert_float(tray.global_position.distance_to(Vector3.ZERO)).is_less(0.0005)
	assert_float(tray.rotation.y).is_between(-0.0005, 0.0005)
	assert_array(_refusals()).is_empty()
	assert_float(_at(neighbour).distance_to(Vector2(0.0, max_z + half_depth + R + 0.002))).is_less(0.0005)


## Once a block may turn, the same turn goes back and one line names what it stood on.
func test_a_block_turned_onto_a_neighbour_names_what_it_stood_on(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var tray := _block(1, "Spears", 10, 25, Vector3.ZERO)
	var max_z := 0.0
	for child in tray.get_children():
		if child is Node3D and child.has_meta("model_instance"):
			max_z = maxf(max_z, absf(child.global_position.z - tray.global_position.z))
	var half_depth := 0.0125
	var neighbour := _unit(1, "Neighbour", [Vector3(0.0, 0.0, max_z + half_depth + R + 0.002)])
	var om: ObjectManager = _main.object_manager
	om.select_objects([tray])
	om.rotate_selected_group(90.0)
	assert_float(tray.global_position.distance_to(Vector3.ZERO)).is_less(0.0005)
	assert_float(tray.rotation.y).is_between(-0.0005, 0.0005)
	assert_array(_refusals()).has_size(1)
	assert_str(str(_refusals()[0]) if not _refusals().is_empty() else "").contains("Spears").contains("Neighbour")
	assert_float(_at(neighbour).distance_to(Vector2(0.0, max_z + half_depth + R + 0.002))).is_less(0.0005)


## An attached Hero alone past the edge goes back.
func test_an_attached_hero_alone_over_the_edge_goes_back(timeout := 120000) -> void:
	var made := _block_with_hero(1, "Host", "Hero", HOME)
	var hero := made[2] as GameUnit
	var node: Node3D = hero.models[0].node
	var home := node.global_position
	var hero_r := SoloController.model_base_radius_m(hero.models[0])
	await _drag([node] as Array[Node3D], Vector3(0.0, 0.0, EDGE_Z - hero_r + 0.001 - home.z))
	assert_float(node.global_position.distance_to(home)).is_less(0.0005)
	assert_array(_refusals()).has_size(1)
	assert_str(str(_refusals()[0]) if not _refusals().is_empty() else "").contains("Hero").contains("table edge")


## The guard of the case above: bases of 25x50 mm stand flush in their block.
func test_a_cavalry_block_can_be_placed(timeout := 120000) -> void:
	var tray := _block(1, "Riders", 5, 50, TRAY)
	await _drag([tray] as Array[Node3D], HOME - TRAY)
	assert_float(Vector2(tray.global_position.x, tray.global_position.z).distance_to(Vector2(HOME.x, HOME.z))) \
		.override_failure_message("the tray stands at %s: %s" % [tray.global_position, _refusals()]).is_less(0.0005)
	assert_array(_refusals()).is_empty()


## After deployment the table is the players': the same drop stands.
func test_the_same_drop_stands_once_the_battle_runs(timeout := 120000) -> void:
	var u := _unit(1, "Free Mover", [HOME])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await _drag_unit(u, Vector3(0.0, 0.0, EDGE_Z - HOME.z))
	_assert_stands(u, Vector2(0.0, EDGE_Z))


## A table as an older save brings it: two units on one spot. The Start gate refuses and names them.
func test_start_refuses_stacked_units_and_names_them(timeout := 120000) -> void:
	_unit(1, "Stacked A", [HOME])
	_unit(2, "Stacked B", [HOME + Vector3(0.01, 0.0, 0.0)])

	ReserveFacade.press_start(_main)

	assert_bool(_main.opr_army_manager.is_deployment_phase()) \
		.override_failure_message("the battle began with one unit standing on the other").is_true()
	var lines: Array = _main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"]))
	assert_bool(lines.any(func(t: String) -> bool: return t.begins_with("Start refused") and t.contains("Stacked A stands on top of Stacked B"))) \
		.override_failure_message("no line says why: %s" % [lines]).is_true()


## The opponent's no-free-spot rung sets a unit up on the fewest models: that must not hold the start for ever.
func test_an_overcrowded_opponent_does_not_hold_the_start(timeout := 120000) -> void:
	SoloHarness.start(_main)
	_unit(1, "Mine", [HOME])
	_unit(2, "Crowd A", [-HOME])
	_unit(2, "Crowd B", [-HOME + Vector3(0.01, 0.0, 0.0)])

	ReserveFacade.press_start(_main)

	assert_bool(_main.opr_army_manager.is_deployment_phase()) \
		.override_failure_message("Start stays refused over the opponent's own crowding").is_false()
