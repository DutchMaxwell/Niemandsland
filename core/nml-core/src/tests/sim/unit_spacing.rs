//! GF and AoF Core Rules v3.6.1, General Movement: a unit comes within 1" of another unit only when it charges. From
//! `EPOCH_199_MARK_GRANTS` the step names an Advance or Rush that ends closer, and the move stands.
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;
use crate::terrain::Terrain;

/// Bases 1" in radius: "a" (two models) with its joined Hero "ah" 4" behind it on z, "b" (player 2) at `b_x`, "bh" off the table.
fn board(a_x: f64, b_x: f64) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = buff_line();
    st.player = vec![1, 1, 2, 2];
    st.positions = vec![
        vec![[a_x * IN2M, 0.0, 0.0], [a_x * IN2M, 0.0, 0.0]],
        vec![[a_x * IN2M, 0.0, 4.0 * IN2M]],
        vec![[b_x * IN2M, 0.0, 0.0]],
        vec![],
    ];
    st.radii = Rc::new(vec![vec![IN2M; 2], vec![IN2M], vec![IN2M], vec![]]);
    st.wounds = vec![vec![1; 2], vec![1], vec![1], vec![]];
    st.alive = vec![2, 1, 1, 0];
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    (st, statics)
}

/// "a" moves to `x` (its Hero to `hero`) as `kind`; the lines of this rule.
fn moved(st: &State, statics: &[UnitStatic], epoch: u32, kind: i64, x: f64, hero: [f64; 2]) -> Vec<String> {
    let at = vec![[x * IN2M, 0.0, 0.0], [x * IN2M, 0.0, 0.0], [hero[0] * IN2M, 0.0, hero[1] * IN2M]];
    let t = vec![
        Input::Begin,
        Input::Placed { pose: None, free: false, at, trails: vec![] },
        Input::Intent { kind, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None },
    ];
    let seams = Seams { rules_epoch: epoch, hero_attach: true, sighting: true, ..Seams::default() };
    match step_activation(statics, st, "a", &Terrain::default(), seams, &t, true) {
        ActStep::Done { lines, .. } => lines.into_iter().filter(|l| l.rule == "unit-spacing").map(|l| l.text).collect(),
        other => panic!("the move resolves: {other:?}"),
    }
}

fn line(other: &str) -> String {
    format!("a ends its move within 1\" of {other} without charging ({{cite}}); the move stands")
}

/// "a" starts at 0, "b" stands at 8: a gap of 2" per inch of centres, so x = 5.5 leaves 0.5".
#[test]
fn an_advance_or_rush_that_ends_within_an_inch_is_named_from_199() {
    let (st, statics) = board(0.0, 8.0);
    for kind in [ADVANCE, RUSH] {
        assert_eq!(moved(&st, &statics, NEW, kind, 5.5, [5.5, 4.0]), vec![line("b")], "kind {kind}");
        assert!(moved(&st, &statics, NEW - 1, kind, 5.5, [5.5, 4.0]).is_empty(), "as recorded, kind {kind}");
    }
    assert!(moved(&st, &statics, NEW, ADVANCE, 4.5, [4.5, 4.0]).is_empty(), "1.5\" short of it");
}

#[test]
fn a_friend_counts_and_the_nearest_unit_is_the_one_named() {
    let (mut st, mut statics) = board(0.0, 8.0);
    (st.player[2], st.positions[3], st.alive[3], st.wounds[3]) = (1, vec![[5.5 * IN2M, 0.0, -2.2 * IN2M]], 1, vec![1]);
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    statics[3].name = "c".into();
    assert_eq!(moved(&st, &statics, NEW, ADVANCE, 5.5, [5.5, 4.0]), vec![line("c")], "0.2\" to c, 0.5\" to b");
}

