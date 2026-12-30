extends GdUnitTestSuite
## A block must exist before its first deployment or activation, even on the frame the army appears.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const SAVE_EMPTY := "user://test_regiment_empty.nml"

var _before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _armies: OPRArmyManager
var _published: Array
var _returns: Array
var _host: Guest
var _guest: Guest
var _starts: Array
var _flips: Array
var _votes: Array


class WaitingModels:
	extends ModelLibrary
	signal resume
	var waiting := false

	func ensure_models(_specs: Array) -> void:
		waiting = true
		await resume


class Guest:
	extends "res://scripts/network_manager.gd"
	var my_slot := 1
	var wire := []
	var sent: Array[Dictionary] = []
	var full_stream := false
	var busy := []

	func broadcast_peer_busy(loading: bool) -> void:
		busy.append(loading)
		super.broadcast_peer_busy(loading)

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return my_slot

	func get_my_peer_id() -> int:
		return my_slot

	func _object_manager() -> Node:
		var table := get_parent()
		if table != null:
			var om: Node = table.get("object_manager")
			if om != null:
				return om
		return super._object_manager()

	func _is_session_host() -> bool:
		return is_host

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func send_command(type: String, payload: Variant = {}, _target: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "n": number_for(type, payload)})
		return true

	func broadcast_army_batched(
		units: Array[Dictionary],
		_objects: Array[Array],
		_player: int,
		_name: String,
		_rules: Dictionary
	) -> void:
		if full_stream:
			await super.broadcast_army_batched(units, _objects, _player, _name, _rules)
		sent.append_array(units)


func before_test() -> void:
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	_armies = _main.opr_army_manager
	_published = []
	_returns = []
	_armies.army_spawned.connect(
		func(army, _models):
			_published.append(
				_armies.regiments.get(_armies.unit_to_game_unit[army.units[0]].unit_id)
			)
	)


func after_test() -> void:
	if FileAccess.file_exists(SAVE_EMPTY):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_EMPTY))
	Boot.free_stray_root_nodes(get_tree(), _before)


func _list() -> OPRApiClient.OPRArmy:
	var army := _armies.api_client.build_army_offline(
		{
			"gameSystem": "aofr",
			"name": "Patrol",
			"units":
			[
				{
					"id": "guards",
					"selectionId": "a",
					"name": "Guards",
					"size": 10,
					"bases": {"square": "25"},
					"rules": ["Ambush"]
				}
			]
		}
	)
	army.player_id = 1
	return army


func _click(button: Button) -> void:
	var pressed := []
	button.pressed.connect(func(): pressed.append(1), CONNECT_ONE_SHOT)
	var at := button.get_global_rect().get_center()
	Boot.motion_canvas(button.get_viewport(), at)
	Boot.click_canvas(button.get_viewport(), at, true)
	Boot.click_canvas(button.get_viewport(), at, false)
	assert_int(pressed.size()).is_equal(1)


func _start_button() -> Button:
	var panel: ScrollContainer = _main.left_panel_scroll
	if not panel.visible:
		_click(_main.hamburger_button)
		await get_tree().create_timer(0.35).timeout
	var start := panel.find_child("StartGameButton", true, false) as Button
	panel.ensure_control_visible(start)
	await Boot.settle(get_tree(), 3)
	assert_bool(start.is_visible_in_tree()).is_true()
	return start


## Ambush may stay off the table, so the real Start gate has no ordinary placements to wait for.
func test_start_as_soon_as_the_import_finishes() -> void:
	await _start_button()
	var army := _list()
	await Import.accept(_main, army)
	var since := Time.get_ticks_msec()
	var start := await _start_button()
	assert_bool(_armies.is_deployment_phase()).is_true()
	assert_array(Import.waiting(_main, 1)).is_empty()
	_click(start)
	var unit: GameUnit = _armies.unit_to_game_unit[army.units[0]]
	var block: Regiment = _armies.regiments.get(unit.unit_id)
	print(
		(
			"Start after %d ms, deployment=%s, block=%s"
			% [Time.get_ticks_msec() - since, _armies.is_deployment_phase(), block != null]
		)
	)
	assert_bool(_armies.is_deployment_phase()).is_false()
	assert_int(_armies.current_round).is_equal(1)
	assert_array(_published).is_equal([block])
	assert_object(block).is_not_null()
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_bool(_armies.regiments.get(unit.unit_id) == block).is_true()


