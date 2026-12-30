extends GdUnitTestSuite
## Caster Group caster on the table: no default is ever stored, sent or logged; the card shows the core's suggested
## bearer on the board as it is and the owner may preview, cancel and choose while unlocked; the first cast die locks
## the bearer for the rest of the game, and the same token pool follows the designation.
## Real: the main scene, the card buttons, a real click on a model through the table input, the table's cast and the
## core's target revalidation.

const EPOCH := 246
const SAVE := "user://caster_group_choice_midcast_test.save"
const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable
var _seen_titles: Array = []


func after_test() -> void:
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	if _t != null:
		_t.teardown()
	_t = null


func _place(model: ModelInstance, x_in: float, z_in := 0.0) -> void:
	model.node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)


func _spell(name: String) -> Dictionary:
	return SpellsRegistry.entry_for("gf", "robot_legions", name)


func _deploy() -> void:
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await _t.main.get_tree().process_frame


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
