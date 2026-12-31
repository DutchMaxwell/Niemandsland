//! The inches rolled at the start of an activation in a joined unit (army books v3.6.1: Bounding, Nimble, Rapid Blink, Wave-Step, Wolfborn;
//! GF / AoF Core Rules v3.6.1 p. 2, Hero): one roll for each rule name, for its bearers alone. One epoch below the squad's roll was for all.
use super::joined_allowance::seams;
use super::joined_charge::facing;
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW;
use crate::rng::GodotRng;
use crate::start_rolls::{roll_each, StartInches};
use crate::unit::{bounding_place_pick_at, PlaceSpec};

/// The rule as its own army book has it.
fn printed(system: &str, faction: &str, rules: &[&str]) -> Option<PlaceSpec> {
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(NEW);
    let mut profile = four_unit_line().profiles.list[0].clone();
    (profile.game_system, profile.faction_folder, profile.special_rules) = (system.into(), faction.into(), rules.iter().map(|r| r.to_string()).collect());
    bounding_place_pick_at(&mut reg, &profile, NEW)
}

/// Squad and Hero with the start rules of one book, the enemy `gap` inches before the Hero (`front` 1) or the squad (0).
fn unit(system: &str, faction: &str, squad: &[&str], hero: &[&str], front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = facing(&[], &[], front, gap, epoch);
    let mut list = st.profiles.list.clone();
    list.iter_mut().for_each(|p| p.game_system = system.into());
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    for (u, rules) in [(0, squad), (1, hero)] {
        statics[u].bounding_place = printed(system, faction, rules);
        assert_eq!(statics[u].bounding_place.is_some(), !rules.is_empty(), "{faction} prints {rules:?}");
    }
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    (st, statics)
}

/// The inches of the squad and of the Hero, the lines, and how many dice were thrown.
fn rolled(system: &str, faction: &str, squad: &[&str], hero: &[&str], seed: i64) -> ([f64; 2], Vec<String>, Vec<i64>) {
    let (st, statics) = unit(system, faction, squad, hero, 1, 30.0, NEW);
    let mut rng = GodotRng::new(seed);
    let (inches, lines) = roll_each(&statics, &st, 0, NEW, &mut rng);
    let (mut again, mut faces) = (GodotRng::new(seed), Vec::new());
    while format!("{again:?}") != format!("{rng:?}") {
        faces.push(again.randi_range(1, 3));
        assert!(faces.len() < 9, "the stream is the plain D3 stream");
    }
    ([0, 1].map(|u| inches.of(&st, 0, u, NEW)), lines, faces)
}

