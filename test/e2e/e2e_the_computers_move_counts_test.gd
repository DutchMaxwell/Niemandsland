extends GdUnitTestSuite
## A computer unit that moved in its own activation has moved, whether it shot afterwards or not, and leaving a transport is such a
## move (GF / AoF Core Rules v3.6.1, Transport). The rules that hold only for who has not moved read that mark, for the squad and
## for its joined Hero. Real: the main scene, the computer's whole activation, the player's shot at it.

var _t: SkirmishTable
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The computer's squad (with a Hero when `joined`), alone or aboard a truck, and the player's unit `gap` inches away. `does`: it
## shoots after its move, has swords only and "walks", "holds" as the lesson makes it, or has not acted yet ("waits").
func _table(sys: String, joined: bool, aboard: bool, gap: float, does: String, online := false, dash := false) -> GameUnit:
	_t = await SkirmishTable.boot(self, "S")
	var main = _t.main
	if online:   # a room with this computer seat: the table and the controller share one net, as in a game
		_t.net = auto_free(SkirmishTable.WireNet.new())
		_t.net.is_host = true
		_t.net.army_manager = main.opr_army_manager
		main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		main.network_manager = _t.net
		main.radial_menu_controller.network_manager = _t.net
		main.solo_controller.network_manager = _t.net
	var tray := Node3D.new()
	main.add_child(tray)
	main.opr_army_manager.army_trays[2] = tray
	var gun := {"name": "Sword" if does == "walks" else "Rifle", "range_in": 0 if does == "walks" else 12, "attacks": 2, "count": 3, "rules": []}
	var squad := _t.unit(sys, 2, "Squad", 3, 1, -20.0, 0.0, gun, ["Screened"])
	squad.unit_properties["faction_folder"] = "change_disciples"
	if dash:
		squad.unit_properties.merge({"special_rules": ["Dash"], "faction_folder": "custodian_brothers"}, true)
	if joined:
		var hero := _t.unit(sys, 2, "Hero", 1, 3, -20.0, 1.5, gun, ["Screened"])
		hero.unit_properties["faction_folder"] = "change_disciples"
		EquipmentDistributor.attach_hero_to_unit(hero, squad)
	if aboard:
		var truck := _t.unit(sys, 2, "Truck", 1, 6, -22.0, 0.0, {}, ["Transport(11)"])
		truck.activate(1)
		assert_bool(main.opr_army_manager.set_unit_embarked(squad, truck, true)).is_true()
	_foe = _t.unit(sys, 1, "Foe", 3, 3, -20.0 + gap, 0.0, {"name": "Cannon", "range_in": 48, "attacks": 1, "count": 3, "rules": []})
	main.seed_tray_rng(7)
	main.solo_controller.lesson_hold = does == "holds"
	if gap > 20.0:   # something to march for
		main.solo_controller.objectives_provider = func() -> Array: return [Vector3(-8.0 * SkirmishTable.INCH, 0.0, 0.0)]
	if does != "waits":
		assert_object(await main._solo_activate_one_ai()).is_same(squad)
	return squad


func _marks(squad: GameUnit) -> Array:
	return ([squad] + squad.get_attached_heroes()).map(func(u: GameUnit) -> Array:
		return [int(u.unit_properties.get("moved_round", -1)), int(u.unit_properties.get("act_moved_round", -1))])


func test_every_member_that_moved_has_the_mark(sys: String, joined: bool, aboard: bool, gap: float, does: String, test_parameters := [
		["gf", false, true, 9.0, "shoots"], ["gf", true, true, 9.0, "shoots"], ["aof", true, true, 9.0, "shoots"],
		["aofr", true, true, 9.0, "shoots"], ["gf", true, false, 14.0, "shoots"],
		["gf", true, true, 38.0, "walks"], ["aof", false, true, 38.0, "walks"], ["aofr", true, true, 38.0, "walks"],
		["gf", true, false, 38.0, "walks"], ["aof", false, false, 38.0, "walks"], ["aofr", true, false, 38.0, "walks"],
		["aof", true, false, 7.0, "walks"], ["gf", true, false, 14.0, "holds"]]) -> void:
	var squad := await _table(sys, joined, aboard, gap, does)
	var said := "%s\n%s" % [_marks(squad), "\n".join(_t.lines)]
	if does == "shoots":
		assert_bool(_t.lines.any(func(line: String) -> bool: return line.begins_with("AI (Squad):"))).override_failure_message(said).is_true()
	for mark: Array in _marks(squad):
		assert_array(mark).override_failure_message(said).is_equal([-1, -1] if does == "holds" else [1, 1])


