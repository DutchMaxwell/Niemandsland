//! Army books 3.6.1. A joined Hero and its host can have different closest enemies before the charge.
use super::lent_rules::table;
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

/// The Hero alone attacks. The target is to the right, a second enemy to the left.
/// Both chargers finish next to the target, so measuring after the move would always give the bonus.
fn charge(book: (&str, &str), rule: &str, hero_right: bool, epoch: u32) -> (Vec<UnitStatic>, State, Seams) {
    let (mut units, mut st) = table(book, &[], &["Hero", rule], epoch);
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    let x = if hero_right { 1.0 } else { -1.0 };
    st.positions = [-x, x, 6.0, -6.0].map(|x| vec![at(x, 0.0)]).to_vec();
    st.bands = vec![crate::state::Bands { advance: 6.0, rush: 12.0, charge: None }; 4];
    st.round = 1;
    st.wound_frac.fill(0.0);
    st.wounds[2] = vec![12];
    for (i, unit) in units.iter_mut().take(4).enumerate() {
        unit.model_count = 1;
        unit.wounds_max = st.wounds[i].clone();
        if i == 1 {
            unit.melee[0].attacks = 1;
            unit.melee[0].count = 1;
            unit.melee[0].ap = 0;
        } else {
            unit.melee.clear();
        }
    }
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() };
    (units, st, seams)
}

