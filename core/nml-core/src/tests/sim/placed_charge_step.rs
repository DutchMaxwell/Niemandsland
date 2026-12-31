//! The step from where a player put his charging models into base contact is part of the charge (GF / AoF Advanced Rulebook v3.6.0 p. 9, Charge Moves):
//! each model pays it from what its own way left. Nobody can pay: the target is refused before anything is rolled.
use super::joined_allowance::seams;
use super::joined_charge::facing;
use super::*;
use crate::acts::PENDING_EPOCH_PLACED_CHARGE_STEP as NEW;
use crate::activation::{check_move, step_activation, ActStep, Check, Drop, Input};

/// One charge by hand: the squad's two models drawn `squad_in` inches straight ahead and the Hero `hero_in`. `stays`: nobody touched the
/// Hero, so the row of the declared charge does not name him. `free`: the players had the movement limit off.
#[derive(Clone, Copy, Default)]
pub(super) struct Drawn { pub squad_in: f64, pub hero_in: f64, pub rolled_in: f64, pub detour_in: f64, pub stays: bool, pub free: bool }

/// After the melee the charger steps back an inch (p. 10 there, Consolidation Moves).
const BACK_IN: f64 = 1.0;

pub(super) fn drawn(squad_in: f64, hero_in: f64) -> Drawn { Drawn { squad_in, hero_in, ..Default::default() } }

/// Where the models of the drawn charge end and the way each of them took.
fn rows(st: &State, drawn: &Drawn) -> (Vec<[f64; 3]>, Vec<Vec<[f64; 2]>>) {
    let from: Vec<[f64; 3]> = st.positions[..2].concat();
    let way = |i: usize| if i < st.positions[0].len() { drawn.squad_in } else { drawn.hero_in };
    let placed: Vec<[f64; 3]> = from.iter().enumerate().map(|(i, p)| [p[0] + way(i) * IN2M, p[1], p[2]]).collect();
    // a detour goes back and forth on the way: the same end, more inches
    let trails = from.iter().zip(&placed).enumerate().map(|(i, (a, b))| if drawn.stays && i >= st.positions[0].len() { vec![] } else {
        vec![[a[0], a[2]], [a[0] - drawn.detour_in / 2.0 * IN2M, a[2]], [b[0], b[2]]]
    }).collect();
    (placed, trails)
}

