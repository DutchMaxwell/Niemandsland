//! The read-only shot refusal detail (`volley_shots_detail`): why no weapon fires, measured with the volley's
//! own selection gate and its own per-member gap after the landing. Nothing here decides: the step and the
//! `shots` rows are the resolver's.
use crate::activation::{volley_shots, volley_shots_detail, Input};
use crate::io::Seams;
use crate::sim::tests::volley_landings::volley_line;
use crate::sim::{ADVANCE, HOLD};
use crate::state::{Profiles, State};
use crate::terrain::Terrain;
use crate::unit::{ShootProfile, UnitStatic};
use crate::IN2M;
use std::collections::HashMap;
use std::rc::Rc;

fn seams() -> Seams {
    Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, sighting: true, hero_attach: true,
        range_by_base_edge: true, moved_shoot: true, ..Seams::default() }
}

fn gun(name: &str, attacks: i64, range: i64) -> ShootProfile {
    ShootProfile { name: name.into(), attacks, count: 1, range, ..Default::default() }
}

fn range_mark() -> crate::mods::LiveMod {
    crate::mods::LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
        move_mod: 0, range_in: 0, grants_rule: Rc::from(crate::mods::RANGE_MARK_GRANT), scope: Rc::from("shooting"),
        attackers: true, model: false, once: true, game: false, name: Rc::from(""),
    }
}

fn intent(kind: i64) -> Input {
    Input::Intent { kind, shoot: Some("b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None }
}

/// `volley_line` with both joined heroes detached: "a" (one model at 0") and "b" (two models at 12").
fn line() -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = volley_line();
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    for i in [1usize, 3] {
        st.alive[i] = 0;
        st.positions[i].clear();
        st.wounds[i].clear();
        Rc::make_mut(&mut st.radii)[i].clear();
    }
    let one = st.profiles.list[0].clone();
    st.profiles = Rc::new(Profiles { list: vec![one; st.roster.len()], index: Default::default() });
    (st, statics)
}

/// Mixed 6" and 12" guns at 10" edge gap with the 12" gun silent: the short gun (nearest to a shot) comes
/// first, then the stopped in-reach gun.
#[test]
fn mixed_guns_name_the_short_gun_then_the_stopped_gun() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("short", 2, 6), gun("long", 0, 12)];
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().any(|s| s.weapon == "long" && s.attacks == 0 && s.why == "no attacks"), "{shots:?}");
    assert!(shots.iter().all(|s| s.weapon != "short"), "{shots:?}");
    let r = refusal.expect("mixed refusal detail");
    assert_eq!(r.guns.len(), 2, "{:?}", r.guns);
    let short = r.guns.iter().find(|g| g.weapon == "short").expect("short row");
    let long = r.guns.iter().find(|g| g.weapon == "long").expect("long row");
    assert_eq!((short.why.as_str(), long.why.as_str()), ("out of range", "no attacks"));
    assert!((short.distance_in.unwrap() - 10.0).abs() < 1e-6, "{short:?}");
    assert!((short.range_in.unwrap() - 6.0).abs() < 1e-6, "{short:?}");
    assert!((short.shortfall_in.unwrap() - 4.0).abs() < 1e-6, "{short:?}");
}

/// Out of range after a move: the distance is the destination edge gap (14.05" vs 12"), not the origin's 10".
#[test]
fn out_of_range_distance_is_measured_after_the_landing() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("rifle", 4, 12)];
    let t = vec![Input::Begin,
        Input::Placed { pose: None, free: false, at: vec![[-4.05 * IN2M, 0.0, 0.0]], trails: Vec::new() },
        intent(ADVANCE)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("out of range detail");
    assert_eq!(r.guns.len(), 1, "{:?}", r.guns);
    let g = &r.guns[0];
    assert_eq!((g.weapon.as_str(), g.why.as_str()), ("rifle", "out of range"));
    assert!((g.distance_in.unwrap() - 14.05).abs() < 0.01, "{g:?}");
    assert!((g.range_in.unwrap() - 12.0).abs() < 1e-6, "{g:?}");
    assert!((g.shortfall_in.unwrap() - 2.05).abs() < 0.01, "{g:?}");
}

