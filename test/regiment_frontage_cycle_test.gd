extends GdUnitTestSuite
## Frontage-cycle hotkey (B): OPRArmyManager.cycle_selected_regiment_frontage
## walks the selected RegimentTray blocks through the frontage cycle (5 -> 4 -> 3 ->
## 2 -> 1 -> 5, AoF:R v3.5.1 p.6 "Unit Formations"), re-ranks the block in place,
## syncs the Regiment companion + unit_properties, and pushes an undoable
## FrontageAction. No network (single-player path); MP is exercised by the soak harness.

const CELL := 0.025
const APPROX := Vector3(0.0001, 0.0001, 0.0001)

const OPRArmyManagerScript = preload("res://scripts/opr_army_manager.gd")


class _ObjectManagerStub:
	extends Node3D
	var _object_counter := 0


class _FakeFrontageCore:
	extends RefCounted

	func regiment_frontage(_models: int) -> int:
		return 4

	func regiment_block_seats(
		_host: Vector2,
		_n: int,
		_start: int,
		_heroes: PackedVector2Array,
		_frontage: int,
		_epoch: int
	) -> Dictionary:
		return {}


func _fps(n: int) -> Array:
	var a: Array = []
	for i in range(n):
		a.append(Vector2(CELL, CELL))
	return a


func _game_unit(n: int, unit_id: String = "test_regiment") -> GameUnit:
	var gu := GameUnit.new()
	gu.unit_id = unit_id
	gu.unit_properties = {"base_width_mm": 25, "base_depth_mm": 25, "regiment_mode": true}
	for i in range(n):
		var mi := ModelInstance.new()
		var node := Node3D.new()
		add_child(node)
		auto_free(node)
		mi.node = node
		mi.is_alive = true
		mi.unit = gu
		gu.models.append(mi)
	return gu


func _tray() -> RegimentTray:
	var t := RegimentTray.new()
	add_child(t)
	return auto_free(t)


## Minimal OPRArmyManager wired for single-player (no network, no undo) cycle tests.
func _army_manager() -> OPRArmyManager:
	var om: Node3D = auto_free(_ObjectManagerStub.new())
	om.name = "ObjectManager"
	add_child(om)
	var am: OPRArmyManager = auto_free(OPRArmyManagerScript.new())
	am.name = "OPRArmyManager"
	om.add_child(am)
	am.object_manager = om
	return am


## Build a formed regiment (tray + Regiment companion set) for `gu` at `frontage`.
func _formed_regiment(am: OPRArmyManager, gu: GameUnit, frontage: int) -> RegimentTray:
	var members := RegimentTray.collect_members(gu)
	var tray := _tray()
	tray.form(members.nodes, members.footprints, frontage)
	var regiment := Regiment.new(gu, tray, frontage)
	tray.set_meta("regiment", regiment)
	gu.unit_properties["frontage"] = frontage
	am.regiments[gu.unit_id] = regiment
	return tray


# ===== cycle_selected_regiment_frontage =====


func test_cycle_advances_frontage_and_reranks() -> void:
	var am := _army_manager()
	var gu := _game_unit(10)
	var tray := _formed_regiment(am, gu, 5)

	var cycled: int = am.cycle_selected_regiment_frontage([tray])
	assert_int(cycled).is_equal(1)
	assert_int(tray.frontage).is_equal(4)
	assert_int(int(gu.unit_properties["frontage"])).is_equal(4)
	# The Regiment companion is kept in sync.
	var regiment := tray.get_meta("regiment") as Regiment
	assert_int(regiment.frontage).is_equal(4)
	# Models re-laid at frontage 4 (two rows of 4 + 2, centred rear rank).
	var offs := RegimentFormation.local_offsets(_fps(10), 4)
	assert_vector((gu.models[0].node as Node3D).position).is_equal_approx(offs[0], APPROX)


func test_cycle_wraps_from_one_to_five() -> void:
	var am := _army_manager()
	var gu := _game_unit(10)
	var tray := _formed_regiment(am, gu, 1)

	am.cycle_selected_regiment_frontage([tray])
	assert_int(tray.frontage).is_equal(5)


func test_cycle_skips_non_regiment_selection() -> void:
	var am := _army_manager()
	var gu := _game_unit(10)
	var tray := _formed_regiment(am, gu, 5)
	# A loose Node3D in the selection must be ignored, the regiment still cycled.
	var loose: Node3D = auto_free(Node3D.new())
	add_child(loose)

	var cycled: int = am.cycle_selected_regiment_frontage([loose, tray])
	assert_int(cycled).is_equal(1)
	assert_int(tray.frontage).is_equal(4)