func _spawn(army: OPRApiClient.OPRArmy) -> void:
	_armies.armies[army.player_id] = army
	var models := await _armies.spawn_army(army)
	_returns.append(models.size())


func _wait_for_drop(slot: int) -> void:
	for frame in 90:
		if _armies.army_trays.has(slot) and _armies.army_trays[slot].visible:
			assert_float(_armies.army_trays[slot].position.y).is_greater(0.0)
			return
		await get_tree().process_frame
	fail("No visible tray to settle")


## The arena awaits spawn_army. A save or an actor can also demand a settled board mid-animation.
func _dropping() -> GameUnit:
	var army := _list()
	_spawn(army)
	await _wait_for_drop(1)
	return _armies.unit_to_game_unit[army.units[0]]


func test_forced_settle_publishes_once_and_never_reranks_a_moved_block() -> void:
	var unit := await _dropping()
	assert_array(_published).is_empty()
	_armies.settle_spawn_drop()
	_armies.settle_spawn_drop()
	_armies.start_game()
	assert_array(_returns).is_equal([10])
	var block: Regiment = _armies.regiments.get(unit.unit_id)
	assert_object(block).is_not_null()
	if block == null:
		return
	assert_array(_published).is_equal([block])
	var tray: RegimentTray = block.tray
	tray.global_position = Vector3(0.1, 0, 0.1)
	tray.rotate_y(0.4)
	var model: Node3D = unit.models[0].node
	var pose := model.global_transform
	assert_float(pose.origin.y).is_equal(0.0)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_array(_published).is_equal([block])
	assert_object(model.get_parent()).is_same(tray)
	assert_bool(model.global_transform.is_equal_approx(pose)).is_true()


func test_clear_cancels_the_visible_drop_without_publishing() -> void:
	await _dropping()
	_armies.clear_all()
	assert_array(_returns).is_equal([0])
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_array(_published).is_empty()
	assert_int(_armies.regiments.size()).is_zero()


func test_load_cancels_the_drop_and_releases_the_waiter() -> void:
	assert_int(_main.save_manager.save_game(SAVE_EMPTY)).is_equal(OK)
	await _dropping()
	assert_int(await _main.save_manager.load_game(SAVE_EMPTY)).is_equal(OK)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_array(_published).is_empty()
	assert_array(_returns).is_equal([0])
	assert_int(_armies.regiments.size()).is_zero()


func test_replace_while_dropping_only_publishes_the_new_army() -> void:
	await _dropping()
	_armies.retire_army(1)
	var unit := await _dropping()
	_armies.start_game()
	assert_array(_returns).is_equal([0, 10])
	assert_int(_armies.regiments.size()).is_equal(1)
	assert_array(_published).is_equal([_armies.regiments.get(unit.unit_id)])


func test_start_waits_for_the_build_and_clear_invalidates_it() -> void:
	_armies.spawn_progress.connect(
		func(_count, _total):
			_armies.start_game()
			_armies.clear_all(),
		CONNECT_ONE_SHOT
	)
	_spawn(_list())
	await Boot.settle(get_tree(), 4)
	assert_bool(_armies.is_deployment_phase()).is_true()
	assert_array(_returns).is_equal([0])
	assert_array(_published).is_empty()
	assert_int(_armies.regiments.size()).is_zero()


func test_start_waits_for_import_then_finishes_a_visible_drop() -> void:
	var start := await _start_button()
	var army := _list()
	Import.accept(_main, army)
	_click(start)
	assert_bool(_armies.is_deployment_phase()).is_true()
	await _wait_for_drop(1)
	assert_array(_published).is_empty()
	start = await _start_button()
	_click(start)
	assert_bool(_armies.is_deployment_phase()).is_false()
	assert_int(_armies.regiments.size()).is_equal(1)
	assert_array(_published).is_equal(_armies.regiments.values())


