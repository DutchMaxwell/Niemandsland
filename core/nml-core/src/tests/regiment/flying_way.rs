//! What a block passes on its way (AoF: Regiments Advanced Rules v3.6.1 p. 16, Flying; army books v3.6.1, Traversal): a model with Flying
//! goes over units, walls and buildings, one with Traversal through units only, and one without either stops the block. The place where
//! the block turns is part of the way; its end is legal for every model. Inches; 25 mm bases.
use super::charge_reach::{facing_off, put, BASE_IN};
use super::block_move::piece_board;
use super::charge_ground::charge;
use super::*;
use crate::acts::{PENDING_EPOCH_AOFR_BLOCK_MOVE as NEW, PENDING_EPOCH_AOFR_CHARGE_ALIGN as ALIGN};
use crate::regiment_move::{check, BlockMove, Mode, Pose};
use crate::regiment_terrain::block_terrain;
use crate::terrain::Terrain;

const SQUAD: usize = 0;
/// The other unit of the squad's side, joined to it in the cases with a Hero, and two enemies.
const HERO: usize = 1;
const NEAR: usize = 2;

/// Unit `u` alone gets `rule`.
fn gets(st: &mut State, u: usize, rule: &str) {
    let (mut list, mut roster) = (st.profiles.list.clone(), (*st.roster).clone());
    let mut own = list[roster.profile[u]].clone();
    own.special_rules.push(rule.into());
    roster.profile[u] = list.len();
    list.push(own);
    (st.profiles, st.roster) = (Rc::new(crate::state::Profiles { list, index: Default::default() }), Rc::new(roster));
}

/// Unit 0 as a rank of five in the middle, facing +z, its front 0.49" ahead of its centre. The others are off the way.
fn rank() -> State {
    let mut st = facing_off(1, 5, 5, [0.0, 0.0], 0.0);
    for (u, x) in [(1, -20.0), (2, -16.0), (3, -12.0)] { put(&mut st, u, 1, 1, [x, -20.0], 0.0); }
    round(&mut st);
    st
}

/// Every model's round base, for the readings that ask no block.
fn round(st: &mut State) {
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_IN * IN2M / 2.0; p.len()]).collect());
}

/// The same rank with a Hero joined to it, right beside its left end, at x = 2.95" to 3.94".
fn with_hero() -> State {
    let mut st = rank();
    put(&mut st, HERO, 1, 1, [3.0 * BASE_IN, 0.0], 0.0);
    st.regiment[HERO] = None;
    (st.attached, st.attached_to) = (Rc::new(vec![vec![HERO], vec![], vec![], vec![]]), Rc::new(vec![None, Some(SQUAD), None, None]));
    st
}

fn open() -> Terrain { piece_board(0, &[], &[], &[]) }

fn wall(z: f64, [from, to]: [f64; 2]) -> Terrain {
    piece_board(0, &[], &[[[from * IN2M, z * IN2M], [to * IN2M, z * IN2M]]], &[])
}

/// The drop's two questions about a block move of unit 0 by `[x, z]` from its centre, facing `deg`: the units, then the ground.
fn drop_at(st: &State, t: &Terrain, epoch: u32, [x, z]: [f64; 2], deg: f64, mode: Mode, band: f64) -> Result<BlockMove, String> {
    let c = crate::regiment::block(st, SQUAD).unwrap().centre;
    let to = Pose { centre: [c[0] + x * IN2M, 0.0, c[2] + z * IN2M], facing_rad: deg.to_radians() };
    let mv = check(st, SQUAD, "A", to, mode, band)?;
    block_terrain(st, SQUAD, "A", Seams { rules_epoch: epoch, ..Default::default() }, t, &mv, 0.0).map(|_| mv)
}

