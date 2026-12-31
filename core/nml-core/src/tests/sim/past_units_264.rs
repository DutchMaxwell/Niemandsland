//! GF and AoF Core Rules v3.6.1, General Movement: nobody walks through another unit, and only a Charge comes within 1" of one. From
//! `PENDING_EPOCH_WAY_PAST_UNITS` a player's drop goes round the units in its way and pays for it.
use super::joined_allowance::joined;
use super::joined_passage::ruled;
use super::lent_moves::open_ground;
use super::past_bases::{on_oval, oval, table, GRID, R};
use super::*;
use crate::activation::{check_landed_move, check_move, check_move_ways, Check, Drop};
use crate::acts::PENDING_EPOCH_WAY_PAST_UNITS as NEW;
use crate::mv::close_route::{pseg, v2};
use crate::mv::geom2::seg_seg_distance;
use crate::mv::way_round::length;
use crate::terrain::{Obb, PlainTerrain, Slab, Terrain, TierGrid, DANGEROUS, FOREST, RUINS};

fn seams(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, hero_attach: true, movement: true, tray_exact: true, ..Seams::default() }
}

/// What "a" is told for its drop at `to` over `via`, and the way it takes in inches (none: as drawn).
fn dropped(t: &Terrain, (st, statics): &(State, Vec<UnitStatic>), epoch: u32, mode: i64, to: [f64; 2], via: &[[f64; 2]], enforce: bool) -> (Result<Vec<String>, String>, Vec<[f64; 2]>) {
    let from = st.positions[0][0];
    let trail: Vec<[f64; 2]> = std::iter::once([from[0], from[2]]).chain(via.iter().chain([&to]).map(|q| q.map(|v| v * IN2M))).collect();
    let drop = Drop { mode, placed: vec![[to[0] * IN2M, 0.0, to[1] * IN2M]], trails: if via.is_empty() { vec![] } else { vec![trail] }, ..Default::default() };
    let (check, ways) = check_move_ways(statics, st, 0, seams(epoch), t, &drop, enforce);
    assert_eq!(check, check_move(statics, st, 0, seams(epoch), t, &drop, enforce));
    let way: Vec<[f64; 2]> = ways.first().map_or(vec![], |w| w.iter().map(|q| q.map(|v| v / IN2M)).collect());
    let told = match check { Check::Ok { lines } => Ok(texts(&lines)), Check::Refused { reason } => Err(reason) };
    // Whoever is sent round reads how far he walks and how far he drew.
    if let (false, Check::Ok { lines }) = (way.is_empty(), check_move(statics, st, 0, seams(epoch), t, &drop, enforce)) {
        let drawn = std::iter::once([from[0] / IN2M, from[2] / IN2M]).chain(via.iter().copied()).chain([to]).collect::<Vec<_>>();
        let inches = format!(": {:.1}\" walked instead of {:.1}\" (", length(&way), length(&drawn));
        assert!(lines[0].text.contains(&inches), "{} has not {inches}", lines[0].text);
    }
    (told, way)
}

/// The lines without the inches of a way round, which `dropped` reads for itself.
fn texts(lines: &[LogLine]) -> Vec<String> {
    lines.iter().map(|l| l.text.split_once(": ").filter(|_| l.text.contains(" goes round ")).map_or(l.text.clone(), |(who, _)| format!("{who} ({{cite}})"))).collect()
}

/// The least distance between the bases of `way` and those at `at`.
fn gap(way: &[[f64; 2]], at: &[[f64; 2]]) -> f64 {
    at.iter().flat_map(|q| way.windows(2).map(move |l| pseg(*q, l[0], l[1]))).fold(f64::INFINITY, f64::min) - 2.0 * R
}

fn round(names: &str) -> String {
    format!("a goes round {names} ({{cite}})")
}

fn passes(gap: &str, name: &str) -> String {
    format!("a passes {gap}\" from {name} without charging ({{cite}}); the move stands")
}

/// The refusal is no dead end: it says what the player can do.
fn barred(name: &str) -> String {
    format!("a: {name} is in the way. No way round was found - if you see one, draw it by hand.")
}

/// The end of a rank on the line: 5" straight, a little more round it, for an enemy and a friend alike.
#[test]
fn a_model_goes_round_the_end_of_a_rank_and_pays_the_way() {
    let rank = [[2.5, 1.0], [2.5, 2.4], [2.5, 3.8]];
    for (board, name) in [(table(&rank, &[]), "b"), (table(&[], &rank), "bh")] {
        let (told, way) = dropped(&open_ground(), &board, NEW, ADVANCE, [5.0, 0.0], &[], true);
        assert_eq!(told, Ok(vec![round(name)]));
        assert!((5.3..6.0).contains(&length(&way)), "{:.2}", length(&way));
        assert!(gap(&way, &rank) > 0.999, "{:.3}", gap(&way, &rank));
        assert_eq!((way[0], way[way.len() - 1]), ([0.0, 0.0], [5.0, 0.0]));
        let (told, way) = dropped(&open_ground(), &board, NEW - 1, ADVANCE, [5.0, 0.0], &[], true);
        assert_eq!((told, way), (Ok(vec![]), vec![]), "as recorded");
        // 0.9" further on the 6" do not last for the whole inch any more: the model passes closer and is named.
        let (told, way) = dropped(&open_ground(), &board, NEW, ADVANCE, [5.9, 0.0], &[], true);
        assert_eq!(told, Ok(vec![round(name), passes("0.2", name)]));
        assert!(length(&way) <= 6.01 && gap(&way, &rank) > 0.2499, "{:.2} {:.3}", length(&way), gap(&way, &rank));
        // One base more at the end, and no way round the bases fits.
        let longer = [[2.5, -0.4], [2.5, 1.0], [2.5, 2.4], [2.5, -1.8]];
        let board = if name == "b" { table(&longer, &[]) } else { table(&[], &longer) };
        assert_eq!(dropped(&open_ground(), &board, NEW, ADVANCE, [5.9, 0.0], &[], true), (Err(barred(name)), vec![]));
    }
}

/// Without the movement limit nothing is changed or refused; the log names what was passed.
#[test]
fn without_the_limit_the_unit_is_only_named() {
    let board = table(&[[2.5, 1.0]], &[]);
    let (told, way) = dropped(&open_ground(), &board, NEW, ADVANCE, [5.0, 0.0], &[], false);
    assert_eq!((told, way), (Ok(vec![passes("0.0", "b")]), vec![]));
}

