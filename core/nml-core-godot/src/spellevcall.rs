//! Secondary `NmlCore` doors for `nml_core::spell_ev` (`scripts/solo/ai_spell.gd`).

use godot::prelude::*;
use nml_core::acts::{rule_on, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use nml_core::combat::{LONG_RANGE_IN, REGENERATION_TARGET, SHROUD_FLOOR_IN, SHROUD_RANGE_PENALTY_IN};
use nml_core::spell::CAST_BASE_TARGET;
use nml_core::spell_ev::{self, EvProfile, SpellEffect};
use nml_core::unit::{CondAp, Ctx, ShootProfile};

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

fn di(d: &VarDictionary, k: &str, def: i64) -> i64 { d.get(k).filter(|v| !v.is_nil()).map_or(def, |v| plain::int(&v)) }
fn dn(d: &VarDictionary, k: &str, def: f64) -> f64 { d.get(k).filter(|v| !v.is_nil()).map_or(def, |v| plain::num(&v)) }
fn db(d: &VarDictionary, k: &str) -> bool { d.get(k).is_some_and(|v| plain::flag(&v)) }
fn dt(d: &VarDictionary, k: &str) -> String { d.get(k).map(|v| plain::text(&v)).unwrap_or_default() }

fn ev_att_of(d: &VarDictionary, ep: u32) -> Ctx {
    Ctx {
        quality: di(d, "quality", 4), models: di(d, "models", 0), hit_mod: di(d, "spell_hit_mod", 0),
        fatigued: db(d, "fatigued"), furious: db(d, "furious"), artillery: db(d, "artillery"),
        held: d.get("held").filter(|v| !v.is_nil()).is_none_or(|v| plain::flag(&v)),
        artillery_shooter_needs_hold: db(d, "artillery_shooter_needs_hold"),
        artillery_shooter_over_in: dn(d, "artillery_shooter_over_in", 0.0),
        impact: di(d, "impact", 0), heavy_impact: di(d, "heavy_impact", 0), ravage: di(d, "ravage", 0),
        rules_epoch: ep, v36_rules: rule_on(ep, EPOCH_73_V36), playtest_rules: rule_on(ep, EPOCH_72_PLAYTEST_RULES),
        modifier_sum: true, ..Default::default()
    }
}

fn ev_def_of(d: &VarDictionary, ranged: bool, dist_in: f64, charging: bool, ep: u32) -> Ctx {
    let (eff, g_ch, bm) = (if ranged { dist_in } else { 0.0 }, dn(d, "guarded_charge_over_in", 0.0), di(d, "brace_models", 0));
    let g_gate = if ranged { LONG_RANGE_IN } else { g_ch };
    let guard_ok = db(d, "guarded") && g_gate > 0.0 && eff > g_gate;
    let f_over = dn(d, "fortified_over_in", -1.0);
    let fortified = db(d, "fortified") || (f_over >= 0.0 && (f_over == 0.0 || (eff > f_over && (ranged || charging))));
    let held = d.get("held").filter(|v| !v.is_nil()).is_none_or(|v| plain::flag(&v));
    Ctx {
        models: di(d, "models", 1).max(1), shielded: db(d, "shielded"), in_cover: db(d, "in_cover"),
        evasive: db(d, "evasive"), melee_evasion: db(d, "melee_evasion"), stealth: db(d, "stealth"),
        ranged_shrouding: db(d, "ranged_shrouding"), ranged_shroud_penalty_in: SHROUD_RANGE_PENALTY_IN,
        ranged_shroud_floor_in: SHROUD_FLOOR_IN, artillery: db(d, "artillery"),
        artillery_target_over_in: dn(d, "artillery_target_over_in", 0.0),
        artillery_target_most_models: db(d, "artillery_target_most_models"),
        artillery_target_hit_penalty_v36: Some(di(d, "artillery_target_hit_penalty_v36", 1)),
        moved_round: if held { -1 } else { 0 }, act_moved_round: if guard_ok { -1 } else { 0 },
        aircraft_hit_penalty: di(d, "aircraft_hit_penalty", 0), guarded: guard_ok, guarded_charge_over_in: g_ch, fortified,
        near_terrain: db(d, "near_terrain"), parry_dice: di(d, "parry_dice", 0),
        parry_carrier_dice: di(d, "parry_carrier_dice", 0), fatigued: db(d, "fatigued"),
        brace_models: i64::from(bm > 0), brace_impact_per_model: (bm > 0).then_some(bm), counter_models: di(d, "counter_models", 0),
        rules_epoch: ep, v36_rules: rule_on(ep, EPOCH_73_V36), modifier_sum: true, ..damage_defender_of(d, ep)
    }
}

fn ev_profiles_of(arr: &VarArray, ranged: bool, dist_in: f64, charging: bool, closest: bool, ep: u32) -> Vec<EvProfile> {
    let eff = if ranged { dist_in } else { 0.0 };
    arr.iter_shared().filter_map(|v| v.try_to::<VarDictionary>().ok()).map(|d| {
        let mut cond_ap = Vec::new();
        for cv in d.get("cond_ap").map(|v| plain::any_array(&v)).unwrap_or_default().iter_shared() {
            let Ok(cd) = cv.try_to::<VarDictionary>() else { continue; };
            let mut c = CondAp { ap_bonus: di(&cd, "ap_bonus", 0), charge_only: db(&cd, "charge_only"), gate: dt(&cd, "gate"),
                over_in: dn(&cd, "over_in", 0.0), charge_over_in: dn(&cd, "charge_over_in", 0.0),
                within_in: dn(&cd, "within_in", 0.0), condition: dt(&cd, "condition"), threshold: di(&cd, "threshold", 0), ..Default::default() };
            if charging {
                c.charge_only = false;
                if c.gate == "ranged_over_or_charge" || c.gate == "hold_or_charge" { c.gate.clear(); }
                if c.condition == "on_charge" { if c.charge_over_in <= 0.0 || eff > c.charge_over_in { c.condition = "always".into(); } else { continue; } }
            }
            if c.condition == "closest" { if closest && (ranged || charging) { c.condition = "always".into(); } else { continue; } }
            cond_ap.push(c);
        }
        let bc = d.get("bane_condition").and_then(|v| v.try_to::<VarDictionary>().ok());
        let (sh_al, sh_in) = (db(&d, "shred_alias"), db(&d, "shred"));
        EvProfile {
            profile: ShootProfile {
                attacks: di(&d, "attacks", 0), range: di(&d, "range", 0), ap: di(&d, "ap", 0), deadly: di(&d, "deadly", 0), blast: di(&d, "blast", 0),
                relentless: db(&d, "relentless"), reliable: db(&d, "reliable"), indirect: db(&d, "indirect"), ignores_cover: db(&d, "ignores_cover"),
                precise: db(&d, "precise"), imprecise: db(&d, "imprecise"), surge: db(&d, "surge"),
                surge_alias_rule: if db(&d, "surge_alias") { "alias".into() } else { String::new() }, surge_over_in: dn(&d, "surge_over_in", 0.0),
                alias_gate: rule_on(ep, EPOCH_73_V36), rending: db(&d, "rending"), destructive: db(&d, "destructive"), on6_ap: di(&d, "on6_ap", 0),
                bane: db(&d, "bane"), bane_condition: bc.as_ref().map(|b| dt(b, "condition")).unwrap_or_default(),
                bane_threshold: bc.as_ref().map_or(0, |b| di(b, "threshold", 0)), thrust: db(&d, "thrust"), unstoppable_ev: db(&d, "unstoppable"),
                versatile_attack: db(&d, "versatile_attack"), shred: sh_in && !sh_al, shred_alias: sh_in && sh_al,
                sergeant_attacks: di(&d, "sergeant_attacks", 0), sergeant_ap: if di(&d, "sergeant_ap_attacks", 0) > 0 { di(&d, "sergeant_ap", 0) } else { 0 },
                rules: d.get("rules").map(|v| plain::any_array(&v).iter_shared().map(|x| x.to_string()).collect()).unwrap_or_default(), cond_ap, ..Default::default()
            },
            furious: db(&d, "furious"), versatile_no_gate: db(&d, "versatile_no_gate"),
            explicit_bypass_regen: d.get("bypass_regen").filter(|v| !v.is_nil()).map(|v| plain::flag(&v)), shred_alias_flag: sh_al,
        }
    }).collect()
}

fn effect_of(d: &VarDictionary) -> SpellEffect {
    let m = d.get("modifier").and_then(|v| v.try_to::<VarDictionary>().ok());
    SpellEffect {
        scope: dt(d, "scope"), grants_rule: dt(d, "grants_rule"),
        hit_mod: m.as_ref().and_then(|md| md.get("hit_mod")).filter(|v| !v.is_nil()).map(|v| plain::int(&v)),
        def_mod: m.as_ref().and_then(|md| md.get("def_mod")).filter(|v| !v.is_nil()).map(|v| plain::int(&v)),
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
    #[allow(clippy::too_many_arguments)] // mirrors AiSpell.spell_modifier_delta signature + rules_epoch
    fn spell_ev_modifier_delta(&self, profiles: VarArray, att: VarDictionary, def_ctx: VarDictionary, effect: VarDictionary, ranged: bool, dist_in: f64, charging: bool, epoch: i64) -> f64 {
        let ep = u32::try_from(epoch).unwrap_or(0);
        let ps = ev_profiles_of(&profiles, ranged, dist_in, charging, db(&def_ctx, "attacker_closest"), ep);
        spell_ev::spell_modifier_delta(&ps, &ev_att_of(&att, ep), &ev_def_of(&def_ctx, ranged, dist_in, charging, ep), &effect_of(&effect), ranged, dist_in, charging)
    }

    #[func]
    #[allow(clippy::too_many_arguments)] // mirrors AiSpell._side_ev signature + rules_epoch
    fn spell_ev_side(&self, profiles: VarArray, att: VarDictionary, def_ctx: VarDictionary, ranged: bool, dist_in: f64, charging: bool, epoch: i64) -> f64 {
        let ep = u32::try_from(epoch).unwrap_or(0);
        let ps = ev_profiles_of(&profiles, ranged, dist_in, charging, db(&def_ctx, "attacker_closest"), ep);
        spell_ev::side_ev(&ps, &ev_att_of(&att, ep), &ev_def_of(&def_ctx, ranged, dist_in, charging, ep), ranged, dist_in, charging)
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
