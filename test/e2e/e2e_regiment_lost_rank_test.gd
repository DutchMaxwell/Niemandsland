extends GdUnitTestSuite
## A turned block loses a rank to the Dangerous test of its own walk (AoF: Regiments v3.6.1, Dangerous Terrain) and
## still shoots, casts, fights and ends its activation. Real: the main scene, the list import, the drag, the terrain
## overlay, the tray dice, the shot, the cast, the melee and the card's End.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const MovedVolley := preload("res://test/support/moved_volley.gd")
const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const WALK_IN := 5.0
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 4, "weapon_rules": ["Surge"]}}

var _t: SkirmishTable
var _guards: GameUnit
var _target: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _said() -> String:
	return "\n".join(_t.lines)


func _tray(gu: GameUnit) -> RegimentTray:
	return _t.main.opr_army_manager.regiments[gu.unit_id].tray


func _import(player: int, unit: Dictionary) -> GameUnit:
	var armies: OPRArmyManager = _t.main.opr_army_manager
	var army := armies.api_client.build_army_offline({"gameSystem": "aofr", "name": "Army %d" % player, "units": [unit]})
	army.player_id = player
	await Import.accept(_t.main, army)
	return armies.get_game_unit(army.units[0])


## `size` Guards imported as a list and dragged to the middle of the table; Dangerous ground around them.
func _table(size := 6) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var armies: OPRArmyManager = _t.main.opr_army_manager
	_guards = await _import(1, {"id": "guards", "selectionId": "a", "name": "Guards", "size": size, "bases": {"square": "25"},
		"rules": ["Caster(2)"], "loadout": [{"name": "Rifle", "range": 24, "attacks": 1, "count": size}]})
	_guards.casts_current = 2
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 5000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	armies.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var tray := _tray(_guards)
	await _drag(tray, Vector3(-tray.global_position.x, 0.0, -tray.global_position.z))
	armies.game_phase = OPRArmyManager.GamePhase.PLAYING
	var overlay: Node3D = _t.main.terrain_overlay
	for i in range(-4, 5):
		for j in range(-4, 5):
			overlay.grid_cells[overlay.world_to_cell(tray.global_position + Vector3(i * 3.0, 0, j * 3.0) * INCH)] = \
				TerrainRules.TerrainType.DANGEROUS


## The block is picked by a real member and dragged `walk` metres. Headless has no mouse position to turn a block to, so
## a `turn_deg` is given to the dragged tray as the turn to the cursor would give it, and the tray is set on the exact
## spot the cursor means; the press and the drop are real.
func _drag(tray: RegimentTray, walk: Vector3, turn_deg := 0.0) -> void:
	var pick: Node3D = (_guards.get_alive_models()[0] as ModelInstance).node
	var from := tray.global_position
	var camera := Camera3D.new()
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_t.main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3.0
	camera.global_position = Vector3(pick.global_position.x / 2.0, 1.5, pick.global_position.z / 2.0)
	camera.rotation.x = -PI / 2
	camera.make_current()
	var viewport := camera.get_viewport()
	var manager: ObjectManager = _t.main.object_manager
	manager.select_objects([])
	await get_tree().physics_frame
	await get_tree().physics_frame
	var at := camera.unproject_position(pick.global_position)
	var to := camera.unproject_position(pick.global_position + walk)
	Boot.motion_canvas(viewport, at)
	Boot.click_canvas(viewport, at, true)
	assert_array(manager.get_selected_objects()).is_equal([tray])
	Boot.motion_canvas(viewport, to, to - at)
	await Boot.settle(get_tree(), 2)
	tray.rotation.y += deg_to_rad(turn_deg)
	tray.global_position = Vector3(from.x + walk.x, tray.global_position.y, from.z + walk.z)
	Boot.click_canvas(viewport, to, false)
	await get_tree().create_timer(0.5).timeout
	camera.queue_free()


## Activated, the block walks `walk_in` inches while it turns `turn_deg` degrees; nothing is tested at the drop.
func _turned_walk(turn_deg: float, cap: int, walk_in := WALK_IN) -> void:
	var tray := _tray(_guards)
	var ahead: Vector3 = tray.facing_dir()
	assert_bool(await _t.start(_guards)).override_failure_message(_said()).is_true()
	_t.main.object_manager.set_movement_cap(cap)
	await _drag(tray, ahead.rotated(Vector3.UP, deg_to_rad(turn_deg)) * walk_in * INCH, turn_deg)
	assert_float(rad_to_deg(ahead.angle_to(tray.facing_dir()))).override_failure_message(_said()) \
		.is_between(turn_deg - 2.0, turn_deg + 2.0)
	assert_int(_guards.get_alive_count()).override_failure_message("nothing is tested at the drop:\n" + _said()) \
		.is_equal(_guards.models.size())


