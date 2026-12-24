//! GF / AoF Core Rules v3.6.1, Hero: when a squad's own models are all gone, its joined Hero is the unit. From 199 the rules
//! the SQUAD prints (no item, no aura) must then answer no more. Every case has its control: while the squad lives, the same
//! rule changes what happens.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as E;
use crate::state::Weapon;

fn unit(system: &str, faction: &str, name: &str, rules: &[&str], models: usize, tough: i64) -> (UnitStatic, Profile) {
    let weapon = |name: &str, range| Weapon { name: name.into(), range, attacks: 3, count: models as i64, ap: 0, rules: vec![] };
    let p = Profile {
        cost: 0, unit_id: name.into(), name: name.into(), quality: 4, defense: 4, tough, wounds_max: vec![tough; models], model_count: models as i64,
        weapons: vec![weapon("Rifle", 24.0), weapon("CCW", 0.0)], special_rules: rules.iter().map(|s| s.to_string()).collect(),
        command_picks: Vec::new(), aura_picks: Default::default(), caster_value: 0, base_radius: 0.0, base_shape: String::new(),
        base_w_mm: 0.0, base_d_mm: 0.0, game_system: system.into(), faction_folder: faction.into(), item_grants: vec![],
        attached_hero_rules: vec![], move_bands: MoveBands { advance: 6.0, rush: 12.0, ..Default::default() },
    };
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    (UnitStatic::build_for(&mut reg, &p, E), p)
}

/// A 6' x 4' board with a Dangerous block at x 3"-6" and a Forest block at x 6"-9".
fn board() -> crate::terrain::Terrain {
    let (f, d) = (crate::terrain::FOREST as f64, crate::terrain::DANGEROUS as f64);
    crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cells: vec![[16.0, 14.0, d], [16.0, 15.0, d], [16.0, 16.0, d], [17.0, 14.0, f], [17.0, 15.0, f], [17.0, 16.0, f]],
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// Unit "a" (the squad with `rules`, `left` of its two models live; its joined Hero "ah" with `hero`) `gap` inches from the
/// enemy "b" at x 12".
fn table(system: &str, faction: &str, rules: &[&str], hero: &[&str], left: usize, gap: f64) -> (State, Vec<UnitStatic>) {
    let units = [unit(system, faction, "a", rules, 2, 1), unit(system, faction, "ah", hero, 1, 6), unit(system, faction, "b", &[], 3, 1),
        unit(system, faction, "bh", &[], 3, 1)];
    let (mut st, _) = buff_line();
    let statics: Vec<UnitStatic> = units.iter().map(|u| u.0.clone()).collect();
    st.profiles = Rc::new(Profiles { list: units.iter().map(|u| u.1.clone()).collect(), index: HashMap::new() });
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.round = 4;
    let x = (12.0 - gap) * IN2M;
    st.positions[0] = vec![[x, 0.0, 0.05], [x, 0.0, -0.05]];
    st.positions[1] = vec![[x, 0.0, 0.0]];
    (st.alive[1], st.wounds[1]) = (1, vec![6]);
    (st.alive[0], st.wounds[0]) = (left as i64, vec![1; left]);
    st.positions[0].truncate(left);
    Rc::make_mut(&mut st.radii)[0].truncate(left);
    (st, statics)
}

/// "a" activates. Returns the state after it and what happened, as one comparable text.
fn play(epoch: u32, (st, statics): &(State, Vec<UnitStatic>), kind: i64, seed: i64) -> (State, String) {
    let x = st.positions[1][0][0];
    let dest = (kind == ADVANCE || kind == RUSH).then_some([x + 5.0 * IN2M, 0.0, 0.0]);
    let action = Action { kind, dest, charge: (kind == CHARGE).then(|| "b".to_string()), ..buff_action(None) };
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, movement: true, dangerous_end_morale: true,
        hero_counts_in_size: true, ..Seams::default() };
    let (after, shot) = resolve_stochastic_tray_on_board(statics, st, &action, &board(), seams, &mut crate::rng::GodotRng::new(seed),
        &mut Tray::seeded(seed)).unwrap();
    let rolls: Vec<String> = shot.rolls.iter().map(|r| format!("{} {} {:?}", r.kind, r.target, r.faces)).collect();
    let text = format!("{:?} {:?}\n{rolls:?}\n{:?}", after.positions, after.wounds, shot.log);
    (after, text)
}

