extends GdUnitTestSuite
## A Caster Group's visible marker and spell-range question belong to the caster the table stores, the open
## activation's start form, or the target picker's one answer - never a display-side ranking of the board.
## Real: main.tscn, the table's radial marker, the dock's range anchor and the core's target query.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const INCH := 0.0254
const EPOCH := 246

var _t: SkirmishTable


func after_test() -> void:
	CasterGroupPick.picking = null
	CasterGroupPick.preview_model = -1
	if _t != null:
		_t.teardown()
	_t = null


func _group(pick: Variant = null) -> GameUnit:
	var group := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	group.unit_properties["faction_folder"] = "human_inquisition"
	(group.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.0)
	(group.models[1] as ModelInstance).node.global_position = Vector3(20.0 * INCH, 0.0, 0.0)
	if pick != null:
		group.unit_properties["caster_pick"] = pick
	group.initialize_caster_points()
	return group


func _spell() -> Dictionary:
	return {"name": "Test Bolt", "threshold": 1, "range_in": 12, "needs_los": false,
		"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage"}}


func _caster_nodes(group: GameUnit, chosen := -1) -> Array:
	if not _t.main.has_method("_solo_caster_nodes"):
		return []
	return _t.main._solo_caster_nodes(group, chosen)


func test_the_visible_marker_sits_on_the_chosen_caster_model() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _group([1, false])
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var chosen: Node3D = (group.models[1] as ModelInstance).node
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the marker must not stay on model 1 when model 2 is the caster").is_false()
	assert_bool(chosen.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the chosen model 2 carries the caster marker").is_true()
	_t.main.unit_dock.present_unit(group)
	assert_array(_t.main.unit_dock._presented_model_nodes()).override_failure_message(
		"the dock's spell-range anchor is the chosen model alone").is_equal([chosen])


func test_the_spell_range_question_uses_only_the_chosen_caster() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 28.0, 0.0, BLADE)
	var group := _group([0, false])
	var sc: SoloController = _t.main.solo_controller
	assert_bool(sc.spell_candidates(group, _spell(), 1, 2).has(foe)).override_failure_message(
		"model 1 at 0 inches cannot reach the foe at 28 inches with a 12 inch spell").is_false()
	assert_array(_caster_nodes(group)).override_failure_message(
		"the cast preview is drawn around the chosen model 1").is_equal([(group.models[0] as ModelInstance).node])
	group.unit_properties["caster_pick"] = [1, false]
	assert_bool(sc.spell_candidates(group, _spell(), 1, 2).has(foe)).override_failure_message(
		"the chosen model 2 at 20 inches reaches the foe at 28 inches").is_true()
	assert_array(_caster_nodes(group)).override_failure_message(
		"the cast preview is drawn around the chosen model 2").is_equal([(group.models[1] as ModelInstance).node])


func test_a_locked_caster_keeps_marker_and_range_when_the_ranking_would_move() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 4.0, 0.0, BLADE)
	var group := _group([1, true])
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var chosen: Node3D = (group.models[1] as ModelInstance).node
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"a locked model 2 keeps the marker even when model 1 now reaches the foe").is_false()
	assert_bool(chosen.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the locked model 2 carries the caster marker").is_true()
	assert_bool(_t.main.solo_controller.spell_candidates(group, _spell(), 1, 2).has(foe)).override_failure_message(
		"the locked model 2 at 20 inches cannot reach the foe at 4 inches with a 12 inch spell").is_false()
	assert_array(_caster_nodes(group)).override_failure_message(
		"the locked model 2 alone anchors the cast preview").is_equal([chosen])
	_t.main.unit_dock.present_unit(group)
	assert_array(_t.main.unit_dock._presented_model_nodes()).override_failure_message(
		"the dock's range anchor stays the locked model 2").is_equal([chosen])


func test_an_unlocked_group_without_an_activation_names_nobody_and_draws_every_living_model() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 28.0, 0.0, BLADE)
	var group := _group()
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var second: Node3D = (group.models[1] as ModelInstance).node
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"without a stored choice or open activation the disc sits on the first living model").is_true()
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"no ranked default moves the disc to model 2").is_false()
	assert_array(_caster_nodes(group)).override_failure_message(
		"the hover range is drawn around every living model").is_equal([first, second])
	_t.main.unit_dock._presented_unit = group
	assert_array(_t.main.unit_dock._presented_model_nodes()).override_failure_message(
		"the card's range is drawn around every living model").is_equal([first, second])
	assert_bool(_t.main.solo_controller.spell_candidates(group, _spell(), 1, 2).has(foe)).override_failure_message(
		"any living model may still become the caster, so model 2 reaches the foe").is_true()


