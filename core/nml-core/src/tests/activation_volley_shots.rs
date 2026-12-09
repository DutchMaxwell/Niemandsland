//! The volley_shots DOOR: the read-only query answers with the weapons the volley's own selection seam
//! (`sim::volley_member_shots`) kept, so the table's tracers and the split-fire offer read the dice's truth. Each case
//! compares the record with what the resolver then actually rolls on the same transcript (one hit roll per firing
//! weapon, in roll order, `attacks` dice each).
use super::*;
use crate::dice::{Roll, VolleyShot};
use crate::sim::tests::volley_landings::volley_line;
use crate::unit::ShootProfile;
use std::rc::Rc;
use Input::{Begin, Faces};

fn seams() -> Seams {
    Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, sighting: true, hero_attach: true, ..Seams::default() }
}

fn shoot(target: &str) -> Vec<Input> {
    vec![Begin, Input::Intent { kind: HOLD, shoot: Some(target.into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None }]
}

fn gun(name: &str, attacks: i64, range: i64) -> ShootProfile {
    ShootProfile { name: name.into(), attacks, count: 1, range, ..Default::default() }
}

/// The query's record, then the resolver's own hit rolls on the same transcript (seeded faces, driven to the end).
fn record_and_rolls(statics: &[UnitStatic], st: &State, target: &str) -> (ActStep, Vec<VolleyShot>, Vec<Roll>, ActStep) {
    let (step, shots) = volley_shots(statics, st, "a", &Terrain::default(), seams(), &shoot(target), true);
    let (mut dice, mut rolls, mut t) = (Tray::seeded(7), Vec::new(), shoot(target));
    dice.set_zero_draws(true);
    let end = loop {
        match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
            ActStep::NeedRoll { faces, kind, count, target, owner, .. } => {
                let f = dice.roll(faces);
                rolls.push(Roll { kind, count, target, faces: f.clone(), owner });
                t.push(Faces(f));
            }
            other => break other,
        }
    };
    (step, shots, rolls, end)
}

/// The record's firing weapons (attacks > 0) as `(member, weapon, attacks)`, and the volley's hit rolls as
/// `(owner, dice)`: the two must name the same shots in the same order.
fn fired(shots: &[VolleyShot]) -> Vec<(String, String, i64)> {
    shots.iter().filter(|s| s.attacks > 0).map(|s| (s.member.clone(), s.weapon.clone(), s.attacks)).collect()
}

fn hit_rolls(rolls: &[Roll], st: &State, statics: &[UnitStatic]) -> Vec<(String, i64)> {
    let name_of = |key: &str| statics[st.roster.profile[st.roster.index[key]]].name.clone();
    let shooters = [name_of("a"), name_of("ah")];
    rolls.iter().filter(|r| r.kind == "attack" && shooters.contains(&r.owner)).map(|r| (r.owner.clone(), r.faces.len() as i64)).collect()
}

fn same_shots(statics: &[UnitStatic], st: &State, target: &str) -> Vec<VolleyShot> {
    let (step, shots, rolls, end) = record_and_rolls(statics, st, target);
    assert!(matches!(step, ActStep::NeedRoll { .. } | ActStep::Done { .. }), "{step:?}");
    assert!(matches!(end, ActStep::Done { .. }), "{end:?}");
    let name_of = |key: &str| statics[st.roster.profile[st.roster.index[key]]].name.clone();
    let rec: Vec<(String, i64)> = fired(&shots).into_iter().map(|(m, _, n)| (name_of(&m), n)).collect();
    assert_eq!(rec, hit_rolls(&rolls, st, statics), "record {shots:?} vs rolls {rolls:?}");
    assert!(shots.iter().all(|s| s.exact && s.target == target), "{shots:?}");
    shots
}

/// `volley_line`'s roster names four statics but its `profiles` list holds one; the sight seam reads each unit's profile.
fn indexed(mut st: State) -> State {
    let one = st.profiles.list[0].clone();
    st.profiles = Rc::new(crate::state::Profiles { list: vec![one; st.roster.len()], index: Default::default() });
    st
}

/// A plain rifle: one record row, one 4-dice hit roll.
#[test]
fn a_plain_volley_records_what_it_rolls() {
    let (st, statics) = volley_line();
    let st = indexed(st);
    let shots = same_shots(&statics, &st, "b");
    assert_eq!(fired(&shots), vec![("a".into(), "rifle".into(), 4)]);
}

/// A spent Limited weapon is not in the record and not rolled; the unspent pistol is both.
/// RED: the GDScript list kept a Limited weapon the core had spent (its own `is_limited_used` ledger).
#[test]
fn a_spent_limited_weapon_is_recorded_as_spent_and_not_rolled() {
    let (mut st, mut statics) = volley_line();
    let mut rifle = gun("rifle", 4, 24);
    rifle.limited = true;
    statics[0].shoot = vec![rifle, gun("pistol", 2, 24)];
    Rc::make_mut(&mut st.limited_used)[0] = vec!["rifle".to_string()];
    let st = indexed(st);
    let shots = same_shots(&statics, &st, "b");
    assert_eq!(fired(&shots), vec![("a".into(), "pistol".into(), 2)]);
    // Shoot-target door: the spent weapon's row says why it fires nothing (0 attacks), so the pick can say it.
    let spent: Vec<_> = shots.iter().filter(|s| s.weapon == "rifle").map(|s| (s.attacks, s.why)).collect();
    assert_eq!(spent, vec![(0, "Limited: used up")], "{shots:?}");
}

