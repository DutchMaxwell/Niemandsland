//! `EPOCH_198_GRANT_SCOPE` (198):
//! 1. Rending when Shooting Aura (`scope: "shooting"`, own grant): stays out of melee.
//! 2. Head Bang / Magic Fists (`scope: "melee"`, attackers grant on target): stays out of shooting.
//! 3. Blessed Ammo / Cursed Arrows (`scope: "shooting"`, own Shred grant): stays out of melee, while `""` and `"attacking"` stay both-phase.
//! 4. Dark Assault (`scope: "melee"`, own Shred grant): stays out of shooting.
//! 5. Drain Spirit (`scope: "melee"`, own Unstoppable grant): stays out of shooting (`unstoppable_grant` and `unstoppable_mark`).
//! 6. AoF: Skirmish Outskirt Raiders `Surge when Shooting Aura`: stamps shooting only in both `UnitStatic` and `estimate::stamp_profile_surge`.
use super::*;
use crate::estimate::{self, EstimateUnit, Fields};
use crate::mods::LiveMod;
use crate::rules::Registries;
use crate::state::{Profile, Weapon};
use crate::unit::UnitStatic;
use serde_json::{json, Value};

use crate::acts::EPOCH_198_GRANT_SCOPE as GATE;

fn live_grant(name: &str, rule: &str, scope: &str, attackers: bool, once: bool) -> LiveMod {
    LiveMod {
        hit_mod: 0,
        casting_mod: 0,
        morale_mod: 0,
        ap_mod: 0,
        def_mod: 0,
        defense_mod: 0,
        move_mod: 0,
        range_in: 0,
        grants_rule: rule.into(),
        scope: scope.into(),
        model: false, attackers,
        once,
        game: false,
        name: name.into(),
    }
}

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

/// Pattern 1: Rending when Shooting Aura (`scope: "shooting"`, own record) must not grant Rending in melee from 198.
#[test]
fn rending_when_shooting_aura_stays_out_of_melee_from_198() {
    let (mut st, statics) = buff_line();
    st.buffs[0].push(live_grant("Rending when Shooting Aura", "Rending", "shooting", false, false));

    let shoot_on = ctx_live(Ctx::default(), &statics, &st, 0, false, GATE);
    let melee_on = ctx_live(Ctx::default(), &statics, &st, 0, true, GATE);
    assert!(shoot_on.rending_grant, "shooting keeps Rending when Shooting Aura at 198");
    assert!(!melee_on.rending_grant, "melee must not receive shooting-scoped Rending at 198");

    let melee_before = ctx_live(Ctx::default(), &statics, &st, 0, true, GATE - 1);
    assert!(melee_before.rending_grant, "<=197 replays the scope-blind Rending read");
}

/// Pattern 2: Head Bang / Magic Fists (`scope: "melee"`, `beneficiary: "attackers"`) must not grant Rending to shooting from 198.
#[test]
fn head_bang_and_magic_fists_stay_out_of_shooting_from_198() {
    let (mut st, statics) = buff_line();
    st.buffs[2].push(live_grant("Head Bang", "Rending", "melee", true, true));

    let shoot_on = ctx_live_vs(Ctx::default(), &statics, &st, 0, 2, false, GATE);
    let melee_on = ctx_live_vs(Ctx::default(), &statics, &st, 0, 2, true, GATE);
    assert!(!shoot_on.rending_grant, "shooting must not receive melee-scoped Head Bang Rending at 198");
    assert!(melee_on.rending_grant, "melee keeps Head Bang Rending at 198");

    let shoot_before = ctx_live_vs(Ctx::default(), &statics, &st, 0, 2, false, GATE - 1);
    assert!(shoot_before.rending_grant, "<=197 replays the scope-blind granted_vs Rending read");
}

/// Pattern 3: Blessed Ammo / Cursed Arrows (`scope: "shooting"`, own Shred) stay out of melee from 198,
/// while `"attacking"` (Poison Mist / The Founder's Curse) and `""` stay active in both phases.
#[test]
fn blessed_ammo_shred_stays_out_of_melee_while_attacking_and_empty_stay_both_phase_from_198() {
    let (mut st, statics) = buff_line();
    st.buffs[0].push(live_grant("Blessed Ammo", "Shred", "shooting", false, true));

    assert!(ctx_live(Ctx::default(), &statics, &st, 0, false, GATE).shred_grant, "shooting keeps Blessed Ammo Shred at 198");
    assert!(!ctx_live(Ctx::default(), &statics, &st, 0, true, GATE).shred_grant, "melee must not receive shooting-scoped Shred at 198");
    assert!(ctx_live(Ctx::default(), &statics, &st, 0, true, GATE - 1).shred_grant, "<=197 replays scope-blind Shred");

    for scope in ["", "attacking"] {
        let (mut st2, statics2) = buff_line();
        st2.buffs[2].push(live_grant("Poison Mist", "Shred", scope, true, true));
        assert!(
            ctx_live_vs(Ctx::default(), &statics2, &st2, 0, 2, false, GATE).shred_grant,
            "scope={scope:?} keeps Shred in shooting at 198"
        );
        assert!(
            ctx_live_vs(Ctx::default(), &statics2, &st2, 0, 2, true, GATE).shred_grant,
            "scope={scope:?} keeps Shred in melee at 198"
        );
    }
}

