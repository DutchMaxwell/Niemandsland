class_name AiCombatMath
extends RefCounted
## Solo-AI M2 — pure OPR (Solo/Co-Op v3.5.0 core) combat resolution math. No dice are rolled here; these
## take the FACES that were physically rolled in the dice tray and turn them into hits / wounds / morale
## outcomes, so shooting, melee and morale share one tested rule core. Headless-testable.
##
## OPR core rules encoded:
##   - To-hit: roll one die per Attack; a result >= the attacker's Quality is a hit.
##   - Saves:  the defender rolls one die per hit; a result >= its Defense blocks the hit. AP(X) worsens
##             the save by X (the die must be X higher), i.e. the effective target is Defense + AP.

# ===== Constants (each cites its OPR source) =====

## The unmodified maximum d6 face — the trigger for the "on a 6" weapon rules (Surge / Furious / Rending),
## and the guaranteed-block face Bane forces the defender to re-roll (GF/AoF Advanced Rules v3.5.1: "rolls
## of 6 always succeed"). Named so the 6-face rules read the same constant.
const UNMODIFIED_SIX: int = 6

## Impact(X) hit target (GF/AoF Advanced Rules v3.5.1, p.13): "Roll X dice when attacking after charging,
## unless fatigued. For each 2+ the target takes one hit."
const IMPACT_HIT_TARGET: int = 2

## Battleborn round-start Shaken recovery target (wave-4 army-book rule, Battle Brothers — official Army
## Forge text: "If a unit where all models have this rule is Shaken at the beginning of the round, roll one
## die. On a 4+, it stops being Shaken."). Distinct from Fearless (which rescues a FAILED morale test); this
## fires at ROUND START and does not consume the unit's activation.
const BATTLEBORN_RECOVER_TARGET: int = 4

## Rending armour-piercing bonus (GF/AoF Advanced Rules v3.5.1, p.14): "on unmodified results of 6 to hit,
## those hits get AP(+4)."
const RENDING_AP_BONUS: int = 4

## Thrust armour-piercing bonus (GF/AoF Advanced Rules v3.5.1, p.14): "When charging, gets +1 to hit rolls
## and AP(+1) in melee."
const THRUST_AP_BONUS: int = 1

## Best achievable to-hit target after positive modifiers: a natural 1 always misses, so 2+ is the ceiling
## (GF/AoF Advanced Rules v3.5.1, p.1 "Modifiers": "rolls of 1 always fail").
const BEST_HIT_TARGET: int = 2

## The "over 9 inches" range threshold several shooting rules share (GF/AoF Advanced Rules v3.5.1:
## Relentless p.14, Stealth p.14, Artillery p.13 — each reads "over 9\" away", so exactly 9" is NOT over).
const LONG_RANGE_IN: float = 9.0

## D-GATE6 (rules 3.6, EPOCH_73_V36): the over-6" gate of a CHARGE, measured before any model moves, closest
## model to closest model. Shooting keeps LONG_RANGE_IN. Twin of combat.rs CHARGE_LONG_RANGE_IN.
const CHARGE_LONG_RANGE_IN: float = 6.0

## Artillery attacker bonus (GF/AoF Advanced Rules v3.5.1, p.13): "When this model shoots at enemies over
## 9\" away, it gets +1 to hit rolls."
const ARTILLERY_SHOOTER_HIT_BONUS: int = 1

## Artillery defensive penalty (GF/AoF Advanced Rules v3.5.1, p.13): "When enemy units shoot at this model
## from over 9\" away, they get -2 to hit rolls."
const ARTILLERY_TARGET_HIT_PENALTY: int = 2

## The SOURCE of a hit that reaches the save step. The core block step is source-neutral ("roll one die
## for every hit that the unit has taken"), and OPR names spells EXPLICITLY whenever a rule means them —
## so a Defense modifier applies to all three unless its own text limits it (maintainer rules ruling
## 2026-07-31, "the wording decides"). Scoped by their own wording, and therefore skipped for
## HIT_SOURCE_SPELL: Shielded ("hits that are not from spells"), Cover ("from shooting") and the
## Guarded/Versatile/Sturdy family ("shot or charged from over 9\" away").
const HIT_SOURCE_SHOOTING: String = "shooting"
const HIT_SOURCE_MELEE: String = "melee"
const HIT_SOURCE_SPELL: String = "spell"

## The unmodified minimum d6 face — the trigger face for Shred (wave 5): a natural 1 on a Defense roll
## both fails the save AND deals the extra wound. Sibling of UNMODIFIED_SIX.
const UNMODIFIED_ONE: int = 1

## Banner morale-test bonus (wave 5, OPR core v3.5.1: +1 to morale test rolls; the GFF/AoFS variant
## scopes it to the bearer + up to 3 picked friendly units — the bearer facet is automated, the pick is
## manual). Fallback for the RulesRegistry "Banner".morale_bonus param.
const BANNER_MORALE_BONUS: int = 1