/// A moved Cumbersome unit drops its shot before the volley; the read-only detail still names the rule on every living gun.
#[test]
fn a_moved_cumbersome_unit_records_the_rule_on_every_gun() {
    let (st, mut statics) = line();
    statics[0].cumbersome = true;
    statics[0].shoot = vec![gun("rifle", 4, 24), gun("pistol", 2, 18)];
    let t = vec![Input::Begin,
        Input::Placed { pose: None, free: false, at: vec![[-4.05 * IN2M, 0.0, 0.0]], trails: Vec::new() },
        intent(ADVANCE)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("cumbersome refusal detail");
    assert_eq!(r.guns.len(), 2, "{:?}", r.guns);
    for g in &r.guns {
        assert_eq!(g.why, "Cumbersome: a moved, so it cannot shoot this activation", "{g:?}");
        assert_eq!(g.target, "b", "{g:?}");
        assert!(g.range_in.is_none() && g.distance_in.is_none() && g.shortfall_in.is_none(), "{g:?}");
    }
}

#[test]
fn a_moved_cumbersome_unit_keeps_an_out_of_range_gun_reason() {
    let (st, mut statics) = line();
    statics[0].cumbersome = true;
    statics[0].shoot = vec![gun("rifle", 4, 24), gun("pistol", 2, 6)];
    let t = vec![Input::Begin,
        Input::Placed { pose: None, free: false, at: vec![[-4.05 * IN2M, 0.0, 0.0]], trails: Vec::new() },
        intent(ADVANCE)];
    let (_, _, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    let r = refusal.expect("cumbersome refusal detail");
    let rifle = r.guns.iter().find(|g| g.weapon == "rifle").expect("rifle row");
    let pistol = r.guns.iter().find(|g| g.weapon == "pistol").expect("pistol row");
    assert_eq!(rifle.why, "Cumbersome: a moved, so it cannot shoot this activation", "{:?}", r.guns);
    assert_eq!(pistol.why, "out of range", "{:?}", r.guns);
    assert!((pistol.range_in.unwrap() - 6.0).abs() < 1e-6, "{pistol:?}");
}

#[test]
fn a_moved_cumbersome_unit_without_sight_keeps_the_sight_reason() {
    let (mut st, mut statics) = line();
    statics[0].cumbersome = true;
    statics[0].shoot = vec![gun("rifle", 4, 24)];
    let mut los = st.los.clone();
    los[0] = Some(Rc::new(HashMap::from([("b".to_string(), false)])));
    st.los = los;
    st.los_pairs = None;
    let t = vec![Input::Begin,
        Input::Placed { pose: None, free: false, at: vec![[-4.05 * IN2M, 0.0, 0.0]], trails: Vec::new() },
        intent(ADVANCE)];
    let mut s = seams();
    s.sighting = false;
    let (_, _, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::absent(), s, &t, true);
    let r = refusal.expect("cumbersome refusal detail");
    assert_eq!(r.guns.len(), 1, "{:?}", r.guns);
    assert_eq!(r.guns[0].why, "no line of sight", "{:?}", r.guns);
}

/// Sighting off still reads the gate's Ranged Shrouding cut: 18" rifle becomes 12" at a 14.05" gap.
#[test]
fn a_shrouded_cut_with_sighting_off_uses_the_gate_reach() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("rifle", 4, 18)];
    statics[2].ctx.ranged_shrouding = true;
    statics[2].ctx.ranged_shroud_penalty_in = 6.0;
    statics[2].ctx.ranged_shroud_floor_in = 6.0;
    statics[2].ctx.ranged_shroud_name = "Ranged Shrouding";
    let mut s = seams();
    s.sighting = false;
    let t = vec![Input::Begin,
        Input::Placed { pose: None, free: false, at: vec![[-4.05 * IN2M, 0.0, 0.0]], trails: Vec::new() },
        intent(ADVANCE)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), s, &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("out of range detail");
    assert_eq!(r.guns.len(), 1, "{:?}", r.guns);
    let g = &r.guns[0];
    assert_eq!((g.weapon.as_str(), g.why.as_str()), ("rifle", "out of range"), "{g:?}");
    assert!((g.range_in.unwrap() - 12.0).abs() < 1e-6, "{g:?}");
    assert!((g.distance_in.unwrap() - 14.05).abs() < 0.01, "{g:?}");
    assert!((g.shortfall_in.unwrap() - 2.05).abs() < 0.01, "{g:?}");
    assert_eq!(g.cut, "Ranged Shrouding", "{g:?}");
}

