extends GdUnitTestSuite
## Caster Group caster on the table: no default is ever stored, sent or logged; the card shows the core's suggested
## bearer on the board as it is and the owner may preview, cancel and choose while unlocked; the first cast die locks
## the bearer for the rest of the game, and the same token pool follows the designation.
## Real: the main scene, the card buttons, a real click on a model through the table input, the table's cast and the
## core's target revalidation.

const EPOCH := 246
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SAVE := "user://caster_group_choice_midcast_test.save"
const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")

var _t: SkirmishTable
var _seen_titles: Array = []


func after_test() -> void:
	GraphicsSettings.combat_stage_hold_s = 2.5
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	if _t != null:
		_t.teardown()
	_t = null
	CasterGroupPick.finish(null)


func _place(model: ModelInstance, x_in: float, z_in := 0.0) -> void:
	model.node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)


func _select(group: GameUnit) -> void:
	_t.main.object_manager.select_objects([group.models[0].node])


func _look() -> void:
	await _t.runner.simulate_frames(1)


func _spell(name: String) -> Dictionary:
	return SpellsRegistry.entry_for("gf", "robot_legions", name)


func _deploy() -> void:
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await _t.main.get_tree().process_frame


func _cult(three := true) -> GameUnit:
	var group := _t.unit("gf", 1, "Cult", 3 if three else 2, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(group.models[0], 0.0)
	_place(group.models[1], 10.0)
	if three:
		_place(group.models[2], 4.0, 2.0)
	_t.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.initialize_caster_points()
	return group


## J: any open or starting activation refuses a caster change with the exact words the card shows.
func test_an_open_or_starting_activation_refuses_a_caster_change_with_the_exact_words() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	var other := _t.unit("gf", 1, "Other", 2, 1, 40.0, 0.0, {}, ["Caster Group"])
	_place(other.models[0], 40.0)
	_place(other.models[1], 50.0)
	other.unit_properties["faction_folder"] = "robot_legions"
	other.initialize_caster_points()
	await _deploy()
	assert_bool(group.unit_properties.has("caster_pick")).override_failure_message(
		"no caster is stored before the activation").is_false()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	assert_bool(await _t.start(group)).override_failure_message(
		"the activation starts").is_true()
	assert_bool(CoreActivation.session_open(group.unit_id)).override_failure_message(
		"the core session is open").is_true()
	assert_str(CasterGroupPick.refusal(_t.main, other)).override_failure_message(
		"another unit's open activation refuses the change with the exact words").is_equal(
			"Finish the open activation first.")
	assert_str(CasterGroupPick.refusal(_t.main, group)).override_failure_message(
		"the acting unit's open activation refuses the change too").is_equal(
			"Finish the open activation first.")
	var mark: Array = CoreActivation.begin_start_mark(_t.main, other)
	assert_bool(mark.is_empty()).override_failure_message("the start mark is taken").is_false()
	assert_str(CasterGroupPick.refusal(_t.main, other)).override_failure_message(
		"a starting activation refuses the change with the exact words").is_equal(
			"Finish the open activation first.")
	assert_bool(CoreActivation.finish_start_mark(_t.main, other, mark)).is_true()


## The open pick is only a preview: the card line, actions, refusal, rings and Esc work without the dock card, and
## only Set caster writes the durable choice and logs it.
func test_the_open_pick_previews_and_writes_only_on_confirm() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	assert_str(CasterGroupPick.refusal(_t.main, group)).override_failure_message(
		"an idle owned group may change its caster").is_equal("")
	assert_array(CasterGroupPick.actions(_t.main, group)).is_equal([["Change caster", "caster_pick"]])
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).override_failure_message(
		"begin opens the pick").is_true()
	assert_int(CasterGroupPick._rings.size()).override_failure_message(
		"one ring per living model").is_equal(3)
	assert_array(CasterGroupPick.actions(_t.main, group)).override_failure_message(
		"no Set caster before a model is picked").is_equal([["Cancel", "caster_cancel"]])
	CasterGroupPick.preview_model = 2
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"the preview names the model, not the suggestion").is_equal("Caster: model 3 (preview)")
	assert_array(CasterGroupPick.actions(_t.main, group)).override_failure_message(
		"a preview offers Set caster and Cancel").is_equal([["Set caster", "caster_confirm"], ["Cancel", "caster_cancel"]])
	assert_bool(group.unit_properties.has("caster_pick")).override_failure_message(
		"a preview writes nothing").is_false()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	assert_bool(CasterGroupPick.input(_t.main, esc)).override_failure_message("Esc cancels the open pick").is_true()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"Esc closes the pick").is_true()
	assert_int(CasterGroupPick._rings.size()).override_failure_message("Esc clears the rings").is_equal(0)
	assert_bool(group.unit_properties.has("caster_pick")).is_false()
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 2
	CasterGroupPick.confirm(_t.main)
	assert_array(group.caster_group_pick()).override_failure_message(
		"confirm stores the durable choice").is_equal([2, false])
	assert_bool(CasterGroupPick.picking == null).override_failure_message("confirm closes the pick").is_true()
	assert_int(CasterGroupPick._rings.size()).override_failure_message("confirm clears the rings").is_equal(0)
	assert_bool(_t.lines.any(func(l: String) -> bool:
		return l.contains("Caster Group") and l.contains("model 3") and l.contains("is the caster"))).override_failure_message(
			"confirm logs the chosen bearer: %s" % [_t.lines]).is_true()
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 1
	CasterGroupPick.finish(null)
	assert_bool(CasterGroupPick.picking == null).override_failure_message("reset clears the open pick").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message("reset clears the preview").is_equal(-1)
	assert_bool(CasterGroupPick._rings.is_empty()).override_failure_message("reset clears any rings").is_true()