/// What the player reads when he names the enemy (`None`: accepted), and how far squad and Hero then stood from their start in inches when
/// the melee was fought (`None`: no melee).
pub(super) fn named(st: &State, statics: &[UnitStatic], drawn: &Drawn, board: &crate::terrain::Terrain, epoch: u32) -> (Option<String>, Option<[f64; 2]>) {
    let (mut placed, mut trails) = rows(st, drawn);
    let drop = Drop { mode: CHARGE, target: Some(2), named: true, bounding_in: drawn.rolled_in.into(), placed: placed.clone(), trails: trails.clone(), ..Default::default() };
    let refused = match check_move(statics, st, 0, seams(epoch), board, &drop, true) {
        Check::Refused { reason } => Some(reason),
        Check::Ok { .. } => None,
    };
    let mut action = buff_action(None);
    (action.kind, action.charge, action.dest) = (CHARGE, Some("b".into()), Some(placed[0]));
    action.traced = (drawn.rolled_in > 0.0).then(|| vec![crate::io::TracedRoll { tag: "bounding_d3".into(), faces: Vec::new(), plus: drawn.rolled_in as i64, unit: None }]);
    if drawn.stays {
        placed.truncate(st.positions[0].len());
        trails.truncate(st.positions[0].len());
    }
    let mut tray = Tray::supplied_with(vec![], true);
    tray.place(placed, trails);
    tray.place_free(drawn.free);
    let (after, shot) = resolve_stochastic_tray_on_board(statics, st, &action, board, seams(epoch), &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    let stood = |u: usize| (((after.positions[u][0][0] - st.positions[u][0][0]) / IN2M + BACK_IN) * 10.0).round() / 10.0;
    (refused, (!shot.rolls.is_empty()).then(|| [stood(0), stood(1)]))
}

fn open(st: &State, statics: &[UnitStatic], drawn: &Drawn, epoch: u32) -> (Option<String>, Option<[f64; 2]>) {
    named(st, statics, drawn, &super::lent_moves::open_ground(), epoch)
}

/// 12 inches walked and 0.8 to go: refused, and the player reads what is missing and what is left. 11 and 0.8 make a charge of 11.8.
/// One epoch below the last step was free. The small tolerance every drop has (0.01) counts beside the one of base contact (0.05).
#[test]
fn the_last_step_is_paid_out_of_the_twelve() {
    for (walked, gap, fights) in [(12.0, 12.8, false), (11.0, 11.8, true), (11.2, 12.0, true), (11.3, 12.1, false), (12.0, 12.0, true), (11.2, 12.055, true), (11.2, 12.07, false)] {
        let (st, statics) = facing(&[], &[], 0, gap, NEW);
        let (refused, fought) = open(&st, &statics, &drawn(walked, walked), NEW);
        assert_eq!(refused.is_none(), fights, "{walked} of {gap}: {refused:?}");
        if fights { assert_eq!(fought, Some([(gap * 10.0f64).round() / 10.0; 2]), "{walked} of {gap}"); }
        assert_eq!(open(&st, &statics, &drawn(walked, walked), NEW - 1).0, None, "{walked} of {gap}, below the epoch");
    }
    let (st, statics) = facing(&[], &[], 0, 12.8, NEW);
    let refused = open(&st, &statics, &drawn(12.0, 12.0), NEW).0.unwrap();
    assert!(refused.contains("0.8\" short of") && refused.contains("at most 0.0\" of the Charge is left"), "{refused}");
}

/// The way counts, not the distance as the crow flies: ten inches forward by a way of twelve leave nothing for the last step.
#[test]
fn a_detour_is_paid_too() {
    let (st, statics) = facing(&[], &[], 0, 10.8, NEW);
    assert_eq!(open(&st, &statics, &drawn(10.0, 10.0), NEW).0, None);
    assert!(open(&st, &statics, &Drawn { detour_in: 2.0, ..drawn(10.0, 10.0) }, NEW).0.is_some());
}

/// A joined Hero pays from his own distance and the squad from its own. The Fast one steps up alone; where the slow one stands in front with
/// his twelve walked, the other's inches do not help him.
#[test]
fn each_member_pays_his_own_step() {
    for (squad, hero, front) in [(&[][..], &["Fast"][..], 1), (&["Fast"], &[], 0)] {
        let way = |fast: f64, slow: f64| if front == 1 { drawn(slow, fast) } else { drawn(fast, slow) };
        let (st, statics) = facing(squad, hero, front, 13.6, NEW);
        let (refused, fought) = open(&st, &statics, &way(12.8, 12.0), NEW);
        assert_eq!(refused, None, "squad {squad:?}, Hero {hero:?}");
        assert_eq!(fought.map(|at| (at[front], at[1 - front])), Some((13.6, 12.0)), "squad {squad:?}, Hero {hero:?}: only the Fast one steps up");
        let (st, statics) = facing(squad, hero, 1 - front, 12.8, NEW);
        let refused = open(&st, &statics, &way(10.8, 12.0), NEW).0;
        assert!(refused.is_some(), "squad {squad:?}, Hero {hero:?}: the slow one has walked his twelve");
    }
}

/// What the player reads is what a model has left of its own distance: each came by a detour of three inches, the slow one has
/// walked his twelve and the Fast one 15.9 of his sixteen. Nobody is told of four inches the slow one never had.
#[test]
fn the_refusal_names_what_a_model_has_left_of_its_own() {
    for (squad, hero, front) in [(&[][..], &["Fast"][..], 1), (&["Fast"], &[], 0)] {
        let (st, statics) = facing(squad, hero, front, 13.6, NEW);
        let way = if front == 1 { drawn(9.0, 12.9) } else { drawn(12.9, 9.0) };
        let (refused, _) = open(&st, &statics, &Drawn { detour_in: 3.0, ..way }, NEW);
        let refused = refused.expect("the Fast one has walked 15.9 of 16 inches and stands 0.7 short");
        assert!(refused.contains("at most 0.1\" of the Charge is left"), "squad {squad:?}, Hero {hero:?}: {refused}");
    }
}

/// The inches a rule adds to the charge count for the last step as for the way: a Bounding roll, here the squad's own, and Versatile Reach
/// where it reaches.
#[test]
fn rolled_and_picked_inches_pay_it() {
    let (st, statics) = facing(&[], &[], 0, 13.3, NEW);
    assert_eq!(open(&st, &statics, &Drawn { rolled_in: 2.0, ..drawn(12.5, 12.0) }, NEW).0, None);
    assert!(open(&st, &statics, &Drawn { rolled_in: 1.0, ..drawn(12.5, 12.0) }, NEW).0.is_some());
    let hero_too = open(&st, &statics, &Drawn { rolled_in: 2.0, ..drawn(12.5, 12.5) }, NEW).0;
    assert!(hero_too.is_some_and(|said| said.starts_with("ah: ")), "the squad's roll takes its Hero no further");
    let (st, mut statics) = facing(&[], &[], 0, 13.3, NEW);
    statics[1].melee = statics[0].melee.clone(); // who strikes in melee may pick it
    (0..2).for_each(|u| statics[u].versatile_reach_charge_in = Some(2.0));
    assert_eq!(open(&st, &statics, &drawn(12.5, 12.5), NEW).0, None);
}

/// Difficult Terrain on the way holds the whole charge, last step included, to 6 inches.
#[test]
fn difficult_terrain_holds_the_last_step() {
    let wood = super::joined_charge::wood(0, 3);
    for (walked, gap, fights) in [(5.1, 5.9, true), (5.5, 6.3, false)] {
        let (st, statics) = facing(&[], &[], 0, gap, NEW);
        let (refused, _) = named(&st, &statics, &drawn(walked, walked), &wood, NEW);
        assert_eq!(refused.is_none(), fights, "{walked} of {gap}: {refused:?}");
        assert_eq!(open(&st, &statics, &drawn(walked, walked), NEW).0, None, "{walked} of {gap} on open ground");
    }
}

/// The movement limit switched off: the last step is as free as the way was, for a unit whose members go each their own distance too. The
/// row of the charge says so. Without it nobody steps up for free, also where the core is asked past the check of the named enemy.
#[test]
fn the_switched_off_limit_is_told_by_the_row() {
    let plain = facing(&[], &[], 0, 12.8, NEW);
    let mixed = facing(&[], &["Fast"], 1, 13.6, NEW);
    let swapped = facing(&["Fast"], &[], 0, 13.6, NEW);
    for ((st, statics), way, free, paid) in [(&plain, drawn(12.0, 12.0), [12.8, 12.8], None), (&mixed, drawn(12.0, 12.8), [12.8, 13.6], Some([12.0, 13.6])),
        (&swapped, drawn(12.8, 12.0), [13.6, 12.8], Some([13.6, 12.0]))] {
        for (switched_off, stood) in [(true, Some(free)), (false, paid)] {
            let way = Drawn { free: switched_off, ..way };
            assert_eq!(open(st, statics, &way, NEW).1, stood, "limit off: {switched_off}");
            let (at, trails) = rows(st, &way);
            let row = |free| Input::Placed { at: at.clone(), trails: trails.clone(), pose: None, free };
            let charge = Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: true, teleport: None };
            // of two rows the last one counts
            for told in [vec![Input::Begin, row(switched_off), charge.clone()], vec![Input::Begin, row(!switched_off), row(switched_off), charge]] {
                let answer = step_activation(statics, st, "a", &super::lent_moves::open_ground(), seams(NEW), &told, !switched_off);
                assert_eq!(matches!(answer, ActStep::NeedRoll { .. }), stood.is_some(), "limit off: {switched_off}, {} inputs: {answer:?}", told.len());
            }
        }
    }
}

