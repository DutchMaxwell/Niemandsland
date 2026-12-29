extends GdUnitTestSuite
## A unit that starts its activation aboard and leaves its transport acts from where it stands then: its shot reaches, and a
## spell with a bonus over half its range is measured from there, not from the army tray that holds who is aboard (GF / GFF / AoF /
## AoFS Core Rules 3.6.1, Transport). The exit stays its Advance. Real: the main scene, the card's Activate, the radial's Disembark,
## the table's cast and shot, the card's End.

const SAVE := "user://exit.nml"
const SPELLS := {"gf": ["orc_marauders", "Death Bolt"], "aof": ["eternal_wardens", "Thunder Clap"]}

var _t: SkirmishTable
var _squad: GameUnit
var _seer: GameUnit
var _foe: GameUnit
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


## Player 1's squad (with the caster as its Hero when `joined`, else the caster alone) sits in a truck, 9" from the enemy, and leaves
## it in its activation, or before it when `early`. `seat`: "H" one table, "S" solo, "O" online as the host, "G" as the guest.
## `tokens`: what the caster holds. `at`: where the player puts the models (inches), the table picks when it is empty.
func _leave(sys: String, seat: String, joined := false, tokens := 0, early := false, at: Array[Vector2] = []) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	var tray := Node3D.new()
	_t.main.add_child(tray)
	_t.main.opr_army_manager.army_trays[1] = tray
	_seer = _t.unit(sys, 1, "Seer", 1, 3, -20.0, 0.0, _gun(), ["Caster(3)"])
	_squad = _seer
	if joined:
		_squad = _t.unit(sys, 1, "Squad", 2, 1, -20.0, 2.0, _gun())
		EquipmentDistributor.attach_hero_to_unit(_seer, _squad)
	_foe = _t.unit(sys, 2, "Foe", 1, 12, -14.0, 0.0)
	_seer.unit_properties["faction_folder"] = SPELLS.get(sys, SPELLS["gf"])[0]
	_seer.casts_current = tokens
	var truck := _t.unit(sys, 1, "Truck", 1, 6, -23.0, 0.0, {}, ["Transport(11)"])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_squad, truck, true)).is_true()
	assert_float(_x(_seer)).override_failure_message("aboard = parked on the army tray").is_less(-40.0)
	var spots := at.map(func(p: Vector2) -> Vector3: return Vector3(p.x, 0.0, p.y) * SkirmishTable.INCH)
	if early:
		_t.disembark(_squad, spots)
	assert_bool(await _t.start(_squad)).is_true()
	if not early:
		_t.disembark(_squad, spots)
	assert_float(_x(_seer)).is_greater(-32.0)
	_t.main.seed_tray_rng(7)


func _gun() -> Dictionary:
	return {"name": "Carbine", "range_in": 18, "attacks": 6, "count": 1, "rules": []}


func _x(gu: GameUnit) -> float:
	return (gu.models[0] as ModelInstance).node.global_position.x / SkirmishTable.INCH


func _said() -> String:
	return "\n".join(_t.lines)


@warning_ignore("unused_parameter")
func test_the_shot_reaches_from_where_the_unit_left(sys: String, seat: String, joined: bool, test_parameters := [
		["gf", "H", false], ["gff", "S", false], ["aof", "H", true], ["aofs", "O", false], ["gf", "G", true]]) -> void:
	await _leave(sys, seat, joined)
	var at := _x(_seer)
	assert_bool(CoreActivation.shoot_verdict(_t.main, _squad, _foe)["ok"]).override_failure_message("the enemy is in range").is_true()
	await _t.shoot(_squad, _foe)
	for shooter: GameUnit in ([_squad, _seer] if joined else [_seer]):
		assert_int(_t.count("%s fires Carbine at Foe" % shooter.get_name())).override_failure_message(_said()).is_equal(1)
	assert_float(_x(_seer)).override_failure_message("it stays where it left").is_equal_approx(at, 0.1)


@warning_ignore("unused_parameter")
func test_a_spell_is_measured_from_where_the_unit_left(sys: String, seat: String, joined: bool, test_parameters := [
		["gf", "H", false], ["aof", "S", false], ["aof", "O", true], ["gf", "G", false]]) -> void:
	var spell := SpellsRegistry.entry_for(sys, SPELLS[sys][0], SPELLS[sys][1])
	var at: Array[Vector2] = [Vector2(-19.0, 0.0)]   # 5" from the enemy: within half the range of both spells
	if joined:
		at = [Vector2(-19.5, 1.6), Vector2(-19.5, 3.2), Vector2(-19.0, 0.0)]
	await _leave(sys, seat, joined, int(spell["threshold"]), false, at)   # no token left to boost with
	await SoloHarness.cast(_t.main, _squad, spell, [_foe], _seer)
	assert_str(_said()).override_failure_message("the cast went off:\n" + _said()).contains("%s: cast roll 6 vs 4+" % SPELLS[sys][1])
	assert_str(_said()).override_failure_message(_said()).not_contains("over half range")
	await _t.shoot(_squad, _foe)
	assert_int(_t.count("Seer fires Carbine at Foe")).override_failure_message("and it still shoots:\n" + _said()).is_equal(1)


