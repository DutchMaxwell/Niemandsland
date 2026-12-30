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


func _place(m: ModelInstance, x_in: float, z_in := 0.0) -> void:
	m.node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)


func _gauntlet(seat: String) -> Array:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	_place(group.models[0], 0.0)
	_place(group.models[1], 20.0)
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 4.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.initialize_caster_points()
	assert_bool(await _t.start(group)).override_failure_message("the group's activation opens").is_true()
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