/// A joined Hero who stayed where he was is no part of the row. He stands in contact: nobody steps up for free beside him. He stands 0.8
/// short with all his inches left and the squad has walked its twelve: he alone steps up.
#[test]
fn a_hero_who_stayed_counts_with_all_his_inches() {
    for (hero_gap, squad_gap, detour_in, stood) in [(0.0, 1.8, 0.0, [1.0, 0.0]), (0.8, 1.4, 11.0, [1.0, 0.8])] {
        let (mut st, mut statics) = facing(&[], &[], 1, hero_gap, NEW);
        let beside = [(squad_gap + 2.0) * IN2M, 0.0, st.positions[0][1][2]];
        st.positions[2].push(beside); // a second base of the same enemy, before the squad's far model
        (st.alive[2], st.wounds[2], statics[2].wounds_max, statics[2].model_count) = (2, vec![60; 2], vec![60; 2], 2);
        let radius = st.radii[2][0];
        Rc::make_mut(&mut st.radii)[2].push(radius);
        for stays in [true, false] {
            let way = Drawn { detour_in, stays, ..drawn(1.0, 0.0) };
            if !stays && detour_in > 0.0 { continue; } // the row that names him carries his own way too, here a detour he did not take
            assert_eq!(open(&st, &statics, &way, NEW), (None, Some(stood)), "Hero {hero_gap} and squad {squad_gap} away, not named: {stays}");
        }
    }
}

