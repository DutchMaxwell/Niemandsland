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
	CoreActivation.reset_all(_main)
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
	manager.begin_rotation_capture()
	if quarter_turn:
		manager.rotate_selected_group(90.0)
	else:
		var target := tray.global_position + tray.global_basis.x * 0.12
		Boot.motion_canvas(viewport, camera.unproject_position(target))
		manager.step_regiment_cursor_rotation(0.016)
	manager.commit_rotation_capture()
	assert_float(absf(tray.rotation.y - before)).is_greater(0.01)
	assert_vector(pick.global_position).is_equal_approx(
		tray.to_global(picked_offset), Vector3.ONE * 1e-5
	)
	assert_vector(other.global_position).is_equal_approx(tray.to_global(offset), Vector3.ONE * 1e-5)


func _two_blocks(player: int, joined: bool) -> Array[GameUnit]:
	var army := _list(false, 25)
	army.player_id = player
	if not joined:
		army.units.resize(1)
	var rear: OPRApiClient.OPRUnit = _list(false, 25).units[0]
	rear.id = "rear"
	rear.selection_id = "rear"
	rear.name = "Rear Guard"
	army.units.append(rear)
	await Import.accept(_main, army)
	return [_armies.get_game_unit(army.units[0]), _armies.get_game_unit(rear)]


func test_deleting_the_active_block_hands_over_like_end(
	last: bool, test_parameters := [[false], [true]]
) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var first := await _two_blocks(1, not last)
	var second := await _two_blocks(2, false)
	_armies.rules_automation = RulesAutomation.Level.AUTOMATIC
	_armies.current_round = 1
	_armies.game_phase = OPRArmyManager.GamePhase.PLAYING
	if last:
		for unit: GameUnit in [first[1], second[1]]:
			assert_bool(await Boot.start_activation(_main, unit)).is_true()
			await _main.radial_menu_controller.card_end_activation(unit)
	else:
		# The opponent is spent. The same side must be able to start again.
		for unit: GameUnit in second:
			unit.activate(1)
	var host := first[0]
	var tray: RegimentTray = _armies.regiments[host.unit_id].tray
	var hero: GameUnit = null if last else host.get_attached_heroes()[0]
	assert_bool(await Boot.start_activation(_main, host)).is_true()
	assert_bool(_main.save_manager.activation_start.is_empty()).is_false()
	_main.object_manager.select_objects([tray])
	_press_delete(_main)
	await Boot.settle(get_tree(), 3)
	assert_bool(_armies.regiments.has(host.unit_id)).is_false()
	assert_bool(CoreActivation.session_open(host.unit_id)).is_false()
	assert_bool(_main.save_manager.activation_start.is_empty()).is_true()
	assert_bool(host.is_activated).is_true()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2 if last else 1)
	var next := second[0] if last else first[1]
	if last:
		_main.save_game_dialog.file_selected.emit(SAVE)
		var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
		assert_bool(file.game_state.has("core_activation_restart")).is_false()
		assert_bool(file.game_state.has("core_activation_restart_id")).is_false()
		assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
		for line in _main.battle_log.entries():
			assert_bool(line.text.contains("the activation restarts")).is_false()
		assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2)
		next = _armies.get_game_unit_by_id(next.unit_id)
	else:
		assert_bool(hero.is_attached()).is_false()
		assert_bool(hero.is_activated).is_true()
	assert_bool(await Boot.start_activation(_main, next)).is_true()


func test_removing_another_block_survives_an_activation_rewind(
	automatic: bool, test_parameters := [[false], [true]]
) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var army := _list(false, 25)
	var rear: OPRApiClient.OPRUnit = _list(false, 25).units[0]
	rear.id = "rear"
	rear.selection_id = "rear"
	rear.name = "Rear Guard"
	army.units.append(rear)
	await Import.accept(_main, army)
	var active := _armies.get_game_unit(rear)
	var host := _armies.get_game_unit(army.units[0])
	var hero := _armies.get_game_unit(army.units[1])
	var tray: RegimentTray = _armies.regiments[host.unit_id].tray
	var standing: RegimentTray = _armies.regiments[active.unit_id].tray
	var before := standing.global_transform
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_armies.rules_automation = RulesAutomation.Level.AUTOMATIC
	_armies.current_round = 1
	_armies.game_phase = OPRArmyManager.GamePhase.PLAYING
	assert_bool(await Boot.start_activation(_main, active)).is_true()
	assert_bool(_main.save_manager.activation_start.is_empty()).is_false()
	standing.global_position.x += 0.05
	_main.object_manager.select_objects([tray])
	_press_delete(_main)
	assert_bool(_armies.regiments.has(host.unit_id)).is_false()
	assert_bool(hero.is_attached()).is_false()
	var rider: Node3D = hero.models[0].node
	rider.global_position.z += 0.07
	var at := rider.global_transform
	var path := SAVE
	if automatic:
		var auto := SoloHarness.autosave(_main)
		auto.test_slot_dir = "user://test_retired_regiment"
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(auto.test_slot_dir))
		path = AutosaveController.next_slot_path(auto.test_slot_dir)
		var timer: Timer = auto.find_children("*", "Timer", false, false).front()
		timer.timeout.emit()
		assert_bool(FileAccess.file_exists(path)).is_false()  # it waits for the activation to end
		timer.timeout.emit()  # and is written when the next one is due
	else:
		_main.save_game_dialog.file_selected.emit(path)
	assert_bool(FileAccess.file_exists(path)).is_true()
	if not FileAccess.file_exists(path):
		return
	var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_array(file.game_units.filter(func(u): return u.unit_id == host.unit_id)).is_empty()
	assert_int(await Import.load_save(_main, path)).is_equal(OK)
	if automatic:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	assert_bool(_armies.regiments.has(host.unit_id)).is_false()
	assert_bool(_armies.game_units.has(host.unit_id)).is_false()
	var captain := _armies.get_game_unit_by_id(hero.unit_id)
	assert_bool(captain.is_attached()).is_false()
	var lone: Node3D = captain.models[0].node
	assert_bool(lone.global_transform.is_equal_approx(at)).is_true()
	var restored: RegimentTray = _armies.regiments[active.unit_id].tray
	assert_bool(restored.global_transform.is_equal_approx(before)).is_true()


