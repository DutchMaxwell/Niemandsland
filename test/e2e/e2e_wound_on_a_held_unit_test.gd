extends GdUnitTestSuite
## A unit is shot at, or healed, while its player holds it in the hand or after they put it elsewhere: the rules core
## names the figures by the place they had when the activation began, and every wound, fall and heal still lands.
## Real: main.tscn, the object manager's drag, the computer's activation, the player's shot, the frames a drag sends.
## Seats: S = against the computer, G = the guest's table (the drag), O = the host's table (the shot).

const Hand := preload("res://test/support/hand_wounds_facade.gd")
const INCH := 0.0254
const GUNS := {"name": "Guns", "range_in": 40, "attacks": 6, "count": 1, "rules": ["AP(4)"]}
const FIGURES := 6

var _t: SkirmishTable
var _enforce := false


func before_test() -> void:
	_enforce = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce
	if _t != null:
		_t.teardown()
	_t = null


func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "O":
		_t.seat_guest(0.5)
	elif seat == "G":
		_t.net.is_host = false
		_t.net.my_slot = 2
		_t.net.peer_to_slot = {1: 1, 2: 2}
	if seat in ["O", "G"]:
		_t.main.object_manager._network_manager = _t.net


## The shooter (player `side`) and the line it shoots at, 24" away, as the game's spawn leaves them on the table.
func _shooter_and_line(side: int, range_in := 40) -> Array:
	var gunner := _t.unit("gf", side, "Gunner", 1, 6, -12.0, 0.0, GUNS.merged({"range_in": range_in}, true))
	var line := _t.unit("gf", 3 - side, "Line", FIGURES, 1, 12.0, 0.0)
	_spawned([gunner, line])
	return [gunner, line]


func _spawned(units: Array) -> void:
	for u: GameUnit in units:
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")
			m.node.reparent(_t.main.object_manager)


## Grabs the unit and pulls it by (dx, dz) inches; the hand stays closed. True when the table lifted it.
func _hold(u: GameUnit, dx: float, dz: float) -> bool:
	var om: Node3D = _t.main.object_manager
	var at: Vector3 = (u.models[0] as ModelInstance).node.global_position * Vector3(1, 0, 1)
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._deselect_all()
	for m: ModelInstance in u.get_alive_models():
		om._add_to_selection(m.node)
	om._start_dragging(cam.unproject_position(at))
	if not om._is_dragging:
		return false
	for i in 8:
		om._update_drag(cam.unproject_position(at + Vector3(dx, 0, dz) * INCH * (i + 1) / 8.0))
		await _t.runner.simulate_frames(1)
	return true


func _let_go() -> void:
	_t.main.object_manager._stop_dragging()
	await _t.runner.simulate_frames(20)


## How many figures of the line the log says are left, FIGURES when it names no wound.
func _said() -> int:
	for l: String in _t.lines:
		if l.begins_with("Line takes "):
			return int(l.get_slice("(", 1).get_slice("/", 0))
	return FIGURES


## The first figure went by hand. Every wound in the volley must take a different figure.
func _assert_losses_after_removal(line: GameUnit) -> void:
	var wounds := 0
	for entry: String in _t.lines:
		if entry.begins_with("Line takes "):
			wounds += int(entry.get_slice(" ", 2))
	assert_int(wounds).override_failure_message(str(_t.lines)).is_greater(0)
	assert_int(line.get_alive_count()).override_failure_message("one removed, %d wounds: %s" % [wounds, _t.lines]).is_equal(FIGURES - 1 - wounds)


func _fallen(u: GameUnit) -> Array:
	return range(u.models.size()).filter(func(i: int) -> bool: return not (u.models[i] as ModelInstance).is_alive)


