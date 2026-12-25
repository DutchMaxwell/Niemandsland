//! `AiCombatMath` (scripts/solo/ai_combat_math.gd) scalar helpers and the
//! `AiEv` expected-value core (scripts/solo/ai_ev.gd) — shooting AND melee.
//!
//! The melee half (`AiEv.melee_ev` :485-495, `impact_ev` :512-529, `ravage_ev`
//! :497-505 and the melee branch of `profile_ev` :330-350) arrived with M1-3;
//! `resolve()` reaches it only on a CHARGE (battle_sim.gd:631-646).

use crate::acts::{rule_on, EPOCH_73_V36, EPOCH_75_TABLE_FIXES, EPOCH_161_FATIGUED_IMPACT_EV};
use crate::unit::{CondAp, Ctx, ShootProfile};

/// `AiEv.SIX_P` ai_ev.gd:27 — P(one specific d6 face).
pub const SIX_P: f64 = 1.0 / 6.0;
/// `AiCombatMath.BEST_HIT_TARGET` :56.
pub const BEST_HIT_TARGET: i64 = 2;
/// `AiCombatMath.UNMODIFIED_SIX` :21.
pub const UNMODIFIED_SIX: i64 = 6;
/// `AiCombatMath.LONG_RANGE_IN` :60 — the over-9" gate of Stealth/Artillery/
/// Relentless/Guarded/Versatile Attack.
pub const LONG_RANGE_IN: f64 = 9.0;
/// `AiCombatMath.CHARGE_LONG_RANGE_IN` — D-GATE6 (rules 3.6, `EPOCH_73_V36`): the over-6" gate of a
/// CHARGE, measured before any model moves, closest model to closest model. Shooting keeps 9".
pub const CHARGE_LONG_RANGE_IN: f64 = 6.0;

/// The pre-charge gap a CHARGE's range gate measures against: 6" from `EPOCH_73_V36`, 9" below.
pub fn charge_gate_in(rules_epoch: u32) -> f64 {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return LONG_RANGE_IN;
    }
    CHARGE_LONG_RANGE_IN
}

/// The charge band a conditional-AP `on_charge` leg measures against: 6" from `EPOCH_73_V36`,
/// 0.0 below (the old unconditional leg).
pub fn charge_over_in(rules_epoch: u32) -> f64 {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return 0.0;
    }
    CHARGE_LONG_RANGE_IN
}
/// `AiCombatMath.STEALTH_HIT_PENALTY` :64 / `ARTILLERY_SHOOTER_HIT_BONUS` :68 /
/// `ARTILLERY_TARGET_HIT_PENALTY` :72 / `EVASIVE_HIT_PENALTY` :77.
pub const STEALTH_HIT_PENALTY: i64 = 1;
pub const ARTILLERY_SHOOTER_HIT_BONUS: i64 = 1;
pub const ARTILLERY_TARGET_HIT_PENALTY: i64 = 2;
pub const EVASIVE_HIT_PENALTY: i64 = 1;
/// `AiCombatMath.SHIELDED_DEFENSE_BONUS` :82.
pub const SHIELDED_DEFENSE_BONUS: i64 = 1;
/// `AiCombatMath.RENDING_AP_BONUS` :45.
pub const RENDING_AP_BONUS: i64 = 4;
/// `AiCombatMath.THRUST_TO_HIT_BONUS` :52 — a charging Thrust weapon's +1 to hit.
pub const THRUST_TO_HIT_BONUS: i64 = 1;
/// `AiCombatMath.IMPACT_HIT_TARGET` :25 — Impact dice hit on 2+.
pub const IMPACT_HIT_TARGET: i64 = 2;
/// `AiCombatMath.RAVAGE_WOUND_TARGET` :284 — a Ravage die wounds on a 6.
pub const RAVAGE_WOUND_TARGET: i64 = 6;
/// `AiCombatMath.SHROUD_RANGE_PENALTY_IN` :297 / `SHROUD_FLOOR_IN` :299.
pub const SHROUD_RANGE_PENALTY_IN: f64 = 6.0;
pub const SHROUD_FLOOR_IN: f64 = 6.0;
/// `AiCombatMath.SHROUD_CHARGE_PENALTY_IN` :298 — the CHARGE-band twin of
/// `SHROUD_RANGE_PENALTY_IN`, read by `SoloController.melee_shroud_charge_in`.
pub const SHROUD_CHARGE_PENALTY_IN: f64 = 3.0;
/// `AiCombatMath.THRUST_AP_BONUS` :53 — a charging Thrust weapon's AP(+1).
pub const THRUST_AP_BONUS: i64 = 1;
/// `RulesRegistry.unit_param(charger, "Heavy Impact", "ap", 1)` main.gd:6297 —
/// the AP of a Heavy Impact hit where the book fields no value of its own.
pub const HEAVY_IMPACT_AP: i64 = 1;
/// `AiCombatMath.FEARLESS_RECOVER_TARGET` :29 — a FAILED morale test rolls a
/// recovery die once and counts as passed on a 4+.
pub const FEARLESS_RECOVER_TARGET: i64 = 4;
/// `AiCombatMath.NO_RETREAT_SELF_WOUND_MAX` :41 — a No Retreat die of 1-3 is one
/// self-wound, so the SUCCESS target the tray records is `MAX + 1`: the tray
/// highlights the harmless faces (main.gd:8365).
pub const NO_RETREAT_SELF_WOUND_MAX: i64 = 3;
/// `AiCombatMath.BANNER_MORALE_BONUS` :106.
pub const BANNER_MORALE_BONUS: i64 = 1;
/// Battleborn / Steadfast round-start recovery (army books, e.g. GF Battle Brothers: "If a unit where all models have
/// this rule is Shaken at the beginning of the round, roll one die. On a 4+, it stops being Shaken."): the target the
/// table falls back to when a rules-map entry carries no `recover_target` (every shipped entry carries 4).
pub const BATTLEBORN_RECOVER_TARGET: i64 = 4;
/// `AiEv.REGENERATION_TARGET` ai_ev.gd:41 / `SELF_REPAIR_TARGET` :45.
pub const REGENERATION_TARGET: i64 = 5;
pub const SELF_REPAIR_TARGET: i64 = 6;
/// Block B10 — the Resistance leg (`unit::table_regen_target`):
/// the Regeneration family's whole-unit rule ignores normal wounds on 6+,
/// SPELL wounds on 2+.
pub const RESISTANCE_TARGET: i64 = 6;
pub const RESISTANCE_TARGET_SPELL: i64 = 2;
// --- Wave 2, "Utility Buff" family: the granted-boost entries' own printed
// values, uniform on every shipped gf/aof occurrence (HIT_AND_RUN_MOVE_IN).
pub const SELF_REPAIR_BOOST_TARGET: i64 = 5;
pub const CURSED_UNDEAD_BOOST_TARGET: i64 = 5;
pub const ANGELIC_BLESSING_BOOST_TARGET: i64 = 6;
pub const ANGELIC_BLESSING_BOOST_TARGET_SPELL: i64 = 2;
pub const HOLD_THE_LINE_BOOST_MORALE_BONUS: i64 = 2;

#[inline]
fn clampi(v: i64, lo: i64, hi: i64) -> i64 {
    v.max(lo).min(hi)
}

/// `AiCombatMath.success_chance` :145-146 — bounded to [1/6, 5/6]: a 6 always
/// succeeds and a 1 always fails.
#[inline]
pub fn success_chance(target: i64) -> f64 {
    (7 - clampi(target, 2, 6)) as f64 / 6.0
}

/// `AiCombatMath.save_target` :127-128.
#[inline]
pub fn save_target(defense: i64, ap: i64) -> i64 {
    defense + ap.max(0)
}

/// `AiCombatMath.modified_hit_target` :222-223 — "+1 to hit" lowers the target.
#[inline]
pub fn modified_hit_target(base_target: i64, roll_mod: i64) -> i64 {
    clampi(base_target - roll_mod, BEST_HIT_TARGET, UNMODIFIED_SIX)
}

/// D21 (`EPOCH_68_MODIFIER_SUM`) — fold one to-hit modifier into the running target. Below the gate: the
/// old sequential clamp (`raw` IS the clamped target, returned twice). From it: `raw` stays the
/// unclamped sum and only the returned target is clamped, so a later Versatile/Precise +1 still
/// counts against a penalty the ladder used to swallow. Returns `(raw, clamped target)`.
#[inline]
pub fn fold_hit(sum: bool, raw: i64, roll_mod: i64) -> (i64, i64) {
    if sum {
        let r = raw - roll_mod;
        (r, clampi(r, BEST_HIT_TARGET, UNMODIFIED_SIX))
    } else {
        let t = modified_hit_target(raw, roll_mod);
        (t, t)
    }
}

/// `AiCombatMath.shooting_hit_modifier` :230-243 — exactly 9" is not "over".
/// `shot_hit_bonus`/`shot_hit_bonus_over9` are NOT part of that GDScript
/// function; they are the table's own addition on top of it
/// (`shooting_hit_modifier` — Good Shot / Bad Shot / Targeting Visor), folded in
/// here so the EV and tray callers below share one gated sum instead of each
/// re-deriving the over-9" test. `stealth_alias_penalty`/`stealth_alias_over_in`
/// are that SAME function's Stealth DATA-ALIAS leg (main.gd:5588-5610,
/// 5698-5701 — Changebound et al.): "at most one" penalty, so the alias is
/// skipped whenever the literal Stealth flag already fired over 9" — no
/// double-dip, exactly the table's `not (stealth and over_nine)` guard.
#[inline]
#[allow(clippy::too_many_arguments)]
pub fn shooting_hit_modifier(
    dist_in: f64,
    attacker_artillery: bool,
    target_stealth: bool,
    target_artillery: bool,
    target_evasive: bool,
    shot_hit_bonus: i64,
    shot_hit_bonus_over9: i64,
    stealth_alias_penalty: i64,
    stealth_alias_over_in: f64,
    artillery_shooter_hit_bonus: i64,
    artillery_target_hit_penalty: i64,
) -> i64 {
    let mut m = 0;
    let over_nine = dist_in > LONG_RANGE_IN;
    if over_nine {
        if attacker_artillery {
            m += artillery_shooter_hit_bonus;
        }
        if target_stealth {
            m -= STEALTH_HIT_PENALTY;
        }
        if target_artillery {
            m -= artillery_target_hit_penalty;
        }
        m += shot_hit_bonus_over9;
    }
    if stealth_alias_penalty > 0
        && !(target_stealth && over_nine)
        && (stealth_alias_over_in <= 0.0 || dist_in > stealth_alias_over_in)
    {
        m -= stealth_alias_penalty;
    }
    if target_evasive {
        m -= EVASIVE_HIT_PENALTY;
    }
    m + shot_hit_bonus
}

/// `AiCombatMath.shielded_defense` :254-255 / `covered_defense` :261-262 /
/// `guarded_defense` :276-277 — all three are the same floored -1. The second
/// argument is the Shielded GROUP's working bonus, not a bool: the +1 kinds
/// pass `SHIELDED_DEFENSE_BONUS` and the Defense(X) rating kind
/// (`acts::EPOCH_54_DEFENSE_RATING`) its own rating — the group's parts fold
/// as one sum on the table (main.gd:5552-5559). Callers read the number off
/// `Ctx::shielded_bonus`, never off the bare `shielded` bool. 0 = no fold.
#[inline]
pub fn shielded_defense(defense: i64, bonus: i64, floor: i64) -> i64 {
    if bonus > 0 {
        (defense - bonus).max(floor)
    } else {
        defense
    }
}

