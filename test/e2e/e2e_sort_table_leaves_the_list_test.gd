extends GdUnitTestSuite
## Sort Table brings a unit back as its army list and its deployment made it: whatever the battle left on it is gone, also a mark that nobody has
## listed. What its player chose in the deployment stays, on a joined Hero too, for nobody asks for it again.
## Real: main.tscn, the list import, the menu's question and the press on it, the host's word as it arrives at a guest.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const Net := preload("res://scripts/network_manager.gd")
const NEW_MARK := "a_mark_that_nobody_has_listed"
const CHOSEN := {"command_picks": ["x"], "aura_picks": {"Stealth Aura": ["x"]}, "aura_picks_fixed": ["Stealth Aura"], "ambush_reserve": true,
	"mission_reserve": true, "vanguard_from": [0.1, 0.2]}
## The marks that are no number: the table reads them while it waits.
const SHAPES := {"spell_move_mod": {}, "aura_kept": {}, "bounding_roll": {}, "versatile_pick": {}, "spawn_offered_round": {}, "spawn_spent": {}, "start_landing": {},
	"limited_used": ["x"], "morale_owed": [], "hand_wounds": [5, 5], "caster_pick": [0, false]}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


func _row(id: String, called: String, size: int, rules := [], join := "") -> Dictionary:
	return {"id": id, "selectionId": id, "name": called, "size": size, "cost": 100, "quality": 4, "defense": 4, "rules": rules, "items": [],
		"upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [], "joinToUnit": join if join != "" else null}


## `seat`: "S" against the computer, "O" the host of a room, "G" its guest. Guards with their Captain, Riders beside a Box to ride in, and two enemies.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("a", "Guards", 5),
		_row("h", "Captain", 1, [{"name": "Hero"}, {"name": "Tough", "rating": 3}], "a"), _row("t", "Box", 1, [{"name": "Transport", "rating": 6}]),
		_row("r", "Riders", 3)]}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": "gf", "specialRules": [], "units": [
		_row("b", "Foe", 5, [{"name": "Ambush Re-Deployment"}]), _row("c", "Lurker", 1)]}, 2, seat == "S")
	if seat != "S":
		_t.main.object_manager._network_manager = _t.net
		_t.net.table_number.take_over(["room", 1])
	if seat == "G":
		_t.net.is_host = false
		_t.net.my_peer = 2
		_t.net.my_slot = 2
	await _t.runner.simulate_frames(3)


func _units() -> Array:
	return _t.main.opr_army_manager.get_all_game_units()


func _called(unit_name: String) -> GameUnit:
	return _units().filter(func(u: GameUnit) -> bool: return u.get_name() == unit_name)[0]


## The data of every unit, a joined unit named by its id. What is written down as "no" counts as absent, as everywhere in the game.
func _data() -> Dictionary:
	var out := {}
	for u: GameUnit in _units():
		for key: String in u.unit_properties:
			var value: Variant = u.unit_properties[key]
			if value is bool and not value:
				continue
			if key == "attached_heroes":
				value = value.map(func(h: GameUnit) -> String: return h.unit_id)
			out["%s: %s" % [u.get_name(), key]] = str(value.unit_id if value is GameUnit else value)
	return out


func _press_sort(seat: String) -> void:
	ReplacedTable.open_sort_question(_t.main)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.press_button("Sort Table")).override_failure_message("no question to press").is_true()
	if seat == "G":   # the wish of a guest: the host's word sorts
		_t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_sort_table", "a": [2, true, 1]}, _t.net.table_number.stamp()))
	await _t.runner.simulate_frames(4)


## Every mark that the game tells the other table, a few that stay here, and one of tomorrow, on every unit; a spell lends the Guards a rule, and the
## Riders ride.
func test_a_sort_leaves_the_list_and_the_deployment(seat: String, test_parameters := [["S"], ["O"], ["G"]]) -> void:
	await _table(seat)
	assert_bool(_called("Captain").is_attached()).override_failure_message("fixture: nobody has joined").is_true()
	for u: GameUnit in [_called("Guards"), _called("Captain")]:
		u.unit_properties.merge(CHOSEN.duplicate(true), true)
	var was := _data()
	for u: GameUnit in _units():
		for mark: String in Array(Net.SYNCABLE_UNIT_PROPERTIES) + Array(GameUnit.ROUND_MARKS) + ["utility_buff_round", "teleport_activation",
				"coordinate_bearer", "reanimation_aura_ended", NEW_MARK]:
			if not CHOSEN.has(mark) and mark != "ambush_redeploy_used":   # that one takes the reserve with it: a case of its own
				u.unit_properties[mark] = SHAPES[mark].duplicate() if SHAPES.has(mark) else 1
	_t.record_spell(_called("Guards"), "Blessing", {"kind": "buff", "grants_rule": "Furious"})
	assert_array([_called("Guards").get_special_rules().has("Furious (spell)"), SoloHarness.spell_mods_of(_t.main, _called("Guards")).size()]) \
		.override_failure_message("fixture: the spell lends nothing").is_equal([true, 1])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_called("Riders"), _called("Box"), true)).override_failure_message("fixture: nobody rides").is_true()
	await _press_sort(seat)
	var now := _data()
	var other := {}
	for key: String in was.merged(now):
		if was.get(key, "-") != now.get(key, "-"):
			other[key] = [was.get(key, "-"), now.get(key, "-")]
	assert_dict(other).override_failure_message("before the battle and after the sort: %s" % other).is_empty()
	assert_array(SoloHarness.spell_mods_of(_t.main, _called("Guards"))).override_failure_message("the spell still counts").is_empty()


