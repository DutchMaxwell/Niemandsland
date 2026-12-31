//! A placement before the attack (army books v3.6.1: Teleport, Ethereal) ends an inch from every other unit and on nobody's base (GF / AoF
//! Core Rules v3.6.1 p. 1, Movement), with and without a joined Hero, for the player's landing and the computer's alike.
use super::joined_allowance::seams;
use super::joined_placement::{set_down, unit, went};
use super::lent_moves::open_ground;
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW;

const NEAR: &str = "keeps its position - another unit stands too close there";

/// A unit of one model without a Hero, or the Hero who alone has the rule, and which of the two units moves.
fn one_model(joined: bool, epoch: u32) -> ((State, Vec<UnitStatic>), usize) {
    if joined { return (unit(["", "Ethereal"], epoch), 1); }
    let (mut st, statics) = unit(["Ethereal", ""], epoch);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; st.units()]), Rc::new(vec![None; st.units()]));
    st.positions[0].truncate(1);
    (st.alive[0], st.wounds[0]) = (1, vec![1]);
    st.positions[1] = vec![[0.0, 0.0, -20.0 * IN2M]];
    ((st, statics), 0)
}

/// Unit 2 with its one model at `at`, a friend or an enemy of the one that moves.
fn stands(st: &mut State, at: [f64; 3], friend: bool) {
    st.positions[2] = vec![at];
    (st.alive[2], st.wounds[2], st.player[2]) = (1, vec![1], if friend { st.player[0] } else { 1 - st.player[0] });
}

/// Where the landing leaves less than an inch to another unit nobody is set down; the charged unit may be touched, never stood upon. The
/// clearance the table sends with the player's landing gives the same answer.
#[test]
fn a_landing_keeps_its_inch_for_the_player_and_the_core() {
    for joined in [true, false] {
        for (friend, gap) in [(true, 0.9), (false, 0.9), (true, 1.1), (false, 1.1), (true, -0.5), (false, -0.5), (false, 0.1)] {
            let ((mut st, statics), who) = one_model(joined, NEW);
            let (r, d) = (|st: &State, u: usize| st.radii[u][0] / IN2M, [2.4, if joined { -0.5 } else { 0.5 }]);
            let from = st.positions[who][0];
            let end = [from[0] + d[0] * IN2M, 0.0, from[2] + d[1] * IN2M];
            let other = [end[0] + (r(&st, who) + gap + r(&st, 2)) * IN2M, 0.0, end[2]];
            stands(&mut st, other, friend);
            let on = (st, statics);
            let (after, lines) = set_down(&on, HOLD, who, d, &[], NEW);
            let lands = gap > 1.0;
            assert_eq!((went(&on.0, &after)[who] > 0.0, lines.iter().any(|l| l.ends_with(NEAR))), (lands, !lands), "joined {joined}, friend {friend}, {gap}: {lines:?}");
            for target in [false, true] {
                let shift = d.map(|i| (i * IN2M) as f32);
                let core = crate::placement::barred(&on.0, 0, &[who], shift, target.then_some(2), Some(&open_ground()), NEW).is_none();
                let mut table = TeleportClearance { radius: on.0.radii[who][0], ..Default::default() };
                table.add_model(TeleportObstacle { centre: [other[0] as f32, other[2] as f32], radius: on.0.radii[2][0], own: false, reserve: false, aircraft: false, target });
                assert_eq!((core, table.allows([end[0] as f32, end[2] as f32])), if target { (gap > 0.0, gap > 0.0) } else { (lands, lands) }, "joined {joined}, {gap}, charged {target}");
            }
            // one epoch below the core asked nobody
            assert_eq!(crate::placement::barred(&on.0, 0, &[who], [0.0; 2], None, Some(&open_ground()), NEW - 1), None);
        }
    }
}