#[test]
fn each_name_is_rolled_once_for_its_bearers() {
    let (gf, aof) = ("gf", "aof");
    for seed in 0..12 {
        for (system, book, name) in [(gf, "elven_jesters", "Nimble"), (gf, "elven_jesters", "Rapid Blink"), (gf, "wolf_brothers", "Wolfborn"), (aof, "deep_sea_elves", "Wave-Step"),
            (aof, "deep_sea_elves", "Nimble"), (gf, "goblin_reclaimers", "Bounding"), (aof, "halflings", "Bounding")] {
            let plus = if name == "Bounding" { 1.0 } else { 0.0 };
            let (both, lines, faces) = rolled(system, book, &[name], &[name], seed);
            assert_eq!((both, faces.len()), ([faces[0] as f64 + plus; 2], 1), "{name}: one die for the two of them");
            assert_eq!(lines, [format!("{name}: a +{0:.0}\", ah +{0:.0}\" on every move band this activation", both[0])]);
            for bearer in [0, 1] {
                let (squad, hero): (&[&str], &[&str]) = if bearer == 0 { (&[name], &[]) } else { (&[], &[name]) };
                let (one, lines, faces) = rolled(system, book, squad, hero, seed);
                assert_eq!((one[bearer], one[1 - bearer], faces.len(), lines.len()), (faces[0] as f64 + plus, 0.0, 1, 1), "{name} of {bearer} alone");
            }
        }
        // two names, two rolls, the squad's first; swapped with the Hero
        for (squad, hero) in [("Nimble", "Wolfborn"), ("Wolfborn", "Nimble")] {
            let (inches, lines, faces) = rolled(gf, "wolf_brothers", &[squad], &[hero], seed);
            assert_eq!((inches, faces.len()), ([faces[0] as f64, faces[1] as f64], 2), "{squad} and {hero}");
            assert!(lines[0].starts_with(&format!("{squad}: a +")) && lines[1].starts_with(&format!("{hero}: ah +")), "{lines:?}");
        }
        // the Enhanced form adds a second die to the same roll, for its bearer alone
        for (system, book, name) in [(gf, "wolf_brothers", "Wolfborn"), (gf, "elven_jesters", "Rapid Blink"), (aof, "deep_sea_elves", "Wave-Step")] {
            let more = format!("Enhanced {name}");
            for bearer in [0, 1] {
                let (squad, hero): (&[&str], &[&str]) = if bearer == 0 { (&[name, &more], &[name]) } else { (&[name], &[name, &more]) };
                let (inches, _, faces) = rolled(system, book, squad, hero, seed);
                assert_eq!((inches[bearer], inches[1 - bearer], faces.len()), ((faces[0] + faces[1]) as f64, faces[0] as f64, 2), "{more} of {bearer}");
            }
        }
        // Bounding goes before every other name of its bearer
        let (inches, lines, faces) = rolled(aof, "deep_sea_elves", &["Nimble"], &["Nimble", "Wave-Step", "Enhanced Wave-Step"], seed);
        assert_eq!((inches, faces.len(), lines.len()), ([faces[0] as f64, (faces[1] + faces[2]) as f64], 3, 2), "the longer reach of two names");
    }
}

/// One activation of the computer: how far the squad and the Hero went, whether it fought, and its log.
fn went(on: &(State, Vec<UnitStatic>), kind: i64, seed: i64, epoch: u32) -> ([f64; 2], bool, Vec<String>, State) {
    let (st, statics) = on;
    let mut action = buff_action(None);
    action.kind = kind;
    if kind == CHARGE { action.charge = Some("b".into()) } else { action.dest = Some([25.0 * IN2M, 0.0, 0.0]) }
    let (after, shot) = resolve_stochastic_tray_on_board(statics, st, &action, &super::lent_moves::open_ground(), seams(epoch), &mut GodotRng::new(seed), &mut Tray::seeded(9)).unwrap();
    let far = |u: usize| st.positions[u].iter().zip(&after.positions[u]).map(|(a, b)| (b[0] - a[0]).hypot(b[2] - a[2]) / IN2M).fold(0.0, f64::max);
    ([far(0), far(1)], !shot.rolls.is_empty(), shot.log.clone(), after)
}

/// The inches a line of the log names for `who`.
fn told(log: &[String], who: &str) -> Option<f64> {
    log.iter().find_map(|l| l.split_once(&format!(": {who} +"))?.1.split('"').next()?.parse().ok())
}

/// A charge of more than twelve inches: the bearer of Bounding makes it when his roll is long enough, and nobody else goes further than his twelve.
/// For the last of the four inches he comes from behind: beside the others he would end more than an inch ahead of them.
#[test]
fn the_roll_lengthens_the_charge_of_its_bearer_alone() {
    let (mut made, mut missed) = (0, 0);
    for bearer in [0, 1] {
        let (squad, hero): (&[&str], &[&str]) = if bearer == 0 { (&["Bounding"], &[]) } else { (&[], &["Bounding"]) };
        for seed in 0..12 {
            for (gap, behind) in [(13.5, 0.0), (14.5, 0.0), (15.5, 2.1)] {
                let mut on = unit("aof", "high_elves", squad, hero, bearer, gap, NEW);
                on.0.positions[1 - bearer].iter_mut().for_each(|p| p[0] += behind * IN2M);
                let (far, fought, log, _) = went(&on, CHARGE, seed, NEW);
                let inches = told(&log, ["a", "ah"][bearer]).expect("the roll names its bearer");
                assert_eq!(told(&log, ["ah", "a"][bearer]), None, "{log:?}");
                assert_eq!(fought, gap <= 12.0 + inches + 0.01, "bearer {bearer}, {gap} inches, rolled {inches}: {far:?}");
                assert!(far[1 - bearer] <= 12.05 && far[bearer] <= 12.05 + inches, "bearer {bearer}, rolled {inches}: {far:?}");
                (made, missed) = (made + usize::from(fought), missed + usize::from(!fought));
            }
        }
    }
    assert!(made > 5 && missed > 5, "both happen: {made} made, {missed} missed");
}