func _assert_landed(line: GameUnit, how: String) -> void:
	assert_int(_said()).override_failure_message("no wound to land, or nobody left: %s" % [_t.lines]).is_between(1, FIGURES - 1)
	assert_int(line.get_alive_count()).override_failure_message("%s: the log says %d of %d are left, %d stand: %s"
		% [how, _said(), FIGURES, line.get_alive_count(), _t.lines]).is_equal(_said())


## With the movement limit off a player may move a unit that has activated, in the computer's activation too.
func test_the_computers_volley_lands_after_a_change_by_hand(how: String, test_parameters := [["held"], ["dropped"], ["removed"], ["gone"]]) -> void:
	GraphicsSettings.enforce_movement_limit = false
	await _table("S")
	var line: GameUnit = _shooter_and_line(2, 22)[1]   # out of range: the computer walks first
	line.is_activated = true
	SoloHarness.instant(_t.main, false)
	SkirmishTable.seed_every_throw(_t.main)   # the throws take their time, their faces are fixed
	_t.main.seed_tray_rng(5)
	var done := []
	(func() -> void: done.append(await SoloHarness.activate_one_ai(_t.main))).call()
	var deadline := Time.get_ticks_msec() + 60000
	while _t.count("Gunner advances") == 0 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if how in ["removed", "gone"]:
		assert_int(_t.count("Gunner advances")).is_equal(1)
		assert_bool(done.is_empty()).is_true()
		for m: ModelInstance in line.get_alive_models():
			assert_bool(Hand.wheel(_t.main, m.node)["delete_model"].enabled).is_true()
			_t.main.radial_menu_controller.radial_menu.action_selected.emit("delete_model", {"model_instance": m})
			assert_bool(m.is_alive).is_false()
			if how == "removed":
				break
		assert_int(_said()).is_equal(FIGURES)   # before the shot
	else:
		assert_bool(await _hold(line, 3.0, 4.0)).override_failure_message("the table did not lift the unit").is_true()
	if how == "dropped":
		await _let_go()
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		if SoloHarness.model_pick_open(_t.main):   # the player's own choice of who falls
			for i in FIGURES:
				if (line.models[i] as ModelInstance).is_alive and SoloHarness.click_model_pick(_t.main, line, i):
					break
		await get_tree().process_frame
	assert_bool(done.is_empty()).is_false()
	if how == "gone":
		assert_int(line.get_alive_count()).is_zero()
		assert_int(_t.count("Gunner: no volley — no target in range or sight")).override_failure_message(str(_t.lines)).is_equal(1)
		assert_int(_t.count("Line takes")).is_zero()
		return
	if how == "removed":
		_assert_landed(line, how)
		_assert_losses_after_removal(line)
		return
	await _let_go()
	_assert_landed(line, how)
	for m: ModelInstance in line.get_alive_models():
		assert_float(m.node.global_position.x / INCH).override_failure_message("a survivor went back").is_greater(14.0)


## Online the guest may lift its own unit off turn, and the host's table sees it move. The frames of that real drag reach
## the host's table between the Start and the shot. The Shaken mark comes with the wounds.
func test_the_hosts_shot_lands_on_a_unit_the_guest_holds() -> void:
	await _table("G")
	var held: GameUnit = _shooter_and_line(1)[1]
	_t.net.wire.clear()
	assert_bool(await _hold(held, 3.0, 4.0)).override_failure_message("the guest's table did not lift its unit").is_true()
	await _t.runner.simulate_frames(10)
	var frames: Array = _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.p is Dictionary and f.p.get("m") == "move_objects_batch_networked")
	assert_array(frames).override_failure_message("the drag is not sent").is_not_empty()
	await _let_go()
	_t.teardown()
	await _table("O")
	var units := _shooter_and_line(1)
	var line: GameUnit = units[1]
	line.unit_properties["quality"] = 6   # it fails its morale test
	var stood: Vector3 = (line.models[0] as ModelInstance).node.global_position
	assert_bool(await _t.start(units[0])).is_true()
	for f: Dictionary in frames:
		_t.real_net().move_objects_batch_networked(f.p.a[0])   # the manager in the tree finds the figures
	assert_float((line.models[0] as ModelInstance).node.global_position.distance_to(stood) / INCH).is_greater(1.0)
	_t.main.seed_tray_rng(7)
	await _t.shoot(units[0], line)
	await _t.runner.simulate_frames(20)
	_assert_landed(line, "online")
	assert_int(_t.count("Line fails morale")).override_failure_message(str(_t.lines)).is_equal(1)
	assert_bool(line.is_shaken).override_failure_message("no Shaken mark: %s" % [_t.lines]).is_true()


