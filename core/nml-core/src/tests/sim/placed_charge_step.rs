//! The step from where a player put his charging models into base contact is part of the charge (GF / AoF Advanced Rulebook v3.6.0 p. 9, Charge Moves):
//! each model pays it from what its own way left. Nobody can pay: the target is refused before anything is rolled.
use super::joined_allowance::seams;
use super::joined_charge::facing;
use super::*;
use crate::acts::PENDING_EPOCH_PLACED_CHARGE_STEP as NEW;
use crate::activation::{check_move, Check, Drop};

/// One charge by hand: the squad's two models drawn `squad_in` inches straight ahead and the Hero `hero_in`.
struct Drawn { squad_in: f64, hero_in: f64, rolled_in: f64, detour_in: f64 }

/// After the melee the charger steps back an inch (p. 10 there, Consolidation Moves).
const BACK_IN: f64 = 1.0;

fn drawn(squad_in: f64, hero_in: f64) -> Drawn { Drawn { squad_in, hero_in, rolled_in: 0.0, detour_in: 0.0 } }

/// What the player reads when he names the enemy (`None`: accepted), and how far squad and Hero then stood from their start in inches when
/// the melee was fought (`None`: no melee).
fn named(st: &State, statics: &[UnitStatic], drawn: &Drawn, board: &crate::terrain::Terrain, epoch: u32) -> (Option<String>, Option<[f64; 2]>) {
    let from: Vec<[f64; 3]> = st.positions[..2].concat();
    let way = |i: usize| if i < st.positions[0].len() { drawn.squad_in } else { drawn.hero_in };
    let placed: Vec<[f64; 3]> = from.iter().enumerate().map(|(i, p)| [p[0] + way(i) * IN2M, p[1], p[2]]).collect();
    // a detour goes back and forth on the way: the same end, more inches
    let trails: Vec<Vec<[f64; 2]>> = from.iter().zip(&placed)
        .map(|(a, b)| vec![[a[0], a[2]], [a[0] - drawn.detour_in / 2.0 * IN2M, a[2]], [b[0], b[2]]]).collect();
    let drop = Drop { mode: CHARGE, target: Some(2), named: true, bounding_in: drawn.rolled_in, placed: placed.clone(), trails: trails.clone(), ..Default::default() };
    let refused = match check_move(statics, st, 0, seams(epoch), board, &drop, true) {
        Check::Refused { reason } => Some(reason),
        Check::Ok { .. } => None,
    };
    let mut action = buff_action(None);
    (action.kind, action.charge, action.dest) = (CHARGE, Some("b".into()), Some(placed[0]));
    action.traced = (drawn.rolled_in > 0.0).then(|| vec![crate::io::TracedRoll { tag: "bounding_d3".into(), faces: Vec::new(), plus: drawn.rolled_in as i64 }]);
    let mut tray = Tray::supplied_with(vec![], true);
    tray.place(placed, trails);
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

/// The inches a rule adds to the charge count for the last step as for the way: a Bounding roll, and Versatile Reach where it reaches.
#[test]
fn rolled_and_picked_inches_pay_it() {
    let (st, statics) = facing(&[], &[], 0, 13.3, NEW);
    assert_eq!(open(&st, &statics, &Drawn { rolled_in: 2.0, ..drawn(12.5, 12.5) }, NEW).0, None);
    assert!(open(&st, &statics, &Drawn { rolled_in: 1.0, ..drawn(12.5, 12.5) }, NEW).0.is_some());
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

/// With Enforce off the players let a move run over. The last step is then as free as the way was.
#[test]
fn enforce_off_leaves_it_to_the_players() {
    let (st, statics) = facing(&[], &[], 0, 12.8, NEW);
    let (_, fought) = open(&st, &statics, &drawn(12.0, 12.0), NEW);
    assert_eq!(fought, Some([12.8, 12.8]));
}