func test_guest_can_only_ready_and_publish_a_finished_block() -> void:
	var original: Node = _main.network_manager
	var net := Guest.new()
	_main.add_child(net)
	net.is_host = false
	net.my_slot = 2
	_main.network_manager = net
	var start := await _start_button()
	var army := _list()
	army.player_id = 2
	Import.accept(_main, army)
	_click(start)
	assert_bool(net.is_local_ready()).is_false()
	await _wait_for_drop(2)
	assert_array(_published).is_empty()
	assert_array(net.sent).is_empty()
	_click(await _start_button())
	assert_bool(net.is_local_ready()).is_true()
	assert_int(_armies.regiments.size()).is_equal(1)
	assert_array(_published).is_equal(_armies.regiments.values())
	assert_int(net.sent.size()).is_equal(1)
	if net.sent.size() == 1:
		assert_bool(net.sent[0].has("regiment")).is_true()
	_main.network_manager = original


## Two tables use the same phase handlers as a live game. Keep the second board in its
## own world so it cannot intercept clicks on the importing player's table.
func _seat_players(importing_host := true) -> void:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(get_viewport().get_visible_rect().size)
	_main.add_child(viewport)
	var second := (load(Boot.MAIN_SCENE) as PackedScene).instantiate()
	viewport.add_child(second)
	await Boot.settle(get_tree(), 6)
	_host = Guest.new()
	_guest = Guest.new()
	_host.is_host = true
	_guest.is_host = false
	_guest.my_slot = 2
	_host.connected_peers.append(2)
	_host.validated_peers[2] = true
	_host.peer_to_slot[2] = 2
	_host.slot_to_peer[2] = 2
	for net in [_host, _guest]:
		var table := _main if net.is_host == importing_host else second
		table.add_child(net)
		table.network_manager = net
		net.army_manager = table.opr_army_manager
		Import.wire_ready(table, net)
	_flips = []
	_host.army_manager.game_phase_changed.connect(func(phase): _flips.append([1, phase]))
	_guest.army_manager.game_phase_changed.connect(func(phase): _flips.append([2, phase]))
	_starts = []
	_votes = []
	_host.remote_game_phase_changed.connect(func(phase): _starts.append([1, phase]))
	_guest.remote_game_phase_changed.connect(func(phase): _starts.append([2, phase]))


func _vote_at_progress(_placed: int, _total: int) -> void:
	_guest.set_local_ready(true)
	Import.relay_ready(_guest, _host)
	Import.relay_ready(_host, _guest)
	_votes.append([_host.is_slot_ready(1), _host.is_slot_ready(2)])
	print(
		(
			"Ready during build, votes=%s, starts=%s, host deploys=%s, guest deploys=%s"
			% [
				_votes,
				_starts,
				_armies.is_deployment_phase(),
				_guest.army_manager.is_deployment_phase()
			]
		)
	)
	assert_array(_starts).is_empty()
	assert_array(_flips).is_empty()
	assert_bool(_armies.is_deployment_phase()).is_true()
	assert_bool(_guest.army_manager.is_deployment_phase()).is_true()


func _assert_both_play_once() -> void:
	await Boot.settle(get_tree(), 3)
	Import.relay_ready(_host, _guest)
	var play := OPRArmyManager.GamePhase.PLAYING
	assert_array(_starts).is_equal([[1, play], [2, play]])
	assert_array(_flips).is_equal([[1, play], [2, play]])
	assert_bool(_armies.is_deployment_phase()).is_false()
	assert_bool(_guest.army_manager.is_deployment_phase()).is_false()
	assert_int(_host.ready_count()).is_zero()
	assert_int(_armies.regiments.size()).is_equal(1)


func test_host_replacing_after_ready_needs_a_fresh_vote() -> void:
	var original: Node = _main.network_manager
	await _seat_players()
	await Import.accept(_main, _list())
	_click(await _start_button())
	assert_bool(_host.is_slot_ready(1)).is_true()
	_armies.spawn_progress.connect(_vote_at_progress, CONNECT_ONE_SHOT)
	await Import.accept(_main, _list())
	assert_array(_votes).is_equal([[false, true]])
	assert_array(_starts).is_empty()
	assert_array(_flips).is_empty()
	assert_bool(_host.is_local_ready()).is_false()
	if _armies.is_deployment_phase():
		var button := await _start_button()
		assert_str(button.text).is_equal("Ready")
		_click(button)
	await _assert_both_play_once()
	_main.network_manager = original