/// A live range mark adds after the shroud floor: 9" pistol floors to 6", +6" = 12" at a 13" gap.
#[test]
fn a_shrouded_range_mark_adds_after_the_floor_in_the_row() {
    let (mut st, mut statics) = line();
    statics[0].shoot = vec![gun("pistol", 2, 9)];
    statics[2].ctx.ranged_shrouding = true;
    statics[2].ctx.ranged_shroud_penalty_in = 6.0;
    statics[2].ctx.ranged_shroud_floor_in = 6.0;
    statics[2].ctx.ranged_shroud_name = "Ranged Shrouding";
    st.positions[2] = vec![[15.0 * IN2M, 0.0, 0.0], [15.0 * IN2M, 0.0, 2.5 * IN2M]];
    st.buffs[2] = vec![range_mark()];
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("out of range detail");
    assert_eq!(r.guns.len(), 1, "{:?}", r.guns);
    let g = &r.guns[0];
    assert_eq!((g.weapon.as_str(), g.why.as_str()), ("pistol", "out of range"), "{g:?}");
    assert!((g.range_in.unwrap() - 12.0).abs() < 1e-6, "{g:?}");
    assert!((g.distance_in.unwrap() - 13.0).abs() < 0.01, "{g:?}");
    assert!((g.shortfall_in.unwrap() - 1.0).abs() < 0.01, "{g:?}");
    assert_eq!(g.cut, "Ranged Shrouding", "{g:?}");
}

/// Equal shortfalls keep both guns; ordering is the table's, not the core's.
#[test]
fn equal_shortfalls_keep_both_guns() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("zeta", 2, 6), gun("alpha", 2, 6)];
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, _, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    let r = refusal.expect("out of range detail");
    let mut names: Vec<_> = r.guns.iter().map(|g| g.weapon.as_str()).collect();
    names.sort_unstable();
    assert_eq!(names, ["alpha", "zeta"]);
}

/// The detail never decides: the old `volley_shots` answer (step and every `shots` row) is unchanged.
#[test]
fn the_refusal_detail_never_changes_the_answer() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("short", 2, 6), gun("long", 0, 12)];
    let t = vec![Input::Begin, intent(HOLD)];
    let (old_step, old_shots) = volley_shots(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    let (step, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(refusal.is_some());
    assert_eq!(format!("{old_step:?}"), format!("{step:?}"));
    assert_eq!(old_shots, shots);
}


// ---- Round three red cases: one owner, rows from the volley's own checks ----

/// Aircraft 10" away, an ordinary 20" rifle and a spent 24" Limited missile: the rifle's cut reach is 8",
/// so it is 2" short (not "no attacks"); the spent missile is spent.
#[test]
fn aircraft_cut_measures_the_rifle_from_its_own_model() {
    let (mut st, mut statics) = line();
    let mut missile = gun("Missile", 2, 24);
    missile.limited = true;
    statics[0].shoot = vec![gun("rifle", 2, 20), missile];
    Rc::make_mut(&mut st.limited_used)[0] = vec!["Missile".into()];
    st.aircraft[2] = true;
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("refusal detail");
    let rifle = r.guns.iter().find(|g| g.weapon == "rifle").expect("rifle row");
    assert_eq!(rifle.why, "out of range", "{:?}", r.guns);
    assert!((rifle.range_in.unwrap() - 8.0).abs() < 1e-6, "{:?}", rifle);
    assert!((rifle.shortfall_in.unwrap() - 2.0).abs() < 1e-6, "{:?}", rifle);
    assert!(r.guns.iter().any(|g| g.weapon == "Missile" && g.why == "Limited: used up"), "{:?}", r.guns);
}

/// A firing 24" rifle at 10" still records the 6" flamer it dropped: fired guns + rows = all guns.
#[test]
fn a_firing_volley_still_records_the_dropped_gun() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("rifle", 2, 24), gun("flamer", 2, 6)];
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().any(|s| s.weapon == "rifle" && s.attacks > 0), "{shots:?}");
    let r = refusal.expect("the dropped gun's row");
    assert_eq!(r.guns.len(), 1, "{:?}", r.guns);
    assert_eq!((r.guns[0].weapon.as_str(), r.guns[0].why.as_str()), ("flamer", "out of range"), "{:?}", r.guns);
}

