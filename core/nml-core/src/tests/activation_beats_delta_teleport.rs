//! Red-first & parity proof for pre-attack beat buff records in `UnitDelta::beat_buffs_left` and Teleport / Ethereal
//! destination in `Input::Intent::teleport`.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::rules::Registries;
use crate::state::Profile;
use crate::terrain::{CellParams, PlainTerrain, TierGrid};
use crate::unit::UnitStatic;
use std::rc::Rc;

thread_local! {
    static REG: std::cell::RefCell<Registries> = std::cell::RefCell::new(Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))));
}

fn build(p: &Profile, epoch: u32) -> UnitStatic {
    REG.with(|r| UnitStatic::build_for(&mut r.borrow_mut(), p, epoch))
}

fn unit_profile(system: &str, faction: &str, key: &str, models: i64, rules: &[&str]) -> Profile {
    let w = serde_json::json!({"name": "Rifle", "range": 24, "attacks": 2, "count": models, "rules": []});
    let mut p: Profile = serde_json::from_value(serde_json::json!({
        "unit_id": key, "name": key, "quality": 4, "defense": 4, "tough": 3,
        "wounds_max": vec![3; models as usize], "model_count": models, "weapons": [w],
    })).unwrap();
    (p.game_system, p.faction_folder) = (system.into(), faction.into());
    p.special_rules = rules.iter().map(|s| (*s).to_string()).collect();
    p
}

/// Four-unit line: `a` (bearer, player 1 at x=0), `ah` (unattached friend, player 1 at x=-3 in),
/// `b` (enemy, player 2 at x=8 in), `bh` (unattached enemy, player 2 at x=20 in).
fn beat_scene(system: &str, faction: &str, bearer_rules: &[&str], foe_models: i64) -> (State, Vec<UnitStatic>) {
    let (mut st, _) = crate::sim::tests::volley_landings::volley_line();
    let i = crate::IN2M;
    st.attached = Rc::new(vec![Vec::new(); 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.player = vec![1, 1, 2, 2];
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],
        vec![[-3.0 * i, 0.0, 0.0], [-3.0 * i, 0.0, 1.2 * i]],
        (0..foe_models).map(|m| [8.0 * i, 0.0, (m as f64) * 1.2 * i]).collect(),
        vec![[20.0 * i, 0.0, 0.0]],
    ];
    st.alive = vec![1, 2, foe_models, 1];
    st.wounds = vec![vec![3], vec![3, 3], vec![3; foe_models as usize], vec![3]];
    st.radii = Rc::new(vec![vec![0.0254], vec![0.0254; 2], vec![0.0254; foe_models as usize], vec![0.0254]]);
    let profiles = vec![
        unit_profile(system, faction, "a", 1, bearer_rules),
        unit_profile(system, faction, "ah", 2, &[]),
        unit_profile(system, faction, "b", foe_models, &[]),
        unit_profile(system, faction, "bh", 1, &[]),
    ];
    let statics: Vec<UnitStatic> = profiles.iter().map(|p| build(p, CURRENT_RULES_EPOCH)).collect();
    st.profiles = Rc::new(crate::state::Profiles { list: profiles, index: Default::default() });
    (st, statics)
}

fn run_done(statics: &[UnitStatic], st: &State, terrain: &Terrain, t: Vec<Input>) -> (State, Vec<LogLine>, Vec<Landing>) {
    let ActStep::Done { state, lines, landings, .. } = finish(statics, st, terrain, t) else { unreachable!() };
    (state, lines, landings)
}

fn finish(statics: &[UnitStatic], st: &State, terrain: &Terrain, t: Vec<Input>) -> ActStep {
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, hero_attach: true, ..Seams::default() };
    let mut t = t;
    for _ in 0..32 {
        match step_activation(statics, st, "a", terrain, seams, &t, true) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![4; faces])),
            done @ ActStep::Done { .. } => return done,
            other => panic!("expected Done, got {other:?}"),
        }
    }
    panic!("step_activation did not finish");
}