/// In a charge the placement may end against the charged unit, its joined Hero counted with it. Against nobody else, and not without a charge.
#[test]
fn only_a_charge_lands_against_its_target() {
    for joined in [true, false] {
        let ((mut st, statics), who) = one_model(joined, NEW);
        let (from, reach) = (st.positions[who][0], st.radii[who][0] + st.radii[2][0]);
        let end = [from[0] + 2.4 * IN2M, 0.0, from[2] + if joined { -0.5 } else { 0.5 } * IN2M];
        stands(&mut st, [end[0] + reach + 0.1 * IN2M, 0.0, end[2]], false);
        (st.positions[3], st.alive[3], st.wounds[3], st.player[3]) = (vec![[end[0] + reach + 6.0 * IN2M, 0.0, end[2]]], 1, vec![1], st.player[2]);
        Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
        let own = if joined { vec![1] } else { vec![] };
        let alone = st.clone();
        (st.attached, st.attached_to) = (Rc::new(vec![own, vec![], vec![3], vec![]]), Rc::new(vec![None, joined.then_some(0), None, Some(2)]));
        let lands = |st: &State, kind: i64, target: Option<usize>| {
            let (mut next, mut act) = (st.clone(), buff_action(None));
            (act.kind, act.charge, act.teleport) = (kind, target.map(|t| st.roster.keys[t].clone()), Some([end[0], end[2]]));
            let (mut tray, mut shot) = (Tray::seeded(1), ShootResult::default());
            teleport_beat(&statics, &mut next, 0, &act, seams(NEW), Some(&mut (&mut tray, &mut shot)), Cover::Board(&open_ground()));
            let near = shot.log.iter().any(|l| l.ends_with(NEAR));
            assert_eq!(near, next.positions[who] == st.positions[who], "{:?}", shot.log);
            !near
        };
        let got = [(CHARGE, Some(2)), (CHARGE, Some(3)), (CHARGE, None), (REPOSITION, Some(2))].map(|(kind, target)| lands(&st, kind, target));
        assert_eq!(got, [true, true, false, false], "joined {joined}: the unit, its Hero, nobody, no charge");
        let mut third = alone; // a third unit half an inch beside the landing
        third.positions[3] = vec![[end[0], 0.0, end[2] + reach + 0.5 * IN2M]];
        assert!(!lands(&third, CHARGE, Some(2)), "joined {joined}: another unit");
    }
}

