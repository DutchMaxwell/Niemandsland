extends GdUnitTestSuite
## Acceptance 0.3.16 nml-6n0i: dragging one model of a squad off the tray leaves the rest on the tray.
## The guide must name the partial unit ("1 of 5 models stand on the table — place the WHOLE unit")
## instead of silently counting it as placed or saying "Nothing new on the table"; a partial deployment
## drop on a hand-placed table says the same hint.

const TRAY := Vector3(3.0, 0.0, 0.0)
const ON_TABLE := Vector3(0.1, 0.0, -0.4)

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _squad(sys: String, pid: int, name: String, models: int) -> GameUnit:
	var u := _t.unit(sys, pid, name, models, 1, 0.0, 0.0)
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.global_position = TRAY + Vector3(0.0, 0.0, 0.02 * i)
	return u


func _log_text() -> String:
	var out := ""
	for e in _t.main.battle_log.entries():
		out += str((e as Dictionary)["text"]) + "\n"
	return out


func test_partial_squad_handover_names_the_models_left_on_the_tray(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "S")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var squad := _squad("gff", 1, "Battle Brothers", 5)
	var foe := _t.unit("gff", 2, "Raiders", 1, 1, 0.0, 0.45)
	_t.main_phase([foe])
	(squad.models[0] as ModelInstance).node.global_position = ON_TABLE
	assert_bool(await _t.deploy_done(squad)) \
		.override_failure_message("a 1-of-5 squad was accepted as deployed") \
		.is_false()
	assert_str(_t.toast_text()) \
		.override_failure_message("the refused ✓ gave no partial-squad hint: '%s'" % _t.toast_text()) \
		.contains("1 of 5 models stand on the table")
	assert_str(_t.toast_text()).contains("place the WHOLE unit")
	assert_str(_log_text()).contains("Battle Brothers: 1 of 5 models stand on the table")


func test_a_partial_squad_drag_in_deployment_names_the_leftover_models(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var squad := _squad("gff", 1, "Battle Brothers", 5)
	var m := squad.models[0] as ModelInstance
	var moved := await _t.drop(m, ON_TABLE, 30.0)
	assert_bool(moved).override_failure_message("the deployment drop was refused").is_true()
	assert_str(_t.toast_text()) \
		.override_failure_message("a partial-squad drop stayed silent: '%s'" % _t.toast_text()) \
		.contains("1 of 5 models stand on the table")
	assert_str(_t.toast_text()).contains("place the WHOLE unit")
	assert_str(_log_text()).contains("Battle Brothers: 1 of 5 models stand on the table")
