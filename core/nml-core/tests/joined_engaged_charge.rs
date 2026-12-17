//! Pre-charge board fixtures where a joined unit charges into base contact with its target and
//! its attached hero lands within 1" of that same target (GF/AoF Core Rules v3.6.1, Heroes
//! joining units).
//!
//! Each fixture holds the verbatim header and pre-charge activation line from a stock arena game
//! (`gf_s7`, `gf_s13`, `aof_s20`). The test runs the move door's exact charge landing pipeline
//! (`charge_move` -> `snap_charge` -> `table_charge_close_in` with legality revert ->
//! `legal::move_new_illegal`):
//! - Below `PENDING_EPOCH_JOINED_ENGAGED` (163), the move door still refuses all three charges
//!   with `enemy_within_1in` on the attached hero (byte-identical legacy behaviour).
//! - From `PENDING_EPOCH_JOINED_ENGAGED` (163), the joined formation counts as one engaged unit
//!   and all three charges land legally.

use nml_core::acts::{read_acts, CURRENT_RULES_EPOCH, PENDING_EPOCH_JOINED_ENGAGED};
use nml_core::mv::close_in::table_charge_close_in;
use nml_core::mv::legal::{self, Illegal};
use nml_core::mv::step::{Landing, MoveRules};
use nml_core::mv::FAST_PLANNER_GUARD;
use nml_core::state::State;
use nml_core::terrain::Terrain;
use serde_json::Value;
use std::io::Cursor;

const GF_S7: &str = include_str!("fixtures/joined_engaged_gf_s7.jsonl");
const GF_S13: &str = include_str!("fixtures/joined_engaged_gf_s13.jsonl");
const AOF_S20: &str = include_str!("fixtures/joined_engaged_aof_s20.jsonl");

struct ChargeFixture {
    state: State,
    terrain: Terrain,
    host: usize,
    hero: usize,
    target: usize,
    band_in: f64,
}

fn load_fixture(raw: &str, label: &str) -> ChargeFixture {
    let corpus = read_acts(Cursor::new(raw), label).expect("valid act dump fixture");
    assert_eq!(corpus.acts.len(), 1, "{label}: expected one pre-charge act");
    let state = corpus.acts[0].state.clone();
    let act_line: Value = serde_json::from_str(raw.lines().nth(1).expect("act line")).expect("valid act json");
    let action = &act_line["pick"]["action"];
    let host_key = action["unit"].as_str().expect("charger unit key");
    let target_key = action["charge"].as_str().expect("charge target key");
    let host = state.roster.index[host_key];
    let target = state.roster.index[target_key];
    let attached = &state.attached[host];
    assert_eq!(attached.len(), 1, "{label}: expected one attached hero");
    let hero = attached[0];
    let band_in = act_line["state"]["units"][host_key]["bands"]["charge"]
        .as_f64()
        .unwrap_or(12.0);
    ChargeFixture { state, terrain: corpus.terrain, host, hero, target, band_in }
}

/// Mirror `nml-core-godot`'s `movecall::charge_landing` + `movecall::unit_move_of` legality check
/// on the pre-charge state at `rules_epoch`.
fn move_door_charge(fx: &ChargeFixture, rules_epoch: u32) -> (Landing, Vec<Illegal>) {
    let mut land = MoveRules { rules_epoch }
        .charge_move(&fx.state, &fx.terrain, fx.host, fx.target, fx.band_in, true, true, FAST_PLANNER_GUARD)
        .expect("charge_move solves");
    land.snap_charge(&fx.state, fx.target, rules_epoch);
    let before = land.end.clone();
    let mut landed = fx.state.clone();
    for (m, p) in land.movers.iter().zip(&land.end) {
        landed.positions[m.unit][m.model] = [f64::from(p[0]), f64::from(p[1]), f64::from(p[2])];
    }
    let origins: Vec<[f64; 3]> = land.movers.iter().map(|m| fx.state.positions[m.unit][m.model]).collect();
    if let Some((n, out)) = table_charge_close_in(
        &landed,
        &fx.terrain,
        fx.host,
        fx.target,
        &origins,
        land.budget_in,
        rules_epoch,
    ) {
        if n > 0 {
            for (m, p) in land.movers.iter().zip(land.end.iter_mut()) {
                let q = out.positions[m.unit][m.model];
                *p = [q[0] as f32, q[1] as f32, q[2] as f32];
            }
            if !legal::move_new_illegal(&fx.state, &fx.terrain, &land, true, false, rules_epoch)
                .1
                .is_empty()
            {
                land.end = before;
            }
        }
    }
    let (_, illegal) = legal::move_new_illegal(&fx.state, &fx.terrain, &land, true, false, rules_epoch);
    (land, illegal)
}

fn assert_refused_below_and_legal_at_163(raw: &str, label: &str, expected_by_in: f64) {
    let fx = load_fixture(raw, label);

    // Pre-charge board is clean at both legs: the joined unit starts well outside 1" of all enemies.
    assert_eq!(
        legal::rest_illegal(&fx.state, &fx.terrain, &[fx.host, fx.hero], PENDING_EPOCH_JOINED_ENGAGED - 1),
        vec![],
        "{label}: pre-charge board should be clean below 163"
    );
    assert_eq!(
        legal::rest_illegal(&fx.state, &fx.terrain, &[fx.host, fx.hero], PENDING_EPOCH_JOINED_ENGAGED),
        vec![],
        "{label}: pre-charge board should be clean at 163"
    );

    // Below PENDING_EPOCH_JOINED_ENGAGED: legacy refusal on the attached hero is unchanged.
    for old_epoch in [CURRENT_RULES_EPOCH, PENDING_EPOCH_JOINED_ENGAGED - 1] {
        let (_, illegal) = move_door_charge(&fx, old_epoch);
        assert_eq!(
            illegal.len(),
            1,
            "{label} @ epoch {old_epoch}: expected single enemy_within_1in refusal, got {illegal:?}"
        );
        let hit = &illegal[0];
        assert_eq!(
            (hit.unit, hit.model, hit.kind, hit.other),
            (fx.hero, 0, "enemy_within_1in", Some((fx.target, 0))),
            "{label} @ epoch {old_epoch}: unexpected illegal entry {hit:?}"
        );
        assert!(
            (hit.by_in - expected_by_in).abs() < 1e-3,
            "{label} @ epoch {old_epoch}: expected by_in ~ {expected_by_in:.4}, got {:.6}",
            hit.by_in
        );
    }

    // At PENDING_EPOCH_JOINED_ENGAGED (163): the joined unit's host is in base contact with the
    // charge target, so the attached hero counts as engaged and the move door accepts the landing.
    let (_, illegal_163) = move_door_charge(&fx, PENDING_EPOCH_JOINED_ENGAGED);
    assert_eq!(
        illegal_163,
        vec![],
        "{label} @ epoch {PENDING_EPOCH_JOINED_ENGAGED}: joined charge should be legal, got {illegal_163:?}"
    );
}

#[test]
fn gf_s7_bot_swarms_joined_hero_charge_is_legal_at_epoch_163() {
    assert_refused_below_and_legal_at_163(GF_S7, "gf_s7", 0.5884);
}

#[test]
fn gf_s13_bot_swarms_joined_hero_charge_is_legal_at_epoch_163() {
    assert_refused_below_and_legal_at_163(GF_S13, "gf_s13", 0.8080);
}

#[test]
fn aof_s20_waheni_hunters_joined_hero_charge_is_legal_at_epoch_163() {
    assert_refused_below_and_legal_at_163(AOF_S20, "aof_s20", 0.0155);
}