## The unit is moved as the frames of the other table move it.
func _carry(u: GameUnit, dx: float, dz: float) -> void:
	var batch := []
	for m: ModelInstance in u.get_alive_models_with_attached():
		var to: Vector3 = m.node.global_position + Vector3(dx, 0, dz) * INCH
		batch.append_array([int(m.node.get_meta("network_id")), to.x, to.y, to.z])
	var first: Node3D = (u.get_alive_models()[0] as ModelInstance).node
	var stood := first.global_position
	_t.real_net().move_objects_batch_networked(batch)
	assert_float(first.global_position.distance_to(stood) / INCH).override_failure_message("the unit did not move").is_greater(1.0)


## The line of a scene, its Hero included, and the attacker: [attacker, line, the line's Hero or null].
func _scene(scene: String) -> Array:
	var att := _t.unit("gf", 2, "Att", 3 if scene == "strafing" else 1, 6, -12.0, 0.0, GUNS)
	var line := _t.unit("gf", 1, "Line", FIGURES, 1, -7.0, 0.0)
	line.unit_properties["quality"] = 6   # it fails its morale tests
	var units := [att, line]
	match scene:
		"strafing":
			var guns: OPRApiClient.OPRWeapon = (att.source_data as OPRApiClient.OPRUnit).weapons[0]
			guns.special_rules.append("Crossing Strike")
		"a push between two landings":
			att.unit_properties["faction_folder"] = "jackals"
			att.unit_properties["special_rules"] = ["Mind Control"]
			var breather := _t.unit("gf", 2, "Breather", 1, 3, -12.0, 1.5, {}, ["Hero", "Breath Attack"])
			breather.unit_properties["faction_folder"] = "alien_hives"
			EquipmentDistributor.attach_hero_to_unit(breather, att)
			units.append(breather)
		"a joined Hero":
			(att.source_data as OPRApiClient.OPRUnit).weapons[0].attacks = 24
			var hero := _t.unit("gf", 1, "Hero", 1, 6, -7.0, -1.5, {}, ["Hero"])
			EquipmentDistributor.attach_hero_to_unit(hero, line)
			assert_object(hero.get_attached_to()).is_same(line)
			units.append(hero)
	_spawned(units)
	return units