#[test]
fn a_drawn_way_that_is_clear_stays_as_drawn() {
    let board = table(&[[2.5, 1.0]], &[]);
    let (told, way) = dropped(&open_ground(), &board, NEW, RUSH, [5.0, 0.0], &[[2.5, -3.0]], true);
    assert_eq!((told, way), (Ok(vec![]), vec![]));
}

/// Two ranks with a gap that leaves 0.4" on each side: straight through it the drop stands and both are named; from beside it the model
/// goes through the gap, with as much room as there is, for want of a better way.
#[test]
fn where_the_inch_cannot_be_kept_the_move_stands_and_is_named() {
    let side = |s: f64| (0..12).map(|k| [2.5, s * (1.66 + 1.3 * f64::from(k))]).collect::<Vec<_>>();
    let board = table(&side(1.0), &side(-1.0));
    let (told, way) = dropped(&open_ground(), &board, NEW, RUSH, [5.0, 0.0], &[], true);
    assert_eq!((told, way), (Ok(vec![passes("0.4", "b"), passes("0.4", "bh")]), vec![]));
    let mut beside = board;
    beside.0.positions[0][0][2] = 1.66 * IN2M;
    let (told, way) = dropped(&open_ground(), &beside, NEW, RUSH, [5.0, 1.66], &[], true);
    let told = told.expect("through the gap");
    assert_eq!(told[0], round("b"));
    assert_eq!(told[1..], [passes("0.2", "b"), passes("0.5", "bh")]);
    assert!(gap(&way, &side(1.0)) > 0.2499, "{:.3}", gap(&way, &side(1.0)));
}

#[test]
fn a_model_that_starts_close_may_leave() {
    let board = table(&[[-1.76, 0.0]], &[]);
    let (told, way) = dropped(&open_ground(), &board, NEW, ADVANCE, [5.0, 0.0], &[], true);
    assert_eq!((told, way), (Ok(vec![]), vec![]));
}

/// On a Charge only bases are in the way: 0.3" beside a unit is free, and a base is gone round at its rim.
#[test]
fn a_charge_keeps_to_the_bases_alone() {
    let beside = table(&[[2.5, 1.56]], &[]);
    assert_eq!(dropped(&open_ground(), &beside, NEW, CHARGE, [5.0, 0.0], &[], true), (Ok(vec![]), vec![]));
    let across = table(&[[2.5, 1.0]], &[]);
    let (told, way) = dropped(&open_ground(), &across, NEW, CHARGE, [5.0, 0.0], &[], true);
    assert_eq!(told, Ok(vec![round("b")]));
    assert!(length(&way) < 5.1 && gap(&way, &[[2.5, 1.0]]) > -0.001, "{:.2}", length(&way));
}

/// Flying and Traversal pass, an Aircraft is passed, and the computer's landed move is not asked.
#[test]
fn who_passes_units_pays_the_straight_line() {
    let wall: Vec<[f64; 2]> = (-14..=14).map(|k| [2.5, 1.3 * f64::from(k)]).collect();
    let blocked = table(&wall, &[]);
    let go = |board: &(State, Vec<UnitStatic>)| dropped(&open_ground(), board, NEW, ADVANCE, [5.0, 0.0], &[], true);
    assert_eq!(go(&blocked).0, Err(barred("b")));
    for rule in ["Flying", "Traversal"] {
        let mut board = table(&wall, &[]);
        let mut list = board.0.profiles.list.clone();
        let mut flyer = list[board.0.roster.profile[0]].clone();
        flyer.special_rules = vec![rule.into()];
        list.push(flyer);
        let mut roster = (*board.0.roster).clone();
        roster.profile[0] = list.len() - 1;
        let own = board.1[board.0.roster.profile[0]].clone();
        board.1.resize(list.len() - 1, own.clone());
        board.1.push(own);
        (board.0.profiles, board.0.roster) = (Rc::new(Profiles { list, index: HashMap::new() }), Rc::new(roster));
        assert_eq!(go(&board), (Ok(vec![]), vec![]), "{rule}");
    }
    let mut over = table(&wall, &[]);
    let mut aircraft = (*over.0.aircraft).to_vec();
    aircraft[2] = true;
    over.0.aircraft = aircraft;
    assert_eq!(go(&over), (Ok(vec![]), vec![]));
    // The plain mark of an Aircraft that moves, without Flying.
    let mut plane = table(&wall, &[]);
    plane.0.aircraft[0] = true;
    assert_eq!(go(&plane), (Ok(vec![]), vec![]));
    let drop = Drop { mode: ADVANCE, placed: vec![[5.0 * IN2M, 0.0, 0.0]], ..Default::default() };
    assert_eq!(check_landed_move(&blocked.1, &blocked.0, 0, seams(NEW), &open_ground(), &drop, true), Check::Ok { lines: vec![] });
}

/// The rank's near end is open, but a forest lies there: nobody is sent through ground the drawn way does not touch.
#[test]
fn the_way_round_enters_no_ground_the_drawn_way_leaves_out() {
    let mut board = table(&(0..20).map(|k| [2.3, 1.6 + 1.3 * f64::from(k)]).collect::<Vec<_>>(), &[]);
    board.0.positions[0][0][2] = 0.65 * IN2M;
    // Cells of 3": the forest begins at the middle line and reaches to the table edge.
    let wood = Terrain::build(&PlainTerrain {
        cells: (0..15).flat_map(|z| [14.0, 15.0, 16.0].map(|x| [x, f64::from(z), f64::from(FOREST)])).collect(),
        cell_params: GRID,
        ..Default::default()
    });
    let to = |t: &Terrain, via: &[[f64; 2]]| dropped(t, &board, NEW, RUSH, [4.6, 0.65], via, true).0;
    assert_eq!(to(&open_ground(), &[]), Ok(vec![round("b")]));
    assert_eq!(to(&wood, &[]), Err(barred("b")));
    // Who draws the way through the forest gets it.
    assert_eq!(to(&wood, &[[1.3, -0.7], [3.3, -0.7]]), Ok(vec![]));
}

