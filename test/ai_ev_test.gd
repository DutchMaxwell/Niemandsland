extends GdUnitTestSuite
## Solo-AI capstone: AiEv — the expected-value metric that fills the official rules' undefined "better
## than" and ranks genuine ties, built on the SAME AiCombatMath helpers as the dice resolution. These
## prove the rule sensitivity the maintainer asked for (Stealth devalues beyond 9", Deadly prefers
## Tough, Blast prefers big units, …), the charge-score hooks (Counter reduces, Fearless raises risk
## tolerance) and determinism.


## A ranged profile dict in the AiShooting shape; override what a case cares about.
func _rprof(over: Dictionary = {}) -> Dictionary:
	var p := {"name": "Rifle", "attacks": 10, "ap": 0, "deadly": 0, "relentless": false, "blast": 0,
		"reliable": false, "surge": false, "rending": false, "bane": false, "thrust": false,
		"counter": false, "range": 24, "rules": []}
	for k in over:
		p[k] = over[k]
	return p


func _mprof(over: Dictionary = {}) -> Dictionary:
	var p := _rprof({"name": "Blades", "range": 0})
	for k in over:
		p[k] = over[k]
	return p


const ATT := {"quality": 4, "models": 5}
const DEF_PLAIN := {"defense": 4, "tough": 1, "models": 5}


func test_profile_ev_baseline_is_attacks_times_hit_times_fail() -> void:
	# No special rules: 10 attacks, hit 4+ (1/2), save 4+ fails 1/2 → 10 × 1/2 × 1/2 = 2.5.
	assert_float(AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)).is_equal_approx(2.5, 0.0001)


func test_stealth_devalues_targets_beyond_nine_inches_only() -> void:
	var stealthy := {"defense": 4, "tough": 1, "models": 5, "stealth": true}
	# Beyond 9": Stealth −1 to hit → lower EV than the same target without Stealth.
	var far_stealth: float = AiEv.profile_ev(_rprof(), ATT, stealthy, 12.0, false)
	var far_plain: float = AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	assert_bool(far_stealth < far_plain).is_true()
	# Within 9" Stealth does nothing (GF v3.5.1 p.14 — "over 9\" away").
	assert_float(AiEv.profile_ev(_rprof(), ATT, stealthy, 8.0, false)).is_equal_approx(
		AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 8.0, false), 0.0001)


func test_deadly_prefers_tough_targets() -> void:
	# Deadly(3): vs Tough(3) each unsaved wound triples; vs Tough 1 it stays single (p.13 + p.10).
	var w := _rprof({"deadly": 3, "attacks": 3})
	var tough3 := {"defense": 4, "tough": 3, "models": 3}
	assert_bool(AiEv.profile_ev(w, ATT, tough3, 12.0, false) >
		AiEv.profile_ev(w, ATT, DEF_PLAIN, 12.0, false) * 2.0).is_true()


func test_deadly_against_regeneration_rolls_every_wound_before_the_cap() -> void:
	# A4 (maintainer ruling 29.10.2026, "Drei Wuerfe muessen gelingen"): a Deadly(3) wound on a 1-wound
	# Regeneration model rolls 3 dice and the model survives only if all 3 succeed (5+ each: 1/27).
	# 10 attacks, hit 4+, save 4+ → 2.5 unsaved, each worth 1 - (1/3)^3 = 26/27 of a wound.
	var w := _rprof({"deadly": 3})
	var regen1 := {"defense": 4, "tough": 1, "models": 5, "regeneration": true, "regen_target": 5}
	assert_float(AiEv.profile_ev(w, ATT, regen1, 12.0, false)).is_equal_approx(2.5 * 26.0 / 27.0, 0.0001)
	# CONTROL: with Tough(3) the cap never bites — 3 wounds × 2/3 kept, as before.
	var regen3 := {"defense": 4, "tough": 3, "models": 5, "regeneration": true, "regen_target": 5}
	assert_float(AiEv.profile_ev(w, ATT, regen3, 12.0, false)).is_equal_approx(2.5 * 3.0 * 2.0 / 3.0, 0.0001)


func test_lacerate_keeps_regeneration_in_the_estimate() -> void:
	# A1 (play test 29.10.2026): Lacerate shares Bane's Defense-6 re-roll but never its Regeneration bypass.
	# 10 attacks, hit 4+ → 5 hits; Defense 4+ with the 6s re-rolled blocks 2/6 + 1/6 × 1/2 = 5/12.
	var regen := {"defense": 4, "tough": 1, "models": 5, "regeneration": true, "regen_target": 5}
	var through := 5.0 * (1.0 - 5.0 / 12.0)
	var lac := _rprof({"bane": true, "rules": ["Lacerate"]})
	assert_float(AiEv.profile_ev(lac, ATT, regen, 12.0, false)).is_equal_approx(through * 2.0 / 3.0, 0.0001)
	# CONTROL: Bane keeps the bypass — the same re-roll, no Regeneration roll.
	var bane := _rprof({"bane": true, "rules": ["Bane"]})
	assert_float(AiEv.profile_ev(bane, ATT, regen, 12.0, false)).is_equal_approx(through, 0.0001)


func test_a_bane_alias_on_a_lacerate_weapon_stamps_no_regeneration_bypass() -> void:
	# The registry fold: a Bane-primitive alias (aof beastmen "Bestial", re-roll only) must not turn the
	# Lacerate weapon's re-roll into a bypass (A1). A Bane weapon keeps its own.
	var u := _boost_carrier(["Bestial"])
	var stamped := AiEv.stamp_sergeant([_mprof({"bane": true, "rules": ["Lacerate"]}),
		_mprof({"bane": true, "rules": ["Bane"]})], u)
	assert_bool(bool((stamped[0] as Dictionary).get("bypass_regen", true))).is_false()
	assert_bool(bool((stamped[1] as Dictionary).get("bypass_regen", false))).is_true()


