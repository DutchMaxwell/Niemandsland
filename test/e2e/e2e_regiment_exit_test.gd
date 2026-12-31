extends GdUnitTestSuite
## AoF: Regiments: a block leaves its transport as a block (GF Core Rules 3.6.1 p.2, Transport: fully within 6").
## The table packs the transport's base, the block's seats, every other base and the board; the core judges the spot.
## Real: the main scene, the list import, the embark and the core.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const RemotePreviewHold := preload("res://test/support/remote_preview_hold.gd")
const Transport := preload("res://test/support/transport_facade.gd")
const INCH := 0.0254

var _t: SkirmishTable
var _guards: GameUnit
var _wagon: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_guards = null
	_wagon = null


func _row(id: String, called: String, size: int, rules: Array, more := {}) -> Dictionary:
	return {"id": id, "selectionId": id, "name": called, "size": size, "bases": {"square": "25"}, "rules": rules,
		"loadout": [{"name": "Rifle", "range": 24, "attacks": 1, "count": size}]}.merged(more)


## Ten Guards in their two ranks (with `hero` a joined Captain too) are aboard a wagon at x = 10". They belong to player 1, in the
## seat "S" to the computer. `ranked`: the wagon comes with player 1's list, so it stands on a tray of its own as in a real game.
func _aboard(seat := "H", hero := false, ranked := false) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var armies: OPRArmyManager = _t.main.opr_army_manager
	var side := 2 if seat == "S" and not ranked else 1
	var rows := [_row("guards", "Guards", 10, [])]
	if ranked:
		rows.append(_row("wagon", "Wagon", 1, [{"name": "Tough", "rating": 6}, {"name": "Transport", "rating": 11}]))
	if hero:
		rows.append(_row("captain", "Captain", 1, [{"name": "Hero"}], {"joinToUnit": "guards"}))
	var army := await _t.import_data({"gameSystem": "aofr", "name": "Army 1", "units": rows}, side, side == 2)
	_guards = armies.get_game_unit(army.units[0])
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 5000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	armies.game_phase = OPRArmyManager.GamePhase.PLAYING
	if ranked:
		_wagon = armies.get_game_unit(army.units[1])
		armies.regiments[_wagon.unit_id].tray.global_position = Vector3(10.0 * INCH, 0.0, 0.0)
	else:
		_wagon = _t.unit("aofr", side, "Wagon", 1, 6, 10.0, 0.0, {}, ["Transport(11)"])
	assert_int(_guards.get_attached_heroes().size()).is_equal(int(hero))
	assert_bool(armies.set_unit_embarked(_guards, _wagon, true)).is_true()
	await Boot.settle(get_tree(), 3)


func _tray() -> RegimentTray:
	return _t.main.opr_army_manager.regiments[_guards.unit_id].tray


func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


## The Guards get out in their own activation, as the player's button does it.
func _get_out() -> void:
	assert_bool(await _t.start(_guards)).override_failure_message("\n".join(_t.lines)).is_true()
	_t.disembark(_guards)
	await Boot.settle(get_tree(), 4)


func _is_out() -> bool:
	return _t.main.opr_army_manager.transport_of(_guards) == null


## Every model has a seat of its own on the tray, in ranks of five.
func _stands_ranked() -> void:
	var tray := _tray()
	var seats := _guards.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector2: return _flat(tray.to_local(m.node.global_position)) / INCH)
	var said := "%s, tray %s" % [seats, tray.global_position / INCH]
	var deep := 0.6 if seats.size() == 10 else 1.1
	for i in seats.size():
		assert_float(absf(seats[i].x)).override_failure_message(said).is_less(2.1)
		assert_float(absf(seats[i].y)).override_failure_message(said).is_less(deep)
		for k in i:
			assert_float((seats[i] as Vector2).distance_to(seats[k])).override_failure_message(said).is_greater(0.95)


