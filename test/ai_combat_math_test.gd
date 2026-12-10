extends GdUnitTestSuite
## Solo-AI M2: AiCombatMath turns rolled dice FACES into hits / wounds / morale outcomes per OPR core.


func test_deadly_multiplier_is_tough_capped() -> void:
	# Deadly(3) vs a Tough(3) model → each unsaved wound counts triple.
	assert_int(AiCombatMath.deadly_multiplier(3, 3)).is_equal(3)
	# Deadly(6) vs Tough(3) → capped at the model's Tough (overkill lost).
	assert_int(AiCombatMath.deadly_multiplier(6, 3)).is_equal(3)
	# Deadly(2) vs Tough(3) → the full X (below the cap).
	assert_int(AiCombatMath.deadly_multiplier(2, 3)).is_equal(2)
	# Against a non-Tough unit (Tough 1) Deadly deals only 1 (per the p.10 clarification).
	assert_int(AiCombatMath.deadly_multiplier(3, 1)).is_equal(1)


func test_rending_ap_bonus_is_plus_four() -> void:
	assert_int(AiCombatMath.RENDING_AP_BONUS).is_equal(4)


func test_impact_total_dice_counter_reduction() -> void:
	# The rulebook example (p.13 Counter): Impact(3), one charging model, one Counter model → 2 rolls.
	assert_int(AiCombatMath.impact_total_dice(3, 1, 1)).is_equal(2)
	# No Counter → X per charging model.
	assert_int(AiCombatMath.impact_total_dice(3, 2, 0)).is_equal(6)
	# The reduction is "-1 TOTAL Impact rolls per model with Counter" and never goes negative.
	assert_int(AiCombatMath.impact_total_dice(1, 1, 5)).is_equal(0)


# === Wave-4 army-book rules (Robot Legions / Battle Brothers / Mummified Undead) ===

func test_battleborn_recovers_on_4plus() -> void:
	# Round-start Shaken recovery (army-book text): 4+ clears Shaken, 1-3 does not.
	assert_bool(AiCombatMath.battleborn_recovers(4)).is_true()
	assert_bool(AiCombatMath.battleborn_recovers(6)).is_true()
	assert_bool(AiCombatMath.battleborn_recovers(3)).is_false()
	assert_bool(AiCombatMath.battleborn_recovers(1)).is_false()
	# Steadfast shares the seam with a registry-tuned target — an explicit target is honoured.
	assert_bool(AiCombatMath.battleborn_recovers(3, 3)).is_true()
	assert_bool(AiCombatMath.battleborn_recovers(4, 5)).is_false()


func test_piercing_fighter_condition_selects_melee_independent_of_charge() -> void:
	var params := {"ap_bonus": 1, "condition": "in_melee"}
	for charging in [false, true]:
		assert_int(AiCombatMath.conditional_ap_bonus(params, 1, 4, charging, -1.0, true)).is_equal(1)
		assert_int(AiCombatMath.conditional_ap_bonus(params, 1, 4, charging, 12.0, false)).is_equal(0)


func test_piercing_shooter_condition_selects_shooting_independent_of_distance() -> void:
	var params := {"ap_bonus": 1, "condition": "ranged"}
	for charging in [false, true]:
		for distance in [-1.0, 0.0, 8.0, 12.0]:
			assert_int(AiCombatMath.conditional_ap_bonus(params, 1, 4, charging, distance, false)).is_equal(1)
			assert_int(AiCombatMath.conditional_ap_bonus(params, 1, 4, charging, distance, true)).is_equal(0)