## A computer group's walk and cast through the AI body's seams: the board is captured before the move (main.gd's
## `_solo_core_ai_h`), the group walks `walk_in` inches toward the foe (at x = 0), its card is shown on the walked
## board (`present_unit`, which asks the core on that board), then the body's cast slot runs with `dangerous` dice
## owed. Returns the core's own cast line naming the model it cast from.
func _ai_walk_and_cast(group: GameUnit, foe: GameUnit, walk_in: float, dangerous := 0, seed := 0,
		card_needle := "") -> String:
	var spell := _spell("Triangulation Bots")
	group.casts_current = maxi(group.casts_current, int(spell["threshold"]))
	_t.main.seed_tray_rng(seed)
	var h := CoreActivation.capture(_t.main, true)
	group.spend_caster_points(int(spell["threshold"]))
	for m in group.models:
		(m as ModelInstance).node.global_position.x -= walk_in * INCH
	group.unit_properties["moved_round"] = _t.main.opr_army_manager.current_round
	var cast := {"caster": group, "caster_unit": group, "name": str(spell["name"]), "spell": spell,
		"targets": [foe], "boost": 0, "interference": 0, "base_target": 4, "threshold": int(spell["threshold"]),
		"owner_label": "AI (Computer Cult)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.RUSH, "moved": true, "casts": [cast]}
	if dangerous > 0:
		report["dangerous_dice"] = dangerous
	if not card_needle.is_empty():
		assert_bool(_t.card_shows(group, card_needle)).override_failure_message(
			"the card on the walked board names %s" % card_needle).is_true()
	_t.main._solo_spell_tokens_active.clear()
	_t.main._solo_core_ai_h = h
	_t.main._solo_act_flags = _t.main._solo_unit_flags()
	var takes: bool = CoreActivation.takes_ai_activation(_t.main, group, report)
	assert_bool(takes).override_failure_message("the core takes the computer's cast activation").is_true()
	if dangerous > 0:
		report["core_dangerous"] = dangerous
	await _t.main._solo_ai_casts(group, report, takes)
	await _t.main._solo_ai_core_call(group, report, null, [])
	SoloHarness.release_ai_board(_t.main, h)
	await _t.main.get_tree().process_frame
	var lines: Array = _t.lines.filter(func(l: String) -> bool:
		return l.begins_with("Caster Group: model ") and l.ends_with(" is the caster for the rest of the game."))
	assert_int(lines.size()).override_failure_message("the core's cast line: %s" % [str(_t.lines)]).is_equal(1)
	return str(lines[0])


## Record, replay, same transcript: the joined caster line names the caster the core used and the replay casts from
## the same model and writes the same line.
func _seed_with_faces(faces: Array) -> int:
	for s in range(1, 100000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		var ok := true
		for f in faces:
			if rng.randi_range(1, 6) != int(f):
				ok = false
				break
		if ok:
			return s
	return 0


func _paint_dangerous(main: Node, x0_in: float, x1_in: float) -> Dictionary:
	var o: Node3D = main.terrain_overlay
	if o == null:
		return {}
	var saved := {}
	var a: Vector2i = o.world_to_cell(Vector3(x0_in * INCH, 0.0, -1.0 * INCH))
	var b: Vector2i = o.world_to_cell(Vector3(x1_in * INCH, 0.0, 2.0 * INCH))
	for cx in range(mini(a.x, b.x), maxi(a.x, b.x) + 1):
		for cz in range(mini(a.y, b.y), maxi(a.y, b.y) + 1):
			var key := Vector2i(cx, cz)
			saved[key] = {"had": o.grid_cells.has(key), "value": int(o.grid_cells.get(key, 0))}
			o.grid_cells[key] = o.TerrainType.DANGEROUS
	return saved


func _unpaint_dangerous(main: Node, saved: Dictionary) -> void:
	var o: Node3D = main.terrain_overlay
	if o == null:
		return
	for key in saved:
		var row: Dictionary = saved[key]
		if bool(row["had"]):
			o.grid_cells[key] = int(row["value"])
		else:
			o.grid_cells.erase(key)


func test_the_successor_after_dangerous_terrain_locks_on_a_failed_cast() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 2, "Computer Cult", 2, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(group.models[0], 8.0)
	_place(group.models[1], 5.0)
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 0.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.unit_properties["caster_pick"] = [0, false]
	group.initialize_caster_points()
	var painted := _paint_dangerous(_t.main, 0.0, 10.0)
	var seed := _seed_with_faces([1, 6, 1])
	assert_int(seed).override_failure_message("no seed gives the dangerous loss and a failed cast").is_greater(0)
	await _ai_walk_and_cast(group, foe, 4.0, 2, seed)
	_unpaint_dangerous(_t.main, painted)
	assert_int(group.get_alive_count()).override_failure_message(
		"the Dangerous test killed the designated model: %s" % [str(_t.lines)]).is_equal(1)
	assert_array(group.caster_group_pick()).override_failure_message(
		"the failed cast after the fall locks the surviving model, not the dead designated one").is_equal([1, true])
	var saved := GameUnit.from_dict(JSON.parse_string(JSON.stringify(group.to_dict())))
	assert_array(saved.caster_group_pick()).override_failure_message(
		"the save keeps the survivor's lock").is_equal([1, true])


func test_a_human_dangerous_loss_before_the_cast_locks_the_survivor_and_a_revived_model_stays_free() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 1, "Cult", 3, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	_place(group.models[0], 8.0)
	_place(group.models[1], 5.0)
	_place(group.models[2], 2.0)
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 10.0, 0.0, BLADE)
	var second_foe := _t.unit("gf", 2, "Second foe", 1, 12, -4.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.unit_properties["caster_pick"] = [2, false]
	group.initialize_caster_points()
	var painted := _paint_dangerous(_t.main, 0.0, 10.0)
	assert_bool(await _t.start(group)).is_true()
	await _t.walk(group, -4.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 6, 6, 1])).override_failure_message("no seed gives the dangerous loss and a failed cast").is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, group)).override_failure_message(
		"the Dangerous test leaves a survivor").is_true()
	assert_int(group.get_alive_count()).override_failure_message(
		"the Dangerous test killed the designated model: %s" % [str(_t.lines)]).is_equal(2)
	var alive_indices: Array = group.get_alive_models().map(func(m: ModelInstance) -> int: return int(m.model_index))
	assert_array(alive_indices).override_failure_message(
		"the Dangerous test killed the designated bearer, model 3: %s" % [str(_t.lines)]).is_equal([0, 1])
	assert_array(_t.main._solo_caster_nodes(group)).override_failure_message(
		"the ring sits on the first survivor after the bearer falls").is_equal([(group.models[0] as ModelInstance).node])
	var candidates: Array = _t.main.solo_controller.spell_candidates(group, _spell("Gauss Bots"), 1, 2)
	assert_bool(candidates.has(foe)).override_failure_message(
		"the first survivor reaches the foe beside him").is_true()
	assert_bool(candidates.has(second_foe)).override_failure_message(
		"the second survivor's foe is not a candidate once the first survivor casts").is_false()
	var done := [false]
	(func() -> void:
		await SoloHarness.cast(_t.main, group, _spell("Gauss Bots"), [foe])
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
	_unpaint_dangerous(_t.main, painted)
	assert_int(group.get_alive_count()).override_failure_message(
		"the Dangerous test killed the designated model: %s" % [str(_t.lines)]).is_equal(2)
	assert_array(group.caster_group_pick()).override_failure_message(
		"the failed cast after the fall locks surviving model 1, not the dead designated model 3").is_equal([0, true])
	_t.main.radial_menu_controller._revive_single_model(group.models[2], group)
	assert_bool(group.models[2].is_alive).override_failure_message("model 3 is back on the table").is_true()
	assert_array(group.caster_group_pick()).override_failure_message(
		"model 3 brought back after the lock stays free").is_equal([0, true])
	await _t.end(group)


func _assert_pick_over_the_wire(group: GameUnit, expected: Array) -> void:
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m == "sync_unit_property" and f.p.a[0] == group.unit_id and f.p.a[1] == "caster_pick")
	assert_array(sent).override_failure_message("the table sent no caster lock: %s" % [sent]).has_size(1)
	assert_array(_t.net.replay_on_host(group, ["caster_pick"])).override_failure_message(
		"the other table never heard the lock").is_equal(["caster_pick"])
	assert_array(group.caster_group_pick()).override_failure_message(
		"both tables keep the locked bearer").is_equal(expected)