## Containers on every field around the wagon: nobody finds room beside it.
func _wall_in() -> void:
	var overlay: Node3D = _t.main.terrain_overlay
	var from := _carrier_at()
	for x in range(-14, 15):
		for z in range(-14, 15):
			overlay.grid_cells[overlay.world_to_cell(Vector3(from.x + x * INCH, 0.0, from.y + z * INCH))] = overlay.TerrainType.CONTAINER


func _ask(at := Vector2.INF) -> Dictionary:
	return RegimentExitTable.ask(_t.main, _guards, _wagon, 0.0, at)


func _carrier_at() -> Vector2:
	var p: Vector3 = _wagon.models[0].node.global_position
	return Vector2(p.x, p.z)


func test_the_block_finds_a_spot_within_six_inches_of_its_transport() -> void:
	await _aboard()
	var spot := _ask()
	assert_bool(spot.get("fits", false)).is_true()
	var from := _carrier_at()
	assert_float(from.distance_to(spot.get("at", from)) / INCH).is_between(1.0, 10.0)
	assert_bool(_ask(spot["at"]).get("fits", false)).is_true()
	assert_bool(_ask(from + Vector2(20.0 * INCH, 0.0)).get("fits", true)).override_failure_message("20\" away").is_false()


func test_a_container_takes_the_spot_away() -> void:
	await _aboard()
	var spot: Vector2 = _ask()["at"]
	var overlay: Node3D = _t.main.terrain_overlay
	overlay.grid_cells[overlay.world_to_cell(Vector3(spot.x, 0.0, spot.y))] = overlay.TerrainType.CONTAINER
	assert_bool(_ask(spot).get("fits", true)).override_failure_message("stands in the container").is_false()
	var other := _ask()
	assert_bool(other.get("fits", false)).is_true()
	assert_vector(other["at"]).is_not_equal(spot)


## A Hero that has joined another block stands on a square base there. Its corner lies 2 mm over the corner of the first spot: a round
## base of the same width would clear it.
func test_the_corner_of_a_hero_in_another_block_takes_the_spot_away() -> void:
	await _aboard()
	var spot := _ask()
	var corner: Vector2 = (spot["slots"] as Array).map(func(s: Array) -> Vector2: return Vector2(s[0], s[1])).reduce(
		func(best: Vector2, s: Vector2) -> Vector2: return s if s.x + s.y > best.x + best.y else best)
	var others := _t.unit("aofr", 2, "Others", 5, 1, 60.0, 0.0)
	var hero := _t.unit("aofr", 2, "Champion", 1, 3, 60.0, 2.0)
	for u: GameUnit in [others, hero]:
		u.unit_properties.merge({"regiment_mode": true, "base_size_round": 25, "base_width_mm": 25, "base_depth_mm": 25}, true)
	EquipmentDistributor.attach_hero_to_unit(hero, others)
	_t.main.opr_army_manager.form_regiment(others)
	var node: Node3D = hero.models[0].node
	assert_object(node.get_parent()).override_failure_message("fixture: not in the block").is_instanceof(RegimentTray)
	(node.get_parent() as Node3D).global_rotation.y = 0.0
	var beside := (spot["at"] as Vector2) + corner + Vector2.ONE * 0.023
	node.global_position = Vector3(beside.x, node.global_position.y, beside.y)
	assert_bool(_ask(spot["at"]).get("fits", true)).override_failure_message("corner over corner").is_false()
	node.global_position += Vector3(0.003, 0.0, 0.003)   # now the corners are 1 mm apart
	assert_bool(_ask(spot["at"]).get("fits", false)).override_failure_message("nothing in the way").is_true()


## The other models of the unit that carries them are in the way like everybody else.
func test_the_second_model_of_the_transport_takes_the_spot_away() -> void:
	await _aboard()
	var spot: Vector2 = _ask()["at"]
	var lender := _t.unit("aofr", 1, "Second", 1, 6, 60.0, 0.0)
	var second := lender.models[0] as ModelInstance
	lender.models.clear()   # a model of the wagon's unit alone
	second.unit = _wagon
	_wagon.models.append(second)
	assert_bool(_ask(spot).get("fits", false)).override_failure_message("fixture: it is far away").is_true()
	second.node.global_position = Vector3(spot.x, second.node.global_position.y, spot.y)
	assert_bool(_ask(spot).get("fits", true)).override_failure_message("stands on the second wagon").is_false()