/// A joined hero 13" away with a 24" gun and its host 11" away with an 18" gun, against an Aircraft: both
/// are out of reach after the -12" cut; each row measures its own model's reach, gap, shortfall and cut.
#[test]
fn a_joined_hero_aircraft_case_is_measured_from_each_model() {
    let (mut st, mut statics) = volley_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.alive[3] = 0;
    st.positions[3].clear();
    st.wounds[3].clear();
    Rc::make_mut(&mut st.radii)[3].clear();
    statics[0].shoot = vec![gun("hostgun", 2, 18)];
    statics[1].shoot = vec![gun("herogun", 2, 24)];
    statics[1].model_count = 1;
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.positions[1] = vec![[-2.0 * IN2M, 0.0, 0.0]];
    st.positions[2] = vec![[13.0 * IN2M, 0.0, 0.0], [13.0 * IN2M, 0.0, 2.5 * IN2M]];
    st.aircraft[2] = true;
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("refusal detail");
    assert_eq!(r.guns.len(), 2, "{:?}", r.guns);
    let hero = r.guns.iter().find(|g| g.weapon == "herogun").expect("hero row");
    let host = r.guns.iter().find(|g| g.weapon == "hostgun").expect("host row");
    assert_eq!((hero.why.as_str(), host.why.as_str()), ("out of range", "out of range"), "{:?}", r.guns);
    assert!((hero.range_in.unwrap() - 12.0).abs() < 1e-6 && (hero.distance_in.unwrap() - 13.0).abs() < 0.01
        && (hero.shortfall_in.unwrap() - 1.0).abs() < 0.01, "{hero:?}");
    assert!((host.range_in.unwrap() - 6.0).abs() < 1e-6 && (host.distance_in.unwrap() - 11.0).abs() < 0.01
        && (host.shortfall_in.unwrap() - 5.0).abs() < 0.01, "{host:?}");
    assert_eq!((hero.cut.as_str(), host.cut.as_str()), ("Aircraft -12\"", "Aircraft -12\""), "{:?}", r.guns);
}

/// A spent 24" missile and a ready 6" flamer 10" away: the flamer is 4" short and comes first; the spent
/// missile is named after it, not returned alone.
#[test]
fn spent_and_short_guns_name_the_short_gun_first() {
    let (mut st, mut statics) = line();
    let mut missile = gun("Missile", 2, 24);
    missile.limited = true;
    statics[0].shoot = vec![missile, gun("flamer", 2, 6)];
    Rc::make_mut(&mut st.limited_used)[0] = vec!["Missile".into()];
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("refusal detail");
    assert_eq!(r.guns.len(), 2, "{:?}", r.guns);
    let flamer = r.guns.iter().find(|g| g.weapon == "flamer").expect("flamer row");
    let missile = r.guns.iter().find(|g| g.weapon == "Missile").expect("missile row");
    assert_eq!((flamer.why.as_str(), missile.why.as_str()), ("out of range", "Limited: used up"), "{:?}", r.guns);
    assert!((flamer.shortfall_in.unwrap() - 4.0).abs() < 1e-6, "{flamer:?}");
}

/// Split fire aims two guns at two targets: each row names the target of its own group.
#[test]
fn split_targets_keep_their_own_rows_and_targets() {
    let (mut st, mut statics) = line();
    st.alive[3] = 1;
    st.positions[3] = vec![[0.0, 0.0, 30.0 * IN2M]];
    st.wounds[3] = vec![1];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    statics[3].model_count = 1;
    statics[3].wounds_max = vec![1];
    statics[3].ctx.defense = 4;
    statics[0].shoot = vec![gun("short", 2, 6), gun("long", 2, 24), gun("s2", 2, 12)];
    let aim = vec![
        crate::io::SplitShot { member: "a".into(), weapon: "short".into(), target: "b".into() },
        crate::io::SplitShot { member: "a".into(), weapon: "long".into(), target: "bh".into() },
    ];
    let t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: Some(aim),
        charge: None, no_step: true, no_defender_step: false, teleport: None }];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("split refusal rows");
    assert_eq!(r.guns.len(), 3, "{:?}", r.guns);
    let short = r.guns.iter().find(|g| g.weapon == "short").expect("short row");
    let long = r.guns.iter().find(|g| g.weapon == "long").expect("long row");
    let unassigned = r.guns.iter().find(|g| g.weapon == "s2").expect("unassigned row");
    assert_eq!((short.target.as_str(), long.target.as_str()), ("b", "bh"), "{:?}", r.guns);
    assert_eq!((short.why.as_str(), long.why.as_str()), ("out of range", "out of range"), "{:?}", r.guns);
    assert!((short.shortfall_in.unwrap() - 4.0).abs() < 0.2, "{short:?}");
    assert!((long.shortfall_in.unwrap() - 4.0).abs() < 0.2, "{long:?}");
    assert!(unassigned.target.is_empty(), "{unassigned:?}");
    assert_eq!(unassigned.why, "no target chosen", "{unassigned:?}");
    assert!(unassigned.range_in.is_none() && unassigned.distance_in.is_none() && unassigned.shortfall_in.is_none(), "{unassigned:?}");
}

