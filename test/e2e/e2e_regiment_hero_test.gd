extends GdUnitTestSuite
## Import a joined pair in either list order. Pick the actual collision bodies through the viewport.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const SAVE := "user://test_joined_regiment.nml"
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
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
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
	var seats: Dictionary = core.regiment_block_seats(
		Vector2(0.025, 0.025),
		10,
		host.models.size(),
		PackedVector2Array([base]),
		tray.frontage,
		AiActRecorder.rules_epoch
	)
	var slots: PackedVector2Array = seats.get("slots", PackedVector2Array())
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
	camera: Camera3D,
	tray: RegimentTray,
	pick: Node3D,
	other: Node3D,
	drag_m: Vector3,
	quarter_turn := false
) -> void:
	var viewport := camera.get_viewport()
	var manager: ObjectManager = _main.object_manager
	# The import panel can still take a click near the centre as it fades out.
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 3000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(get_tree().root.get_children().any(loading)).is_false()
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
	if quarter_turn:
		manager.begin_rotation_capture()
		manager.rotate_selected_group(90.0)
		manager.commit_rotation_capture()
	else:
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
	var tray := _block(_armies, host, hero)
	var soldier: Node3D = host.models[0].node
	var rider: Node3D = hero.models[0].node
	_slots(tray, host, rider, base_mm)
	var camera := _camera()
	# Put all imported trays in reach of the camera, keeping their members untouched.
	for i in _armies.regiments.size():
		_armies.regiments.values()[i].tray.global_position = Vector3(-0.15, 0, -0.1 + 0.2 * i)
	await _drag_and_turn(camera, tray, soldier, rider, Vector3(0.12, 0, 0.04))
	await _drag_and_turn(camera, tray, rider, soldier, Vector3(-0.04, 0, 0.12))


func _camera() -> Camera3D:
	var camera := Camera3D.new()
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.9
	camera.global_position = Vector3(0, 1.5, 0)
	camera.rotation.x = -PI / 2
	camera.make_current()
	return camera


func _block(manager: OPRArmyManager, host: GameUnit, hero: GameUnit) -> RegimentTray:
	assert_array(host.get_attached_heroes()).is_equal([hero])
	assert_object(hero.get_attached_to()).is_same(host)
	assert_int(manager.regiments.size()).is_equal(1)
	assert_bool(manager.regiments.has(hero.unit_id)).is_false()
	var tray: RegimentTray = manager.regiments[host.unit_id].tray
	assert_int(tray.start_models).is_equal(host.models.size())
	# Pose sync must carry each member's network ID and local X/Z once.
	var offsets := tray.member_offsets()
	var ids := offsets.slice(0, offsets.size(), 3)
	assert_int(ids.size()).is_equal(11)
	for member: ModelInstance in host.models + hero.models:
		var model: Node3D = member.node
		assert_object(model.get_parent()).is_same(tray)
		assert_int(ids.count(model.get_meta("network_id"))).is_equal(1)
		assert_bool(model.has_meta(RegimentTray.MEMBER_META)).is_true()
		if model.has_meta(RegimentTray.MEMBER_META):
			assert_object(model.get_meta(RegimentTray.MEMBER_META)).is_same(tray)
	assert_int(host.models.size()).is_equal(10)
	assert_int(hero.models.size()).is_equal(1)
	assert_int(manager.regiments[host.unit_id].wounds_taken).is_zero()
	assert_object(hero.models[0].unit).is_same(hero)
	assert_object(hero.models[0].node.get_meta("game_unit")).is_same(hero)
	assert_object(hero.models[0].node.get_meta("model_instance")).is_same(hero.models[0])
	return tray


## Keep the paced sender and replay its encoded frames through the other table's real dispatcher.
class Seat:
	extends "res://scripts/network_manager.gd"
	var wire := []

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return 1 if is_host else 2

	func get_my_peer_id() -> int:
		return get_my_player_slot()

	func _is_session_host() -> bool:
		return is_host

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func send_command(type: String, payload: Variant = {}, _target: int = 0) -> bool:
		wire.append({"t": type, "p": payload})
		return true

	func relay(other: Seat, prefix: String) -> int:
		var sent := 0
		for f in wire:
			if f.t == "rpc" and str(f.p.m).begins_with(prefix):
				other._on_raw_command(get_my_peer_id(), MPCommand.encode(f.t, 1, f.p))
				sent += 1
		wire.clear()
		return sent


func _seat(table: Node, is_host: bool) -> Seat:
	var net := Seat.new()
	table.add_child(net)
	net.is_host = is_host
	net.peer_to_slot[1] = 1
	net.peer_to_slot[2] = 2
	net.validated_peers[2] = true
	net.army_manager = table.opr_army_manager
	net.army_manager.network_manager = net
	table.network_manager = net
	Import.wire_army_receivers(table, net)
	return net


