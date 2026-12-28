//! A player's own Dangerous Terrain wounds wait for the end of the activation from `PENDING_EPOCH_DANGEROUS_MORALE_END`
//! (GF / AoF Core Rules v3.6.1, Dangerous Terrain and Morale). Below 244 the core rolled that morale test inside the move.

use super::*;
use crate::acts::{PENDING_EPOCH_DANGEROUS_MORALE_END as NEW, PENDING_EPOCH_TURNED_OVAL_BASE as OLD};
use crate::activation::{step_activation, ActStep, Input};

fn seams(epoch: u32) -> Seams {
    Seams {
        rules_epoch: epoch,
        tray_exact: true,
        hero_attach: true,
        hero_last: true,
        consolidate: true,
        dangerous_end_morale: true,
        ..Seams::default()
    }
}

fn play(epoch: u32, no_step: bool, ones: usize) -> (ActStep, Vec<(String, usize)>) {
    let (st, statics) = dangerous_line();
    let board = dangerous_bar_board();
    let at: Vec<[f64; 3]> = st.positions[0].iter().map(|p| [p[0] + 6.0 * IN2M, p[1], p[2]]).collect();
    let trails: Vec<Vec<[f64; 2]>> = st.positions[0]
        .iter()
        .zip(&at)
        .map(|(p, q)| vec![[p[0], p[2]], [q[0], q[2]]])
        .collect();
    let mut tape = vec![
        Input::Begin,
        Input::Placed { at, trails, pose: None, free: false },
        Input::Intent {
            kind: ADVANCE,
            shoot: None,
            split: None,
            charge: None,
            no_step,
            no_defender_step: false,
            teleport: None,
        },
    ];
    let rolled = std::cell::RefCell::new(Vec::new());
    for _ in 0..64 {
        match step_activation(&statics, &st, "a", &board, seams(epoch), &tape, true) {
            ActStep::NeedRoll { faces, kind, .. } => {
                rolled.borrow_mut().push((kind.to_string(), faces));
                tape.push(Input::Faces(
                    (0..faces)
                        .map(|k| if kind == "dangerous" && k < ones { 1 } else { 6 })
                        .collect(),
                ));
            }
            other => return (other, rolled.into_inner()),
        }
    }
    panic!("activation did not settle: {tape:?}");
}

fn morale(rolled: &[(String, usize)]) -> usize {
    rolled.iter().filter(|r| r.0 == "morale").count()
}

#[test]
fn a_players_own_dangerous_morale_waits_for_the_table_from_244() {
    let mut old_dangerous = Vec::new();
    for no_step in [true, false] {
        let (old_end, old_rolled) = play(OLD, no_step, 2);
        assert!(matches!(old_end, ActStep::Done { .. }), "old leg resolves: {old_end:?}");
        assert_eq!(morale(&old_rolled), 1, "the old core rolls the own morale test during the move (no_step={no_step})");
        old_dangerous = old_rolled.iter().filter(|r| r.0 == "dangerous").map(|r| r.1).collect();
        assert!(!old_dangerous.is_empty(), "the move takes its Dangerous test");
    }

    let (new_end, new_rolled) = play(NEW, true, 2);
    let ActStep::Done { state, .. } = new_end else { panic!("the new leg resolves: {new_end:?}") };
    assert_eq!(
        new_rolled.iter().filter(|r| r.0 == "dangerous").map(|r| r.1).collect::<Vec<_>>(),
        old_dangerous,
        "the player's move still takes its Dangerous test"
    );
    assert_eq!(state.alive[0], 2, "the Dangerous wounds still land");
    assert_eq!(morale(&new_rolled), 0, "the player's own morale test is the table's, at the end of the activation");

    let (auto_end, auto_rolled) = play(NEW, false, 2);
    assert!(matches!(auto_end, ActStep::Done { .. }), "the computer path resolves: {auto_end:?}");
    assert_eq!(morale(&auto_rolled), 1, "the computer path still rolls its own morale test once");
}