func test_blast_prefers_big_units() -> void:
	# Blast(3) multiplies each hit by min(X, models): 10-model target doubles+ the 2-model one.
	var w := _rprof({"blast": 3, "attacks": 2})
	var big := {"defense": 4, "tough": 1, "models": 10}
	var small := {"defense": 4, "tough": 1, "models": 2}
	assert_float(AiEv.profile_ev(w, ATT, big, 12.0, false)).is_equal_approx(
		AiEv.profile_ev(w, ATT, small, 12.0, false) * 1.5, 0.0001)   # ×3 vs ×2 multiplier


func test_shielded_and_cover_lower_ev_blast_ignores_cover_only() -> void:
	var shielded := {"defense": 4, "tough": 1, "models": 5, "shielded": true}
	assert_bool(AiEv.profile_ev(_rprof(), ATT, shielded, 12.0, false) <
		AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)).is_true()
	var covered := {"defense": 4, "tough": 1, "models": 5, "in_cover": true}
	var plain_ev: float = AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	assert_bool(AiEv.profile_ev(_rprof(), ATT, covered, 12.0, false) < plain_ev).is_true()
	# Blast ignores cover (GF v3.5.1): the covered target scores the same as the open one.
	var bw := _rprof({"blast": 2})
	assert_float(AiEv.profile_ev(bw, ATT, covered, 12.0, false)).is_equal_approx(
		AiEv.profile_ev(bw, ATT, DEF_PLAIN, 12.0, false), 0.0001)


func test_reliable_rending_bane_raise_ev() -> void:
	var base: float = AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	assert_bool(AiEv.profile_ev(_rprof({"reliable": true}), ATT, DEF_PLAIN, 12.0, false) > base).is_true()
	assert_bool(AiEv.profile_ev(_rprof({"rending": true}), ATT, DEF_PLAIN, 12.0, false) > base).is_true()
	assert_bool(AiEv.profile_ev(_rprof({"bane": true}), ATT, DEF_PLAIN, 12.0, false) > base).is_true()


func test_regeneration_lowers_ev_but_bane_bypasses_it() -> void:
	var regen := {"defense": 4, "tough": 1, "models": 5, "regeneration": true}
	var base: float = AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	# Regeneration ignores each wound on 5+ → ×2/3.
	assert_float(AiEv.profile_ev(_rprof(), ATT, regen, 12.0, false)).is_equal_approx(base * 2.0 / 3.0, 0.0001)
	# A Bane weapon bypasses Regeneration entirely (wave-1 _solo_ignores_regen rule).
	assert_bool(AiEv.profile_ev(_rprof({"bane": true}), ATT, regen, 12.0, false) >
		AiEv.profile_ev(_rprof(), ATT, regen, 12.0, false)).is_true()


func test_charge_score_counter_reduces_and_fearless_raises() -> void:
	# Rules 3.5 leg: below EPOCH_73_V36 the Counter strike-first read is unconditional and the
	# defender's counter_models still cut the Impact pool. The 3.6 legs live in test/v36/mel_05e_test.gd.
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var us := {"quality": 4, "defense": 4, "tough": 1, "models": 5}
	var them := {"quality": 4, "defense": 4, "tough": 1, "models": 5}
	var them_counter := {"quality": 4, "defense": 4, "tough": 1, "models": 5, "counter_models": 5}
	var our_melee: Array = [_mprof()]
	var their_plain: Array = [_mprof({"counter": false})]
	var their_counter: Array = [_mprof({"counter": true})]
	# A Counter defender lowers the charge score (strike-first attrition; same weapons otherwise).
	var vs_plain: float = AiEv.charge_score(our_melee, us, their_plain, them)
	var vs_counter: float = AiEv.charge_score(our_melee, us, their_counter, them_counter)
	# Our Fearless halves the taken-wounds weight (p.13 morale re-roll) → higher score, same matchup.
	var us_fearless := {"quality": 4, "defense": 4, "tough": 1, "models": 5, "fearless": true}
	var vs_fearless: float = AiEv.charge_score(our_melee, us_fearless, their_plain, them)
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	assert_bool(vs_counter < vs_plain).is_true()
	assert_bool(vs_fearless > vs_plain).is_true()


func test_impact_ev_reduced_by_counter_models() -> void:
	# Rules 3.5 leg: below EPOCH_73_V36 Counter still takes Impact dice away. The 3.6 leg lives in
	# test/v36/mel_05e_test.gd.
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var att := {"quality": 4, "impact": 3, "models": 2}
	var no_counter := {"defense": 4, "tough": 1, "models": 5}
	var with_counter := {"defense": 4, "tough": 1, "models": 5, "counter_models": 3}
	var reduced: float = AiEv.impact_ev(att, with_counter)
	var plain: float = AiEv.impact_ev(att, no_counter)
	var no_impact: float = AiEv.impact_ev({"impact": 0, "models": 5}, no_counter)
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	assert_bool(reduced < plain).is_true()
	assert_float(no_impact).is_equal_approx(0.0, 0.0001)


func test_classify_fills_the_undefined_better_than() -> void:
	# No ranged weapon → MELEE (Solo v3.5.0 p.1).
	assert_int(AiEv.classify([{"name": "CCW", "range_value": 0, "attacks": 2, "count": 5, "special_rules": []}],
		{"quality": 4})).is_equal(AiArchetype.Type.MELEE)
	# A rifle squad with a token CCW: ranged EV wins → SHOOTING.
	var rifles: Array = [
		{"name": "Rifle", "range_value": 24, "attacks": 1, "count": 10, "special_rules": []},
		{"name": "Fists", "range_value": 0, "attacks": 1, "count": 2, "special_rules": []},
	]
	assert_int(AiEv.classify(rifles, {"quality": 4})).is_equal(AiArchetype.Type.SHOOTING)
	# A heavy melee unit with a token pistol: melee EV wins → HYBRID (Furious/charge bonuses count).
	var brutes: Array = [
		{"name": "Pistol", "range_value": 12, "attacks": 1, "count": 1, "special_rules": []},
		{"name": "Great Axes", "range_value": 0, "attacks": 4, "count": 5, "special_rules": ["AP(2)"]},
	]
	assert_int(AiEv.classify(brutes, {"quality": 4})).is_equal(AiArchetype.Type.HYBRID)