## The two that players met: the losses the game had asked them to take off by hand, and the marks a Spotter had put on a target.
func test_no_hand_wounds_and_no_spot_marks_after_a_sort() -> void:
	await _table("S")
	var foe := _called("Foe")
	HandWounds.ask(_t.main, foe)
	_t.main._sync_unit_property(foe, "spot_markers", 2)
	assert_bool(HandWounds.is_open(_t.main, foe)).override_failure_message("fixture: not asked").is_true()
	await _press_sort("S")
	assert_array([HandWounds.is_open(_t.main, foe), foe.unit_properties.get("spot_markers", 0)]).is_equal([false, 0])


## The picks of a command group and the units set aside in the deployment, made through the game's own doors.
func test_the_choices_of_the_deployment_outlive_a_sort() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var army: OPRArmyManager = _t.main.opr_army_manager
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": "aofs", "specialRules": [], "units": [_row("a", "Band", 1, [{"name": "Banner"}]),
		_row("x", "Xan", 1), _row("y", "Yor", 1), _row("s", "Stalker", 1, [{"name": "Ambush"}])]}, 1)
	army.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	for pick in ["Xan", "Yor"]:
		CommandPicks.toggle(_t.main, _called("Band"), _called(pick))
	var aside := SoloController.set_aside_ambush(army, _units(), func(_u: GameUnit) -> bool: return false)
	army.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	var chosen := func() -> Array: return [CommandPicks.list_of(_called("Band"), ""), SoloController.unit_in_reserve(_called("Stalker"))]
	var was: Array = chosen.call()
	assert_array([was[0].size(), aside.size(), was[1]]).override_failure_message("fixture: %s" % [was]).is_equal([2, 1, true])
	await _press_sort("H")
	assert_array(chosen.call()).is_equal(was)


## What a table wrote on a unit before it saw the sort: a mark of the battle does not count any more, a choice of the deployment does.
func test_a_late_mark_of_the_battle_does_not_count(key: String, counts: bool, test_parameters := [["limited_used", false], ["hand_wounds", false],
		["dash_round", false], ["ambush_return_round", false], ["command_picks", true]]) -> void:
	await _table("O")
	var before: Array = _t.net.table_number.stamp()
	await _press_sort("O")
	_t.net._on_raw_command(2, MPCommand.encode("rpc", 1, {"m": "sync_unit_property", "a": [_called("Foe").unit_id, key, ["x"]]}, before))
	await _t.runner.simulate_frames(2)
	assert_bool(_called("Foe").unit_properties.has(key)).is_equal(counts)


## A message of `from` that was written before the sort, and comes after it.
func _late(from: int, what: String, args: Array, number: Array) -> void:
	_t.net._on_raw_command(from, MPCommand.encode("rpc", 1, {"m": what, "a": args}, number))
	await _t.runner.simulate_frames(2)


## A spell and the sort cross on the wire. At its caster's table the sort comes second (`from` 0), at the host's and at another guest's the spell does.
## All of them end without it.
func test_a_spell_that_crosses_a_sort_is_gone_at_every_table(seat: String, from: int, test_parameters := [["G", 0], ["O", 2], ["G", 3]]) -> void:
	await _table(seat)
	var before: Array = _t.net.table_number.stamp()
	_t.record_spell(_called("Guards"), "Blessing", {"kind": "buff", "grants_rule": "Furious"})
	var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_spell_mods")
	assert_int(told.size()).override_failure_message("fixture: the other tables hear nothing of the spell").is_equal(1)
	await _press_sort(seat)
	if from > 0:
		await _late(from, "sync_spell_mods", told[0].p.a, before)
	assert_array([_called("Guards").get_special_rules().has("Furious (spell)"), SoloHarness.spell_mods_of(_t.main, _called("Guards")).size(),
		_called("Guards").unit_properties.has("spell_records")]).is_equal([false, 0, false])