func test_the_end_leaves_the_unit_where_it_left() -> void:
	await _leave("gf", "H", true)
	var at := [_x(_seer), _x(_squad)]
	await _t.end(_squad)
	assert_array([_x(_seer), _x(_squad)]).override_failure_message(_said()).is_equal(at)
	assert_bool(_squad.is_activated).is_true()


## With "Enforce" off the player may drag the unit once more: the walked path starts where it left its transport, so the way from the
## tray is no ground it crossed.
func test_a_drag_after_the_exit_starts_where_the_unit_left() -> void:
	await _leave("gf", "H")
	GraphicsSettings.enforce_movement_limit = false
	var node := (_seer.models[0] as ModelInstance).node
	var from := Vector2(node.global_position.x, node.global_position.z)
	await _t.walk(_seer, 3.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(Vector2(node.global_position.x, node.global_position.z).distance_to(from) / SkirmishTable.INCH).is_equal_approx(3.0, 0.3)
	var path: PackedVector2Array = CoreActivation.session_trails(_t.main, _seer, {}, true)[0]
	assert_float(path[0].distance_to(from) / SkirmishTable.INCH).override_failure_message("%s, left at %s" % [path, from]).is_less(0.1)


func _loaded(called: String) -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


## A file saved between the exit and the shot holds the table as the activation began. The unit that was aboard then is aboard again and
## may leave once more; the one that left before stands outside and has no move left. Both shoot from where they stand.
func test_a_file_saved_after_the_exit(early: bool, test_parameters := [[false], [true]]) -> void:
	GraphicsSettings.enforce_movement_limit = true
	await _leave("gf", "S", false, 0, early)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	SoloHarness.instant(_t.main, true)
	_seer = _loaded("Seer")
	_foe = _loaded("Foe")
	assert_bool(_t.main.opr_army_manager.transport_of(_seer) == null).override_failure_message(_said()).is_equal(early)
	assert_bool(await _t.start(_seer)).override_failure_message(_said()).is_true()
	if not early:
		_t.disembark(_seer)
	var node := (_seer.models[0] as ModelInstance).node
	var from := node.global_position
	await _t.walk(_seer, 3.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(node.global_position.distance_to(from) / SkirmishTable.INCH).override_failure_message("the exit was its move:\n" + _said()).is_less(0.1)
	assert_bool(CoreActivation.shoot_verdict(_t.main, _seer, _foe)["ok"]).override_failure_message(_said()).is_true()
	await _t.shoot(_seer, _foe)
	assert_int(_t.count("Seer fires Carbine at Foe")).override_failure_message(_said()).is_equal(1)


func test_a_computer_unit_that_leaves_its_truck_shoots_as_moved() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var main = _t.main
	var tray := Node3D.new()
	main.add_child(tray)
	main.opr_army_manager.army_trays[2] = tray
	var gun := {"name": "Mortar", "range_in": 36, "attacks": 2, "count": 1, "rules": ["Indirect"]}
	var unit := _t.unit("gf", 2, "Gunners", 1, 3, -12.0, 0.0, gun, ["Mobile Artillery"])
	unit.unit_properties["faction_folder"] = "human_defense_force"
	var truck := _t.unit("gf", 2, "Truck", 1, 6, -12.0, 0.0, {}, ["Transport(11)"])
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 12.0, 0.0)
	assert_bool(main.opr_army_manager.set_unit_embarked(unit, truck, true)).is_true()
	var report: Dictionary = main.solo_controller._act_disembark(unit)
	assert_bool(report.disembarked).is_true()
	assert_bool(report.target == foe).is_true()
	# The table captures the board after the exit. The gunners shoot from that spot.
	main.seed_tray_rng(7)
	var h := CoreActivation.capture(main, true)
	var took := await CoreActivation.run_ai(main, unit, report, foe, h)
	main.solo_controller._core_node_ready().release(h)
	assert_bool(took).override_failure_message(_said()).is_true()
	assert_bool(_said().contains("Mobile Artillery +1")).override_failure_message(_said()).is_false()
	assert_bool(_t.lines.any(func(line: String) -> bool:
		return line.begins_with("AI (Gunners):") and line.contains("(4+)"))).override_failure_message(_said()).is_true()