#[test]
fn speed_move_reports_the_executed_band_even_when_the_declaration_falls_back_to_hold() {
    let (st, statics) = beat_scene("gff", "human_defense_force", &[], 1);
    for (kind, inches, expected) in [
        (HOLD, 0.0, None), (ADVANCE, 0.0, None), (RUSH, 0.0, None),
        (ADVANCE, 3.0, Some(ADVANCE)), (RUSH, 4.0, Some(RUSH)), (CHARGE, 6.0, Some(CHARGE)),
    ] {
        let t = vec![
            Input::Begin,
            Input::Placed { at: vec![[inches * crate::IN2M, 0.0, 0.0]], trails: vec![], pose: None, free: false },
            Input::Intent { kind, shoot: None, split: None, charge: (kind == CHARGE).then(|| "b".into()),
                no_step: true, no_defender_step: true, teleport: None },
        ];
        let ActStep::Done { speed_move, .. } = finish(&statics, &st, &Terrain::default(), t) else { unreachable!() };
        assert_eq!(speed_move, expected, "kind {kind} at {inches} inches");
    }
}

#[test]
fn beat_buffs_left_carries_utility_buff_and_debuff_records_and_keeps_plain_digest_identical() {
    let cases = [
        ("gf", "blessed_sisters", "Courage Buff", 2, "ah", BeatBuff {
            name: "Courage Buff".into(), hit_mod: 0, casting_mod: 0, morale_mod: 1, def_mod: 0, move_mod: 0, rush_in: 0,
            grants_rule: String::new(), scope: String::new(), beneficiary: String::new(), duration: "once".into(), model: false,
        }),
        ("aof", "human_empire", "Defense Buff", 2, "ah", BeatBuff {
            name: "Defense Buff".into(), hit_mod: 0, casting_mod: 0, morale_mod: 0, def_mod: 1, move_mod: 0, rush_in: 0,
            grants_rule: String::new(), scope: String::new(), beneficiary: String::new(), duration: "once".into(), model: false,
        }),
        ("gf", "alien_hives", "Precision Debuff", 2, "b", BeatBuff {
            name: "Precision Debuff".into(), hit_mod: -1, casting_mod: 0, morale_mod: 0, def_mod: 0, move_mod: 0, rush_in: 0,
            grants_rule: String::new(), scope: String::new(), beneficiary: String::new(), duration: "once".into(), model: false,
        }),
        ("gf", "dwarf_guilds", "Speed Debuff", 1, "b", BeatBuff {
            name: "Speed Debuff".into(), hit_mod: 0, casting_mod: 0, morale_mod: 0, def_mod: 0, move_mod: -2, rush_in: -4,
            grants_rule: String::new(), scope: String::new(), beneficiary: String::new(), duration: "once".into(), model: false,
        }),
    ];
    for (system, faction, rule, foe_models, target_key, want) in cases {
        let (st, statics) = beat_scene(system, faction, &[rule], foe_models);
        let t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        let (after, _, _) = run_done(&statics, &st, &Terrain::default(), t);
        let delta = delta_of(&st, &after);
        let row = delta.iter().find(|d| d.key == target_key)
            .unwrap_or_else(|| panic!("{rule}: expected delta row for {target_key}, got {delta:?}"));
        assert_eq!(row.beat_buffs_left, vec![want], "{rule}: beat_buffs_left on {target_key}");
        assert!(delta.iter().all(|d| d.key == target_key || d.beat_buffs_left.is_empty()), "{rule}: only {target_key} receives it");
        // State digest / plain serialization excludes beat_buffs (byte-identical whether cleared or populated).
        let mut stripped = after.clone();
        stripped.beat_buffs.clear();
        assert_eq!(crate::io::plain_of(&after), crate::io::plain_of(&stripped), "{rule}: plain_of ignores beat_buffs");
    }
}

#[test]
fn beat_buff_placed_and_spent_in_the_same_activation_is_not_left_in_beat_buffs_left() {
    // Furious changes nothing in a volley, so the volley leaves it with the unit.
    assert_eq!(left_after_the_volley("gf", "alien_hives", "Furious Buff"), ["Furious"]);
    assert_eq!(left_after_the_volley("aof", "kingdom_of_angels", "Versatile Attack Buff"), [""; 0], "spent once beat buff must not remain in beat_buffs_left");
}