func test_host_first_hero_fits_the_front_rank() -> void:
	await _joined(false, 25, HERO_FRONT)


func test_hero_first_larger_base_stands_beside_the_block() -> void:
	await _joined(true, 60, HERO_FRONT)


func test_before_front_row_epoch_keep_the_heroes_behind() -> void:
	await _joined(true, 25, HERO_FRONT - 1)
	for regiment: Regiment in _armies.regiments.values():
		var saved := regiment.to_dict()
		assert_bool(saved.has("anchor")).is_false()
		assert_bool(saved.has("start_models")).is_false()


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
		return slot_for_peer(get_my_peer_id())

	func get_my_peer_id() -> int:
		return 1 if is_host else 2

	func _is_session_host() -> bool:
		return is_host

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func send_command(type: String, payload: Variant = {}, _target: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "n": number_for(type, payload)})   # the table it was sent from
		return true

	func relay(other: Seat, prefix: String) -> int:
		var sent := 0
		for f in wire:
			if f.t == "rpc" and str(f.p.m).begins_with(prefix):
				other._on_raw_command(get_my_peer_id(), MPCommand.encode(f.t, 1, f.p, f.n))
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
	large := false,
	recovery := false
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
	if recovery:
		await _return_to_block(sender, guest, host, camera, tray)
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
	if not hero_first:
		await _delete_block(sender, guest, host, hero, source)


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


func _two_tables(hero_first: bool, large := false, recovery := false) -> void:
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
	guest.remote_unit_deleted.connect(original.remote_unit_deleted.emit)
	guest.remote_activation_updated.connect(original.remote_activation_updated.emit)
	var camera := _camera()
	await _transfer(sender, guest, hero_first, camera, false, large, recovery)
	if not large and not recovery:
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


func test_life_width_undo_and_casualties_use_living_slots() -> void:
	var tray := await _patrol()
	var reg: Regiment = tray.get_meta("regiment")
	var guards: GameUnit = reg.game_unit
	var hero: GameUnit = guards.get_attached_heroes()[0]
	var width := tray.frontage
	assert_int(_armies.cycle_selected_regiment_frontage([tray])).is_equal(1)
	assert_int(tray.frontage).is_not_equal(width)
	_living_slots(tray, guards, hero)
	_main.undo_manager.undo()
	assert_int(tray.frontage).is_equal(width)
	_living_slots(tray, guards, hero)
	_armies.apply_regiment_wounds(reg, 6)
	_living_slots(tray, guards, hero)
	for m in guards.models:
		if not m.is_alive:
			assert_bool(m.node.has_meta(RegimentTray.MEMBER_META)).is_false()
	_armies.regiment_revive_casualty(tray)
	_living_slots(tray, guards, hero)


func _press(button: Button) -> void:
	await Boot.settle(get_tree(), 2)
	var screen := button.get_global_rect().get_center()
	Boot.motion_canvas(button.get_viewport(), screen)
	Boot.click_canvas(button.get_viewport(), screen, true)
	Boot.click_canvas(button.get_viewport(), screen, false)
	await Boot.settle(get_tree(), 2)


func test_life_hero_wounds_leave_the_host_pool_alone() -> void:
	var tray := await _patrol()
	var reg: Regiment = tray.get_meta("regiment")
	var guards: GameUnit = reg.game_unit
	var hero: GameUnit = guards.get_attached_heroes()[0]
	var captain: ModelInstance = hero.models[0]
	var dialog: WoundsDialog = _main.radial_menu_controller.wounds_dialog
	_main.radial_menu_controller.card_open_wounds(hero)
	await _press(dialog.minus_button)
	assert_int(captain.wounds_current).is_equal(captain.wounds_max - 1)
	_living_slots(tray, guards, hero)
	await _press(dialog.kill_button)
	assert_bool(captain.is_alive).is_false()
	assert_bool(captain.node.has_meta(RegimentTray.MEMBER_META)).is_false()
	assert_object(captain.node.get_parent()).is_same(_main.object_manager)
	assert_int(tray.member_offsets().size()).is_equal(30)
	await _press(dialog.plus_button)
	assert_int(captain.wounds_current).is_equal(1)
	assert_int(reg.wounds_taken).is_zero()
	_living_slots(tray, guards, hero)