/// A sight gate stops the whole volley: every living gun is named with the gate's own reason, not left out.
#[test]
fn a_blocked_whole_volley_records_every_living_gun() {
    let (mut st, mut statics) = line();
    statics[0].shoot = vec![gun("rifle", 2, 24), gun("pistol", 1, 12)];
    let mut los = st.los.clone();
    los[0] = Some(Rc::new(HashMap::from([("b".to_string(), false)])));
    st.los = los;
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("blocked volley refusal");
    assert_eq!(r.guns.len(), 2, "{:?}", r.guns);
    for g in &r.guns {
        assert_eq!((g.target.as_str(), g.why.as_str()), ("b", "no line of sight"), "{g:?}");
        assert!(g.range_in.is_none() && g.distance_in.is_none() && g.shortfall_in.is_none(), "{g:?}");
        assert!(g.cut.is_empty() && !g.hold_lost, "{g:?}");
    }
}

/// A visible model outside the reach is not reported as unseen: near target hidden, far target visible.
#[test]
fn a_visible_model_out_of_range_is_not_reported_as_unseen() {
    let (mut st, mut statics) = line();
    statics[0].shoot = vec![gun("rifle", 2, 12)];
    st.positions[2] = vec![[13.0 * IN2M, 0.0, 0.0], [15.0 * IN2M, 0.0, 2.5 * IN2M]];
    st.alive[2] = 2;
    st.wounds[2] = vec![1, 1];
    Rc::make_mut(&mut st.radii)[2] = vec![IN2M, IN2M];
    statics[2].model_count = 2;
    statics[2].wounds_max = vec![1, 1];
    st.alive[3] = 1;
    st.positions[3] = vec![[6.5 * IN2M, 0.0, 0.0]];
    st.wounds[3] = vec![1];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    statics[3].model_count = 1;
    statics[3].wounds_max = vec![1];
    let t = vec![Input::Begin, intent(HOLD)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
    let r = refusal.expect("refusal detail");
    assert_eq!(r.guns.len(), 1, "{:?}", r.guns);
    let g = &r.guns[0];
    assert_eq!((g.weapon.as_str(), g.why.as_str()), ("rifle", "no target model in range, arc and sight"), "{g:?}");
    assert!(g.range_in.is_some() && g.distance_in.is_some() && g.shortfall_in.is_none(), "{g:?}");
}

/// A step the core refuses returns no gun rows: the refusal is the step's own reason.
#[test]
fn a_refused_step_has_no_gun_rows() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("short", 2, 6)];
    let t = vec![Input::Begin, intent(HOLD), intent(HOLD)];
    let (step, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
    assert!(matches!(step, crate::activation::ActStep::Refused { .. }), "{step:?}");
    assert!(shots.is_empty(), "{shots:?}");
    assert!(refusal.is_none(), "{refusal:?}");
}

/// With the sighting seam off the volley still measures the printed reach after the landing, not 0".
#[test]
fn sighting_off_still_measures_the_reach() {
    let (st, mut statics) = line();
    statics[0].shoot = vec![gun("rifle", 4, 12)];
    let mut s = seams();
    s.sighting = false;
    let t = vec![Input::Begin,
        Input::Placed { pose: None, free: false, at: vec![[-4.05 * IN2M, 0.0, 0.0]], trails: Vec::new() },
        intent(ADVANCE)];
    let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), s, &t, true);
    assert!(shots.is_empty(), "{shots:?}");
    let r = refusal.expect("sighting-off refusal detail");
    assert_eq!(r.guns.len(), 1, "{:?}", r.guns);
    let g = &r.guns[0];
    assert_eq!((g.weapon.as_str(), g.why.as_str()), ("rifle", "out of range"));
    assert!((g.range_in.unwrap() - 12.0).abs() < 1e-6, "{g:?}");
    assert!((g.distance_in.unwrap() - 14.05).abs() < 0.01, "{g:?}");
    assert!((g.shortfall_in.unwrap() - 2.05).abs() < 0.01, "{g:?}");
}