fn left_after_the_volley(system: &str, faction: &str, buff: &str) -> Vec<String> {
    let (mut st, statics) = beat_scene(system, faction, &[buff], 2);
    // Keep only bearer "a" on side 1 so the Buff picks "a" itself, then "a" shoots "b", over 9" away, and spends the once grant.
    st.positions[2].iter_mut().for_each(|p| p[0] += 6.0 * crate::IN2M);
    st.alive[1] = 0;
    st.positions[1].clear();
    st.wounds[1].clear();
    let t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    let (after, _, _) = run_done(&statics, &st, &Terrain::default(), t);
    delta_of(&st, &after).into_iter().flat_map(|d| d.beat_buffs_left).map(|b| b.grants_rule).collect()
}

#[test]
fn precision_target_record_is_carried_with_game_duration_in_beat_buffs_left() {
    let (st, statics) = beat_scene("gf", "blessed_sisters", &["Precision Target(1)"], 2);
    let t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    let (after, _, _) = run_done(&statics, &st, &Terrain::default(), t);
    let delta = delta_of(&st, &after);
    let row = delta.iter().find(|d| d.key == "b").expect("target delta row");
    assert_eq!(row.beat_buffs_left, vec![BeatBuff {
        name: "Precision Target".into(), hit_mod: 1, casting_mod: 0, morale_mod: 0, def_mod: 0, move_mod: 0, rush_in: 0,
        grants_rule: String::new(), scope: String::new(), beneficiary: "attackers".into(), duration: "game".into(), model: false,
    }]);
}