/// A model that stands at a wall may leave it, but its way round goes through none: past the end of the wall it has less room.
#[test]
fn from_beside_a_wall_the_way_round_does_not_go_through_it() {
    let wall = [[-3.0, -0.65], [1.2, -0.65]];
    let t = Terrain::build(&PlainTerrain { walls: vec![wall.map(|q| q.map(|v| v * IN2M))], cell_params: GRID, ..Default::default() });
    let board = table(&(0..20).map(|k| [2.5, 1.0 + 1.3 * f64::from(k)]).collect::<Vec<_>>(), &[]);
    let (told, way) = dropped(&t, &board, NEW, RUSH, [5.0, 0.0], &[], true);
    let told = told.expect("round the end of the rank");
    assert_eq!((told[0].clone(), told.len()), (round("b"), 2), "{told:?}");
    let off = way.windows(2).map(|l| seg_seg_distance(v2(l[0]), v2(l[1]), v2(wall[0]), v2(wall[1]))).fold(f64::INFINITY, f64::min);
    assert!(off > R, "{off:.3} from the wall: {way:?}");
}

/// A ledge of 6" from the middle line to the table edge below z 0, x 0 to 3.
fn ledge() -> Terrain {
    let level_in = (0..24 * 16).map(|c| if c / 24 < 8 && c % 24 == 12 { 6.0 } else { 0.0 }).collect();
    Terrain::build(&PlainTerrain { tiers: Some(TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in, ladders: vec![], stairs: vec![] }), cell_params: GRID, ..Default::default() })
}

/// The way round leads over a ledge nobody can climb: found on the flat, it is not walked, and the unit is in the way.
#[test]
fn a_way_round_that_cannot_be_walked_is_none() {
    let mut board = table(&(0..20).map(|k| [2.5, 1.0 + 1.3 * f64::from(k)]).collect::<Vec<_>>(), &[]);
    board.0.positions[0][0][2] = 0.1 * IN2M;
    let t = ledge();
    assert_eq!(dropped(&open_ground(), &board, NEW, RUSH, [5.0, 0.1], &[], true).0, Ok(vec![round("b")]));
    assert_eq!(dropped(&t, &board, NEW, RUSH, [5.0, 0.1], &[], true), (Err(barred("b")), vec![]));
    // From z 1.1 past an end at z 2 the wide way touches the ledge below z 0, the one with half an inch does not.
    let mut beside = table(&(0..20).map(|k| [2.5, 2.0 + 1.3 * f64::from(k)]).collect::<Vec<_>>(), &[]);
    beside.0.positions[0][0][2] = 1.1 * IN2M;
    assert_eq!(dropped(&open_ground(), &beside, NEW, RUSH, [5.0, 1.1], &[], true).0, Ok(vec![round("b")]));
    assert_eq!(dropped(&t, &beside, NEW, RUSH, [5.0, 1.1], &[], true).0, Ok(vec![round("b"), passes("0.5", "b")]));
    // 0.24" beside the rank nobody is crossed: the ledge on the way with the whole inch bars nothing, the drop stands as drawn and is named.
    board.0.positions[2].iter_mut().for_each(|q| q[2] += 0.6 * IN2M);
    assert_eq!(dropped(&open_ground(), &board, NEW, RUSH, [5.0, 0.1], &[], true).0, Ok(vec![round("b")]));
    assert_eq!(dropped(&t, &board, NEW, RUSH, [5.0, 0.1], &[], true), (Ok(vec![passes("0.2", "b")]), vec![]));
}

/// A flying squad crosses the rank, its Hero on foot goes round it.
#[test]
fn a_hero_on_foot_goes_round_what_his_squad_flies_over() {
    let (mut st, statics) = joined("gf", "robot_legions", &["Flying"], &[], NEW);
    st.positions[0] = vec![[0.0, 0.0, 3.0 * IN2M], [0.0, 0.0, 5.0 * IN2M]];
    st.positions[1] = vec![[0.0, 0.0, 0.0]];
    st.positions[2] = (0..20).map(|k| [2.5 * IN2M, 0.0, (1.0 + 1.3 * f64::from(k)) * IN2M]).collect();
    st.alive[2] = 20;
    st.wounds[2] = vec![1; 20];
    Rc::make_mut(&mut st.radii)[2] = vec![R * IN2M; 20];
    ruled(&mut st, |_, _| ());
    let placed = [0, 1].into_iter().flat_map(|u| st.positions[u].iter().map(|p| [p[0] + 5.0 * IN2M, p[1], p[2]])).collect();
    let (check, ways) = check_move_ways(&statics, &st, 0, seams(NEW), &open_ground(), &Drop { mode: RUSH, placed, ..Default::default() }, true);
    let Check::Ok { lines } = check else { panic!("{check:?}") };
    assert!(lines.iter().any(|l| l.rule == "unit-spacing" && l.text.contains(" goes round ")), "{lines:?}");
    assert_eq!(ways.iter().map(Vec::len).map(|n| n > 2).collect::<Vec<_>>(), [false, false, true]);
}

/// Who stands on another floor is not in the way.
#[test]
fn a_unit_on_the_floor_above_is_passed_below() {
    let mut board = table(&(-14..=14).map(|k| [2.5, 1.3 * f64::from(k)]).collect::<Vec<_>>(), &[]);
    assert_eq!(dropped(&open_ground(), &board, NEW, ADVANCE, [5.0, 0.0], &[], true).0, Err(barred("b")));
    board.0.positions[2].iter_mut().for_each(|q| q[1] = 3.0 * IN2M);
    assert_eq!(dropped(&open_ground(), &board, NEW, ADVANCE, [5.0, 0.0], &[], true), (Ok(vec![]), vec![]));
}

/// A rider's base of 60 x 35 mm is kept as the circle round it, 1.37" in radius: beside its long side there is more room than that, over
/// its end there is none. Turned by a quarter it is the other way round.
#[test]
fn an_oval_base_is_in_the_way_as_it_stands() {
    let rider = |yaw: f64, to: [f64; 2]| {
        let board = oval(to, (60.0, 35.0), yaw);
        assert!(matches!(board.0.shape_at(2, 0), crate::geom::BaseShape::Oval { .. }));
        dropped(&open_ground(), &board, NEW, CHARGE, [6.0, 0.0], &[], true).0
    };
    let quarter = std::f64::consts::FRAC_PI_2;
    // 1.4" from the middle line: the short side reaches 0.69" and the mover 0.63", the long one 1.18".
    assert_eq!((rider(0.0, [3.0, 1.4]), rider(quarter, [3.0, 1.4])), (Ok(vec![]), Ok(vec![round("b")])));
}