## One activation of the computer: the board is taken, `line` is moved (or not), the core's one call.
## What it leaves: each figure's wounds, the marks, the log.
func _activation(scene: String, dice: int, dx: float, dz: float, remove_first := false) -> Dictionary:
	_t.reset()
	await _t.runner.simulate_frames(2)
	var units := _scene(scene)
	var att: GameUnit = units[0]
	var line: GameUnit = units[1]
	var row := line.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var h := CoreActivation.capture(_t.main, true)
	var report := {"unit": att, "moved": scene == "strafing", "action": AiDecision.Action.HOLD}
	if scene == "strafing":
		report.merge({"action": AiDecision.Action.RUSH, "core_through": true}, true)
		var legs := []
		for m: ModelInstance in att.models:
			var from := m.node.global_position
			m.node.global_position += Vector3(11.0 * INCH, 0, 0)
			legs.append({"model": m, "path": [from, m.node.global_position]})
		_t.main.solo_controller.last_move_paths = legs
	elif scene.begins_with("a push"):
		report["core_beats"] = true
	if remove_first:
		(line.models[0] as ModelInstance).is_alive = false
	if dx != 0.0 or dz != 0.0:
		_carry(line, dx, dz)
	_t.main.seed_tray_rng(dice)
	var target: GameUnit = null if scene == "strafing" else line
	var ran: bool = await CoreActivation.run_ai(_t.main, att, report, target, h, [], true)
	_t.main.solo_controller._core_node_ready().release(h)
	_t.main.solo_controller.last_move_paths = []
	assert_bool(ran).override_failure_message("%s: the core did not take it" % scene).is_true()
	if _t.lines.any(func(l: String) -> bool: return l.contains("moved 6\"")):   # a push goes from the places on the board
		for i in FIGURES:
			var m: ModelInstance = line.models[i]
			if m.is_alive:
				assert_float(((m.node.global_position - row[i]) * Vector3(1, 0, 1)).length() / INCH).override_failure_message(
					"figure %d was not pushed 6\": %s" % [i, _t.lines]).is_equal_approx(6.0, 0.05)
	var left := {"shaken": line.is_shaken, "log": _t.lines.duplicate(), "wounds": []}
	for u: GameUnit in units:
		left["wounds"].append(u.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0))
	return left


## Whatever lands in the computer's activation lands on the same figures, wherever the unit was put since the board was taken:
## elsewhere, or one step along its own row, where the neighbour stands on every place. A push moves the unit in the middle:
## what lands after it goes by the places after the push.
func test_the_same_figures_are_hit_wherever_the_unit_was_put(scene: String, needs: Array, test_parameters := [
		["a volley", ["Line takes"]], ["strafing", ["passes over Line", "Line takes"]],
		["a push between two landings", ["Breath Attack", "Shaken, moved 6", "Line takes"]],
		["a joined Hero", ["Line takes"]]]) -> void:
	await _table("A")
	var seen := false
	for dice in range(1, 7):
		var want := await _activation(scene, dice, 0.0, 0.0)
		for way: Vector2 in [Vector2(3.0, 4.0), Vector2(0.0, 1.2)]:
			var got := await _activation(scene, dice, way.x, way.y)
			assert_dict(got).override_failure_message("%s, dice %d, moved by %s:\n%s\nunmoved:\n%s" % [scene, dice, way, got, want]).is_equal(want)
		seen = seen or needs.all(func(n: String) -> bool: return want["log"].any(func(l: String) -> bool: return l.contains(n)))
	assert_bool(seen).override_failure_message("%s never happened" % [needs]).is_true()


## With no declared target, crossing the old row still hits it after a drag alone. Removing a figure as well
## means the five survivors count where they stand now, clear of the path.
func test_a_crossing_strike_uses_the_new_places_only_after_a_loss() -> void:
	await _table("A")
	var crossed := func(l: String) -> bool: return l.contains("passes over Line")
	var dragged := await _activation("strafing", 1, 0.0, 12.0)
	assert_bool(dragged["log"].any(crossed)).override_failure_message(str(dragged)).is_true()
	var lost := await _activation("strafing", 1, 0.0, 0.0, true)
	assert_bool(lost["log"].any(crossed)).override_failure_message(str(lost)).is_true()
	var both := await _activation("strafing", 1, 0.0, 12.0, true)
	assert_bool(both["log"].any(crossed)).override_failure_message(str(both)).is_false()
	assert_array(both["wounds"][1]).is_equal([0, 1, 1, 1, 1, 1])