func test_votes_for_the_current_army_survive_until_the_block_is_built() -> void:
	var original: Node = _main.network_manager
	await _seat_players()
	_click(await _start_button())
	_armies.spawn_progress.connect(_vote_at_progress, CONNECT_ONE_SHOT)
	await _spawn(_list())
	assert_array(_votes).is_equal([[true, true]])
	await _assert_both_play_once()
	_main.network_manager = original


func test_guest_changing_army_withdraws_ready_from_the_host() -> void:
	var original: Node = _main.network_manager
	await _seat_players(false)
	_click(await _start_button())
	Import.relay_ready(_guest, _host)
	assert_bool(_host.is_slot_ready(2)).is_true()
	var army := _list()
	army.player_id = 2
	Import.accept(_main, army)
	Import.relay_ready(_guest, _host)
	assert_bool(_guest.is_local_ready()).is_false()
	assert_bool(_host.is_slot_ready(2)).is_false()
	await _wait_for_drop(2)
	_armies.settle_spawn_drop()
	assert_str((await _start_button()).text).is_equal("Ready")
	_main.network_manager = original


func _withdraw_at_progress(placed: int, total: int) -> void:
	_vote_at_progress(placed, total)
	_guest.set_local_ready(false)
	Import.relay_ready(_guest, _host)


func test_guest_can_withdraw_while_both_votes_wait_for_the_block() -> void:
	var original: Node = _main.network_manager
	await _seat_players()
	_click(await _start_button())
	_armies.spawn_progress.connect(_withdraw_at_progress, CONNECT_ONE_SHOT)
	await _spawn(_list())
	await Boot.settle(get_tree(), 3)
	Import.relay_ready(_host, _guest)
	assert_array(_starts).is_empty()
	assert_array(_flips).is_empty()
	assert_bool(_host.is_slot_ready(1)).is_true()
	assert_bool(_host.is_slot_ready(2)).is_false()
	_guest.set_local_ready(true)
	Import.relay_ready(_guest, _host)
	await _assert_both_play_once()
	_main.network_manager = original


func _clear_at_progress(placed: int, total: int) -> void:
	_vote_at_progress(placed, total)
	await preload("res://test/support/replaced_table_facade.gd").clear_table(_main)
	_guest.remote_table_clearing.emit()


func test_clear_cancels_the_wait_for_ready_before_the_next_army() -> void:
	var original: Node = _main.network_manager
	await _seat_players()
	_click(await _start_button())
	_armies.spawn_progress.connect(_clear_at_progress, CONNECT_ONE_SHOT)
	await _spawn(_list())
	assert_array(_votes).is_equal([[true, true]])
	assert_array(_returns).is_equal([0])
	assert_array(_published).is_empty()
	assert_int(_host.ready_count()).is_zero()
	assert_bool(_guest.is_local_ready()).is_false()
	# Publish another army without the import dialog withdrawing either player's vote.
	await _spawn(_list())
	await Boot.settle(get_tree(), 3)
	Import.relay_ready(_host, _guest)
	assert_array(_returns).is_equal([0, 10])
	assert_int(_armies.regiments.size()).is_equal(1)
	assert_array(_starts).is_empty()
	assert_array(_flips).is_empty()
	assert_bool(_armies.is_deployment_phase()).is_true()
	assert_bool(_guest.army_manager.is_deployment_phase()).is_true()
	assert_int(_host.ready_count()).is_zero()
	if _armies.is_deployment_phase():
		var ready := await _start_button()
		assert_str(ready.text).is_equal("Ready")
		_click(ready)
		_guest.set_local_ready(true)
		Import.relay_ready(_guest, _host)
		await _assert_both_play_once()
	_main.network_manager = original


