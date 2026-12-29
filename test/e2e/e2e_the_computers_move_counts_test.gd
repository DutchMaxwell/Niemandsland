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
func _table(sys: String, joined: bool, aboard: bool, gap: float, does: String, online := false) -> GameUnit:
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


## The other tables hear each mark of each member, and once.
func test_the_marks_go_over_the_wire_once(aboard: bool, gap: float, does: String, test_parameters := [
		[false, 38.0, "walks"], [true, 38.0, "walks"], [true, 9.0, "shoots"], [false, 7.0, "walks"]]) -> void:
	var squad := await _table("gf", true, aboard, gap, does, true)
	var sent := []
	for frame: Dictionary in _t.net.wire:
		if frame["p"] is Dictionary and str(frame["p"].get("m", "")) == "sync_unit_property" and str(frame["p"]["a"][1]) in ["moved_round", "act_moved_round"]:
			sent.append("%s %s %s" % frame["p"]["a"])
	var wanted := []
	for member: GameUnit in [squad] + squad.get_attached_heroes():
		wanted.append_array(["%s moved_round 1" % member.unit_id, "%s act_moved_round 1" % member.unit_id])
	sent.sort()
	wanted.sort()
	assert_array(sent).override_failure_message("%s\n%s" % [sent, "\n".join(_t.lines)]).is_equal(wanted)