/// The computer moves the group as one, so it goes as far as the slower of the two may: only a roll both share takes it further.
#[test]
fn the_group_goes_as_far_as_its_slower_member() {
    for seed in 0..6 {
        for (squad, hero, shared) in [(&["Nimble"][..], &["Nimble"][..], true), (&["Nimble"], &[], false), (&[], &["Nimble"], false)] {
            let (far, _, log, _) = went(&unit("aof", "deep_sea_elves", squad, hero, 1, 40.0, NEW), ADVANCE, seed, NEW);
            let more = if shared { told(&log, "a").expect("a line") } else { 0.0 };
            assert!((far[0].max(far[1]) - 6.0 - more).abs() < 0.1, "squad {squad:?}, Hero {hero:?}, rolled {more}: {far:?}");
        }
    }
}

/// A step on a Hold: each member inside his own roll, so nobody lends the other an inch. Who rolled nothing has to stand.
#[test]
fn each_member_holds_inside_his_own_roll() {
    use crate::activation::{stepped_on_hold, Input};
    const HOLDS: u32 = crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD;
    let (st, _) = unit("gf", "robot_legions", &[], &[], 1, 30.0, HOLDS);
    for (squad, hero, squad_in, hero_in, holds) in [(1.0, 3.0, 1.0, 3.0, true), (1.0, 3.0, 3.0, 1.0, false), (3.0, 1.0, 3.0, 1.0, true), (3.0, 1.0, 1.0, 3.0, false),
        (2.0, 0.0, 2.0, 0.0, true), (2.0, 0.0, 2.0, 1.0, false), (0.0, 2.0, 0.0, 2.0, true), (0.0, 2.0, 1.0, 2.0, false)] {
        let own = [(0, squad), (1, hero)].into_iter().filter(|(_, roll)| *roll > 0.0).map(|(u, roll)| (st.key(u).to_string(), roll)).collect();
        let at = [(0, squad_in), (1, hero_in)].into_iter().flat_map(|(u, inches)| st.positions[u].iter().map(move |p| [p[0], p[1], p[2] - inches * IN2M])).collect();
        let t = [Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: StartInches { unit: 0.0, own } },
            Input::Placed { at, trails: vec![], pose: None, free: false }];
        assert_eq!(stepped_on_hold(&st, 0, HOLD, &t, seams(HOLDS), &Terrain::default()), holds, "rolled {squad} and {hero}, went {squad_in} and {hero_in}");
    }
}

/// The computer's own move asks the same: a Hold only where every model stayed inside the roll of its own member. It walks its
/// unit in one piece, so the squad without a roll, or the shorter roll of either, ends the Hold.
#[test]
fn the_computers_move_holds_only_inside_every_members_roll() {
    const HOLDS: u32 = crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD;
    for (own, holds) in [([6.0, 6.0], true), ([6.0, 1.0], false), ([1.0, 6.0], false), ([0.0, 6.0], false), ([6.0, 0.0], false)] {
        let (st, statics) = unit("gf", "wolf_brothers", &["Nimble"], &["Wolfborn"], 1, 30.0, HOLDS);
        let c = crate::geom::centre(&st.positions[0]).map(f64::from);
        let mut action = buff_action(None);
        (action.kind, action.dest, action.traced) = (ADVANCE, Some([c[0] - 2.0 * IN2M, c[1], c[2]]), Some(keyed(&st, own).traced()));
        let mut tray = Tray::supplied(Vec::new());
        let (next, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), seams(HOLDS), &mut GodotRng::new(3), &mut tray).unwrap();
        let went = (next.positions[0][0][0] - st.positions[0][0][0]).abs() / IN2M;
        assert!(went > 1.5 && went < 2.5, "{own:?}: past the roll of 1, inside the roll of 6: {went}");
        let said: Vec<String> = tray.lines_upto(usize::MAX).iter().map(|l| l.text.clone()).collect();
        assert_eq!(said.iter().filter(|l| l.contains("still holds")).count(), usize::from(holds), "{own:?}: {said:?}");
    }
}