func test_a_revived_parked_model_does_not_take_the_lock_after_a_passed_terrain_test() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	_place(group.models[0], 0.0)
	_place(group.models[1], 2.0)
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 4.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.unit_properties["caster_pick"] = [0, false]
	group.initialize_caster_points()
	var painted := _paint_dangerous(_t.main, 2.0, 2.0)
	_t.main.radial_menu_controller._kill_loose_to_tray(group.models[0], group)
	assert_bool(await _t.start(group)).is_true()
	_t.main.radial_menu_controller._revive_single_model(group.models[0], group)
	assert_bool(group.models[0].is_alive).override_failure_message("model 1 is back on the table").is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1])).override_failure_message("no seed gives a passed test and a failed cast").is_true()
	var done := [false]
	(func() -> void:
		await SoloHarness.cast(_t.main, group, _spell("Gauss Bots"), [foe])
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
	_unpaint_dangerous(_t.main, painted)
	assert_int(group.get_alive_count()).override_failure_message(
		"the passed Dangerous test killed nobody: %s" % [str(_t.lines)]).is_equal(2)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("Caster Group: model 2 of Cult is the caster for the rest of the game."))) \
		.override_failure_message("the core named model 2: %s" % [str(_t.lines)]).is_true()
	_assert_pick_over_the_wire(group, [1, true])
	await _t.end(group)


func test_a_standalone_computer_cast_without_an_opening_board_locks_the_picked_caster() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 2, "Computer Cult", 3, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(group.models[0], 8.0)
	_place(group.models[1], 5.0)
	_place(group.models[2], 2.0)
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 0.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.unit_properties["caster_pick"] = [2, false]
	group.initialize_caster_points()
	var spell := _spell("Triangulation Bots")
	var threshold := int(spell["threshold"])
	group.casts_current = maxi(group.casts_current, threshold)
	group.spend_caster_points(threshold)
	var cast := {"caster": group, "caster_unit": group, "name": str(spell["name"]), "spell": spell,
		"targets": [foe], "boost": 0, "interference": 0, "base_target": 4, "threshold": threshold,
		"owner_label": "AI (Computer Cult)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.RUSH, "moved": false, "casts": [cast]}
	_t.main.seed_tray_rng(0)
	_t.main._solo_spell_tokens_active.clear()
	_t.main._solo_core_ai_h = 0
	_t.main._solo_act_flags = _t.main._solo_unit_flags()
	var took: bool = await CoreActivation.run_casts(_t.main, group, report)
	assert_bool(took).override_failure_message("the standalone cast resolves through the core").is_true()
	assert_array(group.caster_group_pick()).override_failure_message(
		"a standalone cast with no opening board still locks the pick on its die").is_equal([2, true])

func _cast_dict(caster: GameUnit, host: GameUnit, spell: Dictionary, foe: GameUnit) -> Dictionary:
	var threshold := int(spell["threshold"])
	return {"caster": caster, "caster_unit": host, "name": str(spell["name"]), "spell": spell,
		"targets": [foe], "boost": 0, "interference": 0, "base_target": 4, "threshold": threshold,
		"owner_label": "AI (Computer Cult)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}


## The reader's case: a Caster Group of one one-wound model with a joined Caster Hero of Tough(3) casts both in one core
## call after a Dangerous test; the group's model falls, its cast is skipped and the Hero's die is the only cast die.
## Control: the group survives and casts first, locking its bearer.
func _run_group_and_hero(faces: Array) -> Dictionary:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 2, "Computer Cult", 1, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(group.models[0], 8.0)
	var hero := _t.unit("gf", 2, "Seer", 1, 3, 0.0, 0.0, {}, ["Hero", "Caster(3)"])
	_place(hero.models[0], 6.0)
	EquipmentDistributor.attach_hero_to_unit(hero, group)
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 0.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	hero.unit_properties["faction_folder"] = "robot_legions"
	group.unit_properties["caster_pick"] = [0, false]
	group.initialize_caster_points()
	hero.initialize_caster_points()
	var spell := _spell("Triangulation Bots")
	var threshold := int(spell["threshold"])
	group.casts_current = maxi(group.casts_current, threshold)
	hero.casts_current = maxi(hero.casts_current, threshold)
	var painted := _paint_dangerous(_t.main, 0.0, 10.0)
	var seed := _seed_with_faces(faces)
	assert_int(seed).override_failure_message("no seed gives the requested dice %s" % [str(faces)]).is_greater(0)
	var h := CoreActivation.capture(_t.main, true)
	group.spend_caster_points(threshold)
	hero.spend_caster_points(threshold)
	for u: GameUnit in [group, hero]:
		for m in u.models:
			(m as ModelInstance).node.global_position.x -= 4.0 * INCH
	group.unit_properties["moved_round"] = _t.main.opr_army_manager.current_round
	var report := {"action": AiDecision.Action.RUSH, "moved": true, "dangerous_dice": 4,
		"casts": [_cast_dict(group, group, spell, foe), _cast_dict(hero, group, spell, foe)]}
	_t.main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	_t.main.seed_tray_rng(seed)
	_t.main._solo_spell_tokens_active.clear()
	_t.main._solo_core_ai_h = h
	_t.main._solo_act_flags = _t.main._solo_unit_flags()
	var takes: bool = CoreActivation.takes_ai_activation(_t.main, group, report)
	assert_bool(takes).override_failure_message("the core takes the cast activation").is_true()
	report["core_dangerous"] = 4
	await _t.main._solo_ai_casts(group, report, takes)
	await _t.main._solo_ai_core_call(group, report, null, [])
	SoloHarness.release_ai_board(_t.main, h)
	_unpaint_dangerous(_t.main, painted)
	await _t.main.get_tree().process_frame
	return {"group": group, "hero": hero, "headline": str(_t.main.combat_stage._headline)}


func test_a_joined_hero_casts_when_the_group_falls_in_the_same_core_call() -> void:
	var out := await _run_group_and_hero([1, 6, 6, 6, 6])
	var group := out["group"] as GameUnit
	var hero := out["hero"] as GameUnit
	assert_int(group.get_alive_count()).override_failure_message(
		"the Dangerous test killed the group's last model: %s" % [str(_t.lines)]).is_equal(0)
	assert_int(hero.get_alive_count()).override_failure_message("the joined Hero lives").is_equal(1)
	assert_str(out["headline"]).override_failure_message(
		"the Cast card names the Hero: %s" % [str(_t.lines)]).is_equal("Seer (with Computer Cult) casts Triangulation Bots")
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("core named no caster"))).override_failure_message(
		"the fallen group's rule raises no warning: %s" % [str(_t.lines)]).is_false()
	assert_array(group.caster_group_pick()).override_failure_message(
		"the group stays unlocked when only the Hero cast").is_equal([0, false])