#[test]
fn intent_teleport_moves_joined_chain_emits_line_and_refuses_building() {
    let i = crate::IN2M;
    let (mut st, statics) = beat_scene("gf", "daemons_of_change", &["Teleport"], 1);
    // Attach hero `ah` (1 model at z=1 in) to host `a` (1 model at origin) so the chain has two units.
    st.attached = Rc::new(vec![vec![1], Vec::new(), Vec::new(), Vec::new()]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[1] = vec![[0.0, 0.0, 1.0 * i]];
    st.alive[1] = 1;
    st.wounds[1] = vec![3];
    Rc::make_mut(&mut st.radii)[1] = vec![0.0254];
    let to = [2.0 * i, 0.5 * i];

    let cell = |v: f64, n: f64| ((v / i / 3.0) + n / 2.0).floor() as u16;
    let board = |solid: bool| {
        let mut p = PlainTerrain {
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: i },
            tiers: Some(TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in: vec![0.0; 384], ladders: vec![], stairs: vec![] }),
            ..Default::default()
        };
        if solid {
            p.solid_cells = vec![cell(to[1], 16.0) * 24 + cell(to[0], 24.0)];
        }
        Terrain::build(&p)
    };

    // Open board: ADVANCE intent with teleport destination moves host + joined hero by the centroid delta.
    let intent = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some(to) };
    let (after, lines, landings) = run_done(&statics, &st, &board(false), vec![Input::Begin, intent.clone()]);
    assert!((after.positions[0][0][0] - to[0]).abs() < 1e-6 && (after.positions[0][0][2] - to[1]).abs() < 1e-6, "host moved to {to:?}: {:?}", after.positions[0]);
    assert!((after.positions[1][0][0] - to[0]).abs() < 1e-6 && (after.positions[1][0][2] - (1.0 * i + to[1])).abs() < 1e-6, "joined hero shifted rigidly: {:?}", after.positions[1]);
    let delta = delta_of(&st, &after);
    let host_delta = delta.iter().find(|d| d.key == "a").expect("host delta");
    assert!(host_delta.teleport_used && host_delta.moved);
    assert!(delta.iter().any(|d| d.key == "ah" && d.moved), "joined hero moved in delta");
    assert_eq!(landings.iter().filter(|l| !l.moved_to.is_empty()).count(), 2, "chain moved_to landings emitted");
    let want_line = format!("a: Teleport repositions within 3\" \u{2014} landing centroid ({:.2}, {:.2}) m", to[0], to[1]);
    assert!(lines.iter().any(|l| l.rule == "teleport" && l.category == Category::General && l.text == want_line), "missing teleport line: {lines:?}");

    // Building at destination: refused cleanly (positions unchanged, teleport_used false, refusal line emitted).
    let (blocked, b_lines, b_landings) = run_done(&statics, &st, &board(true), vec![Input::Begin, intent]);
    assert_eq!(blocked.positions[0], st.positions[0], "host stays off building");
    assert_eq!(blocked.positions[1], st.positions[1], "hero stays off building");
    assert!(!blocked.teleport_used[0]);
    assert!(b_landings.is_empty());
    assert!(b_lines.iter().any(|l| l.rule == "teleport" && l.text == "a: Teleport keeps its position - a building is impassable"), "missing refusal line: {b_lines:?}");

    // Teleport on HOLD is refused (Ethereal on HOLD succeeds); teleport: None moves nothing; NaN is refused.
    let hold_tp = Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some(to) };
    let (hold_after, _, _) = run_done(&statics, &st, &board(false), vec![Input::Begin, hold_tp.clone()]);
    assert!(!hold_after.teleport_used[0] && hold_after.positions[0] == st.positions[0], "Teleport refuses HOLD");

    let (eth_st, eth_statics) = beat_scene("aof", "ghostly_undead", &["Ethereal"], 1);
    let (eth_after, eth_lines, _) = run_done(&eth_statics, &eth_st, &board(false), vec![Input::Begin, hold_tp]);
    assert!(eth_after.teleport_used[0], "Ethereal fires on HOLD");
    assert!(eth_lines.iter().any(|l| l.rule == "teleport" && l.text.contains("Ethereal repositions within 6\"")), "{eth_lines:?}");

    let no_tp = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let (plain_after, plain_lines, _) = run_done(&statics, &st, &board(false), vec![Input::Begin, no_tp]);
    assert_eq!(plain_after.positions[0], st.positions[0]);
    assert!(!plain_after.teleport_used[0] && plain_lines.is_empty());

    let bad = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some([f64::NAN, 0.0]) };
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
    assert!(matches!(step_activation(&statics, &st, "a", &Terrain::default(), seams, &[Input::Begin, bad], true), ActStep::Refused { index: 1, .. }));

    // A non-acting unit that already had teleport_used=true before this activation must not report teleport_used=true in delta.
    let mut prior = st.clone();
    prior.teleport_used[2] = true;
    let shoot_b = Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let (shot_after, _, _) = run_done(&statics, &prior, &board(false), vec![Input::Begin, shoot_b]);
    let b_delta = delta_of(&prior, &shot_after);
    assert!(b_delta.iter().all(|d| d.key != "b" || !d.teleport_used), "non-acting unit keeps prior latch without firing delta teleport_used: {b_delta:?}");
}

#[test]
fn repeat_round_teleport_reports_delta_teleport_used_even_when_prior_latch_was_true() {
    let i = crate::IN2M;
    let (mut st, statics) = beat_scene("gf", "daemons_of_change", &["Teleport"], 1);
    // Simulate round 2+: prior round left teleport_used[0] == true on the captured board before activation start.
    st.teleport_used[0] = true;
    let to = [2.0 * i, 0.5 * i];
    let intent = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some(to) };
    let (after, _, _) = run_done(&statics, &st, &Terrain::default(), vec![Input::Begin, intent]);
    assert!(after.teleport_used[0], "repeat-round teleport sets the latch");
    let delta = delta_of(&st, &after);
    let host_delta = delta.iter().find(|d| d.key == "a").expect("host delta");
    assert!(host_delta.teleport_used, "repeat-round teleport must report teleport_used=true even when before.teleport_used was true");
    let mut stripped = after.clone();
    stripped.beat_teleported.clear();
    assert_eq!(crate::io::plain_of(&after), crate::io::plain_of(&stripped), "plain_of ignores beat_teleported");

    // Zero-displacement repeat-round teleport still emits a delta row with teleport_used=true via the guard.
    let same = [st.positions[0][0][0], st.positions[0][0][2]];
    let same_intent = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some(same) };
    let (same_after, _, _) = run_done(&statics, &st, &Terrain::default(), vec![Input::Begin, same_intent]);
    let same_delta = delta_of(&st, &same_after);
    let same_host = same_delta.iter().find(|d| d.key == "a").expect("zero-shift repeat teleport must still emit a delta row");
    assert!(same_host.teleport_used, "zero-shift repeat teleport reports teleport_used=true");

    // Negative control: prior latch true, next round HOLD without teleporting must not report teleport_used=true or a spurious row.
    let hold_no_tp = Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let (hold_after, _, _) = run_done(&statics, &st, &Terrain::default(), vec![Input::Begin, hold_no_tp]);
    assert!(!hold_after.teleport_used[0], "activation start clears stale latch");
    let hold_delta = delta_of(&st, &hold_after);
    assert!(hold_delta.iter().all(|d| d.key != "a"), "clearing stale latch without teleporting emits no spurious row: {hold_delta:?}");
}