/// The inches of the members under their keys, a zero left out.
fn keyed(st: &State, own: [f64; 2]) -> StartInches {
    StartInches { unit: 0.0, own: (0..2).filter(|&u| own[u] > 0.0).map(|u| (st.key(u).to_string(), own[u])).collect() }
}

/// The start the table paid is not rolled again: without inches in the act (nobody has the rule, or the player let them be) no member gets any.
#[test]
fn a_paid_start_is_not_rolled_again() {
    for kind in [ADVANCE, RUSH, CHARGE] {
        let (st, statics) = unit("gf", "wolf_brothers", &["Nimble"], &["Wolfborn"], 1, 11.0, NEW);
        let mut action = buff_action(None);
        action.kind = kind;
        if kind == CHARGE { action.charge = Some("b".into()) } else { action.dest = Some([25.0 * IN2M, 0.0, 0.0]) }
        for (start, rolls) in [(false, 2), (true, 0)] {
            let mut tray = Tray::supplied_with(vec![], true);
            tray.pay(start, true, true, [0, 0]);
            let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), seams(NEW), &mut GodotRng::new(3), &mut tray).unwrap();
            assert_eq!(shot.log.iter().filter(|l| l.contains("every move band")).count(), rolls, "kind {kind}, paid {start}: {:?}", shot.log);
        }
    }
}

/// The same for a unit by itself, read off the way it goes: the table's inches are in the band, and where the player let the roll
/// be the core adds none of its own.
#[test]
fn a_paid_start_moves_the_unit_by_the_tables_inches_alone() {
    for kind in [ADVANCE, RUSH] {
        let went = |rule: bool, paid: f64| {
            let (mut st, mut statics) = unit("gf", "wolf_brothers", &[], &[], 1, 30.0, NEW);
            Rc::make_mut(&mut st.attached)[0].clear();
            statics[0].bounding_place = rule.then(|| PlaceSpec { name: "Bounding".into(), dice: 1, plus: 1.0 });
            let mut action = buff_action(None);
            (action.kind, action.traced) = (kind, (paid > 0.0).then(|| StartInches::from(paid).traced()));
            action.dest = Some([0.0, 0.0, -90.0 * IN2M]);
            let mut tray = Tray::supplied_with(vec![], true);
            tray.pay(true, true, true, [0, 0]);
            let (next, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), seams(NEW), &mut GodotRng::new(3), &mut tray).unwrap();
            let way = crate::geom::sub(crate::geom::centre(&next.positions[0]), crate::geom::centre(&st.positions[0]));
            f64::from(crate::geom::length(way)) / IN2M
        };
        let band = went(false, 0.0);
        assert!(band > 4.0, "kind {kind}: the unit moves: {band}");
        for paid in [0.0, 3.0] {
            let far = went(true, paid);
            assert!((far - band - paid).abs() < 0.05, "kind {kind}, paid {paid}: {far} against a band of {band}");
        }
    }
}

