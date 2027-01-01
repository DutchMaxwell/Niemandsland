//! R0 — mission.rs pinned: one test per scoring/vp_flavour arm, hand-computed
//! VP; plus playout_seize (unopposed presence) and can_hold_marker (its three
//! round-end exclusions). No production line touched.
use nml_core::{
    apply_carry_step, apply_marker_move, can_hold_marker, marker_walks, vip_walk_z, drop_carried, mission_winner, plain_of, playout_seize,
    read_act_header, sabotage_winner, score, state_from_json, vp_score_end, vp_score_round, Marker,
    ProfileCache,
};
use serde_json::{json, Map};

fn mk(owned_by: i64, destroyed: bool, destroyed_seq: i64) -> Marker {
    Marker { owned_by, destroyed, destroyed_seq, ..Default::default() }
}

#[test]
fn round_vp_flavours_pitched_battle_and_domination() {
    let (mut vp, mut memo) = ([0i64, 0], Map::new());
    vp_score_round(&[1, 1, 2], &mut vp, &json!({}), &mut memo, &[], 1, 0);
    assert_eq!(vp, [2, 1], "1 VP/controlled marker, this round");
    vp_score_end(&[1, 1, 2], &mut vp, &json!({}), 0);
    assert_eq!(vp, [3, 1], "pitched_battle: majority bonus deferred to game end");
    let (mut vp2, mut memo2) = ([0i64, 0], Map::new());
    vp_score_round(&[1, 1, 2], &mut vp2, &json!({"majority": "round"}), &mut memo2, &[], 1, 0);
    assert_eq!(vp2, [3, 1], "domination: majority bonus paid every round");
}

#[test]
fn mosh_pit_pays_the_first_seizer_once() {
    let (mut vp, mut memo) = ([0i64, 0], Map::new());
    let f = json!({"first_seize": true});
    vp_score_round(&[2], &mut vp, &f, &mut memo, &[], 1, 0);
    assert_eq!(vp, [0, 2], "marker VP + the bounty");
    vp_score_round(&[1], &mut vp, &f, &mut memo, &[], 2, 0);
    assert_eq!(vp, [1, 2], "already claimed: round 2 pays only the marker");
}

#[test]
fn demolition_pays_a_standing_marker_then_the_revenge_vp() {
    let (mut vp, mut memo) = ([0i64, 0], Map::new());
    let f = json!({"mode": "demolition"});
    vp_score_round(&[], &mut vp, &f, &mut memo, &[mk(1, false, 0), mk(2, true, 2)], 1, 0);
    assert_eq!(vp, [1, 0], "p1's marker stands; p2's fell but p1's is still up");
    let mut vp2 = [0i64, 0];
    vp_score_round(&[], &mut vp2, &f, &mut memo, &[mk(1, true, 2), mk(2, true, 1)], 1, 0);
    assert_eq!(vp2, [0, 1], "p2's marker fell FIRST: p2 collects revenge");
}

#[test]
fn progressive_missions_361_pay_the_round_number() {
    let f = json!({"majority": "end"});
    let (mut vp, mut memo) = ([0i64, 0], Map::new());
    vp_score_round(&[1, 1, 2], &mut vp, &f, &mut memo, &[], 2, 269);
    assert_eq!(vp, [4, 2], "Pitched Battle: 2 VP per marker in round 2, no majority");
    vp_score_round(&[1, 2], &mut vp, &f, &mut memo, &[], 3, 269);
    assert_eq!(vp, [7, 5], "round 3: one marker each pays 3");
    vp_score_end(&[1, 1, 2], &mut vp, &f, 269);
    assert_eq!(vp, [7, 5], "no end majority from 269");
    let g = json!({"majority": "round"});
    let (mut vpd, mut memo_d) = ([0i64, 0], Map::new());
    vp_score_round(&[1, 1, 2], &mut vpd, &g, &mut memo_d, &[], 2, 269);
    assert_eq!(vpd, [4, 2], "Domination: same count, no majority bonus");
    let (mut vpo, mut memo_o) = ([0i64, 0], Map::new());
    vp_score_round(&[1, 1, 2], &mut vpo, &f, &mut memo_o, &[], 2, 268);
    assert_eq!(vpo, [2, 1], "below 269 the old count stays");
}

#[test]
fn mosh_pit_361_first_seize_is_worth_the_round_number() {
    let f = json!({"majority": "none", "first_seize": true});
    let (mut vp, mut memo) = ([0i64, 0], Map::new());
    vp_score_round(&[2], &mut vp, &f, &mut memo, &[], 3, 269);
    assert_eq!(vp, [0, 6], "round 3: 3 for the marker + 3 for the first seize");
    vp_score_round(&[1], &mut vp, &f, &mut memo, &[], 4, 269);
    assert_eq!(vp, [4, 6], "round 4: 4 for the marker, no second bounty");
    assert_eq!(memo["first_seizer"], 2);
}

