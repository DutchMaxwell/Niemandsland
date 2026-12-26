extends GdUnitTestSuite
## A file is loaded while the player's own press still waits: Activate for the start's Reanimation or the Reckless Piercing card, End for
## the morale test behind the walk's Dangerous Terrain. The press ends with its table: no activation is open or begun, no unit is marked
## at either table, the turn is as the file says, and the loaded unit can be started.
## Real: the main scene, the card's Activate and End, the drag, the tray's dice, the file through the Load dialog's hand-over.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const SAVE := "user://press.nml"

var _t: SkirmishTable
var _enforced: bool


func before_test() -> void:
	_enforced = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforced
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _save() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


func _unit(called: String) -> GameUnit:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == called:
			return unit
	return null


func _until(cond: Callable, ms := 20000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return cond.call()


## Loads the file under the open wait and looks at the loaded table for three seconds.
func _load_and_look(old: GameUnit, name: String) -> void:
	var before: int = _t.lines.size()
	var sent: int = _t.net.wire.size() if _t.net != null else 0
	await SoloHarness.load_file(_t.main, SAVE)
	var turn: int = _t.main._hotseat_side_on_turn()
	await get_tree().create_timer(3.0).timeout
	var said := "\n".join(_t.lines.slice(before))
	assert_bool(CoreActivation.session_open(old.unit_id)).override_failure_message("the old unit's activation is open\n" + said).is_false()
	assert_array(_t.lines.slice(before).filter(func(l: String) -> bool: return l.contains("begins its activation") or l.contains("activated"))) \
		.override_failure_message(said).is_empty()
	assert_bool(_unit(name).is_activated).override_failure_message("the loaded unit is marked\n" + said).is_false()
	assert_int(_t.main._hotseat_side_on_turn()).override_failure_message("the turn changed\n" + said).is_equal(turn)
	if _t.net != null:
		assert_array(_t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_unit_activation")) \
			.override_failure_message("the other table is told of an activation\n" + said).is_empty()
	SoloHarness.instant(_t.main, true)
	assert_bool(await _t.start(_unit(name))).override_failure_message("the loaded unit cannot start\n" + said).is_true()


## Whether the start of the activation waits for `what`: the Reanimation pick, the dice, the Reckless Piercing card.
func _waits(what: String) -> bool:
	match what:
		"pick":
			return SoloHarness.model_pick_open(_t.main)
		"dice":
			return _t.main._solo_tray_busy
	return _t.main.get_children().any(func(n: Node) -> bool: return n is PromptCard and not n.is_queued_for_deletion())


## A room never asks for the Reanimation pick (the core picks): there the start waits for its dice.
@warning_ignore("unused_parameter")
func test_a_load_under_activate(seat: String, waits_for: String,
		test_parameters := [["H", "pick"], ["H", "dice"], ["O", "dice"], ["H", "card"], ["O", "card"]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.main.opr_army_manager.current_round = 2
	var system := "aof" if waits_for == "card" else "gf"
	var mine := _t.unit(system, 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Reckless Piercing" if waits_for == "card" else "Reanimation"])
	if waits_for == "card":
		mine.unit_properties["faction_folder"] = "daemons_of_war"
	_t.unit(system, 2, "Foe", 1, 12, 20.0, 0.0)
	(mine.models[2] as ModelInstance).apply_damage(3)
	(mine.models[1] as ModelInstance).wounds_current = 1
	_save()
	var ask := func(e: Dictionary) -> void:   # the dice roll at once, the question needs the table off the headless batch
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_t.main, false)
	if waits_for == "pick":
		assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1, 1, 1])).is_true()   # one success: the wounded model or the fallen one
		_t.main.battle_log.entry_added.connect(ask)
	else:
		SoloHarness.instant(_t.main, false)
	(func() -> void: await _t.start(mine)).call()
	assert_bool(await _until(_waits.bind(waits_for))).override_failure_message("nothing waits: %s" % [_t.lines]).is_true()
	if waits_for == "pick":
		_t.main.battle_log.entry_added.disconnect(ask)
	await _load_and_look(mine, "Mine")


## The move went farther than a Rush (Rapid Charge), so End tests the terrain and the morale beside the core's own End.
@warning_ignore("unused_parameter")
func test_a_load_under_end(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	GraphicsSettings.enforce_movement_limit = true
	_t = await SkirmishTable.boot(self, seat)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-7.0 * INCH, 0, 0))] = TerrainRules.TerrainType.DANGEROUS
	_t.unit("aofs", 2, "Near", 1, 12, 20.0, 0.0)
	var runner := _t.unit("aofs", 1, "Runner", 1, 3, -11.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}, ["Rapid Charge"])
	runner.unit_properties["faction_folder"] = "dark_elves"
	_t.unit("aofs", 1, "Friend", 1, 3, -11.0, -5.0)
	_save()
	assert_bool(await _t.start(runner)).is_true()
	await _t.walk(runner, 15.0, 0.0, CoreActivation.CAP_CHARGE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 6])).is_true()   # two of three wounds: at half, the morale test follows
	var slow := func(e: Dictionary) -> void:   # the terrain dice fall at once, the morale die rolls on the tray
		if str(e["text"]).contains("wounds from dangerous terrain"):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(slow)
	(func() -> void: await _t.end(runner)).call()
	assert_bool(await _until(func() -> bool: return _t.main._solo_tray_busy and not _t.main._solo_batch)).override_failure_message("no morale die: %s" % [_t.lines]).is_true()
	_t.main.battle_log.entry_added.disconnect(slow)
	await _load_and_look(runner, "Runner")