/// Rolls handed over by unit key count where the members roll for themselves, and only there: elsewhere the one number is everybody's. A Hero
/// whose squad falls after the roll keeps his inches.
#[test]
fn a_key_counts_only_where_the_members_roll_for_themselves() {
    let of = |st: &State, inches: &StartInches, epoch: u32| [0, 1].map(|u| inches.of(st, 0, u, epoch));
    let both = |st: &State| StartInches { unit: 2.0, ..keyed(st, [0.0, 3.0]) };
    let (mut st, _) = unit("gf", "wolf_brothers", &["Nimble"], &["Wolfborn"], 1, 30.0, NEW);
    assert_eq!((of(&st, &both(&st), NEW), of(&st, &both(&st), NEW - 1)), ([0.0, 3.0], [2.0, 2.0]), "the epoch");
    assert_eq!((of(&st, &2.0.into(), NEW), of(&st, &2.0.into(), NEW - 1)), ([2.0, 0.0], [2.0, 2.0]), "one number");
    st.positions[0].clear();
    (st.alive[0], st.wounds[0]) = (0, vec![]);
    assert_eq!(of(&st, &keyed(&st, [1.0, 3.0]), NEW), [3.0, 3.0], "the squad has fallen, its Hero acts under its index");
    let (mut st, _) = unit("gf", "wolf_brothers", &["Nimble"], &["Wolfborn"], 1, 30.0, NEW);
    let mut list = st.profiles.list.clone();
    list.iter_mut().for_each(|p| p.game_system = crate::regiment::REGIMENTS.into());
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    assert_eq!(of(&st, &both(&st), NEW), [2.0, 2.0], "a block has one distance");
}

/// The lines about a roll made before the act name the rule of the member that rolled it: a replayed roll, and a step on a Hold.
#[test]
fn a_recorded_roll_and_a_step_name_the_rule_of_their_bearer() {
    use crate::activation::{step_activation, ActStep, Input};
    const HOLDS: u32 = crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD;
    for (squad, hero) in [("Nimble", "Wolfborn"), ("Wolfborn", "Nimble")] {
        let (st, statics) = unit("gf", "wolf_brothers", &[squad], &[hero], 1, 30.0, HOLDS);
        let mut action = buff_action(None);
        (action.kind, action.dest, action.traced) = (ADVANCE, Some([25.0 * IN2M, 0.0, 0.0]), Some(keyed(&st, [1.0, 2.0]).traced()));
        let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), seams(NEW), &mut GodotRng::new(3), &mut Tray::seeded(9)).unwrap();
        let said: Vec<&String> = shot.log.iter().filter(|l| l.contains("every move band")).collect();
        assert_eq!(said, [&format!("{squad}: a — +1\" every move band this activation"), &format!("{hero}: ah — +2\" every move band this activation")]);
        for (own, line) in [([1.0, 2.0], format!("{hero}: ah moves 2.0\" and still holds")), ([2.0, 1.0], format!("{squad}: a moves 2.0\" and still holds"))] {
            let at = [0, 1].into_iter().flat_map(|u| st.positions[u].iter().map(move |p| [p[0], p[1], p[2] - own[u] * IN2M])).collect();
            let t = [Input::Begin, Input::Paid { start: true, dangerous: true, beats: true, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: keyed(&st, own) },
                Input::Placed { at, trails: vec![], pose: None, free: false },
                Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None }];
            let ActStep::Done { lines, .. } = step_activation(&statics, &st, "a", &super::lent_moves::open_ground(), seams(HOLDS), &t, true) else { panic!("{squad} and {hero}: not done") };
            let said: Vec<&String> = lines.iter().map(|l| &l.text).filter(|l| l.contains("still holds")).collect();
            assert_eq!(said, [&line], "rolled {own:?}");
        }
    }
}

/// How far a player may draw a charge: as far as the member who goes furthest, and one epoch below as far as the one roll takes everybody.
#[test]
fn a_charge_is_drawn_for_each_member_as_far_as_he_goes() {
    let board = super::lent_moves::open_ground();
    let most = |st: &State, statics: &[UnitStatic], u: usize, inches: StartInches, epoch: u32| crate::activation::charge_most(statics, st, u, inches, seams(epoch), &board);
    for own in [[2.0, 0.0], [0.0, 2.0], [1.0, 2.0], [2.0, 1.0]] {
        let (st, statics) = unit("gf", "wolf_brothers", &["Nimble"], &["Wolfborn"], 1, 30.0, NEW);
        assert_eq!([0, 1].map(|u| most(&st, &statics, u, keyed(&st, own), NEW)), own.map(|inches| 12.0 + inches), "{own:?}");
    }
    let (st, statics) = unit("gf", "wolf_brothers", &["Nimble"], &[], 1, 30.0, NEW - 1);
    assert_eq!((most(&st, &statics, 0, 2.0.into(), NEW - 1), most(&st, &statics, 0, 0.0.into(), NEW - 1)), (14.0, 12.0));
}

