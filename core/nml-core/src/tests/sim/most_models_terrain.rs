//! Rules that ask for most models of a unit within 1" of terrain: the Grounded family and Demolish. Any terrain counts, and
//! the joined Hero is one of the unit's models (GF / AoF 3.6.1).
use super::*;
use crate::io::{Action, Seams};
use crate::rules::Registries;
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::{CellParams, PlainTerrain, Terrain, DANGEROUS, RUINS};
use crate::unit::UnitStatic;

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
/// Places in inches from the near edge of the terrain: inside it, 0.5" beside it (base edge to edge), in the open.
const INSIDE: f64 = 1.5;
const BESIDE: f64 = -1.0;
const OPEN: f64 = -10.0;

/// `a` (one model at `shooter_x`) and `b` (host models at `xs`, its Hero at `hero_x`), army book `sys` / `fac`.
struct Case<'a> {
    sys: &'a str,
    fac: &'a str,
    shooter: &'a [&'a str],
    weapon: &'a [&'a str],
    shooter_x: f64,
    host: &'a [&'a str],
    hero: Option<&'a [&'a str]>,
    xs: &'a [f64],
    hero_x: f64,
    ground: i32,
    /// The weapon's range in inches; 0 is a melee weapon, which both sides carry.
    range: f64,
}

const DWARVES: Case<'static> =
    Case { sys: "aof", fac: "volcanic_dwarves", shooter: &[], weapon: &[], shooter_x: -20.0, host: &[], hero: None, xs: &[OPEN; 5], hero_x: OPEN, ground: RUINS, range: 48.0 };
const CULTS: Case<'static> = Case { sys: "gf", fac: "machine_cults", ..DWARVES };

fn profile(c: &Case, id: &str, n: usize, tough: i64, rules: &[&str], heroes: Vec<Vec<&str>>, weapon: Option<&[&str]>) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": id, "name": id, "quality": 4, "defense": 4, "tough": tough, "wounds_max": vec![tough; n], "model_count": n,
        "weapons": weapon.map(|w| vec![serde_json::json!({"name": "Gun", "range": c.range, "attacks": 30, "count": 1, "ap": 0, "rules": w})]).unwrap_or_default(),
        "game_system": c.sys, "faction_folder": c.fac, "special_rules": rules, "caster_value": 0, "item_grants": [], "attached_hero_rules": heroes,
    }))
    .unwrap()
}

/// The board of a case: units a, ah (unused), b (built with five models, `xs.len()` alive), bh (the Hero), and a strip of terrain.
fn board(c: &Case, epoch: u32) -> (Vec<UnitStatic>, State, Terrain) {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    let hero = [&["Hero"][..], c.hero.unwrap_or_default()].concat();
    let list = vec![
        profile(c, "a", 1, 1, c.shooter, vec![], Some(c.weapon)),
        profile(c, "ah", 1, 1, &[], vec![], None),
        profile(c, "b", 5, 1, c.host, c.hero.iter().map(|_| hero.clone()).collect(), (c.range == 0.0).then_some(&[][..])),
        profile(c, "bh", 1, 3, &hero, vec![], None),
    ];
    let statics: Vec<UnitStatic> = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let mut st = four_unit_line();
    let keys: Vec<String> = ["a", "ah", "b", "bh"].iter().map(|k| k.to_string()).collect();
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st.round, st.rounds_total, st.player) = (2, 4, vec![1, 1, 2, 2]);
    (st.moved_round, st.act_moved_round) = (vec![1; 4], vec![1; 4]);
    st.attached = Rc::new(vec![vec![], vec![], c.hero.iter().map(|_| 3).collect(), vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, c.hero.map(|_| 2)]);
    let board = Terrain::build(&PlainTerrain {
        cells: (0..24).map(|z| [22.0, f64::from(z), f64::from(c.ground)]).collect(),
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let edge = (0..720).map(|k| -36.0 + f64::from(k) * 0.1).find(|&x| board.type_at([(x * IN2M) as f32, 0.0, 0.0]) == c.ground).expect("the terrain");
    let at = |x: f64, z: f64| [(edge + x) * IN2M, 0.0, z * IN2M];
    let places = [
        vec![at(c.shooter_x, 0.0)],
        vec![],
        c.xs.iter().enumerate().map(|(k, &x)| at(x, k as f64 * 1.1)).collect(),
        c.hero.iter().map(|_| at(c.hero_x, -1.1)).collect(),
    ];
    for (i, p) in places.into_iter().enumerate() {
        st.alive[i] = p.len() as i64;
        st.wounds[i] = vec![if i == 3 { 3 } else { 1 }; p.len()];
        let pts: Vec<V3> = p.iter().map(|&q| geom::to_f32(q)).collect();
        st.in_cover[i] = crate::terrain::majority_in_cover(&pts, &vec![0.5 * IN2M; p.len()], p.len(), |q| board.type_at(q));
        st.positions[i] = p;
    }
    st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
    (statics, st, board)
}

fn danger_board(xs: &[f64]) -> (Vec<UnitStatic>, State, Terrain, Seams) {
    let (stats, mut st, t) = board(&Case { host: &["Grounded Protection"], xs, shooter_x: INSIDE, ground: DANGEROUS, ..DWARVES }, NEW);
    st.positions[0][0][2] = -IN2M;
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Default::default() };
    mark_near_terrain(&stats, &mut st, Cover::Board(&t), seams);
    (stats, st, t, seams)
}