/// Advance and Rush straight ahead over one model of another unit, an enemy or a friend, that stands clear of both ends.
#[test]
fn a_block_that_flies_or_traverses_passes_another_unit() {
    for (mode, far) in [(Mode::Advance, 6.0), (Mode::Rush, 12.0)] {
        for other in [NEAR, HERO] {
            for (rule, passes) in [("Fast", false), ("Flying", true), ("Traversal", true)] {
                let mut st = rank();
                gets(&mut st, SQUAD, rule);
                put(&mut st, other, 1, 1, [1.0, 3.0], 0.0);
                let went = drop_at(&st, &open(), NEW, [0.0, far], 0.0, mode, far);
                assert_eq!(went.is_ok(), passes, "{mode:?} over unit {other} with {rule}: {went:?}");
                assert!(passes || went.unwrap_err().contains("never move through another unit"));
            }
        }
    }
}

/// A wall right across the way, and a building: Flying alone passes them.
#[test]
fn only_flying_passes_a_wall_and_a_building() {
    // tier cells (7, 9) and (8, 9): x from -3" to 3", z from 3" to 6"
    let house = piece_board(0, &[], &[], &[151, 152]);
    for (ground, why) in [(wall(3.0, [-1.0, 1.0]), "wall"), (house, "building")] {
        for (rule, passes) in [("Fast", false), ("Traversal", false), ("Flying", true)] {
            let mut st = rank();
            gets(&mut st, SQUAD, rule);
            let went = drop_at(&st, &ground, NEW, [0.0, 8.0], 0.0, Mode::Rush, 12.0);
            assert_eq!(went.is_ok(), passes, "{why} with {rule}: {went:?}");
            assert!(passes || went.unwrap_err().contains(why));
        }
    }
}

/// Every model goes by its own unit's rules: what stands before the squad stops the squad, what stands before the Hero stops the Hero.
#[test]
fn squad_and_hero_each_pass_by_their_own_rule() {
    let hero_x = 3.0 * BASE_IN;
    for (who, rule) in [(SQUAD, "Flying"), (HERO, "Flying"), (SQUAD, "Traversal"), (HERO, "Traversal")] {
        let mut st = with_hero();
        gets(&mut st, who, rule);
        for (lane, x) in [(SQUAD, 0.0), (HERO, hero_x)] {
            let mut met = st.clone();
            // half a base wide, so it stands before one of the two alone
            put(&mut met, NEAR, 1, 1, [if lane == SQUAD { x } else { x + 0.5 }, 3.0], 0.0);
            let went = drop_at(&met, &open(), NEW, [0.0, 6.0], 0.0, Mode::Advance, 6.0);
            assert_eq!(went.is_ok(), lane == who, "{rule} for {who}, a unit before {lane}: {went:?}");
            let went = drop_at(&st, &wall(3.0, [x - 0.2, x + 0.2]), ALIGN, [0.0, 6.0], 0.0, Mode::Advance, 6.0);
            assert_eq!(went.is_ok(), lane == who && rule == "Flying", "{rule} for {who}, a wall before {lane}: {went:?}");
        }
    }
}

/// 4" ahead, a quarter turn, 5" ahead. What lies under the turned block alone is passed, not stood on.
#[test]
fn a_flying_block_turns_above_a_unit_a_wall_and_a_building() {
    // the turned rank covers z from 1.5" to 6.5" at x within half an inch; tier cell (8, 9): x from 0" to 3", z from 3" to 6"
    let grounds = [(open(), true, "another unit"), (wall(6.0, [-0.3, 0.3]), false, "a wall"), (piece_board(0, &[], &[], &[152]), false, "a building")];
    for (ground, unit, what) in grounds {
        for epoch in [NEW, ALIGN] {
            for (rule, passes) in [("Fast", false), ("Flying", true)] {
                let mut st = rank();
                gets(&mut st, SQUAD, rule);
                if unit { put(&mut st, NEAR, 1, 1, [0.0, 6.0], 0.0); }
                let went = drop_at(&st, &ground, epoch, [5.0, 4.0], 90.0, Mode::Rush, 12.0);
                assert_eq!(went.is_ok(), passes, "turned above {what} with {rule} at {epoch}: {went:?}");
            }
        }
    }
}

