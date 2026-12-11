extends GdUnitTestSuite
## Code Red d2b (planner family): the table's rule reads ask the rules core - `NmlCore.ev_rule_on_all` / `_most` /
## `_family` (`unit::table_rule_on`), `rules_has_exact` (`unit::has_exact_rule`), `rules_unit_rating`
## (`rules::unit_rating`) and `rules_facet_applies` (`unit::facet_applies`) over `AiEv.rules_view`. Every expectation is
## the answer the deleted GDScript helpers (AiEv.rule_on_all_models / rule_on_most_models / most_models_family_on /
## has_exact_rule / unit_rating / facet_applies, SoloController.has_exact_rule) gave, value and type.

var _saved_epoch: int


func before_test() -> void:
	_saved_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch


func _core() -> Object:
	return CoreActivation.rules_core()


## A unit of `models` models carrying `rules`, the first `alive` of them living.
func _unit(rules: Array, models: int, alive: int) -> GameUnit:
	var u := GameUnit.new()
	u.unit_properties = {"special_rules": rules.duplicate()}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = i < alive
		u.models.append(m)
	return u


func _join(host: GameUnit, heroes: Array) -> GameUnit:
	host.unit_properties["attached_heroes"] = heroes
	return host


func test_the_all_models_read_counts_the_living_members() -> void:
	var plain := _unit(["Hero"], 1, 1)
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_unit(["Fearless"], 3, 3)), "Fearless")).is_true()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_join(_unit(["Fearless"], 3, 3), [plain])), "Fearless")).is_false()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_join(_unit(["Fearless"], 3, 3), [_unit(["Hero"], 1, 0)])), "Fearless")) \
		.override_failure_message("a fallen hero neither withholds nor grants the rule").is_true()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_join(_unit([], 3, 0), [_unit(["Fearless"], 1, 1)])), "Fearless")).is_true()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_unit(["Fearless"], 3, 0)), "Fearless")).is_false()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_join(_unit(["Fearless"], 3, 3), [plain]), false), "Fearless")) \
		.override_failure_message("Takedown's unit of [1]: the host answers alone").is_true()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(null), "Fearless")).is_false()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_unit(["Fearless Aura"], 3, 3)), "Fearless")).is_false()
	assert_bool(_core().ev_rule_on_all(AiEv.rules_view(_unit([{"name": "Fearless"}], 3, 3)), "Fearless")) \
		.override_failure_message("an imported {name} entry is read by its name, as GameUnit.has_special_rule reads it").is_true()


func test_most_models_and_the_mor06_family() -> void:
	var plain := _unit(["Hero"], 1, 1)
	assert_bool(_core().ev_rule_on_most(AiEv.rules_view(_join(_unit(["Stealth"], 3, 2), [plain])), "Stealth")).is_true()
	assert_bool(_core().ev_rule_on_most(AiEv.rules_view(_join(_unit(["Stealth"], 3, 1), [plain])), "Stealth")).is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_bool(_core().ev_rule_on_family(AiEv.rules_view(_join(_unit(["Evasive"], 3, 2), [plain])), "Evasive",
		AiActRecorder.rules_epoch)).is_true()
	assert_bool(_core().ev_rule_on_family(AiEv.rules_view(_join(_unit(["Fearless"], 3, 2), [plain])), "Fearless",
		AiActRecorder.rules_epoch)).override_failure_message("not a MOR-06 name: every model").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(_core().ev_rule_on_family(AiEv.rules_view(_join(_unit(["Evasive"], 3, 2), [plain])), "Evasive",
		AiActRecorder.rules_epoch)).override_failure_message("every model below 73").is_false()


func test_the_exact_name_the_rating_and_the_facet_gate() -> void:
	var u := _unit(["Unpredictable Fighter", " Tough(+3) ", "Impact(x)", {"name": "Hit & Run"}, "Reanimation Aura"], 1, 1)
	var v := AiEv.rules_view(u, false)
	assert_bool(_core().rules_has_exact(v, "Unpredictable")).is_false()
	assert_bool(_core().rules_has_exact(v, "Unpredictable Fighter")).is_true()
	assert_bool(_core().rules_has_exact(v, "Tough")).is_true()
	assert_bool(_core().rules_has_exact(v, "Hit & Run")).is_true()
	assert_bool(_core().rules_has_exact(v, "Reanimation")).is_false()
	assert_bool(_core().rules_has_exact(AiEv.rules_view(null), "Tough")).is_false()
	assert_int(_core().rules_unit_rating(v, "Tough")).is_equal(3)
	assert_int(_core().rules_unit_rating(v, "Impact")).is_equal(0)
	assert_int(_core().rules_unit_rating(v, "Fear")).is_equal(0)
	assert_int(_core().rules_unit_rating(AiEv.rules_view(null), "Tough")).is_equal(0)
	assert_bool(_core().rules_facet_applies({}, 0) and _core().rules_facet_applies({}, 24)).is_true()
	assert_bool(_core().rules_facet_applies({"melee_only": true}, 24)).is_false()
	assert_bool(_core().rules_facet_applies({"shooting_only": true}, 0)).is_false()
	assert_bool(_core().rules_facet_applies({"melee_only": true}, 0) and _core().rules_facet_applies({"shooting_only": true}, 12)).is_true()