## The acting unit walks on purpose, so its wounds go by the places it walked to. The computer's row walks 4.8" along itself
## through Dangerous terrain, so each figure ends on the old place of the fourth one ahead. Casualties come from the two ends of
## the row (the farthest from its middle), and two wounds take both.
func test_the_wounds_of_the_walking_unit_go_by_where_it_walked() -> void:
	await _table("A")
	var ground: Node3D = _t.main.terrain_overlay
	for z in range(-1, 14):
		ground.grid_cells[ground.world_to_cell(Vector3(-12.0, 0, z) * INCH)] = TerrainRules.TerrainType.DANGEROUS
	var seen := []
	for dice in range(1, 6):
		_t.reset()
		await _t.runner.simulate_frames(2)
		var att := _t.unit("gf", 2, "Att", FIGURES, 1, -12.0, 0.0)
		_t.unit("gf", 1, "Far", 1, 1, 30.0, 0.0)
		var h := CoreActivation.capture(_t.main, true)
		var legs := []
		for m: ModelInstance in att.models:
			var from := m.node.global_position
			m.node.global_position += Vector3(0, 0, 4.8 * INCH)
			legs.append({"model": m, "path": [from, m.node.global_position]})
		_t.main.solo_controller.last_move_paths = legs
		_t.main.seed_tray_rng(dice)
		var ran: bool = await CoreActivation.run_ai(_t.main, att, {"unit": att, "moved": true, "dangerous_dice": FIGURES,
			"action": AiDecision.Action.ADVANCE}, null, h, [], true)
		_t.main.solo_controller._core_node_ready().release(h)
		_t.main.solo_controller.last_move_paths = []
		assert_bool(ran).override_failure_message("the core did not take it").is_true()
		var fallen := _fallen(att)
		assert_bool(fallen.all(func(i: int) -> bool: return i in [0, FIGURES - 1])).override_failure_message(
			"dice %d: %s, %s" % [dice, fallen, _t.lines]).is_true()
		seen.append(fallen)
	assert_array(seen).override_failure_message("never two wounds: %s" % [seen]).contains([[0, FIGURES - 1]])


## A player's charge online: the charged unit's own player moves it before the fight or while the dice are thrown. It piles in,
## both sides strike. Moved before the fight, all ends as if it had stood there from the start; once a die is out, as on an
## untouched table. `reach`: the inches of the charge; the first row's ends beside the unit wherever it stands, so both runs charge alike.
func test_a_melee_ends_the_same_on_a_unit_moved_meanwhile(before: bool, dx: float, dz: float, reach: float, test_parameters := [
		[true, 0.0, 1.2, 6.2], [false, 3.0, 4.0, 7.0]]) -> void:
	await _table("O")
	var left := []
	for moved: bool in [false, true]:
		_t.reset()
		_t.main._apply_turn_token(1)
		await _t.runner.simulate_frames(2)
		var att := _t.unit("gf", 1, "Att", 3, 3, -12.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 2, "count": 3, "rules": []})
		var line := _t.unit("gf", 2, "Line", FIGURES, 1, -4.0, 0.0, {"name": "Claw", "range_in": 0, "attacks": 2, "count": FIGURES, "rules": []})
		line.unit_properties["defense"] = 6
		_spawned([att, line])
		if before and not moved:
			_carry(line, dx, dz)
		assert_bool(await _t.start(att)).is_true()
		await _t.walk(att, reach, 0.0, ObjectManager.MovementCap.CHARGE)
		var pull := func(e: Dictionary) -> void:
			if str(e["text"]).begins_with("Att strikes"):
				_carry(line, dx, dz)
		if moved and before:
			_carry(line, dx, dz)
		elif moved:
			_t.main.battle_log.entry_added.connect(pull)
		_t.main.seed_tray_rng(5)
		await _t.aim(att, line, true)
		var deadline := Time.get_ticks_msec() + 20000   # the guest is asked for its dice and never answers
		while _t.count("Att activated") == 0 and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		await _t.runner.simulate_frames(20)
		if _t.main.battle_log.entry_added.is_connected(pull):
			_t.main.battle_log.entry_added.disconnect(pull)
		var row := {"log": _t.lines.duplicate(), "marks": [att.is_shaken, line.is_shaken], "figures": []}
		for m: ModelInstance in att.models + line.models:
			row["figures"].append("%d at %.2f, %.2f" % [m.wounds_current, m.node.global_position.x / INCH, m.node.global_position.z / INCH]
				if m.is_alive else "fallen")
		left.append(row)
	for who: String in ["Line takes", "Att takes"]:
		assert_bool(left[0]["log"].any(func(l: String) -> bool: return l.begins_with(who))).override_failure_message(str(left[0])).is_true()
	var read_anew := "Att goes on with the table as it stands now - changed since its start: Line"
	assert_int(left[1]["log"].count(read_anew)).override_failure_message(str(left[1])).is_equal(1 if before else 0)
	left[1]["log"].erase(read_anew)
	assert_dict(left[1]).override_failure_message("moved:\n%s\nunmoved:\n%s" % [left[1], left[0]]).is_equal(left[0])