func test_ev_is_deterministic() -> void:
	var w := _rprof({"deadly": 3, "rending": true, "blast": 2})
	var d := {"defense": 5, "tough": 3, "models": 4, "stealth": true, "in_cover": true}
	assert_float(AiEv.profile_ev(w, ATT, d, 14.0, false)).is_equal_approx(
		AiEv.profile_ev(w, ATT, d, 14.0, false), 0.000001)


# === Wave-4: Destructive and Self-Repair flow through the EV ===

func test_destructive_raises_ev_like_rending_via_ap4_on_sixes() -> void:
	# Destructive upgrades the expected unmodified-6 hits to AP(+4) — more expected wounds than a plain
	# weapon, matching Rending's EV effect (same AP(+4)-on-6 math).
	var plain := AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	var destructive := AiEv.profile_ev(_rprof({"destructive": true}), ATT, DEF_PLAIN, 12.0, false)
	var rending := AiEv.profile_ev(_rprof({"rending": true}), ATT, DEF_PLAIN, 12.0, false)
	assert_bool(destructive > plain).is_true()
	assert_float(destructive).is_equal_approx(rending, 0.0001)


func test_self_repair_regen_target_is_six_and_devalues_shooting() -> void:
	# Self-Repair (6+ ignore) is worth less than Regeneration (5+) to the shooter, and both devalue vs a
	# plain defender — the EV sees the wound-ignore rate, per unit rule.
	var self_repair := {"defense": 4, "tough": 1, "models": 5, "regeneration": true, "regen_target": 6}
	var regen5 := {"defense": 4, "tough": 1, "models": 5, "regeneration": true, "regen_target": 5}
	var plain_ev := AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	var sr_ev := AiEv.profile_ev(_rprof(), ATT, self_repair, 12.0, false)
	var rg_ev := AiEv.profile_ev(_rprof(), ATT, regen5, 12.0, false)
	assert_bool(sr_ev < plain_ev).is_true()      # 6+ ignore reduces wounds
	assert_bool(sr_ev > rg_ev).is_true()          # but less reduction than a 5+ regen


# === Wave-5: the new primitives flow through the EV (the AI VALUES them) ===

func test_shred_raises_ev_by_hits_over_six() -> void:
	# Shred: every save die (one per hit) that rolls a natural 1 deals +1 wound → expected +hits/6,
	# not Deadly-multiplied (mirrors the dice path's save-step reading).
	var base: float = AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	var shred: float = AiEv.profile_ev(_rprof({"shred": true}), ATT, DEF_PLAIN, 12.0, false)
	# 10 attacks at 4+ → 5 expected hits → +5/6 expected shred wounds.
	assert_float(shred).is_equal_approx(base + 5.0 / 6.0, 0.0001)


func test_indirect_ignores_cover_in_the_ev() -> void:
	# Indirect ignores cover from sight obstructions: a covered target scores like an open one.
	var covered := {"defense": 4, "tough": 1, "models": 5, "in_cover": true}
	var w := _rprof({"indirect": true})
	assert_float(AiEv.profile_ev(w, ATT, covered, 12.0, false)).is_equal_approx(
		AiEv.profile_ev(w, ATT, DEF_PLAIN, 12.0, false), 0.0001)
	# A non-Indirect weapon still pays the cover tax (control).
	assert_bool(AiEv.profile_ev(_rprof(), ATT, covered, 12.0, false) <
		AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)).is_true()


func test_sergeant_attacks_add_expected_bonus_hits() -> void:
	# The stamped bearer share adds share/6 expected hits, which then save normally.
	var base: float = AiEv.profile_ev(_rprof(), ATT, DEF_PLAIN, 12.0, false)
	var with_sgt: float = AiEv.profile_ev(_rprof({"sergeant_attacks": 2}), ATT, DEF_PLAIN, 12.0, false)
	# +2/6 expected hits × 1/2 unsaved = +1/6 expected wounds.
	assert_float(with_sgt).is_equal_approx(base + 2.0 / 6.0 * 0.5, 0.0001)


func test_banner_morale_bonus_relaxes_charge_risk() -> void:
	# Banner's +1 morale shaves 1/6 off the wounds-taken risk weight (advisory, tie-breaks only) —
	# a Banner unit scores a contested charge higher than the same unit without it.
	var our_melee := [_mprof({"attacks": 6})]
	var their_melee := [_mprof({"attacks": 6})]
	var us := {"quality": 4, "models": 5, "defense": 4, "tough": 1}
	var us_banner := {"quality": 4, "models": 5, "defense": 4, "tough": 1, "morale_bonus": 1}
	var them := {"defense": 4, "tough": 1, "models": 5, "quality": 4}
	assert_bool(AiEv.charge_score(our_melee, us_banner, their_melee, them) >
		AiEv.charge_score(our_melee, us, their_melee, them)).is_true()


func test_stamp_sergeant_marks_one_profile_with_the_bearers_share_at_epoch_72() -> void:
	# A 5-model unit with Sergeant (core rule — active in the default system): the FIRST profile with
	# attacks carries the bearer's per-model share (10 attacks / 5 models = 2); the second stays clean.
	# The rules 3.5 leg: below EPOCH_73_V36 the share still buys the extra hit on 6s.
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var u := GameUnit.new()
	u.unit_id = "sgt1"
	u.unit_properties = {"player_id": 2, "name": "S", "quality": 4, "defense": 4,
		"special_rules": ["Sergeant"]}
	for i in range(5):
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	var profiles := [_rprof({"attacks": 10}), _rprof({"attacks": 4, "name": "Pistol"})]
	AiEv.stamp_sergeant(profiles, u)
	assert_int(int((profiles[0] as Dictionary).get("sergeant_attacks", 0))).is_equal(2)
	assert_int(int((profiles[1] as Dictionary).get("sergeant_attacks", 0))).is_equal(0)
	# No Sergeant rule → nothing stamped.
	var plain_unit := GameUnit.new()
	plain_unit.unit_id = "sgt2"
	plain_unit.unit_properties = {"player_id": 2, "name": "P", "quality": 4, "defense": 4, "special_rules": []}
	var clean := [_rprof({"attacks": 10})]
	AiEv.stamp_sergeant(clean, plain_unit)
	assert_int(int((clean[0] as Dictionary).get("sergeant_attacks", 0))).is_equal(0)
	assert_int(int((profiles[0] as Dictionary).get("sergeant_ap", 0))).is_equal(0)
	AiActRecorder.rules_epoch = epoch0   # statics leak across gdUnit tests — restore


