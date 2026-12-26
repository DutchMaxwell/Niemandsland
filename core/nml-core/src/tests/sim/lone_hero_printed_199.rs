//! GF / AoF Core Rules v3.6.1, Hero: when a squad's own models are all gone, its joined Hero is the unit. From 199 the rules
//! the SQUAD prints (no item, no aura) must then answer no more. Every case has its control: while the squad lives, the same
//! rule changes what happens.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as E;
use crate::state::Weapon;

fn unit(system: &str, faction: &str, name: &str, rules: &[&str], models: usize, tough: i64) -> (UnitStatic, Profile) {
    armed(system, faction, name, rules, models, tough, &[&[]])
}

/// One melee weapon per entry, each with those weapon rules.
type Blades = [&'static [&'static str]];

/// The same unit with these melee weapons.
fn armed(system: &str, faction: &str, name: &str, rules: &[&str], models: usize, tough: i64, melee: &Blades) -> (UnitStatic, Profile) {
    let weapon = |name: &str, range| Weapon { name: name.into(), range, attacks: 3, count: models as i64, ap: 0, rules: vec![] };
    let blades = melee.iter().enumerate().map(|(i, r)| Weapon { rules: r.iter().map(|s| s.to_string()).collect(), ..weapon(["CCW", "Dagger"][i], 0.0) });
    let p = Profile {
        cost: 0, unit_id: name.into(), name: name.into(), quality: 4, defense: 4, tough, wounds_max: vec![tough; models], model_count: models as i64,
        weapons: std::iter::once(weapon("Rifle", 24.0)).chain(blades).collect(), special_rules: rules.iter().map(|s| s.to_string()).collect(),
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
    st.charge_no_difficult = units.iter().map(|u| crate::unit::charge_ignores_difficult(&u.1.special_rules)).collect(); // as the table stamps it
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
    assert_eq!(answers("gf", "daemons_of_change", "Strider", CHARGE, 11.0, 5), ENDS, "gf");
    assert_eq!(answers("aof", "eternal_wardens", "Strider", CHARGE, 11.0, 5), ENDS, "aof");
}

#[test]
fn move_a_fallen_squad_lends_its_hero_no_traversal() {
    assert_eq!(answers("aof", "ghostly_undead", "Traversal", RUSH, 3.0, 9), ENDS);
}

/// What the unit at x 0" with `left` models of the squad may do 12" away behind a deep Forest: (the inches of its charge, may
/// declare that charge, may move to that point, the close-in through the Forest finds contact, a Rush there is worth it).
fn through_a_forest(epoch: u32, system: &str, squad: &[&str], hero: &[&str], left: usize) -> (i64, bool, bool, bool, bool) {
    let t = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cells: (15..=18).flat_map(|x| (8..=22).map(move |z| [x as f64, z as f64, crate::terrain::FOREST as f64])).collect(),
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let (mut st, statics) = table(system, "daemons_of_change", squad, hero, left, 12.0);
    st.charge_probe_r = vec![0.016; 4];
    let rules = crate::mv::step::MoveRules { rules_epoch: epoch };
    let land = rules.charge_move(&st, &t, 0, 2, 12.0, true, false, 32).unwrap();
    let (a, b) = ([0.0, 0.0, 0.0], crate::geom::centre(&st.positions[2]));
    let clauses = crate::gate::charge_clauses(&st, &t, 0, 2, 12.0, 11.0, a, b, epoch);
    let mut closed = st.clone();
    let start: Vec<[f64; 3]> = [0, 1].iter().flat_map(|&u: &usize| st.positions[u].clone()).collect();
    let n = rules.charge_close_in_from(&mut closed, &t, 0, 2, start.clone(), vec![12.0; start.len()], 12.0, true, crate::mv::close_route::Toll::Free);
    ((land.end.last().unwrap()[0] as f64 / IN2M).round() as i64, !clauses.difficult, !crate::gate::reach_capped(&st, &t, 0, 11.0, a, b, epoch),
        n > 0, !crate::playout::rush_dominated(&st, &statics, &t, 0, [11.0 * IN2M, 0.0, 0.0], epoch))
}

/// Difficult Terrain holds a move to 6": Strider and Flying of the member that stands lift it, those of the fallen squad do not.
#[test]
fn move_a_lone_hero_is_held_by_difficult_ground_by_his_own_rules() {
    let held = through_a_forest(E, "gf", &[], &["Hero"], 0);
    let free = through_a_forest(E, "gf", &["Strider"], &["Hero", "Strider"], 0);
    assert!(held.0 <= 6 && free.0 >= 10, "{held:?} {free:?}");
    assert_eq!([(held.1, held.2, held.3, held.4), (free.1, free.2, free.3, free.4)], [(false, false, false, false), (true, true, true, true)]);
    for system in ["gf", "aof"] {
        for rule in ["Strider", "Flying"] {
            assert_eq!(through_a_forest(E, system, &[rule], &["Hero"], 0), held, "{system} {rule} of the squad");
            assert_eq!(through_a_forest(E, system, &[], &["Hero", rule], 0), free, "{system} {rule} of the Hero");
            for left in [1, 2] { // the squad lives: its rules, not his
                assert_eq!(through_a_forest(E, system, &[], &["Hero", rule], left), through_a_forest(E, system, &[], &["Hero"], left), "{left} {rule}");
                assert_ne!(through_a_forest(E, system, &[rule], &["Hero"], left), through_a_forest(E, system, &[], &["Hero"], left), "{left} {rule}");
            }
        }
    }
    for (epoch, system) in [(E - 1, "gf"), (E, "aofr")] { // as before: the squad's
        assert!(through_a_forest(epoch, system, &["Strider"], &["Hero"], 0).1, "{epoch} {system}");
        assert!(!through_a_forest(epoch, system, &[], &["Hero", "Strider"], 0).1, "{epoch} {system}");
    }
}

/// The step back after a melee: walls stop who walks, and the Hero that is left walks.
#[test]
fn move_a_fallen_squad_does_not_lift_its_hero_over_a_wall_after_a_melee() {
    let t = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        walls: vec![[[10.0 * IN2M, -6.0 * IN2M], [10.0 * IN2M, 6.0 * IN2M]]],
        ..Default::default()
    });
    let back = |squad: &[&str], hero: &[&str], left| {
        let (mut st, _) = table("gf", "daemons_of_change", squad, hero, left, 0.0);
        let r = st.radii[2][0];
        for u in 0..2 { for p in &mut st.positions[u] { p[0] = 12.0 * IN2M - r - 0.016; } }
        let seams = Seams { rules_epoch: E, hero_attach: true, movement: true, ..Seams::default() };
        solve_post_melee_separation(&st, &t, 0, 2, seams).map(|s| s.separated_1in)
    };
    assert_eq!(back(&["Flying"], &["Hero"], 0), back(&[], &["Hero"], 0));
    assert_ne!(back(&[], &["Hero", "Flying"], 0), back(&[], &["Hero"], 0));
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