## The host has spent both votes. Its start travels in the opposite direction
## to the guest's withdrawal and arrives in the middle of the guest's build.
func _deliver_start_during_import(_placed: int, _total: int, clear: bool) -> void:
	Import.relay_ready(_guest, _host)
	Import.relay_ready(_host, _guest)
	assert_bool(_host.army_manager.is_deployment_phase()).is_false()
	assert_bool(_guest.army_manager.is_deployment_phase()).is_true()
	assert_array(_published).is_empty()
	if clear:
		preload("res://test/support/replaced_table_facade.gd").remote_clear_on(_main, 1, _guest)


func test_guest_keeps_the_start_only_for_the_importing_table(
	clear: bool, test_parameters := [[false], [true]]
) -> void:
	var original: Node = _main.network_manager
	await _seat_players(false)
	_click(await _start_button())
	Import.relay_ready(_guest, _host)
	_host.set_local_ready(true)
	var play := OPRArmyManager.GamePhase.PLAYING
	assert_array(_flips).is_equal([[1, play]])
	assert_int(_host.ready_count()).is_zero()
	var army := _list()
	army.player_id = 2
	_armies.spawn_progress.connect(_deliver_start_during_import.bind(clear), CONNECT_ONE_SHOT)
	await Import.accept(_main, army)
	assert_bool(_guest.is_local_ready()).is_false()
	if clear:
		assert_array(_published).is_empty()
		await _spawn(_list())
		await Boot.settle(get_tree(), 3)
		assert_array(_flips).is_equal([[1, play]])
		assert_bool(_guest.army_manager.is_deployment_phase()).is_true()
	else:
		await _assert_both_play_once()
	assert_int(_published.size()).is_equal(1)
	_main.network_manager = original


func _replacement_list(first: bool) -> OPRApiClient.OPRArmy:
	var host := {
		"id": "guards",
		"selectionId": "a",
		"name": "Guards" if first else "Spears",
		"size": 10,
		"bases": {"square": "25"}
	}
	var hero := {
		"id": "captain",
		"selectionId": "b",
		"joinToUnit": "a",
		"name": "Captain",
		"size": 1,
		"bases": {"square": "25"},
		"rules": ["Hero", "Tough(3)"]
	}
	var army := _armies.api_client.build_army_offline(
		{"gameSystem": "aofr", "name": "First" if first else "Second", "units": [host, hero]}
	)
	army.player_id = 2
	return army


func _relay_roster() -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while _guest.sent.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_int(Import.relay_import(_guest, _host)).is_equal(4)
	_guest.sent.clear()
	var table := _host.get_parent()
	while Import.army_syncing(table) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(Import.army_syncing(table)).is_false()


func _roster(manager: OPRArmyManager) -> Array:
	assert_int(manager.get_game_units_for_player(2).size()).is_equal(2)
	assert_int(manager.regiments.size()).is_equal(1)
	if manager.regiments.size() != 1:
		return []
	var regiment: Regiment = manager.regiments.values()[0]
	var guards: GameUnit = regiment.game_unit
	var attached := guards.get_attached_heroes()
	assert_int(attached.size()).is_equal(1)
	if attached.is_empty():
		return []
	var hero: GameUnit = attached[0]
	assert_object(hero.models[0].node.get_parent()).is_same(regiment.tray)
	assert_bool(hero.models[0].node.has_meta(RegimentTray.MEMBER_META)).is_true()
	return [guards.get_name(), guards.unit_id, hero.unit_id, regiment.tray.get_meta("network_id")]


func _occupy_guest() -> Array:
	await _seat_players(false)
	_guest.full_stream = true
	Import.wire_army_receivers(_host.get_parent(), _host)
	await Import.accept(_main, _replacement_list(true))
	await _relay_roster()
	var first := _roster(_armies)
	assert_array(_roster(_host.army_manager)).is_equal(first)
	_guest.set_local_ready(true)
	Import.relay_ready(_guest, _host)
	return first


func _replace_guest(army: OPRApiClient.OPRArmy, done: Array) -> void:
	await Import.accept(_main, army)
	done.append(true)