/// The Hero turns above a wall that the squad never touches: his own rule counts there too.
#[test]
fn a_hero_turns_above_a_wall_by_his_own_rule() {
    // with him the block is two ranks deep, its centre half a base behind the front rank; a quarter turn to its left carries him to the
    // far end of the turned rank, half a base to its front
    let ground = wall(4.0 - BASE_IN / 2.0 + 3.0 * BASE_IN, [-BASE_IN / 2.0 - 0.3, -BASE_IN / 2.0 + 0.3]);
    for (who, passes) in [(SQUAD, false), (HERO, true)] {
        let mut st = with_hero();
        gets(&mut st, who, "Flying");
        let went = drop_at(&st, &ground, ALIGN, [-5.0, 4.0], -90.0, Mode::Rush, 12.0);
        assert_eq!(went.is_ok(), passes, "Flying for {who}: {went:?}");
    }
}

/// Nobody ends on another unit, within 1" of one, on a wall, in a building or off the table, whatever the way was.
#[test]
fn the_end_stays_legal_for_a_flying_block() {
    let mut st = rank();
    gets(&mut st, SQUAD, "Flying");
    let go = |st: &State, t: &Terrain, z: f64| drop_at(st, t, ALIGN, [0.0, z], 0.0, Mode::Rush, 12.0).map(|_| ()).unwrap_err();
    let mut met = st.clone();
    put(&mut met, NEAR, 1, 1, [0.0, 6.0 + BASE_IN + 0.5], 0.0);
    assert!(go(&met, &open(), 6.0).contains("never within 1\""));
    assert!(go(&met, &open(), 7.0).contains("would end on"));
    assert!(go(&st, &wall(6.0, [-1.0, 1.0]), 6.0).contains("impassable terrain or on a wall"));
    assert!(go(&st, &piece_board(0, &[], &[], &[151, 152]), 5.0).contains("building") || go(&st, &piece_board(0, &[], &[], &[151, 152]), 5.0).contains("impassable"));
    let mut edge = st.clone();
    put(&mut edge, SQUAD, 5, 5, [0.0, 16.0], 0.0);
    assert!(go(&edge, &open(), 8.0).contains("leave the table"));
}

/// The player's own release goes the same way, and the log names the rule with what it passed.
#[test]
fn the_players_release_names_the_rule() {
    use crate::activation::{check_move, BlockPose, Check, Drop};
    let house = piece_board(0, &[], &[], &[151, 152]);
    for (rule, told) in [("Fast", [None; 2]), ("Flying", [Some("flying"); 2]), ("Traversal", [Some("traversal"), None])] {
        let mut st = rank();
        gets(&mut st, SQUAD, rule);
        let mut list = st.profiles.list.clone();
        list.iter_mut().for_each(|p| (p.move_bands.advance, p.move_bands.rush) = (6.0, 12.0));
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        let mut met = st.clone();
        put(&mut met, NEAR, 1, 1, [1.0, 3.0], 0.0);
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let stats: Vec<UnitStatic> = st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, NEW)).collect();
        let front = BlockPose { anchor: [0.0, 0.0, (8.0 + BASE_IN / 2.0) * IN2M], facing_rad: 0.0, ranks: None, walk: None };
        let drop = Drop { mode: crate::sim::RUSH, pose: Some(front), ..Default::default() };
        for ((st, ground), told) in [(&met, &open()), (&st, &house)].into_iter().zip(told) {
            match check_move(&stats, st, SQUAD, Seams { rules_epoch: NEW, ..Default::default() }, ground, &drop, true) {
                Check::Ok { lines } => {
                    let named: Vec<_> = lines.iter().filter(|l| l.rule != "pivot").map(|l| l.rule).collect();
                    assert_eq!(named, Vec::from_iter(told), "{rule}");
                }
                other => assert!(told.is_none(), "{rule}: {}", if let Check::Refused { reason } = other { reason } else { String::new() }),
            }
        }
    }
}

