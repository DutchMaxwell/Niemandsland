//! A pickup and a player drop must agree, including the joined Hero's own walk.
use super::{block_move::piece_board, charge_reach::{facing_off, put, BASE_M}, *};
use crate::{activation::{check_move, BlockPose, Check, Drop}, io::Seams,
    regiment_move::{trace::preview, Mode, Pose}, terrain::FOREST, unit::UnitStatic};

fn line(rule: &str) -> (State, Vec<UnitStatic>, Seams) {
    // Nine soldiers and the Hero fill two ranks. All four units share profile zero.
    let mut st = facing_off(10, 9, 5, [0., 1.5], 0.);
    st.player = vec![1, 2, 1, 2];
    put(&mut st, 1, 10, 5, [16., 16.], 180.);
    put(&mut st, 2, 1, 1, [3.2, 1.5], 0.);
    st.attached = Rc::new(vec![vec![2], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, Some(0), None]);
    st.command_epoch = 221;
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.; p.len()]).collect());
    let mut list = st.profiles.list.clone();
    list[0].move_bands.advance = 6.;
    list[0].move_bands.rush = 12.;
    list[0].special_rules = (!rule.is_empty()).then(|| rule.to_string()).into_iter().collect();
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let stats = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, st.command_epoch)).collect();
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    let seams = Seams { rules_epoch: st.command_epoch, ..Default::default() };
    (st, stats, seams)
}

fn pickup(inches: f64, facing_rad: f64) -> Pose {
    Pose { centre: [0., 0., (1.5 + inches) * IN2M], facing_rad }
}

#[test]
fn pickups_match_the_player_at_both_distance_gates() {
    let (st, stats, seams) = line("");
    let forest = piece_board(FOREST, &[[13., 13.]], &[], &[]);
    let clear = piece_board(0, &[], &[], &[]);
    for (mode, kind, terrain) in [(Mode::Advance, crate::sim::ADVANCE, &clear), (Mode::Rush, crate::sim::RUSH, &forest)] {
        for (inches, legal) in [(6.005, true), (6.015, false)] {
            let p = pickup(inches, 0.);
            let front = BlockPose { anchor: [0., 0., p.centre[2] + BASE_M], facing_rad: 0., ranks: None, walk: None };
            let drop = Drop { mode: kind, pose: Some(front), ..Default::default() };
            let passed = matches!(check_move(&stats, &st, 0, seams, terrain, &drop, true), Check::Ok { .. });
            assert_eq!(passed, legal, "drop {kind} {inches}");
            let reply = preview(&st, 0, &stats, terrain, [24. * IN2M; 2], mode, 0., &[p], None, seams).unwrap();
            assert_eq!(reply.reason.is_none(), passed, "pickup {kind} {inches}: {:?}", reply.reason);
            if legal { assert_eq!(reply.left_in, 0.); }
        }
    }
}

/// 3" rolled at the start: from the pending epoch on they come on top of the 6" of Difficult terrain, in the drag as in the drop.
#[test]
fn rolled_inches_come_on_top_of_the_difficult_gate() {
    let forest = piece_board(FOREST, &[[13., 13.]], &[], &[]);
    let new = crate::acts::PENDING_EPOCH_START_STEP_LIMIT;
    for (epoch, most) in [(new - 1, 6.), (new, 9.)] {
        let (mut st, stats, mut seams) = line("");
        (st.command_epoch, seams.rules_epoch) = (epoch, epoch);
        for (inches, legal) in [(most + 0.005, true), (most + 0.015, false)] {
            let p = pickup(inches, 0.);
            let front = BlockPose { anchor: [0., 0., p.centre[2] + BASE_M], facing_rad: 0., ranks: None, walk: None };
            let drop = Drop { mode: crate::sim::RUSH, pose: Some(front), bounding_in: 3.0.into(), ..Default::default() };
            let passed = matches!(check_move(&stats, &st, 0, seams, &forest, &drop, true), Check::Ok { .. });
            assert_eq!(passed, legal, "drop {epoch} {inches}");
            let reply = preview(&st, 0, &stats, &forest, [24. * IN2M; 2], Mode::Rush, 3., &[p], None, seams).unwrap();
            assert_eq!(reply.reason.is_none(), legal, "pickup {epoch} {inches}: {:?}", reply.reason);
            if legal { assert_eq!(reply.left_in, 0.); }
        }
    }
}

#[test]
fn usable_rush_before_a_leg_counts_the_host_and_hero() {
    for (rule, limit) in [("", 6.), ("Flying", 12.), ("Strider", 12.)] {
        let (st, stats, seams) = line(rule);
        for x in [12., 13.] {
            let forest = piece_board(FOREST, &[[x, 12.]], &[], &[]);
            let path = |trace: &[Pose]| preview(&st, 0, &stats, &forest, [24. * IN2M; 2], Mode::Rush, 0., trace, None, seams).unwrap();
            assert_eq!(path(&[]).left_in, limit, "{rule} {x}");
            let refused = path(&[pickup(14., 0.)]);
            assert!(refused.reason.is_some());
            assert_eq!(refused.left_in, limit);
            let pivot = path(&[pickup(0., 0.15)]);
            assert!(pivot.reason.is_none(), "{:?}", pivot.reason);
            assert_eq!(pivot.left_in, limit, "{rule} {x} spent {}", pivot.spent_in);
            assert_eq!(pivot.left_rad, 0.);
        }
    }
}

#[test]
fn pivot_after_a_clear_leg_caps_only_the_next_walk() {
    let (mut st, stats, seams) = line("");
    put(&mut st, 0, 9, 5, [0., 0.5], 0.);
    put(&mut st, 2, 1, 1, [3.2, 0.5], 0.);
    for (walked, row, left) in [(4., 14., 2.), (7., 15., 0.)] {
        // The extra width swings a file across the forest edge only during the pivot.
        let forest = piece_board(FOREST, &[[12., row]], &[], &[]);
        let straight = pickup(walked - 1., 0.);
        let turned = Pose { facing_rad: std::f64::consts::FRAC_PI_2, ..straight };
        let path = |trace: &[Pose]| preview(&st, 0, &stats, &forest, [24. * IN2M; 2], Mode::Rush, 0., trace, None, seams).unwrap();
        assert!((path(&[straight]).left_in - (12. - walked)).abs() < 1e-6);
        let pivot = path(&[straight, turned]);
        assert!(pivot.reason.is_none(), "{:?}", pivot.reason);
        assert_eq!(pivot.accepted.len(), 2);
        assert!((pivot.left_in - left).abs() < 1e-6, "left {}", pivot.left_in);
        for extra in [0., 2., 2.015] {
            let front = BlockPose { anchor: [extra * IN2M + BASE_M, 0., turned.centre[2]], facing_rad: turned.facing_rad, ranks: None, walk: None };
            let drop = Drop { mode: crate::sim::RUSH, pose: Some(front), ..Default::default() };
            let legal = matches!(check_move(&stats, &st, 0, seams, &forest, &drop, true), Check::Ok { .. });
            assert_eq!(legal, extra <= left, "drop {walked} + {extra}");
        }
    }
}
