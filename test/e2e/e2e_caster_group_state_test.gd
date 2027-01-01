extends GdUnitTestSuite
## Caster Group table state on the real table: an old save/rejoin without the field stores nothing and the core's
## ranked suggestion stands on the board as it is; a joined Hero without the rule never gets it.

const EPOCH := 246
const SAVE := "user://caster_group_locked_bearer_test.save"
const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}


var _t: SkirmishTable


func after_test() -> void:
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	if _t != null:
		_t.teardown()
	_t = null
	CasterGroupPick.finish(null)


func _place(m: ModelInstance, x_in: float, z_in := 0.0) -> void:
	m.node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)


func _gauntlet(seat: String, first_x := 0.0, second_x := 20.0,
		before_start := Callable(), after_start := Callable()) -> Array:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	_place(group.models[0], first_x)
	_place(group.models[1], second_x)
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 4.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.initialize_caster_points()
	if before_start.is_valid():
		before_start.call(group)
	assert_bool(await _t.start(group)).override_failure_message("the group's activation opens").is_true()
	if after_start.is_valid():
		after_start.call(group)
	SkirmishTable.next_dice(_t.main, [1])
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_t.main, group, SpellsRegistry.entry_for("gf", "robot_legions", "Gauss Bots"), [foe])
		done[0] = true
	run.call()
	var asked := 0
	while not done[0]:
		for n in _t.main.get_children():
			if n is InterferenceDialog and not n.is_queued_for_deletion():
				for c in n.get_children():
					if c is PromptCard and asked < 3:
						asked += 1
						(c as PromptCard).resolve(0)
		await _t.main.get_tree().process_frame
	await _t.end(group)
	_place(foe.models[0], 36.0)
	return [group, foe]


func _mount_for_save() -> void:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for m: ModelInstance in u.models:
			m.node.reparent(_t.main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")


func _loaded_unit(id: String) -> GameUnit:
	return _t.main.opr_army_manager.get_game_unit_by_id(id) as GameUnit


func test_a_real_save_and_load_keeps_the_locked_bearer() -> void:
	var pair := await _gauntlet("H")
	var group := pair[0] as GameUnit
	assert_int(group.caster_group_bearer()).override_failure_message("the cast die stored the bearer core used, slot 0").is_equal(0)
	_mount_for_save()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await _t.main.save_manager.load_game(SAVE)).is_equal(OK)
	var loaded := _loaded_unit(group.unit_id)
	assert_object(loaded).is_not_null()
	assert_int(loaded.caster_group_bearer()).override_failure_message(
		"the save and load keep slot 0 as the locked bearer, though slot 1 now reaches the moved foe").is_equal(0)


func test_a_late_guest_keeps_the_locked_bearer_and_sends_nothing() -> void:
	var pair := await _gauntlet("O")
	var group := pair[0] as GameUnit
	_mount_for_save()
	_t.main._sync_state_to_peer(2)
	var push: Dictionary = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "sync_game_state")[0]
	_t.net.wire.clear()
	_t.net.is_host = false
	await _t.main._rpc_sync_game_state(push["p"]["state"])
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m == "sync_unit_property" and f.p.a[1] == "caster_pick")
	assert_array(sent).override_failure_message("a restoring guest sends no bearer to the others: %s" % [sent]).is_empty()
	var loaded := _loaded_unit(group.unit_id)
	assert_object(loaded).is_not_null()
	assert_int(loaded.caster_group_bearer()).override_failure_message(
		"a late guest keeps slot 0 as the locked bearer, though slot 1 now reaches the moved foe").is_equal(0)

func _assert_pick_over_the_wire(group: GameUnit, expected: Array) -> void:
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m == "sync_unit_property" and f.p.a[0] == group.unit_id and f.p.a[1] == "caster_pick")
	assert_array(sent).override_failure_message("the table sent no caster lock: %s" % [sent]).has_size(1)
	assert_array(_t.net.replay_on_host(group, ["caster_pick"])).override_failure_message(
		"the other table never heard the lock").is_equal(["caster_pick"])
	assert_array(group.caster_group_pick()).override_failure_message(
		"both tables keep the locked bearer").is_equal(expected)


