extends GdUnitTestSuite
## GF / AoF army books 3.6.1: "<X> Aura" gives X to its bearer and the bearer's unit, and an item of one model gives the unit its
## rule. From 199 (`EPOCH_199_MARK_GRANTS`) the unit is without X from the moment the last bearer falls: the morale test of the same
## volley and the strikes back of the same melee are rolled without it. Real: the main scene, the capture, NmlCore and the log.
## Constructed: the units and the dice, a chosen face or two for the first attack and a three on every die after it.

const SIDE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": []}
const LOSS := "Warriors loses %s - the aura's bearer has fallen"

var _t: SkirmishTable
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


## `models` Warriors and their Hero, which bears `aura` if `hero_has`; the first `totems` Warriors carry an item with the same aura.
func _units(seat: String, system: String, aura: String, epoch := 199, models := 3, totems := 0, hero_has := true) -> Array[GameUnit]:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(199)
	AiActRecorder.rules_epoch = epoch
	SoloHarness.no_autosave(_t.main)
	var host := _t.unit(system, 2, "Warriors", models, 1, 5.0, 0.0, SIDE)
	var hero := _t.unit(system, 2, "Bearer", 1, 1, 6.5, 0.0, SIDE.merged({"count": 1}, true))
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	for u: GameUnit in [host, hero]:
		u.unit_properties["faction_folder"] = "alien_hives" if system == "gf" else "dark_elves"
		var rules: Array[String] = []   # typed, as every imported unit has them
		rules.assign((["Hero"] if u == hero else []) + ([aura] if (hero_has if u == hero else totems > 0) else []))
		u.unit_properties["special_rules"] = rules
		u.unit_properties.erase("aura_granted")
	if totems > 0:
		host.unit_properties["item_grants"] = {"Totem": [aura]}
		for m: ModelInstance in host.models.slice(0, totems):
			m.properties["equipment"] = ["Totem"]
	OPRArmyManager.expand_auras_of([host], {host: host})
	return [host, hero]


## A foe of its own with one Takedown attack; `rifle`: and two sure hits, for the wounds that call for a morale test.
func _foe(system: String, name: String, x_in: float, melee: bool, rifle: bool) -> GameUnit:
	var foe := _t.unit(system, 1, name, 1, 6, x_in, 0.0,
		{"name": "Long Dagger", "range_in": 0 if melee else 30, "attacks": 1, "count": 1, "rules": ["Takedown"]})
	if rifle:
		var gun := OPRApiClient.OPRWeapon.new()
		gun.name = "Rifle"
		gun.range_value = 24
		gun.attacks = 2
		gun.count = 1
		gun.special_rules.assign(["Reliable"])
		(foe.source_data as OPRApiClient.OPRUnit).weapons.append(gun)
	return foe


## The Takedown attack of `foe` picks `option` in `host` and kills it, else it misses; a three on every die after it.
func _attack(foe: GameUnit, host: GameUnit, option: String, melee: bool, falls := true) -> void:
	var act := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE if melee else AiDecision.Action.HOLD,
		("charge" if melee else "shoot"): host.unit_id}]
	var pick := "takedown_model:%s:%s" % [foe.unit_id, host.unit_id] + (":melee" if melee else "")
	act += [{"t": "choice", "id": pick, "option": option}, {"t": "faces", "faces": [6 if falls else 1]}]
	if falls:
		act.append({"t": "faces", "faces": [1]})   # the save
	if melee:
		act.append({"t": "choice", "id": "strike_back:%s:%s" % [foe.unit_id, host.unit_id], "option": "strike"})
	var threes := func(_kind: String, _index: int) -> void:
		assert_bool(SkirmishTable.next_dice(_t.main, [3, 3, 3])).is_true()   # no throw has more dice
	var step: Dictionary = await CoreActivation.drive(_t.main, CoreActivation.capture(_t.main), foe, act, false, threes)
	assert_str(str(step.get("step"))).override_failure_message("%s\n%s" % [step, _log()]).is_equal("done")


## The attack of one Assassin on the Hero of three Warriors.
func _on_the_hero(seat: String, system: String, aura: String, melee: bool, falls: bool, epoch := 199) -> void:
	var units := await _units(seat, system, aura, epoch)
	await _attack(_foe(system, "Assassin", 0.0, melee, true), units[0], "hero:" + units[1].unit_id, melee, falls)
	assert_bool(units[1].get_alive_count() > 0).override_failure_message(_log()).is_equal(not falls)


