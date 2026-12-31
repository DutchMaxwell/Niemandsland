//! The volley_shots DOOR: the read-only query answers with the weapons the volley's own selection seam
//! (`sim::volley_member_shots`) kept, so the table's tracers and the split-fire offer read the dice's truth. Each case
//! compares the record with what the resolver then actually rolls on the same transcript (one hit roll per firing
//! weapon, in roll order, `attacks` dice each).
use super::*;
use crate::dice::{Roll, VolleyShot};
use crate::sim::tests::volley_landings::volley_line;
use crate::unit::{FatigueDebuffSpec, MindControlSpec, PiercingTagEntry, RecklessPiercingSpec, UtilityBuff};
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

/// `volley_line` with one enemy target ("b" at 12") and the joined hero removed.
fn check_line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = volley_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.alive[3] = 0;
    st.positions[3].clear();
    st.wounds[3].clear();
    Rc::make_mut(&mut st.radii)[3].clear();
    statics[2].ctx.quality = 4;
    statics[3].ctx.quality = 4;
    (indexed(st), statics)
}

fn preview(statics: &[UnitStatic], st: &State, extra: &[Input]) -> (ActStep, Vec<VolleyShot>) {
    let mut t = shoot("b");
    t.extend_from_slice(extra);
    volley_shots(statics, st, "a", &Terrain::default(), seams(), &t, true)
}

/// Drive the activation with sixes until no die remains, then query the full transcript.
fn full_shots(statics: &[UnitStatic], st: &State, extra: &[Input]) -> (ActStep, Vec<VolleyShot>) {
    let mut t = shoot("b");
    t.extend_from_slice(extra);
    for _ in 0..40 {
        match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
            ActStep::NeedRoll { faces, .. } => t.push(Faces(vec![6; faces])),
            _ => break,
        }
    }
    volley_shots(statics, st, "a", &Terrain::default(), seams(), &t, true)
}

fn assert_preview_equals_full(statics: &[UnitStatic], st: &State, extra: &[Input]) {
    let (step, shots) = preview(statics, st, extra);
    assert!(matches!(step, ActStep::Done { .. }), "{step:?}");
    assert!(!shots.is_empty() && shots.iter().all(|s| s.exact), "{shots:?}");
    let (full_step, full) = full_shots(statics, st, extra);
    assert!(matches!(full_step, ActStep::Done { .. }), "{full_step:?}");
    assert_eq!(shots, full);
}

#[test]
fn check_mode_reckless_piercing_previews_the_volley() {
    let (st, mut statics) = check_line();
    statics[0].reckless_piercing = vec![RecklessPiercingSpec { name: "Reckless Piercing".into(), roll_target: 2, ap_bonus: 1, backfire_ap: 1 }];
    assert_preview_equals_full(&statics, &st, &[]);
}

#[test]
fn check_mode_spell_drain_previews_the_volley() {
    let (mut st, mut statics) = check_line();
    statics[0].utility_buffs = vec![UtilityBuff { name: "Spell Drain".into(), range_in: 18.0, target: "enemy".into(), max_targets: 1, spell_token_drain: 2, ..Default::default() }];
    statics[2].is_caster = true;
    st.casts[2] = 3;
    assert_preview_equals_full(&statics, &st, &[]);
}

#[test]
fn check_mode_missing_morale_face_is_a_pass() {
    let mut tray = Tray::supplied_with(vec![], true);
    tray.name_next("morale");
    let faces = tray.roll(1);
    assert_eq!(faces, vec![6]);
    assert_eq!(crate::dice::faces_to_hits(&faces, 6), 1);
    assert!(tray.feed().is_some_and(|f| f.starved_at.is_none()));
}

#[test]
fn check_mode_mind_control_on_the_shooting_target_previews_the_volley() {
    let (st, mut statics) = check_line();
    statics[0].mind_control = vec![MindControlSpec { name: "Mind Control".into(), range_in: 18.0, needs_los: false, move_in: 6.0, max_targets: 1 }];
    // The target at 12" is in the rifle's 15" reach; a failed morale test moves it 6" away, out of reach.
    statics[0].shoot = vec![gun("rifle", 4, 15)];
    assert_preview_equals_full(&statics, &st, &[]);
}