## Screened protects the squad until it has acted and moved, and not one shot longer.
func test_the_players_shot_at_it(does: String, aboard: bool, gap: float, test_parameters := [
		["waits", false, 38.0], ["holds", false, 38.0], ["walks", false, 38.0], ["walks", true, 38.0], ["shoots", true, 9.0]]) -> void:
	var squad := await _table("gf", false, aboard, gap, does)
	assert_bool(await _t.start(_foe)).is_true()
	_t.lines.clear()
	await _t.shoot(_foe, squad)
	var said := "\n".join(_t.lines)
	assert_str(said).contains("Foe")
	assert_bool(said.contains("Screened")).override_failure_message(said).is_equal(does in ["waits", "holds"])


## The other tables hear each mark of each member, and once, also when a Dash follows at the End.
func test_the_marks_go_over_the_wire_once(aboard: bool, gap: float, does: String, dash: bool, test_parameters := [
		[false, 38.0, "walks", false], [true, 38.0, "walks", false], [true, 9.0, "shoots", false], [false, 7.0, "walks", false],
		[true, 38.0, "walks", true], [false, 38.0, "walks", true]]) -> void:
	var squad := await _table("gf", true, aboard, gap, does, true, dash)
	assert_bool(_t.lines.any(func(line: String) -> bool: return line.begins_with("Dash: Squad rolled"))).override_failure_message("\n".join(_t.lines)).is_equal(dash)
	var sent := []
	for frame: Dictionary in _t.net.wire:
		if frame["p"] is Dictionary and str(frame["p"].get("m", "")) == "sync_unit_property" and str(frame["p"]["a"][1]) in ["moved_round", "act_moved_round"]:
			sent.append("%s %s %s" % frame["p"]["a"].slice(0, 3))
		if frame["p"] is Dictionary and str(frame["p"].get("m", "")) == "sync_unit_embark":   # who got out tells them with the exit
			var marks: Dictionary = frame["p"]["a"][3]["marks"]
			for id: String in marks:
				sent.append_array(["moved_round", "act_moved_round"].map(func(key: String) -> String: return "%s %s %s" % [id, key, marks[id][key]]))
	var wanted := []
	for member: GameUnit in [squad] + squad.get_attached_heroes():
		wanted.append_array(["%s moved_round 1" % member.unit_id, "%s act_moved_round 1" % member.unit_id])
	sent.sort()
	wanted.sort()
	assert_array(sent).override_failure_message("%s\n%s" % [sent, "\n".join(_t.lines)]).is_equal(wanted)


## The move is chosen here; the planner, the landing, the glide and the marks run as in play.
class Chooser extends SoloController:
	var step := Vector3.ZERO
	var gathers := false
	var turns := false

	func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
		var report := ActIntent.blank_report(unit).merged({"action": AiDecision.Action.ADVANCE, "to_objective": true}, true)
		if gathers:
			return _act_regroup(unit, report)
		if turns:   # an answer of the core that only turns the block, landed as every other walk
			var handle := CoreActivation.capture(get_parent(), true)
			var answer := CoreActivation.ask_move(self, handle, unit, CoreActivation.CAP_ADVANCE, unit_centre(unit) + step, null, 0.0)
			CoreActivation.land_move(self, unit, answer, 0.0, unit_centre(unit) + step)
			_core_node_ready().release(handle)
			return report.merged({"moved": true, "only_turned": answer.get("only_turned", false)}, true)
		execute_intent({"unit": unit, "action": AiDecision.Action.ADVANCE, "target": null, "goal": unit_centre(unit) + step, "band_in": 6.0,
			"to_objective": true, "enemy_dist_in": INF, "source": "ai"}, report)
		return report

	func _regroup_pick(_unit: GameUnit, _goal: Vector3) -> Dictionary:
		return {"answer": {"ok": false, "reason": "no room"}, "kind": CoreActivation.CAP_ADVANCE, "band_in": 0.0}


func _chooser() -> Chooser:
	var main = _t.main
	var sc := Chooser.new()
	main.add_child(sc)
	sc.setup(main.opr_army_manager, main.network_manager, main.movement_range_controller)
	main.solo_controller.queue_free()
	main.solo_controller = sc
	SoloHarness.start(main, [2], 1)
	sc.round_provider = func() -> int: return main.opr_army_manager.current_round
	return sc


func _both_marks(squad: GameUnit, moved: bool) -> void:
	assert_object(await _t.main._solo_activate_one_ai()).is_same(squad)
	for mark: Array in _marks(squad):
		assert_array(mark).override_failure_message("%s\n%s" % [_marks(squad), "\n".join(_t.lines)]).is_equal([1, 1] if moved else [-1, -1])