#[inline]
pub fn covered_defense(defense: i64, in_cover: bool, floor: i64) -> i64 {
    if in_cover {
        (defense - 1).max(floor)
    } else {
        defense
    }
}

#[inline]
pub fn guarded_defense(defense: i64, applies: bool, floor: i64) -> i64 {
    if applies {
        (defense - 1).max(floor)
    } else {
        defense
    }
}

/// `AiCombatMath.fortified_ap` :268-269.
#[inline]
pub fn fortified_ap(ap: i64, is_fortified: bool) -> i64 {
    if is_fortified {
        (ap - 1).max(0)
    } else {
        ap
    }
}

/// `AiCombatMath.thrust_to_hit` :215-216 — Thrust's +1 to hit while charging,
/// floored at 2+. Fatigue is handled by the caller (a fatigued unit hits only
/// on unmodified 6s, so no modifier applies then).
#[inline]
pub fn thrust_to_hit(quality: i64, is_charging: bool, floor: i64) -> i64 {
    if is_charging {
        (quality - THRUST_TO_HIT_BONUS).max(floor)
    } else {
        quality
    }
}

/// `AiCombatMath.melee_hit_modifier` :248-249 — Evasive OR Melee Evasion costs
/// the striker 1 to hit; the two never stack. The Stealth DATA-alias's CHARGE
/// leg (Screened et al., `applies_charged: true` — main.gd:5729's `charged_ok`)
/// rides the SAME "at most one" precedence: it fires only when Evasive/Melee
/// Evasion did not already fire, and only when the strike is a charge measured
/// from over the alias's own `over_in` (main.gd:5729's strict `dist_in > gate`,
/// no `gate <= 0.0` escape — the shooting leg's unconditional reading is
/// `shot_ok`'s alone). `charge_from_in` is the pre-charge unit-centre distance
/// (`geom::centre_dist_in` on the pre-move snapshot — the table's
/// `report["charge_from_in"]`, solo_controller.gd:2329); 0.0 = not a charge or
/// unmeasured (the table's own human-charge precedent), which never fires.
/// The caller gates the alias below `EPOCH_22_SCREENED_MELEE` by zeroing
/// `stealth_alias_penalty`.
#[inline]
pub fn melee_hit_modifier(
    target_evasive: bool,
    target_melee_evasion: bool,
    stealth_alias_penalty: i64,
    stealth_alias_over_in: f64,
    stealth_alias_applies_charged: bool,
    charge_from_in: f64,
) -> i64 {
    if target_evasive || target_melee_evasion {
        -EVASIVE_HIT_PENALTY
    } else if stealth_alias_applies_charged
        && stealth_alias_penalty > 0
        && charge_from_in > stealth_alias_over_in
    {
        -stealth_alias_penalty
    } else {
        0
    }
}

/// `AiCombatMath.impact_total_dice` :309-310.
#[inline]
pub fn impact_total_dice(impact_x: i64, charging_models: i64, counter_models: i64) -> i64 {
    (impact_x.max(0) * charging_models.max(0) - counter_models.max(0)).max(0)
}

/// `AiCombatMath.reliable_quality` :379-380.
#[inline]
pub fn reliable_quality(quality: i64, is_reliable: bool) -> i64 {
    if is_reliable {
        quality.min(2)
    } else {
        quality
    }
}

/// `AiCombatMath.deadly_multiplier` :396-398.
#[inline]
pub fn deadly_multiplier(deadly_x: i64, target_tough: i64) -> i64 {
    clampi(deadly_x, 1, target_tough.max(1))
}

/// `AiCombatMath.deadly_regen_dealt` (A4, #1914): the expected wounds ONE unsaved Deadly(X) wound
/// deals to a model of `target_tough` against the Regeneration family — all X rolled, each kept
/// with chance `keep`, the survivors capped: E[min(Binomial(X, keep), cap)]. `powf` = GDScript's `pow`.
pub fn deadly_regen_dealt(deadly_x: i64, target_tough: i64, keep: f64) -> f64 {
    let x = deadly_x.max(1);
    let cap = target_tough.max(1);
    let mut ev = 0.0;
    let mut ways = 1.0; // C(x, k)
    for k in 0..=x {
        ev += ways * keep.powf(k as f64) * (1.0 - keep).powf((x - k) as f64) * k.min(cap) as f64;
        ways = ways * (x - k) as f64 / (k + 1) as f64;
    }
    ev
}

/// `AiCombatMath.shrouded_reach` :300-303.
#[inline]
pub fn shrouded_reach(reach_in: f64, penalty_in: f64, floor_in: f64) -> f64 {
    if reach_in <= floor_in {
        reach_in
    } else {
        (reach_in - penalty_in).max(floor_in)
    }
}

/// `AiCombatMath.armored_defense` :501-504.
#[inline]
pub fn armored_defense(defense: i64, armor_x: i64) -> i64 {
    if armor_x < BEST_HIT_TARGET {
        defense
    } else {
        defense.min(armor_x)
    }
}

/// `AiCombatMath.morale_target` :511-512.
#[inline]
pub fn morale_target(quality: i64, morale_bonus: i64) -> i64 {
    clampi(quality - morale_bonus, BEST_HIT_TARGET, UNMODIFIED_SIX)
}

/// `AiCombatMath.at_or_below_half` :524-527.
#[inline]
pub fn at_or_below_half(alive: i64, total: i64) -> bool {
    if total <= 0 {
        return true;
    }
    alive * 2 <= total
}

/// `AiCombatMath.should_test_shooting_morale` :542-545.
#[inline]
pub fn should_test_shooting_morale(alive_before: i64, alive_now: i64, total: i64) -> bool {
    if alive_now <= 0 || alive_now >= alive_before {
        return false;
    }
    at_or_below_half(alive_now, total)
}

/// `SoloController.effective_attacks` solo_controller.gd:7147-7150 — dead models
/// stop attacking. `round()` is GDScript's half-away-from-zero rounding.
#[inline]
pub fn effective_attacks(base_attacks: i64, alive: i64, max_models: i64) -> i64 {
    if max_models <= 0 {
        return base_attacks;
    }
    let v = (base_attacks as f64) * (alive as f64) / (max_models as f64);
    (gd_round(v) as i64).max(0)
}

/// Godot's `round()`: half away from zero, which is what Rust's `f64::round` does.
#[inline]
fn gd_round(v: f64) -> f64 {
    v.round()
}

/// GF v3.5.1 p.9 "Who Can Strike": the base-contact allowance folded onto the
/// rulebook's own 2" melee reach — `SoloController.striking_models`
/// solo_controller.gd:8402-8414, the centre-space fallback the table itself
/// uses wherever no base shapes are on hand ("for the sim and for tests
/// without scene shapes", :8399-8401), which is this headless core's every
/// call. `MELEE_REACH_IN` and `BASE_CONTACT_IN` are the same two constants
/// (solo_controller.gd:48-49).
pub const MELEE_REACH_IN: f64 = 2.0;
pub const BASE_CONTACT_IN: f64 = 1.0;
/// GF/AoF Advanced Rules v3.5.1 p.9: "... and 4” vertically of an enemy model
/// ... may attack it." Gated on `EPOCH_63_MELEE_HEIGHT` (see acts.rs).
pub const MELEE_VERTICAL_IN: f64 = 4.0;
/// Rules 3.6 strike reach (MEL-08): 3" across and 3" up, from `EPOCH_73_V36`.
/// The 3.5 pair above stays for every older record.
pub const MELEE_REACH_IN_V36: f64 = 3.0;
pub const MELEE_VERTICAL_IN_V36: f64 = 3.0;

/// The epoch's (across, up) strike reach in inches — the twin of
/// `SoloController.melee_reach_in` / `melee_vertical_in`.
pub fn melee_reach_in(rules_epoch: u32) -> (f64, f64) {
    if crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        (MELEE_REACH_IN_V36, MELEE_VERTICAL_IN_V36)
    } else {
        (MELEE_REACH_IN, MELEE_VERTICAL_IN)
    }
}

/// True when two world Y coordinates (metres) are within `vertical_in` of
/// each other — the table reads it through the `melee_vertical_reach` door
/// ([`within_melee_height_at`]); its GDScript twin is gone.
#[inline]
fn within_melee_height(y_a: f64, y_b: f64, vertical_in: f64) -> bool {
    (y_a - y_b).abs() <= vertical_in * crate::IN2M
}

/// [`within_melee_height`] at `rules_epoch`'s vertical strike reach ([`melee_reach_in`].1) — the
/// door the table's vertical strike test reads (`NmlCore.melee_vertical_reach`): 3" up from
/// `EPOCH_73_V36`, 4" before (GF/AoF Advanced Rules v3.5.1 p.9 Who Can Strike).
#[inline]
pub fn within_melee_height_at(y_a: f64, y_b: f64, rules_epoch: u32) -> bool {
    within_melee_height(y_a, y_b, melee_reach_in(rules_epoch).1)
}

/// Count of `striker`'s models within reach of ANY `enemy` model — the
/// `melee_reach="table"` knob's own gate. Either side empty keeps today's
/// behaviour (every striker counts), matching the GDScript fallback. From
/// `EPOCH_63_MELEE_HEIGHT` a pair must also clear the vertical reach; the
/// reach itself is the epoch's (`melee_reach_in`).
pub fn striking_models(striker: &[[f64; 3]], enemy: &[[f64; 3]], rules_epoch: u32) -> i64 {
    if striker.is_empty() || enemy.is_empty() {
        return striker.len() as i64;
    }
    let height_gated = crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_63_MELEE_HEIGHT);
    let (reach_in, vertical_in) = melee_reach_in(rules_epoch);
    let reach_m = (BASE_CONTACT_IN + reach_in) * crate::IN2M;
    let reach2 = reach_m * reach_m;
    striker
        .iter()
        .filter(|s| {
            enemy.iter().any(|e| {
                if height_gated && !within_melee_height(s[1], e[1], vertical_in) {
                    return false;
                }
                let dx = s[0] - e[0];
                let dz = s[2] - e[2];
                dx * dx + dz * dz <= reach2
            })
        })
        .count() as i64
}

/// One model for [`contact_gap_in`]: its centre and standing height (world metres, `[x, y, z]`) and its footprint by
/// its half-axes (metres).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ContactBase {
    pub at: [f64; 3],
    pub foot: crate::geom::Footprint,
}

/// The nearest base-edge gap between two units in inches, and the height between that pair in inches. GF/AoF Advanced
/// Rulebook v3.6.0 p.5: "When measuring the distance between two models you always measure from/to the closest point of
/// their bases. When measuring the distance between two units you always measure from/to the closest model in each
/// unit." p.9 Who Can Strike: "All models that are within 3" of an enemy model from the target unit (horizontally or
/// vertically), may attack it." Each side is one unit's living models with its joined heroes' (the Hero rule: a joined
/// Hero is part of the unit). `vertical_in` Some: only the pairs within that height count (the epoch's strike reach,
/// [`melee_reach_in`]); None: every pair (the 3.6 charge-from distance). Each pair is the shared footprint measure
/// (`geom::footprint_gap_m`, an overlap reads negative); the first strictly nearer pair wins. No pair: `(INFINITY, 0.0)`.
/// The table's former `SoloController.nearest_melee_pair_info`, pair for pair.
pub fn contact_gap_in(a: &[ContactBase], b: &[ContactBase], vertical_in: Option<f64>) -> (f64, f64) {
    nearest_contact_pair(a, b, vertical_in)
        .map_or((f64::INFINITY, 0.0), |(gap, i, j)| (gap, (a[i].at[1] - b[j].at[1]).abs() / crate::IN2M))
}