/// Pattern 4: Dark Assault (`scope: "melee"`, own Shred) must not grant Shred to shooting from 198.
#[test]
fn dark_assault_shred_stays_out_of_shooting_from_198() {
    let (mut st, statics) = buff_line();
    st.buffs[0].push(live_grant("Dark Assault", "Shred", "melee", false, true));

    assert!(!ctx_live(Ctx::default(), &statics, &st, 0, false, GATE).shred_grant, "shooting must not receive melee-scoped Dark Assault Shred at 198");
    assert!(ctx_live(Ctx::default(), &statics, &st, 0, true, GATE).shred_grant, "melee keeps Dark Assault Shred at 198");
    assert!(ctx_live(Ctx::default(), &statics, &st, 0, false, GATE - 1).shred_grant, "<=197 replays scope-blind Shred");
}

/// Pattern 5: Drain Spirit (`scope: "melee"`, own Unstoppable) must not arm `unstoppable_grant` or `unstoppable_mark` in shooting from 198,
/// while keeping melee Unstoppable, unscoped/attacking both-phase Unstoppable, and shooting-scoped aura behavior intact.
#[test]
fn drain_spirit_unstoppable_stays_out_of_shooting_from_198() {
    let (mut st, statics) = buff_line();
    st.buffs[0].push(live_grant("Drain Spirit", "Unstoppable", "melee", false, true));

    let shoot_on = ctx_live(Ctx::default(), &statics, &st, 0, false, GATE);
    assert!(!shoot_on.unstoppable_grant, "shooting must not get melee-scoped unstoppable_grant at 198");
    assert!(!shoot_on.unstoppable_mark, "shooting must not get melee-scoped unstoppable_mark at 198");
    assert!(!shoot_on.unstoppable_aura, "melee record is not a shooting aura");

    let melee_on = ctx_live(Ctx::default(), &statics, &st, 0, true, GATE);
    assert!(melee_on.unstoppable_grant, "melee keeps Drain Spirit unstoppable_grant at 198");
    assert!(melee_on.unstoppable_mark, "melee keeps Drain Spirit unstoppable_mark at 198");
    assert!(melee_on.unstoppable_regen_melee, "melee keeps Drain Spirit unstoppable_regen_melee at 198");

    let shoot_before = ctx_live(Ctx::default(), &statics, &st, 0, false, GATE - 1);
    assert!(shoot_before.unstoppable_grant && shoot_before.unstoppable_mark, "<=197 replays Drain Spirit leak in shooting");

    // Unscoped and attacking-scoped Unstoppable stay active in both phases; shooting-scoped aura stays shooting-only without mark.
    for scope in ["", "attacking"] {
        let (mut s, stc) = buff_line();
        s.buffs[0].push(live_grant("Unstoppable Mark", "Unstoppable", scope, false, true));
        for melee in [false, true] {
            let c = ctx_live(Ctx::default(), &stc, &s, 0, melee, GATE);
            assert!(c.unstoppable_grant && c.unstoppable_mark && !c.unstoppable_aura, "scope={scope:?} melee={melee}");
        }
    }
    let (mut sa, stca) = buff_line();
    sa.buffs[0].push(live_grant("Unstoppable when Shooting Aura", "Unstoppable", "shooting", false, false));
    let aura_shoot = ctx_live(Ctx::default(), &stca, &sa, 0, false, GATE);
    assert!(aura_shoot.unstoppable_aura && aura_shoot.unstoppable_grant && !aura_shoot.unstoppable_mark);
    let aura_melee = ctx_live(Ctx::default(), &stca, &sa, 0, true, GATE);
    assert!(!aura_melee.unstoppable_aura && !aura_melee.unstoppable_grant && !aura_melee.unstoppable_mark && !aura_melee.unstoppable_regen_melee);
}