fn wounds(book: (&str, &str), rule: &str, hero_right: bool, epoch: u32, aircraft: bool) -> i64 {
    let (units, mut st, seams) = charge(book, rule, hero_right, epoch);
    st.aircraft[3] = aircraft;
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    let nearest = aircraft || (hero_right == (epoch >= NEW));
    let saves = match rule {
        "Havocbound" => vec![4],
        "Devout" | "Ferocious" | "Lucky" if nearest => vec![1, 1],
        _ => vec![1],
    };
    let mut tray = Tray::supplied(vec![vec![6], saves]);
    tray.place(vec![at(4.0, 0.0), at(4.0, 2.0)], vec![]);
    let (after, shot) = resolve_stochastic_tray_on_board(&units, &st, &vr_charge(), &Terrain::default(), seams,
        &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    assert!(shot.rolls.iter().any(|r| r.owner == "ah" && r.faces == [6]), "{:?}", shot.log);
    assert_eq!(tray.feed().unwrap().mismatch, None, "{rule} {epoch} {:?}", shot.log);
    12 - after.wounds[2][0]
}

fn check(book: (&str, &str), rule: &str) {
    let hits = |epoch| [true, false].map(|right| wounds(book, rule, right, epoch, false));
    let base = i64::from(rule != "Havocbound");
    assert_eq!(hits(OLD), [base, base + 1]);
    assert_eq!(hits(NEW), [base + 1, base]);
}

#[test]
fn closer_aircraft_is_not_a_valid_charge_target() {
    assert_eq!(wounds(("aof", "orcs"), "Ferocious", false, NEW, true), 2);
}

#[test]
fn orc_leaders_ferocious_depends_on_his_own_nearest_enemy_not_the_bone_shooters() {
    check(("aof", "orcs"), "Ferocious");
}

#[test]
fn devout_on_a_joined_hero() {
    check(("gf", "blessed_sisters"), "Devout");
}

#[test]
fn lucky_on_a_joined_hero() {
    check(("aof", "halflings"), "Lucky");
}

#[test]
fn destroyer_on_a_joined_hero() {
    check(("aof", "ogres"), "Destroyer");
}

#[test]
fn warbound_on_a_joined_hero() {
    check(("gf", "war_disciples"), "Warbound");
}

#[test]
fn infected_on_a_joined_hero() {
    check(("gf", "infected_colonies"), "Infected");
}

#[test]
fn havocbound_on_a_joined_hero() {
    check(("gf", "havoc_brothers"), "Havocbound");
}

fn prices(book: (&str, &str), rule: &str, epoch: u32) -> [f64; 2] {
    [true, false].map(|right| {
        let (units, st, seams) = charge(book, rule, right, epoch);
        let action = Action { dest: Some([if right { 2.0 } else { 4.0 } * IN2M, 0.0, 0.0]), ..vr_charge() };
        resolve(&units, &st, &action, None, seams, None).unwrap().wound_frac[2]
    })
}

#[test]
fn the_charge_estimate_prices_the_heros_havocbound() {
    let price = |epoch| prices(("gf", "havoc_brothers"), "Havocbound", epoch);
    let [old_near, old_far] = price(OLD);
    assert!(old_near < old_far);
    let [near, far] = price(NEW);
    assert_eq!([near, far], [old_far, old_near]);
}

#[test]
fn the_charge_estimate_prices_surge_for_the_nearest_enemy_inside_six_inches() {
    let price = |epoch| prices(("aof", "orcs"), "Ferocious", epoch);
    assert_eq!(price(OLD), [0.25, 0.25]);
    let [near, far] = price(NEW);
    assert_eq!(far, 0.25);
    assert!((near - 1.0 / 3.0).abs() < 1e-9, "{near}");
}

#[test]
fn the_charge_estimate_prices_shred_for_the_nearest_enemy_inside_six_inches() {
    let price = |epoch| prices(("aof", "ogres"), "Destroyer", epoch);
    assert_eq!(price(OLD), [0.25, 0.25]);
    let [near, far] = price(NEW);
    assert_eq!(far, 0.25);
    assert!((near - 1.0 / 3.0).abs() < 1e-9, "{near}");
}

#[test]
fn two_ferocious_fighters_price_one_bonus_and_one_impact_pool() {
    for right in [true, false] {
        let (mut units, st, seams) = charge(("aof", "orcs"), "Ferocious", right, NEW);
        units[0].melee = units[1].melee.clone();
        let action = Action { dest: Some([if right { 2.0 } else { 4.0 } * IN2M, 0.0, 0.0]), ..vr_charge() };
        let price = |units: &[UnitStatic]| {
            let after = resolve(units, &st, &action, None, seams, None).unwrap();
            (12 - after.wounds[2][0]) as f64 + after.wound_frac[2]
        };
        let normal = price(&units);
        assert!((normal - (0.25 + 1.0 / 3.0)).abs() < 1e-9, "{normal}");
        units[0].ctx.impact = 1;
        let impact = price(&units) - normal;
        assert!((impact - 5.0 / 12.0).abs() < 1e-9, "{impact}");
    }
}

#[test]
fn regiments_keeps_the_host_measurement_and_distance_estimate() {
    let (mut units, st, seams) = charge(("aof", "orcs"), "Ferocious", true, NEW);
    units[0].system = crate::regiment::REGIMENTS;
    let closest = ChargeClosest::measure(&units, &st, 0, 2, seams, Cover::Recorded(None));
    assert!(!closest.for_member(1));
    let action = Action { dest: Some([2.0 * IN2M, 0.0, 0.0]), ..vr_charge() };
    assert_eq!(resolve(&units, &st, &action, None, seams, None).unwrap().wound_frac[2], 0.25);
}

#[test]
fn the_hero_measures_to_enemies_within_the_faster_units_reach() {
    let (units, mut st, seams) = charge(("aof", "orcs"), "Ferocious", false, NEW);
    st.bands[0].rush = 16.0;
    st.positions[2][0][0] = 17.0 * IN2M;
    st.positions[3][0][0] = -16.0 * IN2M;
    assert!(crate::sim::valid_charge_target(&st, &units, None, 0, 3));
    assert!(!crate::sim::valid_charge_target(&st, &units, None, 1, 3));
    let closest = ChargeClosest::measure(&units, &st, 0, 2, seams, Cover::Recorded(None));
    assert!(closest.for_member(0));
    assert!(!closest.for_member(1));
}

#[test]
fn a_flying_hero_cannot_count_an_enemy_behind_a_wall_the_unit_cannot_cross() {
    let (units, mut st, seams) = charge(("aof", "orcs"), "Ferocious", false, NEW);
    let mut list = st.profiles.list.clone();
    list[st.roster.profile[1]].special_rules.push("Flying".into());
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: st.profiles.index.clone() });
    let board = Terrain::build(&crate::terrain::PlainTerrain {
        walls: vec![[[-3.5 * IN2M, -24.0 * IN2M], [-3.5 * IN2M, 24.0 * IN2M]]],
        cell_params: crate::terrain::CellParams {
            table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    let valid = |i, e| crate::sim::valid_charge_target_on(&st, Some(&board), &units, i, e, seams);
    assert!(valid(0, 2));
    assert!(!valid(0, 3));
    assert!(valid(1, 3));
    let closest = ChargeClosest::measure(&units, &st, 0, 2, seams, Cover::Board(&board));
    assert!(closest.for_member(1));
}