/// A second drag goes round from where it picked the model up: the 3" the first one walked away from the base stay as they were and are
/// paid, so of the 12" there is no room left for the whole inch. A drag that is over is not asked again.
#[test]
fn a_second_drag_goes_round_from_where_it_began() {
    let board = table(&[[2.5, 0.0]], &[]);
    let told = |first: [f64; 2], gone: usize| {
        let trail = [[0.0, 0.0], first, [5.0, 0.0]].map(|q| q.map(|v| v * IN2M)).to_vec();
        let drop = Drop { mode: RUSH, placed: vec![[5.0 * IN2M, 0.0, 0.0]], trails: vec![trail], gone: vec![gone], ..Default::default() };
        let (check, ways) = check_move_ways(&board.1, &board.0, 0, seams(NEW), &open_ground(), &drop, true);
        let Check::Ok { lines } = check else { panic!("{check:?}") };
        let way: Vec<[f64; 2]> = ways.first().map_or(vec![], |w| w.iter().map(|q| q.map(|v| v / IN2M)).collect());
        (lines, way)
    };
    let (lines, way) = told([-3.0, 0.0], 2);
    assert_eq!(texts(&lines), [round("b"), passes("0.5", "b")]);
    // The line tells this drag alone: 8" were drawn with it.
    let inches = format!(": {:.1}\" walked instead of 8.0\" (", length(&way) - 3.0);
    assert!(lines[0].text.contains(&inches), "{} has not {inches}", lines[0].text);
    assert!((way[1][0] + 3.0).abs() < 1e-6 && way[1][1].abs() < 1e-6 && way.len() > 3, "{way:?}");
    assert!((11.5..=12.01).contains(&length(&way)), "{:.3}", length(&way));
    assert_eq!(texts(&told([2.5, 3.0], 0).0), [round("b")]);
    assert_eq!(told([2.5, 3.0], 3), (vec![], vec![]));
}

/// One model would go round the enemy, the other is dragged further than it may go: the player reads the inches, not the enemy's name.
#[test]
fn a_drop_that_breaks_another_rule_is_refused_for_that_one() {
    let mut board = table(&[[2.5, 0.0]], &[]);
    board.0.positions[0].push([0.0, 0.0, 3.0 * IN2M]);
    board.0.alive[0] = 2;
    board.0.wounds[0] = vec![1; 2];
    Rc::make_mut(&mut board.0.radii)[0] = vec![R * IN2M; 2];
    let told = |epoch: u32, second: f64| {
        let drop = Drop { mode: ADVANCE, placed: vec![[5.0 * IN2M, 0.0, 0.0], [second * IN2M, 0.0, 3.0 * IN2M]], ..Default::default() };
        check_move_ways(&board.1, &board.0, 0, seams(epoch), &open_ground(), &drop, true)
    };
    let (Check::Refused { reason }, ways) = told(NEW, 9.0) else { panic!("9 of 6 inches") };
    assert!(reason.contains("a model moved 9.0") && ways.is_empty(), "{reason}");
    assert_eq!(told(NEW - 1, 9.0).0, Check::Refused { reason });
    let (Check::Ok { lines }, ways) = told(NEW, 5.0) else { panic!("5 of 6 inches") };
    assert_eq!((texts(&lines), ways.len()), (vec![round("b"), passes("0.2", "b")], 2));
}

/// Two models of "a" at these places.
fn pair(board: &mut (State, Vec<UnitStatic>), second: [f64; 2]) {
    board.0.positions[0].push([second[0] * IN2M, 0.0, second[1] * IN2M]);
    board.0.alive[0] = 2;
    board.0.wounds[0] = vec![1; 2];
    Rc::make_mut(&mut board.0.radii)[0] = vec![R * IN2M; 2];
}

/// What a pair of models is told for an Advance to these places, and the ways in inches.
fn both(board: &(State, Vec<UnitStatic>), t: &Terrain, to: [[f64; 2]; 2]) -> (Check, Vec<Vec<[f64; 2]>>) {
    let drop = Drop { mode: ADVANCE, placed: to.map(|q| [q[0] * IN2M, 0.0, q[1] * IN2M]).to_vec(), ..Default::default() };
    let (check, ways) = check_move_ways(&board.1, &board.0, 0, seams(NEW), t, &drop, true);
    (check, ways.iter().map(|w| w.iter().map(|q| q.map(|v| v / IN2M)).collect()).collect())
}

/// A model with 4" beside a mate with 6": the way with the whole inch is too long for it, a closer one of 3.9" is not.
#[test]
fn a_slowed_model_takes_the_way_its_own_inches_pay() {
    let mut board = table(&[[1.9, 1.0]], &[]);
    pair(&mut board, [0.0, -2.0]);
    board.0.command_epoch = NEW;
    board.0.mark_speed_debuff(0, crate::mods::SpeedDebuff(0, 1));
    let (check, ways) = both(&board, &open_ground(), [[3.8, 0.0], [3.8, -2.0]]);
    let Check::Ok { lines } = check else { panic!("{check:?}") };
    assert_eq!(texts(&lines)[0], round("b"));
    assert!((3.8..4.01).contains(&length(&ways[0])), "{:.2} of 4 inches", length(&ways[0]));
}

/// Two models go round a base each, the second one further: the line tells the inches of the longer way.
#[test]
fn the_longest_way_round_is_the_one_that_is_told() {
    let mut board = table(&[[2.5, 1.4], [2.5, -4.0]], &[]);
    pair(&mut board, [0.0, -4.0]);
    let (check, ways) = both(&board, &open_ground(), [[5.0, 0.0], [5.0, -4.0]]);
    let Check::Ok { lines } = check else { panic!("{check:?}") };
    let went: Vec<f64> = ways.iter().map(|w| length(w)).collect();
    assert!(went[0] > 5.2 && went[1] > went[0] + 0.3, "{went:?}");
    assert_eq!(lines[0].text, format!("a goes round b: {:.1}\" walked instead of 5.0\" ({{cite}})", went[1]));
}