/// Pattern 6: AoF: Skirmish Outskirt Raiders `Surge when Shooting Aura` stamps shooting only from 198 in both `UnitStatic` and `estimate::stamp_profile_surge`.
#[test]
fn aofs_surge_when_shooting_aura_stays_out_of_melee_from_198() {
    let mut p: Profile = serde_json::from_str(
        r#"{"unit_id":"or","name":"Raiders","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"base_radius":0.016}"#,
    )
    .expect("profile");
    p.game_system = "aofs".into();
    p.faction_folder = "outskirt_raiders".into();
    p.special_rules = vec!["Surge when Shooting Aura".into()];
    p.weapons = vec![
        Weapon { name: "Bow".into(), range: 24.0, attacks: 2, count: 1, ap: 0, rules: vec![] },
        Weapon { name: "Blade".into(), range: 0.0, attacks: 2, count: 1, ap: 0, rules: vec![] },
    ];
    let mut reg = Registries::new(&repo_root());
    let on = UnitStatic::build_for(&mut reg, &p, GATE);
    assert!(on.shoot[0].surge, "shooting keeps Surge when Shooting Aura at 198");
    assert!(!on.melee[0].surge, "melee must not Surge from Surge when Shooting Aura at 198");

    let before = UnitStatic::build_for(&mut reg, &p, GATE - 1);
    assert!(before.shoot[0].surge && before.melee[0].surge, "<=197 replays unscooped Surge when Shooting Aura");

    // Estimate twin (`estimate::stamp_profile_surge`):
    let eu = EstimateUnit {
        names: vec!["Surge when Shooting Aura".into()],
        printed: vec!["Surge when Shooting Aura".into()],
        ..Default::default()
    };
    let make_profiles = || {
        vec![
            Fields(vec![("name".into(), json!("Bow")), ("range".into(), json!(24)), ("attacks".into(), json!(2))]),
            Fields(vec![("name".into(), json!("Blade")), ("range".into(), json!(0)), ("attacks".into(), json!(2))]),
        ]
    };
    let map = reg.rules_for("aofs");
    let mut prof_on = make_profiles();
    estimate::stamp_profile_surge(&eu, &mut prof_on, GATE, &mut |name| map.lookup("outskirt_raiders", name).cloned());
    assert_eq!(prof_on[0].get("surge"), Some(&Value::Bool(true)), "estimate shooting keeps Surge at 198");
    assert_ne!(prof_on[1].get("surge"), Some(&Value::Bool(true)), "estimate melee must not Surge at 198");

    let mut prof_before = make_profiles();
    estimate::stamp_profile_surge(&eu, &mut prof_before, GATE - 1, &mut |name| map.lookup("outskirt_raiders", name).cloned());
    assert_eq!(prof_before[0].get("surge"), Some(&Value::Bool(true)));
    assert_eq!(prof_before[1].get("surge"), Some(&Value::Bool(true)), "<=197 estimate replays unscooped Surge");
}

fn rule_profile(system: &str, faction: &str, rule: &str) -> Profile {
    let mut p: Profile = serde_json::from_str(
        r#"{"unit_id":"u","name":"Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"base_radius":0.016}"#,
    )
    .expect("profile");
    p.game_system = system.into();
    p.faction_folder = faction.into();
    p.special_rules = vec![rule.into()];
    p
}

fn skirmish_buff_line() -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = buff_line();
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    (st, statics)
}

/// Pattern 7 (PR B): `gff/human_defense_force` and `aofs/human_empire` `Precision Shooter Buff` carry `scope: "shooting"`
/// and `max_targets: 3` from 198, so melee neither receives +1 to hit nor spends the once buff; `<= 197` keeps the old row.
#[test]
fn skirmish_precision_shooter_buff_stays_out_of_melee_and_caps_at_three_from_198() {
    let mut reg = Registries::new(&repo_root());
    for (sys, fac) in [("gff", "human_defense_force"), ("aofs", "human_empire")] {
        let p = rule_profile(sys, fac, "Precision Shooter Buff");
        let on = UnitStatic::build_for(&mut reg, &p, GATE);
        assert_eq!((on.utility_buffs[0].scope.as_str(), on.utility_buffs[0].max_targets), ("shooting", 3), "{sys}/{fac} at 198");
        let off = UnitStatic::build_for(&mut reg, &p, GATE - 1);
        assert_eq!((off.utility_buffs[0].scope.as_str(), off.utility_buffs[0].max_targets), ("", 4), "{sys}/{fac} at 197");

        // At 198: buff lands on friendly unit, melee gets +0 and does not spend it, shooting gets +1 and spends it.
        let (mut st, mut statics) = skirmish_buff_line();
        statics[0] = on;
        let mut tray = Tray::seeded(1);
        tray_utility_buff(&statics, &mut st, 0, Seams { rules_epoch: GATE, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray));
        assert_eq!(st.buffs[1].len(), 1, "{sys}/{fac}: friendly recipient received the buff");
        assert_eq!(ctx_live(Ctx::default(), &statics, &st, 1, true, GATE).hit_mod, 0, "{sys}/{fac}: melee gets no shooting buff at 198");
        spend_exchange_wounded(&mut st, 1, 2, true, false, false, GATE);
        assert_eq!(st.buffs[1].len(), 1, "{sys}/{fac}: melee exchange must not spend shooting buff at 198");
        assert_eq!(ctx_live(Ctx::default(), &statics, &st, 1, false, GATE).hit_mod, 1, "{sys}/{fac}: shooting still gets +1 at 198");
        spend_exchange_wounded(&mut st, 1, 2, false, false, false, GATE);
        assert!(st.buffs[1].is_empty(), "{sys}/{fac}: shooting spends the once buff at 198");

        // At 197: melee gets +1 and spends the unscoped once buff.
        let (mut st_old, mut statics_old) = skirmish_buff_line();
        statics_old[0] = off;
        let mut tray_old = Tray::seeded(1);
        tray_utility_buff(&statics_old, &mut st_old, 0, Seams { rules_epoch: GATE - 1, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray_old));
        assert_eq!(ctx_live(Ctx::default(), &statics_old, &st_old, 1, true, GATE - 1).hit_mod, 1, "{sys}/{fac}: <=197 replays unscoped melee +1");
        spend_exchange_wounded(&mut st_old, 1, 2, true, false, false, GATE - 1);
        assert!(st_old.buffs[1].is_empty(), "{sys}/{fac}: <=197 melee spends the unscoped buff");
    }
}