func test_occupied_guest_keeps_busy_during_a_second_replacement_attempt() -> void:
	var original: Node = _main.network_manager
	await _occupy_guest()
	_guest.busy.clear()
	var done := []
	var second := _replacement_list(false)
	var third := _replacement_list(false)
	_replace_guest(second, done)
	await Import.accept(_main, third)
	assert_array(done).is_empty()
	assert_array(_guest.busy).is_equal([true])
	Import.relay_ready(_guest, _host)
	Import.relay_ready(_host, _guest)
	var deadline := Time.get_ticks_msec() + 20000
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_array(done).is_equal([true])
	assert_array(_guest.busy).is_equal([true, false])
	await _relay_roster()
	assert_array(_roster(_host.army_manager)).is_equal(_roster(_armies))
	_main.network_manager = original


## A new vote can follow the header or arrive while the host is fetching the models.
func test_occupied_guest_votes_before_the_host_finishes_the_army(
	during_models: bool, test_parameters := [[false], [true]]
) -> void:
	var original: Node = _main.network_manager
	var first := await _occupy_guest()
	var models := WaitingModels.new()
	_host.add_child(models)
	_host.army_manager.model_library = models
	var second := _replacement_list(false)
	if second.faction_folder.is_empty():
		second.faction_folder = "patrol"
	var done := []
	_replace_guest(second, done)
	Import.relay_ready(_guest, _host)
	_host.set_local_ready(true)
	Import.relay_ready(_host, _guest)
	var deadline := Time.get_ticks_msec() + 20000
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_array(done).is_equal([true])
	assert_int(Import.relay_import(_guest, _host)).is_equal(1)
	if not during_models:
		_guest.set_local_ready(true)
		Import.relay_ready(_guest, _host)
	while _guest.sent.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_int(Import.relay_import(_guest, _host)).is_equal(3)
	assert_bool(models.waiting).is_true()
	if during_models:
		_guest.set_local_ready(true)
		Import.relay_ready(_guest, _host)
	assert_array(_starts).is_empty()
	assert_array(_roster(_host.army_manager)).is_equal(first)
	models.resume.emit()
	while Import.army_syncing(_host.get_parent()) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await _assert_both_play_once()
	var current := _roster(_armies)
	assert_bool(first == current).is_false()
	assert_array(_roster(_host.army_manager)).is_equal(current)
	_main.network_manager = original


## A start on the way to the guest races its withdrawal in the other direction.
func test_occupied_guest_starts_with_the_same_army_on_both_tables(
	start_wins: bool, test_parameters := [[true], [false]]
) -> void:
	var original: Node = _main.network_manager
	var first := await _occupy_guest()
	if start_wins:
		_host.set_local_ready(true)
	var done := []
	_replace_guest(_replacement_list(false), done)
	Import.relay_ready(_guest, _host)
	if not start_wins:
		_host.set_local_ready(true)
	await Boot.settle(get_tree(), 5)
	Import.relay_ready(_host, _guest)
	var deadline := Time.get_ticks_msec() + 20000
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_array(done).is_equal([true])
	if _published.size() > 1:
		await _relay_roster()
	if not start_wins:
		_guest.set_local_ready(true)
		Import.relay_ready(_guest, _host)
	await _assert_both_play_once()
	var current := _roster(_armies)
	assert_array(_roster(_host.army_manager)).is_equal(current)
	assert_bool(first == current).is_equal(start_wins)
	assert_int(_published.size()).is_equal(1 if start_wins else 2)
	_main.network_manager = original


func test_occupied_guest_drops_replacement_when_the_connection_ends(
	host_left: bool, test_parameters := [[true], [false]]
) -> void:
	var original: Node = _main.network_manager
	var first := await _occupy_guest()
	var done := []
	_replace_guest(_replacement_list(false), done)
	Import.relay_ready(_guest, _host)
	if host_left:
		Import.host_paused(_main)
	else:
		Import.link_lost(_main)
	await Boot.settle(get_tree(), 5)
	assert_array(done).is_equal([true])
	# A reply already in flight cannot revive the cancelled replacement.
	Import.relay_ready(_host, _guest)
	var deadline := Time.get_ticks_msec() + 5000
	var root := get_tree().root
	while (
		not root.find_children("*", "LoadingOverlay", true, false).is_empty()
		and Time.get_ticks_msec() < deadline
	):
		await get_tree().process_frame
	assert_array(root.find_children("*", "LoadingOverlay", true, false)).is_empty()
	assert_array(_roster(_armies)).is_equal(first)
	assert_array(_flips).is_empty()
	assert_int(_published.size()).is_equal(1)
	_main.network_manager = original


