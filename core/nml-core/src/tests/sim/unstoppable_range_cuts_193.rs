//! `EPOCH_193_UNSTOPPABLE_RANGE_CUTS` (193):
//! GF Core Rules v3.6.1, Unstoppable ("ignores all negative modifiers to this weapon which are
//! not from this model's special rules"):
//! 1. Measured case: a 30" Unstoppable Missile Launcher 20.4" from an Aircraft is refused at 192
//!    and allowed at 193; a plain 24" rifle at 13" stays refused at both; on a mixed unit only the
//!    Unstoppable weapon ignores the cut; out-of-range refusal (>30") and hover reach stop naming
//!    the cut for the Unstoppable weapon.
//! 2. Ranged Shrouding twin: a 24" Unstoppable weapon 20" from a Ranged Shrouding (-6", min 6")
//!    target is refused at 192 and allowed at 193; a plain 24" rifle stays refused at both.
//! 3. Granted-Unstoppable twin: a plain 24" rifle with Unstoppable when Shooting Aura (live buff
//!    or joined hero) or Unstoppable Mark against the target keeps full reach against Aircraft and
//!    Ranged Shrouding from 193 (melee-only Unstoppable grants stay excluded).
//! 4. AI estimate twin: `shoot_reach`, `combat::shoot_ev`, `profile_ev::estimate_shoot_ev`,
//!    `menu::best_shoot`, and `has_shoot_target` read the same Unstoppable reach from 193.
use super::*;
use crate::activation::{volley_shots, Input};
use crate::acts::EPOCH_193_UNSTOPPABLE_RANGE_CUTS as GATE;
use crate::estimate::Fields;
use crate::mods::LiveMod;
use crate::profile_ev::estimate_shoot_ev;
use crate::terrain::Terrain;
use serde_json::json;

const _UNSTOPPABLE_RANGE_GATE: u32 = GATE;

fn missile_launcher() -> ShootProfile {
    ShootProfile {
        name: "Missile Launcher".into(),
        attacks: 1,
        count: 1,
        range: 30,
        ap: 2,
        deadly: 3,
        unstoppable: true,
        unstoppable_ev: true,
        rules: vec!["AP(2)".into(), "Deadly(3)".into(), "Unstoppable".into()],
        ..Default::default()
    }
}

fn plain_rifle(range: i64) -> ShootProfile {
    ShootProfile {
        name: "Bolt Rifle".into(),
        attacks: 2,
        count: 1,
        range,
        ..Default::default()
    }
}

fn setup_range_line(gap_in: f64, weapons: Vec<ShootProfile>, aircraft: bool, shrouded: bool, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    Rc::make_mut(&mut st.attached)[0].clear();
    Rc::make_mut(&mut st.attached_to)[1] = None;
    st.alive = vec![1, 0, 1, 0];
    // Radii are 1" each, so center distance = gap_in + 2.0 produces exact base-edge gap = gap_in.
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],
        vec![],
        vec![[(gap_in + 2.0) * IN2M, 0.0, 0.0]],
        vec![],
    ];
    st.radii = Rc::new(vec![vec![IN2M], vec![], vec![IN2M], vec![]]);
    st.wounds = vec![vec![1], vec![], vec![6], vec![]];
    st.aircraft[2] = aircraft;
    statics[0].model_count = 1;
    statics[0].wounds_max = vec![1];
    statics[0].shoot = weapons;
    statics[0].ctx.quality = 3;
    statics[0].ctx.defense = 3;
    statics[0].ctx.rules_epoch = epoch;
    statics[2].model_count = 1;
    statics[2].wounds_max = vec![6];
    statics[2].ctx.quality = 3;
    statics[2].ctx.defense = 3;
    statics[2].ctx.tough = 6;
    statics[2].ctx.rules_epoch = epoch;
    if aircraft {
        statics[2].ctx.aircraft_hit_penalty = 1;
    }
    if shrouded {
        statics[2].ctx.ranged_shrouding = true;
        statics[2].ctx.ranged_shroud_name = "Ranged Shrouding";
        statics[2].ctx.ranged_shroud_penalty_in = 6.0;
        statics[2].ctx.ranged_shroud_floor_in = 6.0;
    }
    (st, statics)
}