func test_the_card_line_follows_the_session_caster_and_names_nobody_before_start() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	_t.unit("gf", 2, "Foe", 1, 1, 28.0, 0.0, BLADE)
	var group := _group()
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"without a stored choice or open activation the card names nobody").is_equal("")
	assert_int(CasterGroupPick.shown_model(group)).override_failure_message(
		"without a named caster the shown index is empty").is_equal(-1)
	assert_bool(await _t.start(group)).override_failure_message("the group's activation opens").is_true()
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"the open activation's caster is shown as suggested").is_equal("Caster: model 2 (suggested)")
	assert_int(CasterGroupPick.shown_model(group)).override_failure_message(
		"the shown index is the session caster's durable index").is_equal(1)
	assert_bool(group.unit_properties.has("caster_pick")).override_failure_message(
		"showing the caster stores nothing").is_false()
	group.unit_properties["caster_pick"] = [0, false]
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"a stored choice drops the suggested suffix").is_equal("Caster: model 1")
	assert_int(CasterGroupPick.shown_model(group)).override_failure_message(
		"the shown index follows the stored choice").is_equal(0)
	group.unit_properties["caster_pick"] = [0, true]
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"a locked caster says so").is_equal("Caster: model 1 (locked)")
	CasterGroupPick.picking = group
	CasterGroupPick.preview_model = 1
	assert_str(CasterGroupPick.card_line(group)).override_failure_message(
		"a preview names the model under the pointer").is_equal("Caster: model 2 (preview)")
	assert_int(CasterGroupPick.shown_model(group)).override_failure_message(
		"the arrow reads no model while the owner is choosing").is_equal(-1)
	CasterGroupPick.picking = null
	CasterGroupPick.preview_model = -1
	await _t.end(group)


func test_the_marker_moves_when_the_locked_model_falls_and_returns_when_it_stands() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _group([1, true])
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var second: Node3D = (group.models[1] as ModelInstance).node
	_t.main.radial_menu_controller._kill_loose_to_tray(group.models[1], group)
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the surviving model carries the disc when the locked model falls").is_true()
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the fallen model carries no disc").is_false()
	_t.main.radial_menu_controller._revive_single_model(group.models[1], group)
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the revived locked model gets its disc back").is_true()
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the survivor loses the disc when the locked model stands again").is_false()


func test_a_wound_from_the_other_table_moves_the_marker() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _group([1, true])
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var second: Node3D = (group.models[1] as ModelInstance).node
	_t.main.network_manager.sync_model_wounds(group.unit_id, 1, 0, false)
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"a guest's casualty moves the disc to the survivor").is_true()
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the guest's fallen model carries no disc").is_false()
	_t.main.network_manager.sync_model_wounds(group.unit_id, 1, 1, true)
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"a guest's revive returns the disc to the locked model").is_true()
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the survivor loses the disc after the guest's revive").is_false()


func test_a_pick_from_the_other_table_moves_the_marker() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var group := _group([0, false])
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var second: Node3D = (group.models[1] as ModelInstance).node
	_t.main.network_manager.sync_unit_property(group.unit_id, "caster_pick", [1, false])
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"a pick from the other table moves the disc").is_true()
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the old model loses the disc on a received pick").is_false()