## Ambush Re-Deployment takes a unit off the table in the battle: after the sort it is no reserve. One that was held from the start still is.
func test_a_withdrawal_in_the_battle_is_no_choice_of_the_deployment(seat: String, test_parameters := [["S"], ["O"], ["G"]]) -> void:
	await _table(seat)
	var ruler: SoloController = SoloHarness.controller(_t.main)
	ruler.mission_reserve_set([_called("Lurker")])
	assert_int(ruler.ambush_redeploy_withdraw(_called("Foe"), 2)).override_failure_message("fixture: it does not leave").is_equal(3)
	await _press_sort(seat)
	var foe := _called("Foe").unit_properties
	assert_array([SoloController.unit_in_reserve(_called("Foe")), foe.has("ambush_return_round"), foe.has("ambush_redeploy_used"),
		SoloController.unit_in_reserve(_called("Lurker"))]).is_equal([false, false, false, true])
	assert_array(ruler.ambush_reserve.map(func(u: GameUnit) -> String: return u.get_name())) \
		.override_failure_message("the units its list still holds").is_equal(["Lurker"])


## The same withdrawal, told by a guest before the host's sort: no reserve either. Who was held stays held, and one that arrived has arrived.
func test_a_late_word_of_the_reserve(held: bool, said: bool, test_parameters := [[false, true], [true, true], [true, false]]) -> void:
	await _table("O")
	_t.net.remote_unit_visibility_updated.connect(Callable(_t.main, "_on_remote_unit_visibility_updated"))
	var heard := []
	_t.net.remote_unit_visibility_updated.connect(func(u: GameUnit, seen: bool, _reserve: bool) -> void: heard.append([u.get_name(), seen]))
	_called("Foe").unit_properties["ambush_reserve"] = held
	var before: Array = _t.net.table_number.stamp()
	await _press_sort("O")
	await _late(2, "sync_unit_visible", [_called("Foe").unit_id, true, said], before)
	assert_array(heard).override_failure_message("fixture: the word does not reach the table").is_equal([["Foe", true]])
	assert_bool(SoloController.unit_in_reserve(_called("Foe"))).is_equal(held and said)


## At a table played by hand a guest turns the round too. One that a sort has overtaken counts, but gives no spell points and no growth: at the
## guest's table the sort took them. A figure gives growth only on the table: it glides home for a moment, or a hand has put it there again.
func test_a_late_round_gives_nothing(late: bool, test_parameters := [[true], [false]]) -> void:
	await _table("O")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var foe := _called("Foe")
	foe.unit_properties.merge({"special_rules": ["Caster(2)", "Piercing Growth"], "faction_folder": "alien_hives"}, true)
	var before: Array = _t.net.table_number.stamp()
	await _press_sort("O")
	for i in foe.models.size():
		foe.models[i].node.global_position = Vector3(0.05 * i, 0.0, 0.0)
	assert_bool(SoloController.off_field(foe)).override_failure_message("fixture: not on the table").is_false()
	var round_no: int = _t.main.opr_army_manager.current_round
	await _late(2, "sync_round_advance", [], before if late else _t.net.table_number.stamp())
	assert_array([_t.main.opr_army_manager.current_round - round_no, foe.casts_current, foe.unit_properties.get("growth_piercing_growth", 0)]) \
		.is_equal([1, 2, 0] if late else [1, 4, 1])


## A unit that a rule made during the battle stands in no army list: it goes with its figures, and the computer does not wait for it. The table whose
## word sorts names it once, for the others too.
func test_a_unit_that_a_rule_made_leaves_with_a_sort(seat: String, test_parameters := [["S"], ["O"], ["G"]]) -> void:
	await _table(seat)
	var army: OPRArmyManager = _t.main.opr_army_manager
	var profile: OPRApiClient.OPRUnit = _called("Foe").source_data.duplicate_unit()
	profile.name = "Mites"
	var spots: Array = range(profile.size).map(func(i: int) -> Vector3: return Vector3(0.05 * i, 0.0, 0.3))
	var made: GameUnit = army.create_runtime_unit({"opr_unit": profile}, 2, spots, "spawn")
	var figures: Array = made.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var ruler: SoloController = SoloHarness.controller(_t.main)
	ruler.mission_reserve_set([made])
	assert_int(_units().size()).override_failure_message("fixture").is_equal(7)
	await _press_sort(seat)
	assert_array(_units().map(func(u: GameUnit) -> String: return u.get_name())).contains_exactly_in_any_order(
		["Guards", "Captain", "Box", "Riders", "Foe", "Lurker"])
	assert_array([figures.any(func(n: Variant) -> bool: return is_instance_valid(n)), ruler.ambush_reserve.size(),
		army.armies[2].units.has(profile) if army.armies.get(2) != null else false]).is_equal([false, 0, false])
	const LINE := "Sort Table: Mites leaves the table"
	assert_int(_t.count(LINE)).is_equal(0 if seat == "G" else 1)
	if seat == "O":
		assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_log_event" and f.p.a[1].begins_with(LINE)).size()) \
			.override_failure_message("the guest does not read it").is_equal(1)