#[test]
fn proposed_teleport_veto_keeps_the_board_and_the_stamp() {
    let (st, statics) = beat_scene("gf", "daemons_of_change", &["Teleport"], 1);
    let table = crate::sim::TeleportClearance { discs: vec![([0.05, 0.0], 0.03)], ..Default::default() };
    let space = Input::TeleportSpace { from: [0.0; 3], table, who: Vec::new() };
    for to in [[0.05, 0.0], [0.0, 0.08]] {
        let intent = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some(to) };
        let (after, lines, landings) = run_done(&statics, &st, &Terrain::default(), vec![Input::Begin, space.clone(), intent.clone()]);
        assert_eq!(after.positions, st.positions);
        assert!(after.beat_teleported.is_empty() && !after.teleport_used[0] && landings.is_empty());
        assert!(lines.iter().any(|l| l.rule == "teleport" && l.text.contains("keeps its position")));
        // Recorded centroids carry no live geometry and still replay verbatim.
        let (old, _, _) = run_done(&statics, &st, &Terrain::default(), vec![Input::Begin, intent]);
        assert_eq!(old.beat_teleported, [0]);
    }
}

#[test]
fn live_charge_tests_contact_after_the_landing_but_checks_the_walk_separately() {
    let (st, statics) = beat_scene("gf", "daemons_of_change", &["Teleport"], 1);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, hero_attach: true, ..Seams::default() };
    let charge = |walk: f64, land: f64, blocked: bool| {
        let mut table = crate::sim::TeleportClearance::default();
        if blocked { table.discs.push(([(land * crate::IN2M) as f32, 0.0], 0.01)); }
        let x = walk * crate::IN2M;
        let t = [
            Input::Begin,
            Input::Placed { at: vec![[x, 0.0, 0.0]], trails: vec![], pose: None, free: false },
            Input::TeleportSpace { from: [x as f32, 0.0, 0.0], table, who: Vec::new() },
            Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true,
                no_defender_step: true, teleport: Some([land * crate::IN2M, 0.0]) },
        ];
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true)
    };
    // Two 1-inch radii, enemy at 8. The end of the walk is short of contact.
    let result = charge(3.0, 6.0, false);
    assert!(!matches!(result, ActStep::Refused { .. }), "{result:?}");
    for result in [charge(3.0, 6.0, true), charge(2.0, 6.0, false), charge(3.0, 4.0, false), charge(6.0, 3.0, false)] {
        assert!(matches!(result, ActStep::Refused { ref reason, .. } if reason.contains("contact")), "{result:?}");
    }
    assert!(matches!(charge(13.0, 10.0, false), ActStep::Refused { reason, .. } if reason.contains("allowance")));
}

#[test]
fn speed_debuff_move_the_walk_before_teleport_spends_the_mark() {
    for walk in [0., 3.] {
        move_with_hop(walk, false);
    }
    move_with_hop(0., true);
}

