extends GdUnitTestSuite
## Army books 3.6.1 (epoch 110): the not-moved Melee Shrouding rows (Melee Shrouding, and the melee half of Darkborn) take
## 2" off an enemy's charge only while the shrouded unit has not activated and moved this round - a move in its OWN activation
## (`act_moved_round`). Every charge band against a target is the core's door (`CoreActivation.charge_band_vs`, the charge gate
## of a human charge too), so it must read it. Below 110 the penalty stands as before.

const ROWS := [["gf", "battle_brothers", "Melee Shrouding"], ["gf", "dark_brothers", "Darkborn"]]
const ROUND := 2

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	RulesRegistry.reset_cache()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0
	RulesRegistry.reset_cache()


## A one-model unit of `book` printing `rule`; `moved_round` = its own-activation move stamp (-1 = none).
func _carrier(system: String, book: String, rule: String, moved_round: int) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "shroud_%s_%s" % [book, rule]
	u.unit_properties = {"player_id": 2, "name": "Carrier", "quality": 4, "defense": 4,
		"game_system": system, "faction_folder": book, "special_rules": [rule]}
	if moved_round >= 0:
		u.unit_properties["act_moved_round"] = moved_round
	var m := ModelInstance.new()
	m.is_alive = true
	u.models.append(m)
	return u


func test_the_shroud_holds_while_the_unit_has_not_moved() -> void:
	for row: Array in ROWS:
		assert_float(ChargeBandProbe.band(self, _carrier(row[0], row[1], row[2], ROUND - 1), 12.0, ROUND)) \
			.override_failure_message("%s: moved last round only" % row[2]).is_equal_approx(10.0, 0.001)


func test_the_shroud_is_gone_once_the_unit_activated_and_moved_this_round() -> void:
	for row: Array in ROWS:
		assert_float(ChargeBandProbe.band(self, _carrier(row[0], row[1], row[2], ROUND), 12.0, ROUND)) \
			.override_failure_message("%s: moved this round" % row[2]).is_equal_approx(12.0, 0.001)


func test_control_the_old_epoch_keeps_the_penalty() -> void:
	for row: Array in ROWS:
		var moved := _carrier(row[0], row[1], row[2], ROUND)
		AiActRecorder.rules_epoch = 109
		assert_float(ChargeBandProbe.band(self, moved, 12.0, ROUND)).override_failure_message("epoch 109").is_equal_approx(10.0, 0.001)
		AiActRecorder.rules_epoch = _epoch0
