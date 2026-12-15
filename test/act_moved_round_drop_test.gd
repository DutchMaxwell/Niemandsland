extends GdUnitTestSuite
## Ruling R2 (army books 3.6.1, epoch 110): the not-moved rules (Guarded, Stealth, Valiant, Warding, Shrouding) read the round a
## unit last moved during its OWN activation - `unit_properties["act_moved_round"]`, handed to the core in the act state
## (`AiActRecorder._ledger_of`). The core stamps every move it executes; a player's own drag on the table is the other writer.
## Without it a human unit that moved still read "not moved" at 110 and kept every not-moved benefit.
##
## The stamp is written the way the game writes it: a real drop through `main.gd` (`_on_units_dropped`).

const MAIN := preload("res://scripts/main.gd")
const NetworkManagerScript := preload("res://scripts/network_manager.gd")

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests: restore
	CoreActivation.replace_pick = {}


func _fixture() -> Dictionary:
	var main: Node3D = auto_free(MAIN.new())
	var objects: ObjectManager = auto_free(ObjectManager.new())
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit: GameUnit = auto_free(GameUnit.new())
	unit.unit_id = "own_unit"
	unit.unit_properties = {"player_id": 1, "name": "Own Unit"}
	var model: Node3D = auto_free(Node3D.new())
	model.set_meta("game_unit", unit)
	objects._selected_objects = [model]
	main.object_manager = objects
	main.opr_army_manager = army
	army.start_game()
	return {"main": main, "unit": unit, "model": model}


func _drop(f: Dictionary) -> void:
	(f["main"] as Node3D)._on_units_dropped([{"node": f["model"], "inches": 4.0}])


func test_a_players_own_drag_is_an_own_activation_move() -> void:
	var f := _fixture()
	_drop(f)
	assert_int(int((f["unit"] as GameUnit).unit_properties.get("act_moved_round", -1))) \
		.override_failure_message("a human unit that moved still reads 'not moved': Warding / Stealth / Guarded keep holding at 110") \
		.is_equal(1)


func test_the_act_state_carries_the_stamp_from_110_only() -> void:
	var f := _fixture()
	_drop(f)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_110_EDITION_361
	assert_int(int(AiActRecorder._ledger_of(f["unit"] as GameUnit).get("act_moved_round", -1))).is_equal(1)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_110_EDITION_361 - 1
	assert_bool(AiActRecorder._ledger_of(f["unit"] as GameUnit).has("act_moved_round")).is_false()


func test_placing_a_unit_after_another_units_push_or_fall_is_no_own_move() -> void:
	var f := _fixture()
	CoreActivation.replace_pick = {"unit": f["unit"], "out": []}
	_drop(f)
	assert_bool((f["unit"] as GameUnit).unit_properties.has("act_moved_round")) \
		.override_failure_message("a place after a push is a move in ANOTHER unit's activation (ruling R2)").is_false()


func test_a_click_and_a_deployment_drag_stamp_nothing() -> void:
	var f := _fixture()
	(f["main"] as Node3D)._on_unit_moved()
	assert_bool((f["unit"] as GameUnit).unit_properties.has("act_moved_round")).is_false()
	(f["main"] as Node3D)._on_units_dropped([{"node": f["model"], "inches": 0.05}])
	assert_bool((f["unit"] as GameUnit).unit_properties.has("act_moved_round")).is_false()


func test_the_other_table_receives_the_stamp() -> void:
	assert_bool(NetworkManagerScript.SYNCABLE_UNIT_PROPERTIES.has("act_moved_round")) \
		.override_failure_message("MP: the joiner's core would read the unit as not moved").is_true()


func test_a_take_back_restores_the_stamp() -> void:
	var f := _fixture()
	var main := f["main"] as Node3D
	var unit := f["unit"] as GameUnit
	var model := f["model"] as Node3D
	var trails: MoveTrails = auto_free(MoveTrails.new())
	var undo: UndoManager = auto_free(UndoManager.new())
	main.move_trails = trails
	main.undo_manager = undo
	model.global_position = Vector3(0.2, 0, 0)
	var moves := [{"node": model, "from": Vector3.ZERO, "to": model.global_position,
		"from_raw": Vector3.ZERO, "from_rot": 0.0, "inches": 0.2 / 0.0254,
		"path": PackedVector2Array([Vector2.ZERO, Vector2(0.2, 0)]),
		"radius_m": 0.0125, "drop_id": 1}]
	main._on_trails_dropped(moves, true)
	main._on_units_dropped(moves)
	assert_int(int(unit.unit_properties.get("act_moved_round", -1))).is_equal(1)
	undo.undo_for(0)
	assert_bool(unit.unit_properties.has("act_moved_round")).is_false()


class DropProbe:
	var seen := PackedFloat64Array()

	func human_drop_stamps(inches: PackedFloat64Array, _placement: bool) -> Dictionary:
		seen = inches
		return {"placement": false, "indices": PackedInt64Array()}


func test_the_core_can_withhold_both_stamps_for_an_ordinary_drop() -> void:
	var f := _fixture()
	var real := AiEv.core
	var probe := DropProbe.new()
	AiEv.core = probe
	_drop(f)
	AiEv.core = real
	assert_that(probe.seen).is_equal(PackedFloat64Array([4.0]))
	assert_bool(f.unit.unit_properties.has("moved_round")).is_false()
	assert_bool(f.unit.unit_properties.has("act_moved_round")).is_false()


func test_a_mixed_drop_uses_actual_inches_and_excludes_the_exact_click_boundary() -> void:
	var f := _fixture()
	var g := _fixture()
	var moves := [{"node": f.model, "inches": 0.1, "arc_in": 4.0}, {"node": g.model, "inches": 0.100000001}]
	CoreActivation.replace_pick = {"unit": f.unit, "out": []}
	await SoloHarness.drop(f.main, [moves[1], moves[0]])
	CoreActivation.replace_pick = {}
	assert_bool(g.unit.unit_properties.has("moved_round")).is_false()
	assert_bool(g.unit.unit_properties.has("act_moved_round")).is_false()
	await SoloHarness.drop(f.main, moves)
	for key in ["moved_round", "act_moved_round"]:
		assert_bool(f.unit.unit_properties.has(key)).is_false()
		assert_int(g.unit.unit_properties.get(key, -1)).is_equal(1)