#[test]
fn demolition_361_pays_x_while_standing_and_x_for_the_destroy() {
    let f = json!({"mode": "demolition", "majority": "none"});
    let (mut vp, mut memo) = ([0i64, 0], Map::new());
    vp_score_round(&[], &mut vp, &f, &mut memo, &[mk(1, false, 0), mk(2, false, 0)], 1, 269);
    assert_eq!(vp, [1, 1], "round 1: both stand, 1 each");
    vp_score_round(&[], &mut vp, &f, &mut memo, &[mk(1, false, 0), mk(2, true, 1)], 2, 269);
    assert_eq!(vp, [5, 1], "round 2: P1 stands (2) and destroyed P2's marker (2)");
    vp_score_round(&[], &mut vp, &f, &mut memo, &[mk(1, false, 0), mk(2, true, 1)], 3, 269);
    assert_eq!(vp, [8, 1], "round 3: P1's standing marker pays 3, no second destroy bonus");
    let (mut vpb, mut memo_b) = ([0i64, 0], Map::new());
    vp_score_round(&[], &mut vpb, &f, &mut memo_b, &[mk(1, true, 2), mk(2, true, 1)], 2, 269);
    assert_eq!(vpb, [2, 2], "both fell in round 2: each side gets its destroy bonus, no revenge");
    vp_score_round(&[], &mut vpb, &f, &mut memo_b, &[mk(1, true, 2), mk(2, true, 1)], 3, 269);
    assert_eq!(vpb, [2, 2], "round 3: nothing after both are gone");
}

#[test]
fn sabotage_and_mission_winner_delegates() {
    assert_eq!(sabotage_winner(&[mk(1, false, 0), mk(2, true, 1)]), "p1");
    assert_eq!(sabotage_winner(&[mk(1, true, 1), mk(2, false, 0)]), "p2");
    assert_eq!(sabotage_winner(&[mk(1, false, 0), mk(2, false, 0)]), "draw");
    assert_eq!(sabotage_winner(&[mk(1, true, 1), mk(2, true, 2)]), "draw");
    let m = [mk(1, false, 0), mk(2, true, 1)];
    assert_eq!(mission_winner("sabotage", &[], [0, 0], &m, 0, 0), "p1");
    assert_eq!(mission_winner("round_vp", &[], [5, 3], &[], 0, 0), "p1");
    assert_eq!(mission_winner("round_vp", &[], [3, 3], &[], 0, 0), "draw");
}

#[test]
fn mission_winner_end_by_marker_count_or_by_survivors() {
    assert_eq!(mission_winner("end", &[1, 1, 2], [0, 0], &[], 0, 0), "p1");
    assert_eq!(mission_winner("end", &[1, 2], [0, 0], &[], 0, 0), "draw");
    assert_eq!(mission_winner("end", &[], [0, 0], &[], 3, 1), "p1", "no markers: survivors");
}

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{"p1_0_a":{"unit_id":"p1_0_a","name":"A"},"p2_0_a":{"unit_id":"p2_0_a","name":"B"},"p1_1_b":{"unit_id":"p1_1_b","name":"C"},"p1_2_c":{"unit_id":"p1_2_c","name":"D"},"p1_3_d":{"unit_id":"p1_3_d","name":"E"}}}"#;

#[test]
fn playout_seize_unopposed_presence_claims_the_marker() {
    const PLAIN: &str = r#"{"round":1,"rounds_total":4,"scoring":"end","objectives":[{"pos":[0,0,0],"owner":0}],"units":{"p1_0_a":{"player":1,"alive":1,"positions":[[0.03,0,0]],"radii":[0.02]},"p2_0_a":{"player":2,"alive":1,"positions":[[3,0,0]],"radii":[0.02]}}}"#;
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let mut roster = None;
    let mut st = state_from_json(PLAIN, &mut cache, &mut roster).expect("state");
    let mut owners = vec![0i64];
    playout_seize(&mut st, &mut owners);
    assert_eq!(owners[0], 1, "only p1 is inside the 3\" ring");
    assert_eq!(st.objectives[0].owner, 1);
}

#[test]
fn can_hold_marker_excludes_shaken_aircraft_and_arrived_this_round() {
    const PLAIN: &str = r#"{"round":2,"rounds_total":4,"scoring":"end","units":{"p1_0_a":{"player":1,"alive":1},"p1_1_b":{"player":1,"alive":1,"shaken":true},"p1_2_c":{"player":1,"alive":1,"aircraft":true},"p1_3_d":{"player":1,"alive":1,"ambush_arrived_round":2}}}"#;
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let mut roster = None;
    let st = state_from_json(PLAIN, &mut cache, &mut roster).expect("state");
    assert!(can_hold_marker(&st, 0, 2));
    assert!(!can_hold_marker(&st, 1, 2), "shaken");
    assert!(!can_hold_marker(&st, 2, 2), "aircraft");
    assert!(!can_hold_marker(&st, 3, 2), "arrived this round");
}

fn carry_state() -> nml_core::State {
    const PLAIN: &str = r#"{"round":2,"rounds_total":4,"scoring":"end","objectives":[{"pos":[0,0,0],"owner":1}],"markers_meta":[{"carry":true}],"units":{"p1_0_a":{"player":1,"alive":1,"positions":[[0.04,0,0]],"radii":[0.02]},"p2_0_a":{"player":2,"alive":1,"positions":[[0.3,2,0]],"radii":[0.02]},"p1_1_b":{"player":1,"alive":1,"positions":[[-0.04,0,0]],"radii":[0.02]}}}"#;
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    state_from_json(PLAIN, &mut cache, &mut None).expect("state")
}