func test_stamp_sergeant_marks_one_profile_with_the_bearers_ap_share_at_epoch_73() -> void:
	# Rules 3.6: the same bearer share now strikes one AP better instead of buying extra hits on 6s —
	# the FIRST profile with attacks carries the share and the AP bonus, the 3.5 extra-hit share is gone.
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var u := GameUnit.new()
	u.unit_id = "sgt3"
	u.unit_properties = {"player_id": 2, "name": "S", "quality": 4, "defense": 4,
		"special_rules": ["Sergeant"]}
	for i in range(5):
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	var profiles := [_rprof({"attacks": 10}), _rprof({"attacks": 4, "name": "Pistol"})]
	AiEv.stamp_sergeant(profiles, u)
	var first := profiles[0] as Dictionary
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	assert_int(int(first.get("sergeant_ap_attacks", 0))) \
		.override_failure_message("the bearer's share (10 / 5 = 2) must carry the AP bonus").is_equal(2)
	assert_int(int(first.get("sergeant_ap", 0))) \
		.override_failure_message("a Sergeant bearer strikes at AP(+1) from rules 3.6").is_equal(1)
	assert_int(int(first.get("sergeant_attacks", 0))) \
		.override_failure_message("the extra hit on 6s is rules 3.5 only").is_equal(0)
	assert_int(int((profiles[1] as Dictionary).get("sergeant_ap", 0))).is_equal(0)


func test_ctx_for_applies_armor_counts_as_defense() -> void:
	# Armor(4) on a Defense-5 unit: the EV context sees Defense 4 (the same armored_defense the dice
	# path uses — one seam). Without Armor the printed value stays.
	var u := GameUnit.new()
	u.unit_id = "arm1"
	u.unit_properties = {"player_id": 2, "name": "A", "quality": 4, "defense": 5,
		"special_rules": ["Armor(4)", "Tough(3)"]}
	var m := ModelInstance.new()
	m.is_alive = true
	u.models.append(m)
	assert_int(int(AiEv.ctx_for(u)["defense"])).is_equal(4)
	var plain := GameUnit.new()
	plain.unit_id = "arm2"
	plain.unit_properties = {"player_id": 2, "name": "B", "quality": 4, "defense": 5, "special_rules": []}
	var m2 := ModelInstance.new()
	m2.is_alive = true
	plain.models.append(m2)
	assert_int(int(AiEv.ctx_for(plain)["defense"])).is_equal(5)


func test_conditional_ap_raises_ev_only_against_qualifying_targets() -> void:
	# Shatter (AP+2 vs Tough(3)+), stamped as cond_ap: it must raise the EV against a Tough(3) target
	# but do nothing against a Tough(1) target — the target-property gate, valued exactly the way the
	# dice resolution (main._solo_conditional_ap_parts) applies it.
	var shatter := {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3}
	var plain := _rprof()
	var armed := _rprof({"cond_ap": [shatter]})
	var tough_def := {"defense": 3, "tough": 3, "models": 5}
	var soft_def := {"defense": 3, "tough": 1, "models": 5}
	assert_bool(AiEv.profile_ev(armed, ATT, tough_def, 12.0, false)
		> AiEv.profile_ev(plain, ATT, tough_def, 12.0, false)).is_true()
	assert_float(AiEv.profile_ev(armed, ATT, soft_def, 12.0, false)) \
		.is_equal_approx(AiEv.profile_ev(plain, ATT, soft_def, 12.0, false), 0.0001)


func test_crack_on6_ap_raises_ev() -> void:
	# Crack (AP(+2) on unmodified 6s), stamped as on6_ap: the expected six-hits save at the worse AP, so
	# EV rises over a plain weapon. Rending's fixed +4 fallback is covered by the existing rending test.
	var plain := _rprof()
	var crack := _rprof({"on6_ap": 2})
	assert_bool(AiEv.profile_ev(crack, ATT, DEF_PLAIN, 12.0, false)
		> AiEv.profile_ev(plain, ATT, DEF_PLAIN, 12.0, false)).is_true()


func test_to_hit_modifiers_are_one_sum_clamped_once() -> void:
	# D21 (EPOCH_68_MODIFIER_SUM): Q5 vs Artillery + Stealth over 9" with Precise is 5 + 2 - 1 = 6+ (the old
	# per-step clamp walked it back to 5+) — the same EV as a plain Quality-6 shooter at 6+.
	var hard := {"defense": 4, "tough": 1, "models": 5, "stealth": true, "artillery": true}
	assert_float(AiEv.profile_ev(_rprof({"precise": true}), {"quality": 5, "models": 5}, hard, 12.0, false)) \
		.is_equal_approx(AiEv.profile_ev(_rprof(), {"quality": 6, "models": 5}, DEF_PLAIN, 12.0, false), 0.0001)
	# Q2 Thrust charge vs Evasive: 2 - 1 + 1 = 2+ — the same EV as a plain Quality-2 strike.
	var evasive := {"defense": 4, "tough": 1, "models": 5, "evasive": true}
	assert_float(AiEv.profile_ev(_mprof({"thrust": true}), {"quality": 2, "models": 5}, evasive, 0.0, true)) \
		.is_equal_approx(AiEv.profile_ev(_mprof(), {"quality": 2, "models": 5}, DEF_PLAIN, 0.0, false), 0.0001)


func test_precise_raises_ev() -> void:
	# Precise: +1 to hit (any range) raises expected hits and thus EV over a plain weapon.
	var plain := _rprof()
	var precise := _rprof({"precise": true})
	assert_bool(AiEv.profile_ev(precise, ATT, DEF_PLAIN, 12.0, false)
		> AiEv.profile_ev(plain, ATT, DEF_PLAIN, 12.0, false)).is_true()