func _block_list(slot := 1) -> OPRApiClient.OPRArmy:
	var army := _armies.api_client.build_army_offline(
		{
			"gameSystem": "aofr",
			"name": "Patrol",
			"units": [
				{
					"id": "guards",
					"selectionId": "a",
					"name": "Guards",
					"size": 10,
					"bases": {"square": "25"}
				}
			]
		}
	)
	army.player_id = slot
	return army


func _single_tray(manager: OPRArmyManager) -> RegimentTray:
	assert_int(manager.regiments.size()).is_equal(1)
	if manager.regiments.size() != 1:
		return null
	var regiment: Regiment = manager.regiments.values()[0]
	assert_object(regiment.tray).is_not_null()
	return regiment.tray


func _member_positions(tray: RegimentTray) -> Dictionary:
	var out := {}
	for child in tray.get_children():
		if child is Node3D and child.has_meta("network_id"):
			out[int(child.get_meta("network_id"))] = (child as Node3D).global_position
	return out


func _same_block(host_tray: RegimentTray, guest_tray: RegimentTray) -> void:
	assert_object(guest_tray).is_not_null()
	if host_tray == null or guest_tray == null:
		return
	assert_int(guest_tray.get_meta("network_id")).is_equal(host_tray.get_meta("network_id"))
	assert_vector(guest_tray.global_position).is_equal_approx(
		host_tray.global_position, Vector3.ONE * 1e-4
	)
	assert_float(
		angle_difference(guest_tray.global_rotation.y, host_tray.global_rotation.y)
	).is_equal_approx(0.0, 1e-4)
	var host_members := _member_positions(host_tray)
	var guest_members := _member_positions(guest_tray)
	var host_ids: Array = host_members.keys()
	var guest_ids: Array = guest_members.keys()
	host_ids.sort()
	guest_ids.sort()
	assert_array(guest_ids).is_equal(host_ids)
	for id in host_ids:
		assert_vector(guest_members.get(id, Vector3.INF)).is_equal_approx(
			host_members[id], Vector3.ONE * 1e-4
		)


func _relay_army(sender: Guest, receiver: Guest) -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while sender.sent.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_int(Import.relay_import(sender, receiver)).is_equal(3)
	sender.sent.clear()
	var table: Node = receiver.get_parent()
	while Import.army_syncing(table) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(Import.army_syncing(table)).is_false()


func _relay_poses(sender: Guest, receiver: Guest) -> int:
	var sent := 0
	var frames: Array = sender.wire.duplicate()
	sender.wire.clear()
	for frame in frames:
		if frame.t != "rpc":
			continue
		if str(frame.p.m) not in [
			"move_objects_batch_networked",
			"rotate_objects_batch_networked",
			"move_object_networked",
			"rotate_object_networked",
			"sync_regiment_pose"
		]:
			continue
		receiver._on_raw_command(sender.my_slot, MPCommand.encode(frame.t, 1, frame.p, frame.n))
		sent += 1
	return sent


func _tray_down(tray: RegimentTray) -> bool:
	var drop: Tween = tray.get_meta("drop_tween") if tray.has_meta("drop_tween") else null
	return not tray.has_meta("drag_lift") and (drop == null or not drop.is_running())


