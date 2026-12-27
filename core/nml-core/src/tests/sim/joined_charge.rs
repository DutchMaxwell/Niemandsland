//! A joined Hero and his squad charge each with their own distance (GF / AoF Core Rules v3.6.1 p. 2, Hero; p. 9, Charge). Every case
//! is played both ways round: the Hero has the rule and the squad has not, then the other way.
use super::joined_allowance::{joined, seams};
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::activation::{check_move, Check, Drop};
use crate::mv::step::{Landing, MoveNotes, MoveRules, Mover};

/// Squad "a" (two models) and its Hero "ah" side by side, one enemy "b" that never dies `gap` inches in front of the member `front`.
/// `Highborn` is the Dark Elves' and High Elves' rule, `Fast` everybody's: both are read from the High Elves' book.
fn facing(squad: &[&str], hero: &[&str], front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = joined("aof", "high_elves", squad, hero, epoch);
    let z = st.positions[front][0][2];
    (st.positions[2], st.alive[2], st.wounds[2]) = (vec![[(gap + 2.0) * IN2M, 0.0, z]], 1, vec![60]);
    Rc::make_mut(&mut st.radii)[2].truncate(1);
    statics[2].wounds_max = vec![60];
    statics[2].model_count = 1;
    (st, statics)
}

/// One charge of the computer on an open board: the furthest way of the squad and of the Hero in inches, and whether dice were rolled in a melee.
fn charged(st: &State, statics: &[UnitStatic], epoch: u32) -> ([f64; 2], bool) {
    let mut action = buff_action(None);
    (action.kind, action.charge) = (CHARGE, Some("b".into()));
    let board = super::lent_moves::open_ground();
    let (after, shot) = resolve_stochastic_tray_on_board(statics, st, &action, &board, seams(epoch), &mut crate::rng::GodotRng::new(0),
        &mut Tray::seeded(9)).unwrap();
    assert!(MoveRules { rules_epoch: epoch }.unit_coherent_now(&after, &board, 0, true), "the unit ends together: {:?}", &after.positions[..2]);
    let far = |u: usize| st.positions[u].iter().zip(&after.positions[u])
        .map(|(a, b)| ((b[0] - a[0]).hypot(b[2] - a[2]) / IN2M * 10.0).round() / 10.0).fold(0.0, f64::max);
    ([far(0), far(1)], !shot.rolls.is_empty())
}

/// 13 inches: only the Fast member can touch the enemy, and that is enough. The other one goes its 12 and no further.
#[test]
fn the_faster_member_alone_makes_the_charge() {
    for front in [0, 1] {
        for (squad, hero, limit) in [(&[][..], &["Fast"][..], [12.0, 16.0]), (&["Fast"], &[], [16.0, 12.0])] {
            let (st, statics) = facing(squad, hero, front, 13.0, NEW);
            let (far, fought) = charged(&st, &statics, NEW);
            assert!(fought, "squad {squad:?}, Hero {hero:?}, enemy before {front}");
            assert!(far[0] <= limit[0] && far[1] <= limit[1], "squad {squad:?}, Hero {hero:?}, enemy before {front}: {far:?}");
        }
    }
}

/// The same board below the epoch: the squad's distance holds for all, so its own Fast carries the plain Hero along.
#[test]
fn below_the_epoch_the_squads_distance_holds_for_all() {
    for (squad, hero, fights) in [(&[][..], &["Fast"][..], false), (&["Fast"], &[], true)] {
        let (st, statics) = facing(squad, hero, 0, 13.0, NEW - 1);
        assert_eq!(charged(&st, &statics, NEW - 1).1, fights, "squad {squad:?}, Hero {hero:?}");
    }
}

/// Nobody can pay 17 inches, and at 13 a unit without the rule cannot either.
#[test]
fn a_charge_nobody_can_pay_is_no_fight() {
    for (squad, hero, gap) in [(&[][..], &["Fast"][..], 17.0), (&["Fast"], &[], 17.0), (&[], &[], 13.0)] {
        let (st, statics) = facing(squad, hero, 0, gap, NEW);
        assert!(!charged(&st, &statics, NEW).1, "squad {squad:?}, Hero {hero:?}, {gap} inches");
    }
}

