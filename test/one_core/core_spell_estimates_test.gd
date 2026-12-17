extends GdUnitTestSuite
## The AI's spell value estimate asks the rules core for the rule facts it reads: what a damage spell's weapon-rule
## tokens grant (`NmlCore.spell_facets`), the AP and the Bane window those tokens open against one defender
## (`spell_effective_ap`, `spell_bane_window`; GF 3.6.1 p.2 AP(X), Bane) and which profile flag a granted rule is
## (`spell_bridge_flag`). Which flags the estimate prices stays an AI-layer choice in AiSpell.


class SpellCoreProbe extends RefCounted:
	var calls: Dictionary = {}
	var bridge_answer := ""

	func _hit(method: String) -> void:
		calls[method] = int(calls.get(method, 0)) + 1

	func spell_facets(_weapon_rules: Array, _rules_epoch: int) -> Dictionary:
		_hit("spell_facets")
		return {"ap": 41}

	func spell_effective_ap(_facets: Dictionary, _def_ctx: Dictionary) -> int:
		_hit("spell_effective_ap")
		return 42

	func spell_bane_window(_facets: Dictionary, _def_ctx: Dictionary) -> Dictionary:
		_hit("spell_bane_window")
		return {"bane": true, "from": 3}

	func spell_bridge_flag(_grant: String) -> String:
		_hit("spell_bridge_flag")
		return bridge_answer

	func spell_ev_grant_facet(_grant: String) -> String:
		_hit("spell_ev_grant_facet")
		return bridge_answer


const DOORS := ["spell_facets", "spell_effective_ap", "spell_bane_window", "spell_bridge_flag", "spell_ev_grant_facet"]


func _core_has_doors() -> bool:
	var core := CoreActivation.rules_core()
	for door in DOORS:
		assert_bool(core.has_method(door)).override_failure_message("NmlCore lacks the door %s" % door).is_true()
		if not core.has_method(door):
			return false
	return true


func test_core_answers_the_spell_facets_ap_and_bane_window() -> void:
	if not _core_has_doors():
		return
	var core := CoreActivation.rules_core()
	var v36 := AiActRecorder.EPOCH_73_V36
	# GF 3.6.1 p.2: AP(X) rated, Bane ignores Regeneration and re-rolls unmodified Defense 6s; Blast(X), Deadly(X).
	var f: Dictionary = core.spell_facets(["AP(2)", "Blast(3)", "Deadly(+3)", "Bane", "Unknown Token"], v36)
	assert_array(f.keys()).is_equal(["ap", "blast", "deadly", "bane", "shred", "surge", "on6_ap", "ignores_regen",
		"ap_vs_tough3", "ap_vs_tough9", "ap_vs_def3", "ap_vs_above_half", "ap_vs_shaken", "bane_above_half",
		"bane_tough3_low", "bane_shaken_low", "bane_def56_low"])
	assert_int(int(f["ap"])).is_equal(2)
	assert_int(int(f["blast"])).is_equal(3)
	assert_int(int(f["deadly"])).is_equal(3)
	assert_bool(bool(f["bane"])).is_true()
	assert_bool(bool(f["ignores_regen"])).is_true()
	# The epoch picks the reading: Shatter is AP(+3) on sixes from rules 3.6, AP(+2) vs Tough(3)+ below it.
	assert_int(int(core.spell_facets(["Shatter"], v36)["on6_ap"])).is_equal(3)
	assert_int(int(core.spell_facets(["Shatter"], v36 - 1)["ap_vs_tough3"])).is_equal(2)
	# The conditional AP joins only against a defender that meets its condition.
	var shatter_35 := {"ap": 1, "ap_vs_tough3": 2}
	assert_int(core.spell_effective_ap(shatter_35, {"tough": 3, "defense": 4})).is_equal(3)
	assert_int(core.spell_effective_ap(shatter_35, {"tough": 1, "defense": 4})).is_equal(1)
	assert_int(core.spell_effective_ap({"ap_vs_shaken": 2}, {"shaken_or_fatigued": true})).is_equal(2)
	# A missing Defense is the estimate's default 4, so a Defense 2-3 condition stays shut.
	assert_int(core.spell_effective_ap({"ap_vs_def3": 2}, {})).is_equal(0)
	assert_int(core.spell_effective_ap({"ap_vs_def3": 2}, {"defense": 3})).is_equal(2)
	# Fragment's Bane window opens from 5 against Defense 5+ only; plain Bane is the sixes-only leg.
	assert_dict(core.spell_bane_window({"bane_def56_low": 5}, {"defense": 5})).is_equal({"bane": true, "from": 5})
	assert_dict(core.spell_bane_window({"bane_def56_low": 5}, {"defense": 4})).is_equal({"bane": false, "from": 6})
	assert_dict(core.spell_bane_window({"bane": true}, {})).is_equal({"bane": true, "from": 6})


func test_ai_spell_asks_the_rules_core_for_its_rule_facts() -> void:
	var real := CoreActivation.rules_core()
	var probe := SpellCoreProbe.new()
	AiEv.core = probe
	var facets := AiSpell.spell_facets(["AP(1)"], AiActRecorder.EPOCH_73_V36)
	var ap := AiSpell.effective_ap({"ap": 1}, {"defense": 4})
	var window := AiSpell.bane_window({"bane": false}, {"defense": 4})
	probe.bridge_answer = "shred"
	var bridged := AiSpell.bridge_flag_for("A Rule The Core Maps")
	var priced := AiSpell.grant_facet("A Rule The Core Maps")
	AiEv.core = real
	var unpriced := AiSpell.grant_facet("Unstoppable")
	assert_dict(facets).override_failure_message("AiSpell.spell_facets ignored the planted core").is_equal({"ap": 41})
	assert_int(ap).override_failure_message("AiSpell.effective_ap ignored the planted core").is_equal(42)
	assert_dict(window).override_failure_message("AiSpell.bane_window ignored the planted core") \
		.is_equal({"bane": true, "from": 3})
	assert_str(bridged).override_failure_message("AiSpell.bridge_flag_for ignored the planted core flag").is_equal("shred")
	assert_str(priced).override_failure_message("AiSpell.grant_facet ignored the planted core flag").is_equal("shred")
	# The estimate's own choice: a flag the table bridges but the estimate does not price stays "".
	assert_str(unpriced).is_equal("")
	assert_int(int(probe.calls.get("spell_bridge_flag", 0))).is_equal(1)
	assert_int(int(probe.calls.get("spell_ev_grant_facet", 0))).is_equal(1)