func test_an_open_activation_keeps_its_start_caster_when_the_board_changes() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 28.0, 0.0, BLADE)
	var group := _group()
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var second: Node3D = (group.models[1] as ModelInstance).node
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the disc starts on the first living model before Start").is_true()
	assert_bool(await _t.start(group)).override_failure_message("the group's activation opens").is_true()
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"Start moves the disc to the caster its form named, model 2").is_true()
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the old model loses the disc at Start").is_false()
	(foe.models[0] as ModelInstance).node.global_position = Vector3(4.0 * INCH, 0.0, 0.0)
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the open activation keeps the caster its start form named, model 2").is_true()
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the moved board does not re-rank the disc to model 1").is_false()
	assert_bool(_t.main.solo_controller.spell_candidates(group, _spell(), 1, 2).has(foe)).override_failure_message(
		"the cast uses the session's model 2, which cannot reach the moved foe").is_false()
	assert_array(_caster_nodes(group)).override_failure_message(
		"the range preview uses the session's model 2").is_equal([second])
	await _t.end(group)
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"ending without a cast returns the disc to the first living model").is_true()
	assert_bool(second.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the session caster loses the disc when the activation ends").is_false()


func test_a_cast_without_an_activation_asks_once_when_the_picker_opens() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 28.0, 0.0, BLADE)
	var group := _group()
	group.casts_current = 3
	var before: Dictionary = CoreActivation.last_plain
	assert_int(CasterGroupPick.ask_caster(_t.main, group)).override_failure_message(
		"the core names model 2 as the ranked caster").is_equal(1)
	assert_bool(is_same(CoreActivation.last_plain, before)).override_failure_message(
		"ask_caster puts CoreActivation.last_plain back").is_true()
	var calls := CoreActivation.capture_calls
	_t.main.solo_begin_cast(group)
	assert_int(CoreActivation.capture_calls - calls).override_failure_message(
		"the target picker asks the core exactly once, when it opens").is_equal(1)
	var picker := await _spell_picker("Cult")
	assert_object(picker).override_failure_message("the spell picker opens").is_not_null()
	if picker == null:
		return
	var spell := _button_in(picker, "Expel Threat")
	assert_object(spell).override_failure_message("the spell button is offered").is_not_null()
	if spell == null:
		return
	spell.pressed.emit()
	for i in 60:
		await get_tree().process_frame
		if not _t.main._solo_target_mode.is_empty():
			break
	assert_int(CoreActivation.capture_calls - calls).override_failure_message(
		"the target picker asks no second question after the choice").is_equal(1)
	assert_int(_t.main._solo_target_mode.get("cast_bearer", -1)).override_failure_message(
		"the target picker keeps the core's answer for the cast").is_equal(1)
	assert_array(_caster_nodes(group, _t.main._solo_target_mode.get("cast_bearer", -1))).override_failure_message(
		"the target picker's ring uses the answer").is_equal([(group.models[1] as ModelInstance).node])
	assert_bool((_t.main._solo_target_mode.get("cast_valid", []) as Array).has(foe)).override_failure_message(
		"the target picker's candidate list uses the answer").is_true()
	_t.main._solo_end_targeting()

