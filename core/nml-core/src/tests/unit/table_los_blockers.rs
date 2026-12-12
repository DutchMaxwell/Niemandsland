//! The `los_blockers` door's leg (`sight::blocker_units` / `sight::sight_excluded`, extracted out of
//! `blockers_of_at`): the door's answer against the internal value on a small board — a host with two joined
//! heroes, a bystander, a flying bystander and a unit in Ambush reserve.
use super::*;
use crate::acts::EPOCH_66_DISTANCE_TRUTH;
use crate::io;
use crate::sight::{blocker_units, blockers_of, sight_excluded};
use crate::state::{ProfileCache, State};

const PROFILE: &str = r#"{"unit_id":"__K__","name":"__K__","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"human_defense_force","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}"#;

const KEYS: [&str; 6] = ["host", "hero1", "hero2", "other", "sky", "sleep"];

fn header() -> String {
    let profiles = KEYS.iter()
        .map(|k| format!(r#""{k}":{}"#, PROFILE.replace("__K__", k)))
        .collect::<Vec<_>>()
        .join(",");
    format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{profiles}}}}}}"#)
}

fn unit(player: i64, x: f64, z: f64, aircraft: bool, dormant: bool, attached: &[&str], attached_to: &str) -> String {
    let heroes = attached.iter().map(|a| format!(r#""{a}""#)).collect::<Vec<_>>().join(",");
    format!(r#"{{"player":{player},"alive":1,"wounds":[1],"radii":[0.016],"positions":[[{x},0.0,{z}]],"in_cover":false,"shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,"aircraft":{aircraft},"dormant":{dormant},"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":0.0,"mods":{{}},"mods_base":{{}},"bands":{{"advance":6.0,"rush":12.0}},"attached":[{heroes}],"attached_to":"{attached_to}"}}"#)
}

fn board() -> State {
    let units = [
        ("host", unit(1, 0.0, 0.0, false, false, &["hero1", "hero2"], "")),
        ("hero1", unit(1, 0.05, 0.05, false, false, &[], "host")),
        ("hero2", unit(1, 0.06, 0.05, false, false, &[], "host")),
        ("other", unit(2, 1.0, 0.0, false, false, &[], "")),
        ("sky", unit(2, 2.0, 0.0, true, false, &[], "")),
        ("sleep", unit(2, 3.0, 0.0, false, true, &[], "")),
    ];
    let plain = format!(r#"{{"round":1,"rounds_total":3,"scoring":"end","objectives":[],"units":{{{}}}}}"#,
        units.iter().map(|(k, u)| format!(r#""{k}":{u}"#)).collect::<Vec<_>>().join(","));
    let mut cache = ProfileCache::new(read_act_header(&header()).expect("header").profiles);
    io::state_from_json(&plain, &mut cache, &mut None).expect("state")
}

/// The door's answer (`blocker_units`, what `NmlCore.los_blockers` returns) against the internal value
/// (`blockers_of`'s own unit sequence) on the small board, in three orientations, plus what the walk excludes.
#[test]
fn the_door_matches_blockers_of_on_a_small_board() {
    let st = board();
    let ix = |k: &str| (0..st.units()).find(|&i| st.key(i) == k).unwrap_or_else(|| panic!("no unit {k}"));
    let epoch = CURRENT_RULES_EPOCH;
    let (host, hero1, hero2, other, sky, sleep) = (ix("host"), ix("hero1"), ix("hero2"), ix("other"), ix("sky"), ix("sleep"));
    for &(a, b) in &[(host, other), (sky, host), (hero1, other)] {
        let seen: Vec<usize> = blockers_of(&st, a, b, epoch).iter().fold(Vec::new(), |mut v, bl| {
            if v.last() != Some(&bl.unit) {
                v.push(bl.unit);
            }
            v
        });
        assert_eq!(seen, blocker_units(&st.attached, &st.attached_to, &st.dormant, &[a, b], epoch));
        for bl in blockers_of(&st, a, b, epoch) {
            assert_eq!(bl.aircraft, st.aircraft[bl.unit]);
        }
    }
    // Between host and other only the flying bystander blocks: both endpoint chains are see-through (p.5, D10)
    // and the reserve unit is off-table (findings 3/4); its cylinder keeps the Aircraft flag (p.13).
    let bu = blocker_units(&st.attached, &st.attached_to, &st.dormant, &[host, other], epoch);
    assert_eq!(bu, vec![sky]);
    assert!(!bu.contains(&sleep), "the reserve unit blocks nothing");
    assert!(st.aircraft[sky]);
    // A joined-hero endpoint pulls its host and siblings out of the board from EPOCH_66_DISTANCE_TRUTH on (D10)...
    let ex = sight_excluded(&st.attached, &st.attached_to, &[hero1], epoch);
    assert!(ex.contains(&hero1) && ex.contains(&host) && ex.contains(&hero2));
    // ...and not below it: the gate reads the epoch it is given.
    let young = EPOCH_66_DISTANCE_TRUTH.saturating_sub(1);
    let ex0 = sight_excluded(&st.attached, &st.attached_to, &[hero1], young);
    assert!(ex0.contains(&hero1) && !ex0.contains(&host) && !ex0.contains(&hero2));
}
