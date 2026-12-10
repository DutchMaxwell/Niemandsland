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