fn hold_shoot_b() -> Action {
    Action {
        kind: HOLD,
        unit: "a".into(),
        dest: None,
        shoot: Some("b".into()),
        charge: None,
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    }
}

fn shoot_seams(epoch: u32) -> Seams {
    Seams {
        rules_epoch: epoch,
        sighting: true,
        moved_shoot: true,
        range_by_base_edge: true,
        hero_attach: true,
        ..Seams::default()
    }
}

fn run_volley(st: &State, statics: &[UnitStatic], epoch: u32) -> (State, ShootResult) {
    let terrain = Terrain::default();
    let mut tray = Tray::supplied((0..16).map(|_| vec![6u8; 8]).collect());
    let mut rng = crate::rng::GodotRng::new(7);
    resolve_stochastic_tray_on_board(statics, st, &hold_shoot_b(), &terrain, shoot_seams(epoch), &mut rng, &mut tray)
        .expect("resolve")
}

fn door_shots(st: &State, statics: &[UnitStatic], epoch: u32) -> Vec<crate::dice::VolleyShot> {
    let terrain = Terrain::default();
    let t = vec![
        Input::Begin,
        Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None },
    ];
    volley_shots(statics, st, "a", &terrain, shoot_seams(epoch), &t, true).1
}

#[test]
fn unstoppable_missile_launcher_ignores_aircraft_range_cut_from_193_while_plain_rifle_keeps_it() {
    // Measured live-game case: 30" Unstoppable Missile Launcher 20.4" from an Aircraft.
    for (epoch, want_fire, want_reach, want_cut) in [
        (GATE - 1, false, 18.0, 12.0),
        (GATE, true, 30.0, 0.0),
    ] {
        let (st, statics) = setup_range_line(20.4, vec![missile_launcher()], true, false, epoch);
        let (_, shot) = run_volley(&st, &statics, epoch);
        assert_eq!(!shot.rolls.is_empty(), want_fire, "epoch {epoch}: 30\" Unstoppable at 20.4\" vs Aircraft");
        let shots = door_shots(&st, &statics, epoch);
        assert_eq!(shots.iter().any(|s| s.attacks > 0), want_fire, "door epoch {epoch}: {shots:?}");
        let r = shoot_reach(&statics, &st, Some(0), Some(2), 30.0, false, epoch);
        assert_eq!((r.reach_in, r.aircraft_cut_in), (want_reach, want_cut), "hover/AI shoot_reach epoch {epoch}");
    }

    // Mixed unit: 30" Unstoppable Missile Launcher + 24" plain Bolt Rifle at 20.4" vs Aircraft.
    // From 193, Missile Launcher fires and plain Bolt Rifle stays cut to 12" (0 attacks).
    let (st_mix, statics_mix) = setup_range_line(20.4, vec![missile_launcher(), plain_rifle(24)], true, false, GATE);
    let shots_mix = door_shots(&st_mix, &statics_mix, GATE);
    let ml = shots_mix.iter().find(|s| s.weapon == "Missile Launcher").expect("Missile Launcher row");
    assert!(ml.attacks > 0 && ml.reach == 30.0 && ml.cut.is_empty(), "Missile Launcher fires uncut: {ml:?}");
    assert!(
        shots_mix.iter().filter(|s| s.weapon == "Bolt Rifle").all(|s| s.attacks == 0),
        "Bolt Rifle keeps the -12\" cut and does not fire at 20.4\": {shots_mix:?}"
    );
    // Querying shoot_reach for the plain 24" weapon still reports the cut, while 30" reports uncut.
    let r_plain = shoot_reach(&statics_mix, &st_mix, Some(0), Some(2), 24.0, false, GATE);
    assert_eq!((r_plain.reach_in, r_plain.aircraft_cut_in), (12.0, 12.0), "plain weapon keeps Aircraft cut");

    // Out-of-range refusal for Unstoppable (>30", e.g. 32" vs Aircraft): stops naming "Aircraft -12\"" from 193.
    let (st_far_old, statics_far_old) = setup_range_line(32.0, vec![missile_launcher()], true, false, GATE - 1);
    let (reach_old, cut_old) = cut_reach_record(&statics_far_old, &st_far_old, 0, 2, shoot_seams(GATE - 1));
    assert_eq!((reach_old, cut_old.as_str()), (18.0, "Aircraft -12\""), "at 192 refusal names Aircraft -12\"");
    let (st_far_new, statics_far_new) = setup_range_line(32.0, vec![missile_launcher()], true, false, GATE);
    let (reach_new, cut_new) = cut_reach_record(&statics_far_new, &st_far_new, 0, 2, shoot_seams(GATE));
    assert_eq!((reach_new, cut_new.as_str()), (30.0, ""), "at 193 refusal stops naming Aircraft -12\"");

    // Control: plain 24" rifle at 13" vs Aircraft stays refused at BOTH 192 and 193 with Aircraft -12".
    for epoch in [GATE - 1, GATE] {
        let (st_ctl, statics_ctl) = setup_range_line(13.0, vec![plain_rifle(24)], true, false, epoch);
        let (_, shot_ctl) = run_volley(&st_ctl, &statics_ctl, epoch);
        assert!(shot_ctl.rolls.is_empty(), "epoch {epoch}: plain 24\" rifle at 13\" vs Aircraft stays refused");
        let (rc_reach, rc_cut) = cut_reach_record(&statics_ctl, &st_ctl, 0, 2, shoot_seams(epoch));
        assert_eq!((rc_reach, rc_cut.as_str()), (12.0, "Aircraft -12\""), "epoch {epoch}: plain rifle keeps cut");
        let r = shoot_reach(&statics_ctl, &st_ctl, Some(0), Some(2), 24.0, false, epoch);
        assert_eq!((r.reach_in, r.aircraft_cut_in), (12.0, 12.0), "epoch {epoch}: shoot_reach keeps cut");
    }
}