#[test]
fn check_mode_mind_control_on_an_already_shaken_target_previews_the_volley() {
    let (mut st, mut statics) = check_line();
    statics[0].mind_control = vec![MindControlSpec { name: "Mind Control".into(), range_in: 18.0, needs_los: false, move_in: 6.0, max_targets: 1 }];
    statics[0].shoot = vec![gun("rifle", 4, 15)];
    st.shaken[2] = true;
    let (step, shots) = preview(&statics, &st, &[]);
    assert!(matches!(step, ActStep::Done { .. }), "{step:?}");
    assert_eq!(fired(&shots), vec![("a".into(), "rifle".into(), 4)], "{shots:?}");
    assert!(shots.iter().all(|s| s.exact), "{shots:?}");
    let answer = vec![Input::Choice { id: "mind_control:a:b".into(), option: "skip".into() }];
    let (full_step, full) = full_shots(&statics, &st, &answer);
    assert!(matches!(full_step, ActStep::Done { .. }), "{full_step:?}");
    assert_eq!(shots, full);
}

fn jump_line(sys: &str) -> (State, Vec<UnitStatic>, Terrain) {
    let (mut st, mut statics) = check_line();
    Rc::get_mut(&mut st.profiles).expect("owned").list[0].game_system = sys.into();
    st.positions[0] = vec![[1.0 * crate::IN2M, 4.0 * crate::IN2M, 1.5 * crate::IN2M]];
    st.positions[2] = vec![[-4.5 * crate::IN2M, 0.0, 1.5 * crate::IN2M], [-4.5 * crate::IN2M, 0.0, 3.0 * crate::IN2M]];
    Rc::make_mut(&mut st.radii)[2] = vec![crate::IN2M; 2];
    statics[0].shoot = vec![gun("rifle", 4, 24)];
    let t = crate::terrain::tier_board_for_test(4, 4, (0..16).map(|i| if i % 4 >= 2 { 4.0 } else { 0.0 }).collect(), Vec::new());
    (st, statics, t)
}

fn jump_transcript() -> Vec<Input> {
    vec![
        Begin,
        Input::Placed { pose: None, free: false, at: vec![[-crate::IN2M, 0.0, 1.5 * crate::IN2M]], trails: Vec::new() },
        Input::Intent { kind: ADVANCE, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
    ]
}

fn finish_all_sixes(statics: &[UnitStatic], st: &State, terrain: &Terrain, s: Seams, mut t: Vec<Input>) -> (ActStep, Vec<Input>) {
    for _ in 0..40 {
        match step_activation(statics, st, "a", terrain, s, &t, true) {
            ActStep::NeedRoll { faces, .. } => t.push(Faces(vec![6; faces])),
            other => return (other, t),
        }
    }
    panic!("the activation did not settle: {t:?}");
}

#[test]
fn check_mode_a_pending_jump_lands_and_previews_the_volley() {
    for sys in ["gff", "aofs"] {
        let (st, statics, terrain) = jump_line(sys);
        let s = Seams { moved_shoot: true, ..seams() };
        let first = step_activation(&statics, &st, "a", &terrain, s, &jump_transcript(), true);
        assert!(matches!(first, ActStep::NeedRoll { kind: "jump", .. }), "{sys}: {first:?}");
        let (step, shots) = volley_shots(&statics, &st, "a", &terrain, s, &jump_transcript(), true);
        assert!(matches!(step, ActStep::Done { .. }), "{sys}: {step:?}");
        assert_eq!(fired(&shots), vec![("a".into(), "rifle".into(), 4)], "{sys}: {shots:?}");
        assert!(shots.iter().all(|s| s.exact), "{sys}: {shots:?}");
        let (full_step, full_transcript) = finish_all_sixes(&statics, &st, &terrain, s, jump_transcript());
        assert!(matches!(full_step, ActStep::Done { .. }), "{sys}: {full_step:?}");
        let (_, full) = volley_shots(&statics, &st, "a", &terrain, s, &full_transcript, true);
        assert_eq!(shots, full, "{sys}");
    }
}

#[test]
fn check_mode_fatigue_debuff_previews_the_volley() {
    let (st, mut statics) = check_line();
    statics[0].fatigue_debuff = vec![FatigueDebuffSpec { name: "Fatigue Debuff".into(), range_in: 18.0, needs_los: false, effect: "fatigue".into() }];
    assert_preview_equals_full(&statics, &st, &[]);
}

fn mend_line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = check_line();
    statics[0].mend_active = true;
    statics[0].wounds_max = vec![1];
    statics[1].wounds_max = vec![4];
    statics[1].is_hero = true;
    st.wounds[1] = vec![2];
    (st, statics)
}