func test_conditional_ap_range_gates() -> void:
	# Piercing Hunter: AP(+1) only when shooting from over 9" — melee and close shots stay flat;
	# dist -1 (unknown) is conservative.
	var ph := {"ap_bonus": 1, "condition": "ranged_over", "over_in": 9.0}
	assert_int(AiCombatMath.conditional_ap_bonus(ph, 1, 4, false, 12.0, false)).is_equal(1)
	assert_int(AiCombatMath.conditional_ap_bonus(ph, 1, 4, false, 8.0, false)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(ph, 1, 4, false, 12.0, true)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(ph, 1, 4, false)).is_equal(0)
	# Slayer: AP(+2) vs Tough>=3, but from EPOCH_73_V36 only on a HOLD shot or a charge. The old
	# over-9" leg lives below 73 (pinned by test/v36/sho_20_test.gd); an EV caller with no Hold
	# state gets nothing.
	var sl := {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "ranged_over_or_charge", "over_in": 9.0}
	var held := {"held": true}
	assert_int(AiCombatMath.conditional_ap_bonus(sl, 3, 4, false, 12.0, false, held)).is_equal(2)
	assert_int(AiCombatMath.conditional_ap_bonus(sl, 3, 4, false, 12.0, false)).is_equal(0)  # Hold unknown
	assert_int(AiCombatMath.conditional_ap_bonus(sl, 3, 4, true, -1.0, true)).is_equal(2)
	assert_int(AiCombatMath.conditional_ap_bonus(sl, 3, 4, false, 6.0, false, held)).is_equal(2)
	assert_int(AiCombatMath.conditional_ap_bonus(sl, 1, 4, false, 12.0, false, held)).is_equal(0)


func test_ranged_slayer_gate_only_ranged_over() -> void:
	# Ranged Slayer (gf/aof 3.5.3): AP(+2) on shots over 9" — a GATE-ONLY spec. The mechanics map
	# carries the range leg in "gate" ("ranged_over") with NO target-property "condition"
	# (assets/solo/rules_mechanics_gf.json:2752), so the gate IS the condition, mirroring the
	# core's named arm (core/nml-core/src/combat.rs:370). Melee, close shots and an unknown
	# distance (-1) stay flat; the gate is strict (> 9"), 9.0" itself counts as close.
	var rs := {"ap_bonus": 2, "threshold": 3, "gate": "ranged_over", "over_in": 9.0}
	assert_int(AiCombatMath.conditional_ap_bonus(rs, 1, 4, false, 12.0, false)).is_equal(2)
	assert_int(AiCombatMath.conditional_ap_bonus(rs, 1, 4, false, 9.0, false)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(rs, 1, 4, false, 8.0, false)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(rs, 1, 4, false, -1.0, false)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(rs, 1, 4, false, 12.0, true)).is_equal(0)
	# A Slayer-shaped spec WITH a target property keeps its own condition — the gate-only
	# normalisation must not eat it (Slayer: vs Tough>=3, a Hold shot or a charge from 73).
	var sl := {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "ranged_over_or_charge", "over_in": 9.0}
	var held := {"held": true}
	assert_int(AiCombatMath.conditional_ap_bonus(sl, 3, 4, false, 12.0, false, held)).is_equal(2)
	assert_int(AiCombatMath.conditional_ap_bonus(sl, 1, 4, false, 12.0, false, held)).is_equal(0)


func test_point_blank_piercing_ranged_within_boundary() -> void:
	# Point-Blank Piercing (gf): AP(+1) when shooting enemies within 12" — the cap is INCLUSIVE
	# (12.0" itself counts, mirroring core/nml-core/src/combat.rs:389), an unknown distance (-1)
	# stays shut, melee never fires, and an unstamped within_in (0.0) is inert.
	var pbp := {"ap_bonus": 1, "condition": "ranged_within", "within_in": 12.0}
	assert_int(AiCombatMath.conditional_ap_bonus(pbp, 1, 4, false, 8.0, false)).is_equal(1)
	assert_int(AiCombatMath.conditional_ap_bonus(pbp, 1, 4, false, 12.0, false)).is_equal(1)
	assert_int(AiCombatMath.conditional_ap_bonus(pbp, 1, 4, false, 12.5, false)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(pbp, 1, 4, false, 14.0, false)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(pbp, 1, 4, false, -1.0, false)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus(pbp, 1, 4, false, 12.0, true)).is_equal(0)
	assert_int(AiCombatMath.conditional_ap_bonus({"ap_bonus": 1, "condition": "ranged_within"}, 1, 4, false, 6.0, false)).is_equal(0)


