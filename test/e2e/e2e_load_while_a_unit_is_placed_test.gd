extends GdUnitTestSuite
## A rule brings a unit of the guest to the table (Split, the Reinforcement return) and the guest is asked where it goes. When the host
## loads a file meanwhile, no unit of the old game appears in the loaded one. Control: when only the guest's connection is lost, the unit
## still comes, on the automatic spots.
## Real: the main scene, the rule's own door, the file through the Load dialog's hand-over, the guest's seat freed by the link's own handler.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const SAVE := "user://placed_unit.nml"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _units() -> Array:
	var all: Array = _t.main.opr_army_manager.get_all_game_units().map(func(u: GameUnit) -> String: return "%s %d" % [u.get_name(), u.get_alive_count()])
	all.sort()
	return all


## The guest's unit with `rule`, and the book its Split unit is read from.
func _carrier(rule: String) -> GameUnit:
	var manager: OPRArmyManager = _t.main.opr_army_manager
	var army := OPRApiClient.OPRArmy.new()
	army.army_id = "placed_fixture"
	army.game_system_abbrev = "gf"
	army.faction_folder = "daemons_of_change" if rule.begins_with("Split") else "ratmen_clans"
	manager.armies[2] = army
	manager.api_client._army_books[army.army_id] = {"units": [{"id": "hatchlings", "name": "Hatchlings", "size": 3,
		"quality": 5, "defense": 5, "specialRules": [], "equipment": [{"name": "Claws", "range": 0, "attacks": 1}]}]}
	var profile := OPRApiClient.OPRUnit.new()
	profile.name = "Carrier"
	profile.size = 2
	profile.quality = 4
	profile.defense = 4
	profile.game_system = "gf"
	profile.base_size_round = 25
	profile.special_rules.assign([rule])
	return manager.create_runtime_unit({"opr_unit": profile, "faction_folder": army.faction_folder}, 2, [Vector3.ZERO, Vector3(0.05, 0, 0)], "fixture")


func _save() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


func _until(cond: Callable) -> bool:
	var end := Time.get_ticks_msec() + 15000
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return cond.call()


