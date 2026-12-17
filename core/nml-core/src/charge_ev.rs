//! `AiEv.charge_score` / `AiEv.classify` (scripts/solo/ai_ev.gd) as a core twin: the charge
//! tie-break score and the real game's archetype metric, reusing `combat::melee_ev` / `profile_ev`.
use crate::acts::{rule_on, EPOCH_73_V36};
use crate::combat::{charge_gate_in, melee_ev, profile_ev, SIX_P};
use crate::state::Weapon;
use crate::unit::{table_profiles, Ctx, ShootProfile, TableList};
pub const MELEE: i64 = 0;
pub const SHOOTING: i64 = 1;
pub const HYBRID: i64 = 2;
/// `AiEv.charge_score` ai_ev.gd:903 — expected wounds we deal (Furious/Thrust/Impact,
/// thinned by a striking-first Counter) minus the risk-weighted strike-back.
#[allow(clippy::too_many_arguments)]
pub fn charge_score(ours: &[ShootProfile], our_attacks: &[i64], us: &Ctx, theirs: &[ShootProfile],
    their_attacks: &[i64], them: &Ctx, charge_from_in: f64, rules_epoch: u32,
    counter_strikes_first: bool) -> f64 {
    let mut dealt = melee_ev(ours, our_attacks, us, them, true, charge_from_in);
    let mut counter_first = 0.0f64;
    if rules_epoch < EPOCH_73_V36 || counter_strikes_first {
        for (k, p) in theirs.iter().enumerate() {
            if p.range <= 0 && p.counter {
                counter_first += profile_ev(p, their_attacks[k], them, us, 0.0, false);
            }
        }
    }
    let pool = (us.models as f64 * us.tough.max(1) as f64).max(1.0);
    dealt *= (1.0 - counter_first / pool).clamp(0.0, 1.0);
    let taken = melee_ev(theirs, their_attacks, them, us, false, 0.0);
    let mut risk_weight = if us.fearless { 0.5 } else { 1.0 };
    let mut morale_bonus = us.morale_bonus;
    if rules_epoch >= EPOCH_73_V36 && charge_from_in >= 0.0
        && charge_from_in <= charge_gate_in(rules_epoch) {
        morale_bonus -= us.valiant_bonus.min(morale_bonus);
    }
    risk_weight *= (1.0 - morale_bonus as f64 * SIX_P).max(0.0);
    dealt - taken * risk_weight
}
/// `AiEv.classify` ai_ev.gd:946 — MELEE with no ranged profile, SHOOTING with no melee
/// profile or when the neutral-defender melee total does not beat the ranged total, else HYBRID.
pub fn classify(weapons: &[Weapon], unit_ctx: &Ctx, rules_epoch: u32) -> i64 {
    let ranged = table_profiles(weapons, TableList::Ranged { dist_in: 0.0 }, rules_epoch);
    let melee = table_profiles(weapons, TableList::Melee, rules_epoch);
    if ranged.is_empty() { return MELEE; }
    if melee.is_empty() { return SHOOTING; }
    let neutral = Ctx {
        defense: 4, tough: 1, models: 5, rules_epoch,
        v36_rules: rule_on(rules_epoch, EPOCH_73_V36),
        modifier_sum: rule_on(rules_epoch, crate::acts::EPOCH_68_MODIFIER_SUM),
        playtest_rules: rule_on(rules_epoch, crate::acts::EPOCH_72_PLAYTEST_RULES),
        regen_target: 5, regen_target_spell: 5, ..Ctx::default()
    };
    let ranged_total: f64 = ranged.iter()
        .map(|(_, p)| profile_ev(p, p.attacks, unit_ctx, &neutral, p.range as f64, false)).sum();
    let melee_profiles: Vec<ShootProfile> = melee.into_iter().map(|(_, p)| p).collect();
    let melee_attacks: Vec<i64> = melee_profiles.iter().map(|p| p.attacks).collect();
    let melee_total = melee_ev(&melee_profiles, &melee_attacks, unit_ctx, &neutral, true, 0.0);
    if melee_total > ranged_total { HYBRID } else { SHOOTING }
}
