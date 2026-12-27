//! A joined Hero and his squad move each by their own rules (GF / AoF Core Rules v3.6.1 p. 2, Hero). Every case is played both ways round:
//! the Hero has the rule and the squad has not, then the other way.
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::activation::{allowance, captured_move_bands, check_move, Check, Drop};
use crate::terrain::{CellParams, PlainTerrain, Terrain, FOREST};

const GAMES: [&str; 2] = ["gf", "aof"];

/// Squad "a" of two models and its Hero "ah" behind them, the enemy far off; each entry captured with its own printed rules.
pub(super) fn joined(system: &str, faction: &str, squad: &[&str], hero: &[&str], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = buff_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.round = 1;
    st.positions[0] = vec![[0.0, 0.0, 0.0], [0.0, 0.0, -2.1 * IN2M]];
    st.positions[1] = vec![[0.0, 0.0, 2.1 * IN2M]];
    st.positions[2].iter_mut().for_each(|p| p[2] = 40.0 * IN2M);
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch); // the 3.6.1 numbers
    let mut list = st.profiles.list.clone();
    for (u, rules) in [(0, squad), (1, hero)] {
        let rules: Vec<String> = rules.iter().map(|r| r.to_string()).collect();
        let [advance, rush, charge] = captured_move_bands(&mut reg, system, faction, &rules, epoch);
        st.bands[u] = crate::state::Bands { advance, rush, charge: Some(charge) };
        list[u].special_rules = rules;
    }
    list.iter_mut().for_each(|p| p.game_system = system.into());
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st, statics)
}

pub(super) fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, movement: true, ..Seams::default() }
}

/// The furthest whole half inch a player may draw the squad (`who` 0) or the Hero (`who` 1) alone.
fn furthest(st: &State, statics: &[UnitStatic], who: usize, mode: i64, epoch: u32, t: &Terrain) -> f64 {
    let goes = |inches: f64| {
        let placed = [0, 1].into_iter().flat_map(|u| {
            let dx = if u == who { inches * IN2M } else { 0.0 };
            st.positions[u].iter().map(move |p| [p[0] + dx, p[1], p[2]])
        }).collect();
        matches!(check_move(statics, st, 0, seams(epoch), t, &Drop { mode, placed, ..Default::default() }, true), Check::Ok { .. })
    };
    (1..=40).map(|h| f64::from(h) / 2.0).filter(|&i| goes(i)).fold(0.0, f64::max)
}

/// `[Hero's Advance, his Rush, the squad's Advance, its Rush]` as a player may draw them.
fn drawn(system: &str, faction: &str, squad: &[&str], hero: &[&str], epoch: u32) -> [f64; 4] {
    let (st, statics) = joined(system, faction, squad, hero, epoch);
    [(1, ADVANCE), (1, RUSH), (0, ADVANCE), (0, RUSH)].map(|(who, mode)| furthest(&st, &statics, who, mode, epoch, &Terrain::default()))
}

#[test]
fn a_player_draws_each_model_by_its_own_rules() {
    let plain = [6.0, 12.0];
    for (system, faction, rules, own) in [
        ("gf", "dark_elf_raiders", &["Fast"][..], [8.0, 16.0]), ("aof", "human_empire", &["Fast"], [8.0, 16.0]),
        ("gf", "dark_elf_raiders", &["Slow"], [4.0, 8.0]), ("aof", "human_empire", &["Slow"], [4.0, 8.0]),
        ("gf", "robot_legions", &["Slow", "Swift"], [6.0, 12.0]), ("aof", "dwarves", &["Slow", "Swift"], [6.0, 12.0]),
        ("gf", "dark_elf_raiders", &["Agile"], [7.0, 14.0]), ("aof", "human_empire", &["Agile"], [7.0, 14.0]),
        ("gf", "ratmen_clans", &["Scurry"], [7.0, 14.0]), ("aof", "ratmen", &["Scurry"], [7.0, 14.0]),
        ("gf", "lust_disciples", &["Lustbound"], [7.0, 14.0]), ("aof", "lust_disciples", &["Lustbound"], [7.0, 14.0]),
        ("gf", "ratmen_clans", &["Scurry", "Enhanced Scurry"], [8.0, 16.0]), ("aof", "ratmen", &["Scurry", "Enhanced Scurry"], [8.0, 16.0]),
        ("gf", "lust_disciples", &["Lustbound", "Enhanced Lustbound"], [8.0, 16.0]),
    ] {
        assert_eq!(drawn(system, faction, &[], rules, NEW), [own[0], own[1], plain[0], plain[1]], "{system}: the Hero has {rules:?}");
        assert_eq!(drawn(system, faction, rules, &[], NEW), [plain[0], plain[1], own[0], own[1]], "{system}: the squad has {rules:?}");
        assert_eq!(drawn(system, faction, &[], rules, NEW - 1), [6.0, 12.0, 6.0, 12.0], "{system}: below the epoch the squad's distance holds for all");
    }
    assert_eq!(drawn("aof", "human_empire", &["Slow"], &["Fast"], NEW), [8.0, 16.0, 4.0, 8.0], "a Fast Hero in a Slow squad");
    assert_eq!(drawn("aof", "human_empire", &["Fast"], &["Slow"], NEW), [4.0, 8.0, 8.0, 16.0], "a Slow Hero in a Fast squad");
}