#[test]
fn carry_pickup_uses_capture_order_for_equal_gaps() {
    let mut st = carry_state();
    apply_carry_step(&mut st, &[1]);
    assert_eq!(st.markers_meta[0].carried_by, 0);
    assert_eq!(st.objectives[0].pos, [0.04, 0.0, 0.0]);
}

/// The seizing side's NEAREST eligible unit takes the marker and the marker moves onto it —
/// a farther unit of the same side is not chosen even when it comes first in roster order.
#[test]
fn carry_pickup_takes_the_nearest_unit() {
    let mut st = carry_state();
    let near = (0..st.units()).find(|&i| st.player[i] == 1 && st.positions[i][0][0] < 0.0).unwrap();
    let far = (0..st.units()).find(|&i| st.player[i] == 1 && st.positions[i][0][0] > 0.0).unwrap();
    assert!(near > far, "the nearer unit must come later in the roster, else this test is blind");
    st.positions[far][0] = [0.06, 0.0, 0.0];
    st.positions[near][0] = [0.02, 0.0, 0.0];
    apply_carry_step(&mut st, &[1]);
    assert_eq!(st.markers_meta[0].carried_by, near as i64);
    assert_eq!(st.objectives[0].pos, [0.02, 0.0, 0.0]);
}

/// A shaken carrier stops owning the marker: `playout_seize` falls back to the ring test,
/// which finds nobody near, so the owner stays as it was.
#[test]
fn a_shaken_carrier_stops_owning_the_marker() {
    let mut st = carry_state();
    for i in 0..st.units() {
        st.positions[i][0] = [2.0, 0.0, 2.0];
    }
    let carrier = (0..st.units()).find(|&i| st.player[i] == 1).unwrap();
    st.positions[carrier][0] = [0.508, 0.0, 0.0];
    st.shaken[carrier] = true;
    st.markers_meta[0].carried_by = carrier as i64;
    let mut owners = [0];
    playout_seize(&mut st, &mut owners);
    assert_eq!(owners, [0], "a shaken carrier may not keep the marker");
    assert_eq!(st.objectives[0].owner, 0);
}

#[test]
fn carried_marker_stays_owned_outside_the_ring() {
    let mut st = carry_state();
    st.markers_meta[0].carried_by = 0;
    st.objectives[0].pos = [0.3, 0.0, 0.0];
    let mut owners = [0];
    playout_seize(&mut st, &mut owners);
    assert_eq!(owners, [1]);
}

#[test]
fn contested_marker_is_not_picked_up() {
    let mut st = carry_state();
    let enemy = (0..st.units()).find(|&i| st.player[i] == 2).unwrap();
    st.positions[enemy][0] = [0.0, 0.0, 0.04];
    let mut owners = [1];
    playout_seize(&mut st, &mut owners);
    assert_eq!(owners, [0]);
    apply_carry_step(&mut st, &owners);
    assert_eq!(st.markers_meta[0].carried_by, -1);
}

#[test]
fn drop_uses_horizontal_nearest_enemy_and_base_edge() {
    let mut st = carry_state();
    st.markers_meta[0].carried_by = 0;
    let enemy = (0..st.units()).find(|&i| st.player[i] == 2).unwrap();
    st.positions[enemy][0] = [0.14, 20.0, 0.0];
    st.player[1] = 2;
    st.positions[1][0] = [-0.3, 0.0, 0.0];
    drop_carried(&mut st, 0);
    assert_eq!(st.markers_meta[0].carried_by, -1);
    assert!((st.objectives[0].pos[0] - 0.0854).abs() < 1e-9);
    assert_eq!(st.objectives[0].pos[1], 0.0);
}

#[test]
fn old_marker_record_omits_new_default_fields_on_round_trip() {
    let mut st = carry_state();
    st.markers_meta = vec![serde_json::from_value(json!({"owned_by":1,"destructible":false,"destroyed":false,"destroyed_seq":0})).unwrap()];
    let out = plain_of(&st);
    assert_eq!(out["markers_meta"][0], json!({"owned_by":1,"destructible":false,"destroyed":false,"destroyed_seq":0}));
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let loaded = state_from_json(&out.to_string(), &mut cache, &mut None).expect("round trip");
    assert_eq!(plain_of(&loaded).to_string(), out.to_string());
}