fn assert_cover(st: &State, statics: &[UnitStatic], shots: &[crate::dice::VolleyShot], rows: &[crate::shot_refusal::RefusalGun], label: &str) {
    let mut fired = 0;
    let mut expected = 0;
    let members = std::iter::once(0usize).chain(st.attached[0].iter().copied()).filter(|&m| st.alive[m] > 0);
    for mi in members {
        let um = &statics[st.roster.profile[mi]];
        expected += um.shoot.len();
        for pi in 0..um.shoot.len() {
            let fired_here = shots.iter().any(|s| s.member == st.roster.keys[mi] && s.index == pi && s.attacks > 0);
            if fired_here { fired += 1; continue; }
            let row = rows.iter().find(|g| g.member == st.roster.keys[mi] && g.index == pi)
                .unwrap_or_else(|| panic!("{label}: one row per silent gun: mi={mi} key={} pi={pi} weapon={} rows={rows:?} shots={shots:?}", st.roster.keys[mi], um.shoot[pi].name));
            assert!(!row.why.is_empty(), "{label}: empty reason {row:?}");
        }
    }
    assert_eq!(fired + rows.len(), expected, "{label}: fired + rows = all guns: shots={shots:?} rows={rows:?}");
}

fn random_guns(next: &mut impl FnMut() -> usize, n: usize, prefix: &str) -> Vec<ShootProfile> {
    (0..n).map(|j| {
        let mut p = gun(&format!("{prefix}{j}"), 1 + (next() % 3) as i64, 4 + (next() % 27) as i64);
        p.limited = next().is_multiple_of(3);
        p
    }).collect()
}