func test_aura_granted_rules_extracts_base_keeping_qualifier() -> void:
	# "X Aura" = "this model and its unit get X": the core grants the base and only drops the
	# " Aura" suffix; non-aura rules are ignored. (The import expander's input, through the core door.)
	var hero := GameUnit.new()
	hero.unit_properties = {"player_id": 1, "name": "H",
		"special_rules": ["Furious Aura", "Bane in Melee Aura", "Hero"]}
	var body := GameUnit.new()
	body.unit_properties = {"player_id": 1, "name": "U", "special_rules": ["Tough(3)"]}
	var view := {
		"game_system": RulesRegistry.system_of_unit(body),
		"faction_folder": RulesRegistry.faction_of_unit(body),
		"special_rules": body.get_special_rules(),
		"attached_hero_rules": [hero.get_special_rules()],
	}
	var granted: Array = []
	for b in AiEv.core.ev_aura_grants(view, AiActRecorder.rules_epoch):
		granted.append(str(b))
	assert_bool(granted.has("Furious")).is_true()
	assert_bool(granted.has("Bane in Melee")).is_true()
	assert_bool(granted.has("Hero")).is_false()   # not an aura
	assert_int(granted.size()).is_equal(2)


func test_fortified_defender_lowers_ev_against_ap() -> void:
	# Fortified: incoming AP counts as -1 (min 0), so a Fortified defender takes fewer unsaved wounds from
	# an AP weapon -> strictly lower EV than the same defender without it.
	var ap_weapon := _rprof({"ap": 2})
	var plain_def := {"defense": 4, "tough": 1, "models": 5}
	var fort_def := {"defense": 4, "tough": 1, "models": 5, "fortified": true}
	assert_bool(AiEv.profile_ev(ap_weapon, ATT, fort_def, 12.0, false)
		< AiEv.profile_ev(ap_weapon, ATT, plain_def, 12.0, false)).is_true()


func test_guarded_defender_lowers_shooting_ev_only_over_9() -> void:
	# Guarded: "+1 to defense rolls when shot ... from over 9\" away" — the EV drops at long range,
	# stays untouched inside 9", and the melee side is NOT valued here (melee EV runs at dist 0;
	# the dice resolution carries the charged-from-over-9 facet).
	var rifle := _rprof()
	var plain_def := {"defense": 4, "tough": 1, "models": 5}
	var guard_def := {"defense": 4, "tough": 1, "models": 5, "guarded": true}
	assert_bool(AiEv.profile_ev(rifle, ATT, guard_def, 12.0, false)
		< AiEv.profile_ev(rifle, ATT, plain_def, 12.0, false)).is_true()
	assert_float(AiEv.profile_ev(rifle, ATT, guard_def, 6.0, false)) \
		.is_equal_approx(AiEv.profile_ev(rifle, ATT, plain_def, 6.0, false), 0.0001)
	var sword := _mprof()
	assert_float(AiEv.profile_ev(sword, ATT, guard_def, 0.0, true)) \
		.is_equal_approx(AiEv.profile_ev(sword, ATT, plain_def, 0.0, true), 0.0001)


func test_ranged_shrouding_defender_gates_shoot_ev_range() -> void:
	# Ranged Shrouding on the DEFENDER: each profile's working range shrinks -6" (min 6") before the
	# in-range gate. A 24" rifle at 20": gated out vs a shrouded target (18" < 20"), counted at 16";
	# a 6" pistol at 5" still counts (at/below the floor = untouched).
	var rifle := _rprof()
	var plain_def := {"defense": 4, "tough": 1, "models": 5}
	var shroud_def := {"defense": 4, "tough": 1, "models": 5, "ranged_shrouding": true}
	assert_float(AiEv.shoot_ev([rifle], ATT, shroud_def, 20.0)).is_equal_approx(0.0, 0.0001)
	assert_bool(AiEv.shoot_ev([rifle], ATT, plain_def, 20.0) > 0.0).is_true()
	assert_bool(AiEv.shoot_ev([rifle], ATT, shroud_def, 16.0) > 0.0).is_true()
	var pistol := _rprof({"range": 6})
	assert_bool(AiEv.shoot_ev([pistol], ATT, shroud_def, 5.0) > 0.0).is_true()


func test_ravage_raises_melee_ev_and_regen_thins_it() -> void:
	# Ravage(2) on a 3-model unit = 6 dice x 1/6 = ~1 expected direct wound on every melee turn
	# (charging or not); the defender's Regeneration thins it (5+ ignores a third).
	var att_rv := {"quality": 4, "models": 3, "ravage": 2}
	var plain_def := {"defense": 4, "tough": 1, "models": 5}
	var sword := _mprof()
	var with_rv := AiEv.melee_ev([sword], att_rv, plain_def, false)
	var without := AiEv.melee_ev([sword], {"quality": 4, "models": 3}, plain_def, false)
	assert_float(with_rv - without).is_equal_approx(1.0, 0.01)
	var regen_def := {"defense": 4, "tough": 1, "models": 5, "regeneration": true, "regen_target": 5}
	var rv_vs_regen := AiEv.melee_ev([sword], att_rv, regen_def, false) - AiEv.melee_ev([sword], {"quality": 4, "models": 3}, regen_def, false)
	assert_bool(rv_vs_regen < 1.0 - 0.2).is_true()


func test_versatile_defense_projects_the_guarded_ev_flag() -> void:
	# Versatile Defense's consistently-played def-half rides the SAME "guarded" EV flag as Guarded —
	# ctx_for sets it for either rule (one flag, one dice-path arithmetic).
	var u := GameUnit.new()
	u.unit_properties = {"player_id": 2, "name": "U", "quality": 4, "defense": 4,
		"special_rules": ["Versatile Defense"]}
	var mi := ModelInstance.new(); mi.is_alive = true; u.models.append(mi)
	assert_bool(bool(AiEv.ctx_for(u).get("guarded", false))).is_true()
	var plain := GameUnit.new()
	plain.unit_properties = {"player_id": 2, "name": "P", "quality": 4, "defense": 4, "special_rules": []}
	var mp := ModelInstance.new(); mp.is_alive = true; plain.models.append(mp)
	assert_bool(bool(AiEv.ctx_for(plain).get("guarded", false))).is_false()