#[test]
fn ground_self_advances_into_danger() {
    let (stats, mut st, t, seams) = danger_board(&[-2.5]);
    st.positions[0][0][2] = -10.0 * IN2M;
    let mut end = st.positions[2][0];
    end[0] += 4.0 * IN2M;
    let action = Action { kind: ADVANCE, unit: "b".into(), dest: Some(end), shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let mut tray = Tray::supplied(vec![vec![1], vec![5]]);
    let (next, shot) = resolve_stochastic_tray_on_board(&stats, &st, &action, &t, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    assert_eq!((next.alive[2], shot.rolls.len()), (1, 2));
}

fn dangerous_consolidation(human: bool) {
    // The enemy (ah) is dead. Consolidate towards a, from the open into danger.
    let (stats, mut st, t, seams) = danger_board(&[-2.0]);
    let x = st.positions[2][0][0];
    st.positions[0][0] = [x + 10.0 * IN2M, 0.0, 0.0];
    let (mut tray, mut shot) = (Tray::supplied(vec![vec![1], vec![5]]), ShootResult::default());
    if human {
        tray.offer_free("post_melee:b".into(), Some(format!("0:{},0,0", x + 3.0 * IN2M)));
    }
    consolidate_after_melee(&mut st, &stats, Cover::Board(&t), seams, 2, 1, Some((&mut tray, &mut shot)));
    assert_eq!((st.alive[2], shot.rolls.len()), (1, 2));
    assert!(st.positions[2][0][0] > x + 2.0 * IN2M);
}

#[test]
fn ground_self_player_consolidation() { dangerous_consolidation(true); }

#[test]
fn ground_self_automatic_consolidation() { dangerous_consolidation(false); }

fn standalone_danger(case: Case, moved: bool, epoch: u32) -> (i64, Vec<crate::logline::LogLine>) {
    use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
    let (stats, mut st, t) = board(&Case { xs: &[INSIDE], ground: DANGEROUS, ..case }, epoch);
    let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Default::default() };
    let walked = moved.then(|| {
        let at = st.positions[2].clone();
        st.positions[2][0][0] -= 4.0 * IN2M;
        (at, vec![])
    });
    let args = DangerousArgs { walked, ..Default::default() };
    let step = step_dangerous(&stats, &st, "b", &t, &args, seams, &[vec![1], vec![6]], "auto");
    let DangerousStep::Done { state, wounds_landed, lines, .. } = step else { panic!("unfinished terrain test") };
    assert_eq!(state.moved_round, st.moved_round);
    assert_eq!(state.act_moved_round, st.act_moved_round);
    if wounds_landed == 0 { assert_eq!(state.positions, st.positions); }
    (wounds_landed, lines)
}

#[test]
fn ground_self_standalone() {
    for moved in [false, true] {
        let (wounds, lines) = standalone_danger(Case { host: &["Grounded Protection"], ..DWARVES }, moved, NEW);
        assert_eq!(wounds, 0);
        assert!(lines.iter().any(|l| l.text.contains("Grounded Protection")));
    }
}

#[test]
fn ground_self_standalone_walk_closes_knightborn() {
    for moved in [false, true] {
        let case = Case { host: &["Knightborn"], sys: "gf", fac: "knight_brothers", ..DWARVES };
        assert_eq!(standalone_danger(case, moved, NEW).0, i64::from(moved), "moved={moved}");
    }
}

/// In an older game the test leaves the unit where the move started, not moved yet, and Grounded Protection does not count in it.
#[test]
fn an_older_games_test_of_a_move_stays_at_its_start() {
    for moved in [false, true] {
        assert_eq!(standalone_danger(Case { host: &["Grounded Protection"], ..DWARVES }, moved, NEW - 1).0, 1, "moved={moved}");
    }
}

#[test]
fn ground_self_second_gun_loses_the_majority() {
    let (stats, mut st, t, seams) = danger_board(&[INSIDE, INSIDE, OPEN]);
    st.kits = (0..4).map(|_| Rc::default()).collect();
    st.kit_names = (0..4).map(|_| Rc::default()).collect();
    st.kits[2] = Rc::new((0..3).map(|i| crate::state::Kit { weapons: vec![i], equipment: 0, wounds_max: 1 }).collect());
    st.kit_names[2] = Rc::new(vec!["Gun".into(), "Gun".into(), "Sword".into()]);
    let (mut tray, mut shot) = (Tray::supplied(vec![vec![1], vec![6]]), ShootResult::default());
    let n = hazardous_self_wounds(&stats, &mut st, 2, "Gun", 2, 1, Cover::Board(&t), seams, &mut tray, &mut shot, &mut None);
    assert_eq!((n, shot.rolls.len(), st.alive[2]), (2, 1, 1));
}

#[test]
fn ground_self_spell_uses_the_casters_current_positions() {
    let (stats, mut st, t, seams) = danger_board(&[INSIDE, OPEN, OPEN]);
    st.positions[2][1][0] = st.positions[2][0][0];
    let spell = Spell { name: "Bolt".into(), effect_hits: 1, weapon_rules: vec!["Hazardous".into()], ..Default::default() };
    let (mut tray, mut shot) = (Tray::supplied(vec![vec![1], vec![1], vec![5]]), ShootResult::default());
    tray_spell_damage(&stats, &mut st, 2, 2, 2, 0, 0, &spell, None, Cover::Board(&t), seams, &mut tray, &mut shot);
    assert_eq!((st.alive[0], st.alive[2], shot.rolls.len()), (0, 3, 3));
}

/// `a` holds and fires at `b`: the attack target, the Defense target, and whether Grounded Protection rolls to ignore wounds.
fn volley(c: &Case, epoch: u32) -> (i64, i64, bool) {
    volley_with(c, epoch, |_| {})
}

/// `volley` on a board that `change` has touched.
fn volley_with(c: &Case, epoch: u32, change: impl Fn(&mut State)) -> (i64, i64, bool) {
    let (statics, mut st, board) = board(c, epoch);
    change(&mut st);
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    let mut tray = Tray::seeded(1);
    let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    let of = |k: &str| shot.rolls.iter().find(|r| r.kind == k).map(|r| r.target);
    // the roll list calls these dice "attack": b rolls them on 5+, its morale die on its Quality of 4+
    let ignore = shot.rolls.iter().any(|r| r.kind == "attack" && r.owner == "b" && r.target == 5);
    (of("attack").expect("an attack roll"), of("defense").expect("a Defense roll"), ignore)
}

/// Below 199 a case answers `was`, from 199 on `now`.
fn assert_volley(say: &str, c: &Case, was: (i64, i64, bool), now: (i64, i64, bool)) {
    assert_eq!((volley(c, NEW - 1), volley(c, NEW)), (was, now), "{say}: (below 199, from 199)");
}

/// Inside the ruin its cover gives +1 to Defense rolls on top.
#[test]
fn grounded_defense_holds_within_one_inch_of_terrain() {
    let c = |xs| Case { host: &["Grounded Defense"], xs, ..DWARVES };
    assert_volley("inside", &c(&[INSIDE; 5]), (4, 2, false), (4, 2, false));
    assert_volley("in the open", &c(&[OPEN; 5]), (4, 4, false), (4, 4, false));
    assert_volley("0.5 in beside the ruin", &c(&[BESIDE; 5]), (4, 4, false), (4, 3, false));
}

#[test]
fn grounded_protection_holds_within_one_inch_of_terrain() {
    let c = |xs| Case { host: &["Grounded Protection"], xs, ..DWARVES };
    assert_volley("inside", &c(&[INSIDE; 5]), (4, 3, true), (4, 3, true));
    assert_volley("in the open", &c(&[OPEN; 5]), (4, 4, false), (4, 4, false));
    assert_volley("0.5 in beside the ruin", &c(&[BESIDE; 5]), (4, 4, false), (4, 4, true));
}

#[test]
fn grounded_precision_holds_within_one_inch_of_terrain() {
    let c = |shooter_x| Case { sys: "gf", fac: "soul_snatcher_cults", shooter: &["Grounded Precision"], shooter_x, ..DWARVES };
    assert_volley("inside", &c(INSIDE), (3, 4, false), (3, 4, false));
    assert_volley("in the open", &c(OPEN - 10.0), (4, 4, false), (4, 4, false));
    assert_volley("0.5 in beside the ruin", &c(BESIDE), (4, 4, false), (3, 4, false));
}

/// The joined Hero counts where the unit stands: 3 of 5 beside the ruin are 3 of 6 with a Hero in the open, 2 of 4 are 3 of 5
/// with a Hero beside it.
#[test]
fn the_joined_hero_counts_for_most_models_near_terrain() {
    let (three, two) = ([BESIDE, BESIDE, BESIDE, OPEN, OPEN], [BESIDE, BESIDE, OPEN, OPEN]);
    let evasion = |xs, hero_x| Case { host: &["Grounded Evasion"], hero: Some(&["Grounded Evasion"]), xs, hero_x, ..CULTS };
    assert_volley("Grounded Evasion, 3 of 6", &evasion(&three, OPEN), (5, 4, false), (4, 4, false));
    assert_volley("Grounded Evasion, 3 of 5", &evasion(&two, BESIDE), (4, 4, false), (5, 4, false));
}

/// The same count at the target of a Demolish weapon.
#[test]
fn the_joined_hero_counts_for_demolish() {
    let (three, two) = ([BESIDE, BESIDE, BESIDE, OPEN, OPEN], [BESIDE, BESIDE, OPEN, OPEN]);
    let demolish = |xs, hero_x| Case { weapon: &["Demolish"], hero: Some(&[]), xs, hero_x, ..CULTS };
    assert_volley("Demolish, 3 of 6", &demolish(&three, OPEN), (4, 5, false), (4, 4, false));
    assert_volley("Demolish, 3 of 5", &demolish(&two, BESIDE), (4, 4, false), (4, 5, false));
}

#[test]
fn the_joined_hero_counts_for_grounded_speed() {
    let speed = |xs: &[f64], hero_x: f64, epoch: u32| {
        let (statics, st, t) = board(&Case { host: &["Grounded Speed"], hero: Some(&["Grounded Speed"]), xs, hero_x, ..DWARVES }, epoch);
        grounded_speed_bonus_in(&statics, &st, 2, Cover::Board(&t), epoch, RUSH)
    };
    let of = |xs: &[f64], hero_x: f64| (speed(xs, hero_x, NEW - 1), speed(xs, hero_x, NEW));
    let got = [of(&[BESIDE, BESIDE, BESIDE, OPEN, OPEN], OPEN), of(&[BESIDE, BESIDE, OPEN, OPEN], BESIDE)];
    assert_eq!(got, [(4.0, 0.0), (0.0, 4.0)], "3 of 6 is not most, 3 of 5 is");
}

/// Terrain that gives no cover is terrain too: Dangerous ground, inside it and beside it.
#[test]
fn any_terrain_counts_for_the_grounded_rules() {
    for (say, x) in [("inside", INSIDE), ("beside", BESIDE)] {
        let xs = [x; 5];
        let defense = Case { host: &["Grounded Defense"], xs: &xs, ground: DANGEROUS, ..DWARVES };
        assert_volley(say, &defense, (4, 4, false), (4, 3, false));
    }
}

/// The three rules count the joined Hero as well.
#[test]
fn the_joined_hero_counts_for_grounded_defense() {
    let (three, two) = ([BESIDE, BESIDE, BESIDE, OPEN, OPEN], [BESIDE, BESIDE, OPEN, OPEN]);
    let defense = |xs, hero_x| Case { host: &["Grounded Defense"], hero: Some(&["Grounded Defense"]), xs, hero_x, ..DWARVES };
    assert_volley("Grounded Defense, 3 of 6", &defense(&three, OPEN), (4, 4, false), (4, 4, false));
    assert_volley("Grounded Defense, 3 of 5", &defense(&two, BESIDE), (4, 4, false), (4, 3, false));
}

/// Both numbers of one strike phase, `striker` against `target`, measured on the board as the strike begins.
fn strike(c: &Case, epoch: u32, (striker, target): (usize, usize), lose: usize) -> (i64, i64) {
    let (statics, mut st, t) = board(&Case { range: 0.0, shooter_x: BESIDE - 1.0, ..*c }, epoch);
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    mark_near_terrain(&statics, &mut st, Cover::Board(&t), seams);
    // the losses of an earlier strike take the models beside the terrain
    st.positions[2].drain(..lose);
    st.wounds[2].drain(..lose);
    st.alive[2] -= lose as i64;
    let mut shot = ShootResult::default();
    strike_phase(&statics, &mut st, striker, target, false, 0.0, seams, &mut Tray::seeded(1), &mut shot, StrikeSet::All, Cover::Board(&t));
    let of = |k: &str| shot.rolls.iter().find(|r| r.kind == k).map_or(0, |r| r.target);
    (of("attack"), of("defense"))
}

/// Melee has no cover, so the Defense target shows the rule alone. After losses the living models are counted again.
#[test]
fn the_grounded_rules_hold_in_melee_and_follow_the_losses() {
    let near: &[f64] = &[BESIDE, BESIDE, BESIDE, OPEN, OPEN];
    let defense = Case { host: &["Grounded Defense"], xs: near, ..DWARVES };
    let precision = Case { sys: "gf", fac: "soul_snatcher_cults", host: &["Grounded Precision"], xs: near, ..DWARVES };
    let of = |c: &Case, who, lose| (strike(c, NEW - 1, who, lose), strike(c, NEW, who, lose));
    assert_eq!(of(&defense, (0, 2), 0), ((4, 4), (4, 3)), "struck: 3 of 5");
    assert_eq!(of(&defense, (0, 2), 1), ((4, 4), (4, 4)), "struck: 2 of 4 is not most");
    assert_eq!(of(&precision, (2, 0), 0), ((4, 4), (3, 4)), "strikes back: 3 of 5");
    assert_eq!(of(&precision, (2, 0), 1), ((4, 4), (4, 4)), "strikes back: 2 of 4 is not most");
}

/// `b` with these rules, the first three of its five models beside the ruin. They are the first to fall, so one loss ends most.
fn guarded(rules: &'static [&'static str]) -> Case<'static> {
    Case { host: rules, xs: &[BESIDE, BESIDE, BESIDE, OPEN, OPEN], shooter_x: -5.0, ..DWARVES }
}