func test_life_last_rank_releases_the_hero_then_revival_and_load() -> void:
	var tray := await _patrol()
	var reg: Regiment = tray.get_meta("regiment")
	var guards: GameUnit = reg.game_unit
	var hero: GameUnit = guards.get_attached_heroes()[0]
	var guard_id := guards.unit_id
	var hero_id := hero.unit_id
	var captain: Node3D = hero.models[0].node
	var camera := _camera()
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	await _drag_and_turn(camera, tray, captain, guards.models[0].node, Vector3(0, 0, 0.15))
	var taken := 0
	for soldier in guards.models:
		taken += soldier.wounds_max
	_armies.apply_regiment_wounds(reg, taken - 1)
	var resolved := captain.global_transform
	_armies.regiment_take_casualty(tray)
	assert_int(guards.get_alive_count()).is_zero()
	assert_array(tray.member_offsets()).is_empty()
	assert_bool(captain.has_meta(RegimentTray.MEMBER_META)).is_false()
	assert_object(captain.get_parent()).is_same(_main.object_manager)
	assert_bool(captain.global_transform.is_equal_approx(resolved)).is_true()
	_main.object_manager.select_objects([])
	await get_tree().physics_frame
	var viewport := camera.get_viewport()
	var start := camera.unproject_position(captain.global_position)
	var end := camera.unproject_position(captain.global_position + Vector3.RIGHT * 0.1)
	Boot.motion_canvas(viewport, start)
	Boot.click_canvas(viewport, start, true)
	assert_array(_main.object_manager.get_selected_objects()).is_equal([captain])
	Boot.motion_canvas(viewport, end, end - start)
	await Boot.settle(get_tree(), 2)
	Boot.click_canvas(viewport, end, false)
	await get_tree().create_timer(0.3).timeout
	assert_float(resolved.origin.distance_to(captain.global_position)).is_greater(0.06)
	var board := BattleSim.capture(_armies)
	assert_array(board.units[guard_id].positions).is_empty()
	assert_array(board.units[hero_id].positions).is_equal([captain.global_position])
	assert_int(board.units[hero_id].kits.size()).is_equal(1)
	var alone := captain.global_transform
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	guards = _armies.get_game_unit_by_id(guard_id)
	hero = _armies.get_game_unit_by_id(hero_id)
	captain = hero.models[0].node
	tray = _armies.regiments[guard_id].tray
	assert_int(_armies.regiments.size()).is_equal(1)
	assert_array(tray.member_offsets()).is_empty()
	assert_bool(captain.global_transform.is_equal_approx(alone)).is_true()
	assert_object(captain.get_parent()).is_same(_main.object_manager)
	_armies.regiment_revive_casualty(tray)
	_living_slots(tray, guards, hero)
	var returned := captain.global_transform
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	guards = _armies.get_game_unit_by_id(guard_id)
	hero = _armies.get_game_unit_by_id(hero_id)
	tray = _armies.regiments[guard_id].tray
	assert_int(_armies.regiments.size()).is_equal(1)
	assert_bool(hero.models[0].node.global_transform.is_equal_approx(returned)).is_true()
	_living_slots(tray, guards, hero)


func test_life_detach_remote_wounds_and_card_revive() -> void:
	var tray := await _patrol()
	var reg: Regiment = tray.get_meta("regiment")
	var guards: GameUnit = reg.game_unit
	var hero: GameUnit = guards.get_attached_heroes()[0]
	var captain: Node3D = hero.models[0].node
	var net: Node = _main.network_manager
	net.sync_model_wounds(hero.unit_id, 0, 0, false)
	assert_bool(captain.has_meta(RegimentTray.MEMBER_META)).is_false()
	assert_int(tray.member_offsets().size()).is_equal(30)
	net.sync_model_wounds(hero.unit_id, 0, 1, true)
	_living_slots(tray, guards, hero)
	var resolved := captain.global_transform
	guards.unit_properties["attached_heroes"] = []
	hero.unit_properties["attached_to"] = null
	tray.reform_from_unit(guards)
	assert_object(captain.get_parent()).is_same(_main.object_manager)
	assert_bool(captain.global_transform.is_equal_approx(resolved)).is_true()
	guards.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = guards
	tray.reform_from_unit(guards)
	_living_slots(tray, guards, hero)
	_armies.apply_regiment_wounds(reg, 10)
	_main.radial_menu_controller.card_revive(guards)
	assert_int(reg.wounds_taken).is_zero()
	_living_slots(tray, guards, hero)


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


func test_saved_front_row_after_turn_and_losses(timeout := 60000) -> void:
	await _saved_block(25)


func test_saved_side_hero_after_turn_and_losses(timeout := 60000) -> void:
	await _saved_block(60)


