extends GdUnitTestSuite
## The spell window belongs to the table it was opened on: a loaded file, Clear Table and the state a rejoin brings close it
## like the question cards, and nothing of the old cast starts afterwards.
## Real: the main scene, the caster's Cast wheel item, the file through the Load dialog's hand-over, the confirmed Clear Table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://spell_window.nml"
const SPELL := {"name": "Electric Tempest", "threshold": 2, "effect": "Synthetic effect: a test spell."}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _windows() -> Array:
	return _t.main.get_children().filter(func(n: Node) -> bool: return n is SpellPickerDialog and not n.is_queued_for_deletion())


## A caster of this table's player with one spell, an enemy far out of its reach, and the spell window open.
func _open_the_window(seat: String) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	var caster := _t.unit("gf", 1, "Caster", 1, 3, 0.0, 0.0, {}, ["Caster(2)"])
	caster.casts_current = 2
	_t.unit("gf", 2, "Foe", 1, 3, 40.0, 0.0)
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	var army := OPRApiClient.OPRArmy.new()
	api._extract_spells(army, {"spells": [SPELL]})
	_t.main.opr_army_manager._session_spells[1] = army.spells
	for model: ModelInstance in caster.models:
		model.node.add_to_group("selectable")
		model.node.add_to_group("opr_unit")
	assert_bool(await _t.start(caster)).override_failure_message("no activation: %s" % [_t.lines]).is_true()
	var radial: RadialMenuController = _t.main.radial_menu_controller
	radial.open_menu(Vector2(400, 300), [(caster.models[0] as ModelInstance).node])
	var menu := radial.radial_menu
	for i in menu._items.size():
		if menu._items[i].id == "solo_cast" and menu._items[i].enabled:
			menu._select_index(i)
			break
	await _t.runner.simulate_frames(4)
	assert_int(_windows().size()).override_failure_message("no spell window opened: %s" % [_t.lines]).is_equal(1)
	return caster


func _assert_the_window_is_gone(how: String) -> void:
	await _t.runner.simulate_frames(6)
	assert_array(_windows()).override_failure_message("the spell window is still open after %s" % how).is_empty()
	assert_bool(_t.main._solo_target_mode.is_empty()).override_failure_message("the old cast went on to its target after %s" % how).is_true()


func test_a_loaded_file_closes_the_spell_window(timeout := 120000) -> void:
	await _open_the_window("H")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await _assert_the_window_is_gone("a load")


func test_clear_table_closes_the_spell_window(timeout := 120000) -> void:
	await _open_the_window("H")
	await ReplacedTable.clear_table(_t.main)
	await _assert_the_window_is_gone("Clear Table")


func test_the_state_of_a_rejoin_closes_the_spell_window(timeout := 120000) -> void:
	await _open_the_window("O")
	_t.main._sync_state_to_peer(2)
	var state := {}
	for sent: Dictionary in _t.net.wire:
		if str(sent["t"]) == "sync_game_state":
			state = sent["p"]["state"]
	assert_bool(state.is_empty()).is_false()
	await _t.main._rpc_sync_game_state(state)
	await _assert_the_window_is_gone("the state of a rejoin")
