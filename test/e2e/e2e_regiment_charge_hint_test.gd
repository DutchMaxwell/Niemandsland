extends GdUnitTestSuite
## AoF: Regiments: the "how do I charge?" hint asks the core for the band a block's drop at that enemy is held to.
## Real: the main scene, the list import and the core's answer on the table's board.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const WALKED := 6.0   # the inches of the Advance drag that ran dry

var _t: SkirmishTable
var _guards: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_guards = null
	_foe = null


## Five Guards and their Captain as one block on the table, one enemy `gap_in` ahead of it. The Guards have Versatile
## Reach, the Captain has it too with `captain_reaches`.
func _block_facing(gap_in: float, captain_reaches := true, foe_rules: Array = []) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var armies: OPRArmyManager = _t.main.opr_army_manager
	var army := await _t.import_data({"gameSystem": "aofr", "name": "Army 1", "units": [
		{"id": "guards", "selectionId": "a", "name": "Guards", "size": 5, "bases": {"square": "25"},
			"rules": ["Versatile Reach"], "loadout": [{"name": "Blade", "attacks": 1, "count": 5}]},
		{"id": "captain", "selectionId": "b", "joinToUnit": "a", "name": "Captain", "size": 1, "bases": {"square": "25"},
			"rules": ["Hero", "Tough(3)"] + (["Versatile Reach"] if captain_reaches else [])}]}, 1)
	_guards = armies.get_game_unit(army.units[0])
	for member: GameUnit in _members():
		member.unit_properties["faction_folder"] = "sky_city_dwarves"   # the faction whose Versatile Reach reads +2"
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 5000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var tray: RegimentTray = armies.regiments[_guards.unit_id].tray
	tray.global_position = Vector3(-10.0 * INCH, tray.global_position.y, 0.0)
	_foe = _t.unit("aofr", 2, "Target", 1, 6, 8.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1,
		"rules": []}, foe_rules)
	for i in 3:
		await get_tree().physics_frame
		var off := gap_in - float(CoreActivation.nearest_pair(_guards, _foe).get("gap", INF))
		_foe.models[0].node.global_position.x += off * INCH
	await get_tree().physics_frame
	assert_float(float(CoreActivation.nearest_pair(_guards, _foe).get("gap", INF))).is_equal_approx(gap_in, 0.1)


func _members() -> Array:
	return [_guards] + _guards.get_attached_heroes()


func _named() -> GameUnit:
	return ChargeHint.foe_for_capped_drag([_guards.models[0].node], _t.main.opr_army_manager.get_all_game_units(),
		_t.main.movement_range_controller, WALKED, _t.main.solo_controller)


func test_reach_that_the_joined_hero_lacks_names_no_enemy_the_block_cannot_reach() -> void:
	await _block_facing(7.0, false)
	assert_int(_guards.get_attached_heroes().size()).is_equal(1)
	assert_object(_named()).override_failure_message("13\" is past the 12\" the block has").is_null()


func test_reach_that_every_member_has_reaches_the_enemy_at_thirteen_inches() -> void:
	await _block_facing(7.0)
	assert_object(_named()).override_failure_message("6\" walked, 7\" to go, 14\" in all").is_same(_foe)


func test_a_shrouded_enemy_is_named_as_far_as_the_block_may_really_charge() -> void:
	await _block_facing(4.0, true, ["Melee Shrouding"])
	assert_object(_named()).override_failure_message("12\" + 2\" - 3\" reaches 10\"").is_same(_foe)
	_foe.models[0].node.global_position.x += 1.5 * INCH
	await get_tree().physics_frame
	assert_object(_named()).override_failure_message("11.5\" is past the cut band").is_null()


## Co-op: the other human seat is a partner, not a foe.
func test_a_partners_unit_is_never_named() -> void:
	await _block_facing(4.0)
	assert_object(_named()).is_same(_foe)
	var coop: bool = _t.main.solo_coop_table
	var seats: Dictionary = _t.main.solo_ai_slots
	_t.main.solo_coop_table = true
	_t.main.solo_ai_slots = {3: true}
	assert_object(_named()).is_null()
	_t.main.solo_coop_table = coop
	_t.main.solo_ai_slots = seats