func test_the_group_casts_first_and_locks_when_it_lives() -> void:
	var out := await _run_group_and_hero([6, 6, 6, 6, 6, 6])
	var group := out["group"] as GameUnit
	assert_int(group.get_alive_count()).override_failure_message(
		"the group survives all sixes: %s" % [str(_t.lines)]).is_equal(1)
	assert_str(out["headline"]).override_failure_message(
		"the second Cast card names the Hero: %s" % [str(_t.lines)]).is_equal("Seer (with Computer Cult) casts Triangulation Bots")
	var first := -1
	var second := -1
	for i in _t.lines.size():
		var line := str(_t.lines[i])
		if first < 0 and line.contains("Computer Cult casts Triangulation Bots"):
			first = i
		if second < 0 and line.contains("Seer") and line.contains("casts Triangulation Bots"):
			second = i
	assert_int(first).override_failure_message("the group's own cast line comes first: %s" % [str(_t.lines)]).is_greater(-1)
	assert_int(second).override_failure_message("the Hero's cast line follows: %s" % [str(_t.lines)]).is_greater(first)
	assert_array(group.caster_group_pick()).override_failure_message(
		"the group's own first cast die locks its bearer").is_equal([0, true])


func _card_texts(n: Node) -> Array:
	var out: Array = []
	if n is Label:
		out.append((n as Label).text)
	elif n is Button:
		out.append((n as Button).text)
	for c in n.get_children():
		out.append_array(_card_texts(c))
	return out


func _interference_cards() -> Array:
	var out: Array = []
	for n in _t.main.get_children():
		if n is InterferenceDialog:
			for c in n.get_children():
				if c is PromptCard:
					out.append(c)
	return out


func _drive_core(main: Node, unit: GameUnit, report: Dictionary, takes: bool, done: Array) -> void:
	await main._solo_ai_casts(unit, report, takes)
	await main._solo_ai_core_call(unit, report, null, [])
	done[0] = true


## The reader's case: the group's Surprise Attack kills its only target before the casts; the group's cast fizzles with
## its own caster named and the joined Hero's cast follows in the same core call. With `interfere` the foe's question
## about the Hero's cast opens first and waits for its answer.
func _run_surprise_group_and_hero(interfere: bool) -> Dictionary:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 2, "Computer Cult", 1, 1, 0.0, 0.0, {}, ["Caster Group", "Surprise Attack(1)"])
	_place(group.models[0], 8.0)
	var hero := _t.unit("gf", 2, "Seer", 1, 3, 0.0, 0.0, {}, ["Hero", "Caster(3)"])
	_place(hero.models[0], 6.0)
	EquipmentDistributor.attach_hero_to_unit(hero, group)
	var foe := _t.unit("gf", 1, "Foe", 1, 1, 0.0, 0.0, BLADE)
	_place(foe.models[0], 4.0)
	var ally := _t.unit("gf", 2, "Ally", 1, 1, 0.0, 0.0, BLADE)
	_place(ally.models[0], -4.0)
	var battery := _t.unit("gf", 1, "Battery", 1, 1, 0.0, 0.0, BLADE, ["Caster(1)"])
	_place(battery.models[0], 21.0)
	for u: GameUnit in [group, hero, ally, battery]:
		u.unit_properties["faction_folder"] = "alien_hives"
	group.unit_properties["caster_pick"] = [0, false]
	group.initialize_caster_points()
	hero.initialize_caster_points()
	battery.casts_current = 1
	var group_spell := SpellsRegistry.entry_for("gf", "alien_hives", "Hive Shriek")
	var hero_spell := SpellsRegistry.entry_for("gf", "alien_hives", "Terror Seeker")
	var threshold := int(group_spell["threshold"])
	group.casts_current = maxi(group.casts_current, threshold)
	hero.casts_current = maxi(hero.casts_current, int(hero_spell["threshold"]))
	var seed := _seed_with_faces([6, 1, 6])
	assert_int(seed).override_failure_message("no seed gives the requested dice [6, 1, 6]").is_greater(0)
	var h := CoreActivation.capture(_t.main, true)
	group.spend_caster_points(threshold)
	hero.spend_caster_points(int(hero_spell["threshold"]))
	var group_cast := _cast_dict(group, group, group_spell, foe)
	var hero_cast := {"caster": hero, "caster_unit": group, "name": str(hero_spell["name"]), "spell": hero_spell,
		"targets": [ally], "boost": 0, "interference": 0, "base_target": 4, "threshold": int(hero_spell["threshold"]),
		"owner_label": "AI (Computer Cult)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	if interfere:
		var pool: Array = _t.main.solo_controller._aura_casters(1, group, null)
		assert_array(pool).override_failure_message("the foe's spell token pool is empty").has_size(1)
		hero_cast["interference_open"] = true
		hero_cast["pools"] = [[1, pool]]
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "core_surprise": true,
		"casts": [group_cast, hero_cast]}
	_t.main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	_t.main.seed_tray_rng(seed)
	_t.main._solo_spell_tokens_active.clear()
	_t.main._solo_core_ai_h = h
	_t.main._solo_act_flags = _t.main._solo_unit_flags()
	var takes: bool = CoreActivation.takes_ai_activation(_t.main, group, report)
	assert_bool(takes).override_failure_message("the core takes the Surprise Attack activation").is_true()
	var shown: Array = []
	var done := [false]
	_drive_core(_t.main, group, report, takes, done)
	var frames := 0
	var answered := {}
	while not done[0] and frames < 1200:
		for card in _interference_cards():
			var id := (card as PromptCard).get_instance_id()
			if answered.has(id):
				continue
			answered[id] = true
			shown.append(_card_texts(card))
			(card as PromptCard).resolve(0)
		await _t.main.get_tree().process_frame
		frames += 1
	assert_bool(done[0]).override_failure_message("the core call did not finish (frames %d): %s" % [frames, str(_t.lines)]).is_true()
	SoloHarness.release_ai_board(_t.main, h)
	await _t.main.get_tree().process_frame
	var phases: Array = (_t.main.combat_stage._phases as Array).map(func(p: Dictionary) -> String: return str(p["title"]))
	return {"group": group, "hero": hero, "foe": foe, "headline": str(_t.main.combat_stage._headline),
		"phases": phases, "shown": shown}


