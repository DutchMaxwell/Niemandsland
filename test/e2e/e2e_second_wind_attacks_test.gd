extends GdUnitTestSuite
## Second Wind (Inquisitorial Agent / Martial Prowess, GF and GFF army books): "it may be activated even if it had already
## activated this round". The second activation is a whole one: the unit shoots, charges, casts and moves in it, and the
## computer answers it, although the rules core has already resolved an activation of the same unit this round. It is one:
## taking it back, or un-marking the unit by hand, buys no further one.

const TOUGH := 25
const APART_IN := 8.0       # between the two centres
const BASE_IN := 32.0 / 25.4   # base diameter of the test units
const PISTOL := {"name": "Pistol", "range_in": 12, "attacks": 12, "count": 1, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 12, "count": 1, "rules": []}
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 4, "weapon_rules": ["Surge"]}}

var t: SkirmishTable
var agent: GameUnit
var foe: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _wait_until(done: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < 8000:
		await get_tree().process_frame


func _card() -> PromptCard:
	for c in t.main.find_children("*", "CanvasLayer", true, false):
		if c is PromptCard and not c.is_queued_for_deletion():
			return c
	return null


## The carrier (P1), a second unit of its side that still waits, and a target that has acted. "H": two players at one table;
## "S": against the computer. So P1 is on turn all the time and the round stays open.
func _setup(seat: String, sys := "gff", rules := ["Inquisitorial Agent"], weapon := PISTOL, tough := TOUGH) -> void:
	t = await SkirmishTable.boot(self, seat)
	agent = t.unit(sys, 1, "Agent", 1, 3, -APART_IN / 2.0, 0, weapon, rules)
	agent.unit_properties["faction_folder"] = "human_inquisition"
	agent.unit_properties["quality"] = 2
	t.unit(sys, 1, "Waiting", 1, 3, -16, 10)
	foe = t.unit(sys, 2, "Enemy", 1, tough, APART_IN / 2.0, 0)
	foe.unit_properties["defense"] = 6
	foe.is_activated = true


func _hits() -> int:
	var m := foe.models[0] as ModelInstance
	return m.wounds_max - m.wounds_current


## The carrier fires at the target; true when the shot lands.
func _shoots() -> bool:
	var before := _hits()
	SoloHarness.fire(t.main, agent, foe)
	await _wait_until(func() -> bool: return _hits() > before or t.lines.back().contains("refused"))
	await t.runner.simulate_frames(20)
	return _hits() > before


func _end() -> void:
	if not agent.is_activated:
		await t.end(agent)
	await t.runner.simulate_frames(10)
	await RoundHarness.ai_reply_played(t.main)
	assert_bool(agent.is_activated).is_true()


## The first activation, shot included, is over.
func _first_activation() -> void:
	assert_bool(await t.start(agent)).is_true()
	assert_bool(await _shoots()).override_failure_message("the first shot lands").is_true()
	await _end()


## The ring's Second Wind on the player's turn, confirmed on its card.
func _take_second_wind() -> void:
	t.main.solo_begin_second_wind(agent)
	await _wait_until(func() -> bool: return _card() != null)
	assert_object(_card()).override_failure_message("the ring asks: %s" % [t.lines.slice(-3)]).is_not_null()
	_card().resolve(true)
	await t.runner.simulate_frames(10)
	assert_bool(agent.is_activated).is_false()


func test_the_second_activation_shoots(seat: String, sys: String, test_parameters := [["H", "gff"], ["H", "gf"], ["S", "gff"]]) -> void:
	await _setup(seat, sys)
	await _first_activation()
	await _take_second_wind()
	assert_bool(await t.start(agent)).is_true()
	assert_bool(await _shoots()).override_failure_message("no second shot: %s" % [t.lines.slice(-3)]).is_true()


func test_the_second_activation_charges(seat: String, sys: String, test_parameters := [["H", "gff"], ["S", "gf"]]) -> void:
	await _setup(seat, sys, ["Inquisitorial Agent"], BLADE)
	assert_bool(await t.start(agent)).is_true()
	await _end()
	await _take_second_wind()
	assert_bool(await t.start(agent)).is_true()
	await t.walk(agent, APART_IN - BASE_IN, 0.0, CoreActivation.CAP_CHARGE)
	var before := _hits()
	SoloHarness.human_charge(t.main, agent, foe)
	await _wait_until(func() -> bool:
		if _card() != null:
			_card().resolve(true)   # the target's owner strikes back
		return _hits() > before)
	assert_int(_hits()).override_failure_message("no charge: %s" % [t.lines.slice(-3)]).is_greater(before)


func test_the_second_activation_casts(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _setup(seat, "gff", ["Inquisitorial Agent", "Caster"])
	for turn in 2:
		if turn == 1:
			await _take_second_wind()
		agent.casts_current = 2
		assert_bool(await t.start(agent)).is_true()
		var before := CoreActivation.human_casts
		await SoloHarness.cast(t.main, agent, TEMPEST, [foe])
		assert_int(CoreActivation.human_casts).override_failure_message("activation %d casts nothing: %s" % [turn + 1, t.lines.slice(-3)]) \
			.is_equal(before + 1)
		await _end()


func test_the_second_activation_moves() -> void:
	await _setup("H")
	await _first_activation()
	await _take_second_wind()
	assert_bool(await t.start(agent)).is_true()
	var at: Vector3 = agent.models[0].node.global_position
	assert_bool(await t.drop(agent.models[0], at + Vector3(0, 0, 0.0508), 2.0)) \
		.override_failure_message("no move: %s" % [t.lines.slice(-3)]).is_true()


## Against the computer a second activation is one more activation of this side: the computer answers it with one of its own.
func test_the_computer_answers_the_second_activation() -> void:
	await _setup("S")
	var theirs: Array = [6, 9, 12].map(func(z: int) -> GameUnit: return t.unit("gff", 2, "Reply %d" % z, 1, 3, 16, z))
	var acted := func() -> int: return theirs.filter(func(u: GameUnit) -> bool: return u.is_activated).size()
	for turn in 2:
		if turn == 1:
			await _take_second_wind()
		assert_bool(await t.start(agent)).is_true()
		t.end(agent)
		await _wait_until(func() -> bool: return acted.call() > turn)
		await t.runner.simulate_frames(60)   # its turn plays out
		assert_int(acted.call()).override_failure_message("replies after activation %d" % (turn + 1)).is_equal(turn + 1)


## A mark taken off by hand is no new activation, before Second Wind or after it.
func test_an_unmarked_unit_does_not_shoot_again(second_wind: bool, test_parameters := [[false], [true]]) -> void:
	await _setup("H")
	await _first_activation()
	if second_wind:
		await _take_second_wind()
		assert_bool(await t.start(agent)).is_true()
		t.main.radial_menu_controller.card_cancel_activation(agent)   # taken back before any die: still the same one
		await t.runner.simulate_frames(6)
		assert_bool(await t.start(agent)).is_true()
		assert_bool(await _shoots()).override_failure_message("no second shot: %s" % [t.lines.slice(-3)]).is_true()
		await _end()
	t.main.radial_menu_controller.card_toggle_activation(agent)
	await t.runner.simulate_frames(6)
	assert_bool(agent.is_activated).is_false()
	assert_bool(await t.start(agent)).is_true()
	assert_bool(await _shoots()).override_failure_message("the un-mark bought an activation").is_false()
	if second_wind:
		await _end()
		t.main.solo_begin_second_wind(agent)
		await t.runner.simulate_frames(20)
		assert_object(_card()).override_failure_message("Second Wind is once per game").is_null()


## A real melee Fatigues the unit and its joined Hero. The ring's Second Wind ends it for both: at the next charge the Hero
## strikes at his own Quality again (3+), not on unmodified 6s only. Two charges of two 12-attack blades cause at most 48
## wounds, so the target (Tough 100) is never at half and cannot rout between them; it has no melee weapon to strike back.
func test_the_joined_hero_rests_with_his_unit_after_a_melee() -> void:
	await _setup("H", "gff", ["Inquisitorial Agent"], BLADE, 100)
	var hero := t.unit("gff", 1, "Inquisitor", 1, 3, -APART_IN / 2.0, 1.3, BLADE, ["Hero", "Inquisitorial Agent"])
	hero.unit_properties["faction_folder"] = "human_inquisition"
	hero.unit_properties["quality"] = 3
	EquipmentDistributor.attach_hero_to_unit(hero, agent)
	await _charge()
	assert_array([agent.is_fatigued, hero.is_fatigued]).override_failure_message("the melee tires both: %s" % [t.lines.slice(-6)]) \
		.is_equal([true, true])
	await _end()
	await _take_second_wind()
	assert_array([agent.is_fatigued, hero.is_fatigued]).is_equal([false, false])
	var mark := t.lines.size()
	await _charge()
	var strikes: Array = t.lines.slice(mark).filter(func(l: String) -> bool: return l.ends_with("(3+)"))
	assert_array(strikes).override_failure_message("the Hero's strike at 3+: %s" % [t.lines.slice(mark)]).is_not_empty()


## Starts the unit, walks it up to the target and resolves the charge; the target's owner strikes back.
func _charge() -> void:
	assert_bool(await t.start(agent)).is_true()
	var gap := foe.models[0].node.global_position.x - agent.models[0].node.global_position.x
	var models := agent.get_alive_models()
	for hero in agent.get_attached_heroes():
		models.append_array(hero.get_alive_models())
	await t.walk(agent, gap / SkirmishTable.INCH - BASE_IN, 0.0, CoreActivation.CAP_CHARGE, models)
	var before := _hits()
	SoloHarness.human_charge(t.main, agent, foe)
	await _wait_until(func() -> bool:
		if _card() != null:
			_card().resolve(true)
		return _hits() > before)
	await t.runner.simulate_frames(30)
	assert_int(_hits()).override_failure_message("no charge: %s" % [t.lines.slice(-6)]).is_greater(before)