func _same_block(host: GameUnit, hero: GameUnit, source: RegimentTray) -> RegimentTray:
	var guards := _armies.get_game_unit_by_id(host.unit_id)
	var captain := _armies.get_game_unit_by_id(hero.unit_id)
	assert_int(_armies.get_all_game_units().size()).is_equal(2)
	assert_object(guards).is_not_null()
	assert_object(captain).is_not_null()
	if guards == null or captain == null or not _armies.regiments.has(host.unit_id):
		fail("The receiving table needs both units and the host's tray")
		return null
	var tray := _block(_armies, guards, captain)
	assert_int(tray.get_meta("network_id")).is_equal(source.get_meta("network_id"))
	assert_bool(tray.global_transform.is_equal_approx(source.global_transform)).is_true()
	assert_str(captain.get_name()).is_equal(hero.get_name())
	assert_int(captain.models[0].wounds_max).is_equal(hero.models[0].wounds_max)
	assert_int(captain.models[0].wounds_current).is_equal(hero.models[0].wounds_current)
	for unit in [host, hero]:
		var copy := _armies.get_game_unit_by_id(unit.unit_id)
		for i in unit.models.size():
			var node: Node3D = unit.models[i].node
			var other: Node3D = copy.models[i].node
			assert_int(other.get_meta("network_id")).is_equal(node.get_meta("network_id"))
			assert_bool(other.global_basis.is_equal_approx(node.global_basis)).is_true()
			assert_vector(other.global_position).is_equal_approx(
				node.global_position, Vector3.ONE * 1e-5
			)
	return tray


func _check_publication(net: Seat, hero_first: bool) -> void:
	var units := []
	for frame in net.wire:
		if frame.t == "rpc" and frame.p.m == "sync_army_unit":
			units.append(frame.p.a[0])
	assert_int(units.size()).is_equal(2)
	if units.size() != 2:
		return
	var host: Dictionary = units[1 if hero_first else 0]
	var hero: Dictionary = units[0 if hero_first else 1]
	assert_bool(host.has("regiment")).is_true()
	assert_bool(hero.has("regiment")).is_false()
	assert_array(host.unit_properties.attached_heroes).is_equal([hero.unit_id])
	assert_str(hero.unit_properties.attached_to).is_equal(host.unit_id)