func _first_line(needle: String) -> int:
	for i in _t.lines.size():
		if str(_t.lines[i]).contains(needle):
			return i
	return -1


func _assert_surprise_lines() -> void:
	var fizzle := _first_line("Computer Cult's Hive Shriek fizzles")
	var announce := _first_line("casts Terror Seeker at Ally")
	var result := _first_line("Terror Seeker: cast roll 6 vs 4+ — SUCCESS")
	var effect := _first_line("Terror Seeker on Ally is ACTIVE")
	assert_int(fizzle).override_failure_message("the group's cast fizzles under its own name: %s" % [str(_t.lines)]).is_greater(-1)
	assert_int(announce).override_failure_message("the Hero's announcement follows: %s" % [str(_t.lines)]).is_greater(fizzle)
	assert_int(result).override_failure_message("the Hero's cast roll follows: %s" % [str(_t.lines)]).is_greater(announce)
	assert_int(effect).override_failure_message("the Hero's buff lands last: %s" % [str(_t.lines)]).is_greater(result)
	for l in _t.lines:
		var line := str(l)
		assert_bool(line.contains("Cast line has no caster") or line.contains("Cast line names a caster outside the plan")).override_failure_message(
			"no caster-key fault line: %s" % [str(_t.lines)]).is_false()


func test_the_groups_surprise_kill_fizzles_only_the_groups_cast_and_the_hero_casts() -> void:
	var out := await _run_surprise_group_and_hero(false)
	assert_int((out["foe"] as GameUnit).get_alive_count()).override_failure_message(
		"the burst killed the group's only target: %s" % [str(_t.lines)]).is_equal(0)
	assert_str(out["headline"]).override_failure_message(
		"the last Cast card names the Hero: %s" % [str(_t.lines)]).is_equal("Seer (with Computer Cult) casts Terror Seeker")
	assert_array(out["phases"]).override_failure_message(
		"the Hero's cast has announcement, cast roll and effect phases: %s" % [str(_t.lines)]).is_equal(["Cast", "Cast roll", "Effect"])
	_assert_surprise_lines()
	assert_array((out["group"] as GameUnit).caster_group_pick()).override_failure_message(
		"the group's fizzle locks nothing").is_equal([0, false])
	assert_array(out["shown"]).override_failure_message("no interference question opens for a closed cast").is_empty()


func test_the_foes_interference_question_opens_before_the_hero_cast() -> void:
	var out := await _run_surprise_group_and_hero(true)
	assert_str(out["headline"]).override_failure_message(
		"the last Cast card names the Hero: %s" % [str(_t.lines)]).is_equal("Seer (with Computer Cult) casts Terror Seeker")
	assert_array(out["phases"]).override_failure_message(
		"the Hero's cast has announcement, cast roll and effect phases: %s" % [str(_t.lines)]).is_equal(["Cast", "Cast roll", "Effect"])
	_assert_surprise_lines()
	var cards: Array = out["shown"]
	assert_int(cards.size()).override_failure_message(
		"the foe's interference question opens once: %s" % [str(cards)]).is_equal(1)
	if cards.is_empty():
		return
	var joined := " | ".join((cards[0] as Array).map(func(x: Variant) -> String: return str(x)))
	assert_bool(joined.contains("Seer (with Computer Cult) is casting Terror Seeker at Ally.")).override_failure_message(
		"the question names the Hero and its target: %s" % [joined]).is_true()


## A locked caster cannot enter the preview at all.
func test_a_locked_caster_cannot_be_put_into_the_preview() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	group.unit_properties["caster_pick"] = [1, true]
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"a locked group never opens the pick").is_true()
	assert_bool(_t.toast_shows("Cult's caster is locked by its first cast")).override_failure_message(
		"the lock refusal names the exact words: %s" % _t.toast_text()).is_true()


## Deselecting or selecting another unit closes the pick.
func test_a_selection_change_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	var other := _t.unit("gf", 1, "Other", 2, 1, 40.0, 0.0, {}, ["Caster Group"])
	_place(other.models[0], 40.0)
	_place(other.models[1], 50.0)
	other.unit_properties["faction_folder"] = "robot_legions"
	other.initialize_caster_points()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.main.object_manager.deselect_all()
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"deselecting closes the pick").is_true()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.main.object_manager.select_objects([other.models[0].node])
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"selecting another unit closes the pick").is_true()


## A table that stops naming a caster closes the pick.
func test_a_rule_change_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.main._apply_rules_state(RulesAutomation.Level.MANUAL, [], "")
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"a Manual table closes the pick").is_true()


## A seat that stops owning the unit closes the pick.
func test_a_seat_change_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.net.take_seat(2)
	_t.main._on_slot_table_synced()
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"a unit no longer mine closes the pick").is_true()


## The first cast die locks the bearer and closes an open pick without writing a preview.
func test_the_first_cast_lock_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 2
	assert_bool(CasterGroupPick.picking == group).is_true()
	var cx := CoreActivation.cast_context(_t.main, {"casts": [{"caster": group, "name": "Bolt",
		"spell": {"effect": {"kind": "buff"}}, "targets": []}]})
	cx["cur"] = {"idx": 0, "seal": 0, "caster": 1}
	CoreActivation._cast_thrown(_t.main, cx, {"target": 4}, [4], true)
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"the first cast lock closes the pick").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message(
		"the preview is cleared").is_equal(-1)
	assert_bool(CasterGroupPick._rings.is_empty()).override_failure_message(
		"the rings are freed").is_true()
	assert_array(group.caster_group_pick()).override_failure_message(
		"the preview was not written over the lock").is_equal([1, true])


## Removing the picked unit closes the pick.
func test_deleting_the_picked_unit_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.main.radial_menu_controller._delete_unit({"game_unit": group})
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"deleting the picked unit closes the pick").is_true()
	assert_int(CasterGroupPick.preview_model).is_equal(-1)