func test_cycle_no_op_when_only_one_live_model() -> void:
	var am := _army_manager()
	var gu := _game_unit(1)
	var tray := _formed_regiment(am, gu, 1)

	var cycled: int = am.cycle_selected_regiment_frontage([tray])
	assert_int(cycled).is_equal(0)
	assert_int(tray.frontage).is_equal(1)


func test_cycle_keeps_yaw_and_centre_before_epoch_200() -> void:
	_check_cycle_anchor(199)


func test_cycle_keeps_yaw_and_front_from_epoch_200() -> void:
	_check_cycle_anchor(200)


func _check_cycle_anchor(epoch: int) -> void:
	var previous := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var am := _army_manager()
	var gu := _game_unit(10)
	var tray := _formed_regiment(am, gu, 5)
	tray.global_position = Vector3(1.5, 0.0, -2.0)
	tray.rotation.y = 0.75
	var pos_before := tray.global_position
	var rot_before := tray.rotation.y
	var front_before: Vector3 = tray.core_pose().anchor

	am.cycle_selected_regiment_frontage([tray])
	AiActRecorder.rules_epoch = previous

	assert_int(tray.frontage).is_equal(4)
	if epoch < 200:
		assert_vector(tray.global_position).is_equal_approx(pos_before, APPROX)
	else:
		# Ten models form three ranks instead of two. The centre moves back half a base.
		assert_vector(tray.core_pose().anchor).is_equal_approx(front_before, APPROX)
		var centre := pos_before - tray.facing_dir() * (CELL / 2)
		assert_vector(tray.global_position).is_equal_approx(centre, APPROX)
	assert_float(tray.rotation.y).is_equal_approx(rot_before, 0.0001)


# ===== FrontageAction (undo/redo) =====


func test_frontage_action_undo_restores_width() -> void:
	var am := _army_manager()
	var gu := _game_unit(10)
	var tray := _formed_regiment(am, gu, 5)

	var action := UndoManager.FrontageAction.new(tray, gu, 5, 3, null, 0)
	action.redo()
	assert_int(tray.frontage).is_equal(3)
	action.undo()
	assert_int(tray.frontage).is_equal(5)
	assert_int(int(gu.unit_properties["frontage"])).is_equal(5)


func test_frontage_action_redo_reapplies_width() -> void:
	var am := _army_manager()
	var gu := _game_unit(10)
	var tray := _formed_regiment(am, gu, 5)

	var action := UndoManager.FrontageAction.new(tray, gu, 5, 2, null, 0)
	action.redo()
	assert_int(tray.frontage).is_equal(2)
	action.undo()
	assert_int(tray.frontage).is_equal(5)
	action.redo()
	assert_int(tray.frontage).is_equal(2)
	# Regiment companion stayed in sync through redo.
	var regiment := tray.get_meta("regiment") as Regiment
	assert_int(regiment.frontage).is_equal(2)


# ===== book formation (3.5.1 and 3.6.1 alike) =====


func test_the_core_door_answers_the_book_frontage() -> void:
	var core: Object = CoreActivation.rules_core()
	(
		assert_bool(core != null and core.has_method("regiment_frontage"))
		. override_failure_message("the core has no regiment_frontage door")
		. is_true()
	)
	if core == null or not core.has_method("regiment_frontage"):
		return
	for pair in [[10, 5], [6, 3], [15, 5]]:
		(
			assert_int(int(core.call("regiment_frontage", pair[0])))
			. override_failure_message("%d models" % pair[0])
			. is_equal(pair[1])
		)


func test_form_regiment_takes_its_frontage_from_the_core_door() -> void:
	var am := _army_manager()
	var gu := _game_unit(10)
	var real_core: Object = AiEv.core
	AiEv.core = _FakeFrontageCore.new()
	var regiment: Regiment = am.form_regiment(gu)
	AiEv.core = real_core
	assert_object(regiment).is_not_null()
	if regiment == null:
		return
	(
		assert_int((regiment.tray as RegimentTray).frontage)
		. override_failure_message("form_regiment ignored the core door")
		. is_equal(4)
	)


func test_form_regiment_stands_in_the_book_formation() -> void:
	var am := _army_manager()
	for shape in [[10, 5, 2], [6, 3, 2], [15, 5, 3]]:
		var gu := _game_unit(shape[0], "book_%d" % shape[0])
		var regiment: Regiment = am.form_regiment(gu)
		assert_object(regiment).is_not_null()
		if regiment == null:
			continue
		var tray := regiment.tray as RegimentTray
		(
			assert_int(tray.frontage)
			. override_failure_message("%d models frontage" % shape[0])
			. is_equal(shape[1])
		)
		(
			assert_int(RegimentFormation.rank_count(shape[0], tray.frontage))
			. override_failure_message("%d models ranks" % shape[0])
			. is_equal(shape[2])
		)