## Field-test finding 9: Reliable (GF/AoF v3.5.1 p.14, "shoots at Quality 2+") must set the base Quality on
## the MELEE strike path exactly as it does when shooting — a Reliable strike hits on 2+, and the roll can
## still be modified on top (Thrust on a charge). Pins the composition the strike phase now uses.
func test_reliable_sets_melee_to_hit_to_two_plus() -> void:
	# A Quality-5 model with a Reliable melee weapon strikes at 2+ (not 5+).
	var q_reliable := AiCombatMath.reliable_quality(5, true)
	assert_int(AiEv.core.combat_modified_hit_target(AiEv.core.combat_thrust_to_hit(q_reliable, false), 0)).is_equal(2)
	# Without Reliable the same weapon still needs 5+.
	var q_plain := AiCombatMath.reliable_quality(5, false)
	assert_int(AiEv.core.combat_modified_hit_target(AiEv.core.combat_thrust_to_hit(q_plain, false), 0)).is_equal(5)


# === Wave-5 primitives (registry-derived params; semantics verified against the official rulebook PDFs) ===

func test_conditional_ap_bonus_target_property_rules() -> void:
	# The generic target-property AP rules, driven entirely by registry params (wave-5 "primitive
	# families first"): Shatter/Tear (vs Tough), Melee Slayer (vs Tough + charge only), Disintegrate
	# (vs good armour). tough / defense are the target's; is_charging the bearer's.
	var shatter := {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3}
	assert_int(AiCombatMath.conditional_ap_bonus(shatter, 3, 4, false)).is_equal(2)   # Tough(3) -> +2
	assert_int(AiCombatMath.conditional_ap_bonus(shatter, 2, 4, false)).is_equal(0)   # Tough(2) -> none
	var tear := {"ap_bonus": 4, "condition": "vs_tough_ge", "threshold": 9}
	assert_int(AiCombatMath.conditional_ap_bonus(tear, 9, 2, false)).is_equal(4)      # Tough(9) -> +4
	assert_int(AiCombatMath.conditional_ap_bonus(tear, 6, 2, false)).is_equal(0)      # Tough(6) -> none
	# Melee Slayer: same Tough(3) gate BUT only while charging.
	var slayer := {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "charge_only": true}
	assert_int(AiCombatMath.conditional_ap_bonus(slayer, 3, 4, true)).is_equal(2)     # charging -> +2
	assert_int(AiCombatMath.conditional_ap_bonus(slayer, 3, 4, false)).is_equal(0)    # not charging -> none
	# Disintegrate: vs well-armoured targets (save value <= 3 is better armour).
	var disint := {"ap_bonus": 2, "condition": "vs_armor", "threshold": 3}
	assert_int(AiCombatMath.conditional_ap_bonus(disint, 1, 3, false)).is_equal(2)    # Defense 3+ -> +2
	assert_int(AiCombatMath.conditional_ap_bonus(disint, 1, 4, false)).is_equal(0)    # Defense 4+ -> none
	# Piercing Assault: AP(+1) purely while charging, no target property.
	var pierce := {"ap_bonus": 1, "condition": "on_charge"}
	assert_int(AiCombatMath.conditional_ap_bonus(pierce, 1, 5, true)).is_equal(1)     # charging -> +1
	assert_int(AiCombatMath.conditional_ap_bonus(pierce, 9, 2, false)).is_equal(0)    # not charging -> none
	# No params / no bonus -> inert (the byte-identical fallback when the map is absent).
	assert_int(AiCombatMath.conditional_ap_bonus({}, 9, 2, true)).is_equal(0)


## #314 — the to-hit breakdown must print whenever ANY rule spoke, even at NET 0:
## Artillery +1 + "Indirect moved -1" cancelled to 0 and the old mod==0 guard
## swallowed both lines — the applied bonus read as nondeterministic in the log,
## and the #224 "no +1" transparency lines vanished the same way.
func test_hit_mod_worth_logging_prints_cancelled_modifiers() -> void:
	assert_bool(AiCombatMath.hit_mod_worth_logging(0, "Artillery +1, Indirect moved -1")).is_true()
	assert_bool(AiCombatMath.hit_mod_worth_logging(0, "Artillery: no +1 (target within 9\")")).is_true()
	assert_bool(AiCombatMath.hit_mod_worth_logging(1, "Artillery +1")).is_true()


## Unmodified shots stay silent — no note, no net modifier, no line (spam guard).
func test_hit_mod_worth_logging_stays_silent_without_notes() -> void:
	assert_bool(AiCombatMath.hit_mod_worth_logging(0, "")).is_false()
	assert_bool(AiCombatMath.hit_mod_worth_logging(0, "   ")).is_false()