@warning_ignore("unused_parameter")
func test_a_unit_that_waits_for_its_place_stays_with_its_table(rule: String, carriers: int, then: String, test_parameters := [
		["Split(Hatchlings [3])", 1, "load"], ["Reinforcement", 1, "load"], ["Reinforcement", 2, "load"],
		["Split(Hatchlings [3])", 1, "guest leaves"], ["Reinforcement", 1, "guest leaves"]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.main.opr_army_manager.current_round = 2
	_t.unit("gf", 1, "Foe", 1, 12, 14.0, 0.0)
	var carrier := _carrier(rule)
	var due: Array[GameUnit] = [carrier]
	if carriers == 2:
		due.append(_carrier(rule))
	if rule == "Reinforcement":
		due.back().unit_properties["reinforcement_due_round"] = 2   # due in the file too: a load is no round start
	_save()
	if carriers == 2:   # the round start brings one after the other; in the file only the second one is due, and waits for its own round start
		carrier.unit_properties["reinforcement_due_round"] = 2
	var saved := _units()
	_t.seat_guest(20.0)
	var done := [false]
	(func() -> void:
		var died: Array[ModelInstance] = []
		for unit in due:
			for m in unit.get_alive_models():
				(m as ModelInstance).apply_damage(1)
				died.append(m)
		if rule == "Reinforcement":
			await ArrivalFacade.reinforcement_round_start(_t.main, 2)
		else:
			await SoloHarness.remove_dead(_t.main, carrier, died, 2)
		done[0] = true).call()
	var asked := func() -> Array: return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")
	var until := Time.get_ticks_msec() + 8000
	while (asked.call() as Array).is_empty() and not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int((asked.call() as Array).size()).override_failure_message("the guest is asked for the place: %s" % [_t.lines]).is_equal(1)
	var before: int = _t.lines.size()
	if then == "load":
		await SoloHarness.load_file(_t.main, SAVE)
	else:
		_t.guest_leaves()
	until = Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
	var said := "\n".join(_t.lines.slice(before))
	assert_bool(done[0]).override_failure_message("the old rule still runs\n" + said).is_true()
	assert_int((asked.call() as Array).size()).override_failure_message("the guest is asked again\n" + said).is_equal(1)
	if then == "load":
		assert_array(_units()).override_failure_message("the loaded game holds %s, the file %s\n%s" % [_units(), saved, said]).is_equal(saved)
		assert_int(_t.lines.slice(before).filter(func(l: String) -> bool: return l.contains("the table was loaded anew")).size()) \
			.override_failure_message(said).is_equal(1)
	else:
		assert_int(_units().size()).override_failure_message("no unit came: %s\n%s" % [_units(), said]).is_equal(saved.size() + 1)
	_t.net.human_slots = []


## The host's volley destroys the guest's unit, whose Split units (`rules` of them) wait for their place. After the load the old volley
## neither goes on nor tells the guest's table anything about a unit: there the ids name the loaded units.
@warning_ignore("unused_parameter")
func test_a_volley_that_waits_for_a_split_unit_ends_with_its_table(rules: int, test_parameters := [[1], [2]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.main.opr_army_manager.current_round = 2
	var shooter := _t.unit("gf", 1, "Shooter", 1, 12, 14.0, 0.0, {"name": "Cannon", "range_in": 24, "attacks": 40, "count": 1, "rules": ["AP(4)"]})
	var carrier := _carrier("Split(Hatchlings [3])")
	if rules == 2:
		carrier.unit_properties["special_rules"] = ["Split(Hatchlings [3])", "Split(Hatchlings [2])"]   # as a joined hero brings a second one
	_save()
	var saved := _units()
	_t.seat_guest(20.0)
	assert_bool(await _t.start(shooter)).is_true()
	var done := [false]
	(func() -> void:
		await _t.shoot(shooter, carrier)
		done[0] = true).call()
	var requests := func(kind: String) -> Array: return _t.net.wire.filter(func(f: Dictionary) -> bool:
		return str(f["t"]) == "request_roll" and str(f["p"]["kind"]) == kind)
	assert_bool(await _until(func() -> bool: return not (requests.call("defense") as Array).is_empty())).override_failure_message("no save: %s" % [_t.lines]).is_true()
	var save: Dictionary = requests.call("defense")[0]["p"]
	var ones: Array = []
	ones.resize(int(save["count"]))
	ones.fill(1)
	_t.answer_owner(int(save["req"]), ones)
	assert_bool(await _until(func() -> bool: return not (requests.call("place") as Array).is_empty())).override_failure_message("no place asked: %s" % [_t.lines]).is_true()
	var before: int = _t.lines.size()
	await SoloHarness.load_file(_t.main, SAVE)
	var sent: int = _t.net.wire.size()
	await get_tree().create_timer(2.0).timeout
	var said := "\n".join(_t.lines.slice(before))
	assert_bool(done[0]).override_failure_message("the old volley still runs\n" + said).is_true()
	assert_array(_units()).override_failure_message(said).is_equal(saved)
	assert_int((requests.call("place") as Array).size()).override_failure_message("the guest is asked again\n" + said).is_equal(1)
	assert_int(_t.lines.slice(before).filter(func(l: String) -> bool: return l.contains("the table was loaded anew")).size()) \
		.override_failure_message(said).is_equal(1)
	var ids: Array = _t.main.opr_army_manager.game_units.keys()
	assert_array(_t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" and ids.has(f["p"].get("a", [null])[0]))) \
		.override_failure_message("the old volley tells the guest's table: %s" % [_t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool:
			return str(f["t"]) == "rpc" and not str(f["p"]["m"]).begins_with("sync_c"))]).is_empty()
	_t.net.human_slots = []
