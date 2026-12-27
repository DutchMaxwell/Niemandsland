extends GdUnitTestSuite
## Sort Table with regiments: each movement tray goes home once, its ranks closed again, every model and a joined Hero
## at the place the import gave them. Real: the main scene, the list import, the Sort Table button and its question, the
## other table's receive door and Ctrl+Z.

const Import := preload("res://test/support/army_import_flow.gd")

var _t: SkirmishTable
var _units: Array[GameUnit] = []
var _home := {}


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_units.clear()
	_home.clear()


func _tray(gu: GameUnit) -> RegimentTray:
	return _t.main.opr_army_manager.regiments[gu.unit_id].tray


## Where the block stands: the tray, its facing, and every living model of it and of its Hero.
func _stand(gu: GameUnit) -> Array:
	var tray := _tray(gu)
	var out := [tray.global_position, Vector3(0, wrapf(tray.rotation.y, -PI, PI), 0)]
	for m: ModelInstance in gu.get_alive_models_with_attached():
		out.append(m.node.global_position)
	return out


## Two blocks imported as a list, ten Guards with a joined Hero on a 50 mm base and ten Spears; then both are somewhere
## else and turned, and the Spears have lost three.
func _table(epoch := 0) -> void:
	_t = await SkirmishTable.boot(self, "H")
	if epoch > 0:
		_t.need_epoch(epoch)
	var armies: OPRArmyManager = _t.main.opr_army_manager
	armies.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var army := armies.api_client.build_army_offline({"gameSystem": "aofr", "name": "Patrol", "units": [
		{"id": "a", "selectionId": "a", "name": "Guards", "size": 10, "bases": {"square": "25"}},
		{"id": "h", "selectionId": "h", "name": "Captain", "size": 1, "bases": {"square": "50"}, "joinToUnit": "a",
			"rules": ["Hero", "Tough(3)"]},
		{"id": "b", "selectionId": "b", "name": "Spears", "size": 10, "bases": {"square": "25"}}]})
	army.player_id = 1
	await Import.accept(_t.main, army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.6).timeout
	_units.assign([armies.get_game_unit(army.units[0]), armies.get_game_unit(army.units[army.units.size() - 1])])
	for gu in _units:
		_home[gu] = _stand(gu)
	for i in 2:
		_tray(_units[i]).global_position = Vector3(-0.2 + 0.4 * i, _tray(_units[i]).global_position.y, 0.1)
		_tray(_units[i]).rotation.y += 0.6 + 2.0 * i
	armies.apply_regiment_wounds(armies.regiments[_units[1].unit_id], 3)
	assert_int(_units[1].get_alive_count()).is_equal(7)


func _assert_home(label: String) -> void:
	for gu in _units:
		var now := _stand(gu)
		var was: Array = _home[gu]
		assert_int(now.size()).override_failure_message("%s: %s models" % [label, gu.get_name()]).is_equal(was.size())
		for i in mini(now.size(), was.size()):
			assert_vector(now[i]).override_failure_message("%s: %s %s is %s, at import %s" % [label, gu.get_name(),
				["tray", "facing"][i] if i < 2 else "model %d" % (i - 2), now[i], was[i]]) \
				.is_equal_approx(was[i], Vector3.ONE * 0.002)


func _sorted() -> void:
	await get_tree().create_timer(3.0).timeout


func test_the_button_brings_each_block_home_once() -> void:
	await _table()
	_t.main.sort_table_btn.pressed.emit()
	await _t.runner.simulate_frames(2)
	(_t.main._action_confirm_card as PromptCard).resolve(true)
	await _sorted()
	_assert_home("sorted")
	assert_int(_t.main.opr_army_manager.regiments[_units[1].unit_id].wounds_taken).is_equal(0)
	_t.main.undo_manager.undo()   # an older step taken back never pulls a block apart
	await get_tree().create_timer(1.0).timeout
	_assert_home("after Ctrl+Z")


## Also at the epoch whose Hero seats turn with the tray (the released one lays a large base in a row of its own).
func test_the_other_table_sorts_its_blocks_the_same_way(epoch: int, test_parameters := [[0], [222]]) -> void:
	await _table(epoch)
	_t.main._on_remote_sort_table()
	await _sorted()
	_assert_home("received")


## The table is replaced while the blocks are still on their way: no tray stays behind.
func test_a_table_cleared_during_the_sort_strands_no_tray() -> void:
	await _table()
	_t.main._on_remote_sort_table()
	await _t.runner.simulate_frames(3)
	await _t.main._do_clear_all()
	await _sorted()
	assert_int(get_tree().get_nodes_in_group(RegimentTray.GROUP).size()).is_equal(0)