fn move_with_hop(walk: f64, exited: bool) {
    let (mut st, statics) = beat_scene("gf", "daemons_of_change", &["Teleport"], 1);
    st.command_epoch = 247;
    st.mark_speed_debuff(0, crate::mods::SpeedDebuff(0, 1));
    let seams = Seams { rules_epoch: 247, tray_exact: true, hero_attach: true, ..Seams::default() };
    let x = walk * crate::IN2M;
    let mut t = vec![Input::Begin];
    let (kind, charge) = if exited {
        t.push(Input::Exited);
        (ADVANCE, None)
    } else {
        st.positions[2][0][0] = x + 5. * crate::IN2M;
        (CHARGE, Some("b".into()))
    };
    t.extend([
        Input::Placed { at: vec![[x, 0., 0.]], trails: vec![], pose: None, free: false },
        Input::TeleportSpace { from: [x as f32, 0., 0.], table: Default::default(), who: Vec::new() },
        Input::Intent { kind, shoot: None, split: None, charge, no_step: true,
            no_defender_step: true, teleport: Some([x + 3. * crate::IN2M, 0.]) },
    ]);
    for _ in 0..32 {
        match step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![4; faces])),
            ActStep::Done { state, lines, .. } => {
                assert_eq!(state.beat_teleported, [0]);
                assert_eq!(state.speed_debuff[0].is_empty(), exited || walk > 0.);
                assert_eq!(lines.iter().filter(|l| l.rule == "speed_debuff").count(), usize::from(exited || walk > 0.));
                return;
            }
            other => panic!("{other:?}"),
        }
    }
    panic!("move did not finish");
}

/// A placed walk within the table's drop floor is no move, also when a landing was offered after it and refused: the marks stay as they
/// were, at the unit and its Hero. Older games count it from half a millimetre on. With no landing in play it was a Hold all along.
#[test]
fn a_walk_within_the_drop_floor_leaves_the_marks() {
    use crate::acts::PENDING_EPOCH_WALK_FLOOR as NEW;
    let run = |walk: f64, hero: f64, hop: bool, epoch: u32| {
        let (mut st, statics) = beat_scene("gf", "daemons_of_change", &["Teleport"], 1);
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        (st.round, st.moved_round, st.act_moved_round) = (3, vec![2, 1, -1, -1], vec![1, -1, -1, -1]);
        let i = crate::IN2M;
        let two = |x: f64| vec![[x * i, 0.0, 0.0], [x * i, 0.0, 2.4 * i]];   // the Hero's two models, clear of each other
        st.positions[1] = two(-3.0);
        let mut t = vec![Input::Begin, Input::Placed { at: [vec![[walk * i, 0.0, 0.0]], two(hero - 3.0)].concat(), trails: vec![], pose: None, free: false }];
        if hop {   // a building stands where it would land
            t.push(Input::TeleportSpace { from: [(walk * i) as f32, 0.0, 0.0], table: crate::sim::TeleportClearance { discs: vec![([0.05, 0.0], 0.03)], ..Default::default() }, who: Vec::new() });
        }
        t.push(Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: true, no_defender_step: true, teleport: hop.then_some([0.05, 0.0]) });
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
        for _ in 0..32 {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true) {
                ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![4; faces])),
                ActStep::Done { state, lines, .. } => {
                    assert_eq!(lines.iter().any(|l| l.rule == "teleport" && l.text.contains("keeps its position")), hop, "fixture: {lines:?}");
                    let at = if hop || walk > 0.1 { walk * i } else { 0.0 };
                    assert!((state.positions[0][0][0] - at).abs() < 1e-6, "fixture: {walk} {hero} {hop} {epoch}: {:?}", state.positions[..2].to_vec());
                    return [0, 1].map(|u| (state.moved_round[u], state.act_moved_round[u]));
                }
                other => panic!("{other:?}"),
            }
        }
        panic!("did not finish");
    };
    let (stood, went) = ([(2, 1), (1, -1)], [(3, 3); 2]);
    for (walk, hero, hop, epoch, marks) in [
        (0.05, 0.05, true, NEW, stood), (0.2, 0.0, true, NEW, went), (0.0, 0.2, true, NEW, went), (0.05, 0.05, true, NEW - 1, went),
        (0.05, 0.05, false, NEW, stood), (0.05, 0.05, false, NEW - 1, stood), (0.2, 0.0, false, NEW, went),
    ] {
        assert_eq!(run(walk, hero, hop, epoch), marks, "{walk} inch, Hero {hero}, landing refused: {hop}, epoch {epoch}");
    }
}