/// The last save of `b` in each run meets `near` without a loss before it and `lost` after one, and the second kind happens.
fn assert_last_save(runs: &[Vec<(i64, usize)>], near: i64, lost: i64) {
    let last: Vec<_> = runs.iter().filter_map(|r| r.last()).collect();
    assert!(last.iter().any(|r| r.1 > 0), "a loss before the last save: {runs:?}");
    assert!(last.iter().all(|r| r.0 == if r.1 == 0 { near } else { lost }), "{near}+, after a loss {lost}+: {runs:?}");
}

/// One activation of `a` from 199 on: `change` gives the units their other rules, `act` is what `a` does.
fn activation(c: &Case, seed: i64, change: impl Fn(&mut [UnitStatic], &mut State), act: impl Fn(&State) -> Action) -> ShootResult {
    outcome(c, seed, change, act).1
}

fn outcome(c: &Case, seed: i64, change: impl Fn(&mut [UnitStatic], &mut State), act: impl Fn(&State) -> Action) -> (State, ShootResult) {
    let (mut statics, mut st, board) = board(c, NEW);
    st.bands[0] = Bands { advance: 12.0, rush: 24.0, charge: Some(12.0) };
    change(&mut statics, &mut st);
    let action = act(&st);
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, movement: action.kind == CHARGE, ..Seams::default() };
    resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(seed)).unwrap()
}

