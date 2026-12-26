//! Marshalling for the AI charge/archetype doors (`NmlCore.ai_charge_score`, `ai_classify`):
//! the table's plain dictionaries back into `Ctx` / `ShootProfile`, then `charge_ev` answers.
use godot::prelude::*;
use nml_core::acts::{rule_on, EPOCH_68_MODIFIER_SUM, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use nml_core::state::Weapon;
use nml_core::unit::{Ctx, ShootProfile};
use crate::NmlCore;
fn flag(d: &VarDictionary, k: &str, default: bool) -> bool { d.get(k).map(|v| crate::plain::flag(&v)).unwrap_or(default) }
fn int(d: &VarDictionary, k: &str, default: i64) -> i64 { d.get(k).map(|v| crate::plain::int(&v)).unwrap_or(default) }
fn num(d: &VarDictionary, k: &str, default: f64) -> f64 { d.get(k).map(|v| crate::plain::num(&v)).unwrap_or(default) }
fn lacerate_only(rules: &[String], rules_epoch: u32) -> bool {
    if rules_epoch < EPOCH_72_PLAYTEST_RULES { return false; }
    let mut lacerate = false;
    for r in rules {
        let s = r.trim();
        if s.starts_with("Bane") { return false; }
        lacerate |= s.starts_with("Lacerate");
    }
    lacerate
}
fn ctx_of(d: &VarDictionary, rules_epoch: u32) -> Ctx {
    let held = flag(d, "held", true);
    let brace = int(d, "brace_models", 0);
    Ctx {
        quality: int(d, "quality", 4), defense: int(d, "defense", 4), tough: int(d, "tough", 1),
        models: int(d, "models", 1), morale_bonus: int(d, "morale_bonus", 0),
        valiant_bonus: int(d, "valiant_bonus", 0), fearless: flag(d, "fearless", false),
        furious: flag(d, "furious", false), impact: int(d, "impact", 0),
        heavy_impact: int(d, "heavy_impact", 0), ravage: int(d, "ravage", 0),
        brace_models: if brace > 0 { 1 } else { 0 }, brace_impact_per_model: Some(brace),
        counter_models: int(d, "counter_models", 0), counter_impact_per_model: Some(1),
        regeneration: flag(d, "regeneration", false), regen_target: int(d, "regen_target", 5),
        regen_target_spell: int(d, "regen_target", 5), guarded: flag(d, "guarded", false),
        guarded_charge_over_in: num(d, "guarded_charge_over_in", 0.0),
        fortified: flag(d, "fortified", false), shielded: flag(d, "shielded", false),
        in_cover: flag(d, "in_cover", false), stealth: flag(d, "stealth", false),
        evasive: flag(d, "evasive", false), melee_evasion: flag(d, "melee_evasion", false),
        above_half_strength: flag(d, "above_half_strength", false),
        shaken_or_fatigued: flag(d, "shaken_or_fatigued", false),
        near_terrain: flag(d, "near_terrain", false), target_closest: flag(d, "attacker_closest", false),
        aircraft_hit_penalty: int(d, "aircraft_hit_penalty", 0), artillery: flag(d, "artillery", false),
        artillery_shooter_over_in: num(d, "artillery_shooter_over_in", 0.0),
        artillery_shooter_needs_hold: flag(d, "artillery_shooter_needs_hold", false),
        artillery_target_over_in: num(d, "artillery_target_over_in", 0.0),
        artillery_target_most_models: flag(d, "artillery_target_most_models", false),
        artillery_target_hit_penalty_v36: d.get("artillery_target_hit_penalty_v36").map(|v| crate::plain::int(&v)),
        held, moved_round: if held { -1 } else { 0 }, round: 0, act_moved_round: 0,
        hit_mod: int(d, "spell_hit_mod", 0), parry_dice: int(d, "parry_dice", 0),
        parry_carrier_dice: int(d, "parry_carrier_dice", 0), fatigued: flag(d, "fatigued", false),
        versatile_no_gate: flag(d, "versatile_no_gate", false),
        rules_epoch, v36_rules: rule_on(rules_epoch, EPOCH_73_V36),
        modifier_sum: rule_on(rules_epoch, EPOCH_68_MODIFIER_SUM),
        playtest_rules: rule_on(rules_epoch, EPOCH_72_PLAYTEST_RULES), ..Ctx::default()
    }
}
fn profile_of(d: &VarDictionary, rules_epoch: u32) -> (ShootProfile, bool, bool) {
    let rules: Vec<String> = d.get("rules").map(|v| crate::plain::any_array(&v)).unwrap_or_default()
        .iter_shared().map(|r| crate::plain::text(&r)).collect();
    let bane = flag(d, "bane", false);
    let bypass_regen = d.get("bypass_regen").map(|v| crate::plain::flag(&v))
        .unwrap_or_else(|| bane && !lacerate_only(&rules, rules_epoch));
    let surge_alias = flag(d, "surge_alias", false);
    let shred = flag(d, "shred", false);
    let shred_alias = flag(d, "shred_alias", false);
    let unstoppable = flag(d, "unstoppable", false);
    let bc = d.get("bane_condition").and_then(|v| v.try_to::<VarDictionary>().ok());
    let bane_condition = bc.as_ref().and_then(|b| b.get("condition").map(|v| crate::plain::text(&v))).unwrap_or_default();
    let bane_threshold = bc.as_ref().and_then(|b| b.get("threshold").map(|v| crate::plain::int(&v))).unwrap_or(0);
    let cond_ap = d.get("cond_ap").map(|v| crate::plain::any_array(&v)).unwrap_or_default()
        .iter_shared().filter_map(|v| v.try_to::<VarDictionary>().ok()).map(|c| crate::cond_ap_of(&c)).collect();
    let p = ShootProfile {
        name: d.get("name").map(|v| crate::plain::text(&v)).unwrap_or_default(),
        attacks: int(d, "attacks", 0), count: int(d, "count", 1), range: int(d, "range", 0),
        printed_range: int(d, "printed_range", 0), ap: int(d, "ap", 0), deadly: int(d, "deadly", 0),
        blast: int(d, "blast", 0), relentless: flag(d, "relentless", false),
        reliable: flag(d, "reliable", false), precise: flag(d, "precise", false),
        imprecise: flag(d, "imprecise", false), surge: flag(d, "surge", false),
        surge_alias_rule: if surge_alias { "alias".to_string() } else { String::new() },
        surge_own: flag(d, "surge_own", false),
        alias_gate: rule_on(rules_epoch, EPOCH_73_V36), surge_over_in: num(d, "surge_over_in", 0.0),
        rending: flag(d, "rending", false), bane, bypass_regen, thrust: flag(d, "thrust", false),
        unstoppable, unstoppable_ev: unstoppable, counter: flag(d, "counter", false),
        destructive: flag(d, "destructive", false), shred: shred && !shred_alias,
        shred_alias: shred && shred_alias, indirect: flag(d, "indirect", false),
        ignores_cover: flag(d, "ignores_cover", false), rules,
        versatile_attack: flag(d, "versatile_attack", false), on6_ap: int(d, "on6_ap", 0),
        sergeant_attacks: int(d, "sergeant_attacks", 0), sergeant_ap: int(d, "sergeant_ap", 0),
        cond_ap, bane_condition, bane_threshold, ..ShootProfile::default()
    };
    (p, flag(d, "furious", false), flag(d, "versatile_no_gate", false))
}
fn profiles_of(a: &Variant, rules_epoch: u32) -> (Vec<ShootProfile>, Vec<i64>, bool, bool) {
    let (mut profiles, mut attacks, mut furious, mut versatile_no_gate) = (Vec::new(), Vec::new(), false, false);
    for v in crate::plain::any_array(a).iter_shared() {
        let Ok(d) = v.try_to::<VarDictionary>() else { continue };
        let (p, f, vng) = profile_of(&d, rules_epoch);
        attacks.push(p.attacks);
        profiles.push(p);
        furious |= f;
        versatile_no_gate |= vng;
    }
    (profiles, attacks, furious, versatile_no_gate)
}
fn fortified_at(static_fort: bool, fort_over: f64, dist_in: f64, melee: bool, charging: bool) -> bool {
    static_fort || (fort_over >= 0.0 && (fort_over == 0.0 || (dist_in > fort_over && (!melee || charging))))
}

#[godot_api(secondary)]
impl NmlCore {
    /// `AiEv.charge_score`: expected wounds dealt (Counter strike-first thins the attackers) minus
    /// the risk-weighted strike-back, all through `charge_ev::charge_score`.
    #[func]
    fn ai_charge_score(&self, our_profiles: Variant, us: VarDictionary, their_profiles: Variant,
        them: VarDictionary, charge_dist_in: f64, rules_epoch: i64) -> f64 {
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        let (our_p, our_a, our_furious, our_vng) = profiles_of(&our_profiles, epoch);
        let (their_p, their_a, their_furious, their_vng) = profiles_of(&their_profiles, epoch);
        let mut us_att = ctx_of(&us, epoch);
        us_att.furious |= our_furious;
        us_att.versatile_no_gate = our_vng;
        let mut them_att = ctx_of(&them, epoch);
        them_att.furious |= their_furious;
        them_att.versatile_no_gate = their_vng;
        let (mut us_def, mut them_def) = (us_att, them_att);
        us_def.fortified = fortified_at(us_att.fortified, num(&us, "fortified_over_in", -1.0), 0.0, true, false);
        us_def.act_moved_round = 0;
        them_def.fortified = fortified_at(them_att.fortified, num(&them, "fortified_over_in", -1.0),
            charge_dist_in, true, true);
        let gate = them_def.guarded_charge_over_in;
        them_def.act_moved_round = if gate > 0.0 && charge_dist_in > gate { -1 } else { 0 };
        them_def.round = 0;
        let counter_strikes_first = flag(&them, "counter_strikes_first", false);
        nml_core::charge_ev::charge_score(&our_p, &our_a, &us_def, &their_p, &their_a, &them_def,
            charge_dist_in, epoch, counter_strikes_first)
    }
    /// `AiEv.classify`: MELEE / SHOOTING / HYBRID from the neutral-defender expected wounds.
    #[func]
    fn ai_classify(&self, weapons: Variant, unit_ctx: VarDictionary, rules_epoch: i64) -> i64 {
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        let weapons: Vec<Weapon> = crate::plain::any_array(&weapons).iter_shared()
            .map(|w| crate::weapon_of(&w).0).collect();
        nml_core::charge_ev::classify(&weapons, &ctx_of(&unit_ctx, epoch), epoch)
    }
}