/// The pair [`contact_gap_in`] measures: `(gap_in, i, j)` with `a[i]` and `b[j]` the nearest bases, edge to edge (the
/// first strictly nearer pair wins); `None` when no pair counts. GF/AoF Core Rules v3.6.1 p.1 Melee: "Charging models
/// must move into base contact with targets, or as close as possible" - the charge closes this pair. The table's former
/// `SoloController.nearest_charge_vector` loop, pair for pair (`NmlCore.nearest_contact_pair`).
pub fn nearest_contact_pair(a: &[ContactBase], b: &[ContactBase], vertical_in: Option<f64>) -> Option<(f64, usize, usize)> {
    let mut out: Option<(f64, usize, usize)> = None;
    for (i, pa) in a.iter().enumerate() {
        for (j, pb) in b.iter().enumerate() {
            if vertical_in.is_some_and(|v| !within_melee_height(pa.at[1], pb.at[1], v)) {
                continue;
            }
            let gap = crate::geom::footprint_gap_m(crate::geom::to_f32(pa.at), pa.foot, crate::geom::to_f32(pb.at), pb.foot)
                / crate::IN2M;
            if gap < out.map_or(f64::INFINITY, |o| o.0) {
                out = Some((gap, i, j));
            }
        }
    }
    out
}

/// Who Can Strike, base edge to base edge: how many of `striker`'s bases lie within the epoch's strike reach
/// ([`melee_reach_in`]: across and up) of ANY `enemy` base. GF/AoF Core Rules v3.6.1 p.1 Melee: "Models within 3” of
/// enemies must strike with all melee weapons"; 2” across and 4” up before `EPOCH_73_V36` (Advanced Rules v3.5.1 p.9).
/// Each pair is [`contact_gap_in`]'s measure. No enemy base on hand: every striker base counts (the centre form's rule,
/// [`striking_models`]). The table's former `SoloController.striking_models_for` count (`NmlCore.melee_strikers`).
pub fn striking_bases(striker: &[ContactBase], enemy: &[ContactBase], rules_epoch: u32) -> i64 {
    if enemy.is_empty() {
        return striker.len() as i64;
    }
    let (reach_in, vertical_in) = melee_reach_in(rules_epoch);
    striker.iter().filter(|s| contact_gap_in(std::slice::from_ref(*s), enemy, Some(vertical_in)).0 <= reach_in).count() as i64
}

/// D-GATE6 (rules 3.6, `EPOCH_73_V36`): pre-charge / nearest-model measure (`SoloController.charge_from_in`).
/// Below `EPOCH_73_V36` returns the supplied `centre_in` (keeping older games exact, distinct from `distance_in` at
/// epoch 66 and `charge_estimate_gap_in` which returns 0.0 below 73); from `EPOCH_73_V36` measures the flat nearest
/// base-edge gap (`contact_gap_in(a, b, None)`) over living models incl. joined heroes, falling back to `centre_in`
/// when either side has no live bases (`INF`).
pub fn charge_from_distance_in(a: &[ContactBase], b: &[ContactBase], centre_in: f64, rules_epoch: u32) -> f64 {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return centre_in;
    }
    let (gap, _) = contact_gap_in(a, b, None);
    if gap.is_finite() { gap } else { centre_in }
}

/// The melee target verdict of the table's target gate (`main._solo_validate_target`'s melee leg, read through
/// the `NmlCore.melee_engage_verdict` door): the measured gap facts of two units against the engage distance
/// ([`crate::sim::MELEE_ENGAGE_IN`], GF/AoF Advanced Rules v3.5.1 p.8/p.9 — a charge landing within 1" of base
/// edge snaps into contact and fights). `gap_in` / `height_in` are the nearest pair within the epoch's vertical
/// strike reach ([`contact_gap_in`]'s Some leg; INF when no pair clears the height); `flat_gap_in` /
/// `flat_height_in` the nearest pair without the height filter (the 3.6 charge-from distance). A gap within the
/// engage distance is chargeable (`in_range`); with no pair in reach, a flat pair within it is the height-blocked
/// `above`; otherwise `out_of_range`, with the pair the reason names. Answers `(ok, reason, gap_in, height_in)`.
/// The table keeps the measuring and the refusal texts only.
pub fn melee_engage_verdict(gap_in: f64, height_in: f64, flat_gap_in: f64, flat_height_in: f64) -> (bool, &'static str, f64, f64) {
    if gap_in <= crate::sim::MELEE_ENGAGE_IN {
        return (true, "in_range", gap_in, height_in);
    }
    if gap_in.is_infinite() {
        if flat_gap_in <= crate::sim::MELEE_ENGAGE_IN {
            return (false, "above", flat_gap_in, flat_height_in);
        }
        return (false, "out_of_range", flat_gap_in, flat_height_in);
    }
    (false, "out_of_range", gap_in, height_in)
}

/// `AiEv.block_chance` ai_ev.gd:441-446 — one save die at Defense+AP; Bane
/// re-rolls the defender's unmodified 6s once.
#[inline]
pub fn block_chance(defense: i64, ap: i64, bane: bool) -> f64 {
    let mut p = success_chance(save_target(defense, ap));
    if bane {
        p = (p - SIX_P) + SIX_P * p;
    }
    p.clamp(0.0, 1.0)
}

/// The widened Bane window (`dice.rs::blocks_with_bane_from`): every successful
/// unmodified save at or above `from` re-rolls once, in addition to the base
/// sixes. `from >= 6` is exactly [`block_chance`] (byte-identical).
#[inline]
pub fn block_chance_from(defense: i64, ap: i64, bane: bool, from: i64) -> f64 {
    if from >= 6 {
        return block_chance(defense, ap, bane);
    }
    let mut p = success_chance(save_target(defense, ap));
    if bane {
        let target = save_target(defense, ap).clamp(2, 6);
        let from = from.clamp(2, 6).max(target);
        let w = (7 - from).max(0) as f64 / 6.0;
        p -= w * (1.0 - p);
    }
    p.clamp(0.0, 1.0)
}