fn act(kind: i64, dest: Option<[f64; 3]>, shoot: bool, teleport: Option<[f64; 2]>) -> Action {
    Action { kind, unit: "a".into(), dest, shoot: shoot.then(|| "b".into()), charge: None, patient: false, split: None, traced: None, teleport }
}

/// The Defense rolls of `b` in order: the target each was rolled against, and the models it had lost before.
fn saves(shot: &ShootResult) -> Vec<(i64, usize)> {
    let mut lost = 0;
    shot.rolls.iter().filter(|r| r.kind == "defense" && r.owner == "b").map(|r| {
        let row = (r.target, lost);
        lost += r.faces.iter().filter(|&&f| f == 1 || (f != 6 && i64::from(f) < r.target)).count();
        row
    }).collect()
}

/// Every attack asks for the models near the terrain when it is made: losses to a Breath Attack count in the volley after it.
#[test]
fn a_volley_counts_the_losses_of_the_breath_attack_before_it() {
    let breath = |s: &mut [UnitStatic], _: &mut State| s[0].breath_attack_active = true;
    let run = |seed| saves(&activation(&guarded(&["Grounded Defense"]), seed, breath, |_| act(HOLD, None, true, None)));
    assert_last_save(&(1..9).map(run).collect::<Vec<_>>(), 3, 4);
}