#[test]
fn unstoppable_weapon_ignores_ranged_shrouding_cut_from_193_while_plain_rifle_keeps_it() {
    let mut unstop_24 = plain_rifle(24);
    unstop_24.name = "Unstoppable Carbine".into();
    unstop_24.unstoppable = true;
    unstop_24.unstoppable_ev = true;

    // 24" Unstoppable at 20" vs Ranged Shrouding (-6", min 6"): refused at 192 (18" < 20"), allowed at 193 (24" >= 20").
    for (epoch, want_fire, want_reach, want_shroud) in [
        (GATE - 1, false, 18.0, "Ranged Shrouding"),
        (GATE, true, 24.0, ""),
    ] {
        let (st, statics) = setup_range_line(20.0, vec![unstop_24.clone()], false, true, epoch);
        let (_, shot) = run_volley(&st, &statics, epoch);
        assert_eq!(!shot.rolls.is_empty(), want_fire, "epoch {epoch}: 24\" Unstoppable at 20\" vs Shrouding");
        let r = shoot_reach(&statics, &st, Some(0), Some(2), 24.0, false, epoch);
        assert_eq!((r.reach_in, r.shroud), (want_reach, want_shroud), "shoot_reach epoch {epoch}");
    }

    // Out-of-range refusal at 26" vs Ranged Shrouding stops naming Shrouding from 193.
    let (st_far, statics_far) = setup_range_line(26.0, vec![unstop_24], false, true, GATE);
    let (rc_reach, rc_cut) = cut_reach_record(&statics_far, &st_far, 0, 2, shoot_seams(GATE));
    assert_eq!((rc_reach, rc_cut.as_str()), (24.0, ""), "at 193 refusal stops naming Ranged Shrouding");

    // Control: plain 24" rifle at 20" vs Ranged Shrouding stays refused at BOTH 192 and 193.
    for epoch in [GATE - 1, GATE] {
        let (st_ctl, statics_ctl) = setup_range_line(20.0, vec![plain_rifle(24)], false, true, epoch);
        let (_, shot_ctl) = run_volley(&st_ctl, &statics_ctl, epoch);
        assert!(shot_ctl.rolls.is_empty(), "epoch {epoch}: plain 24\" rifle at 20\" vs Shrouding stays refused");
        let r = shoot_reach(&statics_ctl, &st_ctl, Some(0), Some(2), 24.0, false, epoch);
        assert_eq!((r.reach_in, r.shroud), (18.0, "Ranged Shrouding"), "epoch {epoch}: plain rifle keeps Shrouding");
    }
}