/// A player draws the Fast Hero 12.8 inches, almost into contact, and the squad its 12, or the other way round: the charge he was
/// allowed to draw is one the core fights. A drop of 12.8 for the slower one is refused, so nobody lends his reach here either.
#[test]
fn a_player_charges_with_the_faster_member_alone() {
    for (squad, hero, front, inches) in [(&[][..], &["Fast"][..], 1, [12.0, 12.8]), (&["Fast"], &[], 0, [12.8, 12.0])] {
        let (st, statics) = facing(squad, hero, front, 13.0, NEW);
        let board = super::lent_moves::open_ground();
        let drawn = |inches: [f64; 2]| -> (Vec<[f64; 3]>, Vec<Vec<[f64; 2]>>) {
            let ends = |u: usize| st.positions[u].iter().map(move |p| (*p, [p[0] + inches[u] * IN2M, p[1], p[2]]));
            [0, 1].into_iter().flat_map(ends).map(|(from, to)| (to, vec![[from[0], from[2]], [to[0], to[2]]])).unzip()
        };
        let allowed = |(placed, trails)| {
            let drop = Drop { mode: CHARGE, target: Some(2), placed, trails, ..Default::default() };
            matches!(check_move(&statics, &st, 0, seams(NEW), &board, &drop, true), Check::Ok { .. })
        };
        assert!(allowed(drawn(inches)) && !allowed(drawn([12.8, 12.8])), "each his own way, squad {squad:?}");
        let (placed, trails) = drawn(inches);
        let mut action = buff_action(None);
        (action.kind, action.charge, action.dest) = (CHARGE, Some("b".into()), Some(placed[0]));
        // only a supplied tray keeps the player's places
        let mut tray = Tray::supplied_with(vec![], true);
        tray.place(placed, trails);
        let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams(NEW), &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        assert!(!shot.rolls.is_empty(), "squad {squad:?}, Hero {hero:?}: the charge is fought: {:?}", shot.log);
    }
}

/// Highborn gives two inches in a charge, with its enhancement four, and only to the member who has it. With four the Hero must come from
/// behind: beside the others he would end more than an inch ahead of them, and such a charge is none. Two models of a squad do it from
/// beside him, the second one keeps the link.
#[test]
fn highborn_carries_its_bearer_alone() {
    let both = ["Highborn", "Enhanced Highborn"];
    for (rules, gap, behind, fights) in [(&both[..1], 13.5, 0.0, [true; 2]), (&both[..1], 14.5, 0.0, [false; 2]),
        (&both[..], 15.5, 2.1, [true; 2]), (&both[..], 16.5, 2.1, [false; 2]), (&both[..], 15.5, 0.0, [true, false])] {
        for (squad, hero, limit) in [(&[][..], rules, [12.0, 16.0]), (rules, &[], [16.0, 12.0])] {
            let bearer = usize::from(squad.is_empty());
            let (mut st, statics) = facing(squad, hero, bearer, gap, NEW);
            st.positions[1 - bearer].iter_mut().for_each(|p| p[0] += behind * IN2M);
            let (far, fought) = charged(&st, &statics, NEW);
            assert_eq!(fought, fights[bearer], "squad {squad:?}, Hero {hero:?}, {gap} inches from {behind} behind: {far:?}");
            assert!(far[0] <= limit[0] && far[1] <= limit[1], "squad {squad:?}, Hero {hero:?}, {gap} inches: {far:?}");
        }
    }
}

/// The member in front has 13 inches to go and 12 to spend, the bearer behind him 14 to spend and 15.1 to go: neither lends the other his.
#[test]
fn nobody_borrows_the_others_gap() {
    for (squad, hero, back) in [(&[][..], &["Highborn"][..], 1), (&["Highborn"], &[], 0)] {
        let (mut st, statics) = facing(squad, hero, 1 - back, 13.0, NEW);
        st.positions[back].iter_mut().for_each(|p| p[0] -= 2.1 * IN2M);
        assert!(!charged(&st, &statics, NEW).1, "squad {squad:?}, Hero {hero:?}");
    }
}