/// Wave C gate C9.3: the TABLE writes a carrier as its unit KEY ("" = none —
/// `BattleSim.state_to_plain` passes `SoloController.mission_markers` through), the
/// core as its roster index. The JSON reader resolves the key the way plain.rs does
/// for the Godot seam; a key the roster does not hold reads as no carrier.
#[test]
fn table_carrier_key_resolves_to_its_roster_index() {
    const PLAIN: &str = r#"{"round":2,"rounds_total":4,"scoring":"end","objectives":[{"pos":[0,0,0],"owner":1},{"pos":[1,0,0],"owner":0},{"pos":[2,0,0],"owner":0}],"markers_meta":[{"carry":true,"carried_by":"p1_1_b"},{"carry":true,"carried_by":""},{"carry":true,"carried_by":"p9_9_gone"}],"units":{"p1_0_a":{"player":1,"alive":1,"positions":[[0.04,0,0]],"radii":[0.02]},"p1_1_b":{"player":1,"alive":1,"positions":[[-0.04,0,0]],"radii":[0.02]}}}"#;
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let st = state_from_json(PLAIN, &mut cache, &mut None).expect("a table carrier key must read");
    let carriers: Vec<i64> = st.markers_meta.iter().map(|m| m.carried_by).collect();
    assert_eq!(carriers, vec![1, -1, -1]);
    assert!(st.markers_meta.iter().all(|m| m.carry));
    // The core writes its own int form back, which reads again unchanged.
    let out = plain_of(&st);
    assert_eq!(out["markers_meta"][0]["carried_by"], json!(1));
    let again = state_from_json(&out.to_string(), &mut cache, &mut None).expect("int form");
    assert_eq!(plain_of(&again).to_string(), out.to_string());
}

#[test]
fn threatened_enemy_carrier_loses_relic_control_probability() {
    const PLAIN: &str = r#"{"round":2,"rounds_total":4,"scoring":"end","objectives":[{"pos":[0,0,0],"owner":2}],"markers_meta":[{"carry":true,"carried_by":0}],"units":{"p2_0_a":{"player":2,"alive":2,"positions":[[0,0,0],[0.02,0,0]],"radii":[0.02,0.02],"wounds":[1,1]}}}"#;
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let st = state_from_json(PLAIN, &mut cache, &mut None).expect("state");
    assert_eq!(score(&st, 1, &[]), 0.0);
    assert_eq!(score(&st, 1, &[1.0]), 0.5);
    assert_eq!(score(&st, 2, &[1.0]), 0.5);
}

/// D2b: the Attack & Defend attacker slot rides the state; 0 (no roles, every older record) is
/// never written, so old records round-trip byte-identical.
#[test]
fn attacker_slot_round_trips_and_zero_is_omitted() {
    let mut st = carry_state();
    assert!(plain_of(&st).get("attacker").is_none(), "no roles: no key");
    st.attacker = 2;
    let out = plain_of(&st);
    assert_eq!(out["attacker"], json!(2));
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let loaded = state_from_json(&out.to_string(), &mut cache, &mut None).expect("round trip");
    assert_eq!(loaded.attacker, 2);
    assert_eq!(plain_of(&loaded).to_string(), out.to_string());
}