/// One model goes round, its mate walks straight over Dangerous ground: the way of the mate is told too, so its test is counted.
#[test]
fn every_model_that_walked_has_its_way_beside_a_detour() {
    let mut board = table(&[[2.5, -1.0]], &[]);
    pair(&mut board, [-1.0, 4.5]);
    let patch = PlainTerrain { cells: vec![[15.0, 16.0, f64::from(DANGEROUS)]], cell_params: GRID, ..Default::default() }; // 3" at x 0, z 3
    let t = Terrain::build(&patch);
    let (check, ways) = both(&board, &t, [[5.0, 0.0], [4.0, 4.5]]);
    assert!(matches!(check, Check::Ok { .. }), "{check:?}");
    assert!(ways[0].len() > 2, "{ways:?}");
    assert_eq!(ways[1].len(), 2, "{ways:?}");
    let trails: Vec<Vec<[f64; 2]>> = ways.iter().map(|w| w.iter().map(|q| q.map(|v| v * IN2M)).collect()).collect();
    let landing = crate::mv::step::placed_landing(&board.0, 0, &t, &trails, 0.0, true, NEW);
    assert_eq!(landing.dangerous, [false, true]);
}

/// One model goes round a base. Its mate passes a rank by 0.24" and the way with the whole inch leads over the ledge: he walks as drawn, and
/// the way he could not take is not held against the drop.
#[test]
fn beside_a_detour_a_mate_without_a_way_round_walks_as_drawn() {
    let mut board = table(&[[2.5, 1.6], [2.5, 2.9], [2.5, 4.2], [2.5, 9.0]], &[]);
    board.0.positions[0][0][2] = 0.1 * IN2M;
    pair(&mut board, [0.0, 9.0]);
    let (check, ways) = both(&board, &ledge(), [[5.0, 0.1], [5.0, 9.0]]);
    let Check::Ok { lines } = check else { panic!("{check:?}") };
    assert_eq!(texts(&lines), [round("b"), passes("0.2", "b")]);
    assert_eq!((ways[0].len(), ways[1].len() > 2), (2, true), "{ways:?}");
}

/// Terrain of this kind from x -3 to 9, in the rows `rows` of 3" (row 15 begins at z 0), and these walls (inches).
fn patch(kind: i32, rows: std::ops::Range<i32>, walls: &[[[f64; 2]; 2]]) -> Terrain {
    let cells = rows.flat_map(|z| (14..18).map(move |x| [f64::from(x), f64::from(z), f64::from(kind)])).collect();
    let walls = walls.iter().map(|w| w.map(|q| q.map(|v| v * IN2M))).collect();
    Terrain::build(&PlainTerrain { walls, cells, cell_params: GRID, ..Default::default() })
}

/// Nobody is sent over a test the drawn way does not take. The way with the whole inch would touch the Dangerous ground beside it with the
/// rim of the base, for a model that starts at a wall and for an oval one, whose test is counted with the circle round it.
#[test]
fn the_way_round_adds_no_dangerous_test() {
    let rank = |x: f64, z: f64| (0..17).map(|k| [x, z + 1.3 * f64::from(k)]).collect::<Vec<_>>();
    let mut at_wall = table(&rank(2.3, 2.87), &[]);
    at_wall.0.positions[0][0][2] = 0.65 * IN2M;
    let mut rider = table(&rank(2.5, 3.55), &[]);
    rider.0.positions[0][0][2] = 1.5 * IN2M;
    on_oval(&mut rider, 0, (60.0, 35.0), 0.0);
    for (board, to, gap, walls) in [(&at_wall, [4.6, 0.65], "0.9", &[[[-0.63, -1.0], [-0.63, 2.0]]][..]), (&rider, [5.0, 1.5], "0.7", &[])] {
        assert_eq!(dropped(&open_ground(), board, NEW, RUSH, to, &[], true).0, Ok(vec![round("b")]));
        assert_eq!(dropped(&patch(DANGEROUS, 0..15, walls), board, NEW, RUSH, to, &[], true), (Ok(vec![passes(gap, "b")]), vec![]));
    }
}

/// Through a ruin 5.9" are free of the test for an Unstable one, more than 6" are not: the way round would be longer, so the drawn way stands.
#[test]
fn the_way_round_adds_no_test_for_an_unstable_ruin() {
    let board = table(&[[2.9, 1.3]], &[]);
    let go = |t: &Terrain| dropped(t, &board, NEW, RUSH, [5.9, 0.0], &[], true);
    let (told, way) = go(&open_ground());
    assert_eq!((told, length(&way) > 6.01), (Ok(vec![round("b")]), true), "{:.2}", length(&way));
    assert_eq!(go(&patch(RUINS, 12..18, &[])), (Ok(vec![passes("0.0", "b")]), vec![]));
}

/// The short side leads through a ruin (a test beyond 6"), a forest (6" at most) or over a ledge nobody can climb: 5.8" are drawn beside
/// it and pay none of that, so the model goes round the other side.
#[test]
fn the_long_side_is_taken_where_the_short_one_cannot_be() {
    let mut board = table(&[[1.5, 0.9]], &[]);
    board.0.positions[0][0] = [-1.4 * IN2M, 0.0, 0.6 * IN2M];
    let go = |t: &Terrain| dropped(t, &board, NEW, RUSH, [4.4, 0.6], &[], true);
    let (told, way) = go(&open_ground());
    assert_eq!((told, way.iter().any(|q| q[1] < -1.0)), (Ok(vec![round("b")]), true), "the short side: {way:?}");
    let cell = |kind: i32| Terrain::build(&PlainTerrain { cells: vec![[15.0, 14.0, f64::from(kind)]], cell_params: GRID, ..Default::default() });
    for (name, t) in [("ruin", cell(RUINS)), ("forest", cell(FOREST)), ("ledge", ledge())] {
        let (told, way) = go(&t);
        assert_eq!(told, Ok(vec![round("b")]), "{name}");
        assert!(way.iter().all(|q| q[1] > 0.5) && gap(&way, &[[1.5, 0.9]]) > 0.999, "{name}: {way:?}");
    }
}

