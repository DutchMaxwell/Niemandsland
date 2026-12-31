extends GdUnitTestSuite
## A Caster Group's visible marker and spell-range question belong to the caster the table stores or, while the
## owner has chosen none, to the model the core ranks on the board as it is - never to every model of the unit.
## Real: main.tscn, the table's radial marker, the dock's range anchor and the core's target query.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const INCH := 0.0254
const EPOCH := 246

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _group(pick: Variant = null) -> GameUnit:
	var group := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, BLADE, ["Caster Group"])
	group.unit_properties["faction_folder"] = "robot_legions"
	(group.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.0)
	(group.models[1] as ModelInstance).node.global_position = Vector3(20.0 * INCH, 0.0, 0.0)
	if pick != null:
		group.unit_properties["caster_pick"] = pick
	group.initialize_caster_points()
	return group


func _spell() -> Dictionary:
	return {"name": "Test Bolt", "threshold": 1, "range_in": 12, "needs_los": false,
		"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage"}}


func _caster_nodes(group: GameUnit) -> Array:
	if not _t.main.has_method("_solo_caster_nodes"):
		return []
	return _t.main._solo_caster_nodes(group)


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


func test_an_unlocked_group_follows_the_cores_ranked_model() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 28.0, 0.0, BLADE)
	var group := _group()
	_t.main.radial_menu_controller.initialize_caster_marker_for_unit(group)
	var first: Node3D = (group.models[0] as ModelInstance).node
	var chosen: Node3D = (group.models[1] as ModelInstance).node
	assert_bool(first.get_node_or_null("CasterMarker") != null).override_failure_message(
		"without a stored choice the marker follows the core's ranked model 2").is_false()
	assert_bool(chosen.get_node_or_null("CasterMarker") != null).override_failure_message(
		"the core's ranked model 2 carries the caster marker").is_true()
	assert_bool(_t.main.solo_controller.spell_candidates(group, _spell(), 1, 2).has(foe)).override_failure_message(
		"the core's ranked model 2 reaches the foe").is_true()
	assert_array(_caster_nodes(group)).override_failure_message(
		"the core's ranked model 2 alone anchors the cast preview").is_equal([chosen])
	_t.main.unit_dock.present_unit(group)
	assert_array(_t.main.unit_dock._presented_model_nodes()).override_failure_message(
		"the dock's range anchor is the core's ranked model 2").is_equal([chosen])