#[test]
fn the_joined_hero_is_part_of_the_unit() {
    let (st, statics) = board(0.0, 8.0);
    // only the Hero ends beside "b"; the unit's own models stay at the start
    assert_eq!(moved(&st, &statics, NEW, ADVANCE, 0.0, [5.5, 0.0]), vec![line("b")]);
    // the Hero beside its own unit is no neighbour
    assert!(moved(&st, &statics, NEW, ADVANCE, 1.0, [1.0, 2.0]).is_empty());
}

/// "b" stands 0.5" from "a" before the move: only coming closer is named.
#[test]
fn a_neighbour_the_unit_already_stood_beside_counts_only_when_it_comes_closer() {
    let (st, statics) = board(0.0, 2.5);
    assert!(moved(&st, &statics, NEW, ADVANCE, 0.0, [0.0, 5.0]).is_empty(), "no closer");
    assert!(moved(&st, &statics, NEW, ADVANCE, -0.3, [-0.3, 4.0]).is_empty(), "farther, still within 1\"");
    assert_eq!(moved(&st, &statics, NEW, ADVANCE, 0.3, [0.3, 4.0]), vec![line("b")], "closer");
}

#[test]
fn units_off_the_table_and_aircraft_are_not_measured() {
    for case in ["no positions", "destroyed", "Aircraft neighbour", "Aircraft mover"] {
        let (mut st, statics) = board(0.0, 8.0);
        match case {
            "no positions" => st.positions[2] = vec![],
            "destroyed" => st.alive[2] = 0,
            "Aircraft neighbour" => st.aircraft[2] = true,
            _ => st.aircraft[0] = true,
        }
        let lines = moved(&st, &statics, NEW, ADVANCE, 5.5, [5.5, 4.0]);
        assert!(lines.is_empty(), "{case}: {lines:?}");
    }
}

/// AoF: Regiments keeps its own movement rules: neither a block that moves nor a block beside the move is measured.
#[test]
fn regiments_blocks_are_not_measured() {
    for block in [0, 2] {
        let (mut st, _) = board(0.0, 8.0);
        let mut profiles = Profiles { list: st.profiles.list.clone(), index: Default::default() };
        profiles.list[block].game_system = "aofr".into();
        st.profiles = Rc::new(profiles);
        st.regiment = vec![None; st.units()];
        st.regiment[block] = Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: st.positions[block][0], frontage: 5, start_models: 2 });
        assert!(crate::regiment::block(&st, block).is_some(), "unit {block} stands as a block");
        let at = [[5.5 * IN2M, 0.0, 0.0], [5.5 * IN2M, 0.0, 0.0], [5.5 * IN2M, 0.0, 4.0 * IN2M]];
        let mut after = st.clone();
        (after.positions[0], after.positions[1]) = (at[..2].to_vec(), at[2..].to_vec());
        assert_eq!(crate::mv::legal::crowded(&st, &after, 0, None, NEW), None, "block {block}");
    }
}

/// A charge is the one move that may end closer: the friend it ends beside gets no line.
#[test]
fn a_charge_is_not_named() {
    let (mut st, statics) = board(0.0, 8.0);
    (st.player[3], st.player[2], st.positions[3], st.alive[3], st.wounds[3]) = (1, 2, vec![[6.0 * IN2M, 0.0, -2.2 * IN2M]], 1, vec![1]);
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    let at = vec![[6.0 * IN2M, 0.0, 0.0], [6.0 * IN2M, 0.0, 0.0], [6.0 * IN2M, 0.0, 4.0 * IN2M]];
    let mut t = vec![
        Input::Begin,
        Input::Placed { pose: None, free: false, at, trails: vec![] },
        Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: true, teleport: None },
    ];
    let seams = Seams { rules_epoch: NEW, hero_attach: true, sighting: true, tray_exact: true, ..Seams::default() };
    for _ in 0..30 {
        match step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![1; faces])),
            ActStep::Done { lines, .. } => {
                assert!(lines.iter().all(|l| l.rule != "unit-spacing"), "{lines:?}");
                return;
            }
            other => panic!("the charge resolves: {other:?}"),
        }
    }
    panic!("the charge never ended");
}