## Who stays where he was has moved for neither mark, whatever the plan was called. `inches`: the way to the goal.
func test_a_plan_without_a_move_marks_nobody(joined: bool, gathers: bool, inches: float, moved: bool, test_parameters := [
		[true, true, 0.0, false], [false, true, 0.0, false], [true, false, 0.05, false], [false, false, 0.05, false], [true, false, 3.0, true]]) -> void:
	var squad := await _table("gf", joined, false, 38.0, "waits")
	var sc := _chooser()
	sc.gathers = gathers
	sc.step = Vector3(inches * SkirmishTable.INCH, 0.0, 0.0)
	await _both_marks(squad, moved)
	assert_bool(_t.lines.any(func(line: String) -> bool: return line.contains("refused the regroup"))).is_equal(gathers)


## A block that only turns on the spot has held, its joined Hero too, although its outer figures stand elsewhere now.
func test_a_block_that_only_turns_marks_nobody(moved: bool, test_parameters := [[false], [true]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var am: OPRArmyManager = _t.main.opr_army_manager
	var army := am.api_client.build_army_offline({"gameSystem": "aofr", "name": "Patrol", "units": [
		{"id": "guards", "selectionId": "a", "name": "Guards", "size": 10, "bases": {"square": "25"}, "rules": ["Screened"]},
		{"id": "captain", "selectionId": "b", "joinToUnit": "a", "name": "Captain", "size": 1, "bases": {"square": "25"}, "rules": ["Hero", "Tough(3)", "Screened"]}]})
	army.player_id = 2
	am.armies[2] = army
	await am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var squad: GameUnit = am.unit_to_game_unit[army.units[0]]
	var tray: RegimentTray = am.regiments[squad.unit_id].tray
	tray.global_position = Vector3(0.0, tray.global_position.y, 0.0)
	assert_array(squad.get_attached_heroes()).has_size(1)
	var sc := _chooser()
	sc.turns = not moved
	sc.step = tray.facing_dir().rotated(Vector3.UP, deg_to_rad(45.0)) * (5.0 * SkirmishTable.INCH if moved else 0.01)
	var before := tray.rotation.y
	await _both_marks(squad, moved)
	assert_bool(bool(sc.last_report.get("only_turned", false))).is_equal(not moved)
	assert_float(absf(angle_difference(before, tray.rotation.y))).override_failure_message("fixture: the block did not turn").is_greater(0.1)


## The computer's paid start of a joined unit is each bearer's own roll from 249; before that the Hero's rule rolls nothing.
func test_the_computers_joined_start_is_paid_by_each_bearer(epoch: int, test_parameters := [[249], [248]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(epoch)
	var main = _t.main
	SoloHarness.pin_grade(main, 2, "finsternis")
	var tray := Node3D.new()
	main.add_child(tray)
	main.opr_army_manager.army_trays[2] = tray
	var sword := {"name": "Sword", "range_in": 0, "attacks": 2, "count": 3, "rules": []}
	var squad := _t.unit("gf", 2, "Squad", 3, 1, -20.0, 0.0, sword, ["Screened"])
	var hero := _t.unit("gf", 2, "Hero", 1, 3, -20.0, 1.5, sword, ["Screened", "Wolfborn"])
	for u in [squad, hero]:
		u.unit_properties["faction_folder"] = "wolf_brothers"
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	_t.unit("gf", 1, "Foe", 3, 3, -20.0 + 13.7, 0.0, {"name": "Cannon", "range_in": 48, "attacks": 1, "count": 3, "rules": []})
	main.seed_tray_rng(7)
	assert_object(await main._solo_activate_one_ai()).is_same(squad)
	var report: Dictionary = main.solo_controller.last_report
	var said := "%s\n%s" % [report, "\n".join(_t.lines)]
	var own: Variant = report.get("bounding_in", null)
	if epoch > 248:
		assert_bool(own is Dictionary).override_failure_message(said).is_true()
		assert_array((own as Dictionary).keys()).override_failure_message(said).is_equal([hero.unit_id])
		var rolled := int((own as Dictionary)[hero.unit_id])
		assert_int(rolled).override_failure_message(said).is_between(1, 3)
		assert_str("\n".join(_t.lines)).override_failure_message(said).contains("Wolfborn: Hero +%d\" on every move band this activation" % rolled)
		assert_int(int(report.get("action", -1))).override_failure_message(said).is_equal(AiDecision.Action.CHARGE)
	else:
		assert_bool(own != null).override_failure_message(said).is_false()
		assert_bool("\n".join(_t.lines).contains("Wolfborn")).override_failure_message(said).is_false()
		assert_int(int(report.get("action", -1))).override_failure_message(said).is_not_equal(AiDecision.Action.CHARGE)