func test_heavy_impact_adds_an_ap1_pool_and_counter_strips_it_first() -> void:
	# Heavy Impact(1) on 2 models = 2 extra dice saving at AP(1): the charge EV rises above the plain
	# Impact-only attacker, and 2 Counter models strip exactly the heavy pool (defender-optimal).
	# Rules 3.5 leg: below EPOCH_73_V36 Counter still strips the heavy pool. The 3.6 leg lives in
	# test/v36/mel_05e_test.gd.
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var plain_def := {"defense": 4, "tough": 1, "models": 5}
	var att_imp := {"quality": 4, "models": 2, "impact": 1}
	var att_both := {"quality": 4, "models": 2, "impact": 1, "heavy_impact": 1}
	var heavy_ev: float = AiEv.impact_ev(att_both, plain_def)
	var impact_only_ev: float = AiEv.impact_ev(att_imp, plain_def)
	var counter_def := {"defense": 4, "tough": 1, "models": 5, "counter_models": 2}
	var stripped_ev: float = AiEv.impact_ev(att_both, counter_def)
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	assert_bool(heavy_ev > impact_only_ev).is_true()
	assert_float(stripped_ev).is_equal_approx(impact_only_ev, 0.0001)   # heavy pool fully stripped


func test_has_exact_rule_rejects_prefix_match() -> void:
	# has_special_rule matches by PREFIX — the exact reader must not: an "Unpredictable Fighter" unit
	# does NOT carry the generic "Unpredictable" (and ratings are stripped: "Impact(3)" carries Impact).
	var u := GameUnit.new()
	u.unit_properties = {"player_id": 2, "name": "U", "quality": 4,
		"special_rules": ["Unpredictable Fighter", "Impact(3)"]}
	assert_bool(CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(u, false), "Unpredictable Fighter")).is_true()
	assert_bool(CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(u, false), "Unpredictable")).is_false()
	assert_bool(CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(u, false), "Impact")).is_true()
	assert_bool(CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(null, false), "Impact")).is_false()


func test_ferocious_stamps_surge_onto_every_profile() -> void:
	# Ferocious (unit rule) = every weapon the unit uses gets Surge; stamp_sergeant sets the surge facet
	# on all profiles. Exact match: "Ferocious Boost" (a different rule) must NOT trigger it.
	var u := GameUnit.new()
	u.unit_properties = {"player_id": 2, "name": "U", "quality": 4, "special_rules": ["Ferocious", "Tough(3)"]}
	var mi := ModelInstance.new(); mi.is_alive = true; u.models.append(mi)
	var profs := [_rprof(), _mprof()]
	AiEv.stamp_sergeant(profs, u)
	assert_bool(bool((profs[0] as Dictionary).get("surge", false))).is_true()
	assert_bool(bool((profs[1] as Dictionary).get("surge", false))).is_true()
	var u2 := GameUnit.new()
	u2.unit_properties = {"player_id": 2, "name": "U2", "quality": 4, "special_rules": ["Enhanced Ferocious"]}
	var mi2 := ModelInstance.new(); mi2.is_alive = true; u2.models.append(mi2)
	var profs2 := [_rprof()]
	AiEv.stamp_sergeant(profs2, u2)
	assert_bool(bool((profs2[0] as Dictionary).get("surge", false))).is_false()


func test_surge_mark_is_active_when_the_system_book_is_empty() -> void:
	# An empty mechanics map means every printed rule is active; the core needs the view's
	# book_empty flag to see Surge Mark before epoch 44 and stamp Surge on every profile.
	var epoch0: int = AiActRecorder.rules_epoch
	var override0: Variant = RulesRegistry.map_path_override.get("gf", null)
	RulesRegistry.map_path_override["gf"] = "res://assets/solo/__missing_empty_book__.json"
	RulesRegistry.reset_cache()
	AiActRecorder.rules_epoch = 43
	var u := GameUnit.new()
	u.unit_properties = {"player_id": 2, "name": "U", "quality": 4, "special_rules": ["Surge Mark"],
		"game_system": "gf", "faction_folder": "", "item_grants": {}}
	var mi := ModelInstance.new(); mi.is_alive = true; u.models.append(mi)
	var profs := [_rprof(), _mprof()]
	AiEv.stamp_sergeant(profs, u)
	AiActRecorder.rules_epoch = epoch0
	if override0 == null:
		RulesRegistry.map_path_override.erase("gf")
	else:
		RulesRegistry.map_path_override["gf"] = override0
	RulesRegistry.reset_cache()
	assert_bool(bool((profs[0] as Dictionary).get("surge", false))).is_true()
	assert_bool(bool((profs[1] as Dictionary).get("surge", false))).is_true()


func test_ignores_cover_weapon_skips_the_cover_save_in_ev() -> void:
	# Head wave 1: the dice path grants Ignores Cover the base defense (main.gd save_def gate);
	# the EV judge must value the same volley the same way — covered target, flagged weapon,
	# EV equals the open-ground EV and beats the unflagged weapon into the same cover.
	var covered := {"defense": 4, "tough": 1, "models": 5, "in_cover": true}
	var open := {"defense": 4, "tough": 1, "models": 5}
	var flagged: float = AiEv.profile_ev(_rprof({"ignores_cover": true}), ATT, covered, 12.0, false)
	var plain_covered: float = AiEv.profile_ev(_rprof(), ATT, covered, 12.0, false)
	var plain_open: float = AiEv.profile_ev(_rprof(), ATT, open, 12.0, false)
	assert_float(flagged).is_equal_approx(plain_open, 0.0001)
	assert_bool(flagged > plain_covered).is_true()