/// Pattern 8 (PR B): `gff/brute_coalitions` `Unwieldy Debuff` carries `scope: "melee"` and `max_targets: 3` from 198,
/// so a shooting exchange does not spend the once grant before melee; `<= 197` keeps the old unscoped row.
#[test]
fn gff_unwieldy_debuff_survives_shooting_and_caps_at_three_from_198() {
    let mut reg = Registries::new(&repo_root());
    let p = rule_profile("gff", "brute_coalitions", "Unwieldy Debuff");
    let on = UnitStatic::build_for(&mut reg, &p, GATE);
    assert_eq!((on.utility_buffs[0].scope.as_str(), on.utility_buffs[0].max_targets), ("melee", 3), "198 stamp");
    let off = UnitStatic::build_for(&mut reg, &p, GATE - 1);
    assert_eq!((off.utility_buffs[0].scope.as_str(), off.utility_buffs[0].max_targets), ("", 4), "197 stamp");

    let (mut st, mut statics) = buff_line();
    statics[0] = on;
    let mut tray = Tray::seeded(1);
    tray_utility_buff(&statics, &mut st, 0, Seams { rules_epoch: GATE, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray));
    assert!(mods::granted(&st, 2, "Unwieldy"), "enemy received Unwieldy Debuff at 198");
    spend_exchange_wounded(&mut st, 2, 0, false, false, false, GATE);
    assert!(mods::granted(&st, 2, "Unwieldy"), "shooting exchange must not spend melee-scoped Unwieldy Debuff at 198");
    spend_exchange_wounded(&mut st, 2, 0, true, false, false, GATE);
    assert!(!mods::granted(&st, 2, "Unwieldy"), "melee exchange spends Unwieldy Debuff at 198");

    let (mut st_old, mut statics_old) = buff_line();
    statics_old[0] = off;
    let mut tray_old = Tray::seeded(1);
    tray_utility_buff(&statics_old, &mut st_old, 0, Seams { rules_epoch: GATE - 1, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray_old));
    spend_exchange_wounded(&mut st_old, 2, 0, false, false, false, GATE - 1);
    assert!(!mods::granted(&st_old, 2, "Unwieldy"), "<=197 replays shooting spending unscoped Unwieldy Debuff");
}

/// Pattern 9 (PR B): `aofs/goblins` `Precision Fighter Buff` carries `scope: "melee"` and `max_targets: 3` from 198,
/// so shooting neither receives +1 to hit nor spends the once buff; `<= 197` keeps the old unscoped row.
#[test]
fn aofs_precision_fighter_buff_stays_out_of_shooting_and_caps_at_three_from_198() {
    let mut reg = Registries::new(&repo_root());
    let p = rule_profile("aofs", "goblins", "Precision Fighter Buff");
    let on = UnitStatic::build_for(&mut reg, &p, GATE);
    assert_eq!((on.utility_buffs[0].scope.as_str(), on.utility_buffs[0].max_targets), ("melee", 3), "198 stamp");
    let off = UnitStatic::build_for(&mut reg, &p, GATE - 1);
    assert_eq!((off.utility_buffs[0].scope.as_str(), off.utility_buffs[0].max_targets), ("", 4), "197 stamp");

    let (mut st, mut statics) = skirmish_buff_line();
    statics[0] = on;
    let mut tray = Tray::seeded(1);
    tray_utility_buff(&statics, &mut st, 0, Seams { rules_epoch: GATE, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray));
    assert_eq!(ctx_live(Ctx::default(), &statics, &st, 1, false, GATE).hit_mod, 0, "shooting gets no melee buff at 198");
    spend_exchange_wounded(&mut st, 1, 2, false, false, false, GATE);
    assert_eq!(st.buffs[1].len(), 1, "shooting must not spend melee buff at 198");
    assert_eq!(ctx_live(Ctx::default(), &statics, &st, 1, true, GATE).hit_mod, 1, "melee gets +1 at 198");
    spend_exchange_wounded(&mut st, 1, 2, true, false, false, GATE);
    assert!(st.buffs[1].is_empty(), "melee spends the once buff at 198");

    let (mut st_old, mut statics_old) = skirmish_buff_line();
    statics_old[0] = off;
    let mut tray_old = Tray::seeded(1);
    tray_utility_buff(&statics_old, &mut st_old, 0, Seams { rules_epoch: GATE - 1, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray_old));
    assert_eq!(ctx_live(Ctx::default(), &statics_old, &st_old, 1, false, GATE - 1).hit_mod, 1, "<=197 replays unscoped shooting +1");
    spend_exchange_wounded(&mut st_old, 1, 2, false, false, false, GATE - 1);
    assert!(st_old.buffs[1].is_empty(), "<=197 shooting spends the unscoped buff");
}