#[test]
fn a_volley_counts_from_where_a_teleport_put_the_unit() {
    let hits_on = |from: f64, to: f64| {
        let c = Case { sys: "gf", fac: "soul_snatcher_cults", shooter: &["Grounded Precision"], shooter_x: from, xs: &[OPEN - 8.0; 5], ..DWARVES };
        let teleport = |s: &mut [UnitStatic], _: &mut State| s[0].teleport = Some(crate::unit::TeleportSpec { name: "Teleport".into(), standalone_reposition: false });
        let shot = activation(&c, 1, teleport, |st| act(ADVANCE, None, true, Some([st.positions[0][0][0] + (to - from) * IN2M, st.positions[0][0][2]])));
        shot.rolls.iter().find(|r| r.kind == "attack" && r.owner == "a").map(|r| r.target)
    };
    assert_eq!([hits_on(BESIDE, BESIDE - 4.0), hits_on(BESIDE - 4.0, BESIDE)], [Some(4), Some(3)], "away from the ruin, to the ruin");
}

/// Each success of a storm is an attack of its own. AP(1) against 4+, Shielded and Grounded Defense.
#[test]
fn a_storm_counts_the_losses_of_its_earlier_hits() {
    let storm = |s: &mut [UnitStatic], _: &mut State| s[0].storm = vec![crate::unit::StormSpec {
        name: "Storm of War".into(), dice: 3, trigger: 2, range_in: 12.0, hits: 3, facet: crate::unit::StormFacet::Ap1 }];
    let run = |seed| saves(&activation(&guarded(&["Shielded", "Grounded Defense"]), seed, storm, |_| act(HOLD, None, false, None)));
    assert_last_save(&(1..9).map(run).collect::<Vec<_>>(), 3, 4);
}