## A plain capture can reuse a released AI board number without inheriting its formation.
func test_a_plain_board_reusing_the_computers_number_uses_its_own_units() -> void:
	await _table("A")
	var units := _shooter_and_line(2)
	var core: Object = _t.main.solo_controller._core_node_ready()
	var old := CoreActivation.capture(_t.main, true)
	assert_int(old).is_not_equal(0)
	core.release(old)
	var extra := _t.unit("gf", 1, "Reserve", 1, 1, 16.0, 10.0)
	_spawned([extra])
	var h := CoreActivation.capture(_t.main)
	assert_int(h).is_equal(old)
	var before := CoreActivation.capture_calls
	_t.main.seed_tray_rng(5)
	var took := await CoreActivation.run_ai(_t.main, units[0], {"unit": units[0], "moved": false,
		"action": AiDecision.Action.HOLD}, units[1], h)
	core.release(h)
	assert_bool(took).is_true()
	assert_int(CoreActivation.capture_calls - before).is_equal(0)
	_assert_landed(units[1], "Hold")


## A change in the gunner's wounds counts even when every figure is still on the table.
func test_only_a_change_of_wounds_refreshes_the_plain_shot(hurt: bool, test_parameters := [[false], [true]]) -> void:
	await _table("A")
	var units := _shooter_and_line(2)
	var core: Object = _t.main.solo_controller._core_node_ready()
	var h := CoreActivation.capture(_t.main, true)
	var before := CoreActivation.capture_calls
	if hurt:
		(units[0].models[0] as ModelInstance).wounds_current -= 1
	_t.main.seed_tray_rng(5)
	var took := await CoreActivation.run_ai(_t.main, units[0], {"unit": units[0], "moved": false,
		"action": AiDecision.Action.HOLD}, units[1], h)
	core.release(h)
	assert_bool(took).is_true()
	assert_int(CoreActivation.capture_calls - before).is_equal(int(hurt))
	_assert_landed(units[1], "Hold")


## Even on a Hold the first figure can be taken off after capture. The last still falls and no wound goes to the empty spot.
func test_a_unit_that_lost_a_figure_by_hand_keeps_the_places_of_the_table() -> void:
	await _table("A")
	var units := _shooter_and_line(2)
	var core: Object = _t.main.solo_controller._core_node_ready()
	var h := CoreActivation.capture(_t.main, true)
	(units[1].models[0] as ModelInstance).is_alive = false
	_t.main.seed_tray_rng(5)
	await CoreActivation.run_ai(_t.main, units[0], {"unit": units[0], "moved": false,
		"action": AiDecision.Action.HOLD}, units[1], h)
	core.release(h)
	_assert_losses_after_removal(units[1])
	assert_array(_fallen(units[1])).override_failure_message(str(_t.lines)).contains([0, 5])


