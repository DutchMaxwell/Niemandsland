extends GdUnitTestSuite
## Import a joined pair in either list order. Pick the actual collision bodies through the viewport.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const HERO_FRONT := 200  # The core's AoF:R Hero front-row epoch.

var _before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _armies: OPRArmyManager
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	_armies = _main.opr_army_manager


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	Boot.free_stray_root_nodes(get_tree(), _before)


func _list(hero_first: bool, base_mm: int) -> OPRApiClient.OPRArmy:
	var host := {
		"id": "guards", "selectionId": "a", "name": "Guards", "size": 10, "bases": {"square": "25"}
	}
	var hero := {
		"id": "captain",
		"selectionId": "b",
		"joinToUnit": "a",
		"name": "Captain",
		"size": 1,
		"bases": {"square": str(base_mm)},
		"rules": ["Hero", "Tough(3)"]
	}
	var army := _armies.api_client.build_army_offline(
		{
			"gameSystem": "aofr",
			"name": "Patrol",
			"units": [hero, host] if hero_first else [host, hero]
		}
	)
	army.player_id = 1
	return army


func _slots(tray: RegimentTray, host: GameUnit, hero: Node3D, base_mm: int) -> void:
	var core: Object = CoreActivation.rules_core()
	var base := Vector2.ONE * float(base_mm) * 0.001
	var slots: PackedVector2Array = core.regiment_block_slots(
		Vector2(0.025, 0.025),
		10,
		PackedVector2Array([base]),
		tray.frontage,
		AiActRecorder.rules_epoch
	)
	if AiActRecorder.rules_epoch < HERO_FRONT:
		assert_int(slots.size()).is_zero()
		var spot := Vector2(tray.global_position.x, tray.global_position.z)
		var row: PackedVector2Array = core.regiment_hero_spots(spot, 1)
		assert_vector(Vector2(hero.global_position.x, hero.global_position.z)).is_equal_approx(
			row[0], Vector2.ONE * 1e-5
		)
		return
	assert_int(slots.size()).is_equal(11)
	if slots.size() != 11:
		return
	for i in 11:
		var model: Node3D = host.models[i].node if i < 10 else hero
		assert_vector(Vector2(model.position.x, model.position.z)).is_equal_approx(
			slots[i], Vector2.ONE * 1e-5
		)


func _drag_and_turn(
	camera: Camera3D, tray: RegimentTray, pick: Node3D, other: Node3D, drag_m: Vector3
) -> void:
	var viewport := camera.get_viewport()
	var manager: ObjectManager = _main.object_manager
	manager.select_objects([])
	await get_tree().physics_frame
	await get_tree().physics_frame
	var at := camera.unproject_position(pick.global_position)
	var origin := camera.project_ray_origin(at)
	var ray := PhysicsRayQueryParameters3D.create(
		origin, origin + camera.project_ray_normal(at) * 3.0
	)
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(ray)
	assert_object(hit.get("collider")).is_same(pick)
	var to := camera.unproject_position(pick.global_position + drag_m)
	var from := tray.global_position
	var offset := tray.to_local(other.global_position)
	var picked_offset := tray.to_local(pick.global_position)
	Boot.motion_canvas(viewport, at)
	Boot.click_canvas(viewport, at, true)
	assert_array(manager.get_selected_objects()).is_equal([tray])
	Boot.motion_canvas(viewport, to, to - at)
	await Boot.settle(get_tree(), 2)
	Boot.click_canvas(viewport, to, false)
	await get_tree().create_timer(0.3).timeout
	assert_float(tray.global_position.distance_to(from)).is_greater(0.08)
	assert_vector(pick.global_position).is_equal_approx(
		tray.to_global(picked_offset), Vector3.ONE * 1e-5
	)
	assert_vector(other.global_position).is_equal_approx(tray.to_global(offset), Vector3.ONE * 1e-5)
	var before := tray.rotation.y
	var target := tray.global_position + tray.global_basis.x * 0.12
	Boot.motion_canvas(viewport, camera.unproject_position(target))
	manager.step_regiment_cursor_rotation(0.016)
	assert_float(absf(tray.rotation.y - before)).is_greater(0.01)
	assert_vector(pick.global_position).is_equal_approx(
		tray.to_global(picked_offset), Vector3.ONE * 1e-5
	)
	assert_vector(other.global_position).is_equal_approx(tray.to_global(offset), Vector3.ONE * 1e-5)


func test_host_first_hero_fits_the_front_rank() -> void:
	await _joined(false, 25, HERO_FRONT)


func test_hero_first_larger_base_stands_beside_the_block() -> void:
	await _joined(true, 60, HERO_FRONT)


func test_before_front_row_epoch_keep_the_heroes_behind() -> void:
	await _joined(true, 25, HERO_FRONT - 1)


func _joined(hero_first: bool, base_mm: int, epoch: int) -> void:
	AiActRecorder.rules_epoch = epoch
	var army := _list(hero_first, base_mm)
	await Import.accept(_main, army)
	# Exercise the stock drop on its own, including its deferred formation on older tables.
	if _armies.regiments.is_empty():
		await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var host: GameUnit = _armies.unit_to_game_unit[army.units[1 if hero_first else 0]]
	var hero: GameUnit = _armies.unit_to_game_unit[army.units[0 if hero_first else 1]]
	assert_array(host.get_attached_heroes()).is_equal([hero])
	assert_object(hero.get_attached_to()).is_same(host)
	assert_int(_armies.regiments.size()).is_equal(1)
	assert_bool(_armies.regiments.has(hero.unit_id)).is_false()
	var tray: RegimentTray = _armies.regiments[host.unit_id].tray
	assert_int(tray.start_models).is_equal(host.models.size())
	# Pose sync must carry each member's network ID and local X/Z once.
	var offsets := tray.member_offsets()
	var ids := offsets.slice(0, offsets.size(), 3)
	assert_int(ids.size()).is_equal(11)
	var soldier: Node3D = host.models[0].node
	var rider: Node3D = hero.models[0].node
	for member: ModelInstance in host.models + hero.models:
		var model: Node3D = member.node
		assert_object(model.get_parent()).is_same(tray)
		assert_int(ids.count(model.get_meta("network_id"))).is_equal(1)
		assert_object(model.get_meta(RegimentTray.MEMBER_META, null)).is_same(tray)
	assert_int(host.models.size()).is_equal(10)
	assert_int(hero.models.size()).is_equal(1)
	_slots(tray, host, rider, base_mm)
	var camera := Camera3D.new()
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.9
	camera.global_position = Vector3(0, 1.5, 0)
	camera.rotation.x = -PI / 2
	camera.make_current()
	# Put all imported trays in reach of the camera, keeping their members untouched.
	for i in _armies.regiments.size():
		_armies.regiments.values()[i].tray.global_position = Vector3(-0.15, 0, -0.1 + 0.2 * i)
	await _drag_and_turn(camera, tray, soldier, rider, Vector3(0.12, 0, 0.04))
	await _drag_and_turn(camera, tray, rider, soldier, Vector3(-0.04, 0, 0.12))