func test_unstoppable_clamps_negative_hit_modifiers_in_ev() -> void:
	# Head wave 1: dice clamp the composed situational modifier at 0 for Unstoppable weapons
	# (main.gd:5946/9712) BEFORE Precise/Versatile. Shooting into Stealth beyond 9" carries −1;
	# the flagged weapon's EV must equal the no-penalty volley, the unflagged one stays lower.
	var stealthy := {"defense": 4, "tough": 1, "models": 5, "stealth": true}
	var plain_def := {"defense": 4, "tough": 1, "models": 5}
	var clamped: float = AiEv.profile_ev(_rprof({"unstoppable": true}), ATT, stealthy, 12.0, false)
	var penalized: float = AiEv.profile_ev(_rprof(), ATT, stealthy, 12.0, false)
	var free: float = AiEv.profile_ev(_rprof({"unstoppable": true}), ATT, plain_def, 12.0, false)
	assert_float(clamped).is_equal_approx(free, 0.0001)
	assert_bool(clamped > penalized).is_true()
	# Melee side: Evasive imposes −1 on the charge — same clamp, same equality.
	var evasive := {"defense": 4, "tough": 1, "models": 5, "evasive": true}
	var m_clamped: float = AiEv.profile_ev(_mprof({"unstoppable": true}), ATT, evasive, 0.0, true)
	var m_free: float = AiEv.profile_ev(_mprof({"unstoppable": true}), ATT, plain_def, 0.0, true)
	assert_float(m_clamped).is_equal_approx(m_free, 0.0001)