## Sort Table closes the pick.
func test_sort_table_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.main._do_sort_table()
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"Sort Table closes the pick").is_true()


## Sort Table before the next look: an immediate confirm writes nothing on the reset unit.
func test_confirm_right_after_sort_table_writes_nothing() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 2
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.main._do_sort_table()
	CasterGroupPick.confirm(_t.main)
	assert_bool(group.unit_properties.has("caster_pick")).override_failure_message(
		"Sort Table drops the open answer before the next look").is_false()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"the confirmation ends the preview").is_true()
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("is the caster"))).override_failure_message(
		"no caster line is logged: %s" % [_t.lines]).is_false()


## A guest table whose host paused or whose room ended takes no confirmation, even before the next look.
func test_confirm_is_refused_when_the_host_is_gone(how: String, test_parameters := [["host_pauses"], ["server_gone"]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_t.main.network_manager.is_host = false
	_t.main.network_manager.table_number.take_over(["room", 1])
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).override_failure_message("the pick opens on the guest table").is_true()
	CasterGroupPick.preview_model = 2
	if how == "host_pauses":
		ReplacedTable.host_pauses(_t.main)
	else:
		ReplacedTable.server_gone(_t.main)
	CasterGroupPick.confirm(_t.main)
	assert_bool(group.unit_properties.has("caster_pick")).override_failure_message(
		"no caster is written on a table that is only to look at").is_false()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"the confirmation ends the preview on a closed table").is_true()
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("is the caster"))).override_failure_message(
		"no caster line is logged: %s" % [_t.lines]).is_false()


## A fallen model under the preview clears only the mark; the choice stays open while two models live.
func test_a_fallen_preview_model_clears_only_the_mark() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 2
	var fallen := group.models[2] as ModelInstance
	fallen.is_alive = false
	_t.main._on_model_removed_stain(fallen)
	await _look()
	assert_bool(CasterGroupPick.picking == group).override_failure_message(
		"two living models keep the pick open").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message(
		"the fallen preview is cleared").is_equal(-1)
	assert_int(CasterGroupPick._rings.size()).override_failure_message(
		"the rings are drawn again for the living models").is_equal(2)
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"the card no longer shows a preview").is_equal("")


## A fallen preview model with only one model left closes the pick.
func test_a_fallen_preview_model_with_one_model_left_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult(false)
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 1
	var fallen := group.models[1] as ModelInstance
	fallen.is_alive = false
	_t.main._on_model_removed_stain(fallen)
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"one living model closes the pick").is_true()
	assert_int(CasterGroupPick.preview_model).is_equal(-1)
	assert_bool(CasterGroupPick._rings.is_empty()).override_failure_message(
		"the rings are freed").is_true()


## The rings follow a moved model and redraw only when a position changed.
func test_the_rings_follow_a_moved_model_and_redraw_only_on_a_change() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	var first_ring: MeshInstance3D = CasterGroupPick._rings[0]
	await _look()
	assert_bool(CasterGroupPick._rings[0] == first_ring).override_failure_message(
		"no redraw while no model moved").is_true()
	var moved := group.models[0] as ModelInstance
	moved.node.global_position += Vector3(3.0 * INCH, 0.0, 0.0)
	await _look()
	assert_bool(CasterGroupPick._rings[0] != first_ring).override_failure_message(
		"a moved model redraws the rings").is_true()
	assert_bool((CasterGroupPick._rings[0] as Node3D).global_position.is_equal_approx(
		moved.node.global_position + Vector3(0.0, 0.01, 0.0))).override_failure_message(
			"the ring follows the model").is_true()


## End Battle asks first; leaving the scene closes the pick.
func test_end_battle_asks_and_the_scene_exit_closes_the_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	assert_bool(CasterGroupPick.picking == group).is_true()
	_t.main._on_end_battle_pressed()
	await _look()
	assert_bool(CasterGroupPick.picking == group).override_failure_message(
		"the End Battle question leaves the pick open until the table leaves").is_true()
	_t.main._exit_tree()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"leaving the scene closes the pick").is_true()


## A Start pressed while choosing uses the suggested caster, never the unfinished preview.
func test_a_start_pressed_while_choosing_uses_the_suggested_caster_not_the_preview() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var suggested := CasterGroupPick.ask_caster(_t.main, group)
	assert_int(suggested).override_failure_message("the core suggests a caster").is_greater(-1)
	var preview := (suggested + 1) % 3
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = preview
	assert_bool(await _t.start(group)).override_failure_message(
		"the activation starts while the pick is open").is_true()
	assert_int(CoreActivation.session_caster_model(group)).override_failure_message(
		"the open activation keeps the suggested caster, not the preview").is_equal(suggested)
	assert_bool(group.unit_properties.has("caster_pick")).override_failure_message(
		"the unfinished preview writes nothing").is_false()
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"the next look closes the pick on the open activation").is_true()


## A Start pressed while choosing uses the stored caster, never the unfinished preview.
func test_a_start_pressed_while_choosing_uses_the_stored_caster_not_the_preview() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	group.unit_properties["caster_pick"] = [1, false]
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 2
	assert_bool(await _t.start(group)).override_failure_message(
		"the activation starts while the pick is open").is_true()
	assert_int(CoreActivation.session_caster_model(group)).override_failure_message(
		"the open activation keeps the stored caster, not the preview").is_equal(1)
	assert_array(group.caster_group_pick()).override_failure_message(
		"the unfinished preview does not replace the stored caster").is_equal([1, false])
	await _look()
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"the next look closes the pick on the open activation").is_true()


func _capture_state(sc: SoloController) -> Dictionary:
	return BattleSim.capture(sc.army_manager, sc.objectives_provider, sc.objective_owner_of,
		int(sc.army_manager.current_round), maxi(sc.game_rounds, int(sc.army_manager.current_round)),
		CoreActivation.unit_in_cover.bind(sc), sc._has_los, sc.terrain_type_at, int(sc.ai_slot), sc.los_env_key())