/// Pattern 10 (PR B): `aofs/human_empire` and `aofs/treasure_hunters` `Precision Fighting Mark` carry `scope: "melee"`
/// and `max_targets: 3` from 198, so shooting at the marked enemy neither gets +1 to hit nor spends the mark; `<= 197` keeps old row.
#[test]
fn aofs_precision_fighting_mark_stays_out_of_shooting_and_caps_at_three_from_198() {
    let mut reg = Registries::new(&repo_root());
    for fac in ["human_empire", "treasure_hunters"] {
        let p = rule_profile("aofs", fac, "Precision Fighting Mark");
        let on = UnitStatic::build_for(&mut reg, &p, GATE);
        assert_eq!(
            (on.utility_buffs[0].scope.as_str(), on.utility_buffs[0].max_targets, on.utility_buffs[0].beneficiary.as_str()),
            ("melee", 3, "attackers"),
            "aofs/{fac} at 198"
        );
        let off = UnitStatic::build_for(&mut reg, &p, GATE - 1);
        assert_eq!((off.utility_buffs[0].scope.as_str(), off.utility_buffs[0].max_targets), ("", 4), "aofs/{fac} at 197");

        let (mut st, mut statics) = buff_line();
        statics[0] = on;
        let mut tray = Tray::seeded(1);
        tray_utility_buff(&statics, &mut st, 0, Seams { rules_epoch: GATE, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray));
        assert_eq!(ctx_live(Ctx::default(), &statics, &st, 2, false, GATE).vs_hit_mod, 0, "aofs/{fac}: shooting gets no melee mark at 198");
        spend_exchange_wounded(&mut st, 0, 2, false, false, false, GATE);
        assert_eq!(st.buffs[2].len(), 1, "aofs/{fac}: shooting must not spend melee mark at 198");
        assert_eq!(ctx_live(Ctx::default(), &statics, &st, 2, true, GATE).vs_hit_mod, 1, "aofs/{fac}: melee gets +1 vs marked enemy at 198");
        spend_exchange_wounded(&mut st, 0, 2, true, false, false, GATE);
        assert!(st.buffs[2].is_empty(), "aofs/{fac}: melee spends the once mark at 198");

        let (mut st_old, mut statics_old) = buff_line();
        statics_old[0] = off;
        let mut tray_old = Tray::seeded(1);
        tray_utility_buff(&statics_old, &mut st_old, 0, Seams { rules_epoch: GATE - 1, ..Seams::default() }, Cover::Recorded(None), Some(&mut tray_old));
        assert_eq!(ctx_live(Ctx::default(), &statics_old, &st_old, 2, false, GATE - 1).vs_hit_mod, 1, "aofs/{fac}: <=197 replays unscoped shooting +1");
        spend_exchange_wounded(&mut st_old, 0, 2, false, false, false, GATE - 1);
        assert!(st_old.buffs[2].is_empty(), "aofs/{fac}: <=197 shooting spends the unscoped mark");
    }
}

// Spread the four enemies across the bearer's view so none blocks another on a live board.
fn mind_control_line(system: &str, faction: &str, epoch: u32) -> (State, Vec<UnitStatic>) {
    control_line(system, faction, epoch, "Mind Control")
}

fn control_line(system: &str, faction: &str, epoch: u32, rule: &str) -> (State, Vec<UnitStatic>) {
    let mut reg = Registries::new(&repo_root());
    let mk_prof = |id: &str, name: &str, rules: Value| json!({
        "unit_id": id, "name": name, "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "caster_value": 0, "base_radius": 0.016,
        "game_system": system, "faction_folder": faction, "special_rules": rules,
        "item_grants": [], "attached_hero_rules": [], "move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []
    });
    let mk_unit = |player: i64, x_in: f64, z_in: f64| json!({
        "player": player, "alive": 1, "wounds": [1], "radii": [0.016],
        "positions": [[x_in * IN2M, 0.0, z_in * IN2M]], "in_cover": false, "shaken": false, "fatigued": false,
        "activated": false, "casts": 0, "morale_bonus": 0, "aircraft": false, "dormant": false,
        "ambush_arrived_round": -1, "earliest_arrival_round": -1, "wound_frac": 0.0,
        "mods": {}, "mods_base": {}, "bands": {"advance": 6.0, "rush": 12.0}, "ledger": {}
    });
    let header_json = json!({"kind": "header", "knobs": {}, "profiles": {
        "b0": mk_prof("b0", "Bearer", json!([rule])),
        "e1": mk_prof("e1", "E1", json!([])),
        "e2": mk_prof("e2", "E2", json!([])),
        "e3": mk_prof("e3", "E3", json!([])),
        "e4": mk_prof("e4", "E4", json!([])),
    }}).to_string();
    let plain_json = json!({"round": 1, "rounds_total": 4, "scoring": "end", "units": {
        "b0": mk_unit(1, 0.0, 0.0), "e1": mk_unit(2, 10.0, -6.0), "e2": mk_unit(2, 10.0, -2.0), "e3": mk_unit(2, 10.0, 2.0), "e4": mk_unit(2, 10.0, 6.0)
    }}).to_string();
    let header = crate::read_act_header(&header_json).expect("header");
    let mut cache = crate::ProfileCache::new(header.profiles);
    let mut roster = None;
    let st = crate::io::state_from_json_with_epoch(&plain_json, &mut cache, &mut roster, epoch).expect("state");
    let statics: Vec<UnitStatic> = st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    (st, statics)
}