func _drag_tray(tray: RegimentTray, target: Vector3) -> void:
	var camera := Camera3D.new()
	_main.add_child(camera)
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 4.0
	camera.rotation.x = -PI / 2.0
	camera.make_current()
	var middle := (tray.global_position + target) * 0.5
	camera.global_position = Vector3(middle.x, 1.5, middle.z)
	var manager: ObjectManager = _main.object_manager
	var pick: Node3D = UnitUtils.get_game_unit(tray).models[0].node
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 8000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	manager.select_objects([])
	await get_tree().physics_frame
	await get_tree().physics_frame
	var viewport := camera.get_viewport()
	var at := camera.unproject_position(pick.global_position)
	var origin := camera.project_ray_origin(at)
	var ray := PhysicsRayQueryParameters3D.create(
		origin, origin + camera.project_ray_normal(at) * 3.0
	)
	var space := camera.get_world_3d().direct_space_state
	while space.intersect_ray(ray).get("collider") != pick and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_object(space.intersect_ray(ray).get("collider")).is_same(pick)
	var drag_m := Vector3(target.x - tray.global_position.x, 0.0, target.z - tray.global_position.z)
	var to := camera.unproject_position(pick.global_position + drag_m)
	Boot.motion_canvas(viewport, at)
	Boot.click_canvas(viewport, at, true)
	assert_array(manager.get_selected_objects()).is_equal([tray])
	Boot.motion_canvas(viewport, to, to - at)
	await Boot.settle(get_tree(), 2)
	Boot.click_canvas(viewport, to, false)
	deadline = Time.get_ticks_msec() + 8000
	while not _tray_down(tray) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(_tray_down(tray)).override_failure_message("Tray did not settle after the drag").is_true()


func test_tray_only_drag_reaches_the_other_table_and_survives_rejoin() -> void:
	var original: Node = _main.network_manager
	await _seat_players(false)
	_guest.peer_to_slot[1] = 1
	_guest.slot_to_peer[1] = 1
	_guest.validated_peers[1] = true
	_host.table_number.open_room()
	_guest.table_number.take_over(_host.table_number.wire())
	_main.object_manager._network_manager = _guest
	_main.opr_army_manager.network_manager = _guest
	var host_table: Node = _host.get_parent()
	host_table.object_manager._network_manager = _host
	host_table.opr_army_manager.network_manager = _host
	_guest.full_stream = true
	Import.wire_army_receivers(host_table, _host)
	await Import.accept(_main, _block_list(2))
	await _relay_army(_guest, _host)
	var guest_tray := _single_tray(_armies)
	var host_tray := _single_tray(_host.army_manager)
	_same_block(guest_tray, host_tray)
	assert_object(guest_tray).is_not_null()
	if guest_tray == null or host_tray == null:
		_main.network_manager = original
		return
	_guest.wire.clear()

	# Deployment: a real click on a figure selects only the tray, then drag it onto the table.
	var deployed := Vector3(0.0, 0.0, 0.15)
	await _drag_tray(guest_tray, deployed)
	assert_vector(guest_tray.global_position).is_equal_approx(deployed, Vector3.ONE * 0.002)
	assert_bool(_relay_poses(_guest, _host) > 0).is_true()
	_same_block(guest_tray, host_tray)

	# Manual game: both ready, then drag the block again on the owning table.
	_guest.set_local_ready(true)
	Import.relay_ready(_guest, _host)
	_host.set_local_ready(true)
	Import.relay_ready(_host, _guest)
	await _assert_both_play_once()
	assert_int(_armies.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	var walked := Vector3(-0.05, 0.0, 0.13)
	await _drag_tray(guest_tray, walked)
	assert_vector(guest_tray.global_position).is_equal_approx(walked, Vector3.ONE * 0.002)
	assert_bool(_relay_poses(_guest, _host) > 0).is_true()
	_same_block(guest_tray, host_tray)

	# Rejoin: the host's state restores the block at the pose the manual drag left.
	_host.wire.clear()
	Import.send_state(host_table, 2)
	var state_frame := {}
	for frame in _host.wire:
		if frame.t == "sync_game_state":
			state_frame = frame
	assert_bool(state_frame.is_empty()).is_false()
	if state_frame.is_empty():
		_main.network_manager = original
		return
	await Import.join(_main, state_frame.p.state.duplicate(true))
	assert_bool(_armies.is_deployment_phase()).is_false()
	assert_bool(_host.army_manager.is_deployment_phase()).is_false()
	guest_tray = _single_tray(_armies)
	host_tray = _single_tray(_host.army_manager)
	_same_block(guest_tray, host_tray)
	_main.network_manager = original
