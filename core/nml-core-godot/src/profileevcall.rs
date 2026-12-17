//! The AI estimate's save and Versatile math as `NmlCore` doors (`combat::block_chance`, `block_chance_from`,
//! `versatile_best_mode`) and one weapon profile's expected wounds (`profile_ev::estimate_profile_ev`): AiEv
//! forwards here, so the AI's estimates and the core read one answer.
use godot::prelude::*;

use crate::NmlCore;

#[godot_api(secondary)]
impl NmlCore {
    /// One save die's block chance at Defense + AP, Bane re-rolling unmodified sixes once (`combat::block_chance`).
    #[func]
    fn ai_block_chance(&self, defense: i64, ap: i64, bane: bool) -> f64 {
        nml_core::combat::block_chance(defense, ap, bane)
    }

    /// The widened Bane window from `from` up (`combat::block_chance_from`); `from >= 6` is `ai_block_chance`.
    #[func]
    fn ai_block_chance_from(&self, defense: i64, ap: i64, bane: bool, from: i64) -> f64 {
        nml_core::combat::block_chance_from(defense, ap, bane, from)
    }

    /// The Versatile Attack mode worth more wounds (`combat::versatile_best_mode`) as `{"hit_mod", "ap"}`.
    #[func]
    fn ai_versatile_best_mode(&self, hit_target: i64, defense: i64, ap: i64, bane: bool) -> VarDictionary {
        let (hit_mod, ap_bonus) = nml_core::combat::versatile_best_mode(hit_target, defense, ap, bane);
        let mut d = VarDictionary::new();
        d.set("hit_mod", hit_mod);
        d.set("ap", ap_bonus);
        d
    }

    /// The expected wounds one weapon `profile` deals to `def_ctx` when `att` attacks from `dist_in` inches
    /// (`charging` on a melee charge) at `rules_epoch` (`profile_ev::estimate_profile_ev`). The three
    /// dictionaries are the table's `AiShooting` profile and two `AiEv.ctx_for` contexts.
    #[func]
    fn ai_profile_ev(&self, profile: VarDictionary, att: VarDictionary, def_ctx: VarDictionary, dist_in: f64,
            charging: bool, rules_epoch: i64) -> f64 {
        nml_core::profile_ev::estimate_profile_ev(
            &crate::estimatecall::fields_of(&profile),
            &crate::estimatecall::fields_of(&att),
            &crate::estimatecall::fields_of(&def_ctx),
            dist_in,
            charging,
            u32::try_from(rules_epoch).unwrap_or(0),
        )
    }
}