/// Pattern 11 (PR B): `gff/jackals` and `aofs/vampiric_undead` `Mind Control` pick up to 3 enemies from 198,
/// while `<= 197` and mass-battle `gf/jackals` keep 1 target.
#[test]
fn skirmish_mind_control_picks_up_to_three_targets_while_gf_keeps_one_from_198() {
    let run_four_enemies = |system: &str, faction: &str, epoch: u32| -> usize {
        let (mut st, statics) = mind_control_line(system, faction, epoch);
        let bi = st.roster.index["b0"];
        let mut tray = Tray::seeded(1);
        let mut shot = ShootResult::default();
        tray_mind_control(&statics, &mut st, bi, Seams { rules_epoch: epoch, ..Seams::default() }, &mut tray, &mut shot, Cover::Recorded(None));
        shot.rolls.iter().filter(|r| r.count == 1 && r.target == 4).count()
    };

    for (sys, fac) in [("gff", "jackals"), ("aofs", "vampiric_undead")] {
        assert_eq!(run_four_enemies(sys, fac, GATE), 3, "{sys}/{fac}: 198 Mind Control tests up to 3 enemies");
        assert_eq!(run_four_enemies(sys, fac, GATE - 1), 1, "{sys}/{fac}: <=197 Mind Control keeps 1 enemy");
    }

    // Mass-battle control: GF Jackals Mind Control stays 1 target at 198.
    assert_eq!(run_four_enemies("gf", "jackals", GATE), 1, "gf/jackals: mass-battle Mind Control keeps 1 target at 198");
}

mod mind_control {
    use super::*;
    use crate::activation::{step_activation, ActStep, Input};
    use crate::sim::{open_pick_ids, pick_card};
    use crate::terrain::Terrain;

    const PICK: &str = "tag_target:b0:Mind Control";

    fn step(st: &State, statics: &[UnitStatic], epoch: u32, answer: Option<&str>, faces: &[u8]) -> ActStep {
        play(st, statics, epoch, &[(PICK, answer)], faces)
    }

    fn play(st: &State, statics: &[UnitStatic], epoch: u32, answers: &[(&str, Option<&str>)], faces: &[u8]) -> ActStep {
        let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
        let mut t = vec![Input::Begin, Input::Intent {
            kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None,
        }];
        t.extend(answers.iter().filter_map(|&(id, answer)| answer.map(|s| Input::Choice { id: id.into(), option: s.into() })));
        t.extend(faces.iter().map(|&face| Input::Faces(vec![face])));
        step_activation(statics, st, "b0", &Terrain::default(), seams, &t, false)
    }

    fn owner_pick(system: &str, faction: &str, max: usize) {
        let (st, statics) = mind_control_line(system, faction, 199);
        let ActStep::NeedChoice { id, options, owner, lines, .. } = step(&st, &statics, 199, Some(""), &[])
            else { panic!("{system}: the owner must pick before any Morale die") };
        assert_eq!((id.as_str(), owner.as_str()), (PICK, "b0"));
        assert_eq!(options.join(","), format!("max:{max},e1,e2,e3,e4"));
        assert!(!lines.iter().any(|l| l.text.contains("forces a morale test")));
        let seams = Seams { rules_epoch: 199, ..Seams::default() };
        assert!(open_pick_ids(&statics, &st, st.roster.index["b0"], seams).contains(&id));
        let card = pick_card(&statics, &st, &id, max).expect("owner card");
        assert_eq!((card.title.as_str(), card.ok, card.cancel), ("Mind Control", "Pick", "Automatic"));
        assert_eq!(card.text, if max == 1 {
            r#"{unit}'s Mind Control: check 1 enemy unit. It takes a Morale test. If it fails, you may move it up to 6" in a straight line."#
        } else {
            r#"{unit}'s Mind Control: check up to 3 enemy units. Each takes a Morale test. If one fails, you may move it up to 6" in a straight line."#
        });
        let ActStep::NeedRoll { owner_key, lines, .. } = step(&st, &statics, 199, Some("e4"), &[])
            else { panic!("only the fourth enemy rolls") };
        assert_eq!(owner_key, "e4");
        assert!(lines.iter().any(|l| l.text == "Mind Control: Bearer picks E4 (picked by the owner)"));
        assert!(matches!(step(&st, &statics, 199, Some("e4"), &[6]), ActStep::Done { .. }));
    }

    #[test]
    fn gf() { owner_pick("gf", "jackals", 1); }
    #[test]
    fn gff() { owner_pick("gff", "jackals", 3); }
    #[test]
    fn aof() { owner_pick("aof", "vampiric_undead", 1); }
    #[test]
    fn aofs() { owner_pick("aofs", "vampiric_undead", 3); }
    #[test]
    fn aofr() { owner_pick("aofr", "vampiric_undead", 1); }