## Record, replay, same transcript: the recorded act state carries the caster the core used (the core's ranked default
## when nobody chose), so a replay of the activation casts from the same model and writes the same line.
func test_a_recorded_activation_carries_the_caster_the_core_used_and_the_replay_says_the_same() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 2, "Computer Cult", 2, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(group.models[0], 8.0)
	_place(group.models[1], 5.0)
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 0.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.initialize_caster_points()
	var dir := OS.get_temp_dir().path_join("nml_caster_record_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(dir)
	AiActRecorder.close()
	OS.set_environment("NML_ACT_DUMP", dir)
	var sc: SoloController = _t.main.solo_controller
	var state := _capture_state(sc)
	var pending := AiActRecorder.begin(state, 2, [group], sc.terrain_type_at)
	var pick := sc._core_plan(state, 2)
	AiActRecorder.finish(pending, pick)
	AiActRecorder.close()
	OS.set_environment("NML_ACT_DUMP", "")
	var raw := FileAccess.get_file_as_string(dir.path_join("acts.jsonl")).split("\n", false)
	var d := DirAccess.open(dir)
	if d != null:
		for f in d.get_files():
			d.remove(f)
	DirAccess.remove_absolute(dir)
	assert_bool(raw.size() >= 2).override_failure_message("the act line is recorded: %s" % [str(raw)]).is_true()
	if raw.size() < 2:
		return
	var header: Dictionary = JSON.parse_string(raw[0])
	var act: Dictionary = JSON.parse_string(raw[1])
	var live_line := await _ai_walk_and_cast(group, foe, 4.0, 0, 0, "")
	var unit_row: Dictionary = (act["state"]["units"] as Dictionary)[group.unit_id]
	assert_bool(unit_row.has("caster_bearer")).override_failure_message(
		"the recorded act state carries the caster the core used").is_true()
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.set_game_header(header)).override_failure_message(str(core.last_error())).is_true()
	var replay_state: Dictionary = (act["state"] as Dictionary).duplicate(true)
	var profiles: Dictionary = header.get("profiles", {})
	for uid in replay_state.get("units", {}):
		if profiles.has(uid):
			(replay_state["units"][uid] as Dictionary)["profile"] = (profiles[uid] as Dictionary).duplicate(true)
	var h := int(core.capture_plain(replay_state))
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	var transcript: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD},
		{"t": "cast", "seq": 0, "caster": group.unit_id, "spell": "Triangulation Bots", "targets": [foe.unit_id],
			"base": 4, "threshold": 1, "boost": 0, "interference": 0, "open": false, "pools": [],
			"boost_sources": [], "interference_sources": [], "conduit": "", "conduit_shaken": [], "once": false}]
	var r: Dictionary = core.step_activation(h, group.unit_id, transcript, true)
	core.release(h)
	var lines: Array = (r.get("lines", []) as Array).filter(func(l: Dictionary) -> bool:
		return str(l.get("text", "")).begins_with("Caster Group: model "))
	assert_int(lines.size()).override_failure_message("the replay's cast line: %s" % str(r)).is_equal(1)
	if lines.size() == 1:
		assert_str(str((lines[0] as Dictionary)["text"])).override_failure_message(
			"the replay casts from the same model as the live activation (%s)" % live_line).is_equal(live_line)


## The computer's group walks and casts; after the walk the locked model must be the one the core cast from (its own
## cast line), not a suggestion from the card.
func test_a_computer_group_locks_the_caster_the_core_cast_from_not_the_card_after_the_walk() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 2, "Computer Cult", 2, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(group.models[0], 8.0)
	_place(group.models[1], 5.0)
	var foe := _t.unit("gf", 1, "Foe", 1, 1, 0.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.initialize_caster_points()
	var line := await _ai_walk_and_cast(group, foe, 4.0, 0, 0)
	var n := int(line.get_slice(" ", 3))
	assert_int(group.caster_group_bearer()).override_failure_message(
		"the locked model is the one the core cast from (%s)" % line).is_equal(n - 1)
	assert_bool(group.caster_group_committed()).is_true()


## A carrier with a lower number dies on the way (the move's Dangerous test, rolled by the core) before the cast: the
## running activation's caster is durable, so the lock names the model the core cast from even after the slot shift.
func test_a_lower_numbered_carrier_dying_on_the_way_keeps_the_computers_caster_durable() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	var group := _t.unit("gf", 2, "Computer Cult", 3, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(group.models[0], 30.0)
	_place(group.models[1], 12.0)
	_place(group.models[2], 15.0)
	var foe := _t.unit("gf", 1, "Foe", 1, 1, 0.0, 0.0, BLADE)
	group.unit_properties["faction_folder"] = "robot_legions"
	group.initialize_caster_points()
	var saved := _paint_dangerous(_t.main, 5.0, 30.0)
	var line := await _ai_walk_and_cast(group, foe, 5.0, 3, 1)
	_unpaint_dangerous(_t.main, saved)
	assert_bool((group.models[0] as ModelInstance).is_alive).override_failure_message(
		"the Dangerous test killed the lower-numbered carrier").is_false()
	var n := int(line.get_slice(" ", 3))
	assert_int(group.caster_group_bearer()).override_failure_message(
		"the lock is the durable caster the core cast from (%s), not the shifted slot" % line).is_equal(n - 1)
	assert_bool(group.caster_group_committed()).is_true()


func _pick_body(node: Node3D) -> void:
	if node.get_node_or_null("FtPick") != null:
		return
	var body := StaticBody3D.new()
	body.name = "FtPick"
	body.add_to_group("selectable")
	for k in ["game_unit", "model_instance", "model_index", "opr_player_id"]:
		if node.has_meta(k):
			body.set_meta(k, node.get_meta(k))
	var shape := CollisionShape3D.new()
	var ball := SphereShape3D.new()
	ball.radius = 0.016
	shape.shape = ball
	body.add_child(shape)
	node.add_child(body)
	body.position = Vector3(0, 0.03, 0)


func _click_table_node(node: Node3D) -> bool:
	_pick_body(node)
	await _t.runner.simulate_frames(3)
	var vp := _t.main.get_viewport()
	var cam := vp.get_camera_3d()
	var mi: ModelInstance = node.get_meta("model_instance") as ModelInstance
	for dy in [0.016, 0.03, 0.01, 0.0]:
		var pt := cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
		var hit: Node3D = _t.main.object_manager._get_object_at_position(pt)
		if hit == null or hit.get_meta("model_instance", null) != mi:
			continue
		E2EBoot.motion_canvas(vp, pt)
		await _t.runner.simulate_frames(1)
		E2EBoot.click_canvas(vp, pt, true)
		E2EBoot.click_canvas(vp, pt, false)
		await _t.runner.simulate_frames(2)
		return true
	return false


func _click_caster_button(_group: GameUnit, text: String) -> bool:
	await _t.runner.simulate_frames(1)
	var btn: Button = null
	for b in _t.main.unit_dock.find_children("*", "Button", true, false):
		if (b as Button).text == text and (b as Button).is_visible_in_tree() and not b.is_queued_for_deletion():
			btn = b as Button
			break
	if btn == null:
		return false
	var vp := _t.main.get_viewport()
	var at := btn.get_global_rect().get_center()
	var w := btn.get_window()
	if w != null and w != vp:
		at += Vector2(w.position)
	for _i in 6:   # the card's layout settles after it is built: move to where the button stands now
		E2EBoot.motion_canvas(vp, at)
		await _t.runner.simulate_frames(1)
		at = btn.get_global_rect().get_center()
		if w != null and w != vp:
			at += Vector2(w.position)
		var under := vp.gui_get_hovered_control()
		if under == btn or (under != null and btn.is_ancestor_of(under)):
			break
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _t.runner.simulate_frames(2)
	return true


## The card carries the caster line and its buttons: a real click on the table selects the group, the real Change
## caster button opens the pick, a real click on a model previews it, the real Set caster button writes it, the
## shown index and the card's ring nodes name the chosen model alone, and the table's input hook owns Esc.
func test_the_card_carries_the_caster_line_and_its_buttons() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	assert_bool(await _click_table_node(group.models[2].node)).override_failure_message(
		"a real click on the table hits the group's model").is_true()
	assert_bool(UnitUtils.get_unique_units(_t.main.object_manager.get_selected_objects()).has(group)).override_failure_message(
		"the real click selected the group").is_true()
	assert_int(_t.main.unit_dock.caster_shown_index()).override_failure_message(
		"no caster named yet: shown index -1").is_equal(-1)
	assert_bool(await _click_caster_button(group, "Change caster")).override_failure_message(
		"the card offers Change caster").is_true()
	assert_bool(CasterGroupPick.picking == group).override_failure_message(
		"the card button opens the pick").is_true()
	assert_bool(_t.main.solo_owns_mouse()).override_failure_message(
		"the table's mouse belongs to the pick").is_true()
	assert_int(_t.main.unit_dock.caster_shown_index()).override_failure_message(
		"shown index is -1 while the owner chooses").is_equal(-1)
	assert_bool(_t.card_shows(group, "Cancel")).is_true()
	assert_bool(await _click_table_node(group.models[2].node)).override_failure_message(
		"a real click on the model reaches the pick").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message(
		"the real click previewed model 3").is_equal(2)
	_t.main.unit_dock.present_unit(group)
	assert_bool(_t.card_shows(group, "Caster: model 3 (preview)")).override_failure_message(
		"the card names the preview").is_true()
	assert_bool(await _click_caster_button(group, "Set caster")).override_failure_message(
		"the card offers Set caster after a preview").is_true()
	assert_array(group.caster_group_pick()).override_failure_message(
		"the card button stores the durable choice").is_equal([2, false])
	assert_bool(CasterGroupPick.picking == null).is_true()
	assert_bool(_t.card_shows(group, "Caster: model 3")).override_failure_message(
		"the card names the stored caster").is_true()
	assert_int(_t.main.unit_dock.caster_shown_index()).override_failure_message(
		"the shown index names the stored caster").is_equal(2)
	assert_array(_t.main.unit_dock._presented_model_nodes()).override_failure_message(
		"the presented card's ring nodes are the caster's alone").is_equal([group.models[2].node])
	assert_bool(await _click_caster_button(group, "Change caster")).is_true()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	_t.main._unhandled_input(esc)
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"the table's input hook lets Esc cancel the pick").is_true()
	assert_bool(_t.main.solo_owns_mouse()).is_false()


## A new table starts with no open pick: the pick state is a static and outlives its table.
func test_a_new_table_empties_the_open_pick() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_t.teardown()
	_t = null
	CasterGroupPick.picking = group
	CasterGroupPick.preview_model = 1
	_t = await SkirmishTable.boot(self, "H")
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"a new table starts with no open pick").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message(
		"a new table starts with no preview model").is_equal(-1)


