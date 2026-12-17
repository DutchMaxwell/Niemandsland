extends GdUnitTestSuite
## Rule facts the AI used to read itself, now the rules core's answers:
## - The hold-only limit (GF / AoF Advanced Rules v3.5.1 p.13 Immobile, Artillery "may only use Hold actions"; from rules
##   3.6 only Immobile) and Cumbersome (rules 3.6: only Hold or Advance, no shot after moving): the player's intent and
##   the post-move fire ask `NmlCore.action_gate`, the gate the AI's own `_act` already asks.
## - Valiant (army books 3.6.1: "+1 to morale test rolls ... if most models in this unit have this rule") and the
##   Morale(X) rating: the estimate context reads `NmlCore.ev_unit_facts`.
## - The starting size of a joined unit (Core Rules v3.6.1 p.2, Hero: a joined hero is part of the unit): the loss
##   line's "(alive/total)" reads `NmlCore.rules_combined_total`.

const IN2M: float = SoloController.INCHES_TO_METERS


## A probe core: plants the action gate, the two morale facts and the starting size, and records every request.
class Probe extends NmlCore:
	var base: Object = ClassDB.instantiate("NmlCore")
	var gate := {}
	var facts := {}
	var total := -1
	var asked: Array = []
	@warning_ignore("native_method_override")
	func action_gate(profile, rules_epoch, action, shoot, can_shoot, with_hold, shaken):
		asked.append(["gate", int(action)])
		return gate
	@warning_ignore("native_method_override")
	func ev_unit_facts(view, rules_epoch):
		asked.append(["facts"])
		var real: Dictionary = base.ev_unit_facts(view, rules_epoch)
		real.merge(facts, true)
		return real
	@warning_ignore("native_method_override")
	func rules_combined_total(view):
		asked.append(["total", int(view["models"]), (view["heroes"] as Array).size()])
		return total


var _epoch0: int
var _real_ev: Object
var _real_roll: Object


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_real_ev = AiEv.core
	_real_roll = CoreActivation._roll_core


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	AiEv.core = _real_ev
	CoreActivation._roll_core = _real_roll


func _unit(pid: int, unit_name: String, x_in: float, rules: Array = [], system := "gf", faction := "some_book") -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = unit_name.to_lower()
	unit.unit_properties = {"player_id": pid, "name": unit_name, "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": system, "faction_folder": faction}
	var model := ModelInstance.new()
	model.is_alive = true
	model.wounds_current = 1
	model.unit = unit
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.global_position = Vector3(x_in * IN2M, 0.0, 0.0)
	model.node = node
	unit.models.append(model)
	var opr := OPRApiClient.OPRUnit.new()
	var rifle := OPRApiClient.OPRWeapon.new()
	rifle.name = "Rifle"
	rifle.range_value = 24
	rifle.attacks = 1
	rifle.count = 1
	opr.weapons.append(rifle)
	unit.source_type = "opr"
	unit.source_data = opr
	return unit


func _controller(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for unit in units:
		army.game_units[(unit as GameUnit).unit_id] = unit
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	return solo


## The player's intent takes the hold-only limit from the core: a planted Immobile cut refuses a plain unit's Advance,
## a planted Cumbersome cut its Rush. The table never reads the unit's rules itself.
func test_the_player_intent_asks_the_core_for_the_action_limits() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var squad := _unit(2, "Squad", 0.0)
	var foe := _unit(1, "Foe", 10.0)
	var solo := _controller([squad, foe])
	var probe := Probe.new()
	CoreActivation._roll_core = probe
	probe.gate = {"action": AiDecision.Action.HOLD, "shoot": true, "rule": "Immobile"}
	var held := solo.player_intent(squad, AiDecision.Action.ADVANCE, foe)
	probe.gate = {"action": AiDecision.Action.HOLD, "shoot": true, "rule": "Cumbersome"}
	var slow := solo.player_intent(squad, AiDecision.Action.RUSH, foe)
	CoreActivation._roll_core = _real_roll
	assert_array(probe.asked).is_equal([["gate", AiDecision.Action.ADVANCE], ["gate", AiDecision.Action.RUSH]])
	assert_str(str(held.get("refused", ""))).override_failure_message("the core's Immobile: %s" % held) \
		.contains("may only use Hold actions")
	assert_str(str(slow.get("refused", ""))).override_failure_message("the core's Cumbersome: %s" % slow) \
		.contains("Cumbersome")


## The estimate's Valiant share and the Morale(X) rating it splits off are the core's: planted 1 and 2 on a unit
## without either rule land in the context.
func test_the_estimate_reads_valiant_and_the_morale_rating_from_the_core() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var squad := _unit(2, "Squad", 0.0)
	var plain := AiEv.ctx_for(squad)
	var probe := Probe.new()
	probe.facts = {"valiant_bonus": 1, "morale_rating": 2}
	AiEv.core = probe
	var ctx := AiEv.ctx_for(squad)
	AiEv.core = _real_ev
	assert_bool(probe.asked.has(["facts"])).is_true()
	assert_int(int(ctx["valiant_bonus"])).override_failure_message("the core's Valiant share").is_equal(1)
	assert_int(int(ctx["morale_bonus"])).override_failure_message("the core's rating is split off") \
		.is_equal(int(plain["morale_bonus"]) - 2)


## With the real core: the skirmish Battle-Hardened reads like Valiant from the skirmish texts epoch (army books 3.6.1
## skirmish: "+1 to Morale Test rolls ... if most models in this unit have this rule"), so the estimate prices its share.
func test_the_real_core_counts_battle_hardened_as_a_valiant_share() -> void:
	AiActRecorder.rules_epoch = 112   # the core's EPOCH_112_SKIRMISH_TEXTS
	var vets := _unit(2, "Vets", 0.0, ["Battle-Hardened"], "aofs", "mercenaries")
	assert_int(int(AiEv.ctx_for(vets)["valiant_bonus"])).override_failure_message(
		"the core's Valiant family holds Battle-Hardened").is_equal(1)
	assert_int(int(AiEv.ctx_for(_unit(2, "Plain", 0.0, [], "aofs", "mercenaries"))["valiant_bonus"])).is_equal(0)


## The loss line's starting size is the core's: a planted 9 for a one-model unit with one joined hero.
func test_the_starting_size_is_the_cores_answer() -> void:
	var host := _unit(2, "Host", 0.0)
	host.unit_properties["attached_heroes"] = [_unit(2, "Hero", 0.0)]
	var probe := Probe.new()
	probe.total = 9
	AiEv.core = probe
	var total := SoloController.combined_total(host)
	AiEv.core = _real_ev
	assert_array(probe.asked).is_equal([["total", 1, 1]])
	assert_int(total).override_failure_message("the core's starting size").is_equal(9)
	assert_int(SoloController.combined_total(host)).override_failure_message("the real core: host + hero").is_equal(2)