/// What "a" is told for one straight drag after the other in one Rush, each of the model of that number from where its last one ended.
/// Each must stand as it is drawn, and none may ask for a Dangerous test.
fn by_hand(t: &Terrain, board: &(State, Vec<UnitStatic>), drags: &[(usize, [f64; 2])]) -> Vec<Result<Vec<String>, String>> {
    let mut trails: Vec<Vec<[f64; 2]>> = board.0.positions[0].iter().map(|p| vec![[p[0], p[2]]]).collect();
    drags.iter().map(|&(i, to)| {
        let gone = trails.iter().map(Vec::len).collect();
        trails[i].push(to.map(|v| v * IN2M));
        let placed = trails.iter().map(|w| w[w.len() - 1]).map(|q| [q[0], 0.0, q[1]]).collect();
        let walked: Vec<Vec<[f64; 2]>> = trails.iter().map(|w| if w.len() > 1 { w.clone() } else { vec![] }).collect();
        assert!(!crate::mv::step::placed_landing(&board.0, 0, t, &walked, 0.0, true, NEW).dangerous.contains(&true));
        let (check, ways) = check_move_ways(&board.1, &board.0, 0, seams(NEW), t, &Drop { mode: RUSH, placed, trails: walked, gone, ..Default::default() }, true);
        assert!(ways.is_empty(), "{ways:?}");
        match check { Check::Ok { lines } => Ok(texts(&lines)), Check::Refused { reason } => Err(reason) }
    }).collect()
}

/// A wood at x 0 to 3, z -3 to 0, and two models 1.4" before it.
fn at_a_wood(foes: &[[f64; 2]], z: [f64; 2]) -> ((State, Vec<UnitStatic>), Terrain) {
    let mut board = table(foes, &[]);
    pair(&mut board, [-1.4, z[1]]);
    board.0.positions[0][0] = [-1.4 * IN2M, 0.0, z[0] * IN2M];
    (board, Terrain::build(&PlainTerrain { cells: vec![[15.0, 14.0, f64::from(FOREST)]], cell_params: GRID, ..Default::default() }))
}

/// What the two are told for a Rush 5.8" straight ahead, and their ways in inches: the same with the lines of the drag and without.
fn ahead((board, wood): &((State, Vec<UnitStatic>), Terrain)) -> (Check, Vec<Vec<[f64; 2]>>) {
    let from = &board.0.positions[0];
    let drop = Drop { mode: RUSH, placed: from.iter().map(|p| [p[0] + 5.8 * IN2M, 0.0, p[2]]).collect(), ..Default::default() };
    let trails = from.iter().zip(&drop.placed).map(|(a, b)| vec![[a[0], a[2]], [b[0], b[2]]]).collect();
    let told = |drop: &Drop| check_move_ways(&board.1, &board.0, 0, seams(NEW), wood, drop, true);
    let (check, ways) = told(&drop);
    assert_eq!(told(&Drop { trails, ..drop }), (check.clone(), ways.clone()));
    (check, ways.iter().map(|w| w.iter().map(|q| q.map(|v| v / IN2M)).collect()).collect())
}

/// Two models walk through a wood and a base each. While one of them goes through the wood it holds both to 6", so each is looked for a way
/// with the other one standing: both go round the wood, on their own side. Drawn by hand, three straight drags a model, it stands too.
#[test]
fn two_models_go_round_a_wood_each() {
    let foes = [[1.5, 0.5], [1.5, -1.5]];
    let both = at_a_wood(&foes, [0.5, -1.5]);
    let (check, ways) = ahead(&both);
    let Check::Ok { lines } = check else { panic!("{check:?}") };
    assert_eq!(texts(&lines), [round("b")]);
    assert!(ways.iter().all(|way| (6.5..12.01).contains(&length(way)) && gap(way, &foes) > 0.999), "{ways:?}");
    let drags = [(0, [-1.4, 3.0]), (0, [4.4, 3.0]), (0, [4.4, 0.5]), (1, [-1.4, -4.0]), (1, [4.4, -4.0]), (1, [4.4, -1.5])];
    assert_eq!(by_hand(&both.1, &both.0, &drags), vec![Ok(vec![]); 6]);
}

/// The first model has a way of 5.8" through the wood, its mate only one of 10" round it. So the first one goes round it as well: in the
/// wood it would hold both to 6".
#[test]
fn a_model_leaves_the_wood_for_its_mate() {
    let went = |foes: &[[f64; 2]], z: [f64; 2]| {
        let (check, ways) = ahead(&at_a_wood(foes, z));
        assert!(matches!(check, Check::Ok { .. }), "{check:?}");
        ways.iter().map(|w| length(w)).collect::<Vec<_>>()
    };
    let alone = went(&[[1.5, 2.6]], [0.5, -9.0]);
    assert!((5.8..6.0).contains(&alone[0]), "{alone:?}");
    let both = went(&[[1.5, 2.6], [1.5, -2.2], [1.5, -3.5]], [0.5, -2.2]);
    assert!(both.iter().all(|w| (9.5..12.01).contains(w)), "{both:?}");
}

/// The mate has nobody in his way and walks through the wood as drawn: that holds both to 6", and the unit in the way is named.
#[test]
fn a_mate_in_the_wood_holds_the_way_round_to_six_inches() {
    assert_eq!(ahead(&at_a_wood(&[[1.5, 0.5]], [0.5, -2.5])), (Check::Refused { reason: barred("b") }, vec![]));
}

/// Two of five have their ways round the wood, the last one stands in a lane between two walls and cannot pass "bh": that unit is named,
/// not the one the others go round.
#[test]
fn the_unit_that_is_in_the_way_at_the_end_is_named() {
    let lane = |friends: &[[f64; 2]]| {
        let mut board = table(&[[1.5, 0.5], [1.5, -1.5]], friends);
        board.0.positions[0] = [0.5, -1.5, 2.5, 4.5, 6.5].map(|z| [-1.4 * IN2M, 0.0, z * IN2M]).to_vec();
        board.0.alive[0] = 5;
        board.0.wounds[0] = vec![1; 5];
        Rc::make_mut(&mut board.0.radii)[0] = vec![R * IN2M; 5];
        let walls = [5.5, 7.5].map(|z| [[-15.0 * IN2M, z * IN2M], [15.0 * IN2M, z * IN2M]]).to_vec();
        let cells = vec![[15.0, 14.0, f64::from(FOREST)]];
        ahead(&(board, Terrain::build(&PlainTerrain { walls, cells, cell_params: GRID, ..Default::default() }))).0
    };
    assert!(matches!(lane(&[]), Check::Ok { .. }), "{:?}", lane(&[]));
    assert_eq!(lane(&[[1.5, 6.5]]), Check::Refused { reason: barred("bh") });
}