## Activated, a turn read while the hand is `drift_m` off on each axis, handed to the drop check as the table hands it
## over. The block then goes back where it stood: a mouse drag this short leaves it there.
func _drifted_turn(turn_rad: float, drift_m: float) -> void:
	var tray := _tray(_guards)
	assert_bool(await _t.start(_guards)).override_failure_message(_said()).is_true()
	_t.main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	tray.rotation.y += turn_rad
	tray.global_position += Vector3(drift_m, 0.0, drift_m)
	var dropped: Dictionary = CoreActivation.place(_t.main, _guards, AiDecision.Action.ADVANCE, {})
	assert_bool(bool(dropped.get("ok", false))).override_failure_message(str(dropped)).is_true()
	tray.global_position -= Vector3(drift_m, 0.0, drift_m)


## The block walks `inches` on, straight ahead, and stands there.
func _walk_on(inches: float) -> void:
	var tray := _tray(_guards)
	var goal: Vector3 = tray.global_position + tray.facing_dir() * inches * INCH
	await _drag(tray, goal - tray.global_position)
	assert_float(Vector2(tray.global_position.x, tray.global_position.z).distance_to(Vector2(goal.x, goal.z))) \
		.override_failure_message("the walk on was not taken:\n" + _said()).is_less(0.1 * INCH)


## Ten foes in two ranks, their front flush against the Guards' front after `inches` on a `turn_deg` turn.
func _foes_after(turn_deg: float, inches: float) -> void:
	_target = await _import(2, {"id": "foes", "selectionId": "f", "name": "Target", "size": 10, "bases": {"square": "25"}})
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.6).timeout
	var tray := _tray(_guards)
	var way: Vector3 = tray.facing_dir().rotated(Vector3.UP, deg_to_rad(turn_deg))
	var front := tray.global_position + way * (inches * INCH + tray.front_edge_offset(_guards))
	var foes := _tray(_target)
	foes.rotation.y = tray.global_rotation.y + deg_to_rad(turn_deg) + PI
	var spot := front + way * foes.front_edge_offset(_target)
	foes.global_position = Vector3(spot.x, foes.global_position.y, spot.z)
	await get_tree().physics_frame


func _ahead_of_the_walk(turn_deg: float, inches := WALK_IN + 10.0) -> void:
	var tray := _tray(_guards)
	var way: Vector3 = tray.facing_dir().rotated(Vector3.UP, deg_to_rad(turn_deg))
	_target = _t.unit("aofr", 2, "Target", 1, 18, 0.0, 0.0, BLADE)
	_target.models[0].node.global_position = tray.global_position + way * inches * INCH


## The activation finished: the back rank fell to the walk's test, the path was said once and nothing was refused.
func _stands() -> void:
	assert_int(_guards.get_alive_count()).override_failure_message(_said()).is_equal(3)
	assert_bool(_guards.is_activated).override_failure_message(_said()).is_true()
	assert_str(_said()).not_contains("at most one pivot")
	assert_int(_said().count("Pivot: Guards")).override_failure_message(_said()).is_equal(1)


func _three_ones() -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 1, 0, 0, 0])).is_true()


func _end() -> void:
	if not _guards.is_activated:
		assert_bool(await _t.press(_guards, "End activation")).override_failure_message("no End button:\n" + _said()).is_true()
	await Boot.settle(get_tree(), 6)


func test_a_block_that_lost_its_rank_still_shoots(turn: float, test_parameters := [[35.0], [90.0]]) -> void:
	await _table()
	_ahead_of_the_walk(turn)
	await _turned_walk(turn, ObjectManager.MovementCap.ADVANCE)
	_three_ones()
	await _t.shoot(_guards, _target)
	assert_str(_said()).contains("Target")
	await _end()
	_stands()


## The spell pays the walk's test and takes the rank; the End that follows is the step that judges the walk.
func test_a_block_that_lost_its_rank_to_its_spell_still_ends() -> void:
	await _table()
	_ahead_of_the_walk(35.0)
	await _turned_walk(35.0, ObjectManager.MovementCap.ADVANCE)
	_three_ones()
	await SoloHarness.cast(_t.main, _guards, TEMPEST, [_target])
	await Boot.settle(get_tree(), 6)
	assert_int(_guards.get_alive_count()).override_failure_message(_said()).is_equal(3)
	await _end()
	_stands()