/// The dice before a volley, here to heal and to place a marker, are none of its rolls; those count from 0.
#[test]
fn the_dice_before_a_volley_are_none_of_its_rolls() {
    let (st, mut statics) = mend_line();
    statics[0].piercing_tags = vec![PiercingTagEntry { name: "Piercing Spotter".into(), markers: 1, range_in: 30.0, needs_los: false, place_roll: 4 }];
    let (mut t, mut strikes) = (shoot("b"), Vec::new());
    while let ActStep::NeedRoll { faces, strike, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
        t.push(Faces(vec![6; faces]));
        strikes.push(strike);
    }
    assert!(strikes.len() > 3, "fixture: no volley: {strikes:?}");
    assert_eq!(strikes, (0..strikes.len()).map(|i| i.checked_sub(2)).collect::<Vec<_>>());
}

#[test]
fn check_mode_mend_previews_the_volley() {
    let (st, statics) = mend_line();
    assert_preview_equals_full(&statics, &st, &[]);
}

#[test]
fn check_mode_precision_spotter_previews_the_volley() {
    let (st, mut statics) = check_line();
    statics[0].utility_buffs = vec![UtilityBuff { name: "Precision Spotter".into(), bonus: "per_removed_marker".into(), markers: 1, place_roll: 4, range_in: 30.0, target: "enemy".into(), max_targets: 1, ..Default::default() }];
    assert_preview_equals_full(&statics, &st, &[]);
}

#[test]
fn check_mode_piercing_spotter_previews_the_volley() {
    let (st, mut statics) = check_line();
    statics[0].piercing_tags = vec![PiercingTagEntry { name: "Piercing Spotter".into(), markers: 1, range_in: 30.0, needs_los: false, place_roll: 4 }];
    assert_preview_equals_full(&statics, &st, &[]);
}

#[test]
fn check_mode_out_of_range_target_still_fires_nothing() {
    let (st, mut statics) = check_line();
    statics[0].shoot = vec![gun("rifle", 4, 6)];
    let (step, shots) = preview(&statics, &st, &[]);
    let ActStep::Done { volley_fired, .. } = step else { panic!("out of range: {step:?}") };
    assert!(!volley_fired, "{shots:?}");
    assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
}

#[test]
fn check_mode_unanswered_mend_question_still_lists_the_volley() {
    let (st, mut statics) = mend_line();
    statics[0].wounds_max = vec![2];
    let probe = vec![Input::Choice { id: "tag_target:a:Mend".into(), option: String::new() }];
    let (step, shots) = preview(&statics, &st, &probe);
    assert!(matches!(step, ActStep::NeedChoice { ref id, .. } if id == "tag_target:a:Mend"), "{step:?}");
    assert!(!shots.is_empty() && shots.iter().all(|s| s.exact), "{shots:?}");
    let answer = vec![Input::Choice { id: "tag_target:a:Mend".into(), option: "ah#0#2#4".into() }];
    let (full_step, full) = full_shots(&statics, &st, &answer);
    assert!(matches!(full_step, ActStep::Done { .. }), "{full_step:?}");
    assert_eq!(shots, full);
}