/// Round-four proof: 200 boards across the feature shapes (multi-model, Caster Group, Regiments block,
/// Rush, Takedown Shot, split fire) obey the same invariant: fired guns + rows = every gun of every living member.
#[test]
fn random_boards_cover_the_feature_shapes() {
    let mut seed = 0xfeed_face_1234_5678u64;
    let mut next = || { seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407); (seed >> 33) as usize };
    let (mut blocked, mut unassigned, mut combined) = (0, 0, 0);
    for i in 0..200 {
        let (mut st, mut statics) = line();
        let shape = i % 8;
        let mut t = vec![Input::Begin, intent(HOLD)];
        match shape {
            0 => {
                let models = 1 + next() % 3;
                let mut p = st.profiles.list[0].clone();
                p.model_count = models as i64;
                p.wounds_max = vec![1; models];
                let mut list = st.profiles.list.clone();
                list[0] = p;
                st.profiles = Rc::new(Profiles { list, index: Default::default() });
                statics[0].model_count = models as i64;
                statics[0].wounds_max = vec![1; models];
                st.alive[0] = models as i64;
                st.positions[0] = (0..models).map(|k| [k as f64 * 1.5 * IN2M, 0.0, 0.0]).collect();
                st.wounds[0] = vec![1; models];
                Rc::make_mut(&mut st.radii)[0] = vec![IN2M; models];
                let n = 1 + next() % 3;
                statics[0].shoot = random_guns(&mut next, n, "m");
            }
            1 => {
                let mut p = st.profiles.list[0].clone();
                p.special_rules = vec!["Caster Group".into()];
                p.caster_value = 1;
                p.model_count = 2;
                p.wounds_max = vec![1, 1];
                let mut list = st.profiles.list.clone();
                list[0] = p;
                st.profiles = Rc::new(Profiles { list, index: Default::default() });
                statics[0].model_count = 2;
                statics[0].wounds_max = vec![1, 1];
                statics[0].caster_group = true;
                statics[0].is_caster = true;
                st.alive[0] = 2;
                st.positions[0] = vec![[0.0, 0.0, 0.0], [1.5 * IN2M, 0.0, 0.0]];
                st.wounds[0] = vec![1, 1];
                Rc::make_mut(&mut st.radii)[0] = vec![IN2M; 2];
                st.caster_bearer = vec![Some(0), None, None, None];
                st.caster_committed = vec![true; 4];
                st.casts = vec![3, 0, 0, 0];
                st.command_epoch = crate::acts::CURRENT_RULES_EPOCH;
                let n = 1 + next() % 2;
                statics[0].shoot = random_guns(&mut next, n, "c");
            }
            2 => {
                let mut p = st.profiles.list[0].clone();
                p.game_system = crate::regiment::REGIMENTS.into();
                p.base_w_mm = 25.0;
                p.base_d_mm = 25.0;
                p.model_count = 3;
                p.wounds_max = vec![1, 1, 1];
                let mut list = st.profiles.list.clone();
                list[0] = p;
                st.profiles = Rc::new(Profiles { list, index: Default::default() });
                statics[0].system = crate::regiment::REGIMENTS;
                statics[0].model_count = 3;
                statics[0].wounds_max = vec![1, 1, 1];
                st.alive[0] = 3;
                st.positions[0] = vec![[0.0, 0.0, 0.0], [IN2M, 0.0, 0.0], [0.0, 0.0, IN2M]];
                st.wounds[0] = vec![1, 1, 1];
                Rc::make_mut(&mut st.radii)[0] = vec![IN2M; 3];
                st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0, 0.0, 0.0], frontage: 2, start_models: 3 }), None, None, None];
                let n = 1 + next() % 2;
                statics[0].shoot = random_guns(&mut next, n, "r");
            }
            3 => {
                st.bands[0].rush = 12.0;
                statics[0].quick_shot_active = next().is_multiple_of(2);
                let n = 1 + next() % 3;
                statics[0].shoot = random_guns(&mut next, n, "q");
                t = vec![Input::Begin,
                    Input::Placed { pose: None, free: false, at: vec![[0.0; 3]], trails: Vec::new() },
                    Input::Intent { kind: crate::sim::RUSH, shoot: Some("b".into()), split: None, charge: None,
                        no_step: true, no_defender_step: false, teleport: None }];
            }
            4 => {
                let mut p = gun("Takedown Shot", 1, 24);
                p.extra_attack_q = 2;
                let mut guns = vec![p];
                let n = next() % 2;
                guns.extend(random_guns(&mut next, n, "t"));
                statics[0].shoot = guns;
                let spent = if next().is_multiple_of(2) { vec!["Takedown Shot".to_string()] } else { Vec::new() };
                Rc::make_mut(&mut st.feats_used)[0] = spent;
            }
            5 => {
                statics[0].shoot = random_guns(&mut next, 3, "s");
                st.alive[3] = 1;
                st.positions[3] = vec![[0.0, 0.0, (20 + next() % 15) as f64 * IN2M]];
                st.wounds[3] = vec![1];
                Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
                statics[3].model_count = 1;
                statics[3].wounds_max = vec![1];
                statics[3].ctx.defense = 4;
                let aim = vec![
                    crate::io::SplitShot { member: "a".into(), weapon: "s0".into(), target: "b".into() },
                    crate::io::SplitShot { member: "a".into(), weapon: "s1".into(), target: "bh".into() },
                ];
                t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: Some(aim),
                    charge: None, no_step: true, no_defender_step: false, teleport: None }];
            }
            6 => {
                statics[0].shoot = vec![gun("w0", 2, 24), gun("w1", 2, 24)];
                let mut los = st.los.clone();
                los[0] = Some(Rc::new(HashMap::from([("b".to_string(), false)])));
                st.los = los;
            }
            7 => {
                statics[0].shoot = vec![gun("v", 2, 12)];
                st.positions[2] = vec![[13.0 * IN2M, 0.0, 0.0], [15.0 * IN2M, 0.0, 2.5 * IN2M]];
                st.alive[2] = 2;
                st.wounds[2] = vec![1, 1];
                Rc::make_mut(&mut st.radii)[2] = vec![IN2M, IN2M];
                statics[2].model_count = 2;
                statics[2].wounds_max = vec![1, 1];
                st.alive[3] = 1;
                st.positions[3] = vec![[6.5 * IN2M, 0.0, 0.0]];
                st.wounds[3] = vec![1];
                Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
                statics[3].model_count = 1;
                statics[3].wounds_max = vec![1];
            }
            _ => unreachable!(),
        }
        let (step, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
        assert!(!matches!(step, crate::activation::ActStep::Refused { .. }), "shape {shape} refused: {step:?}");
        let rows = refusal.map_or(Vec::new(), |r| r.guns);
        assert_cover(&st, &statics, &shots, &rows, &format!("shape {shape} board {i}"));
        if shape == 5 {
            for g in &rows {
                if g.weapon == "s2" {
                    assert!(g.target.is_empty(), "unassigned split row has no invented target: {g:?}");
                    assert_eq!(g.why, "no target chosen", "{g:?}");
                    unassigned += 1;
                } else {
                    let want = if g.weapon == "s0" { "b" } else { "bh" };
                    assert_eq!(g.target, want, "split row keeps its target: {g:?}");
                }
            }
        }
        if shape == 6 && !rows.is_empty() && rows.iter().all(|g| g.why == "no line of sight") { blocked += 1; }
        if shape == 7 && rows.iter().any(|g| g.why == "no target model in range, arc and sight") { combined += 1; }
    }
    assert!(blocked >= 5, "blocked whole-volley boards: {blocked}");
    assert!(unassigned >= 5, "unassigned split rows: {unassigned}");
    assert!(combined >= 5, "visible-out-of-reach boards: {combined}");
}