/// Instinctive binds the member that stands: the lone Hero by his own, no more by the squad's that fell. "b" stands 6" away, "bh" 14".
#[test]
fn attack_a_lone_hero_is_bound_by_his_own_instinctive() {
    let bound = |epoch: u32, (system, faction): (&str, &str), squad: &[&str], hero: &[&str], left: usize| {
        let (mut st, statics) = table(system, faction, squad, hero, left, 6.0);
        (st.positions[3], st.alive[3], st.wounds[3]) = (vec![[st.positions[1][0][0] - 14.0 * IN2M, 0.0, 0.0]], 1, vec![1]);
        (Rc::make_mut(&mut st.radii)[3], st.player[3]) = (vec![IN2M], st.player[2]);
        let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
        let refused = instinctive_target_refusal(&statics, &st, None, 0, HOLD, 3, seams).is_some();
        let owed = instinctive_mandatory_attack(&statics, &st, None, 0, seams).is_some();
        let told = instinctive_declined_line(&statics, &st, None, 0, seams);
        assert!(told.is_none_or(|t| t.contains("Instinctive: a ended")), "the line names the unit");
        assert_eq!(refused, instinctive_has_valid(&statics, &st, None, 0, false, seams), "one answer at every door");
        assert_eq!(refused, owed, "one answer at every door");
        let charge = instinctive_target_refusal(&statics, &st, None, 0, CHARGE, 3, seams).is_some();
        assert_eq!(refused, charge, "a charge past the closest enemy as a shot");
        refused
    };
    let rule = &["Instinctive"][..];
    for book in [("gf", "goblin_reclaimers"), ("aof", "goblins")] {
        assert!(bound(E, book, &[], rule, 0), "{book:?}: his own rule");
        assert!(!bound(E, book, rule, &[], 0), "{book:?}: the fallen squad's rule");
        assert!(bound(E, book, rule, &[], 1), "{book:?}: one living model of the squad");
        assert!(!bound(E, book, &[], rule, 1), "{book:?}: beside a living squad the unit's rule counts, as before");
        assert!(!bound(E - 1, book, &[], rule, 0), "{book:?}: no gate below 199");
    }
    assert!(!bound(E, ("aofr", "goblins"), &[], rule, 0), "AoF: Regiments as before");
}