func _transfer(
	sender: Node,
	guest: Seat,
	hero_first: bool,
	camera: Camera3D,
	replacement := false,
	large := false
) -> void:
	var net: Seat = sender.network_manager
	var army := _list(hero_first, 50 if large else 25)
	# Start the wire at a formed army even on tables that still use a drop timer.
	var manager := net.army_manager
	if manager.armies.has(army.player_id):
		manager.retire_army(army.player_id)
	manager.armies[army.player_id] = army
	var models := await manager.spawn_army(army)
	if manager.regiments.is_empty():
		await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	await Import.publish(sender, army, models)
	_check_publication(net, hero_first)
	assert_int(net.relay(guest, "sync_army_")).is_equal(4)
	for i in 60:
		if not Import.army_syncing(_main):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(Import.army_syncing(_main)).is_false()
	assert_int(guest.relay(net, "sync_regiment_wounds")).is_zero()
	assert_bool(_main.save_manager.is_restore_in_flight()).is_false()
	var host: GameUnit = net.army_manager.get_game_unit(army.units[1 if hero_first else 0])
	var hero: GameUnit = net.army_manager.get_game_unit(army.units[0 if hero_first else 1])
	var source := _block(net.army_manager, host, hero)
	var tray := _same_block(host, hero, source)
	if tray == null:
		return
	if large:
		await _front_rank(sender, guest, host, hero, camera, source, tray)
		return
	# Carry a new pose and changed offsets by ID. Both ends of the block must now pick it.
	source.global_position = Vector3(-0.15, 0, -0.1)
	source.rotation.y = 0.32
	hero.models[0].node.position.x += 0.004
	RegimentTray.broadcast_poses(net, host.models)
	assert_int(net.relay(guest, "sync_regiment_pose")).is_equal(1)
	_same_block(host, hero, source)
	var rider: Node3D = _armies.get_game_unit_by_id(hero.unit_id).models[0].node
	var soldier: Node3D = _armies.get_game_unit_by_id(host.unit_id).models[0].node
	await _drag_and_turn(camera, tray, soldier, rider, Vector3(0.12, 0, 0.04))
	await _drag_and_turn(camera, tray, rider, soldier, Vector3(-0.04, 0, 0.12))
	RegimentTray.broadcast_poses(guest, _armies.get_game_unit_by_id(hero.unit_id).models)
	assert_int(guest.relay(net, "sync_regiment_pose")).is_equal(1)
	_same_block(host, hero, source)
	if not replacement:
		return
	# A fresh layout would lose these offsets. Only the Hero has taken a wound.
	host.models[0].node.position.z += 0.006
	assert_int(hero.models[0].wounds_max).is_greater(1)
	hero.models[0].wounds_current = hero.models[0].wounds_max - 1
	Import.send_state(sender, 2)
	var state: Dictionary = net.wire.back().p.state
	await Import.join(_main, state.duplicate(true))
	_same_block(host, hero, source)
	assert_int(sender.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	_same_block(host, hero, source)
	# Older tables wrote a second tray record for a joined Hero.
	for unit in state.game_units:
		if unit.unit_id == hero.unit_id:
			assert_bool(unit.has("regiment")).is_false()
			unit.regiment = {"frontage": 1, "network_id": 99001, "tray_rot_y": source.rotation.y}
	await Import.join(_main, state)
	_same_block(host, hero, source)


func test_host_first_on_receipt_then_replacement_rejoin_and_load() -> void:
	await _two_tables(false)


func test_hero_first_on_receipt_then_replacement_rejoin_and_load() -> void:
	await _two_tables(true)


func test_occupied_depth_keeps_the_front_on_both_tables_after_loss_and_load() -> void:
	await _two_tables(false, true)


func _front(tray: RegimentTray, anchor: Vector3, half_depth_m: float) -> void:
	var host: GameUnit = tray.get_meta("regiment").game_unit
	var rider: Node3D = host.get_attached_heroes()[0].models[0].node
	assert_float(tray.front_edge_offset(host)).is_equal_approx(half_depth_m, 1e-5)
	assert_vector(tray.core_pose().anchor).is_equal_approx(anchor, Vector3.ONE * 1e-5)
	# The 50 mm base touches the same front edge as the first rank.
	assert_float((anchor - rider.global_position).dot(tray.facing_dir())).is_equal_approx(
		0.025, 1e-5
	)
	assert_vector(tray.global_position).is_equal_approx(
		anchor - tray.facing_dir() * half_depth_m, Vector3.ONE * 1e-5
	)


func _front_rank(
	sender: Node,
	guest: Seat,
	host: GameUnit,
	hero: GameUnit,
	camera: Camera3D,
	source: RegimentTray,
	tray: RegimentTray
) -> void:
	var net: Seat = sender.network_manager
	var guard := _armies.get_game_unit_by_id(host.unit_id)
	var rider: Node3D = _armies.get_game_unit_by_id(hero.unit_id).models[0].node
	assert_int(tray.frontage).is_equal(5)
	var anchor := source.global_position + source.facing_dir() * 0.0375
	_front(source, anchor, 0.0375)
	_front(tray, anchor, 0.0375)
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	await _drag_and_turn(camera, tray, rider, guard.models[0].node, Vector3(0, 0, 0.15))
	RegimentTray.broadcast_poses(guest, guard.models)
	assert_int(guest.relay(net, "sync_regiment_pose")).is_equal(1)
	anchor = tray.global_position + tray.facing_dir() * 0.0375
	_front(source, anchor, 0.0375)
	source.stand_at_pose(source.global_rotation.y, anchor)
	_front(source, anchor, 0.0375)
	var reg: Regiment = source.get_meta("regiment")
	assert_int(sender.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	tray = _armies.regiments[host.unit_id].tray
	_front(tray, anchor, 0.0375)
	net.army_manager.apply_regiment_wounds(reg, 6)
	assert_int(net.relay(guest, "sync_regiment_wounds")).is_equal(1)
	_front(source, anchor, 0.025)
	_front(tray, anchor, 0.025)
	_living_slots(source, host, hero)
	assert_int(sender.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	_front(_armies.regiments[host.unit_id].tray, anchor, 0.025)
	_hidden_casualties(_armies.regiments[host.unit_id].tray)
	Import.send_state(sender, 2)
	await Import.join(_main, net.wire.back().p.state.duplicate(true))
	_front(_armies.regiments[host.unit_id].tray, anchor, 0.025)
	_hidden_casualties(_armies.regiments[host.unit_id].tray)
	# One survivor still has the original files available to the 50 mm Hero.
	net.army_manager.apply_regiment_wounds(reg, 9)
	assert_int(net.relay(guest, "sync_regiment_wounds")).is_equal(1)
	assert_int(host.get_alive_count()).is_equal(1)
	_front(source, anchor, 0.025)
	_front(_armies.regiments[host.unit_id].tray, anchor, 0.025)
	_living_slots(source, host, hero)
	net.army_manager.apply_regiment_wounds(reg, 0)
	assert_int(net.relay(guest, "sync_regiment_wounds")).is_equal(1)
	_front(source, anchor, 0.0375)
	_front(_armies.regiments[host.unit_id].tray, anchor, 0.0375)


func _two_tables(hero_first: bool, large := false) -> void:
	AiActRecorder.rules_epoch = HERO_FRONT
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(get_viewport().get_visible_rect().size)
	_main.add_child(viewport)
	var sender := (load(Boot.MAIN_SCENE) as PackedScene).instantiate()
	viewport.add_child(sender)
	await Boot.settle(get_tree(), 6)
	var original: Node = _main.network_manager
	_seat(sender, true)
	var guest := _seat(_main, false)
	var camera := _camera()
	await _transfer(sender, guest, hero_first, camera, false, large)
	if not large:
		await _transfer(sender, guest, not hero_first, camera, true)
	_armies.network_manager = original
	_main.network_manager = original


func _patrol() -> RegimentTray:
	AiActRecorder.rules_epoch = HERO_FRONT
	var army := _list(false, 25)
	await Import.accept(_main, army)
	var guards := _armies.get_game_unit(army.units[0])
	var hero := _armies.get_game_unit(army.units[1])
	return _block(_armies, guards, hero)


func _living_slots(tray: RegimentTray, guards: GameUnit, hero: GameUnit) -> void:
	var core: Object = CoreActivation.rules_core()
	var alive := guards.get_alive_models()
	var host_size: Array = RegimentTray.collect_members(guards).footprints
	var hero_sizes := PackedVector2Array(RegimentTray.collect_members(hero).footprints)
	var seats: Dictionary = core.regiment_block_seats(
		host_size[0], alive.size(), guards.models.size(), hero_sizes, tray.frontage, HERO_FRONT
	)
	var slots: PackedVector2Array = seats.get("slots", PackedVector2Array())
	alive.append_array(hero.get_alive_models())
	assert_int(tray.member_offsets().size()).is_equal(3 * alive.size())
	assert_int(slots.size()).is_equal(alive.size())
	for i in mini(slots.size(), alive.size()):
		var member: Node3D = alive[i].node
		assert_object(member.get_parent()).is_same(tray)
		assert_vector(Vector2(member.position.x, member.position.z)).is_equal_approx(
			slots[i], Vector2.ONE * 1e-5
		)


func test_life_resolved_casualties_release_absent_members_without_reforming() -> void:
	var tray := await _patrol()
	var reg: Regiment = tray.get_meta("regiment")
	var guards: GameUnit = reg.game_unit
	var captain: Node3D = guards.get_attached_heroes()[0].models[0].node
	var camera := _camera()
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	await _drag_and_turn(camera, tray, captain, guards.models[0].node, Vector3(0, 0, 0.15))
	var anchor: Vector3 = tray.core_pose().anchor
	var resolved := captain.global_transform
	var poses := {}
	for m in guards.models:
		poses[m.node] = m.node.global_transform
	_armies.apply_regiment_wounds(reg, 6, null, false, false, true)
	assert_vector(tray.core_pose().anchor).is_equal_approx(anchor, Vector3.ONE * 1e-5)
	for m in guards.models:
		assert_bool(m.node.has_meta(RegimentTray.MEMBER_META)).is_equal(m.is_alive)
		if m.is_alive:
			assert_bool(m.node.global_transform.is_equal_approx(poses[m.node])).is_true()
	assert_int(tray.member_offsets().size()).is_equal(3 * (guards.get_alive_count() + 1))
	assert_bool(captain.global_transform.is_equal_approx(resolved)).is_true()
	_armies.apply_regiment_wounds(reg, 10, null, false, false, true)
	assert_array(tray.member_offsets()).is_empty()
	assert_bool(captain.has_meta(RegimentTray.MEMBER_META)).is_false()
	assert_object(captain.get_parent()).is_same(_main.object_manager)
	assert_bool(captain.global_transform.is_equal_approx(resolved)).is_true()


func _hidden_casualties(tray: RegimentTray) -> void:
	var host: GameUnit = tray.get_meta("regiment").game_unit
	assert_int(host.get_alive_count()).is_equal(4)
	for model in host.models:
		if model.is_alive:
			continue
		var node: CollisionObject3D = model.node
		assert_object(node.get_parent()).is_same(tray)
		assert_bool(node.has_meta(RegimentTray.MEMBER_META)).is_false()
		assert_bool(node.visible).is_false()
		assert_int(node.collision_layer).is_zero()
		assert_int(_armies.dead_slot_of(node)).is_equal(-1)