## Musician move-action bonus in inches (wave 5, OPR core v3.5.1: moves +1" on move actions; GFF/AoFS
## picked-units variant as with Banner). Fallback for "Musician".move_bonus_in.
const MUSICIAN_MOVE_BONUS_IN: float = 1.0


## Ravage(X) (army-book melee rule — official text: "When it's this model's turn to attack in melee,
## roll X dice. For each 6+ the target takes one wound."): each 6+ is one DIRECT wound — no hit roll,
## no save ("takes one wound", not "one hit"); Regeneration still applies (no "can't be ignored"
## clause — contrast No Retreat).
const RAVAGE_WOUND_TARGET: int = 6
## Shrouding-family reach reduction (army-book, official texts: Ranged Shrouding "Enemies get -6\" range
## to a min. of 6\" when trying to shoot…", Melee Shrouding "Enemies get -3\" movement to a min. of 6\"
## when trying to charge…"): the default penalties and floor the callers hand the core's `combat_shrouded_reach`,
## which cuts a reach by the penalty, never below the floor, and never lengthens one already at or below it.
const SHROUD_RANGE_PENALTY_IN: float = 6.0
const SHROUD_CHARGE_PENALTY_IN: float = 3.0
const SHROUD_FLOOR_IN: float = 6.0


## Total Impact dice of a charge (GF/AoF Advanced Rules v3.5.1, p.13): X dice per charging model, minus
## the Counter reduction (p.13 Counter: "the charging unit gets -1 total Impact rolls per model with
## Counter" — the rulebook example: Impact(3), one charger, one Counter model → 2 rolls). Never negative.
static func impact_total_dice(impact_x: int, charging_models: int, counter_models: int) -> int:
	return maxi(0, maxi(impact_x, 0) * maxi(charging_models, 0) - maxi(counter_models, 0))


## Whether a round-start Shaken-recovery die (wave-4 Battleborn; quick-win Steadfast carries the
## byte-identical official text) clears Shaken: true at `target`+ ("On a 4+, it stops being Shaken.").
static func battleborn_recovers(die_face: int, target: int = BATTLEBORN_RECOVER_TARGET) -> bool:
	return DiceRules.is_success(die_face, target, 0)


## Reliable to-hit quality (GF Advanced Rules v3.5.1: the weapon "shoots at Quality 2+").
static func reliable_quality(quality: int, is_reliable: bool) -> int:
	return mini(quality, 2) if is_reliable else quality


## Damage multiplier for a Deadly(X) weapon against a target (GF Advanced Rules v3.5.1, p.13 + the "Deadly
## Weapons" clarification, p.10): each unsaved wound is multiplied by X and assigned to one model, but a
## Deadly weapon "may only deal up to as many wounds as the Tough value of the majority of models in the
## unit; if the majority don't have Tough, it only deals 1 wound." In the pooled sim every model of a unit
## shares one Tough, so the cap is that Tough (or 1 for a non-Tough unit). Returns >= 1.
static func deadly_multiplier(deadly_x: int, target_tough: int) -> int:
	var cap: int = maxi(target_tough, 1)
	return clampi(deadly_x, 1, cap)


## A4 (maintainer ruling 29.10.2026: "Drei Wuerfe muessen gelingen"): the expected wounds ONE unsaved Deadly(X)
## wound deals to a model of `target_tough` against the Regeneration family — all X wounds are rolled, each kept
## with chance `keep`, and only the survivors are capped at the model: E[min(Binomial(X, keep), cap)].
static func deadly_regen_dealt(deadly_x: int, target_tough: int, keep: float) -> float:
	var x: int = maxi(deadly_x, 1)
	var cap: int = maxi(target_tough, 1)
	var ev := 0.0
	var ways := 1.0   # C(x, k)
	for k in range(x + 1):
		ev += ways * pow(keep, k) * pow(1.0 - keep, x - k) * float(mini(k, cap))
		ways = ways * float(x - k) / float(k + 1)
	return ev


## OPR rule gap (goal 003 P1): a unit tests morale after SHOOTING only if it took casualties this volley
## #314 — a to-hit breakdown is worth logging whenever ANY rule spoke, not only when the NET
## modifier survives: Artillery +1 cancelling against "Indirect moved -1" (or Stealth -1) used
## to net 0 and silently swallow BOTH lines — the applied bonus looked nondeterministic to the
## tester, and the #224 "no +1 (within 9\")" transparency lines vanished the same way.
## rules-must-log doctrine: silent-correct reads as broken.
static func hit_mod_worth_logging(mod: int, note: String) -> bool:
	return mod != 0 or not note.strip_edges().is_empty()

