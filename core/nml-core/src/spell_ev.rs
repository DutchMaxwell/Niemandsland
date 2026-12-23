//! AI spell-value estimates and boost/pick helpers (`scripts/solo/ai_spell.gd`).
//! Reuses `mods::bridge_flag`, `spell::*` and `combat::*`.

use crate::combat::{
    cond_met, impact_ev, modified_hit_target, profile_ev, ravage_ev, shrouded_reach,
    success_chance, CondApTarget, SHROUD_FLOOR_IN, SHROUD_RANGE_PENALTY_IN,
};
use crate::mods::bridge_flag;
use crate::spell::{self, Facets, COIN_FLIP_P};
use crate::unit::{lacerate_only, CondAp, Ctx, ShootProfile};

/// Profile flags the AI spell estimate prices when a spell grants their rule.
pub const PRICED_GRANT_FACETS: &[&str] =
    &["bane", "shred", "furious", "relentless", "rending", "surge", "indirect"];

/// Weapon profile plus table-dict flags `combat::profile_ev` reads off `Ctx` or defaults.
#[derive(Debug, Clone, Default)]
pub struct EvProfile { pub profile: ShootProfile, pub furious: bool, pub versatile_no_gate: bool, pub explicit_bypass_regen: Option<bool>, pub shred_alias_flag: bool }

/// Spell modifier/grant fields read by `spell_modifier_delta`.
#[derive(Debug, Clone, Default)]
pub struct SpellEffect { pub scope: String, pub hit_mod: Option<i64>, pub def_mod: Option<i64>, pub grants_rule: String }

/// Granted rule name -> priced profile facet, or `""` when unpriced (upgrades, auras, or unmodeled).
pub fn grant_facet(grant: &str) -> &'static str {
    let g = grant.trim();
    if g.ends_with(" Boost") || g.ends_with(" Aura") { return ""; }
    let flag = bridge_flag(g);
    if PRICED_GRANT_FACETS.contains(&flag) { flag } else { "" }
}

/// Expected wounds of a fixed-hit damage spell against `def` (no to-hit roll, no Shielded, no Cover).
pub fn spell_damage_ev(hits: i64, def: &Ctx, facets: &Facets) -> f64 {
    spell::spell_damage_ev(hits, def, facets)
}

/// Attack-side EV (shooting at `dist_in` or melee with `charging`), reusing `combat::*`.
pub fn side_ev(profiles: &[EvProfile], att: &Ctx, def: &Ctx, ranged: bool, dist_in: f64, charging: bool) -> f64 {
    let (mut total, reach_gate, eff_dist) = (0.0, dist_in.ceil(), if ranged { dist_in } else { 0.0 });
    for ep in profiles {
        let p = &ep.profile;
        let reach = if def.ranged_shrouding { shrouded_reach(p.range as f64, SHROUD_RANGE_PENALTY_IN, SHROUD_FLOOR_IN) } else { p.range as f64 };
        if (ranged && (p.range <= 0 || reach < reach_gate)) || (!ranged && p.range > 0) { continue; }
        let att_p = Ctx { furious: att.furious || ep.furious, versatile_no_gate: att.versatile_no_gate || ep.versatile_no_gate, ..*att };
        let mut prof = p.clone();
        let bane_ok = prof.bane && (prof.bane_condition.is_empty()
            || cond_met(&CondAp { condition: prof.bane_condition.clone(), threshold: prof.bane_threshold, ..Default::default() },
                &CondApTarget::of(def, prof.range as f64), false, eff_dist, !ranged));
        prof.bypass_regen = ep.explicit_bypass_regen.unwrap_or_else(|| bane_ok && !(def.playtest_rules && lacerate_only(&prof.rules)));
        total += profile_ev(&prof, prof.attacks, &att_p, def, eff_dist, !ranged && charging);
    }
    if !ranged { total += (if charging { impact_ev(att, &Ctx { parry_dice: 0, ..*def }) } else { 0.0 }) + ravage_ev(att, def); }
    total
}

/// Expected-wounds delta of a spell modifier/grant on one side's attack (`EV(with) - EV(without)`).
pub fn spell_modifier_delta(profiles: &[EvProfile], att: &Ctx, def: &Ctx, effect: &SpellEffect, ranged: bool, dist_in: f64, charging: bool) -> f64 {
    if profiles.is_empty() || (effect.scope == "melee" && ranged) || (effect.scope == "shooting" && !ranged) || (effect.scope == "charging" && !charging) { return 0.0; }
    let (mut att2, mut def2, mut changed) = (*att, *def, false);
    if let Some(hm) = effect.hit_mod { att2.add_hit_mod(hm); changed = true; }
    if let Some(dm) = effect.def_mod { def2.defense = modified_hit_target(def.defense, dm); changed = true; }
    let flag = grant_facet(&effect.grants_rule);
    let mut profiles2;
    let p_after = if !flag.is_empty() {
        changed = true;
        profiles2 = profiles.to_vec();
        for ep in &mut profiles2 { match flag {
            "bane" => ep.profile.bane = true, "furious" => ep.furious = true,
            "shred" => if ep.shred_alias_flag { ep.profile.shred_alias = true; } else { ep.profile.shred = true; },
            "relentless" => ep.profile.relentless = true, "rending" => ep.profile.rending = true,
            "surge" => ep.profile.surge = true, "indirect" => ep.profile.indirect = true, _ => {}
        }}
        profiles2.as_slice()
    } else { profiles };
    if !changed { return 0.0; }
    side_ev(p_after, &att2, &def2, ranged, dist_in, charging) - side_ev(profiles, att, def, ranged, dist_in, charging)
}

/// Official Solo D3+X spell pick cycle (0-based indices), empty when `list_size <= 0`.
pub fn official_pick_order(list_size: i64, d3: i64, caster_x: i64) -> Vec<i64> {
    if list_size <= 0 { return Vec::new(); }
    spell::official_pick_order(list_size as usize, d3, caster_x).into_iter().map(|i| i as i64).collect()
}

/// Boost tokens worth spending on a cast of `effect_value`, with coin-flip floor waiver at `<= COIN_FLIP_P`.
pub fn plan_boost(effect_value: f64, available: i64, inter: i64, base_target: i64, min_gain: f64) -> i64 {
    let mut boost = 0i64;
    while boost < available {
        let p_now = success_chance(spell::cast_target(base_target, boost, inter));
        let p_next = success_chance(spell::cast_target(base_target, boost + 1, inter));
        let floor_now = if p_now <= COIN_FLIP_P { 0.0 } else { min_gain };
        if (p_next - p_now) * effect_value.max(0.0) <= floor_now { break; }
        boost += 1;
    }
    boost
}

/// Value `plan_boost` prices a chosen cast at (`effect_value` if positive, else `UNPRICED_EFFECT_VALUE`).
pub fn boost_value_of(effect_value: f64) -> f64 {
    spell::boost_value_of(effect_value)
}