func _log() -> String:
	return "\n".join(_t.lines)


## The Rifle fells two Warriors in the same volley, so they test: with Fearless they roll its recovery die, else not.
func test_the_morale_test_of_the_volley(seat: String, system: String, falls: bool, test_parameters := [
		["H", "gf", true], ["H", "gf", false], ["O", "gf", true], ["S", "aof", true], ["H", "aof", false]]) -> void:
	await _on_the_hero(seat, system, "Fearless Aura", false, falls)
	assert_bool(_log().contains("Warriors is Fearless")).override_failure_message(_log()).is_equal(not falls)
	assert_bool(_log().contains("Warriors fails morale") or _log().contains("Warriors passes morale")).override_failure_message(_log()).is_true()
	CoreActivation.capture(_t.main)   # the next activation reads the unit again
	assert_int(_t.count(LOSS % "Fearless")).override_failure_message(_log()).is_equal(1 if falls else 0)


## Three on every die: a hit with the bonus of the aura, a miss without it.
func test_the_strikes_back_of_the_melee(seat: String, system: String, falls: bool, test_parameters := [
		["H", "gf", true], ["H", "gf", false], ["O", "aof", true], ["S", "gf", true]]) -> void:
	await _on_the_hero(seat, system, "Precision Fighter Aura", true, falls)
	assert_int(_t.count("Warriors strikes with Blade at Assassin — %d hits" % (0 if falls else 3))).override_failure_message(_log()).is_equal(1)
	assert_int(_t.count(LOSS % "Precision Fighter")).override_failure_message(_log()).is_equal(1 if falls else 0)


## A recorded game keeps the rule until its activation ends.
func test_a_recorded_game_reads_as_before() -> void:
	await _on_the_hero("H", "gf", "Fearless Aura", false, true, 198)
	assert_bool(_log().contains("Warriors is Fearless")).override_failure_message(_log()).is_true()


## Two bearers fall in the activations of two foes: after the Hero one Warrior still carries the aura, after both nobody does. The
## second activation reads who bears what anew.
func test_the_second_bearer_falls_in_the_activation_of_another_unit(seat: String, system: String, test_parameters := [
		["H", "gf"], ["S", "gf"], ["O", "aof"]]) -> void:
	var units := await _units(seat, system, "Fearless Aura", 199, 5, 1)
	var first := _foe(system, "Assassin", 0.0, false, false)
	var second := _foe(system, "Stalker", 1.5, false, true)
	await _attack(first, units[0], "hero:" + units[1].unit_id, false)
	assert_int(units[1].get_alive_count()).override_failure_message(_log()).is_equal(0)
	assert_int(units[0].get_alive_count()).override_failure_message(_log()).is_equal(5)
	assert_int(_t.count("Warriors loses Fearless")).override_failure_message(_log()).is_equal(0)
	assert_bool(RulesRegistry.unit_rule_active(units[0], "Fearless")).is_true()
	await _attack(second, units[0], "slot:0", false)
	assert_bool((units[0].models[0] as ModelInstance).is_alive).override_failure_message(_log()).is_false()
	assert_bool(_log().contains("Warriors fails morale")).override_failure_message(_log()).is_true()
	assert_bool(_log().contains("Warriors is Fearless")).override_failure_message(_log()).is_false()
	CoreActivation.capture(_t.main)
	assert_int(_t.count(LOSS % "Fearless")).override_failure_message(_log()).is_equal(1)


## One of several models that carry the item falls: the rule stays for the morale test of the volley. The only one falls: it is gone.
func test_one_of_the_carriers_falls(carriers: int, stays: bool, test_parameters := [[4, true], [1, false]]) -> void:
	var units := await _units("H", "gf", "Fearless Aura", 199, 5, carriers, false)
	await _attack(_foe("gf", "Assassin", 0.0, false, true), units[0], "slot:0", false)
	assert_bool((units[0].models[0] as ModelInstance).is_alive).override_failure_message(_log()).is_false()
	assert_bool(_log().contains("Warriors is Fearless")).override_failure_message(_log()).is_equal(stays)
	assert_bool(_log().contains("Warriors fails morale") or _log().contains("Warriors passes morale")).override_failure_message(_log()).is_true()
	CoreActivation.capture(_t.main)
	assert_int(_t.count(LOSS % "Fearless")).override_failure_message(_log()).is_equal(0 if stays else 1)
