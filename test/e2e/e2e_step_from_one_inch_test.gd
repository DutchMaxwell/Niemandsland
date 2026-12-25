extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 1: after a melee the charger moves back to 1" from the enemy. A lone model of the computer that
## stands exactly there can walk away again: its Hit & Run step moves the model, and the log says so only then.
## Real: the main scene, the card's Activate, the drag into contact, the fight, the computer's step.

const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func test_the_computers_charged_model_steps_as_the_log_says(sys: String, rule: String, faction: String, test_parameters := [
		["gf", "Hit & Run", "custodian_brothers"], ["gff", "Hit & Run", "custodian_brothers"],
		["aof", "Hit & Run", "high_elves"], ["aofs", "Harassing", "dark_elves"]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(199)
	var runner := _t.unit(sys, 1, "Runner", 1, 9, 0.0, 0.0, BLADE)
	var guard := _t.unit(sys, 2, "Guard", 1, 18, 6.0 + BASE_IN, 0.0, {}, [rule])
	for u: GameUnit in [runner, guard]:
		u.unit_properties["faction_folder"] = faction
	_t.unit(sys, 1, "Spare", 1, 3, -16.0, 14.0)
	_t.unit(sys, 2, "Far", 1, 1, 16.0, 20.0, BLADE)
	assert_bool(await _t.start(runner)).is_true()
	await _t.walk(runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	var stood: Vector3 = guard.models[0].node.global_position
	_t.main.seed_tray_rng(1)
	_t.aim(runner, guard, true)
	var t0 := Time.get_ticks_msec()
	while not runner.is_activated and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	var said := "\n".join(_t.lines)
	assert_bool(runner.is_activated).override_failure_message("the activation does not end:\n" + said).is_true()
	# Harassing is the same step under another name; the log calls both Hit & Run.
	assert_int(_t.count("Hit & Run: Guard steps up to 3\" out of the melee")).override_failure_message(said).is_equal(1)
	# Away from the Runner, as far again as the two stood apart: 1" between the bases and the bases themselves.
	var moved := (guard.models[0].node.global_position - stood) / INCH
	assert_float(moved.x).override_failure_message("the log tells of a step, the model moved %s\":\n%s" % [moved, said]).is_equal_approx(1.0 + BASE_IN, 0.05)