/// A friend or an enemy half an inch beside the spot the computer would take, too far from the objective to hold it: neither its menu nor the
/// act itself lands there, and a recorded or proposed landing is refused with the reason. One epoch below it took the spot.
#[test]
fn the_computer_never_lands_on_a_unit() {
    for joined in [true, false] {
        for friend in [true, false] {
            for epoch in [NEW, NEW - 1] {
                if joined && epoch < NEW { continue; } // below the epoch a Hero places nobody
                let ((mut st, statics), who) = one_model(joined, epoch);
                // the nearest enemy of the start; the computer weighs the distance to him alone, so the enemy beside the landing does not scare it off
                (st.positions[3], st.alive[3], st.wounds[3], st.player[3]) = (vec![[-3.2 * IN2M, 0.0, 1.0 * IN2M]], 1, vec![1], 1 - st.player[0]);
                Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
                st.objectives = vec![crate::state::Objective { pos: [4.55 * IN2M, 0.0, -6.8 * IN2M], owner: 0 }];
                let mut act = buff_action(None);
                act.kind = REPOSITION;
                let run = |st: &State, act: &crate::io::Action| {
                    let (after, shot) = resolve_stochastic_tray_on_board(&statics, st, act, &open_ground(), seams(epoch), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
                    (after.positions[who][0], shot.log)
                };
                let (best, log) = run(&st, &act);
                assert_ne!(best, st.positions[who][0], "it has somewhere to go: {log:?}");
                let (goal, far) = (st.objectives[0].pos, |a: [f64; 3], b: [f64; 3]| (a[0] - b[0]).hypot(a[2] - b[2]) / IN2M);
                let reach = st.radii[who][0] + st.radii[2][0];
                let beside = (0..72).map(|k| (f64::from(k) * 5.0).to_radians().sin_cos()).map(|(s, c)| [best[0] + c * (reach + 0.5 * IN2M), 0.0, best[2] + s * (reach + 0.5 * IN2M)])
                    .find(|&p| far(p, goal) > 3.7 && st.positions[..2].iter().flatten().all(|&q| far(p, q) > reach / IN2M + 1.1)).expect("a place beside it");
                stands(&mut st, beside, friend);
                let near = |p: [f64; 3]| far(p, beside) < reach / IN2M + 0.98;
                let offered = crate::menu::candidates(&st, &open_ground(), &statics, 0).into_iter().filter(|c| c.kind == REPOSITION).any(|c| near(c.dest.unwrap()));
                let (taken, log) = run(&st, &act);
                assert_eq!((offered, near(taken)), (epoch < NEW, epoch < NEW), "joined {joined}, friend {friend}, {epoch}: {log:?}");
                act.teleport = Some([best[0], best[2]]);
                let (there, log) = run(&st, &act);
                assert_eq!((near(there), log.iter().any(|l| l.ends_with(NEAR))), (epoch < NEW, epoch == NEW), "{log:?}");
            }
        }
    }
}

/// All four edges of the table, for the rim of the base.
#[test]
fn every_edge_of_the_table_holds() {
    let ((mut st, _), who) = one_model(false, NEW);
    st.positions[1] = vec![[-20.0 * IN2M, 0.0, -12.0 * IN2M]]; // both others far from all four landings
    stands(&mut st, [-20.0 * IN2M, 0.0, 12.0 * IN2M], false);
    let (at, r) = (st.positions[who][0], st.radii[who][0] / IN2M);
    for (k, half) in [(0, 36.0), (2, 24.0)] {
        for sign in [1.0, -1.0] {
            let why = [-0.1, 0.1].map(|over| {
                let mut d = [0.0f32; 2];
                d[k / 2] = ((sign * (half - r + over)) * IN2M - at[k]) as f32;
                crate::placement::barred(&st, 0, &[who], d, None, Some(&open_ground()), NEW)
            });
            assert_eq!(why, [None, Some(crate::placement::OFF_TABLE.to_string())], "axis {k}, side {sign}");
        }
    }
}

/// Nobody is set down over the table edge, by hand or by the computer: with no objective left to go for, it flees from the enemy beside it as
/// far as the rule takes it, and one epoch below that was off the table.
#[test]
fn nobody_is_set_down_off_the_table() {
    for joined in [true, false] {
        for epoch in [NEW, NEW - 1] {
            if joined && epoch < NEW { continue; } // below the epoch a Hero places nobody
            let ((mut st, statics), who) = one_model(joined, epoch);
            let dx = 33.0 * IN2M - st.positions[who][0][0];
            for p in st.positions[..2].iter_mut().flatten() { p[0] += dx; }
            if joined { for p in &mut st.positions[0] { p[0] += 1.4 * IN2M; } } // the squad stands beside him, so that he can go there and stay with it
            let level = st.positions[who][0][2];
            stands(&mut st, [30.7 * IN2M, 0.0, level], false);
            let edge = 36.0 - st.radii[who][0] / IN2M;
            let on = (st, statics);
            for (x, lands) in [(edge - 0.1, true), (edge + 0.1, epoch < NEW)] {
                let (after, lines) = set_down(&on, HOLD, who, [x - 33.0, 0.0], &[], epoch);
                assert_eq!((went(&on.0, &after)[who] > 0.0, lines.iter().any(|l| l.ends_with(crate::placement::OFF_TABLE))), (lands, !lands), "joined {joined}, {x}, {epoch}: {lines:?}");
            }
            let mut act = buff_action(None);
            act.kind = REPOSITION;
            let out = |x: f64| x > edge + 0.01;
            let (after, shot) = resolve_stochastic_tray_on_board(&on.1, &on.0, &act, &open_ground(), seams(epoch), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
            let offered = crate::menu::candidates(&on.0, &open_ground(), &on.1, 0).into_iter().filter(|c| c.kind == REPOSITION).any(|c| out(c.dest.unwrap()[0] / IN2M));
            assert_eq!((offered, out(after.positions[who][0][0] / IN2M)), (epoch < NEW, epoch < NEW), "joined {joined}, {epoch}: {:?}", shot.log);
        }
    }
}