    #[test]
    fn only_a_real_choice_opens_and_the_default_stays_the_same() {
        for epoch in [198, 199] {
            let (mut st, statics) = mind_control_line("gff", "jackals", epoch);
            let seams = Seams { rules_epoch: epoch, ..Seams::default() };
            assert_eq!(open_pick_ids(&statics, &st, st.roster.index["b0"], seams).is_empty(), epoch < 199);
            for answer in [None, Some("auto"), Some("e4,e2")] {
                let picked = epoch == 199 && answer == Some("e4,e2");
                let ActStep::Done { lines, .. } = step(&st, &statics, epoch, answer, if picked { &[6; 2] } else { &[6; 3] })
                    else { panic!("resolve {epoch} {answer:?}") };
                let tests: Vec<_> = lines.iter().filter(|l| l.text.contains("forces a morale test")).map(|l| l.text.as_str()).collect();
                let expected = if picked { vec!["E4", "E2"] } else { vec!["E1", "E2", "E3"] };
                assert_eq!(tests.len(), expected.len());
                for (line, name) in tests.iter().zip(&expected) {
                    assert!(line.contains(name), "{line}");
                }
                let picks: Vec<_> = lines.iter().filter(|l| l.text.starts_with("Mind Control: Bearer picks")).collect();
                assert_eq!(picks.len(), usize::from(epoch == 199 && answer.is_some()));
                if let Some(line) = picks.first() {
                    let how = if picked { "picked by the owner" } else { "automatic" };
                    assert_eq!(line.text, format!("Mind Control: Bearer picks {} ({how})", expected.join(", ")));
                }
            }
            st.dormant[st.roster.index["e4"]] = true;
            assert!(matches!(step(&st, &statics, epoch, Some(""), &[]), ActStep::NeedRoll { .. }));
        }
    }

    #[test]
    fn illegal_target_duplicate_and_fourth_pick_are_refused_before_the_first_roll() {
        let (st, statics) = mind_control_line("gff", "jackals", 199);
        for answer in ["b0", "e4,e4", "e1,e2,e3,e4"] {
            assert!(matches!(step(&st, &statics, 199, Some(answer), &[]), ActStep::Refused { .. }), "{answer}");
        }
    }

    #[test]
    fn already_moved_enemy_can_be_picked_and_shaken_but_not_moved_again() {
        let (mut st, statics) = mind_control_line("gff", "jackals", 199);
        let enemy = st.roster.index["e4"];
        st.mind_control_moved_round[enemy] = st.round;
        let ActStep::NeedChoice { options, .. } = step(&st, &statics, 199, Some(""), &[])
            else { panic!("the already moved fourth enemy must still be offered") };
        assert_eq!(options.join(","), "max:3,e1,e2,e3,e4");
        let ActStep::Done { state, lines, .. } = step(&st, &statics, 199, Some("e4"), &[1])
            else { panic!("the failed test ends without a second move") };
        assert!(lines.iter().any(|l| l.text == "Mind Control: Bearer picks E4 (picked by the owner)"));
        assert!(state.shaken[enemy]);
        assert_eq!(state.positions[enemy], st.positions[enemy]);
        assert!(lines.iter().any(|l| l.text.contains("E4 was already moved by Mind Control")));
    }

    #[test]
    fn lone_hero_is_the_enemy_unit_only_once() {
        let (mut st, statics) = mind_control_line("gf", "jackals", 199);
        let (host, hero) = (st.roster.index["e1"], st.roster.index["e2"]);
        std::rc::Rc::make_mut(&mut st.attached)[host].push(hero);
        std::rc::Rc::make_mut(&mut st.attached_to)[hero] = Some(host);
        for (alive, expected) in [(1, "max:1,e1,e3,e4"), (0, "max:1,e2,e3,e4")] {
            st.alive[host] = alive;
            st.wounds[host][0] = alive;
            let ActStep::NeedChoice { options, .. } = step(&st, &statics, 199, Some(""), &[]) else { panic!("pick") };
            assert_eq!(options.join(","), expected);
        }
        assert!(matches!(step(&st, &statics, 199, Some("e2"), &[]), ActStep::NeedRoll { owner_key, .. } if owner_key == "e2"));
    }

    const FATIGUE: &str = "tag_target:b0:Fatigue Debuff";