#[test]
fn the_other_games_and_a_unit_without_a_hero_keep_their_distance() {
    for system in ["gff", "aofs", "aofr"] {
        assert_eq!(drawn(system, "human_empire", &["Fast"], &[], NEW), drawn(system, "human_empire", &["Fast"], &[], NEW - 1), "{system}");
    }
    for system in GAMES {
        let far = |epoch: u32| {
            let (mut st, statics) = joined(system, "human_empire", &["Fast"], &[], epoch);
            (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
            st.positions[1].clear();
            let a = allowance(&statics, &st, 0, seams(epoch), &Terrain::default());
            [a.advance, a.rush, a.charge]
        };
        assert_eq!((far(NEW), far(NEW - 1)), ([8.0, 16.0, 16.0], [8.0, 16.0, 16.0]), "{system}: no Hero");
    }
}

/// The refusal names whose limit it was, so a player sees why the squad may go further than the Hero.
#[test]
fn the_refusal_names_the_member_and_its_limit() {
    let (st, statics) = joined("aof", "human_empire", &["Fast"], &[], NEW);
    let mut placed: Vec<[f64; 3]> = st.positions[0].iter().chain(&st.positions[1]).copied().collect();
    placed.iter_mut().for_each(|p| p[0] += 8.0 * IN2M);
    match check_move(&statics, &st, 0, seams(NEW), &Terrain::default(), &Drop { mode: ADVANCE, placed, ..Default::default() }, true) {
        Check::Refused { reason } => assert!(reason.starts_with("ah: a model moved 8.0\"") && reason.contains("allowance is 6.0\""), "{reason}"),
        ok => panic!("the plain Hero went 8 inches: {ok:?}"),
    }
}

/// AoF Musician: one inch for the whole unit, whoever of it has the rule, and never two.
#[test]
fn a_musician_gives_the_whole_unit_one_inch() {
    let all = [7.0, 13.0, 7.0, 13.0];
    assert_eq!(drawn("aof", "human_empire", &["Musician"], &[], NEW), all, "the squad has him");
    assert_eq!(drawn("aof", "human_empire", &[], &["Musician"], NEW), all, "the Hero has him");
    assert_eq!(drawn("aof", "human_empire", &["Musician"], &["Musician"], NEW), all, "both have one");
    assert_eq!(drawn("aof", "human_empire", &[], &["Musician"], NEW - 1), [6.0, 12.0, 6.0, 12.0]);
}

/// Grounded Speed asks once whether most models of the whole unit are near terrain; the inches are its bearers' alone. Two of
/// three are a majority. One of two is not.
#[test]
fn grounded_speed_counts_the_unit_and_moves_its_bearers() {
    // one column of forest; the squad's bases end 0.6" beside its far edge and the unit moves away from it
    let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let cells = (0..24).map(|z| [12.0, f64::from(z), f64::from(FOREST)]).collect();
    let forest = Terrain::build(&PlainTerrain { cells, cell_params, ..Default::default() });
    let edge = (0..720).rev().map(|k| -36.0 + f64::from(k) * 0.1).find(|&x| forest.type_at([(x * IN2M) as f32, 0.0, 0.0]) == FOREST).expect("the forest");
    let at = |x: f64, z: f64| [(edge + x) * IN2M, 0.0, z * IN2M];
    let spec = crate::unit::GroundedSpeedSpec { advance_mod: 2, rush_mod: 4, terrain_within_in: 1.0 };
    for bearer in [0, 1] {
        // the computer's bands name the rule only where it is the slowest member's
        let said = |st: &State, statics: &[UnitStatic]| crate::activation::activation_bands(statics, st, 0, None, 0.0, [0.0; 2], 0.0, seams(NEW), &forest).lines;
        let (mut st, mut statics) = joined("aof", "volcanic_dwarves", &[], &[], NEW);
        statics[bearer].grounded_speed = Some(spec.clone());
        (st.positions[0], st.positions[1]) = (vec![at(1.7, 0.0), at(1.7, 2.2)], vec![at(10.0, 6.0)]);
        let far = |st: &State| [0, 1].map(|who| furthest(st, &statics, who, ADVANCE, NEW, &forest));
        assert_eq!(far(&st), [0, 1].map(|u| if u == bearer { 8.0 } else { 6.0 }), "two of three near it, bearer {bearer}");
        assert!(said(&st, &statics).is_empty(), "the unit moves with the plain member: {:?}", said(&st, &statics));
        let mut both = statics.clone();
        both[1 - bearer].grounded_speed = Some(spec.clone());
        assert_eq!(said(&st, &both), ["Grounded Speed: within 1\" of terrain -> +2\"/+4\""]);
        (st.alive[0], st.wounds[0]) = (1, vec![1]);
        st.positions[0].truncate(1);
        Rc::make_mut(&mut st.radii)[0].truncate(1);
        assert_eq!(far(&st), [6.0, 6.0], "one of two is a tie, bearer {bearer}");
    }
}

/// The Hero who is the only one left moves by his own rules, as he does since 199: nothing of the fallen squad counts.
#[test]
fn a_hero_who_survives_his_squad_keeps_his_own_distance() {
    for (squad, hero, own) in [(&["Slow"][..], &["Fast"][..], [8.0, 16.0]), (&["Fast"], &["Slow"], [4.0, 8.0]), (&["Musician"], &[], [6.0, 12.0])] {
        for epoch in [NEW - 1, NEW] {
            let (mut st, statics) = joined("aof", "human_empire", squad, hero, epoch);
            (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]);
            Rc::make_mut(&mut st.radii)[0] = vec![];
            let far = [ADVANCE, RUSH].map(|mode| furthest(&st, &statics, 1, mode, epoch, &Terrain::default()));
            assert_eq!(far, own, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

/// One Advance of the computer on an open board: how far the furthest model of the squad and the Hero went, and what the log says.
fn went(st: &State, statics: &[UnitStatic], epoch: u32) -> ([f64; 2], Vec<String>) {
    let mut action = buff_action(None);
    (action.kind, action.dest) = (ADVANCE, Some([30.0 * IN2M, 0.0, 0.0]));
    let (after, shot) = resolve_stochastic_tray_on_board(statics, st, &action, &super::lent_moves::open_ground(), seams(epoch),
        &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
    let far = |u: usize| st.positions[u].iter().zip(&after.positions[u])
        .map(|(a, b)| ((b[0] - a[0]).hypot(b[2] - a[2]) / IN2M * 10.0).round() / 10.0).fold(0.0, f64::max);
    ([far(0), far(1)], shot.log)
}

/// The computer moves the unit in one piece: no further than its slowest member may go.
#[test]
fn the_computer_moves_nobody_past_his_own_distance() {
    let far = |squad: &[&str], hero: &[&str], epoch: u32| {
        let (st, statics) = joined("aof", "human_empire", squad, hero, epoch);
        went(&st, &statics, epoch).0
    };
    assert_eq!(far(&["Fast"], &[], NEW), [6.0, 6.0], "the plain Hero");
    assert_eq!(far(&["Fast"], &[], NEW - 1), [8.0, 8.0], "below the epoch");
    assert_eq!(far(&[], &["Slow"], NEW), [4.0, 4.0], "the Slow Hero");
    assert_eq!(far(&["Slow"], &["Fast"], NEW), [4.0, 4.0], "the Slow squad");
}

/// The inch the squad has from the Hero's Musician is said, once for the unit.
#[test]
fn the_computers_move_names_the_heros_musician() {
    let (st, statics) = joined("aof", "human_empire", &[], &["Musician"], NEW);
    let (far, log) = went(&st, &statics, NEW);
    let said: Vec<&str> = log.iter().map(String::as_str).filter(|l| l.contains("Musician")).collect();
    assert_eq!((far, said), ([7.0, 7.0], vec!["Musician: a moves +1\""]));
}

/// Speed Feat, once per game: the computer spends the squad's only where the whole unit goes further by it. The Hero who is the
/// only one left has his own, as before.
#[test]
fn the_computers_speed_feat_is_spent_where_it_counts() {
    let spec = crate::unit::SpeedFeatSpec { name: "Speed Feat".into(), advance_mod: 2.0, rush_mod: 4.0 };
    let play = |hero_rules: &[&str], bearer: usize, alone: bool, epoch: u32| {
        let (mut st, mut statics) = joined("gf", "orc_marauders", &[], hero_rules, epoch);
        (st.round, st.rounds_total) = (4, 4);
        statics[bearer].speed_feat = Some(spec.clone());
        if alone {
            (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]);
            Rc::make_mut(&mut st.radii)[0] = vec![];
        }
        let (far, log) = went(&st, &statics, epoch);
        (far, log.iter().filter(|l| l.contains("Speed Feat")).count())
    };
    assert_eq!(play(&["Fast"], 0, false, NEW), ([8.0, 8.0], 1), "the Hero keeps up");
    assert_eq!(play(&[], 0, false, NEW), ([6.0, 6.0], 0), "the plain Hero does not: nothing spent");
    assert_eq!(play(&[], 0, false, NEW - 1), ([8.0, 8.0], 1), "below the epoch");
    for epoch in [NEW - 1, NEW] {
        assert_eq!(play(&[], 1, true, epoch), ([0.0, 8.0], 1), "the Hero alone, epoch {epoch}");
    }
}