## Turn and walk, the spell takes the back rank, walk on: the walk already made keeps the depth of its turn.
func test_a_block_walks_on_after_its_spell_took_the_rank() -> void:
	await _table()
	_ahead_of_the_walk(35.0, 12.0)
	await _turned_walk(35.0, ObjectManager.MovementCap.ADVANCE, 3.0)
	_three_ones()
	await SoloHarness.cast(_t.main, _guards, TEMPEST, [_target])
	await Boot.settle(get_tree(), 6)
	assert_int(_guards.get_alive_count()).override_failure_message(_said()).is_equal(3)
	await _walk_on(2.0)
	await _end()
	_stands()


## Straight ahead, with a wobble too small to be a turn, or that wobble and a hand that drifted 1 mm on the spot: the spell
## takes the back rank, then a pivot. The straight row keeps its depth, the turn is read with the depth of now.
func test_a_pivot_after_a_straight_walk_and_a_loss_reads_the_depth_of_now(wobble_rad: float, drift_m: float,
		test_parameters := [[0.001, 0.0], [0.0, 0.0], [0.001, 0.001]]) -> void:
	await _table()
	_ahead_of_the_walk(0.0, 12.0)
	if drift_m > 0.0:
		await _drifted_turn(wobble_rad, drift_m)
	else:
		await _turned_walk(rad_to_deg(wobble_rad), ObjectManager.MovementCap.ADVANCE, 2.0)
	_three_ones()
	await SoloHarness.cast(_t.main, _guards, TEMPEST, [_target])
	await Boot.settle(get_tree(), 6)
	assert_int(_guards.get_alive_count()).override_failure_message(_said()).is_equal(3)
	var tray := _tray(_guards)
	var before := tray.facing_dir()
	await _drag(tray, Vector3.ZERO, 35.0)
	assert_float(rad_to_deg(before.angle_to(tray.facing_dir()))).override_failure_message(_said()).is_between(33.0, 37.0)
	var row: Dictionary = (CoreActivation._sessions[_guards.unit_id]["transcript"] as Array) \
		.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")[-1]
	assert_array((row.get("trace", []) as Array).map(func(p: Dictionary) -> int: return int(p.get("ranks", 0)))) \
		.override_failure_message(str(row) + "\n" + _said()).is_equal([2, 1])
	var shown: Dictionary = CoreActivation.preview_block(_t.main, tray)
	assert_bool(bool(shown.get("ok", false))).override_failure_message(str(shown)).is_true()
	await _end()
	assert_bool(_guards.is_activated).override_failure_message(_said()).is_true()
	assert_str(_said()).not_contains("at most one pivot")
	assert_int(_said().count("Pivot: Guards")).override_failure_message(_said()).is_equal(1)


## The same as a charge: after the spell's loss the block walks on into contact, or already stands in it, and the target
## is named.
func test_a_charge_is_named_after_the_spell_took_the_rank(first: float, then: float, test_parameters := [[3.0, 2.0], [5.0, 0.0]]) -> void:
	await _table()
	_t.need_epoch(205)
	await _foes_after(35.0, first + then)
	await _turned_walk(35.0, ObjectManager.MovementCap.CHARGE, first)
	_three_ones()
	await SoloHarness.cast(_t.main, _guards, TEMPEST, [_target])
	await Boot.settle(get_tree(), 6)
	assert_int(_guards.get_alive_count()).override_failure_message(_said()).is_equal(3)
	if then > 0.0:
		await _walk_on(then)
	await SoloHarness.human_charge(_t.main, _guards, _target)
	await Boot.settle(get_tree(), 6)
	assert_str(_said()).contains("Charge: Guards hits Target in the FRONT")
	assert_str(_said()).contains("Melee result:")
	await _end()
	assert_bool(_guards.is_activated).override_failure_message(_said()).is_true()
	assert_str(_said()).not_contains("at most one pivot")