/// Probability a wound survives the ignore rolls. Only Regeneration itself occupies slot zero.
pub(crate) fn wound_kept(def: &Ctx, target: i64, bypass: bool) -> f64 {
    if rule_on(def.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        && matches!(def.regen_names[1], "Protection Feat" | "Grounded Protection") && def.groups_valid()
    {
        return def.regen_groups.iter().skip(usize::from(bypass)).filter(|&&t| t > 0)
            .map(|&t| 1.0 - success_chance(t)).product();
    }
    // After the Feat, a weapon that ignores Regeneration still leaves Self-Repair.
    let repair = rule_on(def.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        && def.regen_names[1] == "self-repair" && def.regen_pending_notes[3] == "Protection Feat"
        && !def.bypass_skips_ignore();
    if bypass && !repair { 1.0 } else { 1.0 - success_chance(target) }
}

/// Rules 3.6 (`EPOCH_73_V36`) — expected wounds of ONE already-rolled hit: the save fails
/// at that hit's AP, then Deadly's multiply and Regeneration's keep. Ranks Parry's cuts.
pub fn hit_ev(p: &ShootProfile, hit_is_a_six: bool, def: &Ctx) -> f64 {
    let ap = p.ap + if hit_is_a_six { p.on6_ap.max(if p.rending || p.destructive { RENDING_AP_BONUS } else { 0 }) } else { 0 };
    let defense = shielded_defense(def.defense, def.shielded_bonus(), def.def_floor());
    let deadly = if p.deadly > 0 { deadly_multiplier(p.deadly, def.tough.max(1)) as f64 } else { 1.0 };
    let keep = if def.regeneration {
        wound_kept(def, def.regen_target, p.bypass_regen || p.rending || p.unstoppable)
    } else { 1.0 };
    (1.0 - block_chance(defense, fortified_ap(ap, def.fortified), p.bane)) * deadly * keep
}

/// `AiEv.versatile_best_mode` ai_ev.gd:454-462 — returns (hit_mod, ap).
#[inline]
pub fn versatile_best_mode(hit_target: i64, defense: i64, ap: i64, bane: bool) -> (i64, i64) {
    let ev_hit = success_chance(modified_hit_target(hit_target, 1)) * (1.0 - block_chance(defense, ap, bane));
    let ev_ap = success_chance(hit_target) * (1.0 - block_chance(defense, ap + 1, bane));
    if ev_ap >= ev_hit {
        (0, 1)
    } else {
        (1, 0)
    }
}

/// `AiCombatMath.conditional_ap_bonus` ai_combat_math.gd:410-437 — the extra AP
/// one conditional-AP rule grants against THIS defender. Four conditions carry a
/// bonus and every other spelling returns 0, exactly like the GDScript `match`:
///   * `vs_tough_ge`  Shatter / Tear / Slayer / Melee Slayer — target Tough >= threshold
///   * `vs_armor`     Disintegrate — target Defense <= threshold (a BETTER save)
///   * `on_charge`    Piercing Assault — charging only
///   * `ranged_over`  Piercing Hunter — shooting from beyond `over_in`
///   * `ranged_within` Point-Blank Piercing — shooting from `within_in` or
///     closer (wave 4; fires only on a spec whose `within_in` is set)
///     `charge_only` is an extra gate on top of the condition (Melee Slayer), and the
///     `ranged_over_or_charge` GATE (Slayer) adds "charging OR shot from over 9 in".
///     `dist_in < 0` means the caller has no range context: the ranged legs stay shut.
///
/// Rules 3.6 hook (no 3.5 entry spells these, so no epoch gate):
///   * `over_half_range` — shooting from beyond half the weapon's range
///   * `def_5_6`         — the target's Defense value is 5+ or 6+
pub fn conditional_ap_bonus_vs(
    c: &CondAp,
    t: &CondApTarget,
    is_charging: bool,
    dist_in: f64,
    melee: bool,
) -> i64 {
    if c.ap_bonus <= 0 {
        return 0;
    }
    if c.charge_only && !is_charging {
        return 0;
    }
    if c.gate == "ranged_over_or_charge" && !(is_charging || (!melee && dist_in > c.over_in)) {
        return 0;
    }
    // Rules 3.6 (SHO-20) — the Slayer family's shooting gate from
    // `EPOCH_73_V36` ("after a Hold"), stamped by unit.rs and the granted-Slayer
    // legs. True when the attack is a charge or the shooter held; the ranged
    // distance no longer opens it. Pre-73 stamps carry the old spelling above.
    if c.gate == "hold_or_charge" && !(is_charging || (!melee && t.shooter_held)) {
        return 0;
    }
    // Wave 4 follow-up (rules-ranged-slayer) — "Ranged Slayer"'s gate, the
    // Slayer family's shooting-only spelling ("AP(+2) … over 9" away", no
    // charge leg). Fires only on the shooting array from beyond `over_in`
    // with range context; the named arm at unit.rs::stamp_conditional_ap_named
    // (FROZEN `EPOCH_7_TABLE_RULES`) is the only writer of this gate.
    // "Ranged Slayer" of 3.6.1: a shot of a unit that Holds, at any distance.
    if c.gate == "hold_shot" && (melee || !t.shooter_held) {
        return 0;
    }
    if c.gate == "ranged_over" && !(!melee && dist_in >= 0.0 && dist_in > c.over_in) {
        return 0;
    }
    if cond_met(c, t, is_charging, dist_in, melee) { c.ap_bonus } else { 0 }
}

/// Widened Bane save re-roll floor (`Obliterate`, `Reap`, `Fragment`): 4-6 at 199, 5-6 below.
pub fn widened_save_from(e: u32) -> i64 { if rule_on(e, crate::acts::EPOCH_199_MARK_GRANTS) { 4 } else { 5 } }
/// Self-wounds per unmodified 1 on a `Hazardous` weapon or spell (`Blast(X)`/`Deadly(X)` -> X, else 1).
pub fn hazardous_wounds_per_one(blast: i64, deadly: i64) -> i64 { blast.max(deadly).max(1) }

/// The ONE target-condition test both 3.6 legs share: the conditional-AP match
/// above and the save re-roll window (`dice.rs` `save_batch`). A re-roll entry
/// names no range knobs, so its `CondAp` leaves `over_in`/`within_in` at 0.0
/// and only the target-property arms can open.
pub fn cond_met(c: &CondAp, t: &CondApTarget, is_charging: bool, dist_in: f64, melee: bool) -> bool {
    match c.condition.as_str() {
        // Wave 4 (rules-wave4-boostbases) — "Havocbound Boost"'s always-on spelling.
        "always" => true,
        "vs_tough_ge" => t.tough >= c.threshold,
        "vs_armor" => t.defense <= c.threshold,
        "on_charge" => is_charging && (c.charge_over_in <= 0.0 || dist_in > c.charge_over_in),
        "ranged_over" => !melee && dist_in > c.over_in,
        // Wave 4 (rules-wave4-condap) — "Point-Blank Piercing": the cap is
        // inclusive, an unknown distance (< 0) stays shut.
        "ranged_within" => !melee && c.within_in > 0.0 && dist_in >= 0.0 && dist_in <= c.within_in,
        "over_half_range" => !melee && t.weapon_range_in > 0.0 && dist_in >= 0.0 && dist_in > t.weapon_range_in / 2.0,
        "def_5_6" => t.defense >= 5,
        // Army books 3.6.1 (Fragment): the target's Defense value is 4+, 5+ or 6+.
        "def_4_6" => t.defense >= 4,
        "above_half_strength" => t.above_half_strength,
        "shaken_or_fatigued" => t.shaken_or_fatigued,
        // Rules 3.6 (SHO-09b): MOST of the target's models stand within 1" of terrain.
        "near_terrain" => t.near_terrain,
        // Army books 3.6.1 (Havocbound, Piercing Warrior): the model shoots / charges the closest valid target.
        "closest" => t.attacker_closest && (!melee || is_charging),
        _ => false,
    }
}

/// The conditional-AP check's view of the target, plus the firing weapon's
/// range `over_half_range` measures against. `Default` knows nothing, so every
/// leg reading it stays shut; later 3.6 target conditions add their fields here.
#[derive(Debug, Clone, Copy, Default)]
pub struct CondApTarget {
    pub tough: i64,
    pub defense: i64,
    /// The firing weapon's range in inches; 0 = a melee strike or no range known.
    pub weapon_range_in: f64,
    /// Rules 3.6 (SHO-20): the FIRING unit's Hold state, read only by the
    /// `hold_or_charge` gate. The EV folds cannot know it (`false`).
    pub shooter_held: bool,
    /// Rules 3.6 (SHO-09s): the two TARGET-STATE conditions. `Ctx` carries both, stamped at the
    /// seams that hold `statics` and `seams`; `Default` keeps every unstamped ctx shut.
    pub above_half_strength: bool,
    pub shaken_or_fatigued: bool,
    /// Rules 3.6 (SHO-09b): MOST of the target's models stand within 1" of terrain.
    pub near_terrain: bool,
    /// Army books 3.6.1: the ATTACKER goes at the closest enemy (`Ctx::target_closest`), read by `closest`.
    pub attacker_closest: bool,
}

impl CondApTarget {
    /// The target as the dice and EV folds see it, shot at with a `weapon_range_in` weapon.
    pub fn of(def: &Ctx, weapon_range_in: f64) -> Self {
        Self {
            tough: if def.majority_tough > 0 { def.majority_tough } else { def.tough.max(1) },
            defense: def.defense,
            weapon_range_in,
            shooter_held: false,
            above_half_strength: def.above_half_strength,
            shaken_or_fatigued: def.shaken_or_fatigued,
            near_terrain: def.near_terrain,
            attacker_closest: false,
        }
    }
}

/// [`conditional_ap_bonus_vs`] without a weapon range: the melee leg and the
/// granted conditions, whose legs never measure one.
pub fn conditional_ap_bonus(c: &CondAp, target_tough: i64, target_defense: i64, is_charging: bool, dist_in: f64, melee: bool) -> i64 {
    let t = CondApTarget { tough: target_tough, defense: target_defense, ..Default::default() };
    conditional_ap_bonus_vs(c, &t, is_charging, dist_in, melee)
}

/// Rules-must-log: the words naming a 3.6 condition that fired, "" for every
/// older spelling (their log lines stay byte-identical).
pub fn cond_ap_why(condition: &str) -> &'static str {
    match condition {
        "over_half_range" => " (target beyond half the weapon's range)",
        "def_5_6" => " (target defends on 5+ or 6+)",
        "def_4_6" => " (target defends on 4+ to 6+)",
        "above_half_strength" => " (target is above half strength)",
        "shaken_or_fatigued" => " (target is Shaken or Fatigued)",
        "near_terrain" => " (target stands within 1\" of terrain)",
        "closest" => " (the closest enemy)",
        _ => "",
    }
}

/// Rules 3.6 (`EPOCH_73_V36`) — the expected hits a Parry(X) defender takes off a strike:
/// `min(X * living carrier models, expected hits) / 6`, each die cancelling a hit on 6+.
/// 0 below the wave and for a unit without Parry (both feed the same `Ctx` stamps).
/// `EPOCH_75_TABLE_FIXES` (table `AiEv._parry_cancels`): a Parry WEAPON counts only its carriers, so the dice cap at
/// `Ctx::parry_carrier_dice` — X * min(carriers, living models) for one weapon, `sim::parry_dice_total`'s count.
fn parry_cancels(def: &Ctx, hits: f64) -> f64 {
    if !def.v36_rules || def.parry_dice <= 0 {
        return 0.0;
    }
    let mut dice = (def.parry_dice * def.models.max(0)) as f64;
    if def.parry_carrier_dice > 0 {
        dice = dice.min(def.parry_carrier_dice as f64);
    }
    dice.min(hits) / 6.0
}

// A live protection family may have no roll (open ground or a spent Feat).
// Zero is a sentinel here. success_chance would clamp it to a 2+ roll.
fn has_regen_save(def: &Ctx) -> bool {
    def.regeneration && def.regen_target > 0
}

/// `AiEv.profile_ev` ai_ev.gd:322-437 — both halves. `melee` is the GDScript's
/// own derivation (`profile.range <= 0`, :330), never a caller's opinion;
/// `charging` only ever reaches it from `melee_ev(.., true)`.
///
/// `attacks` is the survivor-scaled count `sim::profiles_of` supplies for
/// the merged profile, passed in rather than stored so
/// the immutable profile table can be shared across every rollout node.
///
/// Not modelled: the Shot Modifier / Stealth-alias keys (see the shooting
/// branch — the EV imagination stays blind to those, like the GDScript).
/// The Wave-6 spell-hit net IS modelled: `att.hit_mod` joins the same
/// net-modifier composition ai_ev.gd:468-470 builds (`spell_hit_mod`, "0
/// when absent, so the pre-spell EV is byte-identical"). It reaches this
/// function only through `sim::ctx_live`, which the EV arms now call; every
/// `ctx_of`-built ctx carries 0 and prices byte-identically.
///
/// NML-1103: `cond_ap` (:412) IS modelled now — `profile_ev` reads
/// the same stamp as the table (`unit::stamp_conditional_ap`).
pub fn profile_ev(
    p: &ShootProfile,
    attacks: i64,
    att: &Ctx,
    def: &Ctx,
    dist_in: f64,
    charging: bool,
) -> f64 {
    profile_ev_with_regen(p, attacks, att, def, dist_in, charging, has_regen_save(def))
}

/// Versatile Defense also uses this calculation during recorded resolution.
/// Keep its original regeneration flag separate from the planner's live save check.
pub(crate) fn profile_ev_with_regen(
    p: &ShootProfile, attacks: i64, att: &Ctx, def: &Ctx, dist_in: f64, charging: bool, use_regen: bool,
) -> f64 {
    let attacks_f = attacks.max(0) as f64;
    if attacks_f <= 0.0 {
        return 0.0;
    }
    let melee = p.range <= 0;
    // --- to-hit target (ai_ev.gd:335-357) ---
    let mut target;
    // D21: the running unclamped sum beside the clamped target (== target below the gate).
    let mut raw;
    if melee {
        if att.fatigued {
            // Fatigue (p.9): hits ONLY on an unmodified 6 — a hard target
            // OUTSIDE the modifier pipeline (ai_ev.gd:336-341).
            target = 6;
            raw = 6;
        } else {
            raw = thrust_to_hit(att.quality, charging && p.thrust, def.def_floor());
            // SHO-17e (rules 3.6): the Stealth DATA alias's charge leg (Screened et al.) reads its
            // distance from the W1.5b pre-charge gap the caller hands in. From `EPOCH_73_V36` the
            // charge leg's gate is the shared 6" charge threshold; below it the alias prices nothing
            // (the old estimate number). 0.0 = not a charge, which never clears a real gate.
            let v36 = rule_on(att.rules_epoch, EPOCH_73_V36);
            let alias_over_in = if v36 && def.stealth_alias_over_in > 0.0 {
                CHARGE_LONG_RANGE_IN
            } else {
                def.stealth_alias_over_in
            };
            let enemy_mod = melee_hit_modifier(
                def.evasive,
                def.melee_evasion,
                if v36 { def.stealth_alias_penalty } else { 0 },
                alias_over_in,
                def.stealth_alias_applies_charged,
                if v36 { dist_in } else { 0.0 },
            );
            let enemy_mod = if def.hit_rules_add { -def.melee_hit_penalty(dist_in) } else { enemy_mod };
            let mut melee_mod = enemy_mod + att.hit_mod;
            // EV/tray split (found by #489, caveat 4): `p.unstoppable_ev` folds
            // in the unit-level prefix scan the EV imagination itself does
            // (ai_ev.gd:347, `stamp_unit_strikers`); the tray reads the plain
            // weapon flag alone.
            // EPOCH_73_V36 (SHO-08e-fix) — the Unstoppable split is the resolver's
            // `m - own` clamp: the bearer's spell net (`att.hit_mod`) joins the enemy
            // side, so the COMBINED non-own sum is clamped at 0; below the gate the
            // whole sum keeps the old single clamp.
            if p.unstoppable_ev {
                if rule_on(att.rules_epoch, EPOCH_73_V36) {
                    let plus = att.hit_plus();
                    melee_mod = plus + (att.hit_mod + enemy_mod - plus).max(0);
                } else if melee_mod < 0 {
                    melee_mod = 0;
                }
            }
            (raw, target) = fold_hit(def.modifier_sum, raw, melee_mod);
        }
    } else {
        raw = reliable_quality(att.quality, p.reliable);
        // ai_ev.gd:352 never reads Shot Modifier (Good Shot / Bad Shot /
        // Targeting Visor) OR the Stealth data-alias family (ai_ev.gd:151's
        // `ctx_for` reads only the literal "Stealth" name too) — the EV
        // imagination stays blind to both, like Mend; only the tray path
        // (dice.rs) supplies non-zero values. The Wave-6 spell-hit net is
        // the one modifier it does fold (ai_ev.gd:493's `+ spell_mod`): the
        // bearer's own buff/debuff ±N, 0 on every ctx_of-built ctx.
        // SHO-06e (rules 3.6): the shooter's +1 needs a Hold and a target past
        // `artillery_shooter_over_in`; at epoch 72 both stamp off (false / 0.0) and the
        // shared over-9" gate alone prices the old reading.
        let art_gate_ok = !att.artillery_shooter_needs_hold || att.held;
        let art_over_ok =
            att.artillery_shooter_over_in <= 0.0 || dist_in > att.artillery_shooter_over_in;
        let art_own = if att.artillery && dist_in > LONG_RANGE_IN && art_gate_ok && art_over_ok {
            att.artillery_shooter_hit_bonus.unwrap_or(ARTILLERY_SHOOTER_HIT_BONUS)
        } else {
            0
        };
        // SHO-06e (rules 3.6): the target-side penalty is -1 past `artillery_target_over_in`,
        // only while most models carry the rule and the unit has NOT moved this round (the
        // old 9" leg stays below the gate, where the three fields are 0/false).
        let v36_target_art = def.artillery_target_over_in > 0.0;
        let target_art = if v36_target_art {
            def.artillery_target_most_models && def.moved_round != def.round
        } else {
            def.artillery
        };
        let target_pen = if v36_target_art {
            def.artillery_target_hit_penalty_v36.unwrap_or(1)
        } else {
            def.artillery_target_hit_penalty.unwrap_or(ARTILLERY_TARGET_HIT_PENALTY)
        };
        let enemy_mod = shooting_hit_modifier(
            dist_in, att.artillery, def.stealth,
            if v36_target_art { false } else { target_art }, def.evasive, 0, 0, 0, 0.0,
            0,
            target_pen,
        )
            // EPOCH_73_V36 — the volley's Aircraft -N, inside the same clamp.
            - def.aircraft_hit_penalty
            - def.open_hit_rules(false, dist_in).map(|h| h.penalty).sum::<i64>();
        let enemy_mod = if v36_target_art && target_art && dist_in > def.artillery_target_over_in {
            enemy_mod - target_pen
        } else {
            enemy_mod
        };
        let own_mod = att.hit_mod + art_own;
        let mut shoot_mod = own_mod + enemy_mod;
        // EV/tray split (found by #489, caveat 4) — see the melee branch above.
        // EPOCH_73_V36 (SHO-08e-fix) — the resolver's `m - own` clamp: the bearer's
        // spell net joins the enemy side, so the COMBINED non-own sum is clamped;
        // the Artillery shooter's own +1 stays outside it.
        if p.unstoppable_ev {
            if rule_on(att.rules_epoch, EPOCH_73_V36) {
                let plus = att.hit_plus();
                shoot_mod = art_own + plus + (att.hit_mod + enemy_mod - plus).max(0);
            } else if shoot_mod < 0 {
                shoot_mod = 0; // GF v3.5.1 p.15, head wave 1 — clamp BEFORE weapon bonuses.
            }
        }
        (raw, target) = fold_hit(def.modifier_sum, raw, shoot_mod);
    }
    // --- Versatile Attack (ai_ev.gd:361-368) ---
    let mut versatile_ap = 0;
    let gate_in = if melee { charge_gate_in(att.rules_epoch) } else { LONG_RANGE_IN };
    let versatile_over = att.versatile_gate_open(dist_in, gate_in);
    if p.versatile_attack && versatile_over && (!melee || charging) {
        let choose_def = shielded_defense(def.defense, def.shielded_bonus(), def.def_floor());
        // EPOCH_38_WATCHBORN_LATCH — a latched activation pick rides the Ctx
        // (sim::versatile_latch): the EV reuses the FIRST eligible attack's
        // pick instead of re-deciding per imagined attack.
        let (hit_mod, ap_mod) = if att.versatile_latched {
            (att.versatile_pick_hit, att.versatile_pick_ap)
        } else if p.versatile_both {
            // Wave 3 — the "Vinci Tech Boost" form (`pick_one: false`,
            // stamped only under the frozen EPOCH_6_TABLE_RULES gate): BOTH
            // arms instead of the pick, the same stamped flag the volley
            // fold reads.
            (1, 1)
        } else {
            versatile_best_mode(target, choose_def, p.ap, p.bane)
        };
        versatile_ap = ap_mod;
        (raw, target) = fold_hit(def.modifier_sum, raw, hit_mod);
    }
    // AIG-G2: Imprecise is Precise's mirror (-1, from `EPOCH_73_V36`); both on one weapon cancel.
    let weapon_mod = p.precise as i64 - (att.v36_rules && p.imprecise) as i64;
    if weapon_mod != 0 {
        (_, target) = fold_hit(def.modifier_sum, raw, weapon_mod);
    }
    let mut hits = attacks_f * success_chance(target);
    // MEL-09e-fix — EPOCH_73_V36: a fatigued melee striker's sixes still hit
    // but fire no rule, so every on-6 bonus hit is muted here, not only the
    // on-6 AP sub-batch below. This is the resolver's empty `trig` in
    // `resolve_melee_leg`; Relentless stays ungated because it is shooting-only.
    let fatigue_mutes = melee && att.fatigued && rule_on(att.rules_epoch, EPOCH_73_V36);
    // --- per-unmodified-6 bonus hits (ai_ev.gd:373-385) ---
    if !melee && p.relentless && dist_in > LONG_RANGE_IN {
        hits += attacks_f * SIX_P;
    }
    // SHO-18e (rules 3.6): the Surge SHOT/CHARGE alias families pay only from a shot over 9" or a
    // charge over 6" — the resolver's own `alias_fires` condition (`resolve_melee_leg`; the volley
    // fold reads 9"). `dist_in` is the charge gap `melee_ev` hands in (0.0 off a charge); a weapon's
    // own Surge stamps no alias name and stays unconditional. DAT-12b-fix: an "Enhanced <X>" alias
    // prints no distance gate, so the stamp stores the `-1.0` sentinel the dice twin already honours
    // (`dice.rs::alias_fires`); the estimate must open that same gate.
    let alias_gate_in = if melee { CHARGE_LONG_RANGE_IN } else { LONG_RANGE_IN };
    // Army books 3.6.1. Only a resolved charge has the pre-move closest
    // target for this fighter. Leave hypothetical matchups on the distance estimate.
    let measured = melee && charging && att.measured_charge;
    let alias_fires = if measured && p.surge_closest {
        att.target_closest
    } else {
        !p.alias_gate || p.surge_alias_rule.is_empty() || (!melee && p.surge_over_in < 0.0) || dist_in > alias_gate_in
    };
    if p.surge && alias_fires && !fatigue_mutes {
        hits += attacks_f * SIX_P;
    }
    if p.own_surge_beside(att.rules_epoch) && !fatigue_mutes {
        hits += attacks_f * SIX_P;
    }
    // Block B6's extra-ATTACK-DIE Surge siblings (`p.surge_attack` /
    // `surge_attack_low`) are deliberately NOT read here — `ai_ev.gd:352`'s
    // `profile_ev` never reads `surge_attack` either, so the EV imagination
    // stays exactly as blind to the extra-die form as the table's own planner.
    // Furious: the weapon never carries the flag (`ShootProfile` has no
    // "furious" key), so only the unit-level context can fire it — ai_ev.gd:379.
    if melee && charging && att.furious && !fatigue_mutes {
        hits += attacks_f * SIX_P;
    }
    let sergeant_attacks = p.sergeant_attacks.min(attacks_f as i64) as f64;
    if sergeant_attacks > 0.0 && !fatigue_mutes {
        hits += sergeant_attacks * SIX_P;
    }
    // --- on-6 AP sub-batch (ai_ev.gd:389-395) ---
    let mut on6_ap = p.on6_ap;
    if on6_ap == 0 && (p.rending || p.destructive) {
        on6_ap = RENDING_AP_BONUS;
    }
    // MEL-09e — EPOCH_73_V36: a fatigued melee striker's sixes still hit but fire
    // no rule (MEL-09's `fatigue_mutes_sixes`), so the whole on-6 AP sub-batch is
    // priced at zero, exactly the resolver's `on6 = 0` in `resolve_melee_leg`.
    if fatigue_mutes {
        on6_ap = 0;
    }
    let mut six_hits = if on6_ap > 0 { attacks_f * SIX_P } else { 0.0 };
    // --- Blast (ai_ev.gd:397-400) ---
    if p.blast > 1 {
        hits *= clampi(p.blast, 1, def.models.max(1)) as f64;
    }
    six_hits = six_hits.min(hits);
    // --- Parry (rules 3.6, `EPOCH_73_V36`): the defender's dice cancel expected hits, the
    // on-6 AP sub-batch first ("most dangerous first"); 0 below the wave. Melee only — the
    // defender's Parry is a strike rule, never a volley one.
    if melee {
        let cancels = parry_cancels(def, hits);
        let six_cut = cancels.min(six_hits);
        six_hits -= six_cut;
        hits -= cancels;
    }
    // --- saves: Shielded, then Cover, then Guarded (ai_ev.gd:403-411) ---
    // Cover stays a SHOOTING-only read. The Guarded family's distance gate is the shot distance
    // against the shared over-9" threshold, or (SHO-17e) the stamped charge gate against the W1.5b
    // pre-charge gap for a melee strike; 0.0 below `EPOCH_73_V36` keeps the old melee number.
    // SHO-14e — the ESTIMATE twin of SHO-14: a Pierce weapon's save drops the target's POSITIVE
    // Defense modifiers at `EPOCH_73_V36` through the same `dice::pierce_ignores` predicate the
    // resolver's save fold reads. Armor (already baked into `def.defense`) and Fortified stay.
    let pierce = crate::dice::pierce_ignores(p, att);
    let mut defense = shielded_defense(def.defense, if pierce { 0 } else { def.shielded_bonus() }, def.def_floor());
    if !melee && p.blast <= 1 && !p.indirect && !p.ignores_cover {
        defense = covered_defense(defense, if pierce { false } else { def.in_cover || def.screened }, def.def_floor());
    }
    // Audit 2026-09-13 §2.4 — the Sturdy-kind Boost replaces the gate; a
    // MAX over the two readings, never a second -1 (the dice fold's twin).
    let guarded_over_in = if melee { def.guarded_charge_over_in } else { LONG_RANGE_IN };
    defense = guarded_defense(
        defense,
        !pierce
            && def.guarded
            && guarded_over_in > 0.0
            && def.guarded_gap_open(dist_in, guarded_over_in)
            && !def.sturdy_boost_gates_guarded,
        def.def_floor(),
    );
    // NML-1103 — target-property conditional AP (ai_ev.gd:412-417): Shatter,
    // Tear, Disintegrate, Melee Slayer, Piercing Assault, Piercing Hunter. The
    // `is_charging` argument is the GDScript's `def_ctx.get("charging", false)`
    // and `AiEv.ctx_for` never writes that key, so the charge-gated members are
    // inert in BOTH twins — the table's own EV path has them inert as well.
    // `def.defense` is the RAW context Defense, not the ladder above.
    let mut ap = p.ap + versatile_ap;
    let resolution_charging = charging && att.resolution_cond_ap;
    let cap = CondApTarget { attacker_closest: att.target_closest, ..CondApTarget::of(def, p.range as f64) };
    for c in &p.cond_ap {
        ap += conditional_ap_bonus_vs(c, &cap, resolution_charging, dist_in, melee);
    }
    // SHO-10: a re-roll entry may name the target condition that opens its window;
    // "" on every shipped entry, so every old EV answer stays put.
    let bane = p.bane && (p.bane_condition.is_empty() || cond_met(&CondAp { condition: p.bane_condition.clone(), threshold: p.bane_threshold, ..Default::default() }, &CondApTarget::of(def, p.range as f64), false, dist_in, melee));
    let fort = def.fortified;
    // Rules 3.6 row MOR-12c (ai_ev.gd:648-655): the bearer's share of the plain
    // hits (its attacks over the profile's, the dice path's same fraction) saves
    // at AP(+sergeant_ap); 0 below the stamp's epoch.
    let sgt_ap = p.sergeant_ap;
    let sgt_frac = if sgt_ap > 0 {
        let alive = att.models.max(1) as f64;
        let share = (attacks_f / alive).round().max(1.0);
        share.min(attacks_f) / attacks_f.max(1.0)
    } else {
        0.0
    };
    let plain = hits - six_hits;
    let mut unsaved = plain * (1.0 - sgt_frac) * (1.0 - block_chance(defense, fortified_ap(ap, fort), bane))
        + plain * sgt_frac * (1.0 - block_chance(defense, fortified_ap(ap + sgt_ap, fort), bane))
        + six_hits * (1.0 - block_chance(defense, fortified_ap(ap + on6_ap, fort), bane));
    // --- Deadly, Shred, Regeneration (ai_ev.gd:423-436) ---
    let deadly_cap = def.tough.max(1);
    let deadly_unsaved = unsaved; // A4: the raw unsaved count, before ×X
    if p.deadly > 0 {
        unsaved *= deadly_multiplier(p.deadly, deadly_cap) as f64;
    }
    // SHO-18e: the Shred ALIAS family follows the same shot-9"/charge-6" gate; the weapon's own
    // Shred flag stays unconditional, exactly like the Surge exception above.
    let shred_alias_fires = if measured && p.shred_closest {
        !p.alias_gate || p.shred_any_distance || att.target_closest
    } else {
        !p.alias_gate || dist_in > alias_gate_in
    };
    if p.shred || (p.shred_alias && shred_alias_fires) {
        unsaved += hits * SIX_P;
    }
    if p.shred_aura && (p.shred_any_distance || att.target_closest) {
        unsaved += hits * SIX_P;
    }
    // ai_ev.gd:434-435 reads the SAME EV-imagination `unstoppable` key
    // the profiles selected by `sim::profiles_of` carry (the unit-level prefix scan) here too — EV/tray
    // split, found by #489 caveat 4.
    if use_regen {
        let keep = wound_kept(def, def.regen_target, p.bypass_regen || p.rending || p.unstoppable_ev);
        unsaved *= keep;
        // A4 (`EPOCH_72_PLAYTEST_RULES`, ai_ev.gd since #1914): all X wounds are rolled before the cap.
        if keep < 1.0 && def.playtest_rules && p.deadly > deadly_cap {
            unsaved += deadly_unsaved * (deadly_regen_dealt(p.deadly, deadly_cap, keep) - deadly_cap as f64 * keep);
        }
    }
    unsaved
}

/// `AiEv.shoot_ev` ai_ev.gd:468-482 — every ranged profile that REACHES fires;
/// totals are additive, in profile order.
///
/// `keep` indexes `profiles` (the unit's whole merged ranged set) with the
/// entries `sim::profiles_of` would have built for this distance, and
/// `attacks[k]` is the survivor-scaled attack count of `profiles[keep[k]]` —
/// passed in so the immutable profile table is shared, never rebuilt per call.
pub fn shoot_ev(
    profiles: &[ShootProfile],
    keep: &[usize],
    attacks: &[i64],
    att: &Ctx,
    def: &Ctx,
    dist_in: f64,
) -> f64 {
    let mut total = 0.0;
    let shrouded = def.ranged_shrouding;
    let reach_gate = dist_in.ceil();
    for (k, &pi) in keep.iter().enumerate() {
        let p = &profiles[pi];
        let printed = p.range as f64 + p.reach_bonus_in; // the table's `range + shooting_range_bonus`
        let unstop = rule_on(att.rules_epoch, crate::acts::EPOCH_193_UNSTOPPABLE_RANGE_CUTS)
            && (p.unstoppable || p.unstoppable_ev || att.unstoppable_mark || att.unstoppable_aura);
        let reach = if shrouded && !unstop {
            shrouded_reach(printed, def.ranged_shroud_penalty_in, def.ranged_shroud_floor_in)
        } else {
            printed
        };
        if reach >= reach_gate && p.range > 0 {
            total += profile_ev(p, attacks[k], att, def, dist_in, false);
        }
    }
    total
}

/// `AiEv.ravage_ev` ai_ev.gd:847-857 — X dice per ALIVE bearer model, each a
/// direct wound on a 6; no hit roll, no save, only Regeneration thins it.
///
/// Rules 3.6.1 army books (`EPOCH_73_V36`): a Fatigued striker rolls no Ravage
/// dice whatever context the caller supplies; below 73 it keeps rolling.
pub fn ravage_ev(att: &Ctx, def: &Ctx) -> f64 {
    if att.fatigued && rule_on(att.rules_epoch, EPOCH_73_V36) {
        return 0.0;
    }
    let dice = att.ravage * att.models.max(0);
    if dice <= 0 {
        return 0.0;
    }
    let mut wounds = dice as f64 * success_chance(RAVAGE_WOUND_TARGET);
    if has_regen_save(def) {
        wounds *= wound_kept(def, def.regen_target, false);
    }
    wounds
}

/// `AiEv.impact_ev` ai_ev.gd:863-891 — the charge's Impact pool (2+ to hit, no
/// AP) plus the Heavy Impact pool (saves at AP(1)); the defender's Counter
/// models (below 73) and Brace carrier strip the HEAVY dice first,
/// defender-optimal.
///
/// `counter_models` is always 0 in the original sim: its context builder
/// calls `AiEv.ctx_for(unit, in_cover)` and leaves the third argument at its default
/// (ai_ev.gd:152; `sim::ctx_of` retains 0 on those records). Modelled anyway so the function is the
/// GDScript's, not a specialisation of it.
///
/// Rules 3.6.1 (`EPOCH_73_V36`): Counter no longer reduces Impact dice (GF/AoF
/// Core Rules v3.6.1, Counter), so `def.counter_models` is ignored from 73
/// whatever context the caller supplies; below 73 it still subtracts dice.
/// Brace is the only 3.6 cut and joins the same total; a Fatigued braced
/// defender removes nothing, as in the resolver.
///
/// Rules 3.6.1 (`EPOCH_161_FATIGUED_IMPACT_EV`, 161): a Fatigued charger
/// rolls no Impact or Heavy Impact dice (GF/AoF Core Rules v3.6.1, Impact),
/// matching `dice::impact_pools_with`. Below 161 the legacy estimate stays.
pub fn impact_ev(att: &Ctx, def: &Ctx) -> f64 {
    if att.fatigued && rule_on(att.rules_epoch, EPOCH_161_FATIGUED_IMPACT_EV) {
        return 0.0;
    }
    let models = att.models.max(0);
    let brace = if def.fatigued { 0 } else { def.brace_cut(def.rules_epoch) };
    let counter_cut = if rule_on(def.rules_epoch, EPOCH_73_V36) {
        0
    } else {
        def.counter_models
            .saturating_mul(def.counter_impact_per_model.unwrap_or(1))
    };
    let counter = counter_cut + brace;
    let heavy_raw = att.heavy_impact * att.heavy_impact_bearers.unwrap_or(models);
    let heavy_cut = counter.min(heavy_raw);
    let heavy_dice = heavy_raw - heavy_cut;
    let dice = impact_total_dice(att.impact, att.impact_bearers.unwrap_or(models), counter - heavy_cut);
    if dice + heavy_dice <= 0 {
        return 0.0;
    }
    let p_hit = success_chance(IMPACT_HIT_TARGET);
    let defense = shielded_defense(def.defense, def.shielded_bonus(), def.def_floor());
    // Rules 3.6 (`EPOCH_73_V36`) — Parry's expected cancels come off the Impact hits before the
    // saves, the HEAVY pool first (the dice path's `parry_cancel` order, "most dangerous first").
    let mut plain_hits = dice as f64 * p_hit;
    let mut heavy_hits = heavy_dice as f64 * p_hit;
    // `EPOCH_75_TABLE_FIXES` (maintainer ruling): Impact hits are never parried, so the cancel is gone
    // from 75 on (the record's epoch rides the defender's stamp; hand-built contexts read 0 = old).
    let cancels = if rule_on(def.rules_epoch, EPOCH_75_TABLE_FIXES) { 0.0 } else { parry_cancels(def, plain_hits + heavy_hits) };
    let heavy_cut = cancels.min(heavy_hits);
    heavy_hits -= heavy_cut;
    plain_hits -= (cancels - heavy_cut).min(plain_hits);
    let mut wounds = plain_hits * (1.0 - block_chance(defense, 0, false))
        + heavy_hits * (1.0 - block_chance(defense, 1, false));
    if has_regen_save(def) {
        wounds *= wound_kept(def, def.regen_target, false);
    }
    wounds
}

/// D-GATE6 (rules 3.6, `EPOCH_73_V36`): the pre-charge distance a charge EV is handed — the closest-model
/// base-edge gap (lazily, so a record below the wave never pays for the measure) from the wave, the
/// blind 0.0 below it (every older record prices byte-exact).
#[inline]
pub fn charge_estimate_gap_in(rules_epoch: u32, edge_gap_in: impl FnOnce() -> f64) -> f64 {
    if rule_on(rules_epoch, EPOCH_73_V36) { edge_gap_in() } else { 0.0 }
}

/// `AiEv.melee_ev` ai_ev.gd:485-495 — every melee profile strikes (profile
/// order, additive), then the charge's Impact hits, then Ravage.
///
/// `profiles` is the unit's whole merged MELEE set and `attacks[k]` the
/// survivor-scaled count of `profiles[k]` — the same split as `shoot_ev`, minus
/// the range filter (every melee profile is range 0, so all of them strike).
/// `charge_from_in` is `charge_dist_in` (ai_ev.gd:695): the distance a CHARGE's
/// strikes are priced at, 0.0 for a strike that is not a charge.
pub fn melee_ev(
    profiles: &[ShootProfile],
    attacks: &[i64],
    att: &Ctx,
    def: &Ctx,
    charging: bool,
    charge_from_in: f64,
) -> f64 {
    let mut total = 0.0;
    for (k, p) in profiles.iter().enumerate() {
        if p.range <= 0 {
            total += profile_ev(p, attacks[k], att, def, if charging { charge_from_in } else { 0.0 }, charging);
        }
    }
    if charging {
        total += impact_ev(att, def);
    }
    total += ravage_ev(att, def); // every melee turn, not just charges
    total
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scalar_helpers_match_the_book_values() {
        assert_eq!(success_chance(4), 0.5);
        assert_eq!(success_chance(1), 5.0 / 6.0, "a 1 always fails -> clamped to 2+");
        assert_eq!(success_chance(9), 1.0 / 6.0, "a 6 always succeeds -> clamped to 6+");
        assert_eq!(modified_hit_target(4, 1), 3);
        assert_eq!(modified_hit_target(2, 3), 2, "floored at 2+");
        assert_eq!(reliable_quality(5, true), 2);
        assert_eq!(deadly_multiplier(3, 1), 1, "no Tough -> one wound");
        assert_eq!(effective_attacks(10, 5, 10), 5);
        assert_eq!(effective_attacks(3, 1, 2), 2, "1.5 rounds away from zero");
        assert!(at_or_below_half(2, 4));
        assert!(!at_or_below_half(3, 4));
    }

    /// The door's own answer (`NmlCore.combat_effective_attacks`, which forwards to `combat::effective_attacks`)
    /// is the value the table's ratio rule gave on the fixture the volley scales: a full-strength unit keeps its
    /// base, half strength rounds 1.5 away from zero (a floor would say 1, and 0.8 rounds up where a floor says
    /// 0), a wiped unit fires nothing, an unknown or negative maximum keeps the base, and counts above or below
    /// the maximum are not clamped away from the ratio. RED before: the door did not exist and the table
    /// computed the ratio itself.
    #[test]
    fn the_effective_attacks_door_matches_the_table_ratio_rule() {
        assert_eq!(effective_attacks(6, 5, 5), 6, "full strength keeps the base");
        assert_eq!(effective_attacks(6, 2, 5), 2, "2 of 5 models: 6 * 2 / 5 = 2.4 rounds to 2");
        assert_eq!(effective_attacks(3, 1, 2), 2, "1.5 rounds away from zero - a floor would say 1");
        assert_eq!(effective_attacks(1, 4, 5), 1, "0.8 rounds up - a floor would say 0");
        assert_eq!(effective_attacks(6, 0, 5), 0, "a wiped unit fires nothing");
        assert_eq!(effective_attacks(6, 5, 0), 6, "no maximum known: the base is unchanged");
        assert_eq!(effective_attacks(6, 5, -3), 6, "a negative maximum keeps the base");
        assert_eq!(effective_attacks(4, 6, 4), 6, "alive above the maximum is not clamped down");
        assert_eq!(effective_attacks(4, -1, 4), 0, "a negative count lands on the floor of 0");
    }

    #[test]
    fn striking_models_counts_only_those_within_2in_of_an_enemy_at_epoch_72() {
        // Ten models in a line, one inch apart, an enemy at the head of the
        // line: only the first three sit within the 3" (2" reach + 1" base
        // contact) centre-space threshold. The 3.6 leg is MEL-08's (tests/sim/v36_melee.rs).
        let line: Vec<[f64; 3]> = (1..=10).map(|i| [i as f64 * crate::IN2M, 0.0, 0.0]).collect();
        let enemy = vec![[0.0, 0.0, 0.0]];
        assert_eq!(striking_models(&line, &enemy, crate::acts::EPOCH_72_PLAYTEST_RULES), 3);
        assert_eq!(
            striking_models(&line, &[], crate::acts::EPOCH_72_PLAYTEST_RULES),
            10,
            "no enemy positions -> everyone counts"
        );
    }

    #[test]
    fn striking_models_ignores_enemies_beyond_4in_vertically_at_epoch_72() {
        // GF/AoF Advanced Rules v3.5.1 p.9: "within 2” horizontally and 4” vertically of an
        // enemy model ... may attack it." Gated on EPOCH_63_MELEE_HEIGHT (L1: every recorded
        // corpus has y = 0, so a replay at the OLD epoch is unchanged — pinned here).
        let enemy = vec![[0.0, 0.0, 0.0]];
        let five_up = vec![[crate::IN2M, 5.0 * crate::IN2M, 0.0]];
        let three_up = vec![[crate::IN2M, 3.0 * crate::IN2M, 0.0]];
        assert_eq!(striking_models(&five_up, &enemy, crate::acts::EPOCH_72_PLAYTEST_RULES), 0);
        assert_eq!(
            striking_models(&five_up, &enemy, crate::acts::EPOCH_62_CASTING_MOD),
            1,
            "epoch 62 predates the height gate -- no replay changes (L1)"
        );
        assert_eq!(striking_models(&three_up, &enemy, crate::acts::EPOCH_72_PLAYTEST_RULES), 1);
    }

    /// The door the table's vertical strike test reads (`NmlCore.melee_vertical_reach`) answers exactly
    /// what the internal twin answers at the epoch's reach: 4" up before `EPOCH_73_V36`, 3" from it
    /// (MEL-08). Red on main: the pub wrapper and the door do not exist there.
    #[test]
    fn melee_vertical_reach_door_matches_the_internal_twin() {
        assert_eq!(melee_reach_in(crate::acts::EPOCH_72_PLAYTEST_RULES).1, MELEE_VERTICAL_IN);
        assert_eq!(melee_reach_in(crate::acts::EPOCH_73_V36).1, MELEE_VERTICAL_IN_V36);
        for epoch in [0, crate::acts::EPOCH_62_CASTING_MOD, crate::acts::EPOCH_72_PLAYTEST_RULES,
                      crate::acts::EPOCH_73_V36, crate::acts::CURRENT_RULES_EPOCH] {
            let reach = melee_reach_in(epoch).1;
            for inches in [0.0, 2.99, 3.0, 3.01, 3.5, 4.0, 4.01, 5.0] {
                let y_b = inches * crate::IN2M;
                assert_eq!(within_melee_height_at(0.0, y_b, epoch), within_melee_height(0.0, y_b, reach),
                    "epoch {epoch} at {inches}\" up");
            }
        }
    }

    #[test]
    fn bane_forces_the_defender_to_re_roll_its_sixes() {
        // Bane re-rolls the defender's unmodified 6s, so it LOWERS the block
        // chance: P = P(2..5 blocks) + P(6) x P(the re-roll blocks).
        let plain = block_chance(4, 0, false);
        let baned = block_chance(4, 0, true);
        assert!((plain - 0.5).abs() < 1e-15);
        assert!((baned - (0.5 - SIX_P + SIX_P * 0.5)).abs() < 1e-15);
        assert!(baned < plain, "a re-rolled 6 blocks only half the time");
    }

    /// NML-1103, the twin of `parity_w1_cent_fixes_test.gd`
    /// `test_conditional_ap_reaches_sim_profiles_and_moves_the_ev` — the SAME
    /// fixture numbers: a Blade (melee, 2 attacks, AP 0) of a Quality 4 striker
    /// against 3 models of Tough 1, once at Defense 3+ and once at Defense 5+.
    /// Disintegrate is `{"condition": "vs_armor", "threshold": 3, "ap_bonus": 2}`
    /// (assets/solo/rules_mechanics_gf.json, blessed_sisters).
    #[test]
    fn disintegrate_raises_the_ev_against_armour_and_only_against_armour() {
        let disintegrate = CondAp {
            ap_bonus: 2,
            condition: "vs_armor".into(),
            threshold: 3,
            over_in: LONG_RANGE_IN,
            ..Default::default()
        };
        let plain = ShootProfile {
            attacks: 2,
            ..Default::default()
        };
        let armed = ShootProfile {
            cond_ap: vec![disintegrate],
            ..plain.clone()
        };
        let att = Ctx {
            quality: 4,
            models: 3,
            tough: 1,
            ..Default::default()
        };
        let hard = Ctx {
            quality: 4,
            defense: 3,
            tough: 1,
            models: 3,
            ..Default::default()
        };
        let soft = Ctx { defense: 5, ..hard };
        // RED before the stamp: `cond_ap` was never filled, so both were equal.
        assert!(
            profile_ev(&armed, 2, &att, &hard, 0.0, false)
                > profile_ev(&plain, 2, &att, &hard, 0.0, false),
            "AP(+2) against a Defense 3+ save must raise the expected wounds"
        );
        // The condition gates it: a Defense 5+ target is outside the threshold.
        assert_eq!(
            profile_ev(&armed, 2, &att, &soft, 0.0, false),
            profile_ev(&plain, 2, &att, &soft, 0.0, false),
            "vs_armor(3) must not fire against Defense 5+"
        );
    }

    /// The four conditions and the two extra gates, straight off
    /// `ai_combat_math.gd:410-437` — including the two the GDScript `match`
    /// answers with 0 (`ranged`, `in_melee`), which are printed rules the shared
    /// arithmetic has never implemented on either side.
    #[test]
    fn conditional_ap_bonus_matches_the_gdscript_match() {
        let spec = |cond: &str, gate: &str, charge_only: bool, threshold: i64| CondAp {
            ap_bonus: 2,
            charge_only,
            gate: gate.into(),
            over_in: LONG_RANGE_IN,
            condition: cond.into(),
            threshold,
            ..Default::default()
        };
        // Shatter / Tear: vs_tough_ge, no gate.
        let shatter = spec("vs_tough_ge", "", false, 3);
        assert_eq!(conditional_ap_bonus(&shatter, 3, 4, false, 0.0, true), 2);
        assert_eq!(conditional_ap_bonus(&shatter, 2, 4, false, 0.0, true), 0);
        // Melee Slayer: the same condition behind `charge_only`.
        let melee_slayer = spec("vs_tough_ge", "", true, 3);
        assert_eq!(conditional_ap_bonus(&melee_slayer, 3, 4, false, 0.0, true), 0);
        assert_eq!(conditional_ap_bonus(&melee_slayer, 3, 4, true, 0.0, true), 2);
        // Piercing Assault: charge only, no target property.
        let assault = spec("on_charge", "", false, 0);
        assert_eq!(conditional_ap_bonus(&assault, 1, 6, true, 0.0, true), 2);
        assert_eq!(conditional_ap_bonus(&assault, 1, 6, false, 0.0, true), 0);
        // Piercing Hunter: shooting from beyond 9 in; a melee call never fires,
        // and an unknown distance (-1) keeps the ranged leg shut.
        let hunter = spec("ranged_over", "", false, 0);
        assert_eq!(conditional_ap_bonus(&hunter, 1, 6, false, 12.0, false), 2);
        assert_eq!(conditional_ap_bonus(&hunter, 1, 6, false, 6.0, false), 0);
        assert_eq!(conditional_ap_bonus(&hunter, 1, 6, false, -1.0, true), 0);
        // Slayer: vs_tough_ge behind the `ranged_over_or_charge` gate.
        let slayer = spec("vs_tough_ge", "ranged_over_or_charge", false, 3);
        assert_eq!(conditional_ap_bonus(&slayer, 3, 4, false, 12.0, false), 2);
        assert_eq!(conditional_ap_bonus(&slayer, 3, 4, true, 0.0, true), 2);
        assert_eq!(conditional_ap_bonus(&slayer, 3, 4, false, 4.0, false), 0);
        // Unimplemented spellings answer 0 on both sides.
        assert_eq!(conditional_ap_bonus(&spec("ranged", "", false, 0), 9, 2, true, 30.0, false), 0);
        assert_eq!(conditional_ap_bonus(&spec("in_melee", "", false, 0), 9, 2, true, 0.0, true), 0);
    }

    /// Block B4: ai_ev.gd:352's shooting branch never reads Good Shot / Bad
    /// Shot / Targeting Visor — the EV imagination stays blind to Shot
    /// Modifier, like Mend. A stamped `ShootProfile.hit_bonus`/`hit_bonus_over9`
    /// must not move `profile_ev`'s number; only the tray path (dice.rs) reads
    /// them.
    #[test]
    fn shot_modifier_never_reaches_the_ev_planner() {
        let att = Ctx { quality: 4, models: 1, ..Default::default() };
        let def = Ctx { defense: 4, models: 5, tough: 1, ..Default::default() };
        let plain = ShootProfile { attacks: 6, range: 24, ..Default::default() };
        let with_bonus = ShootProfile { hit_bonus: 1, hit_bonus_over9: 1, ..plain.clone() };
        assert_eq!(
            profile_ev(&plain, 6, &att, &def, 12.0, false),
            profile_ev(&with_bonus, 6, &att, &def, 12.0, false),
            "the EV planner must stay blind to Shot Modifier, like the table's own AiEv"
        );
    }

    // ------------- D21 (EPOCH_68_MODIFIER_SUM): the EV prices the to-hit as ONE sum ---------

    /// F3.5 of PLAN_evfloor: Q2 Thrust charge vs Evasive is 2 - 1 + 1 = 2+ (one sum); the old ladder
    /// floored the Thrust at 2+ first and priced 3+.
    #[test]
    fn ev_q2_thrust_charge_vs_evasive_follows_the_sum() {
        let att = Ctx { quality: 2, models: 5, ..Default::default() };
        let old = Ctx { defense: 4, tough: 1, models: 5, evasive: true, ..Default::default() };
        let new = Ctx { modifier_sum: true, ..old };
        let p = ShootProfile { attacks: 10, thrust: true, ..Default::default() };
        assert!((profile_ev(&p, 10, &att, &old, 0.0, true) - 10.0 * (4.0 / 6.0) * 0.5).abs() < 1e-9, "below the gate: 3+");
        assert!((profile_ev(&p, 10, &att, &new, 0.0, true) - 10.0 * (5.0 / 6.0) * 0.5).abs() < 1e-9, "from the gate: 2+");
    }

    /// F3.6: Q5 vs Artillery + Stealth over 9" with Precise is 5 + 2 - 1 = 6+ (one sum); the old
    /// ladder clamped to 6+ first and Precise walked it back to 5+.
    #[test]
    fn ev_precise_folds_into_the_sum() {
        let att = Ctx { quality: 5, models: 5, ..Default::default() };
        let old = Ctx { defense: 4, tough: 1, models: 5, stealth: true, artillery: true, ..Default::default() };
        let new = Ctx { modifier_sum: true, ..old };
        let p = ShootProfile { attacks: 10, range: 24, precise: true, ..Default::default() };
        assert!((profile_ev(&p, 10, &att, &old, 12.0, false) - 10.0 * (2.0 / 6.0) * 0.5).abs() < 1e-9, "below the gate: 5+");
        assert!((profile_ev(&p, 10, &att, &new, 12.0, false) - 10.0 * (1.0 / 6.0) * 0.5).abs() < 1e-9, "from the gate: 6+");
    }
}

#[cfg(test)]
mod contact_gap_tests {
    use super::*;
    use crate::geom::Footprint;

    const R: f64 = 0.0127; // a 25 mm base, in metres (rounded)

    fn base(x_in: f64, y_in: f64, z_in: f64) -> ContactBase {
        ContactBase { at: [x_in * crate::IN2M, y_in * crate::IN2M, z_in * crate::IN2M], foot: Footprint::Round(R) }
    }

    /// p.5: the nearest pair of the two units, base edge to base edge.
    #[test]
    fn the_gap_is_the_nearest_pair_edge_to_edge() {
        let a = [base(0.0, 0.0, 0.0), base(10.0, 0.0, 0.0)];
        let b = [base(14.0, 0.0, 0.0), base(30.0, 0.0, 0.0)];
        let (gap, height) = contact_gap_in(&a, &b, None);
        assert!((gap - (4.0 - 2.0 * R / crate::IN2M)).abs() < 1e-5, "{gap}");
        assert_eq!(height, 0.0);
    }

    /// Core Rules v3.6.1 p.1 (the charge closes the nearest pair): the pair is named by index, the first strictly
    /// nearer one wins on a tie, and its gap is the gap `contact_gap_in` reads; no pair: None.
    #[test]
    fn the_nearest_pair_names_the_bases_the_gap_measures() {
        let a = [base(0.0, 0.0, 0.0), base(10.0, 0.0, 0.0)];
        let b = [base(30.0, 0.0, 0.0), base(14.0, 0.0, 0.0), base(14.0, 0.0, 0.0)];
        let (gap, i, j) = nearest_contact_pair(&a, &b, None).expect("a pair");
        assert_eq!((i, j), (1, 1), "the nearer duplicate is the first one");
        assert_eq!(gap, contact_gap_in(&a, &b, None).0);
        let up = [base(2.0, 3.5, 0.0)];
        assert_eq!(nearest_contact_pair(&a, &up, Some(3.0)), None, "above the vertical reach");
        assert_eq!(nearest_contact_pair(&a, &up, None).map(|p| (p.1, p.2)), Some((0, 0)));
        assert_eq!(nearest_contact_pair(&[], &b, None), None);
    }

    /// p.9: with the vertical reach only the pairs within it count; a unit with none in reach reads INFINITY, and the
    /// unfiltered read still names the nearest pair and its height (the height-blocked refusal).
    #[test]
    fn the_vertical_reach_drops_the_pairs_above_it() {
        let (_, v36) = melee_reach_in(crate::acts::EPOCH_73_V36);
        let (_, v35) = melee_reach_in(crate::acts::EPOCH_73_V36 - 1);
        let a = [base(0.0, 0.0, 0.0)];
        let up = [base(2.0, 3.5, 0.0)];
        assert_eq!(contact_gap_in(&a, &up, Some(v36)), (f64::INFINITY, 0.0));
        assert!(contact_gap_in(&a, &up, Some(v35)).0.is_finite(), "4\" reach before EPOCH_73_V36");
        let (gap, height) = contact_gap_in(&a, &up, None);
        assert!(gap.is_finite() && (height - 3.5).abs() < 1e-9, "{gap} {height}");
        let near = [base(2.0, 3.5, 0.0), base(6.0, 0.0, 0.0)];
        let (gap, height) = contact_gap_in(&a, &near, Some(v36));
        assert!((gap - (6.0 - 2.0 * R / crate::IN2M)).abs() < 1e-5 && height == 0.0, "{gap} {height}");
    }

    /// Who Can Strike by base edge: a base 2.5" from the enemy strikes from `EPOCH_73_V36` (3" reach), not before
    /// (2"); a base 3.5" up strikes before (4" up), not from it (3" up); no enemy base: every striker counts.
    #[test]
    fn striking_bases_count_the_bases_within_the_epochs_reach() {
        let gap = 2.5 + 2.0 * R / crate::IN2M; // centre distance of a 2.5" edge gap
        let enemy = [base(0.0, 0.0, 0.0)];
        let line = [base(gap, 0.0, 0.0), base(gap + 10.0, 0.0, 0.0), base(0.0, 3.5, 0.0)];
        let (v35, v36) = (crate::acts::EPOCH_73_V36 - 1, crate::acts::EPOCH_73_V36);
        assert_eq!(striking_bases(&line[..1], &enemy, v35), 0, "2\" reach before 3.6");
        assert_eq!(striking_bases(&line[..1], &enemy, v36), 1, "3\" reach from 3.6");
        assert_eq!(striking_bases(&line[2..], &enemy, v35), 1, "4\" up before 3.6");
        assert_eq!(striking_bases(&line[2..], &enemy, v36), 0, "3\" up from 3.6");
        assert_eq!(striking_bases(&line, &enemy, crate::acts::CURRENT_RULES_EPOCH), 1);
        assert_eq!(striking_bases(&line, &[], crate::acts::CURRENT_RULES_EPOCH), 3, "no enemy base: all strike");
        assert_eq!(striking_bases(&[], &enemy, crate::acts::CURRENT_RULES_EPOCH), 0);
    }

    /// An oval measures its support along the centre line; an empty side reads INFINITY.
    #[test]
    fn an_oval_reads_its_axis_and_an_empty_side_is_infinite() {
        let (sx, sz): (f64, f64) = (0.06, 0.03);
        let oval = ContactBase { at: [0.0, 0.0, 0.0], foot: Footprint::Oval { sx, sz, yaw: 0.0 } };
        let along_x = [base(10.0, 0.0, 0.0)];
        let along_z = [base(0.0, 0.0, 10.0)];
        let gx = contact_gap_in(&[oval], &along_x, None).0;
        let gz = contact_gap_in(&[oval], &along_z, None).0;
        assert!((gx - (10.0 - (sx + R) / crate::IN2M)).abs() < 1e-4, "{gx}");
        assert!((gz - (10.0 - (sz + R) / crate::IN2M)).abs() < 1e-4, "{gz}");
        assert_eq!(contact_gap_in(&[], &along_x, None), (f64::INFINITY, 0.0));
    }

    /// The door the table's target gate reads (`NmlCore.melee_engage_verdict`) answers exactly what the internal
    /// engage comparison answers on the same measured facts: within `sim::MELEE_ENGAGE_IN` of an in-reach pair
    /// `in_range`, a flat-only pair within it `above`, beyond it `out_of_range`, each with the pair the reason
    /// names. Red on main: the verdict function and the door do not exist there.
    #[test]
    fn the_engage_verdict_matches_the_internal_comparison_on_measured_facts() {
        let (_, v36) = melee_reach_in(crate::acts::EPOCH_73_V36);
        let a = [base(0.0, 0.0, 0.0)];
        // The fixtures straddle the core's 1" engage distance: a 0.5" edge gap inside it, a 2.0" one beyond;
        // 4" up at EPOCH_73_V36 no pair clears the 3" vertical reach, so only the flat pair names it.
        let cases = [
            ([base(1.5, 0.0, 0.0)], (true, "in_range"), false),
            ([base(3.0, 0.0, 0.0)], (false, "out_of_range"), false),
            ([base(1.5, 4.0, 0.0)], (false, "above"), true),
            ([base(3.0, 4.0, 0.0)], (false, "out_of_range"), true),
        ];
        for (b, (want_ok, want_reason), flat_pair) in cases {
            let (gap, height) = contact_gap_in(&a, &b, Some(v36));
            let (flat_gap, flat_height) = contact_gap_in(&a, &b, None);
            let (ok, reason, gap_in, height_in) = melee_engage_verdict(gap, height, flat_gap, flat_height);
            assert_eq!((ok, reason), (want_ok, want_reason), "gap {gap} flat {flat_gap}");
            let (w_gap, w_height) = if flat_pair { (flat_gap, flat_height) } else { (gap, height) };
            assert_eq!(gap_in, w_gap, "the reason names its pair: {reason}");
            assert_eq!(height_in, w_height);
        }
        assert_eq!(crate::sim::MELEE_ENGAGE_IN, 1.0, "the door reads the core's engage distance");
    }

    #[test]
    fn charge_from_distance_switches_at_epoch_73_and_preserves_fallbacks() {
        let a = [base(0.0, 0.0, 0.0)];
        let b = [base(8.0, 0.0, 0.0)];
        let want_flat = contact_gap_in(&a, &b, None).0;
        // Epochs 66 and 72 keep supplied centre_in (distinct from charge_estimate_gap_in -> 0.0).
        for ep in [crate::acts::EPOCH_66_DISTANCE_TRUTH, crate::acts::EPOCH_72_PLAYTEST_RULES] {
            assert_eq!(charge_from_distance_in(&a, &b, 8.0, ep), 8.0, "epoch {ep} keeps centre_in");
            assert_eq!(charge_estimate_gap_in(ep, || want_flat), 0.0, "charge_estimate_gap_in stays 0 below 73");
        }
        // Epoch 73 uses the flat nearest base-edge gap, ignoring vertical elevation (> 4").
        assert!((charge_from_distance_in(&a, &b, 8.0, crate::acts::EPOCH_73_V36) - want_flat).abs() < 1e-9);
        let high = [base(8.0, 6.0, 0.0)];
        assert!((charge_from_distance_in(&a, &high, 9.5, crate::acts::EPOCH_73_V36) - want_flat).abs() < 1e-9);
        // Empty side (null target or no live bases) falls back to supplied centre_in, including INF.
        assert_eq!(charge_from_distance_in(&a, &[], 8.0, crate::acts::EPOCH_73_V36), 8.0);
        assert_eq!(charge_from_distance_in(&[], &b, f64::INFINITY, crate::acts::EPOCH_73_V36), f64::INFINITY);
        // Joined / multi-model unit measures from the closest living base.
        let joined = [base(0.0, 0.0, 0.0), base(3.0, 0.0, 0.0)];
        let close_gap = contact_gap_in(&[base(3.0, 0.0, 0.0)], &b, None).0;
        assert!((charge_from_distance_in(&joined, &b, 8.0, crate::acts::EPOCH_73_V36) - close_gap).abs() < 1e-9);
    }
}
