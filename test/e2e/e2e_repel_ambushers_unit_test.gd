extends GdUnitTestSuite
## GF / AoF 3.6.1 army books, Repel Ambushers: the 12" distance runs from the bearer's unit. One living bearer, on the host
## or a joined Hero, gives it to every base of the joined unit; with the bearer fallen the unit is back at 9". The player's
## real Ambush arrival drag, the warning it writes, and the rings the computer's own arrival and the shown no-go area read.

const Reserve := preload("res://test/support/reserve_facade.gd")
const INCH := SkirmishTable.INCH

var _t: SkirmishTable
var _saved_epoch := 0


func before_test() -> void:
	_saved_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
		_t = null
	AiActRecorder.rules_epoch = _saved_epoch


## `side` gets five bodies and a joined Hero; `bearer` ("hero" / "host") carries the rule. The Hero stands at the far end.
func _joined(sys: String, faction: String, side: int, bearer: String) -> Array:
	var host := _t.unit(sys, side, "Warriors", 5, 1, 0.0, 0.0, {}, ["Repel Ambushers"] if bearer == "host" else [])
	var hero := _t.unit(sys, side, "Leader", 1, 3, 0.0, -1.2, {}, ["Hero", "Repel Ambushers"] if bearer == "hero" else ["Hero"])
	for u: GameUnit in [host, hero]:
		u.unit_properties["faction_folder"] = faction
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	return [host, hero]


func _gap_in(a: ModelInstance, b: ModelInstance) -> float:
	var centres := Vector2(a.node.global_position.x - b.node.global_position.x, a.node.global_position.z - b.node.global_position.z)
	return (centres.length() - SeparationChecker.shape_for_model(a).radius - SeparationChecker.shape_for_model(b).radius) / INCH


## Player 1's Ambush unit arrives by its own drag, `gap` inches beyond the far body of `host`.
func _arrive_beside(host: GameUnit, gap: float) -> GameUnit:
	var raiders := _t.unit("gf", 1, "Raiders", 1, 1, 0.0, 0.0)
	raiders.models[0].node.global_position = Vector3(5.0, 0.0, 0.0)   # on the tray
	raiders.unit_properties["ambush_reserve"] = true
	_t.main.opr_army_manager.current_round = 2
	Reserve.open_human_ambush_prompt(_t.main, 2, [raiders])
	await _t.runner.simulate_frames(4)
	var far := host.models[4] as ModelInstance
	var bases: float = SeparationChecker.shape_for_model(far).radius + SeparationChecker.shape_for_model(raiders.models[0]).radius
	var reach: float = gap * INCH + bases
	assert_bool(await _t.drop(raiders.models[0], far.node.global_position + Vector3(0.0, 0.0, reach), 0.0)).is_true()
	await _t.runner.simulate_frames(4)
	assert_float(_gap_in(raiders.models[0], far)).is_equal_approx(gap, 0.05)
	Reserve.confirm_placed(_t.main)
	await _t.runner.simulate_frames(4)
	return raiders


## The distance in inches each base of `side` projects onto the other side's arrivals.
func _rings_in(side: int) -> Array:
	return (_t.main.solo_controller.arrival_projection_of(side)["enemies"] as Array).map(
		func(e: Dictionary) -> int: return roundi(float(e["min_dist_m"]) / INCH))


func test_a_joined_heros_rule_keeps_an_arrival_away_from_the_whole_unit(sys: String, faction: String,
		test_parameters := [
		["gf", "orc_marauders"], ["aof", "ratmen"]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var joined := _joined(sys, faction, 2, "hero")
	assert_array(_rings_in(2)).is_equal([12, 12, 12, 12, 12, 12])
	var raiders := await _arrive_beside(joined[0], 10.0)
	var to_hero := _gap_in(raiders.models[0], joined[1].models[0])
	assert_float(to_hero).override_failure_message("the Hero's own base would explain it").is_greater(12.0)
	assert_int(_t.count("⚠ Raiders stands 10.0\" from an enemy — Ambush arrivals must be >12\" away (Repel Ambushers)")) \
		.override_failure_message("\n".join(_t.lines)).is_equal(1)


func test_a_hosts_rule_reaches_the_joined_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_joined("gf", "orc_marauders", 2, "host")
	assert_array(_rings_in(2)).is_equal([12, 12, 12, 12, 12, 12])


func test_with_the_bearer_fallen_the_unit_is_back_at_nine_inches() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var joined := _joined("gf", "orc_marauders", 2, "hero")
	(joined[1] as GameUnit).models[0].is_alive = false
	assert_array(_rings_in(2)).is_equal([0, 0, 0, 0, 0])
	await _arrive_beside(joined[0], 10.0)
	assert_int(_t.count("Ambush arrivals must be")).is_equal(0)


## With the unit wiped out, the Hero rings only with a rule of their own.
func test_a_hero_left_alone_rings_only_their_own_rule(bearer: String, ring: int,
		test_parameters := [["hero", 12], ["host", 0]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var joined := _joined("gf", "orc_marauders", 2, bearer)
	for m: ModelInstance in (joined[0] as GameUnit).models:
		m.is_alive = false
	assert_array(_rings_in(2)).is_equal([ring])


func test_below_the_rule_version_only_the_heros_own_base_carries_it() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var joined := _joined("gf", "orc_marauders", 2, "hero")
	AiActRecorder.rules_epoch = 198
	assert_array(_rings_in(2)).is_equal([0, 0, 0, 0, 0, 12])
	await _arrive_beside(joined[0], 10.0)
	assert_int(_t.count("Ambush arrivals must be")).is_equal(0)
