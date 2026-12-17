//! AI spell-value estimates and boost/pick helpers (`scripts/solo/ai_spell.gd`).
//! Reuses `mods::bridge_flag`, `spell::*` and `combat::success_chance`.

use crate::combat::success_chance;
use crate::mods::bridge_flag;
use crate::spell::{self, Facets, COIN_FLIP_P};
use crate::unit::Ctx;

/// Profile flags the AI spell estimate prices when a spell grants their rule.
pub const PRICED_GRANT_FACETS: &[&str] =
    &["bane", "shred", "furious", "relentless", "rending", "surge", "indirect"];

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