## A second live table in the same process neither clears nor finishes the first table's open pick.
func test_a_second_live_table_leaves_the_first_tables_pick_alone() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 1
	var second := await SkirmishTable.boot(self, "H")
	await second.runner.simulate_frames(2)
	assert_bool(CasterGroupPick.picking == group).override_failure_message(
		"the second table's startup and frame check leave the first pick open").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message(
		"the second table leaves the first preview model").is_equal(1)
	assert_bool(second.main.solo_owns_mouse()).override_failure_message(
		"the second table does not take the mouse for the first table's pick").is_false()
	second.teardown()
	assert_bool(CasterGroupPick.picking == group).override_failure_message(
		"the second table's exit leaves the first pick open").is_true()
	CasterGroupPick.finish(_t.main)
	assert_bool(CasterGroupPick.picking == null).override_failure_message(
		"the first table's own finish closes its pick").is_true()


## A begin on another table ends the open pick first through its own finish: no preview or ring of the first table stays.
func test_a_begin_on_another_table_ends_the_first_pick_through_its_own_finish() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_select(group)
	CasterGroupPick.begin(_t.main, group)
	CasterGroupPick.preview_model = 1
	var second := await SkirmishTable.boot(self, "H")
	var other := second.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, {}, ["Caster Group"])
	_place(other.models[0], 0.0)
	_place(other.models[1], 10.0)
	other.unit_properties["faction_folder"] = "robot_legions"
	other.initialize_caster_points()
	second.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await second.main.get_tree().process_frame
	CasterGroupPick.begin(second.main, other)
	assert_bool(CasterGroupPick.picking == other).override_failure_message(
		"the new pick is the second table's group").is_true()
	assert_int(CasterGroupPick.preview_model).override_failure_message(
		"the first table's preview is ended through its own finish").is_equal(-1)
	assert_int(CasterGroupPick._rings.size()).override_failure_message(
		"the rings are the second table's models alone").is_equal(2)
	second.teardown()
	CasterGroupPick.finish(null)


## A guest whose host is away is not offered Change caster; once the host is back the card offers it again.
func test_a_guest_whose_host_is_away_is_not_offered_change_caster() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _cult()
	await _deploy()
	_t.main.network_manager.is_host = false
	_t.main.network_manager.table_number.take_over(["room", 1])
	_select(group)
	assert_bool(_t.card_shows(group, "Change caster")).override_failure_message(
		"the guest card offers Change caster while the host stands").is_true()
	ReplacedTable.set_host_away(_t.main, true)
	_t.main.unit_dock.present_unit(group)
	await _look()
	assert_bool(_t.card_shows(group, "Change caster")).override_failure_message(
		"the card offers no Change caster while the host is away").is_false()
	ReplacedTable.set_host_away(_t.main, false)
	_t.main.unit_dock.present_unit(group)
	await _look()
	assert_bool(_t.card_shows(group, "Change caster")).override_failure_message(
		"the card offers Change caster again once the host is back").is_true()