/// Strider steps out of a wood beside a cliff: the short side is shut by the cliff, the wood holds nobody back, and the long side is
/// found. Drawn by hand it stands as well.
#[test]
fn strider_leaves_a_wood_by_the_side_away_from_the_cliff() {
    let mut board = table(&[[1.5, 0.9]], &[]);
    board.0.positions[0][0] = [-1.4 * IN2M, 0.0, 0.7 * IN2M];
    ruled(&mut board.0, |u, p| if u == 0 { p.special_rules.push("Strider".into()); });
    let level_in = (0..24 * 16).map(|c| if c / 24 < 8 && c % 24 == 12 { 6.0 } else { 0.0 }).collect();
    let t = Terrain::build(&PlainTerrain {
        cells: vec![[14.0, 15.0, f64::from(FOREST)]],
        tiers: Some(TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in, ladders: vec![], stairs: vec![] }),
        cell_params: GRID,
        ..Default::default()
    });
    let strider = |inches: &str| format!("Strider: a moves {inches}\" through Difficult terrain, not held to 6\"");
    let (told, way) = dropped(&t, &board, NEW, RUSH, [4.4, 0.7], &[], true);
    assert_eq!(told, Ok(vec![round("b"), strider(&format!("{:.1}", length(&way)))]));
    assert!(way.iter().all(|q| q[1] > 0.6) && gap(&way, &[[1.5, 0.9]]) > 0.999, "{way:?}");
    assert_eq!(by_hand(&t, &board, &[(0, [-1.4, 3.3]), (0, [4.4, 3.3]), (0, [4.4, 0.7])]), [Ok(vec![]), Ok(vec![strider("8.4")]), Ok(vec![strider("11.0")])]);
}

/// Everybody in a Firefight game, on ground 2" high with a gap 2" deep: `wide` cells of 1.5" from x 0 on, in these rows of 32.
fn over_a_gap(board: &mut (State, Vec<UnitStatic>), wide: usize, rows: std::ops::Range<usize>) -> Terrain {
    ruled(&mut board.0, |_, p| p.game_system = "gff".into());
    let level_in = (0..48 * 32).map(|c| if rows.contains(&(c / 48)) && (24..24 + wide).contains(&(c % 48)) { 0.0 } else { 2.0 }).collect();
    Terrain::build(&PlainTerrain { tiers: Some(TierGrid { nx: 48, nz: 32, cell_in: 1.5, level_in, ladders: vec![], stairs: vec![] }), cell_params: GRID, ..Default::default() })
}

/// The short side leads over a gap a skirmish model would have to jump, four dice on a way that was drawn over firm ground: the long side
/// is taken, 11" that ask for nothing.
#[test]
fn the_way_round_adds_no_jump() {
    let mut board = table(&[[1.5, 1.0]], &[]);
    board.0.positions[0][0] = [-1.4 * IN2M, 0.0, 0.7 * IN2M];
    let t = over_a_gap(&mut board, 2, 0..16);
    let (told, way) = dropped(&t, &board, NEW, RUSH, [4.4, 0.7], &[], true);
    assert_eq!(told, Ok(vec![round("b")]));
    assert!(way.iter().all(|q| q[1] > 0.6) && gap(&way, &[[1.5, 1.0]]) > 0.999, "{way:?}");
}

/// The gap goes on to both table edges, so the drawn way jumps it too. 1.5" wide it is a jump of two dice, and of two dice on the way round:
/// that one is taken. 3" wide the way round, which crosses it at an angle, asks for a fourth die, and the drop is refused.
#[test]
fn a_way_round_jumps_only_with_the_dice_of_the_drawn_one() {
    let mut board = table(&[[3.6, 0.6]], &[]);
    board.0.positions[0][0] = [-0.8 * IN2M, 0.0, 0.0];
    let t = over_a_gap(&mut board, 1, 0..32);
    let jumps = |n: u32| format!("a: model 1 jumps a 2 in gap - {n} dice at 2+, the jump does not count toward the move");
    assert_eq!(dropped(&t, &board, NEW, RUSH, [6.4, 0.0], &[], true).0, Ok(vec![round("b"), jumps(2)]));
    let t = over_a_gap(&mut board, 2, 0..32);
    assert_eq!(dropped(&t, &board, NEW, RUSH, [6.4, 0.0], &[], true).0, Err(barred("b")));
}

/// Strider jumps off a floor 6" up onto a shelf: 4.998" down as it is drawn, 5.003" on the short way round. Both ask three dice for the
/// jump, but whoever fails it falls with five dice on the one and with six on the other, so that way is none. Onto shelves of one height it is.
#[test]
fn a_way_round_adds_no_die_to_a_fall() {
    let mut board = table(&[[3.6, 0.7]], &[]);
    board.0.positions[0][0] = [-0.8 * IN2M, 6.0 * IN2M, 0.1 * IN2M];
    ruled(&mut board.0, |u, p| {
        p.game_system = "gff".into();
        if u == 0 { p.special_rules.push("Strider".into()); }
    });
    let slab = |x: [f64; 2], z: [f64; 2], top: f64| Slab {
        c: [(x[0] + x[1]) / 2.0 * IN2M, (z[0] + z[1]) / 2.0 * IN2M],
        he: [(x[1] - x[0]) / 2.0 * IN2M, (z[1] - z[0]) / 2.0 * IN2M],
        yaw: 0.0,
        y0: (top - 0.1) * IN2M,
        y1: top * IN2M,
    };
    let ruin = |low: f64| {
        let slabs = vec![slab([-2.0, 0.0], [-2.0, 2.0], 6.0), slab([-2.0, 1.5], [0.0, 2.0], 1.002), slab([-2.0, 1.5], [-2.0, 0.0], low)];
        let sandbox = vec![Obb { c: [-0.25 * IN2M, 0.0], he: [1.75 * IN2M, 2.0 * IN2M], yaw: 0.0, kind: RUINS, slabs }];
        Terrain::build(&PlainTerrain { sandbox, cell_params: GRID, ..Default::default() })
    };
    let go = |low: f64, via: &[[f64; 2]]| dropped(&ruin(low), &board, NEW, RUSH, [6.4, 0.1], via, true);
    let (told, way) = go(1.002, &[]);
    let told = told.expect("shelves of one height");
    assert!(told[0] == round("b") && told.iter().any(|l| l.contains("model 1 jumps") && l.contains(" 3 dice at 2+")), "{told:?}");
    assert!(way.iter().any(|q| q[1] < -1.0), "{way:?}");
    assert_eq!(go(0.997, &[]).0, Err(barred("b")));
    let by_hand = go(0.997, &[[2.6, 3.0], [4.6, 3.0]]);
    assert!(by_hand.0.is_ok() && by_hand.1.is_empty(), "{by_hand:?}");
}