## The player starts the medic, then moves its patient, a unit that has activated, with the movement limit off.
func test_a_heal_lands_on_a_patient_moved_after_the_start(moved: bool, test_parameters := [[false], [true]]) -> void:
	GraphicsSettings.enforce_movement_limit = false
	await _table("S")
	var medic := _t.unit("gf", 1, "Medic", 1, 3, -12.0, 0.0, GUNS, ["Mend"])
	var patient := _t.unit("gf", 1, "Patient", 1, 6, -10.0, 0.0)
	var foe := _t.unit("gf", 2, "Foe", 3, 6, 12.0, 0.0)
	_spawned([medic, patient, foe])
	var hurt: ModelInstance = patient.models[0]
	hurt.wounds_current = 1
	patient.is_activated = true
	assert_bool(await _t.start(medic)).is_true()
	if moved:
		var stood := hurt.node.global_position
		assert_bool(await _hold(patient, -3.0, 4.0)).is_true()
		await _let_go()
		assert_float(hurt.node.global_position.distance_to(stood) / INCH).override_failure_message("it went back").is_greater(3.0)
	await _t.shoot(medic, foe)
	await _t.runner.simulate_frames(20)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("Mend"))).override_failure_message(str(_t.lines)).is_true()
	assert_int(hurt.wounds_current).override_failure_message("nothing healed: %s" % [_t.lines]).is_greater(1)


func test_a_loss_keeps_the_speed_grant_spent_on_the_walk() -> void:
	GraphicsSettings.enforce_movement_limit = true
	await _table("S")
	var units := _shooter_and_line(2)
	var gunner: GameUnit = units[0]
	var line: GameUnit = units[1]
	SoloHarness.record_spell_mod(_t.main, gunner, "Great Musician", {"modifier": {"advance_in": 2, "rush_in": 2}, "duration": "once"})
	var h := CoreActivation.capture(_t.main, true)
	var m: ModelInstance = gunner.models[0]
	var from: Vector3 = m.node.global_position
	m.node.global_position += Vector3(8.0 * INCH, 0, 0)
	_t.main.solo_controller.last_move_paths = [{"model": m, "path": [from, m.node.global_position]}]
	gunner.unit_properties["moved_round"] = _t.main.opr_army_manager.current_round
	SoloHarness.spend_once_kind(_t.main, gunner, ["speed"])
	(line.models[0] as ModelInstance).is_alive = false
	_t.main.seed_tray_rng(5)
	var ran := await CoreActivation.run_ai(_t.main, gunner, {"unit": gunner, "moved": true, "action": AiDecision.Action.ADVANCE}, line, h)
	_t.main.solo_controller._core_node_ready().release(h)
	assert_bool(ran).override_failure_message(str(_t.lines)).is_true()
	_assert_losses_after_removal(line)


func test_instinctive_uses_the_nearest_survivor_for_aim_and_volley() -> void:
	await _table("S")
	var gunner := _t.unit("gf", 2, "Gunner", 1, 6, -12.0, 0.0, GUNS, ["Instinctive"])
	gunner.unit_properties["faction_folder"] = "goblin_reclaimers"
	var far := _t.unit("gf", 1, "Far", 2, 1, -7.0, 0.0)
	var line := _t.unit("gf", 1, "Line", FIGURES, 1, -1.0, 3.0)
	_spawned([gunner, far, line])
	(far.models[1] as ModelInstance).node.global_position.x = 6.0 * INCH
	_t.main.seed_tray_rng(5)
	var report := {"unit": gunner, "action": AiDecision.Action.HOLD, "moved": false}
	await SoloHarness.ai_shoot_through_core(_t.main, report, true, func(board: int) -> void:
		var before := CoreActivation.instinctive_check(_t.main.solo_controller, gunner, AiDecision.Action.HOLD,
			PackedStringArray([far.unit_id, line.unit_id]), board)
		assert_array(before.get("refused", {}).keys()).override_failure_message(str(before)).contains_exactly([line.unit_id])
		(far.models[0] as ModelInstance).is_alive = false)
	assert_int(_t.count("Line takes")).override_failure_message(str(_t.lines)).is_greater(0)
