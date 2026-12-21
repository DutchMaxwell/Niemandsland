//! `PENDING_EPOCH_GRANT_SCOPE` (198):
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

use crate::acts::PENDING_EPOCH_GRANT_SCOPE as GATE;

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
        attackers,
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