func _boost_carrier(rules: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "bb1"
	u.unit_properties = {"player_id": 2, "name": "BB", "quality": 4, "defense": 4,
		"game_system": "aof", "faction_folder": "beastmen", "special_rules": rules}
	return u


# === MEL-07e: the AI's melee EV sees a Parry unit's cancels; its Impact EV does not (Impact is not parried) ===

func test_melee_ev_into_a_parry_unit_drops_to_the_expected_value() -> void:
	# 10 attacks at 4+ = 5 expected hits; 5 Parry dice cancel min(5, 5)/6 = 5/6 hit; the Defense 4+
	# save halves it, so 2.5 wounds become 2.0833 (a 1/6 relative drop).
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var att := {"quality": 4, "models": 1}
	var plain := {"defense": 4, "tough": 1, "models": 5}
	var parry := {"defense": 4, "tough": 1, "models": 5, "parry_dice": 1}
	assert_float(AiEv.melee_ev([_mprof({"attacks": 10})], att, plain, false)) \
		.override_failure_message("the no-Parry baseline is 2.5") \
		.is_equal_approx(2.5, 0.0001)
	assert_float(AiEv.melee_ev([_mprof({"attacks": 10})], att, parry, false)) \
		.override_failure_message("Parry must take the expected 5/12 wound off the melee EV") \
		.is_equal_approx(25.0 / 12.0, 0.0001)
	AiActRecorder.rules_epoch = epoch0


func test_impact_ev_ignores_a_parry_defender() -> void:
	# Maintainer ruling on rules 3.6: Impact hits are not parried (Parry reduces ordinary melee hits only),
	# so the Impact EV into a Parry unit is the no-Parry value: Impact(6) hits on 2+ = 5 hits, the
	# Defense 4+ save halves them to 2.5 wounds.
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var att := {"quality": 4, "impact": 6, "models": 1}
	var plain := {"defense": 4, "tough": 1, "models": 5}
	var parry := {"defense": 4, "tough": 1, "models": 5, "parry_dice": 1}
	assert_float(AiEv.impact_ev(att, plain)) \
		.override_failure_message("the no-Parry baseline is 2.5") \
		.is_equal_approx(2.5, 0.0001)
	assert_float(AiEv.impact_ev(att, parry)) \
		.override_failure_message("Parry must not take anything off the Impact EV") \
		.is_equal_approx(2.5, 0.0001)
	# The Heavy Impact pool is Impact too: same answer with and without Parry.
	var heavy := {"quality": 4, "heavy_impact": 6, "models": 1}
	assert_float(AiEv.impact_ev(heavy, parry)) \
		.override_failure_message("Parry must not take anything off the Heavy Impact EV") \
		.is_equal_approx(AiEv.impact_ev(heavy, plain), 0.0001)
	AiActRecorder.rules_epoch = epoch0


func test_melee_ev_into_a_parry_unit_is_unchanged_at_epoch_72() -> void:
	# CONTROL: below epoch 73 the Parry stamp is off, so the same hand-built ctx keeps today's value.
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var att := {"quality": 4, "models": 1}
	var plain := {"defense": 4, "tough": 1, "models": 5}
	var parry := {"defense": 4, "tough": 1, "models": 5, "parry_dice": 1}
	assert_float(AiEv.melee_ev([_mprof({"attacks": 10})], att, parry, false)) \
		.override_failure_message("epoch 72 must keep today's value") \
		.is_equal_approx(AiEv.melee_ev([_mprof({"attacks": 10})], att, plain, false), 0.0001)
	AiActRecorder.rules_epoch = epoch0


func test_ctx_for_reads_parry_dice_only_at_epoch_73() -> void:
	var epoch0: int = AiActRecorder.rules_epoch
	var u := GameUnit.new()
	u.unit_id = "par1"
	u.unit_properties = {"player_id": 2, "name": "P", "game_system": "gf", "quality": 4,
		"defense": 4, "special_rules": ["Parry(1)"]}
	var m := ModelInstance.new()
	m.is_alive = true
	u.models.append(m)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var at73: int = int(AiEv.ctx_for(u).get("parry_dice", 0))
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var at72: int = int(AiEv.ctx_for(u).get("parry_dice", 0))
	AiActRecorder.rules_epoch = epoch0
	assert_int(at73).override_failure_message("Parry(1) adds one die per carrier at 73").is_equal(1)
	assert_int(at72).override_failure_message("the Parry stamp is off below 73").is_equal(0)


# === GF/AoF Core Rules v3.6.1 (Impact): a Fatigued charger rolls no Impact or Heavy Impact dice ===

## Mirrors `EPOCH_161_FATIGUED_IMPACT_EV` (core/nml-core/src/acts.rs).
const EPOCH_161_FATIGUED_IMPACT_EV := 161


func test_fatigued_charger_prices_no_impact_at_the_live_epoch() -> void:
	var def := {"defense": 4, "tough": 1, "models": 5}
	var impact_fatigued := {"quality": 4, "impact": 6, "models": 1, "fatigued": true}
	assert_float(AiEv.impact_ev(impact_fatigued, def)) \
		.override_failure_message("live epoch (%d) must zero Fatigued Impact EV" % AiActRecorder.rules_epoch) \
		.is_equal_approx(0.0, 0.0001)


func test_fatigued_charger_prices_no_impact_at_pending_epoch_161() -> void:
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = EPOCH_161_FATIGUED_IMPACT_EV
	var def := {"defense": 4, "tough": 1, "models": 5}
	var impact_fatigued := {"quality": 4, "impact": 6, "models": 1, "fatigued": true}
	var heavy_fatigued := {"quality": 4, "heavy_impact": 6, "models": 1, "fatigued": true}
	var both_fatigued := {"quality": 4, "impact": 3, "heavy_impact": 3, "models": 2, "fatigued": true}
	var impact_fresh := {"quality": 4, "impact": 6, "models": 1, "fatigued": false}
	var heavy_fresh := {"quality": 4, "heavy_impact": 6, "models": 1, "fatigued": false}
	var no_impact_fatigued := {"quality": 4, "impact": 0, "models": 1, "fatigued": true}
	var ev_impact_fatigued: float = AiEv.impact_ev(impact_fatigued, def)
	var ev_heavy_fatigued: float = AiEv.impact_ev(heavy_fatigued, def)
	var ev_both_fatigued: float = AiEv.impact_ev(both_fatigued, def)
	var ev_impact_fresh: float = AiEv.impact_ev(impact_fresh, def)
	var ev_heavy_fresh: float = AiEv.impact_ev(heavy_fresh, def)
	var melee_with_impact: float = AiEv.melee_ev([_mprof({"attacks": 6})], impact_fatigued, def, true)
	var melee_without_impact: float = AiEv.melee_ev([_mprof({"attacks": 6})], no_impact_fatigued, def, true)
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	assert_float(ev_impact_fatigued) \
		.override_failure_message("epoch 161: a Fatigued charger prices no Impact wounds (got %.4f)" % ev_impact_fatigued) \
		.is_equal(0.0)
	assert_float(ev_heavy_fatigued) \
		.override_failure_message("epoch 161: a Fatigued charger prices no Heavy Impact wounds (got %.4f)" % ev_heavy_fatigued) \
		.is_equal(0.0)
	assert_float(ev_both_fatigued) \
		.override_failure_message("epoch 161: a Fatigued charger with both Impact pools prices 0.0 (got %.4f)" % ev_both_fatigued) \
		.is_equal(0.0)
	assert_float(ev_impact_fresh) \
		.override_failure_message("control: a fresh Impact(6) charger still prices 2.5 wounds") \
		.is_equal_approx(2.5, 0.0001)
	assert_float(ev_heavy_fresh) \
		.override_failure_message("control: a fresh Heavy Impact(6) charger still prices 10/3 wounds") \
		.is_equal_approx(10.0 / 3.0, 0.0001)
	assert_float(melee_with_impact) \
		.override_failure_message("epoch 161: charging melee_ev adds no Impact for a Fatigued charger (got %.4f vs %.4f)" % [melee_with_impact, melee_without_impact]) \
		.is_equal_approx(melee_without_impact, 0.0001)


func test_fatigued_charger_keeps_legacy_impact_below_pending_epoch_161() -> void:
	var epoch0: int = AiActRecorder.rules_epoch
	var def := {"defense": 4, "tough": 1, "models": 5}
	var impact_fatigued := {"quality": 4, "impact": 6, "models": 1, "fatigued": true}
	var impact_fresh := {"quality": 4, "impact": 6, "models": 1, "fatigued": false}
	var heavy_fatigued := {"quality": 4, "heavy_impact": 6, "models": 1, "fatigued": true}
	var heavy_fresh := {"quality": 4, "heavy_impact": 6, "models": 1, "fatigued": false}
	AiActRecorder.rules_epoch = EPOCH_161_FATIGUED_IMPACT_EV - 1
	var impact_160_fatigued: float = AiEv.impact_ev(impact_fatigued, def)
	var impact_160_fresh: float = AiEv.impact_ev(impact_fresh, def)
	var heavy_160_fatigued: float = AiEv.impact_ev(heavy_fatigued, def)
	var heavy_160_fresh: float = AiEv.impact_ev(heavy_fresh, def)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_145_GROWTH_BALANCES
	var impact_145_fatigued: float = AiEv.impact_ev(impact_fatigued, def)
	var impact_145_fresh: float = AiEv.impact_ev(impact_fresh, def)
	var heavy_145_fatigued: float = AiEv.impact_ev(heavy_fatigued, def)
	var heavy_145_fresh: float = AiEv.impact_ev(heavy_fresh, def)
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	assert_float(impact_160_fatigued) \
		.override_failure_message("epoch 160: legacy Impact estimate is unchanged for a Fatigued charger") \
		.is_equal_approx(impact_160_fresh, 0.0001)
	assert_float(impact_160_fatigued).is_equal_approx(2.5, 0.0001)
	assert_float(heavy_160_fatigued) \
		.override_failure_message("epoch 160: legacy Heavy Impact estimate is unchanged for a Fatigued charger") \
		.is_equal_approx(heavy_160_fresh, 0.0001)
	assert_float(impact_145_fatigued) \
		.override_failure_message("epoch 145: live Impact estimate is unchanged for a Fatigued charger") \
		.is_equal_approx(impact_145_fresh, 0.0001)
	assert_float(heavy_145_fatigued) \
		.override_failure_message("epoch 145: live Heavy Impact estimate is unchanged for a Fatigued charger") \
		.is_equal_approx(heavy_145_fresh, 0.0001)


func test_act_recorder_mirrors_epoch_161_fatigued_impact_ev() -> void:
	var rec: Script = load("res://scripts/solo/act_recorder.gd") as Script
	assert_int(int(rec.get_script_constant_map().get("EPOCH_161_FATIGUED_IMPACT_EV", 0))) \
		.override_failure_message("AiActRecorder must mirror EPOCH_161_FATIGUED_IMPACT_EV (161)") \
		.is_equal(EPOCH_161_FATIGUED_IMPACT_EV)
	assert_bool(AiActRecorder.rules_epoch >= EPOCH_161_FATIGUED_IMPACT_EV) \
		.override_failure_message("epoch 161 must be live at rules_epoch") \
		.is_true()
