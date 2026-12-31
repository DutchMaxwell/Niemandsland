//! A joined Hero and his squad charge each with their own distance (GF / AoF Core Rules v3.6.1 p. 2, Hero; Advanced Rulebook v3.6.0
//! p. 9, Charge Moves). Every case is played both ways round: the Hero has the rule and the squad has not, then the other way.
use super::joined_allowance::{joined, seams};
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::activation::{check_move, Check, Drop};
use crate::mv::step::{Landing, MoveNotes, MoveRules, Mover};

/// Squad "a" (two models) and its Hero "ah" side by side, one enemy "b" that never dies `gap` inches in front of the member `front`.
/// The rules are read from the High Elves' book.
pub(super) fn facing(squad: &[&str], hero: &[&str], front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    facing_of("aof", "high_elves", squad, hero, front, gap, epoch)
}

fn facing_of(system: &str, faction: &str, squad: &[&str], hero: &[&str], front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = joined(system, faction, squad, hero, epoch);
    let z = st.positions[front][0][2];
    (st.positions[2], st.alive[2], st.wounds[2]) = (vec![[(gap + 2.0) * IN2M, 0.0, z]], 1, vec![60]);
    Rc::make_mut(&mut st.radii)[2].truncate(1);
    statics[2].wounds_max = vec![60];
    statics[2].model_count = 1;
    (st, statics)
}

/// One charge of the computer on an open board: the furthest way of the squad and of the Hero in inches, and whether dice were rolled in a melee.
pub(super) fn charged(st: &State, statics: &[UnitStatic], epoch: u32) -> ([f64; 2], bool) {
    charged_over(&super::lent_moves::open_ground(), st, statics, epoch)
}

pub(super) fn charged_over(board: &crate::terrain::Terrain, st: &State, statics: &[UnitStatic], epoch: u32) -> ([f64; 2], bool) {
    let mut action = buff_action(None);
    (action.kind, action.charge) = (CHARGE, Some("b".into()));
    let (after, shot) = resolve_stochastic_tray_on_board(statics, st, &action, board, seams(epoch), &mut crate::rng::GodotRng::new(0),
        &mut Tray::seeded(9)).unwrap();
    // where all have one distance the landing is the one of the epochs before
    let together = st.bands[0].charge == st.bands[1].charge || MoveRules { rules_epoch: epoch }.unit_coherent_now(&after, board, 0, true);
    assert!(together, "the unit ends together: {:?}", &after.positions[..2]);
    let far = |u: usize| st.positions[u].iter().zip(&after.positions[u])
        .map(|(a, b)| ((b[0] - a[0]).hypot(b[2] - a[2]) / IN2M * 10.0).round() / 10.0).fold(0.0, f64::max);
    ([far(0), far(1)], !shot.rolls.is_empty())
}

/// A table with a wood across its whole width, `from` to `to` inches before the units (whole cells of 3 inches).
pub(super) fn wood(from: i32, to: i32) -> crate::terrain::Terrain {
    let cells = (15 + from / 3..15 + to / 3).flat_map(|x| (5..25).map(move |z| [f64::from(x), f64::from(z), f64::from(crate::terrain::FOREST)])).collect();
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain { cells, cell_params, ..Default::default() });
    for x in 0..24 {
        let kind = board.type_at([((f64::from(x) + 0.5) * IN2M) as f32, 0.0, 0.0]);
        assert_eq!(kind == crate::terrain::FOREST, (from..to).contains(&x), "the wood stands where it should, {x} inches");
    }
    board
}

