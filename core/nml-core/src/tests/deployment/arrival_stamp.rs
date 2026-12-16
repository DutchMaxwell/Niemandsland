//! `arrival_stamp`: the round a Spawn / Split unit counts as having arrived, the SAME
//! `ambush_arrived_round` stamp `arrive_unit` writes and `score::can_hold_marker` reads. Rules 3.6
//! (row UX-16): such a unit can neither seize nor contest an objective in the round it appears; rules
//! 3.5 below `EPOCH_73_V36` kept no stamp. The table decided this in
//! `main._solo_stamp_rule_unit_arrival` (origin in spawn/split, from `EPOCH_73_V36`); the door answers
//! it now and the table only writes the answer.

use super::*;
use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::deployment::{arrival_stamp, arrive_unit, withdraw_as_destroyed};
use crate::score::can_hold_marker;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "p1_0_a":{"unit_id":"p1_0_a","name":"A","quality":4,"defense":3,"tough":2,
    "wounds_max":[2,2,2],"model_count":3,"caster_value":0,"base_radius":0.02,
    "game_system":"gf","faction_folder":"ratmen_clans",
    "special_rules":["Spawn(Rat Swarm [2])"],"item_grants":[],"attached_hero_rules":[],
    "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;

const PLAIN: &str = r#"{"round":1,"rounds_total":4,"scoring":"end","units":{
  "p1_0_a":{"player":1,"alive":1,"wounds":[1],"radii":[0.02],
    "positions":[[0.0,0.0,0.0]],"in_cover":false,"shaken":false,"fatigued":false,
    "activated":false,"casts":0,"morale_bonus":0,"aircraft":false,"dormant":false,
    "ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":0.0,
    "mods":{},"mods_base":{},"bands":{"advance":6.0,"rush":12.0},"ledger":{}}}}"#;

fn line(epoch: u32) -> (State, Vec<UnitStatic>) {
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let mut roster = None;
    let st = io::state_from_json(PLAIN, &mut cache, &mut roster).expect("state");
    let statics = statics_of(&st, epoch);
    (st, statics)
}

/// The stamp a rule-created unit carries is the internal one: `arrive_unit` writes `round_no` into
/// `ambush_arrived_round`, the door answers that same round for a Spawn / Split origin, and
/// `can_hold_marker` drops the unit on exactly that round.
#[test]
fn the_door_answers_the_stamp_the_core_writes() {
    let (mut st, statics) = line(EPOCH_73_V36);
    let i = idx(&st, "p1_0_a");
    withdraw_as_destroyed(&mut st, i, 1);
    let pi = st.roster.profile[i];
    arrive_unit(&mut st, i, (0.0, -0.5), 2, &statics[pi], &[], EPOCH_73_V36);
    assert_eq!(st.ambush_arrived_round[i], 2, "the internal arrival stamp");
    assert_eq!(arrival_stamp("spawn", 2, EPOCH_73_V36), st.ambush_arrived_round[i],
        "the door answers the stamp the core wrote");
    assert_eq!(arrival_stamp("split", 2, EPOCH_73_V36), st.ambush_arrived_round[i],
        "a Split unit carries the same stamp");
    assert!(!can_hold_marker(&st, i, 2), "no seizing or contesting on the arrival round");
    assert!(can_hold_marker(&st, i, 3), "from the next round on it holds like any unit");
}

/// Both epoch legs pinned: rules 3.5 (72) kept no stamp, rules 3.6 (73) does; an origin that is no
/// rule-unit arrival never stamps.
#[test]
fn the_epoch_gate_and_the_origins_are_pinned() {
    assert_eq!(arrival_stamp("spawn", 2, EPOCH_72_PLAYTEST_RULES), -1, "no stamp below 3.6");
    assert_eq!(arrival_stamp("split", 2, EPOCH_72_PLAYTEST_RULES), -1, "no stamp below 3.6");
    assert_eq!(arrival_stamp("spawn", 2, EPOCH_73_V36), 2, "3.6 stamps the origin round");
    assert_eq!(arrival_stamp("split", 2, EPOCH_73_V36), 2, "3.6 stamps the origin round");
    assert_eq!(arrival_stamp("reinforcement", 2, EPOCH_73_V36), -1, "Reinforcement is no rule-unit arrival");
    assert_eq!(arrival_stamp("import", 2, EPOCH_73_V36), -1, "an import is no rule-unit arrival");
    assert_eq!(arrival_stamp("spawn", -1, EPOCH_73_V36), -1, "no origin round, no stamp");
}

#[test]
fn creation_needs_a_full_accepted_placement_at_the_rules_anchor() {
    use crate::deployment::rule_unit_creation;
    let check = |origin, alive, size, accepted, placed| {
        rule_unit_creation(origin, alive, size, accepted, placed, 3, EPOCH_73_V36)
    };
    assert!(check("spawn", true, 0, true, 3).is_none()); // no profile
    assert!(check("spawn", true, 3, false, 3).is_none()); // declined
    assert!(check("spawn", true, 3, true, 0).is_none()); // blocked or ghost cancelled
    assert!(check("spawn", true, 3, true, 2).is_none()); // incomplete formation
    assert!(check("spawn", false, 3, true, 3).is_none());
    assert!(check("split", true, 3, true, 3).is_none());
    assert!(check("other", false, 3, true, 3).is_none());
    for (origin, alive) in [("spawn", true), ("split", false)] {
        let unit = check(origin, alive, 3, true, 3).unwrap();
        assert_eq!((unit.origin, unit.round, unit.arrived, unit.activated), (origin, 3, 3, false));
        let old = rule_unit_creation(origin, alive, 3, true, 3, 3, EPOCH_72_PLAYTEST_RULES).unwrap();
        assert_eq!(old.arrived, -1);
    }
}