/// Unwieldy sits on a melee weapon: a lone Hero strikes last on his charge for his own, no more for one that fell with his squad.
#[test]
fn melee_a_lone_hero_strikes_last_for_his_own_unwieldy_weapon() {
    let said = |epoch: u32, (system, faction): (&str, &str), squad: &Blades, hero: &Blades, left: usize| {
        let (mut st, mut statics) = table(system, faction, &[], &["Hero"], left, 2.0);
        let members = [armed(system, faction, "a", &[], 2, 1, squad), armed(system, faction, "ah", &["Hero"], 1, 6, hero)];
        let mut list = st.profiles.list.clone();
        for (at, (us, p)) in members.into_iter().enumerate() {
            (statics[at], list[at]) = (us, p);
        }
        st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
        let text = play(epoch, &(st, statics), CHARGE, 7).1;
        (text.contains("Unwieldy: a strikes last on the charge"), text.contains("Unwieldy: a has it on some weapons only"))
    };
    let (plain, heavy, both): (&Blades, &Blades, &Blades) = (&[&[]], &[&["Unwieldy"]], &[&["Unwieldy"], &[]]);
    for book in [("gf", "battle_brothers"), ("aof", "chivalrous_kingdoms")] {
        assert_eq!(said(E, book, heavy, plain, 0), (false, false), "{book:?}: the fallen squad's weapon");
        assert_eq!(said(E, book, plain, heavy, 0), (true, false), "{book:?}: his own weapon");
        assert_eq!(said(E, book, both, plain, 0), (false, false), "{book:?}: one weapon of two, the fallen squad's");
        assert_eq!(said(E, book, plain, both, 0), (false, true), "{book:?}: one weapon of two, his own");
        assert_eq!(said(E, book, heavy, plain, 1), (true, false), "{book:?}: one living model of the squad");
        assert_eq!(said(E - 1, book, heavy, plain, 0), (true, false), "{book:?}: below 199 as recorded");
    }
    assert_eq!(said(E, ("aofr", "chivalrous_kingdoms"), heavy, plain, 0), (true, false), "AoF: Regiments as before");
}

/// The Impact line names the rating the dice came from: a lone Hero's own, not the one his fallen squad prints.
#[test]
fn log_a_lone_heros_impact_names_his_own_rating() {
    let said = |epoch: u32, system: &str, left: usize| {
        let (st, statics) = table(system, "chivalrous_kingdoms", &["Impact(1)"], &["Hero", "Impact(4)"], left, 2.0);
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, movement: true, hero_counts_in_size: true, ..Seams::default() };
        let mut tray = Tray::supplied(vec![vec![1; 4 + left]]);
        let action = Action { kind: CHARGE, charge: Some("b".into()), ..buff_action(None) };
        let _ = resolve_stochastic_tray_on_board(&statics, &st, &action, &board(), seams, &mut crate::rng::GodotRng::new(3), &mut tray);
        tray.all_lines().into_iter().map(|l| l.text).find(|t| t.contains(": Impact(")).unwrap_or_default()
    };
    for system in ["gf", "aof"] {
        assert_eq!(said(E, system, 0), "a: Impact(4) rolls 4 dice → 0 hits", "{system}: the Hero alone");
        assert_eq!(said(E, system, 1), "a: Impact(1) rolls 5 dice → 0 hits", "{system}: one living model of the squad");
        assert_eq!(said(E - 1, system, 0), "a: Impact(1) rolls 4 dice → 0 hits", "{system}: below 199 as recorded");
    }
    assert_eq!(said(E, "aofr", 0), "a: Impact(1) rolls 4 dice → 0 hits", "AoF: Regiments as before");
}

