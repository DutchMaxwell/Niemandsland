extends GdUnitTestSuite
## Online, the machine that shoots keeps the marks of an activation the rules core resolved. The guest is told by the
## host that its unit spent Second Wind, so the guest's table has to clear its own marks: the second activation shoots.

const PISTOL := {"name": "Pistol", "range_in": 12, "attacks": 12, "count": 1, "rules": []}
const TOUGH := 25

var t: SkirmishTable
var foe: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _hits() -> int:
	return TOUGH - (foe.models[0] as ModelInstance).wounds_current


## The unit fires at the target; true when the shot lands.
func _shoots(att: GameUnit) -> bool:
	var before := _hits()
	await t.shoot(att, foe)
	await t.runner.simulate_frames(20)
	return _hits() > before


func test_online_the_guests_second_activation_shoots(timeout := 120000) -> void:
	t = await SkirmishTable.boot(self, "O")
	t.net.is_host = false   # this table is the guest (slot 1 is its seat); the host only sends what it booked
	var agent := t.unit("gff", 1, "Agent", 1, 3, -4.0, 0, PISTOL, ["Inquisitorial Agent"])
	agent.unit_properties["faction_folder"] = "human_inquisition"
	agent.unit_properties["quality"] = 2
	t.unit("gff", 1, "Waiting", 1, 3, -16, 10)
	foe = t.unit("gff", 2, "Enemy", 1, TOUGH, 4.0, 0)
	foe.unit_properties["defense"] = 6
	foe.is_activated = true
	assert_bool(await t.start(agent)).is_true()
	assert_bool(await _shoots(agent)).override_failure_message("the first shot lands: %s" % [t.lines.slice(-3)]).is_true()
	if not agent.is_activated:
		await t.end(agent)
	await t.runner.simulate_frames(10)
	assert_bool(agent.is_activated).is_true()

	RoundHarness.network_command(t.main, "second_wind_spent", {"unit_id": agent.unit_id, "uses": {"1:1": 1}}, 1)
	await t.runner.simulate_frames(10)
	assert_bool(agent.is_activated).override_failure_message("the mirror did not open the unit").is_false()
	assert_bool(await t.start(agent)).is_true()
	assert_bool(await _shoots(agent)).override_failure_message("no second shot: %s" % [t.lines.slice(-3)]).is_true()
