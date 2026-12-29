extends GdUnitTestSuite
## AoF: Regiments Advanced Rules v3.6.1 pp.8, 12, 14 and AoF Core Rules v3.6.1 p.5: a joined Hero whose host has lost
## its last model fights on alone and carries the unit's Shaken. He finishes the activation and recovers; the table must
## not ask the rules core a regiment's `shaken_pivot` question for him. A turn the player made by hand stands.
## Real: main.tscn, a tray formed by the army manager, the joined Hero left alone and Shaken, the card's End, a hand
## turn. Four cases: human and computer side, each with and without a hand turn before the activation ends.

const EPOCH := 222

var _t: SkirmishTable
var _block: GameUnit
var _hero: GameUnit
var _tray: RegimentTray
var _yaw := 0.0
var _refusals := 0


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _table(player: int, hand_turn: bool) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(EPOCH)
	_block = _t.unit("aofr", player, "Brutes", 10, 1, 0.0, 0.0)
	_t.unit("aofr", 2 if player == 1 else 1, "Foe", 1, 1, 20.0, 14.0)
	for m: ModelInstance in _block.models:
		m.node.add_to_group("miniature")
	for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:
		_block.unit_properties[key] = 25
	_block.unit_properties["regiment_mode"] = true
	_hero = _t.unit("aofr", player, "Captain", 1, 3, 0.0, -1.5)
	_hero.models[0].node.add_to_group("miniature")
	for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:
		_hero.unit_properties[key] = 25
	EquipmentDistributor.attach_hero_to_unit(_hero, _block)
	_hero.is_shaken = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray as RegimentTray
	_t.main.opr_army_manager.apply_regiment_wounds(_tray.get_meta("regiment"), _block.models.size())
	await _t.runner.simulate_frames(4)
	assert_int(_block.get_alive_count()).is_zero()
	assert_int(_hero.get_alive_count()).is_equal(1)
	assert_bool(_hero.is_shaken).is_true()
	assert_bool(_t.main.opr_army_manager.regiments.has(_block.unit_id)).is_true()
	_refusals = CoreActivation.ai_refusals
	if hand_turn:
		if player == 1:
			assert_bool(await _t.start(_block)).override_failure_message(_said()).is_true()
		await _turn(45.0)
	_yaw = _tray.rotation.y


func _turn(degrees: float) -> void:
	var before := _tray.rotation.y
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(_tray)
	om.begin_rotation_capture()
	om.rotate_selected_group(degrees)
	om.commit_rotation_capture()
	await _t.runner.simulate_frames(3)
	assert_float(rad_to_deg(angle_difference(before, _tray.rotation.y))).override_failure_message(_said()) \
		.is_equal_approx(degrees, 0.05)


func _said() -> String:
	return "\n".join(_t.lines.slice(-12))


func _has_question() -> bool:
	return _t.main.get_children().any(func(child: Node) -> bool: return child is PromptCard and child.visible)


func _hits(needle: String) -> int:
	return _t.lines.filter(func(line: String) -> bool: return line.contains(needle)).size()


func _assert_recovered(turned: bool) -> void:
	var round_before: int = _t.main.opr_army_manager.current_round
	await _t.runner.simulate_frames(8)
	assert_int(_hits("unknown choice kind")).override_failure_message(_said()).is_zero()
	assert_int(_hits("resolve this End by hand")).override_failure_message(_said()).is_zero()
	assert_int(_hits("refuse")).override_failure_message(_said()).is_zero()
	assert_int(CoreActivation.ai_refusals - _refusals).override_failure_message(_said()).is_zero()
	assert_bool(_has_question()).override_failure_message(_said()).is_false()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message(_said()).is_equal(round_before)
	assert_bool(_hero.is_activated).override_failure_message(_said()).is_true()
	assert_bool(_hero.is_shaken).override_failure_message(_said()).is_false()
	var moved := rad_to_deg(angle_difference(_yaw, _tray.rotation.y))
	assert_float(moved).override_failure_message(_said()).is_equal_approx(0.0, 0.05)
	if not turned:
		assert_float(rad_to_deg(angle_difference(0.0, _tray.rotation.y))).override_failure_message(_said()) \
			.is_equal_approx(0.0, 0.05)


func test_human_side_ends_a_lone_shaken_hero(hand_turn: bool, test_parameters := [[false], [true]]) -> void:
	await _table(1, hand_turn)
	if not hand_turn:
		assert_bool(await _t.start(_block)).override_failure_message(_said()).is_true()
	SoloHarness.instant(_t.main, false)
	_t.end.call_deferred(_block)
	await _assert_recovered(hand_turn)


func test_computer_side_ends_a_lone_shaken_hero(hand_turn: bool, test_parameters := [[false], [true]]) -> void:
	await _table(2, hand_turn)
	SoloHarness.instant(_t.main, true)
	var refused := CoreActivation.ai_refusals
	var acted := await SoloHarness.activate_one_ai(_t.main)
	assert_bool(acted == _block or acted == _hero).override_failure_message(_said()).is_true()
	assert_int(CoreActivation.ai_refusals - refused).override_failure_message(_said()).is_zero()
	await _assert_recovered(hand_turn)