fn activate_at(epoch: u32, system: &str, faction: &str, rules: &[&str], hero: &[&str], left: usize, (kind, gap, seed): (i64, f64, i64)) -> (State, String) {
    play(epoch, &table(system, faction, rules, hero, left, gap), kind, seed)
}

/// Whether the squad's printed `rule` changes the activation: (with the Hero alone, with one model of the squad, with both).
fn answers_at(epoch: u32, system: &str, faction: &str, rule: &str, kind: i64, gap: f64, seed: i64) -> (bool, bool, bool) {
    let run = |rules: &[&str], left| activate_at(epoch, system, faction, rules, &["Hero"], left, (kind, gap, seed)).1;
    let differs = |left| run(&[rule], left) != run(&[], left);
    (differs(0), differs(1), differs(2))
}

fn answers(system: &str, faction: &str, rule: &str, kind: i64, gap: f64, seed: i64) -> (bool, bool, bool) {
    answers_at(E, system, faction, rule, kind, gap, seed)
}

const ENDS: (bool, bool, bool) = (false, true, true);

#[test]
fn move_a_fallen_squad_rolls_no_bounding_for_its_hero() {
    assert_eq!(answers("gf", "orc_marauders", "Bounding", RUSH, 8.0, 3), ENDS, "gf");
    assert_eq!(answers("aof", "eternal_wardens", "Bounding", RUSH, 8.0, 3), ENDS, "aof");
}

#[test]
fn move_a_fallen_squad_does_not_make_its_hero_fly() {
    assert_eq!(answers("gf", "daemons_of_change", "Flying", HOLD, 8.0, 3), ENDS, "gf");
    assert_eq!(answers("aof", "eternal_wardens", "Flying", HOLD, 8.0, 3), ENDS, "aof");
    assert_eq!(answers("gf", "daemons_of_change", "Flying", CHARGE, 10.0, 3), ENDS, "a charge over Dangerous ground");
    // A path the player dragged, over the same ground.
    let tests = |rules: &[&str], left| {
        let (mut st, _) = table("gf", "daemons_of_change", rules, &["Hero"], left, 10.0);
        let paths: Vec<Vec<[f64; 2]>> = [0, 1].iter().flat_map(|&u: &usize| st.positions[u].clone()).map(|p| vec![[p[0], p[2]], [p[0] + 5.0 * IN2M, p[2]]]).collect();
        for u in 0..2 { for p in &mut st.positions[u] { p[0] += 5.0 * IN2M; } }
        crate::mv::step::placed_landing(&st, 0, &board(), &paths, 12.0, true, E).dangerous.iter().filter(|&&d| d).count()
    };
    assert_eq!([tests(&["Flying"], 0), tests(&["Flying"], 1)], [1, 0]);
    assert_eq!([tests(&[], 0), tests(&[], 1)], [1, 2], "control, on foot");
}

#[test]
fn move_a_fallen_squad_lends_its_hero_no_strider() {
    assert_eq!(answers("gf", "daemons_of_change", "Strider", CHARGE, 14.0, 5), ENDS, "gf");
    assert_eq!(answers("aof", "eternal_wardens", "Strider", CHARGE, 14.0, 5), ENDS, "aof");
}

#[test]
fn move_a_fallen_squad_lends_its_hero_no_traversal() {
    assert_eq!(answers("aof", "ghostly_undead", "Traversal", RUSH, 3.0, 9), ENDS);
}

/// While one model of the squad lives, its rules are the unit's as before; the Hero's own Flying does not lift the squad.
#[test]
fn move_one_living_model_of_the_squad_keeps_its_rules() {
    let run = |rules: &[&str], hero: &[&str], left| activate_at(E, "gf", "daemons_of_change", rules, hero, left, (HOLD, 8.0, 3)).1;
    for left in [1, 2] {
        assert_ne!(run(&["Flying"], &["Hero"], left), run(&[], &["Hero"], left), "{left} fly");
        assert_eq!(run(&[], &["Hero", "Flying"], left), run(&[], &["Hero"], left), "{left} walk");
    }
    assert_ne!(run(&[], &["Hero", "Flying"], 0), run(&[], &["Hero"], 0), "alone he flies");
}