func test_a_parked_model_revived_after_start_does_not_take_the_lock() -> void:
	var pair := await _gauntlet("O", 0.0, 2.0,
		func(g: GameUnit) -> void: _t.main.radial_menu_controller._kill_loose_to_tray(g.models[0], g),
		func(g: GameUnit) -> void: _t.main.radial_menu_controller._revive_single_model(g.models[0], g))
	var group := pair[0] as GameUnit
	assert_array(group.caster_group_pick()).override_failure_message(
		"the revived model 1 does not steal the lock from captured model 2").is_equal([1, true])
	_assert_pick_over_the_wire(group, [1, true])


func test_removing_a_model_after_start_keeps_the_captured_bearer() -> void:
	var pair := await _gauntlet("O", 20.0, 2.0, Callable(),
		func(g: GameUnit) -> void: _t.main.radial_menu_controller._kill_loose_to_tray(g.models[0], g))
	var group := pair[0] as GameUnit
	assert_array(group.caster_group_pick()).override_failure_message(
		"the core's slot 1 names captured model 2, not a missing second survivor").is_equal([1, true])
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("core named no caster"))).override_failure_message(
		"a captured bearer raises no missing-caster warning: %s" % [str(_t.lines)]).is_false()
	_assert_pick_over_the_wire(group, [1, true])


func test_a_guest_disconnect_after_the_die_keeps_the_lock_on_both_tables() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(EPOCH)
	_t.net.is_host = false
	var group := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	_place(group.models[0], 0.0)
	_place(group.models[1], 2.0)
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 4.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.initialize_caster_points()
	assert_bool(await _t.start(group)).is_true()
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main, false)
	assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
	SkirmishTable.seed_every_throw(_t.main)
	var saw := [false]
	_t.main.dice_roller_control.roll_finnished.connect(func(_total: int) -> void:
		saw[0] = _t.net.wire.any(func(f: Dictionary) -> bool:
			return f.t == "rpc" and f.p.m == "sync_dice_roll")
		(func() -> void:
			await _t.main.get_tree().process_frame
			_t.net.active = false
		).call(), CONNECT_ONE_SHOT)
	var done := [false]
	(func() -> void:
		await SoloHarness.cast(_t.main, group, SpellsRegistry.entry_for("gf", "robot_legions", "Gauss Bots"), [foe])
		done[0] = true
	).call()
	var asked := 0
	var frames := 0
	while not done[0] and frames < 1200:
		for n in _t.main.get_children():
			if n is InterferenceDialog and not n.is_queued_for_deletion():
				for c in n.get_children():
					if c is PromptCard and asked < 3:
						asked += 1
						(c as PromptCard).resolve(0)
		await _t.main.get_tree().process_frame
		frames += 1
	assert_bool(done[0]).override_failure_message("the cast did not finish: %s" % [str(_t.lines)]).is_true()
	assert_bool(saw[0]).override_failure_message("the die never reached the other table").is_true()
	assert_array(group.caster_group_pick()).override_failure_message(
		"the casting table keeps the bearer").is_equal([0, true])
	_assert_pick_over_the_wire(group, [0, true])
	var host: Dictionary = JSON.parse_string(JSON.stringify(_t.main.save_manager.serialize_game_state()))
	var row: Dictionary = (host.game_units as Array).filter(func(r: Dictionary) -> bool:
		return str(r.unit_id) == group.unit_id)[0]
	group.unit_properties.erase("caster_pick")
	_t.net.is_host = false
	group.unit_properties = GameUnit.from_dict(row).unit_properties
	assert_array(group.caster_group_pick()).override_failure_message(
		"the returning guest keeps the host's bearer").is_equal([0, true])


func test_an_older_recorded_epoch_names_no_caster_on_the_card() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH - 1)
	var group := _t.unit("gf", 1, "Cult", 3, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	group.unit_properties.erase("caster_pick")
	_t.main.save_manager._deserialize_game_state({"current_round": 1, "game_phase": OPRArmyManager.GamePhase.PLAYING,
		"rules_automation": RulesAutomation.Level.AUTOMATIC})
	assert_bool(group.unit_properties.has("caster_pick")).override_failure_message(
		"below epoch 246 the old recorded reading stays").is_false()
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"below epoch 246 the card names no caster").is_equal("")
	assert_int(CasterGroupPick.shown_model(group)).override_failure_message(
		"below epoch 246 no caster is shown").is_equal(-1)