#[test]
fn a_strafing_run_counts_the_losses_of_the_breath_attack_before_it() {
    let breath = |s: &mut [UnitStatic], _: &mut State| s[0].breath_attack_active = true;
    let c = Case { weapon: &["Strafing"], ..guarded(&["Grounded Defense"]) };
    let across = |st: &State| act(ADVANCE, Some([st.positions[0][0][0] + 6.5 * IN2M, 0.0, 4.4 * IN2M]), false, None);
    let runs: Vec<_> = (1..17).map(|seed| saves(&activation(&c, seed, breath, across))).filter(|r| r.len() == 2).collect();
    assert_last_save(&runs, 3, 4);
}

/// The hits of a Self-Destruct come after all strikes of the melee.
#[test]
fn a_self_destruct_counts_the_losses_of_the_melee() {
    let run = |seed| {
        let c = Case { range: 0.0, shooter_x: BESIDE - 1.0, ..guarded(&["Shielded", "Grounded Defense"]) };
        let (mut statics, mut st, t) = board(&c, NEW);
        statics[0].ctx.self_destruct_rating = 6;
        statics[2].melee.clear();
        let (seams, mut shot) = (Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() }, ShootResult::default());
        tray_charge(&statics, &mut st, 0, 2, seams, &mut Tray::seeded(seed), &mut shot, 0.0, Cover::Board(&t));
        saves(&shot)
    };
    let runs: Vec<_> = (1..9).map(run).filter(|r| r.len() == 2).collect();
    assert_last_save(&runs, 2, 3);
}