#[test]
fn header_mission_stamp_reads_role_and_rounds_and_defaults_without_them() {
    let h = |m: &str| read_act_header(&format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{}},"mission":{m}}}"#)).expect("header");
    let with = h(r#"{"id":"the_raid","role_p1":"attacker","rounds":6}"#);
    let m = with.mission.expect("mission");
    assert_eq!((m.role_p1.as_str(), m.rounds), ("attacker", 6));
    let old = h(r#"{"id":"duel"}"#).mission.expect("mission");
    assert_eq!((old.role_p1.as_str(), old.rounds), ("", 0));
}

fn vip_state(owner: i64, z_in: f64) -> nml_core::State {
    let plain = format!(
        r#"{{"round":2,"rounds_total":6,"scoring":"end","attacker":1,"objectives":[{{"pos":[0,0,{}],"owner":{}}}],"markers_meta":[{{"mobile":true,"deploy_edge":1}}],"units":{{"p1_0_a":{{"player":1,"alive":1,"positions":[[1,0,1]],"radii":[0.02]}},"p2_0_a":{{"player":2,"alive":1,"positions":[[-1,0,-1]],"radii":[0.02]}}}}}}"#,
        z_in * 0.0254, owner
    );
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    state_from_json(&plain, &mut cache, &mut None).expect("state")
}

fn z_in(st: &nml_core::State) -> f64 {
    st.objectives[0].pos[2] / 0.0254
}

#[test]
fn vip_walk_is_twelve_inches_then_stops_six_from_the_target_edge() {
    assert_eq!(vip_walk_z(0.0, 1, 48.0), -12.0);
    assert_eq!(vip_walk_z(-10.0, 1, 48.0), -18.0, "only 8\" left to the 6\" stop");
    assert_eq!(vip_walk_z(-20.0, 1, 48.0), -20.0, "already inside: stays");
    assert_eq!(vip_walk_z(0.0, -1, 48.0), 12.0, "deployed on -z: walks to +z");
}

#[test]
fn marker_move_belongs_to_the_defenders_marker_only() {
    let mut st = vip_state(2, 0.0);
    apply_marker_move(&mut st, 48.0);
    assert!((z_in(&st) + 12.0).abs() < 1e-9, "defender (slot 2) holds it: it walks");
    let mut held = vip_state(1, 0.0);
    apply_marker_move(&mut held, 48.0);
    assert_eq!(z_in(&held), 0.0, "the attacker holds it: no move");
    let mut neutral = vip_state(0, 0.0);
    apply_marker_move(&mut neutral, 48.0);
    assert_eq!(z_in(&neutral), 0.0, "nobody holds it: no move");
    let mut no_roles = vip_state(2, 0.0);
    no_roles.attacker = 0;
    apply_marker_move(&mut no_roles, 48.0);
    assert_eq!(z_in(&no_roles), 0.0, "no roles: no move");
    let mut gone = vip_state(2, 0.0);
    gone.markers_meta[0].destroyed = true;
    apply_marker_move(&mut gone, 48.0);
    assert_eq!(z_in(&gone), 0.0, "a destroyed marker stays");
}

#[test]
fn mobile_flags_round_trip_and_stay_out_of_older_records() {
    let st = vip_state(2, 0.0);
    let plain = plain_of(&st);
    assert_eq!(plain["markers_meta"][0]["mobile"], json!(true));
    assert_eq!(plain["markers_meta"][0]["deploy_edge"], json!(1));
    let old = plain_of(&carry_state());
    assert!(old["markers_meta"][0].get("mobile").is_none(), "older records gain no key");
    assert!(old["markers_meta"][0].get("deploy_edge").is_none());
}

#[test]
fn secret_objectives_refuse_a_duplicate_and_keep_defaults_until_both_are_picked() {
    use nml_core::mission::{secret_pick, secret_setup};
    let defaults = ["trap".into(), "relic".into()];
    assert_eq!(secret_pick(-1, 0), "relic");
    assert_eq!(secret_pick(0, 0), "duplicate");
    assert_eq!(secret_pick(0, 2), "trap");
    assert_eq!(secret_setup(3, &defaults, 0, -1), [("trap", false), ("relic", true)]);
    assert_eq!(secret_setup(1, &defaults, -1, -1), [("trap", false)]);
    assert_eq!(secret_setup(3, &defaults, 0, 2), [("relic", true), ("", false), ("trap", false)]);
}

#[test]
fn secret_flags_round_trip_and_stay_out_of_older_records() {
    let mut st = vip_state(1, 0.0);
    st.markers_meta[0].secret = Some(String::new());
    let plain = plain_of(&st);
    assert_eq!(plain["markers_meta"][0]["secret"], json!(""), "an empty secret marker is still secret");
    assert!(plain["markers_meta"][0].get("revealed").is_none());
    st.markers_meta[0].revealed = true;
    assert_eq!(plain_of(&st)["markers_meta"][0]["revealed"], json!(true));
    let old = plain_of(&carry_state());
    assert!(old["markers_meta"][0].get("secret").is_none(), "older records gain no key");
}

/// D11b: Last Stand recycling in the core. A destroyed unit of the covered side returns to reserve
/// ONCE (parked, full strength, marked used); the other side's dead stay dead; a second destruction
/// of the copy is final (the `reinforcement_used` ledger row).
#[test]
fn recycle_destroyed_returns_a_covered_unit_once_and_leaves_the_other_side_dead() {
    const PLAIN: &str = r#"{"round":3,"rounds_total":6,"scoring":"end","objectives":[],"units":{"p1_0_a":{"player":1,"alive":0,"positions":[],"radii":[]},"p2_0_a":{"player":2,"alive":0,"positions":[],"radii":[]},"p1_1_b":{"player":2,"alive":1,"positions":[[0.04,0,0]],"radii":[0.02]}}}"#;
    let header = read_act_header(HEADER).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let mut st = state_from_json(PLAIN, &mut cache, &mut None).expect("state");
    let first = nml_core::deployment::recycle_destroyed(&mut st, 2, 3);
    assert_eq!(first.len(), 1, "only side 2's destroyed unit");
    let i = first[0];
    assert!(st.dormant[i] && st.dormant_models[i] >= 1 && st.alive[i] == 0 && st.reinforcement_used[i]);
    assert_eq!(st.earliest_arrival_round[i], 4, "due from the next round");
    assert!(!st.dormant[0], "the other side's dead unit is not recycled");
    // the copy dies again: parked units are skipped, and a spent one never returns
    st.dormant[i] = false;
    st.alive[i] = 0;
    assert!(nml_core::deployment::recycle_destroyed(&mut st, 2, 4).is_empty(), "the second destruction is final");
}

/// D14.5: a carried marker may carry its own drop distance (Rescue: 6"); without it the drop stays 1".
#[test]
fn a_marker_drops_at_its_own_distance_past_the_carrier_and_defaults_to_one_inch() {
    let mut st = carry_state();
    apply_carry_step(&mut st, &[1]);
    let carrier = st.markers_meta[0].carried_by as usize;
    let base = st.positions[carrier][0];
    let mut one = st.clone();
    drop_carried(&mut one, carrier);
    let d1 = ((one.objectives[0].pos[0] - base[0]).powi(2) + (one.objectives[0].pos[2] - base[2]).powi(2)).sqrt();
    st.markers_meta[0].drop_in = 6.0;
    drop_carried(&mut st, carrier);
    let d6 = ((st.objectives[0].pos[0] - base[0]).powi(2) + (st.objectives[0].pos[2] - base[2]).powi(2)).sqrt();
    let r = 0.02;
    assert!((d1 - (r + 0.0254)).abs() < 1e-9, "default: one inch past the base edge, got {d1}");
    assert!((d6 - (r + 6.0 * 0.0254)).abs() < 1e-9, "Rescue: six inches, got {d6}");
}

/// D14.5d: an `attacker_only` relic (Rescue) is picked up only by the ATTACKER's units; any marker
/// without the flag still goes to whichever side holds it.
#[test]
fn an_attacker_only_relic_is_picked_up_only_by_the_attacking_side() {
    let mut st = carry_state();
    st.markers_meta[0].attacker_only = true;
    st.attacker = 2;
    apply_carry_step(&mut st, &[1]);
    assert_eq!(st.markers_meta[0].carried_by, -1, "side 1 is the defender: no pickup");
    st.attacker = 1;
    apply_carry_step(&mut st, &[1]);
    assert_eq!(st.markers_meta[0].carried_by, 0, "side 1 attacks: it picks the relic up");
    let mut free = carry_state();
    free.attacker = 2;
    apply_carry_step(&mut free, &[1]);
    assert_eq!(free.markers_meta[0].carried_by, 0, "no flag: the holder carries, whoever attacks");
}

#[test]
fn the_marker_that_walks_is_the_defenders_mobile_marker_with_an_edge() {
    assert!(marker_walks(true, false, 1, 2, 1), "the defender (side 2) holds the VIP marker: it walks");
    assert!(marker_walks(true, false, -1, 1, 2));
    assert!(!marker_walks(true, false, 1, 1, 1), "the attacker holds it");
    assert!(!marker_walks(true, false, 1, 0, 1), "nobody holds it");
    assert!(!marker_walks(true, false, 0, 2, 1), "no deploy edge");
    assert!(!marker_walks(false, false, 1, 2, 1), "not mobile");
    assert!(!marker_walks(true, true, 1, 2, 1), "destroyed");
    assert!(!marker_walks(true, false, 1, 2, 0), "no roles");
}

#[test]
fn vip_setup_uses_the_pick_or_keeps_the_defenders_default_edge() {
    for (defender, edge) in [(1, -1), (2, 1)] {
        let start = (0.0, 21.0 * edge as f64);
        for (picked, expected) in [(Some((33.0, 21.0)), 1), (Some((-35.0, 20.0)), -2),
            (Some((33.0, 0.0)), 2), (None, edge), (Some((7.5, 20.25)), 1), (Some((-4.0, -19.0)), -1), (Some((1.0, 0.0)), -1)] {
            let setup = nml_core::mission::vip_setup(defender, start, edge, picked, (72.0, 48.0));
            assert_eq!(setup.pos, picked.unwrap_or(start));
            assert_eq!((setup.deploy_edge, setup.owner, setup.radius_in), (expected, defender, 12.0));
        }
    }
}

#[test]
fn vip_opposite_short_edge_uses_the_full_width() {
    for edge in [-2_i64, 2] {
        let dir = -(edge.signum() as f64);
        let mut st = vip_state(2, 0.0);
        st.markers_meta[0].deploy_edge = edge;
        let result = |st: &nml_core::State| nml_core::mission::role_winner("escort", st, edge, 72.0, 48.0);
        st.objectives[0].pos[0] = dir * 30.0 * 0.0254;
        assert_eq!(result(&st), Some("p2"), "exactly 6 inches from the opposite short edge");
        st.objectives[0].pos[0] = dir * 29.99 * 0.0254;
        assert_eq!(result(&st), Some("p1"), "just over 6 inches away");
        st.objectives[0].pos[0] = -dir * 33.0 * 0.0254;
        st.objectives[0].pos[2] = dir * 22.0 * 0.0254;
        assert_eq!(result(&st), Some("p1"), "neither the start nor a long edge counts");
    }
}

#[test]
fn vip_defaults_walk_across_the_width_and_stop_six_inches_short() {
    let mut st = vip_state(2, 4.0);
    st.markers_meta[0].deploy_edge = -2;
    st.objectives[0].pos[0] = -33.0 * 0.0254;
    for x in [-21.0, -9.0, 3.0, 15.0, 27.0, 30.0] {
        apply_marker_move(&mut st, 48.0);
        assert!((st.objectives[0].pos[0] / 0.0254 - x).abs() < 1e-9);
        assert!((z_in(&st) - 4.0).abs() < 1e-9);
    }
}

#[test]
fn points_advice_rounds_both_roles_and_guards_invalid_inputs() {
    use nml_core::mission::{points_advice, PointsAdvice};
    assert_eq!(points_advice(1.25, 1000), PointsAdvice { ai_defends: 800, ai_attacks: 1250 });
    assert_eq!(points_advice(1.25, 500), PointsAdvice { ai_defends: 400, ai_attacks: 625 });
    assert_eq!(points_advice(1.25, 750), PointsAdvice { ai_defends: 600, ai_attacks: 938 });
    assert_eq!(points_advice(1.25, 1003), PointsAdvice { ai_defends: 802, ai_attacks: 1254 });
    assert_eq!(points_advice(1.0, 1000), PointsAdvice { ai_defends: 1000, ai_attacks: 1000 });
    for (factor, pts) in [
        (0.0, 1000),
        (-1.25, 1000),
        (f64::NAN, 1000),
        (f64::INFINITY, 1000),
        (1.25, 0),
        (1.25, -200),
    ] {
        assert_eq!(points_advice(factor, pts), PointsAdvice { ai_defends: 0, ai_attacks: 0 });
    }
}

#[test]
fn roles_assign_maps_the_roll_off_winners_pick_to_both_slots() {
    use nml_core::mission::{roles_assign, MissionRoles};
    assert_eq!(roles_assign(2, 1, "attacker"), MissionRoles { attacker: 2, defender: 1 });
    assert_eq!(roles_assign(2, 1, "defender"), MissionRoles { attacker: 1, defender: 2 });
    assert_eq!(roles_assign(1, 2, "attacker"), MissionRoles { attacker: 1, defender: 2 });
    assert_eq!(roles_assign(1, 2, "defender"), MissionRoles { attacker: 2, defender: 1 });
    assert_eq!(roles_assign(1, 2, ""), MissionRoles { attacker: 2, defender: 1 });
}

#[test]
fn marker_metadata_builds_ordered_records_for_each_mission_flag() {
    use nml_core::mission::{marker_metadata, CarryMeta, MarkerCount, MarkerMeta, MarkerSpec, OwnedMeta};
    // Plain missions (no special marker flags) produce no metadata entries.
    assert!(marker_metadata(&MarkerSpec { count: MarkerCount::Fixed(4), ..Default::default() }).is_empty());

    // Owned destructible markers default to count 2 in 1-based owner order (Sabotage / Demolition).
    let owned = marker_metadata(&MarkerSpec {
        owned: true,
        destructible: true,
        ..Default::default()
    });
    assert_eq!(
        owned,
        vec![
            MarkerMeta {
                owned: Some(OwnedMeta { owned_by: 1, destructible: true, destroyed: false, destroyed_seq: 0 }),
                carry: None,
                secret: false,
                mobile_deploy_edge: None,
            },
            MarkerMeta {
                owned: Some(OwnedMeta { owned_by: 2, destructible: true, destroyed: false, destroyed_seq: 0 }),
                carry: None,
                secret: false,
                mobile_deploy_edge: None,
            },
        ]
    );

    // Carried markers without drop_in or attacker_only (Relic Hunt / Capture & Hold).
    let relics = marker_metadata(&MarkerSpec {
        count: MarkerCount::Fixed(3),
        carry: true,
        ..Default::default()
    });
    assert_eq!(relics.len(), 3);
    assert!(relics.iter().all(|m| m.carry == Some(CarryMeta { drop_in: None, attacker_only: false })
        && m.owned.is_none() && !m.secret && m.mobile_deploy_edge.is_none()));

    // The Rescue: attacker-only carried marker with 6" drop reach.
    let rescue = marker_metadata(&MarkerSpec {
        count: MarkerCount::Fixed(1),
        carry: true,
        drop_in: Some(6.0),
        carry_by: "attacker".into(),
        ..Default::default()
    });
    assert_eq!(
        rescue,
        vec![MarkerMeta {
            owned: None,
            carry: Some(CarryMeta { drop_in: Some(6.0), attacker_only: true }),
            secret: false,
            mobile_deploy_edge: None,
        }]
    );

    // Smash & Grab: dice-term count ("d3+2") is unsized until placed on the table.
    assert!(marker_metadata(&MarkerSpec {
        count: MarkerCount::Unsized,
        secret: true,
        ..Default::default()
    })
    .is_empty());
    let secrets = marker_metadata(&MarkerSpec {
        count: MarkerCount::Fixed(4),
        secret: true,
        ..Default::default()
    });
    assert_eq!(secrets.len(), 4);
    assert!(secrets.iter().all(|m| m.secret && m.owned.is_none() && m.carry.is_none() && m.mobile_deploy_edge.is_none()));

    // VIP Escort: mobile marker carrying its starting edge.
    let vip = marker_metadata(&MarkerSpec {
        count: MarkerCount::Fixed(1),
        mobile: true,
        deploy_edge: -2,
        ..Default::default()
    });
    assert_eq!(
        vip,
        vec![MarkerMeta {
            owned: None,
            carry: None,
            secret: false,
            mobile_deploy_edge: Some(-2),
        }]
    );

    // Zero or negative counts yield no markers.
    for n in [0, -3] {
        assert!(marker_metadata(&MarkerSpec {
            count: MarkerCount::Fixed(n),
            carry: true,
            ..Default::default()
        })
        .is_empty());
    }
}

#[test]
fn drop_point_places_marker_past_base_edge_toward_nearest_opponent() {
    use nml_core::mission::drop_point;
    let in2m = nml_core::IN2M;
    let centre = [0.2, 0.07, -0.3];
    let radius = 0.016;

    // 1" default drop toward the closer of two enemies (ignoring vertical elevation, preserving centre.y).
    let p1 = drop_point(centre, radius, &[[1.2, -0.3], [0.2, 0.2]], 1.0);
    assert!((p1[0] - 0.2).abs() < 1e-12);
    assert!((p1[1] - 0.07).abs() < 1e-12);
    assert!((p1[2] - (-0.3 + radius + 1.0 * in2m)).abs() < 1e-12);

    // 6" drop (The Rescue) extends the reach from the carrier's base edge to 6".
    let p6 = drop_point(centre, radius, &[[0.2, 0.2]], 6.0);
    assert!((p6[2] - p1[2] - 5.0 * in2m).abs() < 1e-12);

    // Coincident enemy (d^2 <= 1e-6) is skipped; no distinct enemy falls back to +X.
    let fallback = drop_point(centre, radius, &[[0.2, -0.3]], 1.0);
    assert!((fallback[0] - (0.2 + radius + 1.0 * in2m)).abs() < 1e-12);
    assert!((fallback[1] - 0.07).abs() < 1e-12);
    assert!((fallback[2] - (-0.3)).abs() < 1e-12);

    // Non-positive or non-finite drop_in defaults to 1"; negative/NaN radius clamps to 0.
    for bad_drop in [0.0, -2.0, f64::NAN, f64::INFINITY] {
        let p = drop_point([0.0, 0.0, 0.0], 0.02, &[[0.0, 1.0]], bad_drop);
        assert!((p[2] - (0.02 + 1.0 * in2m)).abs() < 1e-12);
    }
    let clamped = drop_point([0.0, 0.0, 0.0], -0.5, &[[1.0, 0.0]], 1.0);
    assert!((clamped[0] - 1.0 * in2m).abs() < 1e-12);

    // Parity with drop_carried on a captured State: one shared core geometry.
    let mut st = carry_state();
    st.markers_meta[0].carried_by = 0;
    st.markers_meta[0].drop_in = 6.0;
    let enemies_xz: Vec<[f64; 2]> = (0..st.units())
        .filter(|&e| st.player[e] != st.player[0] && st.alive[e] > 0)
        .flat_map(|e| st.positions[e].iter().take(st.alive[e] as usize).map(|p| [p[0], p[2]]))
        .collect();
    let expected = drop_point(
        st.positions[0][0],
        st.radii[0][0],
        &enemies_xz,
        st.markers_meta[0].drop_in,
    );
    drop_carried(&mut st, 0);
    assert_eq!(st.objectives[0].pos, expected);
}

#[test]
fn defender_marker_plan_rolls_d3_plus_2_and_checks_hand_placed_counts() {
    use nml_core::mission::{defender_marker_plan, MarkerCountCheck};
    use nml_core::objectives::{generate, Cells};

    // Same D3+2 roll as objectives::generate for every seed.
    let spec = json!("d3+2");
    let cells = Cells::from_pairs(&[], 24);
    for (seed, want_roll) in [(0, 5), (1, 3), (2, 4), (7, 5)] {
        let lay = generate(seed, &spec, &[], &cells, 72.0, 48.0);
        assert_eq!(lay.count_roll, want_roll);

        assert_eq!(
            defender_marker_plan(seed, &spec, 0, true),
            MarkerCountCheck { required: want_roll, placed: 0, delta: want_roll, status: "empty" }
        );
        assert_eq!(
            defender_marker_plan(seed, &spec, 1, true),
            MarkerCountCheck { required: want_roll, placed: 1, delta: want_roll - 1, status: "short" }
        );
        assert_eq!(
            defender_marker_plan(seed, &spec, 2, true),
            MarkerCountCheck { required: want_roll, placed: 2, delta: want_roll - 2, status: "short" }
        );
        assert_eq!(
            defender_marker_plan(seed, &spec, want_roll, true),
            MarkerCountCheck { required: want_roll, placed: want_roll, delta: 0, status: "ready" }
        );
        assert_eq!(
            defender_marker_plan(seed, &spec, want_roll + 2, true),
            MarkerCountCheck { required: want_roll, placed: want_roll + 2, delta: -2, status: "excess" }
        );
    }

    // Secret missions require at least 2 distinct markers (trap and relic cannot share one marker).
    assert_eq!(
        defender_marker_plan(0, &json!(1), 1, true),
        MarkerCountCheck { required: 2, placed: 1, delta: 1, status: "short" }
    );
    assert_eq!(
        defender_marker_plan(0, &json!(1), 1, false),
        MarkerCountCheck { required: 1, placed: 1, delta: 0, status: "ready" }
    );
    assert_eq!(
        defender_marker_plan(0, &json!(4), -3, true),
        MarkerCountCheck { required: 4, placed: 0, delta: 4, status: "empty" }
    );
}

#[test]
fn secret_setup_refuses_duplicate_or_out_of_range_picks() {
    use nml_core::mission::secret_setup;
    let defaults = ["relic".into(), "".into(), "trap".into()];

    // Duplicate index cannot host both relic and trap: keep defaults instead of dropping the trap.
    assert_eq!(
        secret_setup(3, &defaults, 1, 1),
        [("relic", true), ("", false), ("trap", false)]
    );
    // Out-of-range trap or relic keeps defaults.
    assert_eq!(
        secret_setup(3, &defaults, 0, 3),
        [("relic", true), ("", false), ("trap", false)]
    );
    assert_eq!(
        secret_setup(3, &defaults, 3, 2),
        [("relic", true), ("", false), ("trap", false)]
    );
    // Single-marker table cannot satisfy two distinct picks.
    assert_eq!(
        secret_setup(1, &["relic".into()], 0, 0),
        [("relic", true)]
    );
    // Distinct in-range picks still apply directly.
    assert_eq!(
        secret_setup(3, &defaults, 2, 0),
        [("trap", false), ("", false), ("relic", true)]
    );
}