/// Reanimation stands the squad up again at the start of the activation: it is the unit again, with its own rules.
#[test]
fn move_a_squad_that_stands_up_again_bounds() {
    let run = |rules: &[&str]| {
        let mut on = table("gf", "orc_marauders", rules, &["Hero"], 0, 8.0);
        for s in &mut on.1[..2] { s.reanimation = Some(crate::unit::ReanimationSpec { target: 1 }); }
        let (after, text) = play(E, &on, RUSH, 3);
        assert!(after.alive[0] > 0, "a model is back: {text}");
        text
    };
    assert_ne!(run(&["Bounding"]), run(&[]));
}

/// Recorded games below 199 and AoF: Regiments keep the squad's rules for its Hero.
#[test]
fn move_older_records_and_regiments_keep_the_squads_rules() {
    assert_eq!(answers_at(E - 1, "gf", "daemons_of_change", "Flying", HOLD, 8.0, 3), (true, true, true), "198");
    assert_eq!(answers("aofr", "eternal_wardens", "Flying", HOLD, 8.0, 3), (true, true, true), "aofr");
}

/// The Hero that is left spends its own Speed Feat; the latch is the unit's, so what the squad spent is spent for it too.
#[test]
fn move_a_lone_hero_shares_the_speed_feat_latch_of_its_unit() {
    for squad in [&[][..], &["Speed Feat"]] {
        let (mut after, _) = activate_at(E, "gf", "orc_marauders", squad, &["Hero", "Speed Feat"], 0, (RUSH, 8.0, 3));
        assert_eq!(after.feats_used.iter().map(Vec::len).collect::<Vec<_>>(), [1, 0, 0, 0], "{squad:?}");
        let statics = [unit("gf", "orc_marauders", "a", squad, 2, 1).0, unit("gf", "orc_marauders", "ah", &["Hero", "Speed Feat"], 1, 6).0];
        assert!(unspent_speed_feat(&statics, &after, 1, E).is_none(), "{squad:?}: spent");
        after.feats_used = Rc::new(vec![vec![]; 4]);
        assert!(unspent_speed_feat(&statics, &after, 1, E).is_some(), "{squad:?}: open");
    }
}

/// Attack - right today: the dice of a lone Hero come from his own weapons and rules.
#[test]
fn attack_a_fallen_squad_adds_no_furious_to_its_heros_charge() {
    assert_eq!(answers("gf", "orc_marauders", "Furious", CHARGE, 3.0, 9), ENDS);
}

/// Morale - right today: Fearless and No Retreat are counted on the living models.
#[test]
fn morale_a_fallen_squad_lends_its_hero_no_fearless_and_no_no_retreat() {
    let read = |alive: bool| {
        let units = [unit("gf", "ratmen_clans", "a", &["Fearless", "No Retreat"], 2, 1), unit("gf", "ratmen_clans", "ah", &["Hero"], 1, 6)];
        let (mut st, _) = buff_line();
        let statics: Vec<UnitStatic> = units.iter().map(|u| u.0.clone()).chain((2..4).map(|_| units[1].0.clone())).collect();
        st.profiles = Rc::new(Profiles { list: vec![units[0].1.clone(), units[1].1.clone(), units[1].1.clone(), units[1].1.clone()], index: HashMap::new() });
        st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, Some(0), None, None]);
        (st.alive[1], st.wounds[1]) = (1, vec![6]);
        if !alive {
            (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]);
        }
        let seams = Seams { rules_epoch: E, hero_attach: true, ..Seams::default() };
        let ctx = live_morale_ctx(&statics, &st, 0, false, true, false, seams, &mut ShootResult::default(), &mut Tray::seeded(1));
        (ctx.fearless, ctx.no_retreat)
    };
    assert_eq!(read(true), (true, true), "control, the squad lives");
    assert_eq!(read(false), (false, false), "the Hero alone");
}

/// The rules follow the member that stands, the name does not: every line of the log names the unit, as the table does.
#[test]
fn log_a_lone_hero_shoots_under_the_name_of_its_unit() {
    let (st, statics) = table("gf", "battle_brothers", &[], &["Hero"], 0, 10.0);
    let seams = Seams { rules_epoch: E, tray_exact: true, hero_attach: true, movement: true, hero_counts_in_size: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![1; 3]]);
    resolve_stochastic_tray_on_board(&statics, &st, &Action { kind: HOLD, ..buff_action(Some("b")) }, &crate::terrain::Terrain::default(), seams,
        &mut crate::rng::GodotRng::new(3), &mut tray).unwrap();
    let said: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).filter(|t| t.ends_with("fires at b")).collect();
    assert_eq!(said, ["a fires at b"]);
}