/// A once-bonus on the lone Hero's own entry is used up by what his unit does under its name, whatever it reads.
#[test]
fn once_a_lone_heros_bonus_is_spent_by_his_units_name() {
    use crate::mods::{spend_once, LiveMod, Role};
    let row = |model| LiveMod { hit_mod: 1, casting_mod: 1, morale_mod: 1, ap_mod: 1, def_mod: 1, defense_mod: 1, move_mod: 1, range_in: 6,
        grants_rule: Rc::from(""), scope: Rc::from(""), model, attackers: false, once: true, game: false, name: Rc::from("Bonus") };
    let left_on_hero = |epoch: u32, left: usize, role: Role, model: bool| {
        let (mut st, _) = table("gf", "blessed_sisters", &[], &["Hero"], left, 2.0);
        st.command_epoch = epoch;
        st.buffs[1].push(row(model));
        spend_once(&mut st, 0, &[role], false);
        st.buffs[1].len()
    };
    for role in [Role::AttackerOwn, Role::Casting, Role::Morale, Role::Speed, Role::Defense] {
        assert_eq!(left_on_hero(E, 0, role, false), 0, "{role:?}: alone, he acts under the unit's name");
        assert_eq!(left_on_hero(E, 0, role, true), 0, "{role:?}: a record of his model too");
        assert_eq!(left_on_hero(E, 1, role, false), 1, "{role:?}: beside his living squad, as before");
        assert_eq!(left_on_hero(E - 1, 0, role, false), 1, "{role:?}: below 199 as recorded");
    }
}

/// The bonus he picks for himself before attacking is gone after that fight.
#[test]
fn melee_a_lone_heros_own_once_bonus_is_gone_after_the_fight() {
    let (st, text) = activate_at(E, "gf", "blessed_sisters", &[], &["Hero", "Precision Fighter Buff"], 0, (CHARGE, 2.0, 7));
    assert!(text.contains("\"attack 3 "), "the pick: his strike at 3+, not 4+: {text}");
    assert!(!st.buffs[1].iter().any(|m| &*m.name == "Precision Fighter Buff"), "{:?}", st.buffs[1]);
}

/// A lone Hero who struck back carries the mark himself; charging under his unit's name he is Fatigued all the same.
#[test]
fn melee_a_fatigued_lone_hero_rolls_no_impact_and_no_ravage() {
    let said = |epoch: u32, faction: &str, rule: &str, left: usize, tired: bool| {
        let (mut st, statics) = table("gf", faction, &[], &["Hero", rule], left, 2.0);
        (st.fatigued[1], st.fatigued[0]) = (tired, tired && left > 0);
        play(epoch, &(st, statics), CHARGE, 7).1
    };
    let impact = |t: String| t.contains("\"attack 2 ");
    assert!(impact(said(E, "ratmen_clans", "Heavy Impact(3)", 0, false)), "fresh: the Impact dice");
    assert!(!impact(said(E, "ratmen_clans", "Heavy Impact(3)", 0, true)), "Fatigued alone");
    assert!(!impact(said(E, "ratmen_clans", "Heavy Impact(3)", 1, true)), "Fatigued beside his squad");
    let no_ravage = |t: String| t.contains("is Fatigued - no Ravage");
    assert!(no_ravage(said(E, "alien_hives", "Ravage(3)", 0, true)), "Fatigued alone");
    assert!(!no_ravage(said(E, "alien_hives", "Ravage(3)", 0, false)), "fresh");
    // Banked Regenerative Strength dice: a Fatigued Hero rolls none.
    let banked = |tired: bool| {
        let (mut st, mut statics) = table("gf", "alien_hives", &[], &["Hero"], 0, 2.0);
        statics[1].growth = vec![crate::unit::GrowthRule {
            name: "Regenerative Strength".into(), on_ignore_wound: true, max_markers: 4, attacks_per_marker: 1, ..Default::default()
        }];
        st.growth_regenerative_strength[1] = 1;
        st.fatigued[1] = tired;
        play(E, &(st, statics), CHARGE, 7).1.contains("is Fatigued - no token dice")
    };
    assert!(banked(true), "Fatigued alone: no banked dice");
    assert!(!banked(false), "fresh");
}