#[test]
fn live_unstoppable_shooting_grants_ignore_aircraft_and_shrouding_cuts_from_193() {
    let grant_mod = |scope: &str, attackers: bool, once: bool, name: &str| LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
        grants_rule: Rc::from("Unstoppable"),
        scope: Rc::from(scope),
        model: false, attackers,
        once,
        game: false,
        name: Rc::from(name),
    };

    // (a) Unstoppable when Shooting Aura (live shooting-scoped buff on shooter) vs Aircraft & vs Shrouding at 20".
    for (aircraft, shrouded, label) in [(true, false, "Aircraft"), (false, true, "Shrouding")] {
        for (epoch, want_fire) in [(GATE - 1, false), (GATE, true)] {
            let (mut st, statics) = setup_range_line(20.0, vec![plain_rifle(24)], aircraft, shrouded, epoch);
            st.buffs[0].push(grant_mod("shooting", false, false, "Unstoppable when Shooting Aura"));
            let (_, shot) = run_volley(&st, &statics, epoch);
            assert_eq!(!shot.rolls.is_empty(), want_fire, "Aura vs {label} epoch {epoch}");
            let r = shoot_reach(&statics, &st, Some(0), Some(2), 24.0, false, epoch);
            if want_fire {
                assert_eq!((r.reach_in, r.aircraft_cut_in, r.shroud), (24.0, 0.0, ""), "Aura shoot_reach vs {label}");
            } else {
                assert!(r.reach_in < 20.0, "Aura at 192 stays cut vs {label}: {r:?}");
            }
        }
    }

    // (b) Joined hero carrying Unstoppable when Shooting Aura vs Aircraft at 20".
    for (epoch, want_fire) in [(GATE - 1, false), (GATE, true)] {
        let (mut st, mut statics) = setup_range_line(20.0, vec![plain_rifle(24)], true, false, epoch);
        Rc::make_mut(&mut st.attached)[0] = vec![1];
        Rc::make_mut(&mut st.attached_to)[1] = Some(0);
        st.alive[1] = 1;
        st.positions[1] = vec![[0.0, 0.0, 0.0]];
        Rc::make_mut(&mut st.radii)[1] = vec![IN2M];
        st.wounds[1] = vec![1];
        statics[1].utility_buffs = vec![UtilityBuff { name: "Unstoppable when Shooting Aura".into(), ..Default::default() }];
        let (_, shot) = run_volley(&st, &statics, epoch);
        assert_eq!(!shot.rolls.is_empty(), want_fire, "Joined Aura vs Aircraft epoch {epoch}");
        let r = shoot_reach(&statics, &st, Some(0), Some(2), 24.0, false, epoch);
        assert_eq!(r.reach_in, if want_fire { 24.0 } else { 12.0 }, "Joined Aura shoot_reach epoch {epoch}");
    }

    // (c) Unstoppable Mark against this target (attackers-side once mark on target) vs Aircraft & vs Shrouding at 20".
    for (aircraft, shrouded, label) in [(true, false, "Aircraft"), (false, true, "Shrouding")] {
        for (epoch, want_fire) in [(GATE - 1, false), (GATE, true)] {
            let (mut st, statics) = setup_range_line(20.0, vec![plain_rifle(24)], aircraft, shrouded, epoch);
            st.buffs[2].push(grant_mod("", true, true, "Unstoppable Mark"));
            let (next, shot) = run_volley(&st, &statics, epoch);
            assert_eq!(!shot.rolls.is_empty(), want_fire, "Mark vs {label} epoch {epoch}");
            if want_fire {
                assert!(next.buffs[2].is_empty(), "firing against marked {label} spends the once Unstoppable Mark");
            }
            let r = shoot_reach(&statics, &st, Some(0), Some(2), 24.0, false, epoch);
            assert_eq!(r.reach_in, if want_fire { 24.0 } else if aircraft { 12.0 } else { 18.0 }, "Mark shoot_reach vs {label} epoch {epoch}");
        }
    }

    // (d) Control: melee-only Unstoppable grant must NOT waive shooting range cuts even at 193.
    let (mut st_melee, statics_melee) = setup_range_line(20.0, vec![plain_rifle(24)], true, false, GATE);
    st_melee.buffs[0].push(grant_mod("melee", false, false, "Unstoppable in Melee"));
    let (_, shot_melee) = run_volley(&st_melee, &statics_melee, GATE);
    assert!(shot_melee.rolls.is_empty(), "melee-only Unstoppable grant must not waive Aircraft range cut");
    assert_eq!(shoot_reach(&statics_melee, &st_melee, Some(0), Some(2), 24.0, false, GATE).reach_in, 12.0);
}