func _saved_block(base_mm: int) -> void:
	AiActRecorder.rules_epoch = HERO_FRONT
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(get_viewport().get_visible_rect().size)
	_main.add_child(viewport)
	var guest := (load(Boot.MAIN_SCENE) as PackedScene).instantiate()
	viewport.add_child(guest)
	await Boot.settle(get_tree(), 6)
	_seat(guest, false)
	var data: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string("res://test/fixtures/regiment_geckos.json")
	)
	data.units[0].bases.square = str(base_mm)
	var army := _armies.api_client.build_army_offline(data)
	army.player_id = 1
	await Import.accept(_main, army)
	if _armies.regiments.is_empty():
		await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var host: GameUnit = _armies.get_game_unit(army.units[1])
	var hero: GameUnit = _armies.get_game_unit(army.units[0])
	var tray := _block(_armies, host, hero)
	_slots(tray, host, hero.models[0].node, base_mm)
	var camera := _camera()
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	var drag := tray.global_position.direction_to(Vector3.ZERO) * 0.15
	await _drag_and_turn(camera, tray, host.models[1].node, hero.models[0].node, drag, true)
	var save: SaveManager = _main.save_manager
	_armies.game_phase = OPRArmyManager.GamePhase.PLAYING
	save.note_activation_start(host.unit_id, host.unit_id)
	hero.models[0].wounds_current = 2
	_armies.apply_regiment_wounds(_armies.regiments[host.unit_id], 6, {0: 1})
	save.note_activation_end()
	var expected := tray.core_pose()
	expected.host = host.unit_id
	expected.hero = hero.unit_id
	expected.tray_id = tray.get_meta("network_id")
	expected.center = tray.global_position
	expected.members = []
	for model: ModelInstance in host.models + hero.models:
		expected.members.append(
			[model.node.get_meta("network_id"), model.is_alive, model.node.global_position]
		)

	for pass_id in 2:
		assert_int(save.save_game(SAVE)).is_equal(OK)
		var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
		_check_saved_fields(state, expected)
		assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
		_check_saved_block(_armies, expected)

	var original: Node = _main.network_manager
	var net := _seat(_main, true)
	Import.send_state(_main, 2)
	var received: Dictionary = net.wire.back().p.state.duplicate(true)
	_check_saved_fields(received, expected)
	await Import.join(guest, received)
	_check_saved_block(guest.opr_army_manager, expected)
	_armies.network_manager = original
	_main.network_manager = original

	var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	for unit in old.game_units:
		if unit.has("regiment"):
			unit.regiment.erase("anchor")
			unit.regiment.erase("start_models")
	assert_int(save.save_state_to_file(old, SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	_check_saved_block(_armies, expected)

	# The original count and the front can each differ from the current host grid.
	# Omit one at a time to distinguish reading a field from recomputing both.
	for field in ["start_models", "anchor"]:
		var partial := old.duplicate(true)
		var changed := expected.duplicate(true)
		for unit in partial.game_units:
			if not unit.has("regiment"):
				continue
			if field == "start_models":
				changed.start_models = 12
				unit.regiment.start_models = changed.start_models
			else:
				var front: Vector3 = expected.center.lerp(expected.anchor, 1.5)
				changed.anchor = front
				unit.regiment.anchor = [front.x, front.y, front.z]
		assert_int(save.save_state_to_file(partial, SAVE)).is_equal(OK)
		assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
		_check_saved_block(_armies, changed)
		assert_int(save.save_game(SAVE)).is_equal(OK)
		_check_saved_fields(JSON.parse_string(FileAccess.get_file_as_string(SAVE)), changed)


func _check_saved_fields(state: Dictionary, expected: Dictionary) -> void:
	var record: Dictionary = {}
	for unit in state.game_units:
		if unit.has("regiment"):
			record = unit.regiment
	assert_int(int(record.get("start_models", -1))).is_equal(expected.start_models)
	var front: Array = record.get("anchor", [])
	assert_int(front.size()).is_equal(3)
	if front.size() == 3:
		assert_vector(Vector3(front[0], front[1], front[2])).is_equal_approx(
			expected.anchor, Vector3.ONE * 1e-5
		)


func _check_saved_block(manager: OPRArmyManager, expected: Dictionary) -> void:
	var host := manager.get_game_unit_by_id(expected.host)
	var hero := manager.get_game_unit_by_id(expected.hero)
	if host == null or hero == null:
		fail("The load must restore both the host and the joined Hero")
		return
	assert_array(host.get_attached_heroes()).is_equal([hero])
	assert_object(hero.get_attached_to()).is_same(host)
	assert_int(hero.models[0].wounds_current).is_equal(2)
	assert_int(manager.regiments.size()).is_equal(1)
	var reg: Regiment = manager.regiments[expected.host]
	assert_int(reg.wounds_taken).is_equal(6)
	assert_int(reg.picked.get(0, 0)).is_equal(1)
	var tray: RegimentTray = reg.tray
	assert_int(tray.get_meta("network_id")).is_equal(expected.tray_id)
	assert_vector(tray.global_position).is_equal_approx(expected.center, Vector3.ONE * 1e-5)
	var pose := tray.core_pose()
	assert_int(pose.start_models).is_equal(expected.start_models)
	assert_int(pose.frontage).is_equal(expected.frontage)
	assert_float(pose.facing).is_equal_approx(expected.facing, 1e-5)
	assert_vector(pose.anchor).is_equal_approx(expected.anchor, Vector3.ONE * 1e-5)
	var members := host.models + hero.models
	assert_int(members.size()).is_equal(expected.members.size())
	for i in members.size():
		var model: ModelInstance = members[i]
		var before: Array = expected.members[i]
		assert_int(model.node.get_meta("network_id")).is_equal(before[0])
		assert_bool(model.is_alive).is_equal(before[1])
		assert_object(model.node.get_parent()).is_same(tray)
		if model.is_alive:
			assert_vector(model.node.global_position).is_equal_approx(before[2], Vector3.ONE * 1e-5)


func test_return_after_a_quarter_turn_keeps_the_hero_facing_after_load() -> void:
	AiActRecorder.rules_epoch = HERO_FRONT
	var army := _list(false, 60)
	army.units[1].base_width_mm = 60
	army.units[1].base_depth_mm = 35
	await Import.accept(_main, army)
	var guards := _armies.get_game_unit(army.units[0])
	var hero := _armies.get_game_unit(army.units[1])
	var tray := _block(_armies, guards, hero)
	var dialog: WoundsDialog = _main.radial_menu_controller.wounds_dialog
	_main.radial_menu_controller.card_open_wounds(hero)
	await _press(dialog.kill_button)
	dialog.close()
	assert_bool(hero.models[0].is_alive).is_false()
	var camera := _camera()
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	var before := tray.facing_dir()
	await _drag_and_turn(
		camera, tray, guards.models[0].node, guards.models[1].node, Vector3(0, 0, 0.15), true
	)
	assert_float(absf(before.dot(tray.facing_dir()))).is_less(0.02)
	_main.radial_menu_controller.card_revive(hero)
	_living_slots(tray, guards, hero)
	_facing(tray, hero)
	var guard_id := guards.unit_id
	var hero_id := hero.unit_id
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	_facing(_armies.regiments[guard_id].tray, _armies.get_game_unit_by_id(hero_id))


func _facing(tray: RegimentTray, hero: GameUnit) -> void:
	assert_int(int(hero.unit_properties.base_width_mm)).is_equal(60)
	assert_int(int(hero.unit_properties.base_depth_mm)).is_equal(35)
	var rider: Node3D = hero.models[0].node
	assert_object(rider.get_parent()).is_same(tray)
	assert_vector(rider.rotation).is_equal_approx(Vector3.ZERO, Vector3.ONE * 1e-5)
	assert_vector(rider.global_basis.z.normalized()).is_equal_approx(
		tray.facing_dir(), Vector3.ONE * 1e-5
	)


func test_return_reanimation_uses_the_reformed_slot() -> void:
	var tray := await _patrol()
	var guards: GameUnit = tray.get_meta("regiment").game_unit
	var hero: GameUnit = guards.get_attached_heroes()[0]
	_armies.regiment_take_casualty(tray)
	var dead := guards.models.filter(func(m: ModelInstance) -> bool: return not m.is_alive)
	assert_int(dead.size()).is_equal(1)
	assert_bool(dead[0].node.has_meta(RegimentTray.MEMBER_META)).is_false()
	# Exercise the landing with a distinct loose position, independent of the army book.
	var entry := {
		"unit": guards.unit_id,
		"dead": 0,
		"wounds": 1,
		"at": tray.global_position + Vector3.RIGHT * 0.3
	}
	var landed := CoreActivation._land_reanimation(
		_main,
		guards,
		[entry],
		[],
		{guards.unit_id: guards.get_alive_models()},
		{guards.unit_id: dead}
	)
	assert_int(landed.models).is_equal(1)
	_living_slots(tray, guards, hero)


func _press_delete(table: Node) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_DELETE
	key.physical_keycode = KEY_DELETE
	key.pressed = true
	table.get_viewport().push_input(key)


func _still_formed(host: GameUnit, hero: GameUnit, tray: RegimentTray, pose: Transform3D) -> void:
	assert_int(host.get_alive_count()).is_equal(10)
	assert_int(hero.get_alive_count()).is_equal(1)
	assert_bool(_armies.regiments.has(host.unit_id)).is_true()
	assert_array(host.get_attached_heroes()).is_equal([hero])
	assert_object(hero.get_attached_to()).is_same(host)
	assert_object(hero.models[0].node.get_parent()).is_same(tray)
	assert_bool(tray.is_queued_for_deletion()).is_false()
	assert_bool(tray.global_transform.is_equal_approx(pose)).is_true()


func test_only_the_owner_can_remove_a_block(
	slot: int, path: String, test_parameters := [
		[1, "key"], [2, "key"], [1, "wheel"], [2, "wheel"], [1, "wire"], [2, "wire"]
	]
) -> void:
	AiActRecorder.rules_epoch = HERO_FRONT
	var mine := _list(false, 25)
	mine.player_id = slot
	var theirs := _list(true, 25)
	theirs.player_id = 3 - slot
	await Import.accept(_main, mine)
	await Import.accept(_main, theirs)
	var own := _armies.get_game_unit(mine.units[0])
	var host := _armies.get_game_unit(theirs.units[1])
	var hero := _armies.get_game_unit(theirs.units[0])
	var tray: RegimentTray = _armies.regiments[host.unit_id].tray
	var pose := tray.global_transform
	var original: Node = _main.network_manager
	# Swap seats so neither table can use the peer ID as the owner.
	var actor := _seat(_main, slot == 1 if path == "wire" else slot == 2)
	actor.peer_to_slot[1] = 2
	actor.peer_to_slot[2] = 1
	var wheel: RadialMenuController = _main.radial_menu_controller
	wheel.network_manager = actor
	if path == "wire":
		var remote := Seat.new()
		remote.is_host = slot == 2
		remote.peer_to_slot[1] = 2
		remote.peer_to_slot[2] = 1
		remote.broadcast_unit_delete(host)
		assert_int(remote.relay(actor, "sync_unit_delete")).is_equal(1)
		remote.broadcast_unit_delete(own)
		assert_int(remote.relay(actor, "sync_unit_delete")).is_equal(1)
		remote.free()
	else:
		if path == "wheel":
			wheel.open_menu(Vector2(160, 160), [host.models[0].node])
			assert_bool(wheel.is_menu_open()).is_true()
			wheel.close_menu()
			wheel.radial_menu.action_selected.emit("delete_unit", {"game_unit": host})
			wheel.radial_menu.action_selected.emit("delete_unit", {"game_unit": own})
		else:
			_main.object_manager.select_objects([tray, _armies.regiments[own.unit_id].tray])
			assert_int(_main.object_manager.get_selected_objects().size()).is_equal(2)
			_press_delete(_main)
		var sent := actor.wire.filter(func(f): return f.t == "rpc" and f.p.m == "sync_unit_delete")
		assert_int(sent.size()).is_equal(1)
	assert_int(own.get_alive_count()).is_zero()
	assert_bool(_armies.regiments.has(own.unit_id)).is_false()
	_still_formed(host, hero, tray, pose)
	wheel.network_manager = original
	_armies.network_manager = original
	_main.network_manager = original


func _no_saved_block(table: Node, uid: String, hero_id: String) -> void:
	var state: Dictionary = table.save_manager.serialize_game_state()
	assert_array(state.objects.filter(func(obj): return obj.get("game_unit_id") == uid)).is_empty()
	assert_int(state.objects.filter(func(obj): return obj.get("game_unit_id") == hero_id).size()).is_equal(1)
	for unit in state.game_units:
		if unit.unit_id == uid:
			assert_bool(unit.has("regiment")).is_false()
			assert_bool(unit.model_positions.all(func(p): return p == null)).is_true()
		if unit.unit_id == hero_id:
			assert_str(unit.unit_properties.attached_to).is_empty()


func _delete_block(
	sender: Node, guest: Seat, host: GameUnit, hero: GameUnit, source: RegimentTray
) -> void:
	var net: Seat = sender.network_manager
	sender.radial_menu_controller.network_manager = net
	var enemy := _list(false, 25)
	enemy.player_id = 2
	enemy.units.resize(1)
	# As in _transfer, start with a fielded army. P1 cannot import on P2's behalf.
	net.army_manager.armies[enemy.player_id] = enemy
	await net.army_manager.spawn_army(enemy)
	assert_int(net.army_manager.get_game_units_for_player(2).size()).is_equal(1)
	net.army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	net.army_manager.current_round = 1
	net.army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	await sender.core_activation_start(host)
	assert_bool(CoreActivation.session_open(host.unit_id)).is_true()
	assert_bool(sender.save_manager.activation_start.is_empty()).is_false()
	net.wire.clear()
	guest.wire.clear()
	var at: Transform3D = hero.models[0].node.global_transform
	sender.object_manager.select_objects([source])
	assert_array(sender.object_manager.get_selected_objects()).is_equal([source])
	_press_delete(sender)
	assert_bool(CoreActivation.session_open(host.unit_id)).is_false()
	assert_bool(sender.save_manager.activation_start.is_empty()).is_true()
	assert_int(RoundHarness.hotseat_side_on_turn(sender)).is_equal(2)
	assert_int(net.relay(guest, "sync_unit_")).is_equal(2)
	assert_array(guest.wire).is_empty()
	for table in [sender, _main]:
		_no_saved_block(table, host.unit_id, hero.unit_id)
	await Boot.settle(get_tree(), 3)
	for table in [sender, _main]:
		_no_saved_block(table, host.unit_id, hero.unit_id)
	for manager: OPRArmyManager in [net.army_manager, _armies]:
		assert_int(manager.get_game_unit_by_id(host.unit_id).get_alive_count()).is_zero()
		assert_bool(manager.regiments.has(host.unit_id)).is_false()
		var captain := manager.get_game_unit_by_id(hero.unit_id)
		assert_bool(captain.is_attached()).is_false()
		assert_bool(captain.is_activated).is_true()
		assert_int(captain.get_alive_count()).is_equal(1)
		var rider: Node3D = captain.models[0].node
		assert_bool(is_instance_valid(rider)).is_true()
		if is_instance_valid(rider):
			assert_object(rider.get_parent()).is_same(manager.object_manager)
			assert_bool(rider.has_meta(RegimentTray.MEMBER_META)).is_false()
			assert_bool(rider.global_transform.is_equal_approx(at)).is_true()


func test_first_warrior_falls_while_the_army_is_dropping() -> void:
	AiActRecorder.rules_epoch = HERO_FRONT
	var army := _list(false, 25)
	_armies.armies[army.player_id] = army
	# Awaiting spawn_army would already have formed the block.
	_armies.spawn_army(army)
	for frame in 90:
		if _armies.army_trays.has(1) and _armies.army_trays[1].visible:
			break
		await get_tree().process_frame
	assert_float(_armies.army_trays[1].position.y).is_greater(0.0)
	var guards := _armies.get_game_unit(army.units[0])
	var hero := _armies.get_game_unit(army.units[1])
	assert_bool(_armies.regiments.has(guards.unit_id)).is_false()
	var first: CollisionObject3D = guards.models[0].node
	var start := []
	for model in guards.models:
		start.append({"model": model, "at": model.node.global_position})
	var hit := {"at": first.global_position, "slot": 0, "dead": true, "wounds_left": 0}
	var loss := {"unit": guards.unit_id, "models": [hit], "loss_line": true}
	await CoreActivation.land_step(_main, null, [loss], start, {})
	assert_int(_armies.dead_slot_of(first)).is_greater(-1)
	assert_bool(_armies.settle_regiment_drops()).is_true()
	var reg: Regiment = _armies.regiments[guards.unit_id]
	var tray: RegimentTray = reg.tray
	assert_int(reg.wounds_taken).is_equal(1)
	assert_int(reg.picked.get(0, 0)).is_equal(1)
	assert_object(first.get_parent()).is_same(tray)
	assert_bool(first.visible).is_false()
	assert_int(first.collision_layer).is_zero()
	assert_bool(first.has_meta("revive_transform")).is_false()
	assert_bool(first.has_meta(RegimentTray.MEMBER_META)).is_false()
	assert_int(_armies.dead_slot_of(first)).is_equal(-1)
	var camera := _camera()
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	await _drag_and_turn(
		camera, tray, guards.models[2].node, hero.models[0].node, Vector3(0, 0, 0.15)
	)
	_living_slots(tray, guards, hero)
	var dialog: WoundsDialog = _main.radial_menu_controller.wounds_dialog
	_main.radial_menu_controller.card_open_wounds(guards)
	assert_str(dialog.wounds_label.text).is_equal("9 / 10")
	await _press(dialog.minus_button)
	assert_int(reg.wounds_taken).is_equal(2)
	assert_int(guards.get_alive_count()).is_equal(8)
	assert_bool(guards.models[1].is_alive).is_true()
	await _press(dialog.heal_full_button)
	assert_int(reg.wounds_taken).is_zero()
	assert_dict(reg.picked).is_empty()
	assert_int(guards.get_alive_count()).is_equal(10)
	assert_bool(first.visible).is_true()
	assert_int(first.collision_layer).is_greater(0)
	_living_slots(tray, guards, hero)


func test_formed_survivors_do_not_need_loose_model_links() -> void:
	var tray := await _patrol()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var reg: Regiment = tray.get_meta("regiment")
	var host: GameUnit = reg.game_unit
	var captain: Node3D = host.get_attached_heroes()[0].models[0].node
	var camera := _camera()
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	await _drag_and_turn(camera, tray, captain, host.models[0].node, Vector3(0, 0, 0.15))
	# Keep the resolved slots. The two picked casualties lie between surviving files.
	_armies.apply_regiment_wounds(reg, 8, {1: 1, 2: 1}, false, false, true)
	assert_int(host.get_alive_models_with_attached().size()).is_equal(3)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE - 1
	assert_bool(CoherencyChecker.check_unit_coherency(host).valid).is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var report := CoherencyChecker.check_unit_coherency(host)
	assert_bool(report.valid).is_true()
	assert_array(report.links).is_empty()
	_main.table_warn_at_end(host)
	for line in _main.battle_log.entries():
		assert_str(line.text).not_contains("out of coherency")


func test_reanimation_recounts_a_moved_block_on_both_tables_and_reload() -> void:
	await _two_tables(false, false, true)


func _restore_first(table: Node, unit: GameUnit, fallen: GameUnit) -> Array:
	var alive := {}
	var dead := {}
	CoreActivation.reanimation_models(unit, alive, dead)
	var entry := {"unit": fallen.unit_id, "dead": 0, "wounds": 1, "at": Vector3.ZERO}
	var landed := CoreActivation._land_reanimation(table, unit, [entry], [], alive, dead)
	assert_int(landed.models).is_equal(1)
	return landed.restored


func _returned(table: Node, uid: String, missing: Dictionary) -> void:
	var reg: Regiment = table.opr_army_manager.regiments[uid]
	var host: GameUnit = reg.game_unit
	assert_int(host.get_alive_count()).is_equal(10 - missing.size())
	assert_int(reg.wounds_taken).is_equal(missing.size())
	assert_int(host.unit_properties.regiment_wounds_taken).is_equal(missing.size())
	assert_dict(reg.picked).is_equal(missing)
	for i in host.models.size():
		assert_bool(host.models[i].is_alive).is_equal(not missing.has(i))
	_living_slots(reg.tray, host, host.get_attached_heroes()[0])


func _return_to_block(
	sender: Node, guest: Seat, host: GameUnit, camera: Camera3D, tray: RegimentTray
) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var net: Seat = sender.network_manager
	sender.radial_menu_controller.network_manager = net
	var uid := host.unit_id
	var reg: Regiment = net.army_manager.regiments[uid]
	net.army_manager.apply_regiment_wounds(reg, 1, {0: 1})
	assert_int(net.relay(guest, "sync_regiment_wounds")).is_equal(1)
	_returned(_main, uid, {0: 1})
	var guard := _armies.get_game_unit_by_id(uid)
	var rider: Node3D = guard.get_attached_heroes()[0].models[0].node
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	await _drag_and_turn(camera, tray, rider, guard.models[2].node, Vector3(0, 0, 0.15))
	RegimentTray.broadcast_poses(guest, guard.models)
	assert_int(guest.relay(net, "sync_regiment_pose")).is_equal(1)
	net.broadcast_reanimation(uid, net.army_manager.current_round, _restore_first(sender, host, host))
	assert_int(net.relay(guest, "sync_reanimation")).is_equal(1)
	for table: Node in [sender, _main]:
		_returned(table, uid, {})
		table.radial_menu_controller.card_open_wounds(
			table.opr_army_manager.regiments[uid].game_unit
		)
		var card: WoundsDialog = table.radial_menu_controller.wounds_dialog
		assert_str(card.wounds_label.text).is_equal("10 / 10")
		card.close()
	assert_int(sender.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	_returned(_main, uid, {})
	_main.radial_menu_controller.card_open_wounds(_armies.regiments[uid].game_unit)
	var dialog: WoundsDialog = _main.radial_menu_controller.wounds_dialog
	await _press(dialog.minus_button)
	dialog.close()
	assert_int(_armies.regiments[uid].game_unit.get_alive_count()).is_equal(9)
	_partial_return(sender, guest, host)


func test_reanimation_preserves_other_picks_and_a_hero_does_not_change_the_pool() -> void:
	var tray := await _patrol()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var reg: Regiment = tray.get_meta("regiment")
	var host: GameUnit = reg.game_unit
	var hero: GameUnit = host.get_attached_heroes()[0]
	var uid := host.unit_id
	_armies.apply_regiment_wounds(reg, 3, {0: 1, 3: 1, 9: 1})
	_restore_first(_main, host, host)
	_returned(_main, uid, {3: 1, 9: 1})
	_main.radial_menu_controller.card_open_wounds(hero)
	var dialog: WoundsDialog = _main.radial_menu_controller.wounds_dialog
	await _press(dialog.kill_button)
	dialog.close()
	assert_bool(hero.models[0].is_alive).is_false()
	_restore_first(_main, host, hero)
	assert_int(hero.models[0].wounds_current).is_equal(1)
	_returned(_main, uid, {3: 1, 9: 1})
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	_returned(_main, uid, {3: 1, 9: 1})


func _partial_return(sender: Node, guest: Seat, host: GameUnit) -> void:
	var net: Seat = sender.network_manager
	var uid := host.unit_id
	var reg: Regiment = net.army_manager.regiments[uid]
	for table: Node in [sender, _main]:
		var guards: GameUnit = table.opr_army_manager.regiments[uid].game_unit
		guards.models[9].wounds_max = 3
		guards.models[9].wounds_current = 3
	net.army_manager.apply_regiment_wounds(reg, 4, {3: 1, 9: 3})
	assert_int(net.relay(guest, "sync_regiment_wounds")).is_equal(1)
	var alive := {}
	var dead := {}
	CoreActivation.reanimation_models(host, alive, dead)
	var entry := {"unit": uid, "dead": 1, "wounds": 1, "at": Vector3.ZERO}
	var landed := CoreActivation._land_reanimation(sender, host, [entry], [], alive, dead)
	assert_int(landed.models).is_equal(1)
	net.broadcast_reanimation(uid, net.army_manager.current_round, landed.restored)
	assert_int(net.relay(guest, "sync_reanimation")).is_equal(1)
	for table: Node in [sender, _main]:
		var block: Regiment = table.opr_army_manager.regiments[uid]
		assert_int(block.game_unit.models[9].wounds_current).is_equal(1)
		assert_int(block.wounds_taken).is_equal(3)
		assert_dict(block.picked).is_equal({3: 1, 9: 2})
	CoreActivation.reanimation_models(host, alive, dead)
	var heal := {"unit": uid, "slot": alive[uid].find(host.models[9]), "wounds_left": 3}
	landed = CoreActivation._land_reanimation(sender, host, [], [heal], alive, dead)
	net.broadcast_reanimation(uid, net.army_manager.current_round, landed.restored)
	assert_int(net.relay(guest, "sync_reanimation")).is_equal(1)
	for table: Node in [sender, _main]:
		_returned(table, uid, {3: 1})


func test_a_return_with_a_loose_position_keeps_both_warriors_in_the_ranks() -> void:
	var tray := await _patrol()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var reg: Regiment = tray.get_meta("regiment")
	var uid: String = reg.game_unit.unit_id
	_armies.apply_regiment_wounds(reg, 2, {0: 1, 4: 1})
	_returned(_main, uid, {0: 1, 4: 1})
	var guest := _seat(_main, false)
	var away := tray.global_position + Vector3.RIGHT
	var rows := [[uid, 4, 1, null], [uid, 0, 1, away], [uid, 1, 1, away]]
	guest._on_raw_command(1, MPCommand.encode("rpc", 1, {
		"m": "sync_reanimation", "a": [uid, _armies.current_round, rows]}))
	_returned(_main, uid, {})
	assert_int(reg.game_unit.unit_properties.get("reanimated_round", -1)).is_equal(_armies.current_round)
	assert_int(reg.game_unit.unit_properties.get("activation_started_round", -1)).is_equal(_armies.current_round)


func test_activation_start_recovers_one_warrior_on_open_ground() -> void:
	var tray := await _patrol()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var reg: Regiment = tray.get_meta("regiment")
	var host: GameUnit = reg.game_unit
	var hero: GameUnit = host.get_attached_heroes()[0]
	var uid := host.unit_id
	var camera := _camera()
	_armies.apply_regiment_wounds(reg, 1, {0: 1})
	var to_centre := Vector3(-tray.global_position.x, 0, -tray.global_position.z)
	camera.size = 2.8
	camera.global_position = tray.global_position + to_centre * 0.5 + Vector3.UP * 1.5
	await _drag_and_turn(camera, tray, hero.models[0].node, host.models[1].node, to_centre)
	assert_float(Vector2(tray.global_position.x, tray.global_position.z).length()).is_less(0.1)
	for u: GameUnit in [host, hero]:
		var rules := u.get_special_rules().duplicate()
		if not rules.has("Reanimation"):
			rules.append("Reanimation")
		u.unit_properties["special_rules"] = rules
		u.unit_properties["faction_folder"] = "vampiric_undead"
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_armies.game_phase = OPRArmyManager.GamePhase.PLAYING
	_armies.current_round = 2
	var rng := RandomNumberGenerator.new()
	for seed_value in 100:
		rng.seed = seed_value
		if rng.randi_range(1, 6) == 6:
			_main.seed_tray_rng(seed_value)
			break
	assert_int(host.get_alive_count()).is_equal(9)
	var start := await CoreActivation.run_start(_main, host)
	assert_bool(start.acted).is_true()
	_returned(_main, uid, {})
	_main.radial_menu_controller.card_open_wounds(host)
	var card: WoundsDialog = _main.radial_menu_controller.wounds_dialog
	assert_str(card.wounds_label.text).is_equal("10 / 10")
	card.close()
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await Import.load_save(_main, SAVE)).is_equal(OK)
	_returned(_main, uid, {})