func test_a_joined_hero_casts_with_his_own_range_ring() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 8.0, 0.0, BLADE)
	var group := _t.unit("gf", 1, "Guard", 2, 1, 30.0, 0.0, BLADE, ["Caster Group"])
	var seer := _t.unit("gf", 1, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
	for u: GameUnit in [foe, group, seer]:
		u.unit_properties["faction_folder"] = "human_inquisition"
	(group.models[0] as ModelInstance).node.global_position = Vector3(30.0 * INCH, 0.0, 0.0)
	(group.models[1] as ModelInstance).node.global_position = Vector3(40.0 * INCH, 0.0, 0.0)
	(seer.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.0)
	group.unit_properties["caster_pick"] = [0, false]
	group.initialize_caster_points()
	seer.initialize_caster_points()
	group.casts_current = 1
	seer.casts_current = 1
	EquipmentDistributor.attach_hero_to_unit(seer, group)
	assert_bool(await _t.start(group)).override_failure_message("the group's activation opens").is_true()
	_t.main.solo_begin_cast(group)
	var card := await _prompt("Who casts?")
	assert_object(card).override_failure_message("the who-casts card opens").is_not_null()
	if card == null:
		return
	var pick := _button_in(card, "Seer")
	assert_object(pick).override_failure_message("the Hero is offered as caster").is_not_null()
	if pick == null:
		return
	pick.pressed.emit()
	var picker := await _spell_picker("Seer")
	assert_object(picker).override_failure_message("the Hero's spell picker opens").is_not_null()
	if picker == null:
		return
	var spell := _button_in(picker, "Expel Threat")
	assert_object(spell).override_failure_message("the Hero's spell is offered").is_not_null()
	if spell == null:
		return
	spell.pressed.emit()
	for i in 60:
		await get_tree().process_frame
		if not _t.main._solo_target_mode.is_empty():
			break
	assert_object(_t.main._solo_target_mode.get("cast_member")).override_failure_message(
		"the cast belongs to the chosen Hero").is_same(seer)
	assert_array(_t.main.range_ring_controller._preview_models).override_failure_message(
		"the joined Hero's cast ring is drawn around his own model").is_equal([(seer.models[0] as ModelInstance).node])
	assert_bool((_t.main._solo_target_mode.get("cast_valid", []) as Array).has(foe)).override_failure_message(
		"the foe at 4 inches is within the Hero's 12 inch spell").is_true()
	_t.main._solo_end_targeting()


func test_a_joined_hero_does_not_light_a_foe_only_the_squad_reaches() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 32.0, 0.0, BLADE)
	var inside := _t.unit("gf", 2, "Inside", 1, 1, 8.0, 0.0, BLADE)
	var group := _t.unit("gf", 1, "Guard", 2, 1, 30.0, 0.0, BLADE, ["Caster Group"])
	var seer := _t.unit("gf", 1, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
	for u: GameUnit in [foe, inside, group, seer]:
		u.unit_properties["faction_folder"] = "human_inquisition"
	(group.models[0] as ModelInstance).node.global_position = Vector3(30.0 * INCH, 0.0, 0.0)
	(group.models[1] as ModelInstance).node.global_position = Vector3(40.0 * INCH, 0.0, 0.0)
	(seer.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.0)
	group.unit_properties["caster_pick"] = [0, false]
	group.initialize_caster_points()
	seer.initialize_caster_points()
	group.casts_current = 1
	seer.casts_current = 1
	EquipmentDistributor.attach_hero_to_unit(seer, group)
	assert_bool(await _t.start(group)).override_failure_message("the group's activation opens").is_true()
	_t.main.solo_begin_cast(group)
	var card := await _prompt("Who casts?")
	assert_object(card).override_failure_message("the who-casts card opens").is_not_null()
	if card == null:
		return
	var pick := _button_in(card, "Seer")
	assert_object(pick).override_failure_message("the Hero is offered as caster").is_not_null()
	if pick == null:
		return
	pick.pressed.emit()
	var picker := await _spell_picker("Seer")
	assert_object(picker).override_failure_message("the Hero's spell picker opens").is_not_null()
	if picker == null:
		return
	var spell := _button_in(picker, "Expel Threat")
	assert_object(spell).override_failure_message("the Hero's spell is offered").is_not_null()
	if spell == null:
		return
	spell.pressed.emit()
	for i in 60:
		await get_tree().process_frame
		if not _t.main._solo_target_mode.is_empty():
			break
	assert_object(_t.main._solo_target_mode.get("cast_member")).override_failure_message(
		"the cast belongs to the chosen Hero").is_same(seer)
	assert_array(_t.main.range_ring_controller._preview_models).override_failure_message(
		"the joined Hero's cast ring is drawn around his own model").is_equal([(seer.models[0] as ModelInstance).node])
	assert_bool((_t.main._solo_target_mode.get("cast_valid", []) as Array).has(inside)).override_failure_message(
		"a foe inside the Hero's 18 inch ring is lit").is_true()
	assert_bool((_t.main._solo_target_mode.get("cast_valid", []) as Array).has(foe)).override_failure_message(
		"a foe beside the squad, outside the Hero's 18 inch ring, is not lit").is_false()
	_t.main._solo_cast_click(foe)
	assert_bool(not _t.main._solo_target_mode.is_empty()).override_failure_message(
		"a click on the foe outside the Hero's ring is refused").is_true()
	assert_array(_t.main._solo_target_mode.get("cast_picked", [])).override_failure_message(
		"the refused click picks nobody").is_empty()
	_t.main._solo_end_targeting()
	var entry := SpellsRegistry.entry_for("gf", "human_inquisition", "Expel Threat")
	var candidates: Array = _t.main.solo_controller.spell_candidates(group, entry, 1, 2, seer)
	assert_bool(candidates.has(inside)).override_failure_message(
		"the core's candidate list keeps the foe inside the Hero's ring").is_true()
	assert_bool(candidates.has(foe)).override_failure_message(
		"the core's candidate list drops the foe only the squad reaches").is_false()


func test_a_joined_hero_at_epoch_199_keeps_the_squad_targets() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(199)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 32.0, 0.0, BLADE)
	var inside := _t.unit("gf", 2, "Inside", 1, 1, 8.0, 0.0, BLADE)
	var group := _t.unit("gf", 1, "Guard", 2, 1, 30.0, 0.0, BLADE, ["Caster Group"])
	var seer := _t.unit("gf", 1, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
	for u: GameUnit in [foe, inside, group, seer]:
		u.unit_properties["faction_folder"] = "human_inquisition"
	(group.models[0] as ModelInstance).node.global_position = Vector3(30.0 * INCH, 0.0, 0.0)
	(group.models[1] as ModelInstance).node.global_position = Vector3(40.0 * INCH, 0.0, 0.0)
	(seer.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.0)
	group.initialize_caster_points()
	seer.initialize_caster_points()
	EquipmentDistributor.attach_hero_to_unit(seer, group)
	var entry := SpellsRegistry.entry_for("gf", "human_inquisition", "Expel Threat")
	var candidates: Array = _t.main.solo_controller.spell_candidates(group, entry, 1, 2, seer)
	assert_bool(candidates.has(foe)).override_failure_message(
		"at epoch 199 the joined Hero's cast still uses the squad's bases").is_true()
	assert_bool(candidates.has(inside)).override_failure_message(
		"at epoch 199 the joined unit's bases still include the attached Hero").is_true()


func test_hover_takes_no_capture() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 28.0, 0.0, BLADE)
	var group := _group()
	var before := CoreActivation.capture_calls
	_t.main.radial_menu_controller._update_caster_marker(group)
	_t.main.unit_dock.present_unit(group)
	_t.main._solo_caster_nodes(group)
	assert_int(CoreActivation.capture_calls).override_failure_message(
		"hover, card and range reads ask the core nothing").is_equal(before)


func _prompt(title: String, frames := 60) -> PromptCard:
	for i in frames:
		await get_tree().process_frame
		for n in _t.main.get_children():
			if n is PromptCard and not n.is_queued_for_deletion() and str(n.title) == title:
				return n
	return null


func _button_in(root: Node, prefix: String) -> Button:
	for b: Button in root.find_children("*", "Button", true, false):
		if b.text.begins_with(prefix) and not b.is_queued_for_deletion():
			return b
	return null


func _spell_picker(caster_name: String, frames := 60) -> SpellPickerDialog:
	for i in frames:
		await get_tree().process_frame
		for n in _t.main.get_children():
			if n is SpellPickerDialog and not n.is_queued_for_deletion() and n._card != null \
					and str(n._card.title).begins_with(caster_name + " — cast a spell"):
				return n
	return null