/// Two 32 mm bases abreast, 1.8 inches from centre to centre, both seven inches ahead on open ground, each with an enemy of the same unit
/// before it. A wood begins right before the one whose enemy is nearer and ends between the lanes: the other one makes the charge.
/// With the first lane alone the player reads that Difficult Terrain holds the whole charge to 6 inches.
#[test]
fn a_wood_in_one_lane_leaves_the_charge_of_the_next() {
    let cells = (18..20).flat_map(|x| (15..18).map(move |z| [f64::from(x), f64::from(z), f64::from(crate::terrain::FOREST)])).collect();
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain { cells, cell_params, ..Default::default() });
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    let end = 9.0 - 0.2 - 0.63; // the rim stands 0.2 before the wood
    for near in [0, 1] {
        let (mut st, statics) = facing(&[], &[], 0, 0.0, NEW);
        (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
        st.positions[1] = vec![at(-30.0, -20.0)];
        let lane = [0.9, -0.9]; // the first one leads into the wood
        st.positions[0] = [lane[near], lane[1 - near]].map(|z| at(end - 7.0, z)).to_vec();
        let mut foes = vec![at(end + 1.26 + 0.4, 0.9), at(end + 1.26 + 0.8, -0.9)];
        for both in [true, false] {
            if !both { foes.truncate(1); }
            (st.positions[2], st.alive[2], st.wounds[2]) = (foes.clone(), foes.len() as i64, vec![60; foes.len()]);
            Rc::make_mut(&mut st.radii)[0] = vec![0.016; 2];
            Rc::make_mut(&mut st.radii)[2] = vec![0.016; foes.len()];
            let mut statics = statics.clone();
            (statics[2].wounds_max, statics[2].model_count) = (vec![60; foes.len()], foes.len() as i64);
            let way = Drop { mode: CHARGE, target: Some(2), named: true, placed: st.positions[0].iter().map(|p| [p[0] + 7.0 * IN2M, p[1], p[2]]).collect(), ..Default::default() };
            let said = check_move(&statics, &st, 0, seams(NEW), &board, &way, true);
            let mut action = buff_action(None);
            (action.kind, action.charge, action.dest) = (CHARGE, Some("b".into()), Some(way.placed[0]));
            let mut tray = Tray::supplied_with(vec![], true);
            tray.place(way.placed.clone(), vec![]);
            let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams(NEW), &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
            assert_eq!((matches!(said, Check::Ok { .. }), !shot.rolls.is_empty()), (both, both), "both lanes {both}, the wood's lane is model {near}: {said:?}");
            if both {
                let moved = [near, 1 - near].map(|m| ((after.positions[0][m][0] - st.positions[0][m][0]) / IN2M * 10.0).round() / 10.0);
                assert!((moved[1] - moved[0] - 0.8).abs() < 0.05, "only the one on open ground steps up: {moved:?}");
            } else if let Check::Refused { reason } = said {
                assert!(reason.contains("0.4\" short of") && reason.ends_with("at most 0.0\" of the Charge is left in Difficult terrain (6\" in all)."), "{reason}");
            }
        }
    }
}