/// A recorded start: from 249 each bearer's keyed inches, one number only for the squad; before that keys say nothing and one number holds for both.
#[test]
fn a_recorded_start_replays_each_bearer_from_the_epoch_on() {
    let replayed = |epoch: u32, traced: Vec<crate::io::TracedRoll>| {
        let (st, statics) = unit("gf", "wolf_brothers", &["Nimble"], &["Wolfborn"], 1, 30.0, epoch);
        let mut action = buff_action(None);
        (action.kind, action.dest, action.traced) = (ADVANCE, Some([25.0 * IN2M, 0.0, 0.0]), Some(traced));
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), seams(epoch), &mut GodotRng::new(3), &mut Tray::seeded(9)).unwrap();
        let far = [0, 1].map(|u| st.positions[u].iter().zip(&after.positions[u]).map(|(a, b)| (b[0] - a[0]).hypot(b[2] - a[2]) / IN2M).fold(0.0, f64::max)).into_iter().fold(0.0, f64::max);
        (far, shot.log)
    };
    let keyed_rolls = keyed(&unit("gf", "wolf_brothers", &["Nimble"], &["Wolfborn"], 1, 30.0, NEW).0, [1.0, 2.0]).traced();
    let (far, log) = replayed(NEW, keyed_rolls.clone());
    assert!((far - 7.0).abs() < 0.1 && log.iter().any(|l| l.starts_with("Nimble: a — +1")) && log.iter().any(|l| l.starts_with("Wolfborn: ah — +2")), "249 keyed: {far}, {log:?}");
    let (far, log) = replayed(NEW - 1, keyed_rolls);
    assert!((far - 6.0).abs() < 0.1 && log.iter().all(|l| !l.contains("every move band")), "248 keys: {far}, {log:?}");
    let (far, log) = replayed(NEW - 1, StartInches::from(2.0).traced());
    assert!((far - 8.0).abs() < 0.1 && log.iter().any(|l| l.starts_with("Bounding: a — +2")), "248 number: {far}, {log:?}");
    let (far, _) = replayed(NEW, StartInches::from(2.0).traced());
    assert!((far - 6.0).abs() < 0.1, "249 number: {far}");
}

/// Below the epoch the squad's roll is everybody's and the Hero's rule rolls nothing; a unit without a Hero, or with a fallen one, is the same on both sides.
#[test]
fn below_the_epoch_and_without_a_hero_nothing_changes() {
    for seed in 0..6 {
        for (squad, hero, rolls) in [(&["Bounding"][..], &[][..], true), (&[], &["Bounding"], false)] {
            let (_, _, log, _) = went(&unit("aof", "high_elves", squad, hero, 1, 40.0, NEW - 1), RUSH, seed, NEW - 1);
            assert_eq!(log.iter().any(|l| l.starts_with("Bounding: on activation the unit moves up to")), rolls, "squad {squad:?}, Hero {hero:?}: {log:?}");
        }
        let plain = |epoch: u32| {
            let mut on = unit("aof", "high_elves", &["Bounding"], &[], 0, 14.0, epoch);
            (on.0.attached, on.0.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
            on.0.positions[1].clear();
            (on.0.alive[1], on.0.wounds[1]) = (0, vec![]);
            [ADVANCE, RUSH, CHARGE].map(|kind| { let (far, fought, log, after) = went(&on, kind, seed, epoch); (far, fought, log, after.positions) })
        };
        assert_eq!(plain(NEW), plain(NEW - 1), "no Hero");
        let mut lost = unit("aof", "high_elves", &[], &["Bounding"], 0, 40.0, NEW);
        lost.0.positions[1].clear();
        (lost.0.alive[1], lost.0.wounds[1]) = (0, vec![]);
        assert_eq!(told(&went(&lost, RUSH, seed, NEW).2, "ah"), None, "the last bearer has fallen");
    }
}
