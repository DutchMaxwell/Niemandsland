//! The AI estimate's expected wounds of one weapon profile (`AiEv.profile_ev`) over the table's dictionaries.
//!
//! The table hands the profile, the attacker and the defender as plain dictionaries (the `AiShooting` profile
//! and two `AiEv.ctx_for` contexts). This module reads them into the core's `ShootProfile` and `Ctx` and asks
//! [`combat::profile_ev`](crate::combat::profile_ev), the function the engine's own estimate calls. A few
//! estimate stamps that the engine resolves while it builds its contexts are resolved here; each says where.

use serde_json::{Map, Value};

use crate::acts::{rule_on, EPOCH_110_EDITION_361, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::combat::{
    cond_met, conditional_ap_bonus_vs, impact_ev, profile_ev, ravage_ev, shoot_ev, CondApTarget, LONG_RANGE_IN,
    REGENERATION_TARGET, SHROUD_FLOOR_IN, SHROUD_RANGE_PENALTY_IN,
};
use crate::estimate::{gd_float, lacerate_only, Fields};
use crate::unit::{CondAp, Ctx, ShootProfile};

fn num(f: &Fields, key: &str, default: f64) -> f64 {
    f.get(key).map_or(default, gd_float)
}

fn int(f: &Fields, key: &str, default: i64) -> i64 {
    f.get(key).map_or(default, |v| gd_float(v) as i64)
}

fn flag(f: &Fields, key: &str) -> bool {
    f.bool_value(key, false)
}

fn fields(m: &Map<String, Value>) -> Fields {
    Fields(m.iter().map(|(k, v)| (k.clone(), v.clone())).collect())
}

/// One `cond_ap` entry as `NmlCore.combat_cond_ap_stamp` writes it; an absent key reads the core's default.
fn cond_ap_of(m: &Map<String, Value>) -> CondAp {
    let f = fields(m);
    CondAp {
        ap_bonus: int(&f, "ap_bonus", 0),
        charge_only: flag(&f, "charge_only"),
        gate: f.string("gate", ""),
        over_in: num(&f, "over_in", 0.0),
        charge_over_in: num(&f, "charge_over_in", 0.0),
        within_in: num(&f, "within_in", 0.0),
        condition: f.string("condition", ""),
        threshold: int(&f, "threshold", 0),
        ..Default::default()
    }
}

/// The attacker's context (`AiEv.ctx_for` of the striking unit, with the bearer's spell net `spell_hit_mod`).
fn attacker(att: &Fields, profile: &Fields, rules_epoch: u32) -> Ctx {
    Ctx {
        quality: int(att, "quality", 4),
        models: int(att, "models", 1),
        fatigued: flag(att, "fatigued"),
        // `AiEv.profile_ev` reads Furious off the weapon or the unit; the engine stamps only the unit.
        furious: flag(att, "furious") || flag(profile, "furious"),
        held: att.bool_value("held", true),
        artillery: flag(att, "artillery"),
        artillery_shooter_needs_hold: flag(att, "artillery_shooter_needs_hold"),
        artillery_shooter_over_in: num(att, "artillery_shooter_over_in", 0.0),
        hit_mod: int(att, "spell_hit_mod", 0),
        // Versatile Expert's no-gate switch is a profile stamp on the table, a context flag in the engine.
        versatile_no_gate: flag(profile, "versatile_no_gate"),
        rules_epoch,
        v36_rules: rule_on(rules_epoch, EPOCH_73_V36),
        ..Default::default()
    }
}

/// The defender's context. `held` is the table's per-unit no-move stamp; the engine reads the same fact as
/// "moved this round", so a unit that did not hold counts as moved in round 1.
fn defender(def: &Fields, dist_in: f64, melee: bool, charging: bool, rules_epoch: u32) -> Ctx {
    let moved = if def.bool_value("held", true) { 0 } else { 1 };
    // Known difference kept: from `EPOCH_110_EDITION_361` the engine opens Guarded while the unit has not moved
    // this round; the table's estimate still reads the attack's gap against the gate (over 9" on a shot, the
    // charge gap over `guarded_charge_over_in`). The activation-move stamp is set so the engine reads the same.
    let guard_gate = if melee { num(def, "guarded_charge_over_in", 0.0) } else { LONG_RANGE_IN };
    let act_moved = if rule_on(rules_epoch, EPOCH_110_EDITION_361) {
        if dist_in > guard_gate { 0 } else { 1 }
    } else {
        moved
    };
    // Fortified's rules 3.6 gate (`fortified_over_in`: 0 = always, X = over X" on a shot or a charge), which the
    // engine resolves into `fortified` while it builds the defender's context.
    let fort_over = num(def, "fortified_over_in", -1.0);
    let fortified = flag(def, "fortified")
        || (fort_over >= 0.0 && (fort_over == 0.0 || (dist_in > fort_over && (!melee || charging))));
    Ctx {
        defense: int(def, "defense", 4),
        tough: int(def, "tough", 1),
        models: int(def, "models", 1).max(1),
        evasive: flag(def, "evasive"),
        melee_evasion: flag(def, "melee_evasion"),
        stealth: flag(def, "stealth"),
        shielded: flag(def, "shielded"),
        in_cover: flag(def, "in_cover"),
        guarded: flag(def, "guarded"),
        guarded_charge_over_in: num(def, "guarded_charge_over_in", 0.0),
        fortified,
        regeneration: flag(def, "regeneration"),
        regen_target: int(def, "regen_target", REGENERATION_TARGET),
        artillery: flag(def, "artillery"),
        artillery_target_over_in: num(def, "artillery_target_over_in", 0.0),
        artillery_target_most_models: flag(def, "artillery_target_most_models"),
        artillery_target_hit_penalty_v36: Some(int(def, "artillery_target_hit_penalty_v36", 1)),
        aircraft_hit_penalty: int(def, "aircraft_hit_penalty", 0),
        parry_dice: int(def, "parry_dice", 0),
        parry_carrier_dice: int(def, "parry_carrier_dice", 0),
        above_half_strength: flag(def, "above_half_strength"),
        shaken_or_fatigued: flag(def, "shaken_or_fatigued"),
        near_terrain: flag(def, "near_terrain"),
        round: 1,
        moved_round: moved,
        act_moved_round: act_moved,
        // The table's estimate always folds the to-hit and Defense modifiers as one sum (D21).
        modifier_sum: true,
        v36_rules: rule_on(rules_epoch, EPOCH_73_V36),
        playtest_rules: rule_on(rules_epoch, EPOCH_72_PLAYTEST_RULES),
        rules_epoch,
        ..Default::default()
    }
}

/// The conditional-AP entries, each resolved against this attack. Known difference kept: the engine's estimate
/// checks them as if never charging and never at the closest target; the table's estimate passes the real
/// charge and the caller's `attacker_closest` stamp. Each open entry goes on as an unconditional bonus of the
/// same size, so `combat::profile_ev` adds exactly what the table's check grants.
fn cond_ap_resolved(profile: &Fields, def_fields: &Fields, def: &Ctx, dist_in: f64, charging: bool) -> Vec<CondAp> {
    let Some(Value::Array(a)) = profile.get("cond_ap") else { return Vec::new() };
    let range = int(profile, "range", 0);
    let target = CondApTarget { attacker_closest: flag(def_fields, "attacker_closest"), ..CondApTarget::of(def, range as f64) };
    a.iter()
        .filter_map(Value::as_object)
        .map(|m| conditional_ap_bonus_vs(&cond_ap_of(m), &target, charging, dist_in, range <= 0))
        .filter(|bonus| *bonus > 0)
        .map(|ap_bonus| CondAp { ap_bonus, condition: "always".to_string(), ..Default::default() })
        .collect()
}

/// The weapon profile. `def` is the defender's context, read for Bane's target condition; `cond_ap` the
/// resolved conditional-AP entries.
fn weapon(profile: &Fields, def: &Ctx, dist_in: f64, rules_epoch: u32, cond_ap: Vec<CondAp>) -> ShootProfile {
    let range = int(profile, "range", 0);
    let melee = range <= 0;
    let shred = flag(profile, "shred");
    let shred_alias = shred && flag(profile, "shred_alias");
    let shred_aura = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && flag(profile, "shred_aura");
    let bane = flag(profile, "bane");
    let (bane_condition, bane_threshold) = match profile.get("bane_condition") {
        Some(Value::Object(m)) => {
            let f = fields(m);
            (f.string("condition", ""), int(&f, "threshold", 0))
        }
        _ => (String::new(), 0),
    };
    // `AiEv.profile_ev`: without an explicit stamp, Bane cuts Regeneration when its window is open and the
    // weapon is not Lacerate-only. The engine stamps this flag when it builds the profile.
    let bypass_regen = if profile.has("bypass_regen") {
        flag(profile, "bypass_regen")
    } else {
        let open = bane_condition.is_empty()
            || cond_met(
                &CondAp { condition: bane_condition.clone(), threshold: bane_threshold, ..Default::default() },
                &CondApTarget::of(def, range as f64),
                false,
                dist_in,
                melee,
            );
        bane && open && !lacerate_only(profile, rules_epoch)
    };
    let unstoppable = flag(profile, "unstoppable");
    ShootProfile {
        attacks: int(profile, "attacks", 0).max(0),
        range,
        ap: int(profile, "ap", 0),
        deadly: int(profile, "deadly", 0),
        blast: int(profile, "blast", 0),
        relentless: flag(profile, "relentless"),
        reliable: flag(profile, "reliable"),
        precise: flag(profile, "precise"),
        imprecise: flag(profile, "imprecise"),
        ignores_cover: flag(profile, "ignores_cover"),
        indirect: flag(profile, "indirect"),
        rending: flag(profile, "rending"),
        destructive: flag(profile, "destructive"),
        thrust: flag(profile, "thrust"),
        unstoppable,
        unstoppable_ev: unstoppable,
        bane,
        bane_condition,
        bane_threshold,
        bypass_regen,
        surge: flag(profile, "surge"),
        // The table marks an alias-family Surge with `surge_alias`; the engine names the alias rule.
        surge_alias_rule: if flag(profile, "surge_alias") { "alias".to_string() } else { String::new() },
        surge_own: flag(profile, "surge_own"),
        surge_over_in: num(profile, "surge_over_in", 0.0),
        alias_gate: rule_on(rules_epoch, EPOCH_73_V36),
        // The table marks an alias-family Shred on top of `shred`; the engine keeps the two apart.
        shred: shred && (!shred_alias || shred_aura),
        shred_aura,
        shred_alias,
        on6_ap: int(profile, "on6_ap", 0),
        sergeant_attacks: int(profile, "sergeant_attacks", 0),
        sergeant_ap: int(profile, "sergeant_ap", 0),
        versatile_attack: flag(profile, "versatile_attack"),
        rules: profile.strings("rules"),
        cond_ap,
        ..Default::default()
    }
}

/// One profile's attack as the core reads it: the weapon, its attack count and both contexts.
fn attack_of(profile: &Fields, att: &Fields, def: &Fields, dist_in: f64, charging: bool, rules_epoch: u32)
        -> (ShootProfile, i64, Ctx, Ctx) {
    let melee = int(profile, "range", 0) <= 0;
    let mut a = attacker(att, profile, rules_epoch);
    let d = defender(def, dist_in, melee, charging, rules_epoch);
    let cond_ap = cond_ap_resolved(profile, def, &d, dist_in, charging);
    let p = weapon(profile, &d, dist_in, rules_epoch, cond_ap);
    if p.shred_aura { a.target_closest = flag(def, "attacker_closest"); }
    (p, int(profile, "attacks", 0).max(0), a, d)
}

/// `AiEv.profile_ev`: the expected wounds `profile` deals to the defender `def` when `att` attacks from
/// `dist_in` inches (`charging` only on a melee charge), at the rules epoch `rules_epoch`.
pub fn estimate_profile_ev(
    profile: &Fields,
    att: &Fields,
    def: &Fields,
    dist_in: f64,
    charging: bool,
    rules_epoch: u32,
) -> f64 {
    if int(profile, "attacks", 0) <= 0 {
        return 0.0;
    }
    let (p, attacks, a, d) = attack_of(profile, att, def, dist_in, charging, rules_epoch);
    profile_ev(&p, attacks, &a, &d, dist_in, charging)
}

/// `AiEv.shoot_ev`: every ranged profile that reaches `dist_in` (Ranged Shrouding on the defender shortens
/// the reach) fires; the totals add up. Each profile goes through `combat::shoot_ev` on its own, because the
/// table's estimate reads Furious and Versatile Expert per weapon.
pub fn estimate_shoot_ev(profiles: &[Fields], att: &Fields, def: &Fields, dist_in: f64, rules_epoch: u32) -> f64 {
    let mut total = 0.0;
    for profile in profiles {
        let (p, attacks, a, mut d) = attack_of(profile, att, def, dist_in, false, rules_epoch);
        d.ranged_shrouding = flag(def, "ranged_shrouding");
        d.ranged_shroud_penalty_in = SHROUD_RANGE_PENALTY_IN;
        d.ranged_shroud_floor_in = SHROUD_FLOOR_IN;
        total += shoot_ev(&[p], &[0], &[attacks], &a, &d, dist_in);
    }
    total
}

/// The Impact and Ravage contexts: the attacker's models, ratings and Fatigue, the defender's saves.
fn melee_side(att: &Fields, def: &Fields, rules_epoch: u32) -> (Ctx, Ctx) {
    let a = Ctx {
        models: int(att, "models", 0),
        fatigued: flag(att, "fatigued"),
        impact: int(att, "impact", 0),
        heavy_impact: int(att, "heavy_impact", 0),
        ravage: int(att, "ravage", 0),
        rules_epoch,
        ..Default::default()
    };
    // `brace_models` is the unit's whole Brace cut (`table_unit_facts`: the best X, from `EPOCH_166_BRACE_STACKS` the
    // sum over the living carriers), carried as one carrier with that X so `Ctx::brace_cut` takes it off once.
    let brace = int(def, "brace_models", 0);
    let d = Ctx {
        defense: int(def, "defense", 4),
        shielded: flag(def, "shielded"),
        regeneration: flag(def, "regeneration"),
        regen_target: int(def, "regen_target", REGENERATION_TARGET),
        fatigued: flag(def, "fatigued"),
        brace_models: i64::from(brace > 0),
        brace_impact_per_model: Some(brace),
        counter_models: int(def, "counter_models", 0),
        counter_impact_per_model: Some(1),
        // Known difference kept: the table's estimate never parries Impact hits; the engine's does below
        // `EPOCH_75_TABLE_FIXES`. No Parry dice reach the engine's Impact estimate.
        parry_dice: 0,
        modifier_sum: true,
        v36_rules: rule_on(rules_epoch, EPOCH_73_V36),
        rules_epoch,
        ..Default::default()
    };
    (a, d)
}

/// `AiEv.ravage_ev`: Ravage(X) dice per living bearer model, each 6+ one direct wound, thinned by Regeneration.
pub fn estimate_ravage_ev(att: &Fields, def: &Fields, rules_epoch: u32) -> f64 {
    let (a, d) = melee_side(att, def, rules_epoch);
    ravage_ev(&a, &d)
}

/// `AiEv.impact_ev`: the charge's Impact and Heavy Impact wounds after the defender's Brace (and, below
/// rules 3.6, Counter) cut.
pub fn estimate_impact_ev(att: &Fields, def: &Fields, rules_epoch: u32) -> f64 {
    let (a, d) = melee_side(att, def, rules_epoch);
    impact_ev(&a, &d)
}

/// `AiEv.melee_ev`: every melee profile strikes (from the charge gap `charge_dist_in` on a charge), plus the
/// charge's Impact and every melee turn's Ravage.
pub fn estimate_melee_ev(
    profiles: &[Fields],
    att: &Fields,
    def: &Fields,
    charging: bool,
    charge_dist_in: f64,
    rules_epoch: u32,
) -> f64 {
    let dist_in = if charging { charge_dist_in } else { 0.0 };
    let mut total = 0.0;
    for profile in profiles.iter().filter(|p| int(p, "range", 0) <= 0) {
        total += estimate_profile_ev(profile, att, def, dist_in, charging, rules_epoch);
    }
    if charging {
        total += estimate_impact_ev(att, def, rules_epoch);
    }
    total + estimate_ravage_ev(att, def, rules_epoch)
}