## A turned walk, a spell takes the back rank, then the enemy is named by mouse: the walk the charge offers is read with
## the depth of the turn, and what the drop noted beside its pose does not read as a changed table.
func test_a_charge_named_by_mouse_after_a_turn_and_a_loss_is_walked() -> void:
	await _table()
	_t.need_epoch(205)
	await _foes_after(35.0, 5.0)
	await _turned_walk(35.0, ObjectManager.MovementCap.CHARGE, 3.0)
	_three_ones()
	await SoloHarness.cast(_t.main, _guards, TEMPEST, [_target])
	await Boot.settle(get_tree(), 6)
	assert_int(_guards.get_alive_count()).override_failure_message(_said()).is_equal(3)
	await _t.aim(_guards, _target, true)
	await get_tree().create_timer(1.5).timeout
	await Boot.settle(get_tree(), 6)
	assert_str(_said()).not_contains("The table has changed")
	assert_str(_said()).contains("Charge: Guards hits Target in the FRONT")
	assert_str(_said()).contains("Melee result:")


## A charge with a 45 degree turn that ends flush on a block's front, loses its rear rank on the way and then fights:
## eleven Guards stand five wide with one in the third rank.
func test_a_charge_that_lost_a_rank_on_the_way_still_fights() -> void:
	await _table(11)
	_t.need_epoch(205)   # the block charge is judged from this pending epoch
	_target = await _import(2, {"id": "foes", "selectionId": "f", "name": "Target", "size": 10, "bases": {"square": "25"}})
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.6).timeout
	var tray := _tray(_guards)
	var way: Vector3 = tray.facing_dir().rotated(Vector3.UP, deg_to_rad(45.0))
	var front := tray.global_position + way * (WALK_IN * INCH + tray.front_edge_offset(_guards))
	var foes := _tray(_target)
	foes.rotation.y = tray.global_rotation.y + deg_to_rad(45.0) + PI
	var spot := front + way * foes.front_edge_offset(_target)
	foes.global_position = Vector3(spot.x, foes.global_position.y, spot.z)
	await get_tree().physics_frame
	await _turned_walk(45.0, ObjectManager.MovementCap.CHARGE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])).is_true()
	await SoloHarness.human_charge(_t.main, _guards, _target)
	await Boot.settle(get_tree(), 6)
	assert_str(_said()).contains("Guards takes 1 wound from dangerous terrain")   # the one model of the third rank
	assert_str(_said()).contains("Charge: Guards hits Target in the FRONT")
	assert_str(_said()).contains("Melee result:")
	await _end()
	assert_bool(_guards.is_activated).override_failure_message(_said()).is_true()
	assert_str(_said()).not_contains("at most one pivot")


## The table pays the walk's losses before the computer shoots. The walk still had two ranks.
func test_the_computers_walk_keeps_its_depth_when_the_start_board_is_captured_again() -> void:
	await _table()
	_ahead_of_the_walk(35.0)
	var sc := SoloHarness.start(_t.main, [1], 2)
	var report := {"unit": _guards, "moved": true, "action": AiDecision.Action.ADVANCE, "table_paid": true}
	var move := func() -> void:
		var way := _tray(_guards).facing_dir().rotated(Vector3.UP, deg_to_rad(35.0))
		var goal := sc.unit_centre(_guards) + way * WALK_IN * INCH
		var walk := CoreActivation.unit_move(sc, _guards, CoreActivation.CAP_ADVANCE, goal, null, 6.0)
		assert_bool(bool(walk.get("moved", false))).override_failure_message(str(walk)).is_true()
		await SoloHarness.glide(_t.main, sc.last_move_paths)
		var armies: OPRArmyManager = _t.main.opr_army_manager
		assert_int(int(_guards.unit_properties.get("moved_round", -1))).is_equal(armies.current_round)
		armies.apply_regiment_wounds(armies.regiments[_guards.unit_id], 3, null, true, false, true)
		assert_int(_guards.get_alive_count()).is_equal(3)
		var pose: Dictionary = sc.last_move_block.get("pose", {})
		assert_int(int(pose.get("ranks", 0))).override_failure_message(str(pose)).is_equal(2)
	var splits := CoreActivation.stamp_splits
	await MovedVolley.shoot(_t.main, report, move)
	assert_int(CoreActivation.stamp_splits).is_equal(splits)
	assert_bool(bool(report.get("core_paid", false))).override_failure_message(_said()).is_true()
	assert_bool(bool(report.get("volley_fired", false))).override_failure_message(_said()).is_true()
	assert_str(_said()).contains("Guards fires at Target")
	assert_int(_guards.get_alive_count()).is_equal(3)
	assert_int(_t.main.opr_army_manager.regiments[_guards.unit_id].wounds_taken).is_equal(3)
