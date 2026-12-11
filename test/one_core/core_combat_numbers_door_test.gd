extends GdUnitTestSuite
## Code Red planner family: the rule numbers the table and the AI estimate read (range gates, Thrust / Rending AP,
## Artillery, Impact / Ravage targets, Shrouding, Banner, Musician, the Battleborn target) and the Impact / Reliable /
## Deadly helpers come from the rules core through typed `NmlCore.combat_*` doors; AiCombatMath is gone.
## The rows hold the answers the deleted AiCombatMath gave on origin/main (a full sweep of every number and helper
## against its door ran before the switch: 0 differences); every door must give the same number.

var core: Object


func before_test() -> void:
	core = CoreActivation.rules_core()


## [door, the deleted AiCombatMath constant's value].
const NUMBER_ROWS := [["combat_long_range_in", 9.0], ["combat_thrust_ap_bonus", 1], ["combat_rending_ap_bonus", 4],
	["combat_artillery_shooter_hit_bonus", 1], ["combat_artillery_target_hit_penalty", 2],
	["combat_impact_hit_target", 2], ["combat_ravage_wound_target", 6], ["combat_unmodified_six", 6],
	["combat_shroud_range_penalty_in", 6.0], ["combat_shroud_charge_penalty_in", 3.0], ["combat_shroud_floor_in", 6.0],
	["combat_banner_morale_bonus", 1], ["combat_musician_move_bonus_in", 1.0], ["combat_battleborn_recover_target", 4]]


func test_the_rule_number_doors_give_the_table_numbers() -> void:
	for row in NUMBER_ROWS:
		var got: Variant = core.call(row[0])
		assert_int(typeof(got)).override_failure_message("%s type" % row[0]).is_equal(typeof(row[1]))
		assert_bool(got == row[1]).override_failure_message("%s = %s, want %s" % [row[0], got, row[1]]).is_true()


## The charge gate (rules 3.6, D-GATE6): 6" from EPOCH_73_V36, the 9" shooting gate below it; the Guarded family's
## charge band is 6" from the same epoch and 0.0 (no band) below it.
func test_the_charge_gates_follow_the_epoch() -> void:
	var at := AiActRecorder.EPOCH_73_V36
	for e in [0, at - 1]:
		assert_float(core.combat_charge_gate_in(e)).is_equal(9.0)
		assert_float(core.combat_charge_over_in(e)).is_equal(0.0)
	for e in [at, at + 1, 140]:
		assert_float(core.combat_charge_gate_in(e)).is_equal(6.0)
		assert_float(core.combat_charge_over_in(e)).is_equal(6.0)


func test_deadly_multiplier_is_tough_capped() -> void:
	# Deadly(3) vs a Tough(3) model → each unsaved wound counts triple.
	assert_int(core.combat_deadly_multiplier(3, 3)).is_equal(3)
	# Deadly(6) vs Tough(3) → capped at the model's Tough (overkill lost).
	assert_int(core.combat_deadly_multiplier(6, 3)).is_equal(3)
	# Deadly(2) vs Tough(3) → the full X (below the cap).
	assert_int(core.combat_deadly_multiplier(2, 3)).is_equal(2)
	# Against a non-Tough unit (Tough 1) Deadly deals only 1.
	assert_int(core.combat_deadly_multiplier(3, 1)).is_equal(1)


## [deadly X, tough, keep, E[min(Binomial(X, keep), cap)]] - the A4 Regeneration read.
const REGEN_ROWS := [[3, 1, 1.0 / 3.0, 0.7037037037037037], [3, 2, 1.0 / 3.0, 0.9629629629629631],
	[6, 3, 4.0 / 6.0, 2.8806584362139915], [2, 5, 0.5, 1.0], [1, 1, 1.0, 1.0]]


func test_deadly_regen_dealt_gives_the_table_numbers() -> void:
	for row in REGEN_ROWS:
		assert_float(core.combat_deadly_regen_dealt(row[0], row[1], row[2])).is_equal_approx(row[3], 1e-12)


func test_impact_total_dice_counter_reduction() -> void:
	# Impact(3), one charging model, one Counter model → 2 rolls.
	assert_int(core.combat_impact_total_dice(3, 1, 1)).is_equal(2)
	# No Counter → X per charging model.
	assert_int(core.combat_impact_total_dice(3, 2, 0)).is_equal(6)
	# The cut never goes negative.
	assert_int(core.combat_impact_total_dice(1, 1, 5)).is_equal(0)


## Battleborn / Steadfast (army books: "roll one die. On a 4+, it stops being Shaken"): the table's recovery die is
## the core's face count at the unit's target.
func test_battleborn_recovers_on_4plus() -> void:
	for row in [[4, 4, 1], [6, 4, 1], [3, 4, 0], [1, 4, 0], [3, 3, 1], [4, 5, 0], [1, 1, 0], [6, 7, 1]]:
		assert_int(core.combat_faces_to_hits(PackedInt64Array([row[0]]), row[1])).is_equal(row[2])


## Reliable (GF/AoF Advanced Rulebook v3.6.0 p.14: "attacks at Quality 2+ with this weapon") sets the base Quality on
## the melee strike path as it does when shooting, and the roll can still be modified on top.
func test_reliable_sets_melee_to_hit_to_two_plus() -> void:
	var q_reliable: int = core.combat_reliable_quality(5, true)
	assert_int(core.combat_modified_hit_target(core.combat_thrust_to_hit(q_reliable, false), 0)).is_equal(2)
	var q_plain: int = core.combat_reliable_quality(5, false)
	assert_int(core.combat_modified_hit_target(core.combat_thrust_to_hit(q_plain, false), 0)).is_equal(5)
	assert_int(core.combat_reliable_quality(4, true)).is_equal(2)
	assert_int(core.combat_reliable_quality(4, false)).is_equal(4)
	assert_int(core.combat_reliable_quality(2, true)).is_equal(2)