    #[test]
    fn fatigue_debuff_owner_chooses_one_before_its_morale_die() {
        for (system, faction) in [("gf", "daemons_of_war"), ("aof", "daemons_of_war"), ("aof", "volcanic_dwarves"),
            ("aofr", "rift_daemons_of_war"), ("aofr", "volcanic_dwarves")] {
            let (st, statics) = control_line(system, faction, 199, "Fatigue Debuff");
            let run = |option, faces: &[u8]| play(&st, &statics, 199, &[(FATIGUE, Some(option))], faces);
            let ActStep::NeedChoice { id, options, owner, .. } = run("", &[])
                else { panic!("{system}/{faction}: ask before Morale") };
            assert_eq!((id.as_str(), owner.as_str()), (FATIGUE, "b0"));
            assert_eq!(options.join(","), "max:1,e1,e2,e3,e4");
            let card = pick_card(&statics, &st, &id, 1).unwrap();
            assert_eq!((card.title.as_str(), card.ok, card.cancel), ("Fatigue Debuff", "Pick", "Automatic"));
            assert_eq!(card.text, "{unit}'s Fatigue Debuff: check 1 enemy unit. It takes a Morale test. If it fails, it becomes Fatigued.");
            for bad in ["b0", "e1,e4"] {
                assert!(matches!(run(bad, &[]), ActStep::Refused { .. }));
            }
            assert!(matches!(run("e4", &[]), ActStep::NeedRoll { owner_key, .. } if owner_key == "e4"));
            for face in [1, 6] {
                let ActStep::Done { state, lines, .. } = run("e4", &[face]) else { panic!("resolve") };
                assert_eq!(state.fatigued[st.roster.index["e4"]], face == 1);
                assert!(!state.fatigued[st.roster.index["e1"]]);
                assert_eq!(lines.iter().filter(|l| l.text == "Fatigue Debuff: Bearer picks E4 (picked by the owner)").count(), 1);
            }
        }
    }

    #[test]
    fn fatigue_debuff_automatic_replay_and_no_choice_keep_the_original_target() {
        for epoch in [198, 199] {
            let (mut st, statics) = control_line("gf", "daemons_of_war", epoch, "Fatigue Debuff");
            let seams = Seams { rules_epoch: epoch, ..Seams::default() };
            assert_eq!(open_pick_ids(&statics, &st, st.roster.index["b0"], seams).contains(&FATIGUE.to_string()), epoch == 199);
            for answer in [None, Some("auto")] {
                let ActStep::NeedRoll { owner_key, lines, .. } = play(&st, &statics, epoch, &[(FATIGUE, answer)], &[])
                    else { panic!("automatic") };
                assert_eq!(owner_key, "e1");
                assert_eq!(lines.iter().filter(|l| l.text == "Fatigue Debuff: Bearer picks E1 (automatic)").count(),
                    usize::from(epoch == 199 && answer.is_some()));
            }
            for key in ["e2", "e3", "e4"] { st.dormant[st.roster.index[key]] = true; }
            let run = |s: &State| play(s, &statics, epoch, &[(FATIGUE, Some(""))], &[]);
            assert!(matches!(run(&st), ActStep::NeedRoll { owner_key, .. } if owner_key == "e1"));
            st.dormant[st.roster.index["e1"]] = true;
            assert!(matches!(run(&st), ActStep::Done { .. }));
        }
    }

    #[test]
    fn fatigue_debuff_counts_a_joined_enemy_only_once_even_after_the_host_falls() {
        let (mut st, statics) = control_line("gf", "daemons_of_war", 199, "Fatigue Debuff");
        let (host, hero) = (st.roster.index["e1"], st.roster.index["e2"]);
        std::rc::Rc::make_mut(&mut st.attached)[host].push(hero);
        std::rc::Rc::make_mut(&mut st.attached_to)[hero] = Some(host);
        for (alive, expected) in [(1, "max:1,e1,e3,e4"), (0, "max:1,e2,e3,e4")] {
            st.alive[host] = alive;
            st.wounds[host][0] = alive;
            let ActStep::NeedChoice { options, .. } = play(&st, &statics, 199, &[(FATIGUE, Some(""))], &[]) else { panic!("pick") };
            assert_eq!(options.join(","), expected);
        }
    }

    #[test]
    fn fatigue_debuff_asks_each_bearer_once() {
        let (mut st, mut statics) = control_line("gf", "daemons_of_war", 199, "Fatigue Debuff");
        let (host, hero) = (st.roster.index["b0"], st.roster.index["e1"]);
        st.player[hero] = st.player[host];
        st.positions[hero][0] = [0.0, 0.0, -2.0 * IN2M]; // Beside the host, with sight past E2.
        statics[st.roster.profile[hero]].fatigue_debuff = statics[st.roster.profile[host]].fatigue_debuff.clone();
        std::rc::Rc::make_mut(&mut st.attached)[host].push(hero);
        std::rc::Rc::make_mut(&mut st.attached_to)[hero] = Some(host);
        let id = "tag_target:e1:Fatigue Debuff";
        let seams = Seams { rules_epoch: 199, hero_attach: true, ..Seams::default() };
        assert_eq!(open_pick_ids(&statics, &st, host, seams), [FATIGUE, id]);
        let run = |second, dice: &[u8]| play(&st, &statics, 199, &[(FATIGUE, Some("e4")), (id, Some(second))], dice);
        let ask = run("", &[6]);
        assert!(matches!(&ask, ActStep::NeedChoice { owner, .. } if owner == "e1"), "{ask:?}");
        let ActStep::Done { state, lines, .. } = run("e2", &[6, 1]) else { panic!("two tests") };
        assert_eq!(lines.iter().filter(|l| l.text.contains("picked by the owner")).count(), 2);
        assert!(state.fatigued[st.roster.index["e2"]]);
        assert!(!state.fatigued[st.roster.index["e4"]]);
    }
}