/// Shoot-target door: a unit whose only weapon is a spent Limited one has a record that says so, and rolls nothing.
#[test]
fn a_unit_with_only_a_spent_limited_weapon_records_why() {
    let (mut st, mut statics) = volley_line();
    let mut rifle = gun("rifle", 4, 24);
    rifle.limited = true;
    statics[0].shoot = vec![rifle];
    Rc::make_mut(&mut st.limited_used)[0] = vec!["rifle".to_string()];
    let st = indexed(st);
    let (_, shots, rolls, _) = record_and_rolls(&statics, &st, "b");
    assert_eq!(shots.iter().map(|s| (s.weapon.as_str(), s.attacks, s.why)).collect::<Vec<_>>(), vec![("rifle", 0, "Limited: used up")], "{shots:?}");
    assert!(hit_rolls(&rolls, &st, &statics).is_empty(), "{rolls:?}");
}

/// A weapon out of range is not in the record and not rolled (the target stands 12" away, the flamer reaches 6").
#[test]
fn a_weapon_out_of_range_is_neither_recorded_nor_rolled() {
    let (st, mut statics) = volley_line();
    statics[0].shoot = vec![gun("rifle", 4, 24), gun("flamer", 3, 6)];
    let st = indexed(st);
    let shots = same_shots(&statics, &st, "b");
    assert_eq!(fired(&shots), vec![("a".into(), "rifle".into(), 4)]);
    assert!(shots.iter().all(|s| s.weapon != "flamer"), "{shots:?}");
}

/// No line of sight: the target's hero stands detached and wide in front of it; the record keeps nothing that fires
/// and the resolver rolls no hit die.
#[test]
fn a_target_out_of_sight_records_and_rolls_no_shot() {
    let (mut st, statics) = volley_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[3] = vec![[6.0 * crate::IN2M, 0.0, 0.0], [6.0 * crate::IN2M, 0.0, 1.5 * crate::IN2M]];
    (st.wounds[3], st.alive[3]) = (vec![1, 1], 2);
    Rc::make_mut(&mut st.radii)[3] = vec![3.0 * crate::IN2M; 2];
    let st = indexed(st);
    let (_, shots, rolls, _) = record_and_rolls(&statics, &st, "b");
    assert!(fired(&shots).is_empty(), "{shots:?}");
    assert!(shots.iter().any(|s| s.weapon == "rifle" && s.attacks == 0 && s.models == 0), "in range, unseen: {shots:?}");
    assert!(hit_rolls(&rolls, &st, &statics).is_empty(), "{rolls:?}");
}

/// A Furious unit with a Counter rifle (melee rules) shoots exactly as recorded, and a joined hero's own gun is recorded under
/// the hero, after the host's, in roll order.
#[test]
fn furious_counter_and_a_joined_heros_gun_record_what_they_roll() {
    let (st, mut statics) = volley_line();
    statics[0].ctx.furious = true;
    statics[0].shoot[0].counter = true;
    statics[1].shoot = vec![gun("pistol", 2, 18)];
    statics[1].model_count = 1;
    statics[1].ctx.quality = 3;
    let st = indexed(st);
    let shots = same_shots(&statics, &st, "b");
    assert_eq!(fired(&shots), vec![("a".into(), "rifle".into(), 4), ("ah".into(), "pistol".into(), 2)]);
}

/// The query only reads: the state it was handed is unchanged, and asking twice answers the same.
#[test]
fn the_query_leaves_the_state_untouched() {
    let (st, statics) = volley_line();
    let st = indexed(st);
    let before = format!("{st:?}");
    let a = volley_shots(&statics, &st, "a", &Terrain::default(), seams(), &shoot("b"), true).1;
    let b = volley_shots(&statics, &st, "a", &Terrain::default(), seams(), &shoot("b"), true).1;
    assert_eq!(a, b);
    assert_eq!(format!("{st:?}"), before);
}

/// Shoot-target door: the record says WHY nothing fires at an Aircraft the cut leaves out of reach (one row with no weapon:
/// the reach after the -12" cut and the cut's name), and a weapon that fires carries its full reach and no cut. The record
/// only: the dice are unchanged.
#[test]
fn the_record_names_the_reach_and_the_cut_of_an_aircraft_target() {
    let (st, mut statics) = volley_line();
    statics[0].shoot = vec![gun("rifle", 4, 20)];
    let mut st = indexed(st);
    let plain = same_shots(&statics, &st, "b");
    assert_eq!((plain[0].attacks, plain[0].reach, plain[0].cut.as_str(), plain[0].hold_lost), (4, 20.0, "", false), "{plain:?}");
    st.aircraft[2] = true;
    let (_, shots, rolls, _) = record_and_rolls(&statics, &st, "b");
    assert_eq!(shots.len(), 1, "{shots:?}");
    assert_eq!((shots[0].weapon.as_str(), shots[0].attacks, shots[0].reach, shots[0].cut.as_str(), shots[0].why), ("", 0, 8.0, "Aircraft -12\"", "out of reach"), "{shots:?}");
    assert!(hit_rolls(&rolls, &st, &statics).is_empty(), "{rolls:?}");
}
