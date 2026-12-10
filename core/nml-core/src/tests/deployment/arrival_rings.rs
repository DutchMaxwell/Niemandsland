//! D7 (M4) — `arrival_rings`, the three rings an Ambush arrival measures. Book text: GF Advanced Rulebook v3.6 p.13
//! (Ambush): "may be deployed anywhere over 9" away from enemy units". Army books 3.6: Infiltrate "may be deployed
//! anywhere over 3" away from enemy units"; Surprise Attack "Counts as having Infiltrate"; Repel Ambushers "Enemy units
//! using Ambush must be set up over 12" away from this model's unit"; Ambush Beacon "Friendly units using Ambush may
//! ignore distance restrictions from enemies if they are deployed within 6" of this model".

use crate::acts::CURRENT_RULES_EPOCH;
use crate::deployment::{arrival_rings, ArrivalRings, AMBUSH_MIN_ENEMY_DIST_M};
use crate::rules::Registries;
use crate::state::Profile;
use crate::IN2M;

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn profile(system: &str, faction: &str, rules: &[&str], grants: &[&str]) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": system, "faction_folder": faction,
        "special_rules": rules, "item_grants": grants}))
    .unwrap()
}

fn rings(system: &str, faction: &str, rules: &[&str], grants: &[&str]) -> ArrivalRings {
    arrival_rings(&mut Registries::new(&repo_root()), &profile(system, faction, rules, grants), CURRENT_RULES_EPOCH)
}

#[test]
fn a_plain_ambusher_keeps_nine_inches_and_projects_nothing() {
    let want = ArrivalRings { ring_m: AMBUSH_MIN_ENEMY_DIST_M, repel_m: 0.0, beacon_m: 0.0 };
    assert_eq!(rings("gf", "dark_brothers", &["Ambush"], &[]), want);
    assert_eq!(rings("aof", "beastmen", &["Ambush(1)"], &[]), want);
    assert_eq!(rings("gf", "dark_brothers", &["Scout"], &[]), want, "not an arriver: the plain ring, nothing projected");
    assert_eq!(AMBUSH_MIN_ENEMY_DIST_M, 9.0 * IN2M);
}

#[test]
fn an_infiltrator_keeps_its_registry_ring() {
    assert_eq!(rings("gf", "alien_hives", &["Infiltrate"], &[]).ring_m, 3.0 * IN2M);
    assert_eq!(rings("aof", "goblins", &["Infiltrate"], &[]).ring_m, 3.0 * IN2M);
    // Surprise Attack "Counts as having Infiltrate"; Regiments' entry carries its own 1".
    assert_eq!(rings("aofr", "goblins", &["Surprise Attack"], &[]).ring_m, 1.0 * IN2M);
    assert_eq!(rings("gf", "elven_jesters", &["Infiltrating Precision Strike"], &[]).ring_m, 3.0 * IN2M);
}

/// Lead ruling (D7 aliases): the ring reads the registry's alias set, the table's one source. An alias held only as an
/// item grant counts (Surprise Attack, Infiltrating Precision Strike, Skirmish's Infiltrate Aura), and with no carried
/// `min_enemy_dist_in` the fallback is the table's own 0.0762 / 0.0254 expression, one ulp off a bare 3.0.
#[test]
fn the_infiltrate_alias_set_is_the_registrys() {
    use crate::unit::INFILTRATE_MIN_ENEMY_DIST_IN;
    assert_eq!(rings("gf", "alien_hives", &[], &["Surprise Attack"]).ring_m, INFILTRATE_MIN_ENEMY_DIST_IN * IN2M);
    assert_eq!(rings("aofr", "goblins", &[], &["Surprise Attack"]).ring_m, 1.0 * IN2M);
    assert_eq!(rings("gf", "elven_jesters", &[], &["Infiltrating Precision Strike"]).ring_m, 3.0 * IN2M);
    assert_eq!(rings("gff", "dwarf_guilds", &["Infiltrate Aura"], &[]).ring_m, 3.0 * IN2M);
    assert_eq!(rings("gff", "dwarf_guilds", &[], &["Infiltrate Aura"]).ring_m, 3.0 * IN2M);
    assert_ne!(INFILTRATE_MIN_ENEMY_DIST_IN * IN2M, 3.0 * IN2M, "the fallback is measurably not a bare 3.0");
    assert_eq!(rings("gf", "alien_hives", &["Surprise Attack"], &[]).ring_m, INFILTRATE_MIN_ENEMY_DIST_IN * IN2M);
}

#[test]
fn repel_ambushers_projects_twelve_inches_where_the_book_fields_it() {
    let r = rings("gf", "robot_legions", &["Repel Ambushers"], &[]);
    assert_eq!((r.ring_m, r.repel_m), (AMBUSH_MIN_ENEMY_DIST_M, 12.0 * IN2M));
    assert_eq!(rings("aof", "ratmen", &["Repel Ambushers"], &[]).repel_m, 12.0 * IN2M);
    // AoF Dwarves field no Repel Ambushers entry (and the aof map no common one): the unit projects nothing.
    assert_eq!(rings("aof", "dwarves", &["Repel Ambushers"], &[]).repel_m, 0.0);
}

#[test]
fn an_ambush_beacon_projects_six_inches_own_or_granted() {
    assert_eq!(rings("gf", "dao_union", &["Ambush Beacon"], &[]).beacon_m, 6.0 * IN2M);
    assert_eq!(rings("gf", "dao_union", &[], &["Ambush Beacon"]).beacon_m, 6.0 * IN2M);
    assert_eq!(rings("gf", "dao_union", &["Ambush"], &[]).beacon_m, 0.0);
}