/// The friend is met before the enemy, whose number is the lower one.
#[test]
fn the_line_names_the_units_as_the_way_meets_them() {
    let board = table(&[[5.0, 1.0]], &[[2.4, 1.0]]);
    assert_eq!(dropped(&open_ground(), &board, NEW, RUSH, [7.4, 0.0], &[], true).0, Ok(vec![round("bh, b")]));
}

/// On random boards, with a round and an oval base, beside a wall and not, on the flat, between ledges and beside a gap: no way that is
/// taken asks for a throw the drawn one does not ask for, and nobody is refused or passes too close where a plain way without a test, drawn by hand round either side, would do.
#[test]
fn the_way_round_is_as_good_as_one_drawn_by_hand() {
    let mut seed = 20261230u64;
    let mut rnd = |lo: f64, hi: f64| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        lo + (hi - lo) * (seed % 100_000) as f64 / 100_000.0
    };
    let (mut taken, mut free, mut none) = (0, 0, 0);
    for n in 0..1600 {
        // On every other board the ground lies beyond the middle line, one cell of it between start and end, and the short side leads there.
        let beside = n % 2 == 1;
        // On every fourth one a gap 3" wide and 2" deep is there, in a game where a model jumps it. A base that hangs over its edge from the
        // start is not asked: the search cannot shut an edge that near, so the player draws the way.
        let gap = n % 4 == 1;
        let from = if beside { [-1.4, if gap { rnd(0.66, 0.9) } else { rnd(0.3, 0.62) }] } else { [0.0, 0.0] };
        // Beside a wall and closer than the inch at once a model has no hair of room to leave on a string.
        let nearest = if n % 3 == 0 { 2.35 } else { 2.0 };
        let foes: Vec<[f64; 2]> = (0..1 + n % 3).map(|_| [from[0] + rnd(nearest, 4.0), from[1] + if beside { rnd(0.0, 1.0) } else { rnd(-2.0, 2.0) }]).collect();
        let mut board = table(&foes, &[]);
        board.0.positions[0][0] = [from[0] * IN2M, 0.0, from[1] * IN2M];
        if n % 2 == 0 { on_oval(&mut board, 0, (60.0, 35.0), 0.0); }
        let mut cells = Vec::new();
        let (rows, part) = if beside { (12..15, 0.3) } else { (12..18, 0.15) };
        for (x, z) in rows.flat_map(|z| (14..18).map(move |x| (x, z))) {
            if rnd(0.0, 1.0) < part { cells.push([f64::from(x), f64::from(z), f64::from([DANGEROUS, RUINS, FOREST][rnd(0.0, 2.99) as usize])]); }
        }
        let walls = if n % 3 == 0 { vec![[-1.0, 1.0].map(|z| [(from[0] - 0.65) * IN2M, z * IN2M])] } else { vec![] };
        // A ledge of 6" three inches off the middle line on some boards, on one side of it or both.
        let high = [n % 8 == 0, n % 12 == 0];
        if gap { ruled(&mut board.0, |_, p| p.game_system = "gff".into()); }
        let level_in = (0..24 * 16).map(|c| {
            if gap { return if c / 24 < 8 && c % 24 == 12 { 0.0 } else { 2.0 }; }
            if (12..15).contains(&(c % 24)) && (c / 24 == 6 && high[0] || c / 24 == 9 && high[1]) { 6.0 } else { 0.0 }
        }).collect();
        let tiers = Some(TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in, ladders: vec![], stairs: vec![] });
        let t = Terrain::build(&PlainTerrain { walls, cells, tiers, cell_params: GRID, ..Default::default() });
        let to = [from[0] + rnd(5.2, 6.8), from[1] + if beside { 0.0 } else { rnd(-0.5, 0.5) }];
        let (told, way) = dropped(&t, &board, NEW, RUSH, to, &[], true);
        // The Dangerous test, the dice of the jumps and those of a fall, each asked where the game asks it.
        let throws = |way: &[[f64; 2]]| {
            let trails: Vec<Vec<[f64; 2]>> = vec![way.iter().map(|q| q.map(|v| v * IN2M)).collect()];
            let dangerous = crate::mv::step::placed_landing(&board.0, 0, &t, &trails, 0.0, true, NEW).dangerous == [true];
            let drop = Drop { mode: RUSH, placed: vec![[to[0] * IN2M, 0.0, to[1] * IN2M]], trails, ..Default::default() };
            let jumps = crate::activation::jump_dice_of(&board.0, 0, seams(NEW), &t, &drop);
            (dangerous, jumps.iter().map(|j| j.1).sum::<u32>(), jumps.iter().map(|j| crate::mv::jump::inches_up(j.2)).sum::<u32>())
        };
        let drawn = throws(&[from, to]);
        let more = |way: &[[f64; 2]]| { let n = throws(way); n.0 && !drawn.0 || n.1 > drawn.1 || n.2 > drawn.2 };
        let barred = matches!(&told, Err(why) if why.contains(" is in the way. "));
        if barred || told.as_ref().is_ok_and(|l| l.iter().any(|l| l.contains(" passes "))) {
            none += 1;
            for (x, z) in [-4.0, -3.6, -3.2, -2.3, -2.0, 2.0, 2.3, 3.2, 3.6, 4.0].into_iter().flat_map(|z| [(0.0, z), (0.8, z), (1.6, z)]) {
                let hand = [[from[0] + x, from[1] + z], [to[0] - x, from[1] + z]];
                let (by_hand, moved) = dropped(&t, &board, NEW, RUSH, to, &hand, true);
                let does = moved.is_empty() && if barred { by_hand.is_ok() } else { by_hand == Ok(vec![]) };
                assert!(!does || throws(&[from, hand[0], hand[1], to]) != (false, 0, 0), "board {n}: {foes:?} to {to:?} is {told:?}, over {hand:?} it is {by_hand:?}");
            }
        }
        if told.is_err() || way.is_empty() { continue; }
        taken += 1;
        free += usize::from(!drawn.0);
        assert!(!more(&way), "board {n}: {foes:?} to {to:?} over {way:?}");
    }
    assert!(taken > 100 && free > 40 && none > 100, "{taken} ways round, {free} of them beside a drawn way without a test, {none} times none");
}
