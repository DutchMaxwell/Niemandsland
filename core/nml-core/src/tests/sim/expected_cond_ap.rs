//! Expected/stochastic resolution applies the conditional-AP charge and closest
//! bonuses the tray resolver already applies.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::dice::{ShootResult, Tray};
use crate::rng::GodotRng;
use crate::state::Weapon;
use crate::Registries;

fn profile(
    name: &str,
    faction: &str,
    specials: &[&str],
    weapons: Vec<Weapon>,
    quality: i64,
    defense: i64,
    tough: i64,
    wounds: i64,
) -> Profile {
    Profile {
        cost: 0,
        unit_id: name.into(),
        name: name.into(),
        quality,
        defense,
        tough,
        wounds_max: vec![wounds],
        model_count: 1,
        weapons,
        special_rules: specials.iter().map(|s| (*s).to_string()).collect(),
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        caster_value: 0,
        base_radius: 0.0,
        base_shape: String::new(),
        base_w_mm: 0.0,
        base_d_mm: 0.0,
        game_system: "gf".into(),
        faction_folder: faction.into(),
        item_grants: vec![],
        attached_hero_rules: vec![],
        move_bands: MoveBands::default(),
    }
}

fn scene(
    epoch: u32,
    profiles: Vec<Profile>,
    positions: Vec<Vec<[f64; 3]>>,
    alive: Vec<i64>,
    wounds: Vec<Vec<i64>>,
) -> (State, Vec<UnitStatic>) {
    let mut reg = Registries::new(&repo_root());
    let statics = profiles.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let keys = ["a", "ah", "b", "bh"];
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster {
        keys: keys.iter().map(|k| (*k).to_string()).collect(),
        index: keys.iter().enumerate().map(|(i, k)| ((*k).to_string(), i)).collect(),
        profile: vec![0, 1, 2, 3],
    });
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    st.player = vec![0, 0, 1, 1];
    st.alive = alive;
    st.wounds = wounds;
    st.wound_frac = vec![0.0; 4];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, None]);
    st.positions = positions;
    st.radii = Rc::new(st.positions.iter().map(|p| vec![IN2M; p.len()]).collect());
    st.bands = vec![Bands { advance: 6.0, rush: 12.0, charge: Some(12.0) }; 4];
    (st, statics)
}

fn wounds_lost(before: &State, after: &State, ti: usize) -> f64 {
    let start: i64 = before.wounds[ti].iter().sum();
    let left: i64 = after.wounds[ti].iter().sum();
    (start - left) as f64 + after.wound_frac[ti]
}

fn save_target(shot: &ShootResult) -> i64 {
    shot.rolls.iter().find(|r| r.kind == "defense").expect("a save batch").target
}

fn melee_scene(epoch: u32) -> (State, Vec<UnitStatic>) {
    let att = profile(
        "a",
        "blood_prime_brothers",
        &["Melee Slayer"],
        vec![Weapon { name: "Blade".into(), range: 0.0, attacks: 72, count: 1, ap: 0, rules: vec![] }],
        2,
        4,
        1,
        1,
    );
    let target = profile("b", "blood_prime_brothers", &["Tough(3)"], vec![], 2, 4, 3, 100);
    scene(
        epoch,
        vec![att, target.clone(), target.clone(), target],
        vec![
            vec![[0.0, 0.0, 0.0]],
            vec![],
            vec![[2.0 * IN2M, 0.0, 0.0]],
            vec![],
        ],
        vec![1, 0, 1, 0],
        vec![vec![1], vec![], vec![100], vec![]],
    )
}

#[test]
fn expected_charging_melee_slayer_matches_the_tray_ap_bonus() {
    let (st, statics) = melee_scene(CURRENT_RULES_EPOCH);
    let action = Action {
        kind: CHARGE,
        unit: "a".into(),
        dest: None,
        shoot: None,
        charge: Some("b".into()),
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let seams = Seams { movement: true, hero_attach: true, rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let (_, shot) = resolve_stochastic_tray_on_board(
        &statics, &st, &action, &board, seams, &mut GodotRng::new(0), &mut Tray::seeded(27),
    )
    .expect("tray charge resolves");
    assert_eq!(save_target(&shot), 6, "tray: Defense 4 at AP(+2)");
    let after = resolve_on_board(&statics, &st, &action, &board, seams).expect("expected charge resolves");
    let lost = wounds_lost(&st, &after, 2);
    assert!((lost - 50.0).abs() < 1e-9, "72 attacks at 2+, save 6+ -> 50 expected wounds (got {lost})");
}

fn shoot_scene(epoch: u32) -> (State, Vec<UnitStatic>) {
    let att = profile(
        "a",
        "havoc_brothers",
        &["Havocbound"],
        vec![Weapon { name: "Rifle".into(), range: 24.0, attacks: 72, count: 1, ap: 0, rules: vec![] }],
        2,
        4,
        1,
        1,
    );
    let target = profile("b", "havoc_brothers", &[], vec![], 2, 4, 1, 100);
    scene(
        epoch,
        vec![att, target.clone(), target.clone(), target],
        vec![
            vec![[0.0, 0.0, 0.0]],
            vec![],
            vec![[6.0 * IN2M, 0.0, 0.0]],
            vec![[12.0 * IN2M, 0.0, 0.0]],
        ],
        vec![1, 0, 1, 1],
        vec![vec![1], vec![], vec![100], vec![100]],
    )
}

fn shoot_action(target: &str) -> Action {
    Action {
        kind: HOLD,
        unit: "a".into(),
        dest: None,
        shoot: Some(target.into()),
        charge: None,
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    }
}

#[test]
fn expected_closest_ap_matches_the_tray_and_stays_off_another_target() {
    let (st, statics) = shoot_scene(CURRENT_RULES_EPOCH);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let (_, closest_shot) = resolve_stochastic_tray_on_board(
        &statics, &st, &shoot_action("b"), &board, seams, &mut GodotRng::new(0), &mut Tray::seeded(27),
    )
    .expect("tray volley resolves");
    assert_eq!(save_target(&closest_shot), 5, "tray: Defense 4 at AP(+1) against the closest target");
    let after = resolve_on_board(&statics, &st, &shoot_action("b"), &board, seams).expect("expected volley resolves");
    let lost = wounds_lost(&st, &after, 2);
    assert!((lost - 40.0).abs() < 1e-9, "closest: 72 attacks at 2+, save 5+ -> 40 expected wounds (got {lost})");

    let (_, far_shot) = resolve_stochastic_tray_on_board(
        &statics, &st, &shoot_action("bh"), &board, seams, &mut GodotRng::new(0), &mut Tray::seeded(27),
    )
    .expect("tray volley resolves");
    assert_eq!(save_target(&far_shot), 4, "tray: no bonus against another target");
    let after_far = resolve_on_board(&statics, &st, &shoot_action("bh"), &board, seams).expect("expected volley resolves");
    let lost_far = wounds_lost(&st, &after_far, 3);
    assert!((lost_far - 30.0).abs() < 1e-9, "not closest: 72 attacks at 2+, save 4+ -> 30 expected wounds (got {lost_far})");
}