/// The player reads the reason also where the wood lay on the way: 5.5 of six inches are walked, not of twelve.
#[test]
fn a_wood_on_the_way_is_named_too() {
    let (st, statics) = facing(&[], &[], 0, 6.3, NEW);
    let refused = named(&st, &statics, &drawn(5.5, 5.5), &super::joined_charge::wood(0, 3), NEW).0.unwrap();
    assert!(refused.ends_with("at most 0.5\" of the Charge is left in Difficult terrain (6\" in all)."), "{refused}");
}

/// Versatile Reach names itself once, whether the way or only the last step needs it, and not at all where the twelve are enough.
#[test]
fn versatile_reach_names_itself_once() {
    for (walked, gap, times) in [(12.0, 12.8, 1), (12.5, 13.3, 1), (11.0, 11.8, 0), (11.2, 12.055, 0)] {
        let (st, mut statics) = facing(&[], &[], 0, gap, NEW);
        statics[1].melee = statics[0].melee.clone(); // who strikes in melee may pick it
        (0..2).for_each(|u| statics[u].versatile_reach_charge_in = Some(2.0));
        let (placed, trails) = rows(&st, &drawn(walked, walked));
        let drop = Drop { mode: CHARGE, target: Some(2), named: true, placed, trails, ..Default::default() };
        let Check::Ok { lines } = check_move(&statics, &st, 0, seams(NEW), &super::lent_moves::open_ground(), &drop, true) else { panic!("{walked} of {gap}") };
        let said: Vec<&str> = lines.iter().filter(|l| l.rule == "versatile_reach").map(|l| l.text.as_str()).collect();
        assert!(said.len() == times && said.iter().all(|l| l.starts_with("Versatile Reach: a") && l.ends_with(" picks +2\" when charging")), "{walked} of {gap}: {said:?}");
    }
}

/// A charge recorded at an old epoch, without trails, on a table without a scale is played as ever: nobody rebuilds its way for this rule,
/// which would never end there.
#[test]
fn an_old_recorded_charge_is_not_walked_again() {
    let (done, wait) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let (mut st, statics) = facing(&[], &[], 0, 5.0, 198);
        (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
        st.positions[1] = vec![[-30.0 * IN2M, 0.0, -20.0 * IN2M]];
        (st.positions[0], st.alive[0]) = (vec![[-IN2M, 0.0, -IN2M]], 1);
        st.wounds[0].truncate(1);
        Rc::make_mut(&mut st.radii)[0].truncate(1);
        st.positions[2] = vec![[3.2 * IN2M, 0.0, IN2M]];
        let mut action = buff_action(None);
        (action.kind, action.charge, action.dest) = (CHARGE, Some("b".into()), Some([IN2M, 0.0, IN2M]));
        let mut tray = Tray::supplied_with(vec![], true);
        tray.place(vec![[IN2M, 0.0, IN2M]], vec![]);
        // the Dangerous test of these games reads only where a model ends
        let seams = Seams { tray_exact: false, ..seams(198) };
        let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        done.send(!shot.rolls.is_empty()).unwrap();
    });
    assert_eq!(wait.recv_timeout(std::time::Duration::from_secs(30)), Ok(true), "the charge is fought");
}