/// The last step into contact after `own_way` inches of the member `front`, who has `limit`: he stands a quarter inch before the enemy.
/// The other member, who has the other one of 12 and 14, stands behind his shoulder, or in his way (`blocked`). On open ground everybody
/// but him has walked all he may, in the forest 5 inches. Answers the step, or minus the gap when nobody may take it.
fn last_step(front: usize, limit: f64, own_way: f64, forest: bool, blocked: bool) -> f64 {
    let (mine, spent) = (if front == 0 { 0 } else { 2 }, |inches: f64| if forest { 5.0 } else { inches });
    let mut ways = if front == 0 { [limit, limit, 26.0 - limit] } else { [26.0 - limit, 26.0 - limit, limit] }.map(spent);
    ways[mine] = own_way;
    let (mut st, _) = facing(&[], &[], 0, 13.0, NEW);
    let cells = (0..16).map(|z| [15.0, f64::from(z), f64::from(crate::terrain::FOREST)]).filter(|_| forest).collect();
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain { cells, cell_params, ..Default::default() });
    // the forest begins a tenth of an inch before his base
    let edge = (0..720).map(|k| f64::from(k) * 0.1).find(|&x| board.type_at([(x * IN2M) as f32, 0.0, 0.0]) == crate::terrain::FOREST).unwrap_or(9.0);
    let at = |x: f64, z: f64| [(edge - 1.1 + x) * IN2M, 0.0, z * IN2M];
    let beside = if blocked { at(0.9, 1.85) } else { at(-1.0, 2.1) };
    (st.positions[0], st.positions[1]) = if front == 0 { (vec![at(0.0, 0.0), at(-1.0, -2.1)], vec![beside]) } else { (vec![beside, at(-1.0, -2.1)], vec![at(0.0, 0.0)]) };
    st.positions[2] = vec![at(2.25, 0.0)];
    let end = st.positions[..2].iter().flatten().map(|p| crate::geom::to_f32(*p)).collect();
    let mut land = Landing { sidestep_spent: false, shorten_covered: true, movers: [(0, 0), (0, 1), (1, 0)].map(|(unit, model)| Mover { unit, model }).to_vec(),
        end, budget_in: 14.0, arc_in: ways.iter().copied().fold(0.0, f64::max), climb_in: 0.0, dangerous: vec![false; 3],
        trails: ways.iter().map(|&w| vec![[0.0, 0.0], [w as f32, 0.0]]).collect(), call: None, charge_cut: false,
        notes: MoveNotes { own: vec![(front, limit), (1 - front, 26.0 - limit)], ..Default::default() }, pose: None, hit: None };
    let before = land.end.clone();
    let step = land.snap_charge_on(&st, &board, 0, 2, NEW).expect("near enough");
    let moved: Vec<bool> = land.end.iter().zip(&before).map(|(a, b)| a != b).collect();
    assert!(forest || moved.iter().enumerate().all(|(i, &m)| m == (step > 0.0 && i == mine)), "only he takes the step: {moved:?}");
    (step * 100.0).round() / 100.0
}

/// 12.75 and a quarter make 13 of the bearer's 14. Who has walked his 12 stays and stands in the way like any other base, and the 6
/// inches of Difficult Terrain hold for the bearer too.
#[test]
fn the_last_quarter_inch_is_paid_by_whoever_takes_it() {
    for front in [0, 1] {
        assert_eq!(last_step(front, 14.0, 12.75, false, false), 0.25, "member {front}: 13 of 14");
        assert_eq!(last_step(front, 14.0, 13.9, false, false), -0.25, "member {front}: 14.15 of 14");
        assert_eq!(last_step(front, 12.0, 11.75, false, false), 0.25, "member {front}: 12 of 12");
        assert_eq!(last_step(front, 12.0, 12.0, false, false), -0.25, "member {front}: 12.25 of 12, the other one's 14 do not help");
        assert_eq!(last_step(front, 14.0, 12.75, false, true), -0.25, "member {front}: the other one stands in the way");
        assert_eq!(last_step(front, 14.0, 5.75, true, false), 0.25, "member {front}: 6 inches in Difficult Terrain");
        assert_eq!(last_step(front, 14.0, 6.0, true, false), -0.25, "member {front}: past 6 inches in Difficult Terrain");
    }
}

/// The squad's Speed Feat, once per game: the charge it makes possible spends it, also where the plain Hero is the slower one.
#[test]
fn the_squads_feat_is_spent_by_its_charge() {
    let spec = crate::unit::SpeedFeatSpec { name: "Speed Feat".into(), advance_mod: 2.0, rush_mod: 4.0 };
    for hero in [&[][..], &["Fast"]] {
        let (mut st, mut statics) = facing(&[], hero, 0, 13.0, NEW);
        (st.round, st.rounds_total) = (4, 4);
        statics[0].speed_feat = Some(spec.clone());
        let mut action = buff_action(None);
        (action.kind, action.charge) = (CHARGE, Some("b".into()));
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), seams(NEW),
            &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        assert_eq!((after.feats_used[0].len(), shot.rolls.is_empty()), (1, false), "Hero {hero:?}: {:?}", shot.log);
    }
}