#[test]
fn ai_estimate_reads_the_same_unstoppable_reach_from_193() {
    let mut unstop_24 = plain_rifle(24);
    unstop_24.name = "Unstoppable Carbine".into();
    unstop_24.unstoppable = true;
    unstop_24.unstoppable_ev = true;

    // (1) combat::shoot_ev & menu::best_shoot vs Ranged Shrouding (-6", min 6") at 20".
    for (epoch, want_hit) in [(GATE - 1, false), (GATE, true)] {
        let (st, statics) = setup_range_line(20.0, vec![unstop_24.clone()], false, true, epoch);
        let ev = shoot_ev(&statics[0].shoot, &[0], &[2], &statics[0].ctx, &statics[2].ctx, 20.0);
        assert_eq!(ev > 0.0, want_hit, "combat::shoot_ev epoch {epoch} (ev={ev})");
        let mut sc = Scratch::default();
        let pick = crate::menu::best_shoot(&st, &statics, 0, &mut sc, crate::menu::Tuning::default(), epoch, None);
        assert_eq!(pick.is_some(), want_hit, "menu::best_shoot epoch {epoch}");
    }
    // Plain rifle control in combat::shoot_ev stays 0 at both 192 and 193.
    for epoch in [GATE - 1, GATE] {
        let (_, statics) = setup_range_line(20.0, vec![plain_rifle(24)], false, true, epoch);
        assert_eq!(shoot_ev(&statics[0].shoot, &[0], &[2], &statics[0].ctx, &statics[2].ctx, 20.0), 0.0);
    }

    // (2) profile_ev::estimate_shoot_ev (table AiEv.shoot_ev door) vs Ranged Shrouding at 20".
    let prof = Fields(vec![
        ("name".into(), json!("Unstoppable Carbine")),
        ("range".into(), json!(24)),
        ("attacks".into(), json!(2)),
        ("unstoppable".into(), json!(true)),
    ]);
    let att = Fields(vec![("quality".into(), json!(3)), ("models".into(), json!(1))]);
    let def = Fields(vec![
        ("defense".into(), json!(3)),
        ("tough".into(), json!(1)),
        ("ranged_shrouding".into(), json!(true)),
    ]);
    assert_eq!(estimate_shoot_ev(std::slice::from_ref(&prof), &att, &def, 20.0, GATE - 1), 0.0, "estimate_shoot_ev cut at 192");
    assert!(estimate_shoot_ev(&[prof], &att, &def, 20.0, GATE) > 0.0, "estimate_shoot_ev uncut at 193");

    // (3) sim::has_shoot_target & sim::shoot_reach vs Aircraft at 20.4" with 30" Unstoppable Missile Launcher.
    for (epoch, want_ok) in [(GATE - 1, false), (GATE, true)] {
        let (st, statics) = setup_range_line(20.4, vec![missile_launcher()], true, false, epoch);
        assert_eq!(has_shoot_target(&statics, &st, 0, shoot_seams(epoch), None), want_ok, "has_shoot_target epoch {epoch}");
        let r = shoot_reach(&statics, &st, Some(0), Some(2), 30.0, false, epoch);
        assert_eq!(r.reach_in, if want_ok { 30.0 } else { 18.0 }, "AI DOOR-R shoot_reach epoch {epoch}");
    }
}