/// A Retreating Strike after the melee: Grounded Protection of the unit it meets asks where that unit stands now.
#[test]
fn a_retreating_strike_counts_where_its_target_stands() {
    // `b` strikes at `a` in its own step, or `a` at `b` when it moves away; the count of the last strike says the opposite.
    let ignores = |near: bool, own_step: bool| {
        let x = if near { BESIDE } else { OPEN };
        let c = Case { shooter: &["Grounded Protection"], host: &["Grounded Protection"], range: 0.0, shooter_x: x, xs: &[x; 5], ..DWARVES };
        let (mut statics, mut st, t) = board(&c, NEW);
        st.positions[0][0][2] = -IN2M; // in contact, so the winner moves back 1"
        let striker = if own_step { 2 } else { 0 };
        statics[striker].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 30, trigger: "post_melee_move".into() }];
        (statics[2].hit_and_run_active, statics[2].hit_and_run_move_in) = (own_step, 1.0);
        // the count of the last strike, made where the units stood then
        let there = st.positions.clone();
        for p in st.positions.iter_mut().flatten() {
            p[0] += if near { OPEN - BESIDE } else { BESIDE - OPEN } * IN2M;
        }
        mark_near_terrain(&statics, &mut st, Cover::Board(&t), Seams { rules_epoch: NEW, ..Seams::default() });
        st.positions = there;
        let (seams, mut shot, mut tray) = (Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() }, ShootResult::default(), Tray::seeded(1));
        if own_step {
            defender_step(&statics, &mut st, (0, 2), seams, Cover::Board(&t), &mut tray, &mut shot);
        } else {
            consolidate_after_melee(&mut st, &statics, Cover::Board(&t), seams, 0, 2, Some((&mut tray, &mut shot)));
        }
        assert!(shot.rolls.iter().any(|r| r.kind == "ravage"), "the strike: {:?} {:?}", shot.rolls, shot.log);
        shot.rolls.iter().any(|r| r.kind == "attack" && r.target == 5)
    };
    let got = [(true, false), (false, false), (true, true), (false, true)].map(|(near, own)| ignores(near, own));
    assert_eq!(got, [true, false, true, false], "beside and in the open: the winner's move, the charged unit's step");
}

/// The charging unit's own step after the melee, when the losses left no enemy within 1" of it: the strike asks where the models
/// stand that the melee left. The same dice without the strike show them.
#[test]
fn the_chargers_retreating_strike_counts_the_losses_of_the_melee() {
    let mut seen = Vec::new();
    for xs in [&[-2.6, BESIDE, BESIDE, BESIDE, BESIDE], &[1.0, -2.6, -2.6, 1.0, 1.0]] {
        let c = Case { host: &["Grounded Protection"], range: 0.0, shooter_x: -8.0, xs, ..DWARVES };
        let run = |seed, strike: bool| outcome(&c, seed, |s, _| {
            (s[0].hit_and_run_active, s[0].hit_and_run_move_in, s[0].melee[0].attacks) = (true, 1.0, 10);
            s[0].retreating_strikes = strike.then(|| crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 30, trigger: "post_melee_move".into() }).into_iter().collect();
            s[2].melee.clear();
        }, |_| Action { charge: Some("b".into()), ..act(CHARGE, None, false, None) });
        for seed in 1..40 {
            let (_, shot) = run(seed, true);
            let line = |text: &str| shot.log.iter().position(|l| l.contains(text));
            let own_step = line("steps up to").is_some_and(|step| line("strikes while retreating").is_some_and(|strike| strike > step));
            let Some(k) = shot.rolls.iter().position(|r| r.kind == "ravage").filter(|_| own_step) else { continue };
            let near = most_near_terrain(&run(seed, false).0, 2, 1.0, &board(&c, NEW).2, NEW);
            seen.push((near, shot.rolls[k..].iter().any(|r| r.kind == "attack" && r.target == 5)));
        }
    }
    let both = seen.iter().any(|s| s.0) && seen.iter().any(|s| !s.0);
    assert!(both && seen.iter().all(|s| s.0 == s.1), "near the ruin, ignored wounds: {seen:?}");
}

/// The search estimates the reply to an activation on the board it left: the losses of the volley are counted there.
#[test]
fn the_board_after_an_activation_counts_its_losses() {
    let c = Case { xs: &[BESIDE, OPEN, BESIDE, OPEN, BESIDE], ..guarded(&["Grounded Defense"]) };
    let (_, start, t) = board(&c, NEW);
    let mut seen = Vec::new();
    for seed in 1..9 {
        let st = outcome(&c, seed, |s, _| s[0].shoot[0].attacks = 6, |_| act(HOLD, None, true, None)).0;
        seen.push((start.alive[2] - st.alive[2], most_near_terrain(&st, 2, 1.0, &t, NEW), st.near_terrain[2].beside));
    }
    assert!(seen.iter().any(|s| s.0 > 0 && !s.1) && seen.iter().all(|s| s.1 == s.2), "losses, where the models stand, the answer: {seen:?}");
}