## Getting out without a drag: the block stands where the core found room, two ranks of five behind the front it had,
## and the board the activation goes on with carries that front. A joined Captain stands in the block.
func test_the_block_that_got_out_stands_ranked_behind_its_front(hero: bool, test_parameters := [[false], [true]]) -> void:
	await _aboard("H", hero)
	var tray := _tray()
	var yaw := tray.global_rotation.y
	await _get_out()
	assert_bool(_is_out()).is_true()
	assert_float(_flat(tray.global_position).distance_to(_carrier_at()) / INCH).is_less(10.0)
	assert_float(tray.global_rotation.y).is_equal_approx(yaw, 0.01)
	_stands_ranked()
	var front: Vector3 = tray.core_pose().anchor
	var session: Dictionary = CoreActivation._sessions[_guards.unit_id]
	var seen: Dictionary = _t.main.solo_controller._core_node_ready().block_path(int(session.handle),
		{"unit": _guards.unit_id, "mode": "advance", "trace": [], "half_m": Vector2(0.9, 0.6)})
	var there: Vector3 = (seen.get("pose", {}) as Dictionary).get("anchor", Vector3.INF)
	assert_float(_flat(there).distance_to(_flat(front)) / INCH).override_failure_message(str(seen)).is_less(0.1)


## The wagon drove 20" aside since they got in. A shot right after the exit goes by the front the block has now.
func test_a_shot_after_the_exit_goes_by_the_new_front(ahead: bool, test_parameters := [[true], [false]]) -> void:
	await _aboard()
	_t.need_epoch(202)   # the front arc of a shot is judged from this pending epoch
	_wagon.models[0].node.global_position += Vector3(-20.0 * INCH, 0.0, 0.0)
	await _get_out()
	var tray := _tray()
	var target := _t.unit("aofr", 2, "Target", 1, 18, 0.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	var stand := _guards.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var middle: Vector3 = stand.reduce(func(sum: Vector3, p: Vector3) -> Vector3: return sum + p) / stand.size()
	target.models[0].node.global_position = middle + tray.facing_dir() * (10.0 if ahead else -10.0) * INCH
	await get_tree().physics_frame
	var before := _t.lines.size()
	await _t.aim(_guards, target)
	await get_tree().create_timer(1.5).timeout   # the volley rolls on after the click
	await Boot.settle(get_tree(), 6)
	var said := "\n".join(_t.lines.slice(before))
	assert_bool(said.contains("Guards fires at Target")).override_failure_message(said).is_equal(ahead)
	assert_bool(said.contains("Target: ")).override_failure_message(said).is_equal(not ahead)   # the click names its refusal


## The computer's block turns its front to the enemy when it gets out: the rules leave the front open.
func test_the_computers_block_gets_out_facing_the_enemy() -> void:
	await _aboard("S")
	_t.unit("aofr", 1, "Target", 1, 18, 30.0, 0.0)
	var report: Dictionary = _t.main.solo_controller._act_disembark(_guards)
	await Boot.settle(get_tree(), 4)
	assert_bool(report.get("disembarked", false)).is_true()
	assert_bool(_is_out()).is_true()
	assert_float(_tray().facing_dir().x).is_greater(0.99)
	assert_float(_flat(_tray().global_position).distance_to(_carrier_at()) / INCH).is_less(10.0)
	_stands_ranked()


## Nowhere room for the whole block: it stays aboard and its tray does not move. The log and the toast say why.
func test_a_block_without_room_stays_aboard(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _aboard(seat)
	var before := _tray().global_transform
	_wall_in()
	if seat == "H":
		assert_bool(await _t.start(_guards)).is_true()
		await _t.main.radial_menu_controller._on_action_selected("unload_cargo_0", {"cargo_units": [_guards]})   # the wheel's Unload
		assert_bool(CoreActivation.can_cancel(_guards.unit_id)).override_failure_message("the refused exit took Cancel away").is_true()
		assert_bool(_guards.is_activated).is_false()
		for key: String in ["disembarked_round", "exit_move_round", "moved_round", "act_moved_round"]:
			assert_int(int(_guards.unit_properties.get(key, -1))).override_failure_message(key).is_equal(-1)
	else:
		_t.unit("aofr", 1, "Target", 1, 18, 30.0, 0.0)
		assert_bool(_t.main.solo_controller._act_disembark(_guards).get("disembarked", true)).is_false()
	assert_bool(_is_out()).is_false()
	assert_str("\n".join(_t.lines)).contains("Guards stays inside Wagon: there is no room")
	assert_bool(_t.toast_shows("there is no room")).is_true()
	assert_vector(_tray().global_transform.origin).is_equal(before.origin)
	assert_float(_tray().global_rotation.y).is_equal_approx(before.basis.get_euler().y, 0.001)


## The other table gets the block with its front inside the one message of the exit: no pose and no model on its own.
func test_the_partners_table_shows_the_same_block() -> void:
	await _aboard("O")
	_t.net.wire.clear()
	await _get_out()
	var calls: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.p is Dictionary and f.p.has("m")).map(func(f: Dictionary) -> Array: return [f.p.m, f.p.a])
	var exits := calls.filter(func(c: Array) -> bool: return c[0] == "sync_unit_embark")
	assert_array(exits).override_failure_message(str(calls)).has_size(1)
	assert_array(calls.filter(func(c: Array) -> bool: return str(c[0]).begins_with("sync_move") or c[0] == "sync_regiment_pose")).is_empty()
	var here := _tray().global_transform
	_t.main.opr_army_manager.set_unit_embarked(_guards, _wagon, true)   # as the other table stands before it hears of the exit
	_tray().global_transform = Transform3D(Basis(Vector3.UP, 1.0), Vector3.ZERO)
	for exit: Array in exits:
		_t.net.callv("sync_unit_embark", exit[1])
	assert_bool(_is_out()).is_true()
	assert_vector(_tray().global_position).is_equal_approx(here.origin, Vector3.ONE * 0.001)
	assert_float(_tray().global_rotation.y).is_equal_approx(here.basis.get_euler().y, 0.001)
	_stands_ranked()


## A move taken back after the exit (`reset_to_start`) ends where the block got out, tray and models. `cancel` alone takes the exit back
## too; the wheel's Unload has closed it by then.
func test_the_way_back_ends_at_the_exit() -> void:
	await _aboard()
	await _get_out()
	var tray := _tray()
	var out := tray.global_transform
	tray.global_position += Vector3(0.0, 0.0, 3.0 * INCH)
	CoreActivation.reset_to_start(_t.main, _guards, "")
	await Boot.settle(get_tree(), 2)
	assert_vector(tray.global_position).is_equal_approx(out.origin, Vector3.ONE * 0.001)
	_stands_ranked()
	CoreActivation.cancel(_t.main, _guards)
	await Boot.settle(get_tree(), 2)
	assert_bool(_is_out()).is_false()


## The wagon is destroyed: the block stands beside the wreck. With nowhere room it goes, as loose units do, where it got in.
func test_a_destroyed_transport_leaves_the_block_in_its_ranks(room: bool, test_parameters := [[true], [false]]) -> void:
	await _aboard()
	var place := _carrier_at()
	var got_in := _tray().global_position
	if not room:
		_wall_in()
	Transport.destroy(_t.main, _wagon)
	await Boot.settle(get_tree(), 4)
	assert_bool(_is_out()).is_true()
	assert_bool(_guards.is_shaken).is_true()
	assert_float(_carrier_at().distance_to(place)).override_failure_message("fixture: the wreck is not parked").is_greater(0.2)
	if room:
		assert_float(_flat(_tray().global_position).distance_to(place) / INCH).is_between(1.0, 10.0)
	else:
		assert_vector(_tray().global_position).is_equal_approx(got_in, Vector3.ONE * 0.001)
	_stands_ranked()


## A transport of a real list stands on a tray of its own. Whichever door its last wound comes through, its passengers get out beside it,
## once: the wounds card, the computer's shot, the count or the figure's wound that another table tells. In every rules version.
func test_a_transport_on_its_own_tray_sets_its_passengers_down(door: String, block: bool, epoch: int, test_parameters := [
		["card", true, 201], ["card", false, 201], ["card", false, 199], ["card", true, 199], ["shot", true, 201], ["shot", false, 199],
		["count told", true, 201], ["count told", false, 199], ["figure told", true, 201], ["figure told", false, 199]]) -> void:
	await _aboard("S" if door == "shot" else "H", false, true)
	var armies: OPRArmyManager = _t.main.opr_army_manager
	if not block:   # loose ones in their place
		assert_bool(armies.set_unit_embarked(_guards, null, false)).is_true()
		_tray().global_position = Vector3(-30.0 * INCH, 0.0, 0.0)
		_guards = _t.unit("aofr", 1, "Scouts", 3, 1, 8.0, 4.0)
		assert_bool(armies.set_unit_embarked(_guards, _wagon, true)).is_true()
	AiActRecorder.rules_epoch = epoch
	var place := _carrier_at()
	var spilled := []
	armies.transport_cargo_spilled.connect(func(_from: GameUnit, units: Array) -> void: spilled.append_array(units))
	match door:
		"card":
			_t.main.radial_menu_controller.card_open_wounds(_wagon)
			(_t.main.radial_menu_controller.wounds_dialog.kill_button as Button).pressed.emit()
			_t.main.radial_menu_controller.wounds_dialog.close()
		"shot":
			SoloHarness.pooled_wounds(_t.main, _wagon, 5)
			var gun := _t.unit("aofr", 2, "Gun", 1, 6, 10.0, 15.0, {"name": "Cannon", "range_in": 36, "attacks": 1, "count": 1, "rules": []})
			assert_bool(SkirmishTable.next_dice(_t.main, [6, 1])).is_true()
			await SoloHarness.ai_shoot_through_core(_t.main, {"unit": gun, "moved": false, "action": AiDecision.Action.HOLD})
		"count told":
			for time in 2:   # the same word twice
				_t.main.network_manager.sync_regiment_wounds(_wagon.unit_id, 6)
		"figure told":
			for time in 2:
				_t.main.network_manager.sync_model_wounds(_wagon.unit_id, 0, 0, false)
	await Boot.settle(get_tree(), 4)
	var said := "\n".join(_t.lines)
	assert_bool(_wagon.is_destroyed()).override_failure_message("fixture: it lives\n%s" % said).is_true()
	assert_bool(_is_out()).override_failure_message("still aboard\n%s" % said).is_true()
	assert_array(spilled).is_equal([_guards])
	assert_bool(_guards.is_shaken).is_true()
	for m: ModelInstance in _guards.get_alive_models():
		assert_float(_flat(m.node.global_position).distance_to(place) / INCH).override_failure_message("%s, the wreck at %s" % [m.node.global_position / INCH, place / INCH]).is_between(1.0, 9.0)
	if block and epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE:   # below it a block gets out as loose models do
		_stands_ranked()


## The Guards have fallen and their Captain boards alone. He has no ranks: he gets out as a loose model, by choice and from a wreck,
## beside the wagon as it stands then.
func test_the_hero_of_a_fallen_block_gets_out_alone(wreck: bool, test_parameters := [[true], [false]]) -> void:
	await _aboard("H", true, true)
	var armies: OPRArmyManager = _t.main.opr_army_manager
	assert_bool(armies.set_unit_embarked(_guards, null, false)).is_true()
	armies.apply_regiment_wounds(armies.regiments[_guards.unit_id], 10)
	var captain := _guards.get_attached_heroes()[0] as GameUnit
	assert_array([_guards.get_alive_count(), captain.get_alive_count()]).is_equal([0, 1])
	assert_bool(armies.set_unit_embarked(_guards, _wagon, true)).is_true()
	armies.regiments[_wagon.unit_id].tray.global_position = Vector3(-20.0 * INCH, 0.0, 0.0)
	var place := _carrier_at()
	if wreck:
		_t.main.network_manager.sync_model_wounds(_wagon.unit_id, 0, 0, false)
	else:
		assert_bool(await _t.start(captain)).override_failure_message("\n".join(_t.lines)).is_true()
		_t.disembark(_guards)
	await Boot.settle(get_tree(), 4)
	assert_bool(_is_out()).override_failure_message("still aboard\n%s" % "\n".join(_t.lines)).is_true()
	var at := _flat(captain.models[0].node.global_position)
	assert_float(at.distance_to(place) / INCH).override_failure_message("he at %s, the wagon at %s" % [at / INCH, place / INCH]).is_between(0.9, 7.5)


## The carrier's footprint stays in the way, also when the last wound has destroyed it (the forced exit).
func test_the_block_never_stands_on_its_carrier() -> void:
	await _aboard()
	assert_bool(_ask(_carrier_at()).get("fits", true)).is_false()
	(_wagon.models[0] as ModelInstance).is_alive = false
	assert_bool(_ask(_carrier_at()).get("fits", true)).override_failure_message("on the wreck").is_false()


## A model another player holds in a drag preview is judged at its resting place when the block looks for an exit:
## a held carrier stays measured at rest, and an enemy resting on the first exit spot still blocks it while held away.
func test_a_held_preview_is_judged_at_its_resting_place() -> void:
	await _aboard("O")
	_t.use_wire_net_on_objects()
	_t.seat_guest(5.0)
	var om: Node3D = _t.main.object_manager
	var first: Vector2 = _ask()["at"]
	var wagon_node: Node3D = _wagon.models[0].node
	var wagon_rest := wagon_node.global_position
	var wagon_away := wagon_rest + Vector3(20.0 * INCH, 0.0, 0.0)
	om.note_move_preview(int(wagon_node.get_meta("network_id")), wagon_node, 2)
	wagon_node.global_position = wagon_away
	assert_bool(_ask(first).get("fits", false)).override_failure_message("previewed carrier must stay judged at rest").is_true()
	assert_vector(wagon_node.global_position).is_equal_approx(wagon_away, Vector3.ONE * 0.001)
	wagon_node.global_position = wagon_rest
	om.note_accepted_pose(int(wagon_node.get_meta("network_id")), wagon_node, wagon_rest, wagon_node.rotation.y, 2)
	var foe := _t.unit("aofr", 2, "Blocker", 1, 1, 0.0, 0.0)
	var foe_node: Node3D = foe.models[0].node
	foe_node.global_position = Vector3(first.x, foe_node.global_position.y, first.y)
	assert_bool(_ask(first).get("fits", true)).override_failure_message("fixture: resting foe must block first spot").is_false()
	var away := Vector3(first.x + 12.0 * INCH, foe_node.global_position.y, first.y)
	om.note_move_preview(int(foe_node.get_meta("network_id")), foe_node, 2)
	foe_node.global_position = away
	assert_bool(_ask(first).get("fits", true)).override_failure_message("previewed foe must still block resting spot").is_false()
	var alt := _ask()
	assert_bool(alt.get("fits", false)).is_true()
	assert_vector(alt["at"]).is_not_equal(first)
	assert_vector(foe_node.global_position).is_equal_approx(away, Vector3.ONE * 0.001)
	var hold := RemotePreviewHold.start(om, [foe_node], 2)
	await _get_out()
	hold.stop()
	assert_bool(_is_out()).is_true()
	assert_vector(foe_node.global_position).is_equal_approx(away, Vector3.ONE * 0.001)
	for m: ModelInstance in _guards.get_alive_models():
		assert_float(_flat(m.node.global_position).distance_to(first)).override_failure_message("exited guard overlaps resting foe").is_greater(0.024)