/// Reanimation, Reckless Piercing and Self-Destruct of the lone Hero himself happen; what only his fallen squad prints does not.
#[test]
fn a_lone_heros_own_reanimation_reckless_piercing_and_self_destruct_happen() {
    let said = |epoch: u32, system: &str, faction: &str, squad: &[&str], hero: &[&str], left: usize, kind: i64| {
        let (mut st, statics) = table(system, faction, squad, hero, left, 2.0);
        (st.wounds[1], st.round) = (vec![3], 2);
        play(epoch, &(st, statics), kind, 7).1
    };
    for (system, faction, rule, line, kind) in [("gf", "robot_legions", "Reanimation", "Reanimation:", HOLD),
        ("aof", "daemons_of_war", "Reckless Piercing", "Reckless Piercing:", HOLD),
        ("gf", "ratmen_clans", "Self-Destruct(3)", "Self-Destruct:", CHARGE)] {
        let has = |epoch, squad: &[&str], hero: &[&str], left| said(epoch, system, faction, squad, hero, left, kind).contains(line);
        assert!(has(E, &[], &["Hero", rule], 0), "{rule}: his own, alone");
        assert!(!has(E, &[rule], &["Hero"], 0), "{rule}: the fallen squad's answers no more");
        assert!(!has(E - 1, &[], &["Hero", rule], 0), "{rule}: below 199 as recorded");
    }
    // A Shaken Hero rolls no Reanimation on this path either.
    let (mut st, statics) = table("gf", "robot_legions", &[], &["Hero", "Reanimation"], 0, 2.0);
    (st.wounds[1], st.round, st.shaken[1]) = (vec![3], 2, true);
    assert!(!play(E, &(st, statics), HOLD, 7).1.contains("Reanimation:"), "Shaken Hero");
}

/// Self-Destruct takes the Hero himself: he is the model that survived the melee.
#[test]
fn melee_a_lone_heros_self_destruct_kills_him() {
    let (st, text) = activate_at(E, "gf", "ratmen_clans", &[], &["Hero", "Self-Destruct(3)"], 0, (CHARGE, 2.0, 7));
    assert!(text.contains("Self-Destruct:"), "{text}");
    assert_eq!(st.alive[1], 0, "{text}");
}

/// The table pays the start of an activation through its own door: a lone Hero's Reanimation is asked there too, and a
/// Shaken Hero says why it is not.
#[test]
fn a_lone_heros_reanimation_rolls_at_the_activation_start() {
    use crate::activation::{step_activation, ActStep, Input};
    let start = |epoch: u32, shaken: bool| {
        let (mut st, statics) = table("gf", "robot_legions", &[], &["Hero", "Reanimation"], 0, 8.0);
        (st.wounds[1], st.round, st.shaken[1], st.command_epoch) = (vec![3], 2, shaken, epoch);
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
        match step_activation(&statics, &st, "a", &board(), seams, &[Input::Begin, Input::Start], true) {
            ActStep::NeedRoll { count, .. } => format!("rolls {count}"),
            ActStep::Done { reanimation_skip, .. } => format!("done {}", reanimation_skip.is_some()),
            _ => "other".into(),
        }
    };
    assert_eq!(start(E, false), "rolls 3");
    assert_eq!(start(E, true), "done true", "Shaken");
    assert_eq!(start(E - 1, false), "done false", "below 199 as recorded");
}