/// The same table with one wall `half` inches to each side of the line z = 0, 4.5 inches before the units.
pub(super) fn walled(half: f64) -> crate::terrain::Terrain {
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let walls = vec![[[4.5 * IN2M, -half * IN2M], [4.5 * IN2M, half * IN2M]]];
    crate::terrain::Terrain::build(&crate::terrain::PlainTerrain { walls, cell_params, ..Default::default() })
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

/// Highborn and Royal Legion give two inches in a charge, with their enhancement four, and only to the member who has them. With four the
/// Hero must come from behind: beside the others he would end more than an inch ahead of them, and such a charge is none. Two models of a
/// squad do it from beside him, the second one keeps the link.
#[test]
fn highborn_and_royal_legion_carry_their_bearer_alone() {
    let books = [("aof", "high_elves", "Highborn"), ("gf", "high_elf_fleets", "Highborn"), ("aof", "mummified_undead", "Royal Legion")];
    for (system, faction, rule) in books {
        let enhanced = format!("Enhanced {rule}");
        let both = [rule, enhanced.as_str()];
        for (rules, gap, behind, fights) in [(&both[..1], 13.5, 0.0, [true; 2]), (&both[..1], 14.5, 0.0, [false; 2]),
            (&both[..], 15.5, 2.1, [true; 2]), (&both[..], 16.5, 2.1, [false; 2]), (&both[..], 15.5, 0.0, [true, false])] {
            for (squad, hero, limit) in [(&[][..], rules, [12.0, 16.0]), (rules, &[], [16.0, 12.0])] {
                let bearer = usize::from(squad.is_empty());
                let (mut st, statics) = facing_of(system, faction, squad, hero, bearer, gap, NEW);
                st.positions[1 - bearer].iter_mut().for_each(|p| p[0] += behind * IN2M);
                let (far, fought) = charged(&st, &statics, NEW);
                assert_eq!(fought, fights[bearer], "{system}, squad {squad:?}, Hero {hero:?}, {gap} inches from {behind} behind: {far:?}");
                assert!(far[0] <= limit[0] && far[1] <= limit[1], "{system}, squad {squad:?}, Hero {hero:?}, {gap} inches: {far:?}");
            }
        }
    }
}

/// A wood across the whole way holds everybody at 6 inches, the Fast member too.
#[test]
fn difficult_terrain_holds_both_members() {
    let wood = wood(0, 15);
    for (squad, hero, front) in [(&[][..], &["Fast"][..], 1), (&["Fast"], &[], 0)] {
        for (gap, fights) in [(4.5, true), (6.3, false)] {
            let (st, statics) = facing(squad, hero, front, gap, NEW);
            assert_eq!(charged_over(&wood, &st, &statics, NEW).1, fights, "squad {squad:?}, Hero {hero:?}, {gap} inches");
        }
    }
}

/// The common way ends before a wood and only the last steps of the Fast member lead into it. They count to his move, and a move into
/// Difficult Terrain is 6 inches for all: no melee, though the same charge on open ground is one.
#[test]
fn the_last_steps_into_a_wood_are_held_too() {
    let wood = wood(15, 24);
    for (squad, hero, front) in [(&[][..], &["Fast"][..], 1), (&["Fast"], &[], 0)] {
        let (mut st, statics) = facing(squad, hero, front, 14.0, NEW);
        st.positions.iter_mut().take(3).flatten().for_each(|p| p[0] += 0.6 * IN2M);
        assert!(charged(&st, &statics, NEW).1, "squad {squad:?}, Hero {hero:?}: a melee on open ground");
        let (far, fought) = charged_over(&wood, &st, &statics, NEW);
        assert!(!fought, "squad {squad:?}, Hero {hero:?}: {far:?}");
    }
}

/// A member with only 6 inches left: a wood on the common way does not shorten it, but it still holds the faster one at 6. The wood
/// lies behind them when they take the last step, so the step itself no longer meets it.
#[test]
fn a_wood_on_the_way_of_a_member_with_six_inches_holds_the_faster_one() {
    let wood = wood(0, 3);
    for (front, gap) in [(0, 6.5), (1, 6.5), (0, 7.5), (1, 7.5)] {
        let (mut st, statics) = facing(&[], &[], front, gap, NEW);
        st.bands[1 - front].charge = Some(6.0);
        assert!(charged(&st, &statics, NEW).1, "member {front} in front, {gap} inches: a melee on open ground");
        let (far, fought) = charged_over(&wood, &st, &statics, NEW);
        let most = 6.0 + BASE_CONTACT_EPSILON_IN;
        assert!(!fought && far[0] <= most && far[1] <= most, "member {front} in front, {gap} inches: {far:?}");
    }
}

/// Every model pays its whole way: the bend round a wall, and the last steps into contact on top of it. Eleven inches straight on are more
/// than 12 round the wall, so the enemy behind it is in reach of the Fast member alone.
#[test]
fn every_model_pays_its_own_way_round_a_wall() {
    let board = walled(3.0);
    let mut bent = 0;
    for (squad, hero, own, fights) in [(&[][..], &["Fast"][..], [12.0, 16.0], true), (&["Fast"], &[], [16.0, 12.0], true), (&[], &[], [12.0; 2], false)] {
        let front = usize::from(squad.is_empty());
        let (st, statics) = facing(squad, hero, front, 11.0, NEW);
        let (far, fought) = charged_over(&board, &st, &statics, NEW);
        assert_eq!(fought, fights, "squad {squad:?}, Hero {hero:?}: {far:?}");
        assert!(charged(&st, &statics, NEW).1, "without the wall everybody gets there");
        for half in 14..30 {
            let (st, _) = facing(squad, hero, front, f64::from(half) * 0.5, NEW);
            let band = crate::mv::charge_band::ChargeBand::of_members(vec![(0, own[0]), (1, own[1])]);
            let mut land = MoveRules { rules_epoch: NEW }.charge_move(&st, &board, 0, 2, &band, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
            let inches = |a: crate::geom::V3, b: crate::geom::V3| f64::from(crate::geom::length(crate::geom::sub(a, b))) / IN2M;
            let (walked, stood) = (land.arcs(), land.end.clone());
            let snap = land.snap_charge_on(&st, &board, 0, 2, NEW);
            for (i, m) in land.movers.iter().enumerate() {
                let straight = inches(crate::geom::to_f32(st.positions[m.unit][m.model]), land.end[i]);
                let way = if land.notes.closed_in > 0 { straight } else { walked[i] + inches(stood[i], land.end[i]) };
                bent += usize::from(way > straight + 0.5);
                // for plain units too a route may run 0.025 over, and the last step counts as contact within its tolerance
                assert!(way <= own[m.unit] + 0.025 + BASE_CONTACT_EPSILON_IN, "squad {squad:?}, Hero {hero:?} at {half} halves: model {i} goes {way} of {}, snap {snap:?}", own[m.unit]);
            }
        }
    }
    assert!(bent > 10, "the wall bends the ways: {bent}");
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
        end, budget_in: 14.0, arc_in: ways.iter().copied().fold(0.0, f64::max), climb_in: 0.0, climbs: vec![], dangerous: vec![false; 3],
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

/// The computer's charge over `board`: was there a melee, and which lines of the log name `rule`?
fn named(board: &crate::terrain::Terrain, st: &State, statics: &[UnitStatic], epoch: u32, rule: &str) -> (bool, Vec<String>) {
    let mut action = buff_action(None);
    (action.kind, action.charge) = (CHARGE, Some("b".into()));
    let (_, shot) = resolve_stochastic_tray_on_board(statics, st, &action, board, seams(epoch), &mut crate::rng::GodotRng::new(0),
        &mut Tray::seeded(9)).unwrap();
    (!shot.rolls.is_empty(), shot.log.into_iter().filter(|l| l.contains(rule)).collect())
}

/// The faster member's inch from the other one's Musician (AoF army books 3.6.1) can decide the contact, so the log names it, once. The
/// enemy stands 14.5 inches away: Agile alone goes 14.
#[test]
fn the_musicians_inch_of_the_faster_member_is_named() {
    let board = super::lent_moves::open_ground();
    let said = |who: &str| vec![format!("Musician: {who} moves +1\"")];
    for (squad, hero, front, lines) in [(&["Musician"][..], &["Agile"][..], 1, said("ah")), (&["Agile"], &["Musician"], 0, said("a"))] {
        let (st, statics) = facing_of("aof", "human_empire", squad, hero, front, 14.5, NEW);
        assert_eq!(named(&board, &st, &statics, NEW, "Musician"), (true, lines), "squad {squad:?}, Hero {hero:?}");
        let without = |rules: &[&'static str]| rules.iter().copied().filter(|&r| r != "Musician").collect::<Vec<_>>();
        let (st, statics) = facing_of("aof", "human_empire", &without(squad), &without(hero), front, 14.5, NEW);
        assert_eq!(named(&board, &st, &statics, NEW, "Musician"), (false, vec![]), "squad {squad:?}, Hero {hero:?}, but no Musician");
        let (st, statics) = facing_of("aof", "human_empire", squad, hero, front, 12.0, NEW - 1);
        assert_eq!(named(&board, &st, &statics, NEW - 1, "Musician").1, Vec::<String>::new(), "below the epoch the log stays as it was");
    }
}

/// Grounded Speed (AoF Volcanic Dwarves 3.6.1) of the faster member alone, 13 inches: the slower one's 12 do not reach. Where both have it
/// the log says it once, for the first of them.
#[test]
fn the_grounded_speed_of_the_faster_member_is_named() {
    let board = wood(-3, 0);
    let spec = crate::unit::GroundedSpeedSpec { advance_mod: 2, rush_mod: 4, terrain_within_in: 1.0 };
    for (bearers, front, epoch, wanted) in [(&[0][..], 0, NEW, Some("a")), (&[1], 1, NEW, Some("ah")), (&[0, 1], 0, NEW, Some("a")),
        (&[0, 1], 1, NEW, Some("a")), (&[], 0, NEW, None), (&[0], 0, NEW - 1, Some("a")), (&[1], 1, NEW - 1, None)] {
        let (mut st, mut statics) = facing_of("aof", "volcanic_dwarves", &[], &[], front, 13.0, epoch);
        st.positions[..3].iter_mut().flatten().for_each(|p| p[0] += 1.6 * IN2M); // beside the wood, not in it
        bearers.iter().for_each(|&u| statics[u].grounded_speed = Some(spec.clone()));
        let lines: Vec<String> = wanted.iter().map(|who| format!("Grounded Speed: {who} \u{2014} +4\" band (most models within 1\" of terrain)")).collect();
        assert_eq!(named(&board, &st, &statics, epoch, "Grounded Speed"), (wanted.is_some(), lines), "{bearers:?} at {epoch}, enemy before {front}");
    }
}

/// The mark on a target that lets its attackers charge further.
pub(super) fn rapid_charge_mark() -> mods::LiveMod {
    mods::LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0, grants_rule: Rc::from("Rapid Charge"),
        scope: Rc::from("melee"), model: false, attackers: true, once: true, game: false, name: Rc::from("Rapid Charge Mark"),
    }
}

/// What the target's mark gives to both is said once, also where one of them is faster by a rule of his own.
#[test]
fn a_mark_for_both_members_is_named_once() {
    for (squad, hero, front) in [(&[][..], &["Fast"][..], 1), (&["Fast"], &[], 0)] {
        let (mut st, mut statics) = facing(squad, hero, front, 17.0, NEW);
        statics[..2].iter_mut().for_each(|s| s.rapid_charge_grant_in = 4.0);
        st.buffs[2].push(rapid_charge_mark());
        let (fought, lines) = named(&super::lent_moves::open_ground(), &st, &statics, NEW, "Rapid Charge Mark: +4\"");
        assert_eq!((fought, lines.len()), (true, 1), "squad {squad:?}, Hero {hero:?}: {lines:?}");
    }
}