/// The casts planned with expected wounds count the models where they stand now, not where the last count found them.
#[test]
fn a_planned_cast_counts_where_its_target_stands() {
    let wounds = |then: f64, now: f64| {
        let (mut statics, mut st, t) = board(&Case { xs: &[0.0; 5], ..guarded(&["Grounded Defense"]) }, NEW);
        statics[0].spells = vec![crate::rules::Spell { name: "Bolt".into(), status: "modeled".into(), threshold: 1, range_in: 60.0,
            target_count: 1, effect_kind: "damage".into(), effect_hits: 6, ..Default::default() }];
        (statics[0].is_caster, st.casts[0]) = (true, 3);
        let seams = Seams { rules_epoch: NEW, hero_attach: true, cast_fold: true, ..Seams::default() };
        let at = |st: &mut State, x: f64| st.positions[2].iter_mut().for_each(|p| p[0] += x * IN2M);
        at(&mut st, then);
        mark_near_terrain(&statics, &mut st, Cover::Board(&t), seams);
        at(&mut st, now - then);
        st.in_cover[2] = false;
        cast_phase_on(&statics, &mut st, 0, &[true; 4], seams, Cover::Board(&t), None);
        (st.alive[2], st.wound_frac[2])
    };
    let (near, open) = (wounds(BESIDE, BESIDE), wounds(OPEN, OPEN));
    assert_ne!(near, open, "Grounded Defense saves some of the hits");
    assert_eq!([wounds(OPEN, BESIDE), wounds(BESIDE, OPEN)], [near, open], "it walked to the ruin, away from it");
}

/// The check of the test builds: a rule that reads a count from before the models moved stops there.
#[test]
#[should_panic(expected = "STALE TERRAIN COUNT")]
fn a_count_from_before_a_move_is_not_read() {
    let (statics, mut st, t) = board(&guarded(&["Grounded Defense"]), NEW);
    mark_near_terrain(&statics, &mut st, Cover::Board(&t), Seams { rules_epoch: NEW, ..Seams::default() });
    st.positions[2][0][0] += IN2M;
    ctx_of(&statics[2], &st, 2).beside_terrain();
}

/// A burst the table asks for on its own is measured on the same board.
#[test]
fn a_surprise_attack_of_the_table_measures_the_terrain() {
    let (mut statics, st, t) = board(&guarded(&["Shielded", "Grounded Defense"]), NEW);
    statics[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec { dice: 3, trigger: 2, range_in: 12.0, ap: 0, needs_los: false });
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() };
    let step = crate::effect::step_surprise(&statics, &st, "a", &t, &[], &[], seams, &[vec![6, 6, 6]]);
    let crate::effect::SurpriseStep::NeedRoll { target, .. } = step else { panic!("the Defense roll") };
    assert_eq!(target, 2);
}

/// The estimate of a spell reads the same answer: beside the ruin without cover, in cover away from terrain.
#[test]
fn the_estimate_of_a_spell_reads_the_measured_terrain() {
    let ev = |near: Option<bool>, in_cover: bool| {
        let def = Ctx { defense: 4, models: 5, tough: 1, grounded_defense: true, near_measured: near, in_cover, ..Default::default() };
        crate::spell::spell_damage_ev(6, &def, &Default::default())
    };
    let (with, without) = (ev(None, true), ev(None, false));
    assert!(with < without);
    assert_eq!([ev(Some(true), false), ev(Some(false), true)], [with, without]);
}

/// A spell that gives the rule for one attack (Tree-Bark Growth): the unit it is given to stands beside the terrain.
#[test]
fn a_granted_grounded_defense_asks_for_the_same_distance() {
    let of = |x: f64, epoch: u32| {
        let c = Case { fac: "wood_elves", xs: &[x; 5], ..DWARVES };
        let given = |st: &mut State| st.buffs[2].push(super::v361_buff_grants::grant("Grounded Defense"));
        volley_with(&c, epoch, given)
    };
    let got = [BESIDE, OPEN].map(|x| (of(x, NEW - 1).1, of(x, NEW).1));
    assert_eq!(got, [(4, 3), (4, 4)], "beside and in the open: (below 199, from 199)");
}
