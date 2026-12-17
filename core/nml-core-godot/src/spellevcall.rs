//! Secondary `NmlCore` doors for `nml_core::spell_ev` (`scripts/solo/ai_spell.gd`).

use godot::prelude::*;
use nml_core::acts::{rule_on, EPOCH_72_PLAYTEST_RULES};
use nml_core::combat::REGENERATION_TARGET;
use nml_core::spell::CAST_BASE_TARGET;
use nml_core::{spell_ev, unit::Ctx};

use crate::{plain, spellcall, NmlCore};

fn damage_defender_of(d: &VarDictionary, rules_epoch: u32) -> Ctx {
    let int = |k: &str, def: i64| d.get(k).filter(|v| !v.is_nil()).map_or(def, |v| plain::int(&v));
    let flag = |k: &str| d.get(k).is_some_and(|v| plain::flag(&v));
    let regen_target = int("regen_target", REGENERATION_TARGET);
    Ctx {
        models: int("models", 1), defense: int("defense", 4), tough: int("tough", 1),
        above_half_strength: flag("above_half_strength"),
        shaken_or_fatigued: flag("shaken_or_fatigued"),
        regeneration: flag("regeneration"),
        regen_target, regen_target_spell: int("regen_target_spell", regen_target),
        playtest_rules: rule_on(rules_epoch, EPOCH_72_PLAYTEST_RULES),
        ..Default::default()
    }
}

#[godot_api(secondary)]
impl NmlCore {
    #[func]
    fn spell_ev_grant_facet(&self, grant: GString) -> GString {
        GString::from(spell_ev::grant_facet(&grant.to_string()))
    }

    #[func]
    fn spell_ev_damage(&self, hits: i64, def_ctx: VarDictionary, facets: VarDictionary, epoch: i64) -> f64 {
        let def = damage_defender_of(&def_ctx, u32::try_from(epoch).unwrap_or(0));
        spell_ev::spell_damage_ev(hits, &def, &spellcall::facets_of(&facets))
    }

    #[func]
    fn spell_ev_official_pick_order(&self, list_size: i64, d3: i64, caster_x: i64) -> VarArray {
        let mut out = VarArray::new();
        for idx in spell_ev::official_pick_order(list_size, d3, caster_x) { out.push(idx); }
        out
    }

    #[func]
    fn spell_ev_plan_boost(&self, value: f64, avail: i64, inter: i64, base: Variant, min_gain: f64) -> i64 {
        let target = if base.is_nil() { CAST_BASE_TARGET } else { plain::int(&base) };
        spell_ev::plan_boost(value, avail, inter, target, min_gain)
    }

    #[func]
    fn spell_ev_boost_value_of(&self, effect_value: f64) -> f64 {
        spell_ev::boost_value_of(effect_value)
    }
}