/// Parity proof: about 200 random boards agree with the volley's own answer. Fired guns plus refusal rows
/// cover every gun of every living member; a dropped row has a reason. RED: one dropped push loses a gun.
#[test]
fn random_boards_agree_with_the_volley_answer() {
    let mut seed = 0x1234_5678_9abc_def0u64;
    let mut next = || { seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407); (seed >> 33) as usize };
    for _ in 0..200 {
        let (mut st, mut statics) = line();
        st.positions[2] = vec![[30.0 * IN2M, 0.0, 0.0], [30.0 * IN2M, 0.0, 2.5 * IN2M]];
        let mut weapons = Vec::new();
        let mut spent = Vec::new();
        for j in 0..1 + next() % 3 {
            let mut p = gun(&format!("g{j}"), 1 + (next() % 3) as i64, 4 + (next() % 27) as i64);
            p.limited = next().is_multiple_of(3);
            if p.limited && next().is_multiple_of(2) { spent.push(p.name.clone()); }
            weapons.push(p);
        }
        statics[0].shoot = weapons;
        Rc::make_mut(&mut st.limited_used)[0] = spent;
        let host_x = (next() % 30) as f64;
        st.positions[0] = vec![[host_x * IN2M, 0.0, 0.0]];
        let join = next().is_multiple_of(2);
        if join {
            let mut hero_weapons = Vec::new();
            let mut hero_spent = Vec::new();
            for j in 0..1 + next() % 2 {
                let mut p = gun(&format!("h{j}"), 1 + (next() % 3) as i64, 4 + (next() % 27) as i64);
                p.limited = next().is_multiple_of(3);
                if p.limited && next().is_multiple_of(2) { hero_spent.push(p.name.clone()); }
                hero_weapons.push(p);
            }
            statics[1].shoot = hero_weapons;
            statics[1].model_count = 1;
            st.alive[1] = 1;
            st.positions[1] = vec![[(next() % 30) as f64 * IN2M, 0.0, 0.0]];
            st.wounds[1] = vec![1];
            Rc::make_mut(&mut st.radii)[1] = vec![IN2M];
            st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
            st.attached_to = Rc::new(vec![None, Some(0), None, None]);
            Rc::make_mut(&mut st.limited_used)[1] = hero_spent;
        }
        st.aircraft[2] = next() % 4 == 0;
        let t = vec![Input::Begin, intent(HOLD)];
        let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
        let rows = refusal.map_or(Vec::new(), |r| r.guns);
        let mut fired = 0;
        let mut expected = 0;
        for mi in std::iter::once(0usize).chain(st.attached[0].iter().copied()).filter(|&m| st.alive[m] > 0) {
            let um = &statics[st.roster.profile[mi]];
            expected += um.shoot.len();
            for (pi, p) in um.shoot.iter().enumerate() {
                let fired_here = shots.iter().any(|s| s.member == st.roster.keys[mi] && s.index == pi && s.attacks > 0);
                if fired_here { fired += 1; continue; }
                let row = rows.iter().find(|g| g.member == st.roster.keys[mi] && g.index == pi)
                    .unwrap_or_else(|| panic!("one row per silent gun: mi={mi} key={} pi={pi} weapon={} range={} attacks={} rows={:?} shots={:?} join={join} host_x={host_x}", st.roster.keys[mi], p.name, p.range, p.attacks, rows, shots));
                assert!(!row.why.is_empty(), "{row:?}");
            }
        }
        assert_eq!(fired + rows.len(), expected, "fired + rows = all guns: shots={shots:?} rows={rows:?}");
    }
}