/// The computer's own move toward a place behind a unit that closes the way: with either rule it goes on over it.
#[test]
fn the_computer_takes_the_way_over_a_unit() {
    let far = |rule: &str, epoch: u32| {
        let mut st = rank();
        gets(&mut st, SQUAD, rule);
        put(&mut st, NEAR, 15, 15, [0.0, 3.0], 0.0);
        round(&mut st);
        let land = crate::mv::step::MoveRules { rules_epoch: epoch }
            .plain_move(&st, &open(), SQUAD, [0.0, 0.0, (12.0 * IN2M) as f32], 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
        (land.end.iter().map(|p| f64::from(p[2]) / IN2M).sum::<f64>() / land.end.len() as f64, land.notes.lines.clone())
    };
    assert!(far("Fast", NEW).0 < 1.1, "on foot it stops 1\" short: {:?}", far("Fast", NEW));
    for rule in ["Flying", "Traversal"] {
        let (z, lines) = far(rule, NEW);
        assert!((z - 12.0).abs() < 0.01, "{rule}: {z}");
        assert!(lines.iter().any(|(_, l)| l.starts_with(&format!("{rule}: "))), "{lines:?}");
    }
}

/// A charge past a unit that screens the target over its whole width.
#[test]
fn a_charge_passes_the_unit_that_screens_its_target() {
    for (rule, passes) in [("Fast", false), ("Flying", true), ("Traversal", true)] {
        let mut st = facing_off(10, 10, 5, [0.0, 10.0], 180.0);
        gets(&mut st, SQUAD, rule);
        put(&mut st, NEAR, 30, 30, [0.0, 5.0], 0.0);
        let mut clear = st.clone();
        put(&mut clear, NEAR, 1, 1, [-16.0, -20.0], 0.0);
        assert_eq!(charge(&clear, &wall(5.0, [-30.0, 30.0])).is_ok(), rule == "Flying", "a wall, {rule}");
        let land = charge(&st, &open());
        assert_eq!(land.is_ok(), passes, "{rule}");
        let Ok(land) = land else { continue };
        assert_eq!(land.hit.map(|h| h.side), Some(crate::regiment::Arc::Front));
        assert!(land.notes.lines.iter().any(|(_, l)| l.starts_with(&format!("{rule}: "))), "{:?}", land.notes.lines);
    }
}

/// The step after a melee, 3" ahead over a friend or a wall that lies clear of both ends.
#[test]
fn the_step_after_a_melee_passes_a_friend_and_a_wall_by_the_same_rules() {
    use crate::sim::post_melee_block::post_melee_block;
    let seams = Seams { rules_epoch: ALIGN, movement: true, hero_attach: true, ..Default::default() };
    let step = |st: &State, t: &Terrain| {
        let c = crate::regiment::block(st, SQUAD).unwrap().centre;
        let to = Pose { centre: [c[0], 0.0, c[2] + 3.0 * IN2M], facing_rad: 0.0 };
        post_melee_block(st, SQUAD, "A", to, seams, t)
    };
    for (rule, unit, ground) in [("Fast", false, false), ("Flying", true, true), ("Traversal", true, false)] {
        let mut st = rank();
        gets(&mut st, SQUAD, rule);
        let mut met = st.clone();
        put(&mut met, HERO, 1, 1, [0.0, 1.0], 0.0);
        let (over, through) = (step(&met, &open()), step(&st, &wall(1.5, [-1.0, 1.0])));
        assert_eq!((over.is_ok(), through.is_ok()), (unit, ground), "{rule}: {:?} {:?}", over.map(|o| o.1), through.map(|o| o.1));
        if let Ok((_, lines)) = step(&met, &open()) {
            assert!(lines.iter().any(|l| l.starts_with(&format!("{rule}: "))), "{lines:?}");
        }
    }
    for (who, lane) in [(SQUAD, SQUAD), (SQUAD, HERO), (HERO, SQUAD), (HERO, HERO)] {
        let mut st = with_hero();
        gets(&mut st, who, "Flying");
        put(&mut st, NEAR, 1, 1, [if lane == SQUAD { 0.0 } else { 3.0 * BASE_IN + 0.5 }, 1.0], 0.0);
        assert_eq!(step(&st, &open()).is_ok(), who == lane, "Flying for {who}, a unit before {lane}");
    }
}

/// Both sides stand after a melee and a friend stands right behind the charger. Who passes him steps back over him, until he is an inch away
/// from him too, straight or on a shorter slant; who does not stays close.
#[test]
fn the_step_back_to_an_inch_asks_each_model() {
    use crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION as BACK;
    let seams = Seams { rules_epoch: BACK, movement: true, hero_attach: true, ..Default::default() };
    let back = |who: Option<usize>, x: f64| {
        let mut st = with_hero();
        if let Some(who) = who { gets(&mut st, who, "Flying"); }
        // unit 0 faces +z and touches unit 2 there; the friend, unit 3, has unit 0's side
        put(&mut st, NEAR, 5, 5, [0.0, BASE_IN], 180.0);
        put(&mut st, 3, 1, 1, [x, -BASE_IN - 0.02], 0.0);
        st.player = vec![1, 1, 2, 1];
        round(&mut st);
        let end = solve_post_melee_separation(&st, &open(), SQUAD, NEAR, seams).expect("somewhere to step");
        let statics: Vec<UnitStatic> = st.profiles.list.iter().map(|p| UnitStatic { name: p.name.clone(), ..Default::default() }).collect();
        let (mut tray, mut shot) = (Tray::supplied(vec![]), ShootResult::default());
        consolidate_after_melee(&mut st, &statics, Cover::Board(&open()), seams, SQUAD, NEAR, Some((&mut tray, &mut shot)));
        let said = |lines: Vec<String>| lines.iter().filter(|l| l.starts_with("Flying: ")).count();
        let gaps = [NEAR, 3].map(|v| crate::regiment::rects_gap_m(&crate::regiment_move::standing_rects(&st, SQUAD), &st, v) / IN2M);
        (end.separated_1in, end.dist_in, [said(shot.log), said(tray.all_lines().into_iter().map(|l| l.text).collect())], gaps)
    };
    // the friend's base, his 0.02" behind and the inch beyond him; past the Hero alone a slant is shorter
    let straight = 2.0 * BASE_IN + 1.02;
    for (who, x, least, most) in [(SQUAD, 0.0, straight - 0.01, straight + 0.01), (HERO, 3.0 * BASE_IN + 0.5, 1.5, straight - 0.5)] {
        let (clear, far, told, gaps) = back(Some(who), x);
        assert!(clear && (least..most).contains(&far), "{who} steps back over the friend behind him: {far}");
        assert!(gaps.iter().all(|g| *g > 0.999), "an inch from the enemy and from the friend: {gaps:?}");
        assert_eq!(told, [1, 1], "one line in each log");
    }
    for who in [None, Some(HERO)] {
        let (clear, far, told, _) = back(who, 0.0);
        assert!(!clear && far < 0.1, "the friend holds the squad on foot, Flying for {who:?}: {far}");
        assert_eq!(told, [0, 0]);
    }
}

/// The unit that was charged closes up itself: the same passage, told once in each log.
#[test]
fn the_targets_own_closing_names_what_it_passes() {
    let mut st = rank();
    gets(&mut st, NEAR, "Traversal");
    put(&mut st, NEAR, 5, 5, [0.0, 10.0], 180.0);
    put(&mut st, 3, 1, 1, [4.0, 10.0], 0.0);
    let b = Pose::from(&crate::regiment::block(&st, NEAR).unwrap());
    let to = |x: f64| Pose { centre: [b.centre[0] + x * IN2M, 0.0, b.centre[2]], ..b };
    for (x, lines) in [(0.5, 0), (8.0, 1)] {
        let hit = crate::mv::block::ChargeHit { unit: 1, side: crate::regiment::Arc::Front, target: Some(to(x)), via: b };
        let (mut tray, mut shot) = (Tray::supplied(vec![]), ShootResult::default());
        let seams = Seams { rules_epoch: ALIGN, no_dangerous: true, ..Default::default() };
        crate::dangerous::closing_toll(&[], &st, &mut st.clone(), NEAR, &hit, Cover::Board(&open()), seams, &mut tray, &mut shot);
        assert_eq!((shot.log.len(), tray.all_lines().len()), (lines, lines), "{x} inches: {:?}", shot.log);
        assert!(shot.log.iter().all(|l| l.starts_with("Traversal: ")));
    }
}

/// The closing slide along the target's front passes a unit that already stands there, and never ends on it.
#[test]
fn the_closing_slide_passes_a_unit_on_the_same_front() {
    let start = |rule: &str| {
        let mut st = facing_off(10, 10, 5, [-1.5, 8.0], 180.0);
        put(&mut st, 1, 15, 15, [4.5, 0.0], 0.0);
        super::charge_ground::holding(&mut st);
        gets(&mut st, SQUAD, rule);
        put(&mut st, NEAR, 1, 1, [1.7, 1.2 + BASE_IN], 0.0);
        st
    };
    let told = |land: &crate::mv::step::Landing| {
        assert_eq!(land.hit.map(|h| h.side), Some(crate::regiment::Arc::Front));
        let left = land.end.iter().map(|p| f64::from(p[0]) / IN2M).fold(f64::INFINITY, f64::min) - BASE_IN / 2.0;
        (left, land.notes.lines.clone())
    };
    let beside = 1.7 + BASE_IN / 2.0;
    for rule in ["Flying", "Traversal"] {
        let (left, lines) = told(&charge(&start(rule), &open()).unwrap());
        assert!((left - beside).abs() < 0.01, "{rule}: right beside the unit it passed, {left}");
        assert!(lines.len() == 1 && lines[0].1.starts_with(&format!("{rule}: ")), "{lines:?}");
    }
    let (left, lines) = told(&charge(&start("Fast"), &open()).unwrap());
    assert!(left > beside + 1.0 && lines.iter().all(|(_, l)| l.starts_with("Pivot: ")), "on foot it comes round him: {left} {lines:?}");
}

/// A unit stands before the middle of a wide front, with room for the whole charger on either side of it. The computer closes up on the near
/// side. A player goes past it to the far one: let go a hair too far back, on that unit, his block ends right beside it; further is refused.
#[test]
fn a_players_charge_let_go_a_hair_too_far_ends_beside_the_unit_it_passed() {
    for rule in ["Flying", "Traversal"] {
        let mut st = facing_off(5, 5, 5, [-3.2, 6.0], 180.0);
        put(&mut st, 1, 20, 10, [0.0, 0.0], 0.0);
        super::charge_ground::holding(&mut st);
        gets(&mut st, SQUAD, rule);
        put(&mut st, NEAR, 1, 1, [0.0, 0.7 + BASE_IN], 0.0);
        round(&mut st);
        let middle = |land: &crate::mv::step::Landing| land.end.iter().map(|p| f64::from(p[0]) / IN2M).sum::<f64>() / land.end.len() as f64;
        let near = middle(&charge(&st, &open()).unwrap());
        assert!(near < -2.9, "{rule}: the computer stays on its side, {near}");
        let far = 3.0 * BASE_IN; // half his base and half the block of five
        let placed = |off: f64| {
            let pose = crate::activation::BlockPose { anchor: [(far - off) * IN2M, 0.0, BASE_IN * IN2M], facing_rad: std::f64::consts::PI, ranks: None, walk: None };
            crate::mv::block::placed_charge(&st, &open(), SQUAD, 1, &pose, 12.0, ALIGN).expect("a block")
        };
        for off in [0.0, 0.05] {
            let land = placed(off).unwrap_or_else(|why| panic!("{rule}, {off} inches too far: {why}"));
            assert!((middle(&land) - far).abs() < 0.01, "{rule}, {off} inches too far: {}", middle(&land));
            assert!(land.notes.lines.iter().any(|(_, l)| l.starts_with(&format!("{rule}: "))), "{:?}", land.notes.lines);
        }
        assert!(placed(0.15).is_err(), "{rule}: on the unit it passed");
    }
}

/// After the melee the enemy stands before unit 0, which faces `deg`, both in contact; unit 0's step back on `t`: the way of its middle (x, z),
/// whether it ended an inch from the enemy, whether its square bases stand there free of walls and buildings, and the lines of the log.
fn stepped_back(rule: &str, [x, z]: [f64; 2], deg: f64, t: &Terrain, more: impl Fn(&mut State)) -> ([f64; 2], bool, bool, Vec<String>) {
    use crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION as BACK;
    let seams = Seams { rules_epoch: BACK, movement: true, hero_attach: true, ..Default::default() };
    let mut st = rank();
    gets(&mut st, SQUAD, rule);
    put(&mut st, SQUAD, 5, 5, [x, z], deg);
    put(&mut st, NEAR, 5, 5, [x, z + BASE_IN * deg.to_radians().cos()], deg + 180.0);
    st.player = vec![1, 1, 2, 1];
    more(&mut st);
    round(&mut st);
    let end = solve_post_melee_separation(&st, t, SQUAD, NEAR, seams).expect("somewhere to step");
    let statics: Vec<UnitStatic> = st.profiles.list.iter().map(|p| UnitStatic { name: p.name.clone(), ..Default::default() }).collect();
    let mut shot = ShootResult::default();
    consolidate_after_melee(&mut st.clone(), &statics, Cover::Board(t), seams, SQUAD, NEAR, Some((&mut Tray::supplied(vec![]), &mut shot)));
    let way = [0, 2].map(|k| (f64::from(end.end[2][k]) - st.positions[SQUAD][2][k]) / IN2M);
    for (m, to) in end.movers.iter().zip(&end.end) { st.positions[m.unit][m.model] = to.map(f64::from); }
    (way, end.separated_1in, crate::regiment_terrain::may_stand(&st, SQUAD, seams, t), shot.log)
}

/// An inch straight back a corner of the outermost base would lie on the tip of a wall, or on the corner of a building, outside the circle
/// in that base: the block steps aside a little instead.
#[test]
fn the_step_back_keeps_the_square_corners_off_walls_and_buildings() {
    let tip = 2.0 * BASE_IN + 0.43;
    // the house covers x from -3" to 3" and z from 3" to 6"; the outermost base would end 0.06" on its corner at (3", 3")
    let corner = [3.0 - 0.06 + 2.5 * BASE_IN, 3.0 + 0.06 - BASE_IN / 2.0 - 1.0];
    for (what, ground, at, deg) in [("wall", piece_board(0, &[], &[[[tip * IN2M, -1.43 * IN2M], [(tip + 3.0) * IN2M, -1.43 * IN2M]]], &[]), [0.0, 0.0], 0.0),
        ("building", piece_board(0, &[], &[], &[151, 152]), corner, 180.0)] {
        for rule in ["Fast", "Flying"] {
            let (way, clear, free, _) = stepped_back(rule, at, deg, &ground, |_| ());
            assert!(free, "{rule}: a base ends on the {what}, {way:?}");
            let far = way[0].hypot(way[1]);
            assert!(clear && way[0].abs() > 0.05 && far < 1.1, "{rule}, {what}: aside and an inch back, {way:?}");
        }
    }
}

/// A friend's rank stands 0.2" beside the charger. The step ends an inch from him too, by the shortest way, not by going straight back past him;
/// where friends stand on both sides, it is the inch from the enemy that counts.
#[test]
fn the_step_back_keeps_an_inch_from_a_friend_at_the_side() {
    let side = 5.0 * BASE_IN + 0.2;
    let one = |st: &mut State| put(st, HERO, 15, 5, [side, 0.0], 0.0);
    let (way, clear, ..) = stepped_back("Fast", [0.0, 0.0], 0.0, &open(), one);
    assert!(clear && way[0] < -0.79 && way[1] < -0.99 && way[0].hypot(way[1]) < 1.5, "{way:?}");
    let (way, clear, ..) = stepped_back("Fast", [0.0, 0.0], 0.0, &open(), |st| { put(st, HERO, 60, 5, [side, 0.0], 0.0); put(st, 3, 60, 5, [-side, 0.0], 0.0); });
    assert!(clear && (way[1] + 1.0).abs() < 0.06 && way[0].abs() < 0.2, "{way:?}");
}

/// A long friend 0.90" beside the charger on the left; on the right the table's edge 0.12" away, or a second friend at 1.12". The only full
/// step goes an inch back and between 0.10" and 0.12" to the right.
#[test]
fn the_step_back_finds_a_narrow_place_beside_the_straight_way() {
    let x = open().board_in()[0] / 2.0 - 0.12 - 2.5 * BASE_IN;
    let left = 5.0 * BASE_IN + 0.9;
    for (at, right) in [(x, None), (0.0, Some(5.0 * BASE_IN + 1.12))] {
        let (way, clear, ..) = stepped_back("Fast", [at, 0.0], 0.0, &open(), |st| {
            put(st, HERO, 60, 5, [at - left, 0.0], 0.0);
            if let Some(right) = right { put(st, 3, 60, 5, [right, 0.0], 0.0); }
        });
        assert!(clear && (0.0999..0.1201).contains(&way[0]) && way[1] < -0.999 && way[1] > -1.1, "second friend {right:?}: {way:?}");
    }
}

/// With 0.997" of table behind its last rank the block finds no inch: a slant of 0.996" is the best, and the log says that it falls short.
#[test]
fn a_step_back_short_of_an_inch_says_so() {
    let z = 0.997 + BASE_IN / 2.0 - open().board_in()[1] / 2.0;
    let (way, clear, _, log) = stepped_back("Fast", [0.0, z], 0.0, &open(), |_| ());
    assert!(!clear && way[1] > -0.997 && way[1] < -0.95, "{way:?}");
    assert!(log.iter().any(|l| l.contains("blocked from full 1\" separation")) && !log.iter().any(|l| l.contains("to separate by 1\"")), "{log:?}");
}

/// The refusal names the Hero on foot whose own way meets the unit, whatever his squad may do, and nobody where the squad itself meets it.
#[test]
fn the_refusal_names_the_hero_on_foot() {
    for (rule, x, named) in [("Flying", 3.0 * BASE_IN + 0.5, true), ("Fast", 3.0 * BASE_IN + 0.5, true), ("Flying", 2.5 * BASE_IN, true), ("Fast", 2.5 * BASE_IN, false)] {
        let mut st = with_hero();
        gets(&mut st, SQUAD, rule);
        put(&mut st, NEAR, 1, 1, [x, 3.0], 0.0);
        let why = drop_at(&st, &open(), NEW, [0.0, 6.0], 0.0, Mode::Advance, 6.0).unwrap_err();
        let (hero, other) = (&st.profile(HERO).name, &st.profile(NEAR).name);
        let wanted = if named { format!("A: {hero} cannot move through {other}") } else { format!("A: a block may never move through another unit ({other})") };
        assert_eq!(why, wanted, "{rule} at {x}");
    }
}