#[test]
fn the_breach_names_the_ring_the_arrival_falls_shortest_of() {
    use crate::deployment::{arrival_breach, ArrivalBreach};
    // Infiltrate: over 3" — standing 5" from a plain enemy is no breach (the false warning of the old 9" reading).
    assert_eq!(arrival_breach(3.0, &[(5.0, 0.0)]), None);
    // Repel Ambushers: 10" from its unit breaches its 12", even for a plain 9" arriver.
    assert_eq!(arrival_breach(9.0, &[(10.0, 12.0)]), Some(ArrivalBreach { gap_in: 10.0, ring_in: 12.0, repel: true }));
    // Two breaches: the deeper shortfall wins (8" short of 12" beats 1" short of 9").
    assert_eq!(arrival_breach(9.0, &[(8.0, 0.0), (4.0, 12.0)]), Some(ArrivalBreach { gap_in: 4.0, ring_in: 12.0, repel: true }));
    // A tie keeps the first; no pair in reach (infinite gap) is no breach.
    assert_eq!(arrival_breach(9.0, &[(7.0, 0.0), (7.0, 0.0)]), Some(ArrivalBreach { gap_in: 7.0, ring_in: 9.0, repel: false }));
    assert_eq!(arrival_breach(9.0, &[(f64::INFINITY, 12.0)]), None);
    assert_eq!(arrival_breach(9.0, &[]), None);
}

#[test]
fn a_model_within_six_inches_of_a_beacon_covers_the_unit() {
    use crate::deployment::{beacon_reads, ArrivalBeacon, BEACON_EPS_M};
    let six = 6.0 * IN2M;
    let beacons = [ArrivalBeacon { pos: (0.0, 0.0), radius_m: six }, ArrivalBeacon { pos: (1.0, 0.0), radius_m: six }];
    // One model inside the first circle (with the 0.5 mm ruler slack) covers the unit; the nearest read is the closer.
    let (cover, near) = beacon_reads(&[(0.5, 0.0), (six + BEACON_EPS_M * 0.5, 0.0)], &beacons);
    let cover = cover.expect("covered");
    assert_eq!((cover.beacon, cover.covered), (0, true));
    assert_eq!(near.expect("nearest").beacon, 0);
    // Out of reach: no cover, the nearest beacon is still named with its distance.
    let (cover, near) = beacon_reads(&[(0.5, 0.0)], &beacons[..1]);
    assert_eq!(cover, None);
    let near = near.expect("nearest");
    assert!(!near.covered && (near.dist_in - 0.5 / IN2M).abs() < 1e-4, "{near:?}");
    assert_eq!(beacon_reads(&[(0.0, 0.0)], &[]), (None, None));
}

/// EPOCH 132 (lead ruling, gf Infiltrate Aura): GF Dwarf Guilds 3.5.3 army book, Infiltrate Aura "This model and its unit
/// get Infiltrate"; Infiltrate "may be deployed anywhere over 3" away from enemy units". The gf map fields the aura as an
/// Aura Channel granting Infiltrate: from 132 the own ring reads that grant (own, item-granted or a joined hero's), 3".
#[test]
fn a_gf_infiltrate_aura_carrier_keeps_three_inches_from_epoch_132() {
    use crate::acts::{EPOCH_131_REGIMENT_BACK_ROW as BELOW, EPOCH_132_INFILTRATE_AURA_RING as AURA};
    let at = |rules: &[&str], grants: &[&str], hero: &[&str], epoch: u32| {
        let mut p = profile("gf", "dwarf_guilds", rules, grants);
        if !hero.is_empty() {
            p.attached_hero_rules = vec![hero.iter().map(|r| r.to_string()).collect()];
        }
        arrival_rings(&mut Registries::new(&repo_root()), &p, epoch)
    };
    for (rules, grants, hero) in [(&["Infiltrate Aura"][..], &[][..], &[][..]), (&[], &["Infiltrate Aura"], &[]),
        (&["Ambush"], &[], &["Infiltrate Aura"])]
    {
        assert_eq!(at(rules, grants, hero, AURA).ring_m, 3.0 * IN2M, "{rules:?} {grants:?} {hero:?}: Infiltrate's 3\"");
        assert_eq!(at(rules, grants, hero, BELOW).ring_m, AMBUSH_MIN_ENEMY_DIST_M, "below 132 the plain 9\" replays");
    }
    // The aura moves the own ring only: no Repel Ambushers, no beacon; an Ambush Aura keeps Ambush's 9".
    assert_eq!(at(&["Infiltrate Aura"], &[], &[], AURA), ArrivalRings { ring_m: 3.0 * IN2M, repel_m: 0.0, beacon_m: 0.0 });
    let ambush_aura = arrival_rings(&mut Registries::new(&repo_root()), &profile("gf", "robot_legions", &["Ambush Aura"], &[]), AURA);
    assert_eq!(ambush_aura.ring_m, AMBUSH_MIN_ENEMY_DIST_M);
    // A carrier the import already handed Infiltrate reads the same 3" on both legs.
    assert_eq!(at(&["Infiltrate Aura", "Infiltrate"], &[], &[], BELOW).ring_m, 3.0 * IN2M);
    assert_eq!(rings("gf", "dwarf_guilds", &["Infiltrate Aura"], &[]).ring_m, 3.0 * IN2M, "the live epoch is 132 or later");
}
