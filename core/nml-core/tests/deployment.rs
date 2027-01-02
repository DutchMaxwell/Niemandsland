//! NML-1152 step 2 — the Rust roll-off against the table's own pregame dumps.
//!
//! `tools/pregame_dump.gd` records every roll-off attempt, the winner, the deploy
//! order and the per-side seed values for 100 seeds straight off the real harness.
//! This test replays ALL of them draw-for-draw: same game-stream seed, same tie
//! re-roll law, same seed+slot split. The committed extract carries only the
//! pregame stream fields — the raw dumps live outside the repo (they embed host
//! army paths) and a re-extract of all 100 raw dumps validated every invariant
//! (opener == winner of the last attempt, deploy_order == [winner, other],
//! seed_value == seed + slot) before this file was written.

use nml_core::deployment::{self, roll_off_traced, UnitSpec};
use nml_core::rng::GodotRng;

fn fixtures() -> Vec<serde_json::Value> {
    serde_json::from_str(include_str!("fixtures/pregame_roll_off.json")).expect("fixture parses")
}

#[test]
fn roll_off_replays_every_table_dump_bit_exact() {
    let dumps = fixtures();
    assert!(dumps.len() >= 20, "need the 100-dump corpus, got {}", dumps.len());
    for d in &dumps {
        let seed = d["seed"].as_i64().unwrap();
        let want_attempts: Vec<(i64, i64)> = d["attempts"]
            .as_array().unwrap().iter()
            .map(|a| (a[0].as_i64().unwrap(), a[1].as_i64().unwrap()))
            .collect();
        let want_opener = d["opener"].as_i64().unwrap();
        let want_order: Vec<i64> = d["deploy_order"]
            .as_array().unwrap().iter()
            .map(|v| v.as_i64().unwrap()).collect();

        // The game stream, exactly as arena_match.gd:373 seeds it before the roll-off.
        let mut rng = GodotRng::new(seed);
        let ro = roll_off_traced(&mut rng);

        assert_eq!(ro.attempts, want_attempts, "seed {}: dice sequence", seed);
        assert_eq!(ro.winner, want_opener, "seed {}: winner", seed);
        // The seeded door's stream (the core seeds it from the bare seed) replays the same dumps.
        let seeded = deployment::roll_off_seeded(seed);
        assert_eq!(seeded.attempts, want_attempts, "seed {}: seeded dice sequence", seed);
        assert_eq!(seeded.winner, want_opener, "seed {}: seeded winner", seed);
        assert_eq!(deployment::deploy_order(ro.winner), want_order[..], "seed {}: deploy order", seed);
        for slot in [1, 2] {
            let want = d["side_seed_values"][&slot.to_string()].as_i64().unwrap();
            assert_eq!(deployment::side_seed_value(seed, slot), want, "seed {} side {}", seed, slot);
        }
    }
}

/// NML-1152 step 3 — the per-side deploy-stream DRAW PHASES against the table's
/// own dumps: transport fill → split_into_groups → assign_sections, replayed in
/// `deploy_begin`'s exact order (solo_controller.gd:8944-8945 fresh rng,
/// :8957-8976 fill, :8986 groups, :8987 sections; ai_deployment.gd:15-43).
/// The extract generator reconstructed each side's `all_units` in list order
/// (attached heroes excluded, ambush-reserve units at their list positions) and
/// asserted: seed_value == seed + slot, dump-unit sections in 1..3, the
/// units+reserved name multiset equals the non-joined list entries, no name
/// appears in BOTH units and reserved, and the interleave's deployment ids come
/// out contiguous 0..n-1. Step 3b re-keyed the dump by unit id
/// (solo_controller.gd:9160/:9166 `unit_id`), so duplicate display names can no
/// longer collide — every section is comparable (the v1 fixture carried 8
/// name-skipped null sections over 4 sides, e.g. seed 56).
///
/// placement_order is step 3b: replayed against the dumps' own `placement_order`
/// in the test below.
#[test]
fn draw_phases_replay_every_table_dump_bit_exact() {
    let dumps: Vec<serde_json::Value> = serde_json::from_str(include_str!(
        "fixtures/pregame_draw_phases.json"
    ))
    .expect("fixture parses");
    assert!(dumps.len() >= 20, "need the 100-dump corpus, got {}", dumps.len());
    let mut total_checked = 0usize;
    for d in &dumps {
        let seed = d["seed"].as_i64().unwrap();
        for slot in ["1", "2"] {
            let sd = &d["sides"][slot];
            let rows = sd["units"].as_array().unwrap();
            let specs: Vec<UnitSpec> = rows
                .iter()
                .map(|r| UnitSpec {
                    key: r[0].as_str().unwrap().to_string(),
                    scout: r[1].as_bool().unwrap(),
                    ambush: r[2].as_bool().unwrap(),
                    transport_capacity: 0,
                    ..Default::default()
                })
                .collect();
            let caps: Vec<i64> = specs.iter().map(|s| s.transport_capacity).collect();

            // The fresh per-side stream (solo_controller.gd:8944-8945), phases in
            // deploy_begin's exact order.
            let mut rng = GodotRng::new(sd["seed_value"].as_i64().unwrap());
            let fills = deployment::transport_fill(&caps, &mut rng);
            let fill_names: Vec<(String, String)> = fills
                .iter()
                .map(|&(t, c)| (specs[t].key.clone(), specs[c].key.clone()))
                .collect();
            let want_fills: Vec<(String, String)> = sd["fills"]
                .as_array().unwrap().iter()
                .map(|f| (f[0].as_str().unwrap().to_string(), f[1].as_str().unwrap().to_string()))
                .collect();
            assert_eq!(fill_names, want_fills, "seed {seed} side {slot}: fills");

            let groups = deployment::split_into_groups(specs.len(), &mut rng);
            assert_eq!(groups.len(), 3, "seed {seed} side {slot}: 3 groups");
            let sections = deployment::assign_sections(groups.len(), &mut rng);
            let mut section_of = vec![0i64; specs.len()];
            for (g, members) in groups.iter().enumerate() {
                for &i in members {
                    section_of[i] = sections[g];
                }
            }
            let mut checked = 0u32;
            for (i, row) in rows.iter().enumerate() {
                if specs[i].ambush {
                    assert!(row[3].is_null(), "seed {seed} side {slot}: reserved row {i}");
                    continue;
                }
                assert_eq!(
                    section_of[i],
                    row[3].as_i64().unwrap(),
                    "seed {seed} side {slot}: unit {i} ({}) section",
                    specs[i].key
                );
                checked += 1;
            }
            total_checked += checked as usize;
        }
    }
    assert_eq!(total_checked, 1060, "pinned section comparisons across the corpus");
}

/// NML-1152 step 3b — placement_order (ai_deployment.gd:54-67, called at
/// solo_controller.gd:9038) against the table's own dumps. The dumps record the
/// FINAL placement records in arrival order (main queue drained fully, then the
/// scout queue — solo_controller.gd:9036-9042, :9071-9083, :9195-9198), which IS
/// the table's deploy sequence. Replays the full prologue (fill → groups →
/// sections) on the fresh per-side stream, then placement_order on the SAME rng,
/// and requires the index→key sequence to match bit-exact per side.
/// Caveat (corpus can't pin it): an EMPTY side would early-return before any
/// draw in deploy_begin (solo_controller.gd:8984-8985) — no such side exists in
/// the corpus; do not "fix" the replay for it.
#[test]
fn placement_order_replays_every_table_dump_bit_exact() {
    let dumps: Vec<serde_json::Value> = serde_json::from_str(include_str!(
        "fixtures/pregame_draw_phases.json"
    ))
    .expect("fixture parses");
    assert!(dumps.len() >= 20, "need the 100-dump corpus, got {}", dumps.len());
    let mut sides_checked = 0usize;
    for d in &dumps {
        for slot in ["1", "2"] {
            let sd = &d["sides"][slot];
            let rows = sd["units"].as_array().unwrap();
            let specs: Vec<UnitSpec> = rows
                .iter()
                .map(|r| UnitSpec {
                    key: r[0].as_str().unwrap().to_string(),
                    scout: r[1].as_bool().unwrap(),
                    ambush: r[2].as_bool().unwrap(),
                    transport_capacity: 0,
                    ..Default::default()
                })
                .collect();
            let caps: Vec<i64> = specs.iter().map(|s| s.transport_capacity).collect();

            let mut rng = GodotRng::new(sd["seed_value"].as_i64().unwrap());
            let _ = deployment::transport_fill(&caps, &mut rng);
            let _ = deployment::split_into_groups(specs.len(), &mut rng);
            let _ = deployment::assign_sections(3, &mut rng);
            let order = deployment::placement_order(&specs, &mut rng);
            let got: Vec<&str> = order.iter().map(|&i| specs[i].key.as_str()).collect();
            let want: Vec<&str> = sd["placement_order"]
                .as_array().unwrap().iter()
                .map(|v| v.as_str().unwrap()).collect();
            assert_eq!(got, want, "seed {} side {}: placement order", d["seed"], slot);
            sides_checked += 1;
        }
    }
    assert_eq!(sides_checked, 200, "pinned sides across the corpus");
}

/// The scout/ambush law where the corpus cannot (0 scout units in the lists):
/// same seed and input as the table's own GDScript test
/// (test/ai_deployment_test.gd:48-65) — ambush excluded, the two scouts occupy
/// the LAST two slots in either order.
#[test]
fn placement_order_scouts_last_ambush_excluded() {
    let specs = vec![
        UnitSpec { key: "a".into(), ..Default::default() },
        UnitSpec { key: "s1".into(), scout: true, ..Default::default() },
        UnitSpec { key: "b".into(), ..Default::default() },
        UnitSpec { key: "amb".into(), ambush: true, ..Default::default() },
        UnitSpec { key: "s2".into(), scout: true, ..Default::default() },
    ];
    let order = deployment::placement_order(&specs, &mut GodotRng::new(3));
    assert_eq!(order.len(), 4, "ambush excluded (reserve)");
    assert!(order.iter().all(|&i| specs[i].key != "amb"));
    let tail: Vec<&str> = order[2..].iter().map(|&i| specs[i].key.as_str()).collect();
    assert!(tail.contains(&"s1") && tail.contains(&"s2"), "scouts last: {tail:?}");
}

/// The transport fill's draw law, pinned where the corpus cannot (no transports
/// in the lists): one `randi_range(0, len-1)` draw per pop and the final pop
/// (a single candidate left) draws NOTHING — the engine's equal-bounds fast
/// path that rng.rs::randi_range now mirrors.
#[test]
fn transport_fill_draw_law_final_pop_draws_nothing() {
    let mut rng = GodotRng::new(1234);
    let fills = deployment::transport_fill(&[2, 0, 0, 0], &mut rng);
    // Cargo limit 2 → 2 loads, but the pool DRAINS fully: 3 pops, the third
    // being randi_range(0, 0) — no draw.
    assert_eq!(fills.len(), 2);
    assert!(fills.iter().all(|&(t, _)| t == 0));
    let mut mirror = GodotRng::new(1234);
    let _ = mirror.randi_range(0, 2); // pop 1 of 3
    let _ = mirror.randi_range(0, 1); // pop 2 of 3
    // pop 3: randi_range(0, 0) — consumes nothing.
    assert_eq!(rng.state_i64(), mirror.state_i64(), "final pop must draw nothing");
}

/// P-3 drop list: an attached hero and a dead unit are never a candidate or a drop; a transport stays a candidate
/// even with units riding in it; cargo already riding is no candidate and no drop; after the fill the loaded unit
/// leaves the drop list.
#[test]
fn side_units_fill_candidates_and_own_drops() {
    use deployment::SideUnit;
    let u = |alive, attached, riding, capacity| SideUnit { alive, attached, riding, capacity, ..SideUnit::default() };
    let side = [
        u(true, false, false, 0),  // 0 a squad
        u(true, true, false, 0),   // 1 a joined hero
        u(false, false, false, 0), // 2 destroyed
        u(true, false, false, 6),  // 3 a transport
        u(true, false, true, 0),   // 4 cargo already riding
        u(true, false, true, 4),   // 5 a transport riding in a transport
    ];
    assert_eq!(deployment::fill_candidates(&side), vec![0, 3, 5]);
    assert_eq!(deployment::own_drops(&side), vec![0, 3]);
    let mut after = side;
    after[0].riding = true; // the fill loaded the squad
    assert_eq!(deployment::own_drops(&after), vec![3]);
    assert!(deployment::fill_candidates(&[]).is_empty() && deployment::own_drops(&[]).is_empty());
}

/// The Scout set-aside (`_solo_deploy_begin_side`'s old filter): alive, Scout, not joined, not already in reserve; a
/// Scout riding a transport is still held back (the table never asked whether it rides).
#[test]
fn scouts_set_aside_keeps_living_unjoined_scouts_out_of_reserve() {
    use deployment::SideUnit;
    let u = |alive, attached, scout, reserved| SideUnit { alive, attached, scout, reserved, ..SideUnit::default() };
    let mut riding = u(true, false, true, false);
    riding.riding = true;
    let side = [
        u(true, false, true, false),  // 0 a Scout squad: held back
        u(true, false, false, false), // 1 no Scout
        u(false, false, true, false), // 2 a destroyed Scout
        u(true, true, true, false),   // 3 a joined Scout hero: deploys with its host
        u(true, false, true, true),   // 4 a Scout already set aside in Ambush
        riding,                       // 5 a Scout riding a transport
    ];
    assert_eq!(deployment::scouts_set_aside(&side), vec![0, 5]);
    assert!(deployment::scouts_set_aside(&[]).is_empty());
}

/// D7 — the Ambush set-aside (`set_aside_human_ambush` and `_set_aside_offtable_ambush`'s old filters): alive, the
/// reserve claim, not joined, not riding a transport (S1.5: cargo rides its transport), not held, not deployed.
#[test]
fn ambush_set_aside_holds_back_living_unplaced_claimants_only() {
    use deployment::SideUnit;
    let u = |alive, attached, riding, reserved, deployed| SideUnit {
        alive, attached, riding, reserved, deployed, ambush: true, ..SideUnit::default()
    };
    let side = [
        u(true, false, false, false, false),  // 0 an Ambush squad on its tray: set aside
        SideUnit { ambush: false, ..u(true, false, false, false, false) }, // 1 no claim
        u(false, false, false, false, false), // 2 destroyed
        u(true, true, false, false, false),   // 3 a joined hero: deploys with its host
        u(true, false, true, false, false),   // 4 riding a transport: cargo
        u(true, false, false, true, false),   // 5 already held
        u(true, false, false, false, true),   // 6 deployed on the table
    ];
    assert_eq!(deployment::ambush_set_aside(&side), vec![0]);
    assert!(deployment::ambush_set_aside(&[]).is_empty());
}

/// The main stage (`_deployed_count` / `_solo_human_main_units`' old filter): alive, not joined, not a Scout, not in
/// reserve; a unit riding a transport still counts (the table never asked whether it rides).
#[test]
fn main_stage_units_skip_scouts_joined_heroes_reserves_and_the_dead() {
    use deployment::SideUnit;
    let u = |alive, attached, scout, reserved| SideUnit { alive, attached, scout, reserved, ..SideUnit::default() };
    let mut riding = u(true, false, false, false);
    riding.riding = true;
    let side = [
        u(true, false, false, false), // 0 a squad: main stage
        u(true, false, true, false),  // 1 a Scout: the Scout stage
        u(false, false, false, false), // 2 destroyed
        u(true, true, false, false),  // 3 a joined hero: deploys with its host
        u(true, false, false, true),  // 4 set aside in Ambush
        riding,                       // 5 riding a transport: still counts
    ];
    assert_eq!(deployment::main_stage_units(&side), vec![0, 5]);
    assert!(deployment::main_stage_units(&[]).is_empty());
}

/// DEPLOY-FILL-SPACES: the fill counts SPACES. A Transport(2) with two 3-space
/// squads (never fit) and two 1-space units (both fit) loads both singles on
/// every seed, on the same draws as the unit-count fill; an untransportable
/// unit (-1) never loads.
#[test]
fn transport_fill_by_spaces_loads_what_fits_on_the_same_draws() {
    for seed in [1_i64, 7, 42, 4711, 9001] {
        let mut rng = GodotRng::new(seed);
        let fills = deployment::transport_fill_spaces(&[2, 0, 0, 0, 0, 0], &[0, 3, 3, 1, 1, -1], &mut rng);
        let mut cargo: Vec<usize> = fills.iter().map(|&(_, c)| c).collect();
        cargo.sort_unstable();
        assert_eq!(cargo, vec![3, 4], "seed {seed}: both singles ride, the squads and the untransportable walk");
        let mut by_units = GodotRng::new(seed);
        let _ = deployment::transport_fill(&[2, 0, 0, 0, 0, 0], &mut by_units);
        assert_eq!(rng.state_i64(), by_units.state_i64(), "seed {seed}: the same draws as the unit-count fill");
    }
}

/// All needs 1 is the unit-count fill, pair for pair.
#[test]
fn transport_fill_by_spaces_with_unit_needs_is_the_unit_fill() {
    for seed in [3_i64, 99, 2024] {
        let caps = [3, 0, 0, 2, 0, 0, 0];
        let (mut a, mut b) = (GodotRng::new(seed), GodotRng::new(seed));
        assert_eq!(
            deployment::transport_fill_spaces(&caps, &[1; 7], &mut a),
            deployment::transport_fill(&caps, &mut b)
        );
    }
}

// ==== NML-1152 step 4a — the blocked-test geometry against the fixture dumps ====
//
// The 100 raw pregame dumps (50 boards, both seat orders) record each unit's
// FINAL spot after the table accepted it. The table only accepts a spot whose
// whole footprint passes probe + walls + cells, so the twin's portable subset
// (walls + cells; the probe is NOT portable, §4.3) must answer CLEAR for every
// recorded spot — with exactly two table-side escape hatches the fixture DOES
// allow asserting (both are `least_blocked_spot`, the ladder's last resort,
// which deliberately accepts blocked ground):
//   * zone-centre degenerate: a footprint whose margins cannot fit the 12"
//     zone at all never reaches a scan candidate, so `least_blocked_spot`
//     returns its INITIAL value, the zone centre (ai_deployment.gd:127,
//     `var best := zone.get_center()`) — deterministic from unit data alone;
//   * occupied-driven: earlier deployments crowded the search (occupied list +
//     wall-bisect marks) into a blocked-accepting landing — NOT reconstructible
//     without the slice-5 placement replay, so pinned by COUNT here.
// The dumps record NO rejected/blocked spots, so the BLOCKED half of the law
// is not assertable from this fixture. Boards: `board_seed_rule` — the arena
// autogen seeds the SAME map layouter with `layout_seed = 500000 + seed`
// (arena_match.gd:271-277; SchoolTerrain.generate mirrors it verbatim).

use std::collections::HashMap;

use nml_core::terrain::{PlainTerrain, Terrain};
use nml_core::IN2M;

fn spots_fixture() -> serde_json::Value {
    serde_json::from_str(include_str!("fixtures/pregame_deploy_spots.json")).expect("fixture parses")
}

fn board_of(cell_params: &serde_json::Value, v: &serde_json::Value) -> Terrain {
    // The extract stores cell_params ONCE (constant across all 50 boards) and
    // per-board cells only; the corpus banks carry no sandbox pieces and no
    // wall segments (walls default to empty via serde).
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": v["cells"],
        "sandbox": [],
        "cell_params": cell_params,
    }))
    .expect("plain terrain");
    Terrain::build(&plain)
}

/// FRONT_LINE zone geometry for the pinned 6x4 ft table (design §1: P1 at
/// z=-d/2, P2 at z=+d/2-12", full width): full width and the 12" depth band.
const ZONE_HALF_W: f64 = 0.9144;
const ZONE_DEPTH: f64 = 0.3048;

#[test]
fn blocked_law_replays_every_fixture_spot_clear() {
    let fx = spots_fixture();
    let boards: HashMap<i64, Terrain> = fx["boards"]
        .as_object().unwrap()
        .iter()
        .map(|(k, v)| (k.parse::<i64>().unwrap(), board_of(&fx["cell_params"], v)))
        .collect();
    let mut n = 0usize;
    let (mut clear, mut degenerate, mut crowded) = (0usize, 0usize, 0usize);
    for d in fx["dumps"].as_array().unwrap() {
        let board = boards.get(&(500000 + d["seed"].as_i64().unwrap())).expect("board for seed");
        for slot in ["1", "2"] {
            let (z_lo, z_hi) = if slot == "1" { (-0.6096, -0.3048) } else { (0.3048, 0.6096) };
            let z_centre = (z_lo + z_hi) / 2.0;
            for u in d["sides"][slot]["units"].as_array().unwrap() {
                n += 1;
                let spot = (u["spot"][0].as_f64().unwrap(), u["spot"][1].as_f64().unwrap());
                let base_r = u["base_r_m"].as_f64().unwrap();
                let flying = u["ignores_terrain"].as_bool().unwrap();
                let fp: Vec<(f64, f64)> = u["footprint"]
                    .as_array().unwrap().iter()
                    .map(|o| (o[0].as_f64().unwrap(), o[1].as_f64().unwrap()))
                    .collect();
                // probe_radius is only read for EMPTY footprints (regiments);
                // the corpus has none, so 0.0 never reaches the disc fallback.
                if !deployment::spot_blocked(board, spot, flying, 0.0, &fp, base_r) {
                    clear += 1;
                    continue;
                }
                let my = fp.iter().map(|o| o.1.abs()).fold(0.0f64, f64::max) + base_r;
                let mx = fp.iter().map(|o| o.0.abs()).fold(0.0f64, f64::max) + base_r;
                let cannot_fit = 2.0 * my > ZONE_DEPTH || 2.0 * mx > 2.0 * ZONE_HALF_W;
                let at_zone_centre = spot.0.abs() <= 2e-4 && (spot.1 - z_centre).abs() <= 2e-4;
                if at_zone_centre && cannot_fit {
                    degenerate += 1;
                    continue;
                }
                crowded += 1;
            }
        }
    }
    assert_eq!(n, 1060, "the full 100-dump corpus");
    assert_eq!(clear + degenerate + crowded, n);
    // Occupied-driven least_blocked landings in this corpus — seeds 28 s2
    // (Change Birdmen), 30 s2 (Warriors), 54 s2 (Change Mutated Cultists),
    // 65 s2 (Change Mutated Cultists), 2-4 blocked models each. The slice-5
    // placement replay (occupied list + bisect marks) is what pins them.
    assert_eq!(crowded, 4, "occupied-driven least_blocked landings (slice-5 scope)");
    eprintln!(
        "blocked replay: {n}/{n} recorded spots explained by the twin's cells+walls law \
         ({clear} fully clear, {degenerate} zone-centre degenerate [footprint cannot fit the 12\" zone], \
         {crowded} occupied-driven least_blocked)"
    );
}

/// The wall layer, pinned synthetically where the corpus cannot (all 50 fixture
/// boards carry ZERO wall segments): 2 cm clearance to a container/ruin wall,
/// endpoint behaviour included. The segment rides the board in WORLD METRES,
/// exactly the shape `TerrainOverlay.get_wall_segments_world()` flattens.
#[test]
fn wall_clearance_blocks_within_two_centimetres() {
    let fx = spots_fixture();
    let mut plain: PlainTerrain =
        serde_json::from_value(serde_json::json!({ "cells": [], "sandbox": [], "cell_params": fx["cell_params"] })).unwrap();
    plain.walls = vec![[[-0.5, 0.0], [0.5, 0.0]]];
    let board = Terrain::build(&plain);
    assert!(deployment::wall_blocked(&board, (0.0, 0.0)), "on the wall");
    assert!(deployment::wall_blocked(&board, (0.0, 0.015)), "1.5 cm off the wall");
    assert!(!deployment::wall_blocked(&board, (0.0, 0.025)), "2.5 cm off the wall");
    assert!(deployment::wall_blocked(&board, (0.51, 0.0)), "1 cm past the wall END");
    assert!(!deployment::wall_blocked(&board, (0.6, 0.0)), "10 cm past the wall end");
}

/// The class law pinned where the corpus under-exercises it: FOREST floors are
/// legal for walkers (cover placement doctrine) and DANGEROUS is legal for
/// Strider/Flying, while CONTAINER blocks both and RUINS only the flyer.
#[test]
fn cell_law_walker_vs_flying() {
    let fx = spots_fixture();
    let mut plain: PlainTerrain =
        serde_json::from_value(serde_json::json!({ "cells": [], "sandbox": [], "cell_params": fx["cell_params"] })).unwrap();
    // cells at grid indices (15+k, 15) → world-metre centres ((k+0.5) * 0.0762, 0.0762)
    plain.cells = vec![
        [16.0, 15.0, 2.0], // FOREST
        [17.0, 15.0, 4.0], // DANGEROUS
        [18.0, 15.0, 1.0], // RUINS
        [19.0, 15.0, 3.0], // CONTAINER
    ];
    let board = Terrain::build(&plain);
    let c = |k: f64| ((k + 0.5) * 0.0762, 0.5 * 0.0762);
    assert!(!deployment::cell_blocked(&board, c(1.0), false), "walker on FOREST is legal");
    assert!(deployment::cell_blocked(&board, c(2.0), false), "walker on DANGEROUS");
    assert!(!deployment::cell_blocked(&board, c(3.0), false), "walker on RUINS is legal");
    assert!(deployment::cell_blocked(&board, c(4.0), false), "walker on CONTAINER");
    assert!(!deployment::cell_blocked(&board, c(1.0), true), "flyer on FOREST is legal");
    assert!(!deployment::cell_blocked(&board, c(2.0), true), "flyer on DANGEROUS is legal");
    assert!(deployment::cell_blocked(&board, c(3.0), true), "flyer on RUINS");
    assert!(deployment::cell_blocked(&board, c(4.0), true), "flyer on CONTAINER");
}

/// The disc sampler's shape law (Bug 29): small base → the original 9-point
/// check; a large base densifies to half-cell resolution and appends the exact
/// edge ring, NOT de-duplicated. Hand-counted for r = 0.05: n = 2, the grid
/// keeps 12 non-zero points (|o| ≤ 0.0501 drops the far corners), + 1 centre
/// + 8 ring points = 21.
#[test]
fn disc_sampler_small_base_9_points_large_base_densifies() {
    let small = deployment::disc_sample_offsets(0.02);
    assert_eq!(small.len(), 9);
    assert_eq!(small[0], [0.0, 0.0]);
    let step_case = deployment::disc_sample_offsets(0.0381);
    assert_eq!(step_case.len(), 9, "r == one step stays on the 9-point check");
    let big = deployment::disc_sample_offsets(0.05);
    assert_eq!(big.len(), 21);
    assert_eq!(big[0], [0.0, 0.0]);
    let max_r = big.iter().map(|o| ((o[0] * o[0] + o[1] * o[1]) as f64).sqrt()).fold(0.0f64, f64::max);
    assert!(max_r <= 0.05 + 1e-4, "every sample inside the disc");
    let ring = &big[big.len() - 8..];
    assert_eq!(ring[0][0], 0.05f32, "the edge ring sits at the exact radius");
    let zero_count = big.iter().filter(|o| **o == [0.0, 0.0]).count();
    assert_eq!(zero_count, 1, "no zero duplicates: centre + ring non-zero");
}

/// `footprint_margins` (ai_deployment.gd:78-87): the per-axis Bug-19 law.
#[test]
fn footprint_margins_per_axis_from_real_footprint() {
    assert_eq!(deployment::footprint_margins(0.1, &[], 0.02), (0.1, 0.1));
    let fp = vec![(-0.069, 0.0), (0.023, 0.05)];
    let (mx, my) = deployment::footprint_margins(0.1, &fp, 0.02);
    assert!((mx - 0.089).abs() < 1e-12 && (my - 0.07).abs() < 1e-12);
}

// ==== NML-1152 step 4b — the adaptive deployment grid against the fixture ====
//
// The dump's `footprint` field IS the recorded table output for `deployment::deploy_footprint_offsets` (the
// check grid the spot search tested every model base against), so the grid law
// replays against all 1060 recorded footprints. The dump quantizes coordinates
// to 0.0001 m, so the comparison carries that tolerance; the extract-time
// invariant run confirmed 1060/1060 under the NON-skirmish chain cap and 0
// units needing the skirmish cap. `models` (post-settle, fixed 0.04 place
// grid) is slice-6 scope and NOT asserted here.

/// The dump's coordinate quantum — comparisons against recorded numbers.
const DUMP_QUANT: f64 = 1.5e-4;

#[test]
fn deploy_grid_matches_every_fixture_footprint() {
    let fx = spots_fixture();
    let mut n = 0usize;
    let mut ok = 0usize;
    for d in fx["dumps"].as_array().unwrap() {
        for slot in ["1", "2"] {
            for u in d["sides"][slot]["units"].as_array().unwrap() {
                n += 1;
                let base_r = u["base_r_m"].as_f64().unwrap();
                let count = u["n_models"].as_u64().unwrap() as usize;
                let want = deployment::deploy_footprint_offsets(count, base_r, false);
                let got: Vec<(f64, f64)> = u["footprint"]
                    .as_array().unwrap().iter()
                    .map(|o| (o[0].as_f64().unwrap(), o[1].as_f64().unwrap()))
                    .collect();
                if want.len() == got.len()
                    && want.iter().zip(&got).all(|(w, g)| (w.0 - g.0).abs() <= DUMP_QUANT && (w.1 - g.1).abs() <= DUMP_QUANT)
                {
                    ok += 1;
                }
            }
        }
    }
    assert_eq!(n, 1060, "the full 100-dump corpus");
    assert_eq!(ok, n, "every recorded footprint is the adaptive check grid");
    eprintln!("deploy grid replay: {ok}/{n} recorded footprints match the adaptive grid law");
}

/// The span cap, pinned at the exact case the corpus exercises (Pathfinders,
/// 6 models, 20 mm bases): uncapped spacing 0.046 overflows the 9" coherency
/// span, so the grid shrinks to (span_cap - 2·base_r) / diag — the dump's
/// ±0.0853 x-extent is this value quantized to 0.0001.
#[test]
fn deploy_grid_span_cap_shrinks_to_the_coherency_span() {
    let fp = deployment::deploy_footprint_offsets(6, 0.02, false);
    let spacing = fp[1].0 - fp[0].0;
    assert!((spacing - 0.04266201644389096).abs() < 1e-12, "capped spacing, got {spacing}");
    assert!((fp[5].0 - fp[0].0).abs() - 0.08532403288778193 < 1e-12, "full x extent");
    // Skirmish systems cap at 6": the floor (2·base_r + 2 mm) wins instead.
    let fp_skirmish = deployment::deploy_footprint_offsets(6, 0.02, true);
    assert!((fp_skirmish[1].0 - fp_skirmish[0].0 - 0.042).abs() < 1e-12);
}

/// Base-aware spacing + squarest grid: 20-model 16 mm bases start at 0.04
/// spacing (2·0.016+0.006 loses to DEPLOY_SPACING_M), take ceil(√20) = 5
/// columns, and still overflow the span cap → (span − 2·base_r) / diag.
#[test]
fn deploy_grid_sqrt_columns_and_base_aware_spacing() {
    let fp = deployment::deploy_footprint_offsets(20, 0.016, false);
    assert_eq!(fp.len(), 20);
    let spacing = fp[1].0 - fp[0].0;
    assert_eq!(fp.iter().filter(|o| o.1 == fp[0].1).count(), 5, "row 0 has 5 models (ceil(√20) columns)");
    assert!((fp[0].1 - -1.5 * spacing).abs() < 1e-12, "4 rows centred on the spot");
    assert!((spacing - 0.1839 / 5.0).abs() < 1e-12, "capped spacing, got {spacing}");
    // Small units keep the plain spacing floor: 4 models, 20 mm bases → 0.046.
    let fp4 = deployment::deploy_footprint_offsets(4, 0.02, false);
    assert!((fp4[1].0 - fp4[0].0 - 0.046).abs() < 1e-12);
}

/// `_deploy_footprint_radius` (the FIXED-cols twin of the grid above — the
/// table's two helpers disagree for n > 10 and both are mirrored as-is).
#[test]
fn deploy_footprint_radius_keeps_fixed_cols() {
    let r4 = deployment::deploy_footprint_radius(4, 0.02);
    assert!((r4 - 0.09).abs() < 1e-12, "half_w 0.06 + base 0.02 + 0.01, got {r4}");
    let r12 = deployment::deploy_footprint_radius(12, 0.02);
    let want = (0.08f64 * 0.08 + 0.04 * 0.04).sqrt() + 0.03;
    assert!((r12 - want).abs() < 1e-12, "cols stay at 5 even for 12 models, got {r12}");
}

#[test]
fn compact_radius_keeps_five_columns_and_the_outer_base_margin() {
    for (models, width, depth) in [(0, 0., 0.), (1, 0., 0.), (5, 0.08, 0.), (6, 0.08, 0.02), (11, 0.08, 0.04)] {
        for base in [0.016, 0.03] {
            let expected = f64::hypot(width, depth) + base + 0.01;
            assert!((deployment::deploy_footprint_radius(models, base) - expected).abs() < 1e-12, "{models} models, {base} m");
        }
    }
}

// ==== NML-1155 step 4c — the banked PROP layer ====
//
// The v1 banks carried NO wall segments and NO prop geometry (0/50 banks had
// walls — the step-4 finding), so the twin's blocked law was strictly more
// permissive than the table's. The v2 banks
// (`tools/terrain_bank_dump.gd`, NML-1155) carry both keys:
//   * `walls` — TerrainOverlay.get_wall_segments_world()'s exact answer for
//     the layout (container OBB edges + ruin wall segments), 42-64 per board;
//   * `blockers` — one XZ-incircle disc per SOLID prop (the 6"x3" container
//     boxes; trees/mines/signs have no collision), radius 1.5", 4 per board.
// The extract below carries both for the 50 fixture boards, sanitized — the
// raw banks stay outside the repo. The incircle (not the circumscribed
// 3.354" disc) is the derivation the corpus tolerates: disc(incircle) ⊕
// disc(0.02) ⊆ box ⊕ disc(0.02), i.e. the prop layer can never out-block
// the table's own 0.02 m band around the box outline that `walls` already
// carries — measured BEFORE building: a circumscribed disc flips 114 of the
// recorded-clear spots, the incircle flips 0.

fn bank_v2_fixture() -> serde_json::Value {
    serde_json::from_str(include_str!("fixtures/pregame_bank_v2.json")).expect("extract parses")
}

/// Parses the bank v2 prop keys of one board, `blocker_boxes` optional
/// (pre-4d banks): 6-float entries are OBBs, anything else (a dumped convex
/// polygon) is skipped — the twin reads boxes only.
fn bank_boxes(props: &serde_json::Value) -> Vec<[f64; 6]> {
    props.get("blocker_boxes")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .filter(|e| e.as_array().is_some_and(|e| e.len() == 6))
                .map(|e| {
                    let f: Vec<f64> = e.as_array().unwrap().iter().map(|x| x.as_f64().unwrap()).collect();
                    [f[0], f[1], f[2], f[3], f[4], f[5]]
                })
                .collect()
        })
        .unwrap_or_default()
}

fn board_with_props(cell_params: &serde_json::Value, cells: &serde_json::Value, props: &serde_json::Value) -> Terrain {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": cells,
        "sandbox": [],
        "cell_params": cell_params,
    }))
    .expect("plain terrain");
    let mut board = Terrain::build(&plain);
    let walls: Vec<[f64; 4]> = props["walls"]
        .as_array().unwrap().iter()
        .map(|w| [w[0].as_f64().unwrap(), w[1].as_f64().unwrap(), w[2].as_f64().unwrap(), w[3].as_f64().unwrap()])
        .collect();
    let blockers: Vec<[f64; 3]> = props["blockers"]
        .as_array().unwrap().iter()
        .map(|b| [b[0].as_f64().unwrap(), b[1].as_f64().unwrap(), b[2].as_f64().unwrap()])
        .collect();
    let boxes = bank_boxes(props);
    board.set_bank_props(&walls, &blockers, &boxes);
    board
}

/// The smallest sample margin over the prop layer: min over every blocked-law
/// sample of `dist(sample, blocker) − (r + PROBE_RADIUS_M)`; negative = the
/// prop layer blocks that sample. The fatness report's number.
fn worst_prop_margin(
    board: &Terrain,
    spot: (f64, f64),
    footprint: &[(f64, f64)],
    base_r: f64,
) -> f64 {
    let px = spot.0 as f32;
    let py = spot.1 as f32;
    let mut samples: Vec<[f32; 2]> = vec![[px, py]];
    for off in footprint {
        for e in deployment::disc_sample_offsets(base_r) {
            samples.push([px + off.0 as f32 + e[0], py + off.1 as f32 + e[1]]);
        }
    }
    let mut worst = f64::INFINITY;
    for s in &samples {
        for b in board.blockers_m() {
            let dx = s[0] as f64 - b[0];
            let dy = s[1] as f64 - b[1];
            let m = (dx * dx + dy * dy).sqrt() - (b[2] + deployment::PROBE_RADIUS_M);
            worst = worst.min(m);
        }
    }
    worst
}

/// Test 1 of the step: the step-4 blocked replay RE-RUN on the v2 boards —
/// now with wall segments AND blocker discs biting. The classification leads
/// with the TABLE's structural escape hatch, ahead of any law verdict: a
/// footprint that cannot fit the 12" zone never reaches a scan candidate, so
/// `least_blocked_spot` returns its INITIAL value — the exact zone centre —
/// UNTESTED (ai_deployment.gd:127-144; 20 such landings across the corpus,
/// all 21-model/30 mm flying units with 2·(0.124" + 0.03) > 0.3048 m). The
/// step-4 v1 replay could only see the 14 of them that also sat on blocked
/// CELLS — the wall-blind bank hid the rest. After that hatch: every spot
/// the table actually TESTED and found clear under the v1 law (cells only)
/// must STILL be clear under the v2 law (walls + blockers). A flip would
/// mean the derivation is too fat: reported with the worst case, never
/// loosened silently.
#[test]
fn blocked_law_replays_every_fixture_spot_clear_on_bank_v2_boards() {
    let fx = spots_fixture();
    let v2 = bank_v2_fixture();
    let boards: HashMap<i64, Terrain> = fx["boards"]
        .as_object().unwrap()
        .iter()
        .map(|(k, v)| (k.parse::<i64>().unwrap(), board_of(&fx["cell_params"], v)))
        .collect();
    let boards_v2: HashMap<i64, Terrain> = fx["boards"]
        .as_object().unwrap()
        .iter()
        .map(|(k, v)| {
            let ls = k.parse::<i64>().unwrap();
            (ls, board_with_props(&fx["cell_params"], &v["cells"], &v2["boards"][k]))
        })
        .collect();
    let (mut n, mut clear, mut degenerate, mut crowded) = (0usize, 0usize, 0usize, 0usize);
    let mut flips: Vec<(f64, i64, &str, String)> = Vec::new();
    for d in fx["dumps"].as_array().unwrap() {
        let seed = d["seed"].as_i64().unwrap();
        let board_v1 = &boards[&(500000 + seed)];
        let board_v2 = &boards_v2[&(500000 + seed)];
        for slot in ["1", "2"] {
            let (z_lo, z_hi) = if slot == "1" { (-0.6096, -0.3048) } else { (0.3048, 0.6096) };
            let z_centre = (z_lo + z_hi) / 2.0;
            for u in d["sides"][slot]["units"].as_array().unwrap() {
                n += 1;
                let spot = (u["spot"][0].as_f64().unwrap(), u["spot"][1].as_f64().unwrap());
                let base_r = u["base_r_m"].as_f64().unwrap();
                let flying = u["ignores_terrain"].as_bool().unwrap();
                let fp: Vec<(f64, f64)> = u["footprint"]
                    .as_array().unwrap().iter()
                    .map(|o| (o[0].as_f64().unwrap(), o[1].as_f64().unwrap()))
                    .collect();
                // the structural hatch FIRST (the table never tests this spot)
                let my = fp.iter().map(|o| o.1.abs()).fold(0.0f64, f64::max) + base_r;
                let mx = fp.iter().map(|o| o.0.abs()).fold(0.0f64, f64::max) + base_r;
                let cannot_fit = 2.0 * my > ZONE_DEPTH || 2.0 * mx > 2.0 * ZONE_HALF_W;
                let at_zone_centre = spot.0.abs() <= 2e-4 && (spot.1 - z_centre).abs() <= 2e-4;
                if at_zone_centre && cannot_fit {
                    degenerate += 1;
                    continue;
                }
                // the table TESTED this spot; the v1 law (cells only — the v1
                // extract carries no walls) is the floor, the v2 law (walls +
                // blockers biting) must keep every v1-clear spot clear.
                if deployment::spot_blocked(board_v1, spot, flying, 0.0, &fp, base_r) {
                    crowded += 1;
                    continue;
                }
                if deployment::spot_blocked(board_v2, spot, flying, 0.0, &fp, base_r) {
                    let m = worst_prop_margin(board_v2, spot, &fp, base_r);
                    flips.push((m, seed, slot, u["key"].as_str().unwrap().to_string()));
                } else {
                    clear += 1;
                }
            }
        }
    }
    let previously_clear = clear + flips.len();
    eprintln!(
        "v2 blocked replay: {clear}/{previously_clear} table-tested, v1-clear recorded spots stay \
         clear under the v2 law (untested zone-centre landings {degenerate}, blocked-accepting \
         least_blocked landings {crowded}, of {n} units)"
    );
    for (m, seed, slot, key) in &flips {
        eprintln!("FLIP margin {m:.5} m — seed {seed} side {slot} unit {key}");
    }
    assert_eq!(degenerate, 20, "untested zone-centre landings (ai_deployment.gd:127-144)");
    assert_eq!(crowded, 4, "occupied-driven least_blocked landings (slice-5 scope)");
    assert!(
        flips.is_empty(),
        "the v2 law flips {} table-tested spots the v1 law called clear — blocker derivation \
         too fat, worst margin {:.5} m (seed {} side {} {}); do NOT loosen silently",
        flips.len(),
        flips.iter().map(|(m, ..)| *m).fold(f64::INFINITY, f64::min),
        flips.first().map(|(_, s, ..)| *s).unwrap_or(0),
        flips.first().map(|(_, _, sl, _)| *sl).unwrap_or(""),
        flips.first().map(|(_, _, _, k)| k.clone()).unwrap_or_default(),
    );
}

/// Test 2 of the step, the synthetic red-green pair the corpus cannot carry
/// (its recorded spots are all off-prop): a spot ON a blocker disc is BLOCKED,
/// and the SAME board with the disc removed is CLEAR — the disc causes the
/// block. Plus the incircle's exactness on the long side: 2.5 cm past a
/// container's 3" face is prop-CLEAR (1.5" + 0.02 m = 0.0581 m reach), where a
/// circumscribed disc would block out to 0.1052 m.
#[test]
fn banked_blocker_disc_blocks_its_spot_and_only_its_band() {
    let fx = spots_fixture();
    // container box centred at (x 0.2 m, z -0.4 m), 6" along x, 3" along z —
    // the disc is the XZ incircle, radius 1.5" (tools/terrain_bank_dump.gd).
    let (cx, cz) = (0.2, -0.4);
    let blocker_in = [cx / IN2M, cz / IN2M, 1.5];
    let mut blocked = Terrain::build(&serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": fx["cell_params"]
    })).unwrap());
    blocked.set_bank_props(&[], &[blocker_in], &[]);
    let clear_board = Terrain::build(&serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": fx["cell_params"]
    })).unwrap());
    let p = (cx, cz);
    assert!(deployment::prop_blocked(&blocked, p), "the disc centre is blocked");
    assert!(!deployment::prop_blocked(&clear_board, p), "removing the disc clears it (red half)");
    let fp = vec![(0.0, 0.0)];
    assert!(
        deployment::spot_blocked(&blocked, p, false, 0.0, &fp, 0.016),
        "spot_blocked consults the prop layer"
    );
    assert!(!deployment::spot_blocked(&clear_board, p, false, 0.0, &fp, 0.016));
    // exactness: 2.5 cm past the long face is prop-clear — the twin stays as
    // permissive as the table there (the wall band, not the disc, carries the
    // outline, and it blocks only to 0.02 m).
    assert!(!deployment::prop_blocked(&blocked, (cx, cz + 0.0381 + 0.025)));
    // ...while 1 cm past it IS blocked (1.5" + 1 cm < 1.5" + 0.02 m reach).
    assert!(deployment::prop_blocked(&blocked, (cx, cz + 0.0381 + 0.01)));
}

/// A bank dumped before NML-1155 carries neither key: `set_bank_props` with
/// empty slices (the serde-default shape) must leave the blocked law
/// byte-identical — the default-preserving guarantee the corpus relies on.
#[test]
fn bank_without_prop_keys_keeps_the_law_unchanged() {
    let fx = spots_fixture();
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [[16, 15, 3]], "sandbox": [], "cell_params": fx["cell_params"]
    }))
    .unwrap();
    let bare = Terrain::build(&plain);
    let mut loaded = Terrain::build(&plain);
    loaded.set_bank_props(&[], &[], &[]);
    assert_eq!(loaded.blockers_m().len(), 0);
    assert_eq!(loaded.walls_in().len(), 0);
    // and an ABSENT board ignores the call entirely (in2m 0 — no 2 cm disc
    // invented at the origin).
    let mut absent = Terrain::absent();
    absent.set_bank_props(&[[0.0, 0.0, 1.0, 1.0]], &[[0.0, 0.0, 1.5]], &[]);
    assert_eq!(absent.blockers_m().len(), 0);
    for k in -20..20 {
        let p = (k as f64 * 0.037, (k as f64 + 0.5) * 0.041);
        assert_eq!(
            deployment::spot_blocked(&bare, p, false, 0.0, &[], 0.02),
            deployment::spot_blocked(&loaded, p, false, 0.0, &[], 0.02),
            "law changed at {p:?}"
        );
    }
}

/// NML-1152 step 4d: the box law is an EXACT circle-vs-OBB per probe-visible
/// collider — it covers the disc law's blind spots (a container's long ends:
/// the box reaches surface + 0.0189 m ≈ 0.0951 m from centre along the 6"
/// axis, the disc law stops at 1.5" + 0.02 = 0.0581 m) and it drops the
/// disc's short-end over-reach (0.0581 vs box 0.0381 + 0.0189 = 0.0570 m —
/// the table's own 0.02 wall band covers that 1.1 mm, `walls` carries the
/// container OBB edges). Also pins the dump's angle convention round-trip
/// (θ = atan2(−basis.x.z, basis.x.x): local X axis (cos θ, −sin θ) in (x, z)).
#[test]
fn blocker_boxes_block_the_disc_laws_blind_spots() {
    let fx = spots_fixture();
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [[16, 15, 3]], "sandbox": [], "cell_params": fx["cell_params"]
    }))
    .unwrap();
    // The dump's real reach for every 2.5"-high collider (measured on the
    // re-dump): 0.7447" = 0.018915 m.
    let reach_in = 0.7447_f64;
    let (cx, cz) = (36.0 * IN2M, 24.0 * IN2M);
    let mut container = Terrain::build(&plain);
    container.set_bank_props(&[], &[], &[[36.0, 24.0, 3.0, 1.5, 0.0, reach_in]]);
    // long end: box-blocked at 1.7 cm past the face, disc-clear (0.0932 > 0.0581).
    assert!(deployment::prop_blocked(&container, (cx + 0.0762 + 0.017, cz)));
    // short end: box-clear past its 0.0570 m reach, where the disc law (and
    // the table's wall band) still block — boxes-only, no disc union.
    assert!(!deployment::prop_blocked(&container, (cx, cz + 0.0381 + 0.0195)));
    // rotated 45°: blocked along the ROTATED long axis, clear across the
    // rotated short axis at the same world distance — the angle rides.
    let q = std::f64::consts::FRAC_1_SQRT_2;
    let mut rot = Terrain::build(&plain);
    rot.set_bank_props(&[], &[], &[[36.0, 24.0, 3.0, 1.5, std::f64::consts::FRAC_PI_4, reach_in]]);
    assert!(deployment::prop_blocked(&rot, (cx + 0.0932 * q, cz - 0.0932 * q)));
    assert!(!deployment::prop_blocked(&rot, (cx + 0.0932 * q, cz + 0.0932 * q)));
    // the WALL ring (the step's actual payoff): a 3" x 0.25" wall body — the
    // twin's centreline band reaches 0.02 − 0.003175 = 0.0168 m past its
    // surface, the probe 0.0189; the box closes that 2.1 mm ring exactly.
    let mut wall = Terrain::build(&plain);
    wall.set_bank_props(&[], &[], &[[10.0, 10.0, 1.5, 0.125, 0.0, reach_in]]);
    let lateral = 0.125 * IN2M + 0.017; // 1.7 cm past the SURFACE
    assert!(deployment::prop_blocked(&wall, (10.0 * IN2M, 10.0 * IN2M + lateral)));
    assert!(!deployment::prop_blocked(&wall, (10.0 * IN2M, 10.0 * IN2M + lateral + 0.004)));
}

// ==== NML-1152 step 5 — the spot-search SCAN (best_spot / least_blocked_spot) ====
//
// The four table mirrors below are test/ai_deployment_test.gd:66-140 ported
// line for line (the GDScript files are the table's own red-green); the fifth
// pins the degenerate initial value the corpus's 20 zone-centre landings ride.

/// The table's own test_best_spot_moves_toward_nearest_objective_and_respects_occupancy.
#[test]
fn best_spot_moves_toward_nearest_objective_and_respects_occupancy() {
    let section = deployment::Rect::new(0.0, 0.0, 1.0, 1.0);
    let objective = [(0.5, 2.0)]; // south of the section → hug the south edge, centred
    let none = |_: (f64, f64)| false;
    let spot = deployment::best_spot(&section, &objective, &[], 0.05, &none, 0.05, &[], 0.0, f64::INFINITY);
    assert!(spot.1 > 0.85, "south edge, got {spot:?}");
    assert!((spot.0 - 0.5).abs() < 0.11, "centred, got {spot:?}");
    let occupied = vec![deployment::Occupied { pos: spot, radius: 0.05 }];
    let spot2 = deployment::best_spot(&section, &objective, &occupied, 0.05, &none, 0.05, &[], 0.0, f64::INFINITY);
    let d = ((spot2.0 - spot.0) * (spot2.0 - spot.0) + (spot2.1 - spot.1) * (spot2.1 - spot.1)).sqrt();
    assert!(d >= 0.1, "settles beside, not on top: {spot2:?}");
}

/// The table's own test_best_spot_respects_terrain_callback (the Strider/Flying
/// path is the same scan with an always-false closure — the invalid Callable).
#[test]
fn best_spot_respects_terrain_callback() {
    let section = deployment::Rect::new(0.0, 0.0, 1.0, 1.0);
    let objective = [(0.5, 2.0)];
    let blocked = |p: (f64, f64)| p.1 > 0.5;
    let spot = deployment::best_spot(&section, &objective, &[], 0.05, &blocked, 0.05, &[], 0.0, f64::INFINITY);
    assert!(spot.1 <= 0.5, "walker stays in the clear north half: {spot:?}");
    let none = |_: (f64, f64)| false;
    let free = deployment::best_spot(&section, &objective, &[], 0.05, &none, 0.05, &[], 0.0, f64::INFINITY);
    assert!(free.1 > 0.5, "Strider takes the closer southern spot: {free:?}");
}

/// The table's own test_least_blocked_spot_prefers_clear_ground_over_blocking.
#[test]
fn least_blocked_prefers_clear_ground_over_blocking() {
    let zone = deployment::Rect::new(0.0, 0.0, 4.0, 2.0);
    let blocked = |p: (f64, f64)| p.0 < 2.0;
    let spot = deployment::least_blocked_spot(&zone, &[], 0.2, &blocked, 0.2, 0.1, &[]);
    assert!(spot.0 >= 2.0, "clear right half, never the blocked strip: {spot:?}");
}

/// The table's own test_least_blocked_spot_always_returns_a_finite_spot.
#[test]
fn least_blocked_always_returns_a_finite_spot() {
    let zone = deployment::Rect::new(0.0, 0.0, 2.0, 2.0);
    let all_blocked = |_: (f64, f64)| true;
    let spot = deployment::least_blocked_spot(&zone, &[], 0.5, &all_blocked, 0.5, 0.1, &[]);
    assert!(spot.0.is_finite() && spot.1.is_finite());
}

/// The DEGENERATE branch (ai_deployment.gd:127-144): margins that cannot fit
/// the zone never reach a candidate, so the UNTESTED zone centre is returned
/// even on a board where every cell is blocked — the corpus's 20 landings.
#[test]
fn least_blocked_degenerate_initial_value_is_the_untested_zone_centre() {
    let zone = deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let all_blocked = |_: (f64, f64)| true;
    // 21-model 30 mm winged grunts: 2·(0.124 + 0.03) = 0.308 > 0.3048 m depth.
    let fp = deployment::deploy_footprint_offsets(21, 0.03, false);
    let want = ((0.124 + 0.03) as f32 as f64, (0.124 + 0.03) as f32 as f64);
    let spot = deployment::least_blocked_spot(&zone, &[(0.0, 0.0)], 0.2, &all_blocked, 0.05, 0.03, &fp);
    let c = zone.centre();
    assert!(
        (spot.0 - c.0).abs() < 1e-6 && (spot.1 - c.1).abs() < 1e-6,
        "the untested initial value, got {spot:?} vs centre {c:?} (my {})",
        fp.iter().map(|o| o.1.abs()).fold(0.0f64, f64::max) + 0.03
    );
    let _ = want;
    // and best_spot on the same inputs returns INF (the ladder's ladder-down).
    let inf = deployment::best_spot(&zone, &[(0.0, 0.0)], &[], 0.2, &all_blocked, 0.025, &fp, 0.03, f64::INFINITY);
    assert!(inf.0.is_infinite(), "no candidate fits: {inf:?}");
}

/// `SoloController._deploy_footprint_bisected` (solo_controller.gd:9584-9598):
/// a wall through the formation vetoes the spot; the same wall left of BOTH
/// models does not; links beyond one grid pitch + slack are not even checked;
/// an empty wall set never vetoes.
#[test]
fn wall_bisect_veto_needs_a_crossed_link() {
    let walls: Vec<deployment::WallSeg> = vec![[[0.0, 0.0], [0.0, 0.5]]];
    let fp = vec![(-0.05, 0.0), (0.05, 0.0)];
    assert!(deployment::footprint_bisected((0.0, 0.0), &fp, 0.03, &walls), "wall between the models");
    assert!(
        !deployment::footprint_bisected((0.06, 0.0), &fp, 0.03, &walls),
        "both models right of the wall"
    );
    let wide = vec![(-0.2, 0.0), (0.2, 0.0)];
    assert!(
        !deployment::footprint_bisected((0.0, 0.0), &wide, 0.03, &walls),
        "link 0.4 > one pitch + slack: unchecked"
    );
    assert!(!deployment::footprint_bisected((0.0, 0.0), &fp, 0.03, &[]), "no walls, no veto");
}

/// `SoloController._vanguard_push` (solo_controller.gd:9620-9635): the first
/// legal candidate along the toward-centre line wins — 9" first, then 75 %,
/// and a blocked cell under the full step pushes the unit to the 75 % one.
#[test]
fn vanguard_push_takes_the_first_legal_step() {
    let zone = deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let none = |_: (f64, f64)| false;
    let spot = (0.02, -0.5);
    let v = deployment::vanguard_push(spot, &zone, &[], &none, 0.05, &[(0.0, 0.0)], 0.016, &[], deployment::VANGUARD_PLACE_M);
    assert!((v.0 - 0.02).abs() < 1e-6 && (v.1 - (-0.5 + 0.2286)).abs() < 1e-6, "full 9\" step: {v:?}");
    // A DANGEROUS cell under the 9" landing (world (0.02, -0.2714) → school cell
    // (15,11), n=30 grid) — the next fraction down must win instead.
    let mut plain: PlainTerrain =
        serde_json::from_value(serde_json::json!({ "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"] })).unwrap();
    plain.cells = vec![[15.0, 11.0, 4.0]];
    let board = Terrain::build(&plain);
    let blocked = |p: (f64, f64)| deployment::spot_blocked(&board, p, false, 0.05, &[(0.0, 0.0)], 0.016);
    let v2 = deployment::vanguard_push(spot, &zone, &[], &blocked, 0.05, &[(0.0, 0.0)], 0.016, &[], deployment::VANGUARD_PLACE_M);
    assert!((v2.1 - (-0.5 + 0.2286 * 0.75)).abs() < 1e-6, "75 % step when the 9\" one is blocked: {v2:?}");
    assert!(v2.1.abs() < spot.1.abs(), "closer to the table centre");
}

/// B9 — the table's per-move log line: a vanguard carrier's placement carries
/// `vanguard_pushed` AND the record_decision-shaped event (rule text verbatim,
/// `chosen` the ACTUAL push distance at the table's +%.1f law, data = the
/// pushed spot) on the SideDeploy log (solo_controller.gd:9158-9166).
#[test]
fn vanguard_push_is_logged_like_the_table() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let specs = vec![UnitSpec {
        key: "vanguard_bearer".into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        vanguard: true,
        place_in_m: Some(deployment::VANGUARD_PLACE_M),
        model_shapes: vec![deployment::ModelShape {
            is_oval: false,
            w_mm: 32,
            d_mm: 32,
            tough: 1,
            n: 1,
        }],
        ..Default::default()
    }];
    let zone = deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let objs = vec![(0.0_f64, 0.0_f64)];
    let sd = deployment::deploy_side(&specs, &zone, &objs, &board, 7, 15);
    assert_eq!(sd.placements.len(), 1);
    let p = &sd.placements[0];
    assert!(p.vanguard_pushed, "the push fired: {p:?}");
    assert!(p.spot.1 > -0.6096, "pushed toward the table centre: {p:?}");
    assert_eq!(sd.events.len(), 1, "one deploy event: {:?}", sd.events);
    let e = &sd.events[0];
    assert_eq!(e.kind, "deploy");
    assert_eq!(e.unit, "vanguard_bearer");
    assert_eq!(e.rule, deployment::VANGUARD_RULE_TEXT);
    assert_eq!(e.why, "vanguard forward placement");
    assert_eq!(e.chosen, "+9.0\" forward", "the table's +%.1f distance law");
    assert_eq!(e.data.x_m, p.spot.0, "data = the pushed spot");
    assert_eq!(e.data.z_m, p.spot.1, "data = the pushed spot");
}

/// B9 — the registry's `place_in` moves the band: the twin reads the param
/// (`unit_param(unit, "Vanguard", "place_in", 9.0)`'s twin, UnitSpec.place_in_m)
/// instead of the constant, and the log line shows the ACTUAL distance.
#[test]
fn vanguard_place_in_param_scales_the_push() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let mk = |place_in_m: Option<f64>| vec![UnitSpec {
        key: "vanguard_bearer".into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        vanguard: true,
        place_in_m,
        model_shapes: vec![deployment::ModelShape {
            is_oval: false,
            w_mm: 32,
            d_mm: 32,
            tough: 1,
            n: 1,
        }],
        ..Default::default()
    }];
    let zone = deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let objs = vec![(0.0_f64, 0.0_f64)];
    let sd9 = deployment::deploy_side(&mk(Some(deployment::VANGUARD_PLACE_M)), &zone, &objs, &board, 7, 15);
    let sd45 = deployment::deploy_side(&mk(Some(4.5 * 0.0254)), &zone, &objs, &board, 7, 15);
    assert!(sd45.placements[0].vanguard_pushed, "the 4.5\" push fired");
    // same seed → same ladder spot; the 4.5" push lands 4.5" short of the 9" one
    let d9 = sd9.placements[0].spot.1;
    let d45 = sd45.placements[0].spot.1;
    assert!(
        (d9 - d45 - 0.1143).abs() < 1e-6,
        "4.5\" band: {d45} vs 9\" band {d9}"
    );
    assert_eq!(sd45.events[0].chosen, "+4.5\" forward");
}

/// B9 — the off-law: no Vanguard flag, no push, no event, and the dump's
/// `vanguard_pushed` stays false (the corpus's own state, 1060/1060).
#[test]
fn vanguard_off_deploys_in_place_without_events() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let specs = vec![UnitSpec {
        key: "plain_line".into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        vanguard: false,
        model_shapes: vec![deployment::ModelShape {
            is_oval: false,
            w_mm: 32,
            d_mm: 32,
            tough: 1,
            n: 1,
        }],
        ..Default::default()
    }];
    let zone = deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let objs = vec![(0.0_f64, 0.0_f64)];
    let sd = deployment::deploy_side(&specs, &zone, &objs, &board, 7, 15);
    assert!(!sd.placements[0].vanguard_pushed);
    assert!(sd.events.is_empty(), "no Vanguard, no log line: {:?}", sd.events);
}

/// EPOCH_16 (sweeps A/C — one defect under three names, rows Vanguard/Drakesworn/
/// Fanatic): the printed text is "After this model is deployed, it may be placed
/// anywhere fully within 9\" of its position" — a FREE choice. With a legal spot
/// toward a BACKWARD objective (behind the zone, off the forward line) the free
/// choice must be able to take it; the current code runs a directional PUSH toward
/// the table centre instead and can never step sideways or backwards (RED).
#[test]
fn vanguard_free_choice_leaves_the_forward_line() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let specs = vec![UnitSpec {
        key: "vanguard_bearer".into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        vanguard: true,
        place_in_m: Some(deployment::VANGUARD_PLACE_M),
        model_shapes: vec![deployment::ModelShape {
            is_oval: false,
            w_mm: 32,
            d_mm: 32,
            tough: 1,
            n: 1,
        }],
        ..Default::default()
    }];
    // Narrow zone at the table's south edge (y in [-0.6, -0.3]); the objective
    // sits BEHIND it at (0, -0.66) — the exact direction the push refuses.
    // Section-independent: every third's objective-near spot is the zone's
    // y = -0.584 scan row (the row nearest the objective), only x differs, and
    // the x remainder costs at most one 0.025 scan step of reach.
    let zone = deployment::Rect::new(-0.15, -0.6, 0.30, 0.3);
    let objs = vec![(0.0_f64, -0.66_f64)];
    // The EPOCH-16 LEG: the free choice. (The epoch-15 leg — the directional
    // push still happening — is the test below.)
    let sd = deployment::deploy_side(&specs, &zone, &objs, &board, 7, 16);
    assert_eq!(sd.placements.len(), 1);
    let p = &sd.placements[0];
    let d_obj = (p.spot.0 * p.spot.0 + (p.spot.1 + 0.66) * (p.spot.1 + 0.66)).sqrt();
    assert!(p.spot.1 < -0.5, "free choice steps back toward the objective: {p:?}");
    assert!(d_obj < 0.15, "within reach of the backward objective: {p:?} d={d_obj}");
    // the epoch-aware log law: the book's own words, direction-neutral distance
    assert_eq!(sd.events.len(), 1, "one deploy event: {:?}", sd.events);
    assert_eq!(sd.events[0].rule, deployment::VANGUARD_FREE_RULE_TEXT);
    assert_eq!(sd.events[0].why, "vanguard free placement");
    assert!(
        sd.events[0].chosen.ends_with("\" repositioned"),
        "the direction-neutral chosen law: {:?}", sd.events[0].chosen
    );
}

/// The EPOCH-15 LEG: below `EPOCH_16_FREE_PLACEMENT` the corpus's recorded
/// directional push still happens, byte-exactly — the same backward-objective
/// scenario shoves the unit TOWARD the table centre, away from the objective,
/// and the log line keeps the recorded texts.
#[test]
fn vanguard_epoch_15_still_pushes_forward() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let specs = vec![UnitSpec {
        key: "vanguard_bearer".into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        vanguard: true,
        place_in_m: Some(deployment::VANGUARD_PLACE_M),
        model_shapes: vec![deployment::ModelShape {
            is_oval: false,
            w_mm: 32,
            d_mm: 32,
            tough: 1,
            n: 1,
        }],
        ..Default::default()
    }];
    let zone = deployment::Rect::new(-0.15, -0.6, 0.30, 0.3);
    let objs = vec![(0.0_f64, -0.66_f64)];
    let sd = deployment::deploy_side(&specs, &zone, &objs, &board, 7, 15);
    let p = &sd.placements[0];
    let d_obj = (p.spot.0 * p.spot.0 + (p.spot.1 + 0.66) * (p.spot.1 + 0.66)).sqrt();
    assert!(p.vanguard_pushed, "the push fired: {p:?}");
    assert!(p.spot.1 > -0.5, "shoved toward the table centre, off the backward line: {p:?}");
    assert!(d_obj > 0.3, "away from the backward objective: {p:?} d={d_obj}");
    assert_eq!(sd.events.len(), 1, "one deploy event: {:?}", sd.events);
    assert_eq!(sd.events[0].rule, deployment::VANGUARD_RULE_TEXT);
    assert_eq!(sd.events[0].why, "vanguard forward placement");
    assert_eq!(sd.events[0].chosen, "+9.0\" forward", "the recorded chosen law");
}

// ==== NML-1152 step 5b — THE FIRST REAL PARITY NUMBER ====
//
// For every unit of the 100 dumps the twin runs the table's placement from the
// SAME inputs — side, zone, section (the merged fixture), and the previously
// placed units' RECORDED spots as `occupied` (re-narrowed to f32 like the
// table's Vector2) plus the twin-derived bisect-veto marks the ladder makes —
// so each unit is measured in isolation from earlier divergence. The veto
// marks the table made but the twin never sees are the known blind spot
// (deep-reasoning review of this replay design). Comparison against the
// recorded spot: EXACT = the dump's own quantum (Godot snappedf 0.0001,
// pregame_dump.gd:87) of the twin's spot; within = one scan step 0.025 m
// (+ the dump quantum); else mismatch. Board = layout-seed cells + bank v2
// walls/blockers; objectives = the rulebook layout (pregame_fixture.sh:91
// pins NML_OBJECTIVES=rulebook) via the same objectives::generate the twin's
// production path uses (selfplay.py:1399-1407 precedent), narrowed to f32
// like arena_match.gd:338-346.

/// Godot `snappedf(v, 0.0001)` — floor(v/step + 0.5)·step, NOT f64 round.
fn dump_quant_gd(v: f64) -> f64 {
    (v / 1e-4 + 0.5).floor() * 1e-4
}

/// One worst-case spot row: (error, seed, unit, slot, twin spot, table spot).
type WorstSpotRow = (f64, i64, String, String, (f64, f64), (f64, f64));

#[test]
fn spot_search_replays_every_fixture_unit() {
    use nml_core::objectives::{self, Cells};

    let fx = spots_fixture();
    let v2 = bank_v2_fixture();
    struct BoardSet {
        board: Terrain,
        walls: Vec<deployment::WallSeg>,
    }
    let mut boards: HashMap<i64, BoardSet> = HashMap::new();
    for (k, v) in fx["boards"].as_object().unwrap() {
        let mut board = board_of(&fx["cell_params"], v);
        let props = &v2["boards"][k];
        let walls_in: Vec<[f64; 4]> = props["walls"]
            .as_array().unwrap().iter()
            .map(|w| [w[0].as_f64().unwrap(), w[1].as_f64().unwrap(), w[2].as_f64().unwrap(), w[3].as_f64().unwrap()])
            .collect();
        let blockers: Vec<[f64; 3]> = props["blockers"]
            .as_array().unwrap().iter()
            .map(|b| [b[0].as_f64().unwrap(), b[1].as_f64().unwrap(), b[2].as_f64().unwrap()])
            .collect();
        let boxes = bank_boxes(props);
        board.set_bank_props(&walls_in, &blockers, &boxes);
        let in2m = board.in2m();
        let walls = walls_in
            .iter()
            .map(|w| {
                [
                    [(w[0] * in2m) as f32, (w[1] * in2m) as f32],
                    [(w[2] * in2m) as f32, (w[3] * in2m) as f32],
                ]
            })
            .collect();
        boards.insert(k.parse::<i64>().unwrap(), BoardSet { board, walls });
    }
    let zones = objectives::zones_of_style(&serde_json::json!({
        "zones": {
            "1": [[[-36, -24], [36, -24], [36, -12], [-36, -12]]],
            "2": [[[-36, 12], [36, 12], [36, 24], [-36, 24]]],
        }
    }));
    let (mut n, mut exact, mut within, mut mismatch) = (0usize, 0usize, 0usize, 0usize);
    let (mut degenerate, mut crowded) = (0usize, 0usize);
    let mut worst: Vec<WorstSpotRow> = Vec::new();
    let mut side_mismatch: HashMap<(i64, &str), usize> = HashMap::new();
    let mut rung_of_mismatch: [usize; 4] = [0; 4];
    let mut same_section_mismatch = 0usize;
    let mut twin_closer_to_marker = 0usize;
    let mut twin_mark_total = 0usize;
    for d in fx["dumps"].as_array().unwrap() {
        let seed = d["seed"].as_i64().unwrap();
        let bs = boards.get(&(500000 + seed)).expect("board for seed");
        let cells = Cells::from_terrain(&bs.board);
        let lay = objectives::generate(500000 + seed, &serde_json::json!("d3+2"), &zones, &cells, 72.0, 48.0);
        assert!(!lay.positions.is_empty(), "seed {seed}: rulebook objectives");
        let objs: Vec<(f64, f64)> = lay
            .positions.iter()
            .map(|&(x, z)| ((x as f64 * IN2M) as f32 as f64, (z as f64 * IN2M) as f32 as f64))
            .collect();
        for slot in ["1", "2"] {
            // The 6x4 ft table's 12" front-line zones (tools/arena_match.gd:963-968).
            let zone = if slot == "1" {
                deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048)
            } else {
                deployment::Rect::new(-0.9144, 0.3048, 1.8288, 0.3048)
            };
            let end = zone.end();
            let forward_y = if zone.pos.1.abs() < end.1.abs() { zone.pos.1 } else { end.1 };
            let units = d["sides"][slot]["units"].as_array().unwrap();
            let by_key: HashMap<&str, &serde_json::Value> =
                units.iter().map(|u| (u["key"].as_str().unwrap(), u)).collect();
            let order: Vec<&str> = d["sides"][slot]["placement_order"]
                .as_array().unwrap().iter()
                .map(|v| v.as_str().unwrap()).collect();
            assert_eq!(order.len(), units.len(), "seed {seed} s{slot}: order covers every unit");
            let mut occupied: Vec<deployment::Occupied> = Vec::new();
            for key in order {
                n += 1;
                let u = by_key[key];
                let spot_r = (u["spot"][0].as_f64().unwrap(), u["spot"][1].as_f64().unwrap());
                let base_r = u["base_r_m"].as_f64().unwrap();
                let count = u["n_models"].as_u64().unwrap() as usize;
                let flying = u["ignores_terrain"].as_bool().unwrap();
                let vanguard = u["vanguard_pushed"].as_bool().unwrap();
                assert!(!u["scout"].as_bool().unwrap() && !vanguard, "corpus has no scouts/vanguards");
                let fp: Vec<(f64, f64)> = u["footprint"]
                    .as_array().unwrap().iter()
                    .map(|o| (o[0].as_f64().unwrap(), o[1].as_f64().unwrap()))
                    .collect();
                let radius = deployment::deploy_footprint_radius(count, base_r);
                let sec = deployment::section_rect(&zone, u["section"].as_i64().unwrap());
                let out = deployment::deploy_place_id(
                    &zone, &sec, forward_y, &objs, &mut occupied, &bs.board, &bs.walls,
                    radius, &fp, base_r, flying, vanguard, deployment::VANGUARD_PLACE_M, 15,
                );
                let spot_t = out.spot;
                twin_mark_total += out.bisect_marks as usize;
                // The twin's own final spot leaves the occupied list again — the
                // replay anchors occupancy to the TABLE's outcome (recorded spot,
                // re-narrowed to f32) while the veto marks stay twin-derived.
                assert_eq!(occupied.pop(), Some(deployment::Occupied { pos: spot_t, radius }));
                occupied.push(deployment::Occupied {
                    pos: (spot_r.0 as f32 as f64, spot_r.1 as f32 as f64),
                    radius,
                });
                // classify
                let dist =
                    ((spot_t.0 - spot_r.0) * (spot_t.0 - spot_r.0) + (spot_t.1 - spot_r.1) * (spot_t.1 - spot_r.1)).sqrt();
                if (dump_quant_gd(spot_t.0) - dump_quant_gd(spot_r.0)).abs() < 1e-9
                    && (dump_quant_gd(spot_t.1) - dump_quant_gd(spot_r.1)).abs() < 1e-9
                {
                    exact += 1;
                } else if dist <= 0.025 + DUMP_QUANT {
                    within += 1;
                } else {
                    mismatch += 1;
                    *side_mismatch.entry((seed, slot)).or_default() += 1;
                    rung_of_mismatch[out.rung as usize] += 1;
                    // does the twin's spot still sit in the RECORDED section strip?
                    let (lo, hi) = (sec.pos.0 as f32 as f64, sec.end().0 as f32 as f64);
                    if spot_t.0 >= lo && spot_t.0 <= hi {
                        same_section_mismatch += 1;
                    }
                    // permissive-law signature: the twin's pick scores BETTER than
                    // the table's recorded spot (the probe vetoed it for the table)
                    if deployment::nearest_objective_distance(spot_t, &objs, &sec)
                        <= deployment::nearest_objective_distance(spot_r, &objs, &sec)
                    {
                        twin_closer_to_marker += 1;
                    }
                    worst.push((dist, seed, format!("s{slot}"), u["name"].as_str().unwrap().to_string(), spot_t, spot_r));
                }
                // the corpus landing classification, from the RECORDED spot (the
                // step-4 pins): untested zone centre vs occupied-driven least_blocked
                let my = fp.iter().map(|o| o.1.abs()).fold(0.0f64, f64::max) + base_r;
                let mx = fp.iter().map(|o| o.0.abs()).fold(0.0f64, f64::max) + base_r;
                let c = zone.centre();
                let at_centre = (spot_r.0 - c.0).abs() <= 2e-4 && (spot_r.1 - c.1).abs() <= 2e-4;
                if at_centre && (2.0 * my > 0.3048 || 2.0 * mx > 1.8288) {
                    degenerate += 1;
                } else if deployment::spot_blocked(&bs.board, spot_r, flying, 0.0, &fp, base_r) {
                    crowded += 1;
                }
            }
        }
    }
    worst.sort_by(|a, b| b.0.total_cmp(&a.0));
    eprintln!(
        "spot search replay: {n}/{n} units — {exact} EXACT (dump quantum), \
         {within} within one step (0.025 m), {mismatch} MISMATCH"
    );
    eprintln!(
        "landings: {degenerate} zone-centre degenerate (untested initial value), \
         {crowded} occupied-driven least_blocked"
    );
    for w in worst.iter().take(5) {
        eprintln!(
            "worst: dist {:.4} m — seed {} {} {} — twin ({:.4},{:.4}) vs table ({:.4},{:.4})",
            w.0, w.1, w.2, w.3, (w.4).0, (w.4).1, (w.5).0, (w.5).1
        );
    }
    let mut sides: Vec<_> = side_mismatch.iter().collect();
    sides.sort();
    for ((seed, slot), c) in sides {
        eprintln!("side pattern: seed {seed} {slot}: {c} mismatched units");
    }
    eprintln!(
        "mismatch ladder rungs: scan {} / zone {} / crowded {} / least_blocked {}; \
         twin spot still in the recorded section strip: {same_section_mismatch}",
        rung_of_mismatch[0], rung_of_mismatch[1], rung_of_mismatch[2], rung_of_mismatch[3]
    );
    eprintln!(
        "permissive-law signature: twin pick scores >= the table's spot on \
         {twin_closer_to_marker}/{mismatch} mismatches; twin bisect marks fired: {twin_mark_total}"
    );
    assert_eq!(n, 1060, "the full 100-dump corpus");
    assert_eq!(degenerate, 20, "zone-centre degenerate landings (ai_deployment.gd:127)");
    assert_eq!(crowded, 4, "occupied-driven least_blocked landings");
}

// ==== NML-1152 step 6a — THE END-TO-END PIPELINE REPLAY ====
//
// For all 100 dumps × 2 sides the twin runs `deploy_side` from the PREGAME
// INPUTS ONLY — the roster specs (key/model count/base radius/footprint/flags
// from the fixture rows), the 12" front-line zone, the rulebook objectives,
// the bank-v2 board — and its OWN stream does everything: draw phases
// (bit-exact since steps 3/3b), placement ladder, occupied from its OWN
// placements (no longer the recorded spots — that was step 5's isolation
// crutch), models on the fixed 0.04 m grid. The settle pass is step 6b, so
// the fixture's SETTLED models are classified, not bit-asserted: exact =
// every model the twin's settle leaves at (post-6b: the overlap resolve runs;
// the coherency repair is 6c) vs the dump's settled nodes, else the
// max deviation is reported. First-divergence classes per failing side:
// permissive (twin pick scores >= the table spot — the probe vetoed the
// table's candidate), strict (twin scores worse on a first divergence —
// "twin stays on a rung the table fell past"), cascade-from-earlier (an
// earlier unit on the side already diverged, the occupied set shifted).

#[test]
fn deploy_side_pipeline_replays_every_fixture_side() {
    use nml_core::objectives::{self, Cells};

    let fx: Vec<serde_json::Value> =
        serde_json::from_str(include_str!("fixtures/pregame_pipeline.json")).expect("fixture parses");
    let v2 = bank_v2_fixture();
    let mut boards: HashMap<i64, Terrain> = HashMap::new();
    for (k, v) in spots_fixture()["boards"].as_object().unwrap() {
        let mut board = board_of(&spots_fixture()["cell_params"], v);
        let props = &v2["boards"][k];
        let walls_in: Vec<[f64; 4]> = props["walls"]
            .as_array().unwrap().iter()
            .map(|w| [w[0].as_f64().unwrap(), w[1].as_f64().unwrap(), w[2].as_f64().unwrap(), w[3].as_f64().unwrap()])
            .collect();
        let blockers: Vec<[f64; 3]> = props["blockers"]
            .as_array().unwrap().iter()
            .map(|b| [b[0].as_f64().unwrap(), b[1].as_f64().unwrap(), b[2].as_f64().unwrap()])
            .collect();
        let boxes = bank_boxes(props);
        board.set_bank_props(&walls_in, &blockers, &boxes);
        boards.insert(k.parse::<i64>().unwrap(), board);
    }
    let zones = objectives::zones_of_style(&serde_json::json!({
        "zones": {
            "1": [[[-36, -24], [36, -24], [36, -12], [-36, -12]]],
            "2": [[[-36, 12], [36, 12], [36, 24], [-36, 24]]],
        }
    }));
    let (mut n, mut exact, mut within, mut mismatch) = (0usize, 0usize, 0usize, 0usize);
    let (mut sides_total, mut sides_exact) = (0usize, 0usize);
    let (mut models_total, mut models_exact) = (0usize, 0usize);
    let mut models_worst: Vec<(f64, i64, String, String)> = Vec::new();
    let mut first_div: Vec<(i64, String, String, &'static str)> = Vec::new();
    let mut side_mismatch_count = 0usize;
    // the per-seed deploy order (the roll-off extract): the FIRST finish runs
    // on the first deployer's units ALONE (the table's other army stands on
    // its side tray and its sweep is erased by the side's later placement)
    let roll: Vec<serde_json::Value> =
        serde_json::from_str(include_str!("fixtures/pregame_roll_off.json")).expect("roll-off fixture");
    let first_deployer: HashMap<i64, i64> = roll
        .iter()
        .map(|r| (r["seed"].as_i64().unwrap(), r["deploy_order"][0].as_i64().unwrap()))
        .collect();
    for d in &fx {
        let seed = d["seed"].as_i64().unwrap();
        let board = boards.get(&(500000 + seed)).expect("board for seed");
        let cells = Cells::from_terrain(board);
        let lay = objectives::generate(500000 + seed, &serde_json::json!("d3+2"), &zones, &cells, 72.0, 48.0);
        assert!(!lay.positions.is_empty(), "seed {seed}: rulebook objectives");
        let objs: Vec<(f64, f64)> = lay
            .positions.iter()
            .map(|&(x, z)| ((x as f64 * IN2M) as f32 as f64, (z as f64 * IN2M) as f32 as f64))
            .collect();
        // --- placement (step 6d: the finish no longer rides deploy_side) ---
        let zone_of = |slot: &str| {
            if slot == "1" {
                deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048)
            } else {
                deployment::Rect::new(-0.9144, 0.3048, 1.8288, 0.3048)
            }
        };
        let build = |slot: &str| {
            let side = &d["sides"][slot];
            // the FULL roster (draw-phase view, ambush units included at their
            // list positions — the draw phases run over it; the placed-only
            // units map carries the geometry)
            let roster = side["roster"].as_array().unwrap();
            let specs: Vec<UnitSpec> = roster
                .iter()
                .map(|r| {
                    let key = r[0].as_str().unwrap();
                    let g = &side["units"][key];
                    let model_shapes: Vec<deployment::ModelShape> = if g.is_null() {
                        Vec::new()
                    } else {
                        g["model_shapes"]
                            .as_array().unwrap().iter()
                            .map(|s| deployment::ModelShape {
                                is_oval: s["is_oval"].as_bool().unwrap(),
                                w_mm: s["w_mm"].as_i64().unwrap(),
                                d_mm: s["d_mm"].as_i64().unwrap(),
                                tough: s["tough"].as_i64().unwrap(),
                                n: s["n"].as_u64().unwrap() as usize,
                            })
                            .collect()
                    };
                    UnitSpec {
                        shapes: Vec::new(),
                        zone: None,
                        key: key.to_string(),
                        model_count: if g.is_null() { 0 } else { g["n_models"].as_i64().unwrap() },
                        // the dump's snapped value stays ONLY as the shape gate's
                        // cross-check artifact; the ladder reads the derived radius
                        base_r_m: if g.is_null() { 0.0 } else { g["base_r_m"].as_f64().unwrap() },
                        footprint: if g.is_null() {
                            Vec::new()
                        } else {
                            g["footprint"]
                                .as_array().unwrap().iter()
                                .map(|o| (o[0].as_f64().unwrap(), o[1].as_f64().unwrap()))
                                .collect()
                        },
                        scout: r[1].as_bool().unwrap(),
                        ambush: r[2].as_bool().unwrap(),
                        ignores_terrain: if g.is_null() { false } else { g["ignores_terrain"].as_bool().unwrap() },
                        vanguard: if g.is_null() { false } else { g["vanguard_pushed"].as_bool().unwrap() },
                        place_in_m: None,
                        points: 0,
                        embark_spaces: None,
                        re_deploy: false,
                        re_deployed: false,
                        skirmish: false,
                        re_deploy_max_units: None,
                        transport_capacity: 0,
                        facing_rad: if g.is_null() { 0.0 } else { g["facing_rad"].as_f64().unwrap() },
                        model_shapes,
                        block: None,
                    }
                })
                .collect();
            (specs, zone_of(slot))
        };
        let (specs1, zone1) = build("1");
        let (specs2, zone2) = build("2");
        // The corpus was recorded at epoch 15 — the directional-push leg, byte-exact.
        let mut sd1 = deployment::deploy_side(&specs1, &zone1, &objs, board, d["sides"]["1"]["seed_value"].as_i64().unwrap(), 15);
        let mut sd2 = deployment::deploy_side(&specs2, &zone2, &objs, board, d["sides"]["2"]["seed_value"].as_i64().unwrap(), 15);
        // draw-phase integrity, pinned END-TO-END here: order, sections,
        // fills, reserved, flag laws.
        let assert_draws = |slot: &str, sd: &deployment::SideDeploy| {
            let side = &d["sides"][slot];
            let want_order: Vec<&str> = side["placement_order"]
                .as_array().unwrap().iter()
                .map(|v| v.as_str().unwrap()).collect();
            let got_order: Vec<&str> = sd.placements.iter().map(|p| p.key.as_str()).collect();
            assert_eq!(got_order, want_order, "seed {seed} s{slot}: placement order");
            assert_eq!(sd.fills.len(), side["fills"].as_array().unwrap().len(), "seed {seed} s{slot}: fills");
            // step 6e guard: a transport fill would re-key the tray snapshot's
            // roster ids between snapshot and dump — prove the corpus keeps it
            // absent so the tray-row keys stay aligned
            assert!(side["fills"].as_array().unwrap().is_empty(), "seed {seed} s{slot}: fills must stay corpus-absent");
            let want_reserved: Vec<&str> = side["reserved"]
                .as_array().unwrap().iter()
                .map(|v| v.as_str().unwrap()).collect();
            let got_reserved: Vec<&str> = sd.reserved.iter().map(|k| k.as_str()).collect();
            assert_eq!(got_reserved, want_reserved, "seed {seed} s{slot}: reserved");
        };
        assert_draws("1", &sd1);
        assert_draws("2", &sd2);
        // --- the FINISHES, in the table's per-side order (step 6d + 6e trays) ---
        let walls = board.walls_world_m();
        // step 6e — the PRE-GAME side-tray rows, INPUT (pregame_dump.gd
        // `tray_models`): the table's spot check (`deployment::deploy_spot_free`) sees the
        // tray-standing models of BOTH armies through both finishes, so the
        // twin's snapshot consults them during replay — a unit's row is live
        // until its replay placement. The rows must be RESOLVE-inert state
        // (no base overlap, off forbidden rest — the resolve moves a unit only
        // on overlap) — asserted below per side. NOT asserted: the 1"-link /
        // 9"-chain coherency of tray rows — it does NOT hold (measured: seed
        // 25 s1 Hive Swarms, mixed 40/25 mm base spacing breaks edge
        // adjacency), i.e. the table's finish repair CAN re-place tray models
        // (UNSURE-(b) scope: erased for units that later deploy, persistent
        // only for ambush rows — the snapshot stays the pre-repair state).
        let tray_rows = |slot: &str, _placed: &std::collections::HashSet<String>| -> Vec<([f32; 2], f64)> {
            d["sides"][slot]["tray_models"]
                .as_array().unwrap().iter()
                .flat_map(|r| {
                    r["models"].as_array().unwrap().iter()
                        .map(|m| {
                            ([m[0].as_f64().unwrap() as f32, m[1].as_f64().unwrap() as f32],
                                m[2].as_f64().unwrap())
                        })
                })
                .collect()
        };
        let placed_keys = |slot: &str| -> std::collections::HashSet<String> {
            d["sides"][slot]["units"].as_object().unwrap().keys().cloned().collect()
        };
        for slot in ["1", "2"] {
            let flat: Vec<([f32; 2], f64)> = tray_rows(slot, &std::collections::HashSet::new());
            // the unit's base_r_m upper-bounds every model's radius (the hero
            // fold dominates — step 6c), so this circle law is conservative
            let placed_models: Vec<([f32; 2], f64)> = d["sides"][slot]["units"]
                .as_object().unwrap().values()
                .flat_map(|v| {
                    let r_u = v["base_r_m"].as_f64().unwrap();
                    v["models"].as_array().unwrap().iter()
                        .map(move |m| {
                            ([m[0].as_f64().unwrap() as f32, m[1].as_f64().unwrap() as f32], r_u)
                        })
                })
                .collect();
            for (pi, (p, r_p)) in flat.iter().enumerate() {
                assert!(
                    !deployment::world_forbidden(board, walls, (p[0] as f64, p[1] as f64), *r_p),
                    "seed {seed} s{slot}: tray model {pi} on forbidden rest"
                );
                // the resolve moves a unit only past a 0.01" OVERLAP edge gap
                // (RESOLVE_EPSILON_IN) on REAL base shapes; this assert runs on
                // bounding CIRCLES, which overstate oval overlaps by up to the
                // base's long/short half-axis difference (measured worst
                // -0.0089 m: the Artillery Great Beast's 0.0967 bounding circle
                // swallows a row neighbour the real oval clears) — the guard is
                // a coarse pile-up check at -5 cm, not a shape law
                for (qi, (q, r_q)) in flat.iter().enumerate().skip(pi + 1) {
                    let (dx, dy) = ((p[0] - q[0]) as f64, (p[1] - q[1]) as f64);
                    let gap = (dx * dx + dy * dy).sqrt() - r_p - r_q;
                    assert!(
                        gap >= -0.05,
                        "seed {seed} s{slot}: tray bases overlap ({pi},{qi}) gap {gap:.5}"
                    );
                }
                for (qm, r_m) in &placed_models {
                    let (dx, dy) = ((p[0] - qm[0]) as f64, (p[1] - qm[1]) as f64);
                    let gap = (dx * dx + dy * dy).sqrt() - r_p - r_m;
                    assert!(
                        gap >= -0.05,
                        "seed {seed} s{slot}: tray model {pi} overlaps a placed base gap {gap:.5}"
                    );
                }
            }
        }
        let finish_side = |sd: &mut deployment::SideDeploy, specs: &[UnitSpec], zone: &deployment::Rect,
                           tray: &[([f32; 2], f64)]| {
            let st = deployment::settle_units(specs, sd, zone);
            let mut units: Vec<deployment::SettleUnit> = st.iter().map(|p| p.1.clone()).collect();
            deployment::deploy_finish_all(&mut units, board, walls, tray, nml_core::acts::EPOCH_126_DEPLOY_CARGO_ABOARD);
            for (i, (pi, _)) in st.iter().enumerate() {
                sd.placements[*pi].models = units[i].models.iter().map(|m| (m[0] as f64, m[1] as f64)).collect();
            }
        };
        // FIRST finish: the first deployer's units alone; its spot-free gate
        // sees the deployer's own tray remainders PLUS the whole second army
        // on its side tray (nothing of that side is placed yet)
        let (dep_slot, oth_slot) = if first_deployer[&seed] == 1 { ("1", "2") } else { ("2", "1") };
        let tray_first: Vec<([f32; 2], f64)> = tray_rows(dep_slot, &placed_keys(dep_slot)).into_iter()
            .chain(tray_rows(oth_slot, &std::collections::HashSet::new())).collect();
        if first_deployer[&seed] == 1 {
            finish_side(&mut sd1, &specs1, &zone1, &tray_first);
        } else {
            finish_side(&mut sd2, &specs2, &zone2, &tray_first);
        }
        // SECOND finish: BOTH rosters, get_all_game_units order (slot-1 roster
        // then slot-2) — the cross-slot re-sweep of the first side's units;
        // both sides' tray remainders (the ambush/undeployed rows) are live
        let p1 = placed_keys("1");
        let p2 = placed_keys("2");
        let tray_second: Vec<([f32; 2], f64)> = tray_rows("1", &p1).into_iter()
            .chain(tray_rows("2", &p2)).collect();
        let st1 = deployment::settle_units(&specs1, &sd1, &zone1);
        let st2 = deployment::settle_units(&specs2, &sd2, &zone2);
        let mut all: Vec<deployment::SettleUnit> = st1.iter().map(|p| p.1.clone()).collect();
        let n1 = all.len();
        all.extend(st2.iter().map(|p| p.1.clone()));
        deployment::deploy_finish_all(&mut all, board, walls, &tray_second, nml_core::acts::EPOCH_126_DEPLOY_CARGO_ABOARD);
        for (i, (pi, _)) in st1.iter().enumerate() {
            sd1.placements[*pi].models = all[i].models.iter().map(|m| (m[0] as f64, m[1] as f64)).collect();
        }
        for (i, (pi, _)) in st2.iter().enumerate() {
            sd2.placements[*pi].models = all[n1 + i].models.iter().map(|m| (m[0] as f64, m[1] as f64)).collect();
        }
        // --- comparisons (unchanged law) ---
        for slot in ["1", "2"] {
            let zone = zone_of(slot);
            let side = &d["sides"][slot];
            let sd = if slot == "1" { &sd1 } else { &sd2 };
            let mut side_all_exact = true;
            let mut diverged_earlier = false;
            for p in &sd.placements {
                let u = &side["units"][p.key.as_str()];
                assert!(!u["scout"].as_bool().unwrap() && !u["vanguard_pushed"].as_bool().unwrap(),
                    "corpus has no scouts/vanguards");
                assert_eq!(p.section, u["section"].as_i64().unwrap(), "seed {seed} s{slot} {}: section", p.key);
                assert_eq!(p.models.len(), u["n_models"].as_u64().unwrap() as usize,
                    "seed {seed} s{slot} {}: model count", p.key);
                n += 1;
                let spot_r = (u["spot"][0].as_f64().unwrap(), u["spot"][1].as_f64().unwrap());
                let dist = ((p.spot.0 - spot_r.0) * (p.spot.0 - spot_r.0)
                    + (p.spot.1 - spot_r.1) * (p.spot.1 - spot_r.1)).sqrt();
                if (dump_quant_gd(p.spot.0) - dump_quant_gd(spot_r.0)).abs() < 1e-9
                    && (dump_quant_gd(p.spot.1) - dump_quant_gd(spot_r.1)).abs() < 1e-9
                {
                    exact += 1;
                } else {
                    if dist <= 0.025 + DUMP_QUANT { within += 1; } else { mismatch += 1; }
                    side_all_exact = false;
                    let class = if diverged_earlier {
                        "cascade-from-earlier"
                    } else {
                        let sec = deployment::section_rect(&zone, u["section"].as_i64().unwrap());
                        let s_t = deployment::nearest_objective_distance(p.spot, &objs, &sec);
                        let s_r = deployment::nearest_objective_distance(spot_r, &objs, &sec);
                        if s_t <= s_r { "permissive" } else { "strict" }
                    };
                    if diverged_earlier {
                        first_div.push((seed, slot.to_string(), String::new(), class));
                    } else {
                        first_div.push((seed, slot.to_string(), u["name"].as_str().unwrap().to_string(), class));
                        diverged_earlier = true;
                    }
                }
                // models: the twin's post-resolve grid vs the fixture's settled nodes
                // (the coherency repair half of deploy_finish is step 6c)
                models_total += 1;
                let dump_models: Vec<(f64, f64)> = u["models"]
                    .as_array().unwrap().iter()
                    .map(|m| (m[0].as_f64().unwrap(), m[1].as_f64().unwrap()))
                    .collect();
                let all_exact = p.models.len() == dump_models.len()
                    && p.models.iter().zip(&dump_models).all(|(t, m)| {
                        (dump_quant_gd(t.0) - dump_quant_gd(m.0)).abs() < 1e-9
                            && (dump_quant_gd(t.1) - dump_quant_gd(m.1)).abs() < 1e-9
                    });
                if all_exact {
                    models_exact += 1;
                } else {
                    let worst = p.models.iter().zip(&dump_models)
                        .map(|(t, m)| ((t.0 - m.0) * (t.0 - m.0) + (t.1 - m.1) * (t.1 - m.1)).sqrt())
                        .fold(0.0f64, f64::max);
                    models_worst.push((worst, seed, slot.to_string(), u["name"].as_str().unwrap().to_string()));
                }
            }
            sides_total += 1;
            if side_all_exact {
                sides_exact += 1;
            } else {
                side_mismatch_count += 1;
            }
        }
    }
    models_worst.sort_by(|a, b| b.0.total_cmp(&a.0));
    let permissive = first_div.iter().filter(|c| c.3 == "permissive").count();
    let strict = first_div.iter().filter(|c| c.3 == "strict").count();
    let cascade = first_div.iter().filter(|c| c.3 == "cascade-from-earlier").count();
    eprintln!(
        "END-TO-END replay: units {n} — spots {exact} EXACT / {within} within / {mismatch} MISMATCH; \
         sides {sides_exact}/{sides_total} all-exact ({side_mismatch_count} failing)"
    );
    eprintln!("models (post-resolve twin vs settled fixture): {models_exact}/{models_total} units exact; worst deviations:");
    for w in models_worst.iter().take(5) {
        eprintln!("  {:.4} m — seed {} s{} {}", w.0, w.1, w.2, w.3);
    }
    eprintln!(
        "first-diverging units per failing side: {permissive} permissive / {strict} strict / \
         {cascade} cascade-from-earlier"
    );
    for (seed, slot, name, class) in first_div.iter().filter(|c| c.3 != "cascade-from-earlier") {
        eprintln!("  first-divergence: seed {seed} s{slot} {name} [{class}]");
    }
    assert_eq!(n, 1060, "the full 100-dump corpus");
    assert_eq!(sides_total, 200, "both sides of every dump");
    assert_eq!(models_total, 1060, "every unit's models compared");
}

// ==== NML-1152 step 6c — THE SHAPE-DERIVATION GATE ====
//
// The coordinator's decision on open point 5: the dump carries the TRUE
// per-unit base shape as a GATE ORACLE; the twin keeps deriving its shapes
// from the lists (its production path — `list_to_profile.deploy_base_groups`,
// the AF-base parse + Tough fallback + mount/manifest links, and the
// attached-hero fold of `_deploy_models` :10239-10245). The gate: derived
// group-0 shape vs the oracle on every unit; group model counts sum to the
// deployed model count; and the derived deploy radius
// (`deploy_base_radius_of` = `_deploy_base_radius` :10263-10267 with the
// 0.016 floor, host + heroes) equals the dump's base_r_m at its 1e-4
// snappedf quantum. Verified during the step over the raw dumps: 1060/1060
// shapes and 1060/1060 radii — this test keeps both derivations pinned
// against drift.

#[test]
fn shape_derivation_matches_every_oracle_base() {
    let fx: Vec<serde_json::Value> =
        serde_json::from_str(include_str!("fixtures/pregame_pipeline.json")).expect("fixture parses");
    let (mut n, mut shape_exact, mut radius_exact, mut groups_total) = (0usize, 0usize, 0usize, 0usize);
    let mut multi_group = 0usize;
    let mut ovals = 0usize;
    for d in &fx {
        let seed = d["seed"].as_i64().unwrap();
        for slot in ["1", "2"] {
            for (key, g) in d["sides"][slot]["units"].as_object().unwrap() {
                if g.is_null() {
                    continue; // ambush-reserve row, no geometry
                }
                n += 1;
                let name = g["name"].as_str().unwrap();
                let groups: Vec<deployment::ModelShape> = g["model_shapes"]
                    .as_array().unwrap().iter()
                    .map(|s| deployment::ModelShape {
                        is_oval: s["is_oval"].as_bool().unwrap(),
                        w_mm: s["w_mm"].as_i64().unwrap(),
                        d_mm: s["d_mm"].as_i64().unwrap(),
                        tough: s["tough"].as_i64().unwrap(),
                        n: s["n"].as_u64().unwrap() as usize,
                    })
                    .collect();
                assert!(!groups.is_empty(), "seed {seed} s{slot} {key} {name}: no shape groups");
                groups_total += groups.len();
                if groups.len() > 1 {
                    multi_group += 1;
                }
                if groups[0].is_oval {
                    ovals += 1;
                }
                assert_eq!(
                    groups.iter().map(|g| g.n).sum::<usize>(),
                    g["n_models"].as_u64().unwrap() as usize,
                    "seed {seed} s{slot} {key} {name}: group model counts vs deployed models"
                );
                let oracle = &g["oracle_base"];
                assert_eq!(
                    (groups[0].is_oval, groups[0].w_mm, groups[0].d_mm),
                    (
                        oracle["is_oval"].as_bool().unwrap(),
                        oracle["w_mm"].as_i64().unwrap(),
                        oracle["d_mm"].as_i64().unwrap()
                    ),
                    "seed {seed} s{slot} {key} {name}: derived shape vs oracle"
                );
                shape_exact += 1;
                let spec = UnitSpec {
                    key: key.clone(),
                    model_count: g["n_models"].as_i64().unwrap(),
                    facing_rad: g["facing_rad"].as_f64().unwrap(),
                    model_shapes: groups,
                    ..Default::default()
                };
                let r = deployment::deploy_base_radius_of(&spec);
                let dump_r = g["base_r_m"].as_f64().unwrap();
                assert_eq!(
                    (r * 10000.0).round() / 10000.0, dump_r,
                    "seed {seed} s{slot} {key} {name}: derived deploy radius vs dump"
                );
                radius_exact += 1;
            }
        }
    }
    eprintln!(
        "SHAPE GATE: derivation {shape_exact}/{n} exact / {} differing; \
         deploy radius {radius_exact}/{n} at the dump quantum; \
         {groups_total} shape groups over {n} units ({multi_group} hero-folded, {ovals} oval leads)",
        n - shape_exact
    );
    assert_eq!(n, 1060, "the full 100-dump corpus");
}

/// The Scout band, pinned synthetically where the corpus cannot (0 scout
/// units): the zone extends 12" toward the table centre, whole width
/// (solo_controller.gd:9051-9055) — side 1's band reaches z = 0 (the table
/// centre), side 2's likewise; the far edge stays put.
#[test]
fn scout_band_extends_twelve_inches_forward() {
    let side1 = deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let band1 = deployment::scout_extended_zone(&side1, -0.3048);
    assert!((band1.pos.1 - -0.6096).abs() < 1e-6, "near edge unchanged: {band1:?}");
    assert!((band1.end().1 - 0.0).abs() < 1e-6, "far edge reaches the centre: {band1:?}");
    let side2 = deployment::Rect::new(-0.9144, 0.3048, 1.8288, 0.3048);
    let band2 = deployment::scout_extended_zone(&side2, 0.3048);
    assert!((band2.pos.1 - 0.0).abs() < 1e-6, "side 2 extends to the centre: {band2:?}");
    assert!((band2.end().1 - 0.6096).abs() < 1e-6, "far edge unchanged: {band2:?}");
}

// ---- the AMBUSH ARRIVAL (SPEC ambush arrival S3 + S5) --------------------
// `deployment::arrive_one` against `SoloController._try_place_reserve_unit`
// (solo_controller.gd:10044-10112). Synthetic boards on purpose: the recorded
// corpora DO carry arrivals (measured: 91 arriving units in 77 of qbg_ref's
// 168 games), but a recorded case pins the whole pipeline at once and cannot
// isolate ONE ring — that is step S4's fixture. Each test below moves exactly
// one input and states what must move with it.

/// A board with no cells, no sandbox and no walls: `spot_blocked` then answers
/// false everywhere, so the RINGS decide the spot and nothing else does.
fn empty_board() -> Terrain {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "walls": [],
        "cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0,
                        "grid_size_inches": 6.0, "inches_to_meters": IN2M},
    }))
    .expect("plain terrain");
    Terrain::build(&plain)
}

/// The whole table, 6x4 ft (main.gd:10428-10431 — `table_size * 0.3048`,
/// centred).
fn table_rect() -> deployment::Rect {
    deployment::Rect::new(-6.0 * 0.3048 / 2.0, -4.0 * 0.3048 / 2.0, 6.0 * 0.3048, 4.0 * 0.3048)
}

/// The whole table as the AMBUSH arrival zone — the plain-rectangle variant,
/// which is what every arrival did before the zone parameter existed.
fn arrival_zone() -> deployment::ArrivalZone {
    deployment::ArrivalZone::Rect(table_rect())
}

/// One enemy model dead centre, on the single objective, so the objective-near
/// scan WANTS the middle and only the ring pushes it away. `pad_m` is a 30 mm
/// base: the book measures closest point to closest point.
fn centre_enemy(min_dist_m: f64) -> Vec<deployment::ArrivalEnemy> {
    vec![deployment::ArrivalEnemy { pos: (0.0, 0.0), min_dist_m, pad_m: 0.015 }]
}

fn arrive(
    enemies: &[deployment::ArrivalEnemy],
    beacons: &[deployment::ArrivalBeacon],
    own_ring_m: f64,
) -> ((f64, f64), Vec<deployment::Occupied>) {
    let board = empty_board();
    let mut occ: Vec<deployment::Occupied> = Vec::new();
    let spot = deployment::arrive_one(
        &arrival_zone(),
        &[(0.0, 0.0)],
        &mut occ,
        enemies,
        beacons,
        own_ring_m,
        &board,
        0.05,
        &[],
        0.015,
        false,
    );
    (spot, occ)
}

/// (a) A plain Ambush arrival keeps 9" from the enemy MODEL, and the gap is
/// measured edge to edge — `pad_m` rides on top of the ring, so the centre
/// distance must clear 9" + the enemy's base radius. RED: drop `+ e.pad_m`
/// from the ring and the second assertion fails by exactly that base radius.
#[test]
fn a_plain_ambusher_arrives_outside_nine_inches_edge_to_edge() {
    let ring = deployment::AMBUSH_MIN_ENEMY_DIST_M;
    let (spot, _) = arrive(&centre_enemy(0.0), &[], ring);
    let d = (spot.0 * spot.0 + spot.1 * spot.1).sqrt();
    // `spot_free` compares centre distance against `radius + o.radius`
    // (ai_deployment.gd:247-252), so the floor is the ring PLUS the enemy's
    // base radius PLUS the arriving footprint's own radius.
    let floor = ring + 0.015 + 0.05;
    assert!(spot.0.is_finite(), "a 6x4 ft table has room outside 9\": {spot:?}");
    assert!(d >= ring, "inside the 9\" ring: {d} < {ring}");
    assert!(d >= floor, "the enemy's base radius pads the ring: {d} < {floor}");
    assert!(
        d < floor + deployment::DEPLOY_SPOT_STEP_M,
        "and it hugs the ring within one scan step — the objective is at the centre: {d}"
    );
}

/// (b) Infiltrate's 3" concession lands the SAME unit measurably closer.
#[test]
fn an_infiltrator_arrives_at_three_inches_not_nine() {
    let (nine, _) = arrive(&centre_enemy(0.0), &[], deployment::AMBUSH_MIN_ENEMY_DIST_M);
    let (three, _) = arrive(&centre_enemy(0.0), &[], 0.0762 / 0.0254 * IN2M);
    let (dn, dt) = (nine.0.hypot(nine.1), three.0.hypot(three.1));
    assert!(dt >= 0.0762, "still outside 3\": {dt}");
    assert!(dt < dn - 0.1, "3\" is measurably closer than 9\": {dt} vs {dn}");
}

/// (c) Repel Ambushers OVERRIDES the concession: the same Infiltrate arriver,
/// against an enemy projecting 12", must land outside 12" — not outside 3".
/// RED: write the ring as `own_ring_m` instead of
/// `own_ring_m.max(e.min_dist_m)` and the unit lands inside 12".
#[test]
fn repel_ambushers_overrides_the_infiltrate_concession() {
    let own = 0.0762 / 0.0254 * IN2M;
    let repel = 12.0 * IN2M;
    let (spot, _) = arrive(&centre_enemy(repel), &[], own);
    let d = spot.0.hypot(spot.1);
    assert!(spot.0.is_finite(), "still room outside 12\": {spot:?}");
    assert!(d >= repel, "the max() is the whole rule: {d} < {repel}");
}

/// (d) No legal spot -> `(INF, INF)`, and NOTHING is booked into `occupied`:
/// the unit stays in reserve for a later round (:10098-10099). There is no
/// `least_blocked_spot` fallback on this path and there must never be one.
#[test]
fn an_arrival_with_no_legal_spot_stays_in_reserve() {
    let board = empty_board();
    let mut occ: Vec<deployment::Occupied> = Vec::new();
    // A 60" ring around the table centre covers every cell of a 6x4 ft table.
    let wall = vec![deployment::ArrivalEnemy { pos: (0.0, 0.0), min_dist_m: 60.0 * IN2M, pad_m: 0.0 }];
    let spot = deployment::arrive_one(
        &arrival_zone(), &[(0.0, 0.0)], &mut occ, &wall, &[],
        deployment::AMBUSH_MIN_ENEMY_DIST_M, &board, 0.05, &[], 0.015, false,
    );
    assert!(spot.0.is_infinite() && spot.1.is_infinite(), "held back, got {spot:?}");
    assert!(occ.is_empty(), "a held-back unit books nothing");
}

/// The tie rule is law (`ai_deployment.gd:110`, a strict `<`): the scan runs y
/// OUTER / x INNER and the FIRST minimum wins. Two grid cells are DERIVED from
/// the scan itself (no hard-coded floats), then handed in as the objective
/// list: a cell sitting exactly on an objective scores exactly `0.0`, so the
/// two tie bit-for-bit and only the order decides. RED: turn `score <
/// best_score` into `<=` and the LATER cell wins instead.
#[test]
fn equal_scores_resolve_to_the_smallest_y_then_smallest_x() {
    let zone = deployment::Rect::new(-0.1, -0.1, 0.2, 0.2);
    let none = |_: (f64, f64)| false;
    let far = [(0.5, 0.5)];
    let step = deployment::DEPLOY_SPOT_STEP_M;
    let a = deployment::best_spot(&zone, &far, &[], 0.0, &none, step, &[], 0.0, f64::INFINITY);
    let block = vec![deployment::Occupied { pos: a, radius: 0.001 }];
    let b = deployment::best_spot(&zone, &far, &block, 0.0, &none, step, &[], 0.0, f64::INFINITY);
    assert!(a.0.is_finite() && b.0.is_finite() && a != b, "two distinct grid cells: {a:?} {b:?}");

    let board = empty_board();
    let mut occ: Vec<deployment::Occupied> = Vec::new();
    let objs = [a, b];
    let spot = deployment::arrive_one(
        &deployment::ArrivalZone::Rect(zone), &objs, &mut occ, &[], &[], 0.0, &board, 0.0, &[],
        0.0, false,
    );
    let earlier = if (a.1, a.0) < (b.1, b.0) { a } else { b };
    let later = if (a.1, a.0) < (b.1, b.0) { b } else { a };
    assert_eq!(spot, earlier, "first minimum in scan order wins, not {later:?}");
    assert!(
        earlier.1 < later.1 || (earlier.1 == later.1 && earlier.0 < later.0),
        "y outer, x inner: {earlier:?} before {later:?}"
    );
}

/// S5 — the Ambush Beacon pass runs FIRST and against `occupied` alone, so a
/// beacon standing right on top of a 12" Repel Ambushers carrier still lands
/// the arriver inside its own 6" circle: EVERY enemy distance restriction is
/// waived in there (maintainer ruling, :9760-9764).
#[test]
fn a_beacon_waives_even_repel_ambushers_twelve_inches() {
    let beacon = vec![deployment::ArrivalBeacon {
        pos: (0.0, 0.0),
        radius_m: deployment::AMBUSH_BEACON_RADIUS_IN * IN2M,
    }];
    let (spot, occ) = arrive(&centre_enemy(12.0 * IN2M), &beacon, deployment::AMBUSH_MIN_ENEMY_DIST_M);
    let d = spot.0.hypot(spot.1);
    assert!(spot.0.is_finite(), "the beacon pass found a spot: {spot:?}");
    assert!(d <= 6.0 * IN2M + deployment::BEACON_EPS_M, "inside the circle: {d}");
    assert!(d < 12.0 * IN2M, "and inside the 12\" ring the waiver dropped: {d}");
    assert_eq!(occ.len(), 1, "the spot is booked for the next arrival");
}

/// S5's own RED — the distance RE-CHECK. `best_spot` scans the beacon
/// circle's BOUNDING BOX, whose corners lie up to `r*(sqrt(2)-1)` outside the
/// circle. Here everything strictly INSIDE the circle is already taken, so the
/// only free cells in the box are outside it. Without the
/// `distance_to(bpos) > brad + BEACON_EPS_M` rejection (:10066) the arriver
/// takes one and claims a waiver it never earned; with it the beacon pass
/// declines and the RINGED search answers instead — outside 9", not a
/// hair outside 6".
#[test]
fn a_box_corner_outside_the_beacon_circle_is_rejected() {
    let board = empty_board();
    let brad = 6.0 * IN2M;
    let beacon = vec![deployment::ArrivalBeacon { pos: (0.0, 0.0), radius_m: brad }];
    // A point unit (radius 0, no footprint) so `spot_free` compares the centre
    // distance against this disc alone: free means "just outside the circle".
    let mut occ: Vec<deployment::Occupied> =
        vec![deployment::Occupied { pos: (0.0, 0.0), radius: brad + 0.001 }];
    let spot = deployment::arrive_one(
        &arrival_zone(), &[(0.0, 0.0)], &mut occ, &centre_enemy(0.0), &beacon,
        deployment::AMBUSH_MIN_ENEMY_DIST_M, &board, 0.0, &[], 0.0, false,
    );
    let d = spot.0.hypot(spot.1);
    assert!(spot.0.is_finite(), "the ringed search still answers: {spot:?}");
    assert!(
        d > brad + deployment::BEACON_EPS_M,
        "no waiver was claimed from outside the circle: {d} vs {brad}"
    );
    assert!(
        d >= deployment::AMBUSH_MIN_ENEMY_DIST_M + 0.015,
        "so the 9\" ring (plus the enemy's base) applied instead: {d}"
    );
}

// ---- the ARRIVAL ZONE (S5 seam, part 1) ---------------------------------
// `arrive_one`'s first parameter grew from a bare `Rect` into an
// `ArrivalZone`. These three pin what that may and may not do.

/// THE PIN. A `Rect` zone must search exactly the rectangle the bare `&Rect`
/// searched — so the ringed pass is rebuilt here BY HAND, out of `best_spot`
/// plus the enemy rings, and compared against what `arrive_one` answers. A
/// refactor that shifts the scan by a single cell fails on this line.
#[test]
fn a_rect_zone_searches_exactly_what_the_bare_rect_searched() {
    let board = empty_board();
    let ring = deployment::AMBUSH_MIN_ENEMY_DIST_M;
    let enemies = centre_enemy(0.0);
    let search: Vec<deployment::Occupied> = enemies
        .iter()
        .map(|e| deployment::Occupied {
            pos: e.pos,
            radius: ring.max(e.min_dist_m) + e.pad_m,
        })
        .collect();
    let blocked = |p: (f64, f64)| deployment::spot_blocked(&board, p, false, 0.05, &[], 0.015);
    let bare = deployment::best_spot(
        &table_rect(), &[(0.0, 0.0)], &search, 0.05, &blocked, deployment::DEPLOY_SPOT_STEP_M,
        &[], 0.015, f64::INFINITY,
    );
    let (spot, _) = arrive(&enemies, &[], ring);
    assert!(bare.0.is_finite(), "the hand-built search answers at all: {bare:?}");
    assert_eq!(spot, bare, "the zone parameter moved an arrival it must not move");
}

/// The strip is FOUR bands, not a rectangle with a hole. The base below sits
/// 0.04 m short of the inner corner on BOTH axes: it is fully inside neither
/// the left band nor the near one, so the table refuses it (:6089-6098) —
/// while its distance to the inner rectangle is 0.057 m, more than its own
/// radius, so a "clear of the middle" test would have waved it through.
#[test]
fn an_edge_strip_refuses_the_diagonal_corner_a_hole_would_admit() {
    let table = table_rect();
    let band = 12.0 * IN2M;
    let zone = deployment::ArrivalZone::EdgeStrip { table, band_m: band };
    let r = 0.05;
    let gap = 0.04;
    let corner = (table.pos.0 + band - gap, table.pos.1 + band - gap);
    assert!(
        gap.hypot(gap) > r,
        "the fixture IS the corner case: {} m clear of the inner rect, over the {r} m base",
        gap.hypot(gap)
    );
    assert!(!zone.admits(corner, r, &[], 0.0), "fully inside NO single band, so refused");
    // The controls: one radius in from the left edge is fully inside the left
    // band, and the table centre is inside none of the four.
    assert!(zone.admits((table.pos.0 + r + 0.01, 0.0), r, &[], 0.0), "hard against the left edge");
    assert!(!zone.admits((0.0, 0.0), r, &[], 0.0), "the middle of the table is no band");
}

/// The zone decides where the unit lands, on the same inputs. One objective in
/// the table centre pulls the plain rectangle's scan straight to the middle;
/// with the 12" band the very same call must answer inside a band instead.
#[test]
fn an_edge_strip_arrival_lands_inside_the_band() {
    let board = empty_board();
    let table = table_rect();
    let band = 12.0 * IN2M;
    let (r, obj) = (0.05, [(0.0, 0.0)]);
    let mut occ: Vec<deployment::Occupied> = Vec::new();
    let plain = deployment::arrive_one(
        &arrival_zone(), &obj, &mut occ, &[], &[], 0.0, &board, r, &[], 0.015, false,
    );
    let mut occ2: Vec<deployment::Occupied> = Vec::new();
    let strip = deployment::arrive_one(
        &deployment::ArrivalZone::EdgeStrip { table, band_m: band }, &obj, &mut occ2, &[], &[],
        0.0, &board, r, &[], 0.015, false,
    );
    let end = table.end();
    let in_band = |p: (f64, f64)| {
        (p.0 + r) - table.pos.0 <= band
            || end.0 - (p.0 - r) <= band
            || (p.1 + r) - table.pos.1 <= band
            || end.1 - (p.1 - r) <= band
    };
    assert!(strip.0.is_finite(), "the band offers a spot: {strip:?}");
    assert!(in_band(strip), "the copy stands within 12\" of an edge: {strip:?}");
    assert!(!in_band(plain), "and the plain rectangle answered the middle: {plain:?}");
    assert_eq!(occ2.len(), 1, "the spot is booked for the next arrival");
}

/// `arrive_unit` brings the unit back with the strength it PARKED. RED: read
/// `wounds` from `Profile.wounds_max` instead of `dormant_wounds` and the
/// damaged model comes back healed (3 instead of 2).
#[test]
fn arrive_unit_rebuilds_the_parked_strength_not_a_fresh_one() {
    const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "p1_0_a":{"unit_id":"p1_0_a","name":"A","quality":4,"defense":3,"tough":3,
        "wounds_max":[3,3,3],"model_count":3,"caster_value":0,"base_radius":0.02,
        "game_system":"gf","faction_folder":"alien_hives","special_rules":[],
        "item_grants":[],"attached_hero_rules":[],
        "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;
    const PLAIN: &str = r#"{"round":2,"rounds_total":4,"scoring":"end","units":{
        "p1_0_a":{"player":1,"alive":0,"wounds":[],"radii":[],"positions":[],
          "in_cover":false,"shaken":false,"fatigued":false,"activated":false,
          "casts":0,"morale_bonus":0,"aircraft":false,"dormant":true,
          "dormant_models":3,"dormant_wounds":[2,3,3],"ambush_arrived_round":-1,
          "earliest_arrival_round":2,"wound_frac":0.0,"mods":{},"mods_base":{},
          "bands":{"advance":6.0,"rush":12.0}}}}"#;
    let header = nml_core::acts::read_act_header(HEADER).expect("header");
    let mut cache = nml_core::state::ProfileCache::new(header.profiles);
    let mut roster = None;
    let mut st = nml_core::io::state_from_json(PLAIN, &mut cache, &mut roster).expect("state");
    let us = nml_core::unit::UnitStatic { base_radius: 0.02, ..Default::default() };
    deployment::arrive_unit(&mut st, 0, (0.3, -0.4), 2, &us, &[], 0);
    assert_eq!(st.alive[0], 3);
    assert_eq!(st.wounds[0], vec![2, 3, 3], "the DAMAGED model stays damaged");
    assert_eq!(st.radii[0], vec![0.02, 0.02, 0.02]);
    assert_eq!(st.positions[0].len(), 3, "back on the table");
    assert!(!st.dormant[0]);
    assert_eq!(st.dormant_models[0], 0, "the tray strength is spent");
    assert!(st.dormant_wounds[0].is_empty());
    assert_eq!(st.ambush_arrived_round[0], 2, "no seizing or contesting this round");
    assert_eq!(st.earliest_arrival_round[0], -1, "capture() writes it only while dormant");
    assert!(!st.activated[0], "arriving is deployment, not an activation");
    // ...and the round trip carries none of the dormant keys back out.
    let back = nml_core::io::plain_of(&st).to_string();
    assert!(!back.contains("dormant_models"), "{back}");
}

/// GF Advanced Rules v3.5.1 p.6, "DEPLOYING ARMIES": the roll-off winner places
/// ONE unit, the opposing player places one, "and the players continue
/// alternating in placing one unit each, until all units have been deployed" —
/// then the Scout phase (B9) alternates the same way AFTER every normal unit of
/// BOTH armies is down, Ambush never queued. `deploy_side` deploys a whole side
/// at a time and cannot express any of that; `deploy_interleaved` can, and the
/// SEQUENCE is the claim under test.
///
/// Second claim, equally load-bearing: alternating REORDERS and moves nothing.
/// Each side scores against its own `occupied` only (solo_controller.gd:9044),
/// so every placement must stay byte-identical to `deploy_side`'s. If that ever
/// breaks, the deployment ladder has grown an enemy-aware term and every
/// recorded fixture needs re-recording — this test is the tripwire.
#[test]
fn deployment_alternates_one_unit_per_player() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let unit = |key: &str, scout: bool, ambush: bool| UnitSpec {
        key: key.into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        scout,
        ambush,
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..Default::default()
    };
    // side 1: 3 normals + 1 scout + 1 ambush (reserved, never queued)
    let specs1: Vec<UnitSpec> = vec![
        unit("a1", false, false), unit("a2", false, false), unit("a3", false, false),
        unit("a_scout", true, false), unit("a_ambush", false, true),
    ];
    // side 2: 4 normals + 1 scout — the longer roster finishes its main queue alone
    let specs2: Vec<UnitSpec> = vec![
        unit("b1", false, false), unit("b2", false, false), unit("b3", false, false),
        unit("b4", false, false), unit("b_scout", true, false),
    ];
    let zone1 = deployment::Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let zone2 = deployment::Rect::new(-0.9144, 0.3048, 1.8288, 0.3048);
    let objs = vec![(0.0_f64, 0.0_f64)];

    let won_by_1 = deployment::deploy_interleaved(
        &specs1, &specs2, &zone1, &zone2, &objs, &board, 7, 8, 1, 15);
    let slots: Vec<i64> = won_by_1.sequence.iter().map(|(s, _)| *s).collect();
    // mains 3 vs 4 -> 1,2,1,2,1,2 then side 2 alone; scouts 1 each -> 1,2
    assert_eq!(slots, vec![1, 2, 1, 2, 1, 2, 2, 1, 2], "winner first, strictly alternating: {:?}", won_by_1.sequence);
    let keys: Vec<&str> = won_by_1.sequence.iter().map(|(_, k)| k.as_str()).collect();
    assert!(keys[6].starts_with('b') && keys[6] != "b_scout",
        "the longer roster's last NORMAL lands alone, side 1 being out of units: {keys:?}");
    assert_eq!(&keys[7..], &["a_scout", "b_scout"], "the scout phase runs after BOTH main queues: {keys:?}");
    assert!(!keys.contains(&"a_ambush"), "an Ambush unit never enters a queue: {keys:?}");
    assert_eq!(won_by_1.side1.reserved, vec!["a_ambush".to_string()], "it is held in reserve");

    // The roll-off's other outcome: side 2 opens and keeps the priority.
    let won_by_2 = deployment::deploy_interleaved(
        &specs1, &specs2, &zone1, &zone2, &objs, &board, 7, 8, 2, 15);
    let slots2: Vec<i64> = won_by_2.sequence.iter().map(|(s, _)| *s).collect();
    assert_eq!(slots2, vec![2, 1, 2, 1, 2, 1, 2, 2, 1], "the other winner deploys first: {:?}", won_by_2.sequence);

    // REORDER ONLY: each side's placements are exactly deploy_side's, in the
    // same per-side order, at the same spots — for BOTH roll-off outcomes.
    let whole1 = deployment::deploy_side(&specs1, &zone1, &objs, &board, 7, 15);
    let whole2 = deployment::deploy_side(&specs2, &zone2, &objs, &board, 8, 15);
    for (tag, got) in [("winner 1", &won_by_1), ("winner 2", &won_by_2)] {
        assert_eq!(got.side1, whole1, "{tag}: side 1 unchanged by the interleave");
        assert_eq!(got.side2, whole2, "{tag}: side 2 unchanged by the interleave");
    }
}

// ==== STANDALONE_SWEEP row "Re-Deployment" — the game-start re-place ====
//
// GF v3.5.1 p.15: after all other units are deployed, apart from units set
// aside, the owner may take up to two friendly units off the table and deploy
// them again. The table executes it at the game-start transition —
// `redeployment_pass()` (solo_controller.gd:9762-9816), invoked from
// main.gd:1165-1174 — re-placing up to `max_units` carriers whose recorded
// deploy zone now offers a spot >= 3" (`REDEPLOY_MIN_GAIN_IN`,
// solo_controller.gd:9754) nearer the nearest objective. The core only
// stamped `re_deployment_max_units` (unit.rs:1067) and never re-placed
// anyone: in every core-simulated game the army stays where it first stood.
// The twin's `deployment::redeployment_pass` runs at the SAME moment (after
// both sides are deployed) with the table's own scan law.

/// The NEW leg — at `EPOCH_33_REDEPLOYMENT` a carrier whose recorded deploy
/// zone offers a spot >= 3" closer to the nearest objective RE-PLACES there:
/// the placement (spot + fixed-grid models) moves, the occupied truth of a
/// later carrier's scan sees the NEW position, and the table's own
/// record_decision line (solo_controller.gd:9809-9812) is written with the
/// gain in inches.
#[test]
fn redeployment_pass_replaces_carrier_toward_objective_at_epoch_28() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let mk = |key: &str| UnitSpec {
        key: key.into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        re_deploy: key == "redeploy_bearer",
        re_deploy_max_units: Some(2),
        model_shapes: vec![deployment::ModelShape {
            is_oval: false,
            w_mm: 32,
            d_mm: 32,
            tough: 1,
            n: 1,
        }],
        ..Default::default()
    };
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    // One marker south of side 1's zone: the carrier first stands at the zone's
    // y = -0.35 row (9.2" short of it), and the zone itself offers the y = -0.584
    // scan row — the 3"-gain rule is met with room to spare.
    let objs = vec![(0.0_f64, -0.66_f64)];
    let mut side1 = deployment::SideDeploy::default();
    side1.placements.push(deployment::Placement {
        key: "redeploy_bearer".into(),
        section: 2,
        scout: false,
        spot: (0.0, -0.35),
        vanguard_pushed: false,
        models: deployment::place_unit_models((0.0, -0.35), 1),
    });
    let mut side2 = deployment::SideDeploy::default();
    side2.placements.push(deployment::Placement {
        key: "anchor".into(),
        section: 2,
        scout: false,
        spot: (0.5, 0.5),
        vanguard_pushed: false,
        models: deployment::place_unit_models((0.5, 0.5), 1),
    });
    let out = deployment::redeployment_pass(
        &[mk("redeploy_bearer")], &[mk("anchor")], &mut side1, &mut side2,
        &zone_s, &zone_n, &objs, &board, nml_core::acts::EPOCH_33_REDEPLOYMENT,
    );
    assert_eq!(out.re_placed.len(), 1, "the carrier re-places: {:?}", out.re_placed);
    let r = &out.re_placed[0];
    assert_eq!(r.side, 1);
    assert_eq!(r.key, "redeploy_bearer");
    assert_eq!(r.from, (0.0, -0.35));
    assert!(r.to.1 <= -0.5, "re-placed toward the marker: {r:?}");
    assert!(r.gain_in >= deployment::REDEPLOY_MIN_GAIN_IN, "gain in inches: {r:?}");
    // the placement itself moved: spot AND the fixed-grid models rebuilt.
    let p = &side1.placements[0];
    assert_eq!(p.spot, r.to, "the placement carries the new spot");
    assert_eq!(p.models, deployment::place_unit_models(r.to, 1), "models rebuilt on the place grid");
    // the table's record_decision line, verbatim shape (solo_controller.gd:9809-9812)
    assert_eq!(out.events.len(), 1, "one trace line per re-placed unit: {:?}", out.events);
    let e = &out.events[0];
    assert_eq!(e.kind, "deploy");
    assert_eq!(e.unit, "redeploy_bearer");
    assert_eq!(e.rule, deployment::REDEPLOY_RULE_TEXT);
    assert_eq!(e.why, "counter-deploy at game start");
    assert!(
        e.chosen.starts_with("re-placed ") && e.chosen.ends_with("\" nearer a marker"),
        "the table's chosen law: {:?}", e.chosen
    );
    assert!(e.data.gain_in >= deployment::REDEPLOY_MIN_GAIN_IN, "the gain rides the data dict");
    assert_eq!((e.data.x_m, e.data.z_m), r.to, "data = the new spot");
}


/// The OLD leg — pinned at `EPOCH_32_STRAFING` (32): below the gate the
/// re-place CHOICE stays table-side (deployment.rs only stamps the param,
/// unit.rs:1067). The identical scenario at the LIVE predecessor's epoch
/// keeps every placement byte-exact — spot, models, and no trace line.
#[test]
fn redeployment_pass_at_epoch_32_stays_table_side() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let mk = |key: &str| UnitSpec {
        key: key.into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        re_deploy: key == "redeploy_bearer",
        re_deploy_max_units: Some(2),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..Default::default()
    };
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    let objs = vec![(0.0_f64, -0.66_f64)];
    let mut side1 = deployment::SideDeploy::default();
    side1.placements.push(deployment::Placement {
        key: "redeploy_bearer".into(),
        section: 2,
        scout: false,
        spot: (0.0, -0.35),
        vanguard_pushed: false,
        models: deployment::place_unit_models((0.0, -0.35), 1),
    });
    let mut side2 = deployment::SideDeploy::default();
    side2.placements.push(deployment::Placement {
        key: "anchor".into(),
        section: 2,
        scout: false,
        spot: (0.5, 0.5),
        vanguard_pushed: false,
        models: deployment::place_unit_models((0.5, 0.5), 1),
    });
    let out = deployment::redeployment_pass(
        &[mk("redeploy_bearer")], &[mk("anchor")], &mut side1, &mut side2,
        &zone_s, &zone_n, &objs, &board, 32,
    );
    assert!(out.re_placed.is_empty(), "no re-place below the gate: {:?}", out.re_placed);
    assert!(out.events.is_empty(), "no trace line below the gate: {:?}", out.events);
    assert_eq!(side1.placements[0].spot, (0.0, -0.35), "the carrier stays where it first stood");
    assert_eq!(
        side1.placements[0].models,
        deployment::place_unit_models((0.0, -0.35), 1),
        "models untouched"
    );
    assert_eq!(side2.placements[0].spot, (0.5, 0.5), "side 2 untouched");
}

/// `max_units` is read ONCE from the FIRST carrier (solo_controller.gd:9778)
/// and caps the loop in list order (:9780-9782): two carriers, cap 1 — only
/// the first re-places, the second stands.
#[test]
fn redeployment_pass_caps_at_max_units_read_from_the_first_carrier() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let mk = |key: &str| UnitSpec {
        key: key.into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        re_deploy: true,
        re_deploy_max_units: Some(1),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..Default::default()
    };
    let specs1 = vec![mk("c1"), mk("c2")];
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    let objs = vec![(0.0_f64, -0.66_f64)];
    let mut side1 = deployment::SideDeploy::default();
    for k in ["c1", "c2"] {
        side1.placements.push(deployment::Placement {
            key: k.into(),
            section: 2,
            scout: false,
            spot: (0.0, -0.35),
            vanguard_pushed: false,
            models: deployment::place_unit_models((0.0, -0.35), 1),
        });
    }
    let mut side2 = deployment::SideDeploy::default();
    let out = deployment::redeployment_pass(
        &specs1, &[], &mut side1, &mut side2, &zone_s, &zone_n, &objs, &board,
        nml_core::acts::EPOCH_33_REDEPLOYMENT,
    );
    assert_eq!(out.re_placed.len(), 1, "the cap is 1: {:?}", out.re_placed);
    assert_eq!(out.re_placed[0].key, "c1", "list order: the first carrier wins");
    assert_eq!(side1.placements[1].spot, (0.0, -0.35), "c2 stands: {out:?}");
    assert_eq!(out.events.len(), 1, "one trace line per re-placed unit");
}

/// The gain rule (:9806): a carrier ALREADY standing on the recorded zone's
/// objective-near row finds no spot >= 3" nearer and STANDS — no event.
#[test]
fn redeployment_pass_skips_when_the_gain_is_below_three_inches() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let carrier = UnitSpec {
        key: "redeploy_bearer".into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        re_deploy: true,
        re_deploy_max_units: Some(2),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..Default::default()
    };
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    let objs = vec![(0.0_f64, -0.66_f64)];
    let mut side1 = deployment::SideDeploy::default();
    side1.placements.push(deployment::Placement {
        key: "redeploy_bearer".into(),
        section: 2,
        scout: false,
        spot: (0.0, -0.584),
        vanguard_pushed: false,
        models: deployment::place_unit_models((0.0, -0.584), 1),
    });
    let mut side2 = deployment::SideDeploy::default();
    let out = deployment::redeployment_pass(
        &[carrier], &[], &mut side1, &mut side2, &zone_s, &zone_n, &objs, &board,
        nml_core::acts::EPOCH_33_REDEPLOYMENT,
    );
    assert!(out.re_placed.is_empty(), "no 3\" gain, no re-place: {:?}", out.re_placed);
    assert!(out.events.is_empty(), "no trace line without a re-place: {:?}", out.events);
    assert_eq!(side1.placements[0].spot, (0.0, -0.584), "already optimal: {:?}", side1.placements[0].spot);
}


/// The Re-Deployment door (`deployment::redeploy_unit_facts`, asked as `NmlCore.redeploy_unit_facts`) answers exactly
/// the three internal reads it composes, on a small fixture: the Scout flag (`unit_rule_active`), Strider / Flying and
/// the skirmish chain (`deploy_unit_kind`), and the carrier (`redeploy_carrier`). RED on main: the door does not exist.
#[test]
fn redeploy_unit_facts_match_the_internal_reads() {
    use nml_core::state::{MoveBands, Profile};
    use nml_core::Registries;
    let repo = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = Registries::new(&repo);
    let mk = |system: &str, faction: &str, rules: &[&str], heroes: &[&str]| Profile {
        cost: 0,
        unit_id: "u".into(),
        name: "u".into(),
        quality: 4,
        defense: 4,
        tough: 1,
        wounds_max: vec![],
        model_count: 1,
        weapons: vec![],
        special_rules: rules.iter().map(|s| s.to_string()).collect(),
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        caster_value: 0,
        base_radius: 0.0,
        base_shape: String::new(),
        base_w_mm: 0.0,
        base_d_mm: 0.0,
        game_system: system.into(),
        faction_folder: faction.into(),
        item_grants: vec![],
        attached_hero_rules: heroes.iter().map(|s| vec![s.to_string()]).collect(),
        move_bands: MoveBands::default(),
    };
    let epoch = nml_core::acts::CURRENT_RULES_EPOCH;
    let gf = mk("gf", "blood_brothers", &["Re-Deployment", "Scout", "Strider"], &[]);
    let f = deployment::redeploy_unit_facts(&mut reg, &gf, epoch);
    let kind = deployment::deploy_unit_kind(&mut reg, &gf, epoch);
    let (hero_index, max_units) = deployment::redeploy_carrier(&mut reg, &gf, epoch);
    assert_eq!(f.scout, deployment::redeploy_scout(&mut reg, &gf, epoch), "the Scout leg is unit_rule_active");
    assert_eq!((f.ignores_terrain, f.skirmish), (kind.ignores_terrain, kind.skirmish), "the deploy_unit_kind legs");
    assert_eq!((f.hero_index, f.max_units), (hero_index, max_units), "the carrier leg");
    assert_eq!((f.scout, f.ignores_terrain, f.skirmish), (true, true, false), "Scout + Strider, the gf 9\" chain");
    assert_eq!((f.hero_index, f.max_units), (0, 2), "the unit itself carries Re-Deployment");
    // A joined hero carries it: the host's row names the hero, the book's cap rides along.
    let joined = mk("gf", "blood_brothers", &[], &["Re-Deployment"]);
    let fj = deployment::redeploy_unit_facts(&mut reg, &joined, epoch);
    assert_eq!((fj.hero_index, fj.max_units, fj.scout), (1, 2, false), "the joined carrier, no own Scout");
    // A skirmish book: the 6" chain is the skirmish leg; nobody carries Re-Deployment.
    let skirmish = mk("aofs", "beastmen", &["Scout"], &[]);
    let fs = deployment::redeploy_unit_facts(&mut reg, &skirmish, epoch);
    assert!(fs.skirmish, "aofs prints a 6\" chain");
    assert_eq!((fs.scout, fs.hero_index, fs.max_units), (true, -1, 0), "Scout, no carrier");
}

/// D5: a whole crowded army deploys INSIDE a catalog disc (the 12" Attack & Defend zone) when the
/// zone shape rides `deploy_side_in`; without it the same call spreads over the bounding rect.
#[test]
fn deploy_side_in_keeps_every_model_inside_a_disc_zone() {
    let zones = nml_core::objectives::zones_of_list(&serde_json::json!([{"disc": {"c": [0, 0], "r_in": 12}}]));
    let r = 12.0 * IN2M;
    let rect = deployment::Rect::new(-r, -r, 2.0 * r, 2.0 * r);
    let base_r = 0.016;
    let specs: Vec<deployment::UnitSpec> = (0..7)
        .map(|i| deployment::UnitSpec {
            key: format!("d{i}"),
            model_count: 5,
            base_r_m: base_r,
            footprint: deployment::deploy_footprint_offsets(5, base_r, false),
            model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 5 }],
            ..Default::default()
        })
        .collect();
    let objs = vec![(0.0_f64, 0.0_f64)];
    // the search guards the unit's FOOTPRINT bases (spot + grid offsets), not the later model rows
    let fp = deployment::deploy_footprint_offsets(5, base_r, false);
    let inside = |sd: &deployment::SideDeploy| {
        sd.placements
            .iter()
            .flat_map(|p| fp.iter().map(move |o| (p.spot.0 + o.0, p.spot.1 + o.1)))
            .filter(|m| m.0.hypot(m.1) > r + 1e-6)
            .count()
    };
    let bound = deployment::deploy_side_in(&specs, &rect, Some(&zones), &objs, &empty_board(), 11, 15);
    assert_eq!(bound.placements.len(), 7);
    assert_eq!(inside(&bound), 0, "every model stands in the disc");
    let free = deployment::deploy_side_in(&specs, &rect, None, &objs, &empty_board(), 11, 15);
    assert!(inside(&free) > 0, "the control: the bounding square alone lets bases stand outside the disc");
    assert_eq!(free, deployment::deploy_side(&specs, &rect, &objs, &empty_board(), 11, 15), "None == the old entry");
}

/// D6b: the distance gates. A thin strip whose objective sits at the centre: the ungated unit takes
/// the centre; with the enemy gate (12") against a base on the objective and the marker gate (12")
/// the only legal spots are the strip's two ends, > 12" away.
#[test]
fn distance_gates_push_the_only_legal_spot_past_the_gate() {
    let r = 0.016;
    let spec = |key: &str| deployment::UnitSpec {
        key: key.into(),
        model_count: 1,
        base_r_m: r,
        footprint: deployment::deploy_footprint_offsets(1, r, false),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..Default::default()
    };
    let specs = vec![spec("g0")];
    let strip = deployment::Rect::new(-20.0 * IN2M, -IN2M, 40.0 * IN2M, 2.0 * IN2M);
    let objs = vec![(0.0_f64, 0.0_f64)];
    let enemy = [deployment::Occupied { pos: (0.0, 0.0), radius: r }];
    let gates = deployment::Gates { min_from_enemy_m: 12.0 * IN2M, min_from_marker_m: 12.0 * IN2M, ..Default::default() };
    let free = deployment::deploy_side_gated(&specs, &strip, None, None, &enemy, &objs, &empty_board(), 3, 15);
    let fs = free.placements[0].spot;
    assert!(fs.0.hypot(fs.1) <= 12.0 * IN2M + 2.0 * r, "ungated: inside the gate radius {fs:?}");
    let gated = deployment::deploy_side_gated(&specs, &strip, None, Some(&gates), &enemy, &objs, &empty_board(), 3, 15);
    let spot = gated.placements[0].spot;
    assert!(spot.0.hypot(spot.1) > 12.0 * IN2M + 2.0 * r, "past the gate: {spot:?}");
    assert!(spot.0.abs() <= 20.0 * IN2M, "still inside the strip: {spot:?}");
    let none = deployment::deploy_side_gated(&specs, &strip, None, None, &[], &objs, &empty_board(), 3, 15);
    assert_eq!(none, deployment::deploy_side(&specs, &strip, &objs, &empty_board(), 3, 15), "no gates == the old entry");
}


/// D7b: phase-major deployment. Defender = side 2 (index 1): half in the 12" disc, then the attacker
/// (side 1) all in the frame, then the defender's rest anywhere; the most expensive units go first.
#[test]
fn phased_deployment_runs_phase_by_phase_most_expensive_first() {
    assert_eq!((deployment::phase_quota("half", 5, 0), deployment::phase_quota("half", 4, 0)), (2, 2));
    assert_eq!((deployment::phase_quota("all", 5, 0), deployment::phase_quota("rest", 5, 2), deployment::phase_quota("rest", 2, 5)), (5, 3, 0));
    let r = 0.016;
    let mk = |tag: &str, i: usize, pts: i64| deployment::UnitSpec {
        key: format!("{tag}{i}"),
        model_count: 2,
        base_r_m: r,
        points: pts,
        footprint: deployment::deploy_footprint_offsets(2, r, false),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 2 }],
        ..Default::default()
    };
    let costs = [30, 90, 10, 70, 50];
    let s1: Vec<_> = costs.iter().enumerate().map(|(i, &c)| mk("a", i, c)).collect();
    let s2: Vec<_> = costs.iter().enumerate().map(|(i, &c)| mk("d", i, c)).collect();
    let cat: serde_json::Value = serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    let zones_of = |id: &str| nml_core::objectives::zones_of_style(&cat["styles"][id]);
    let in2 = IN2M;
    let table = deployment::Rect::new(-36.0 * in2, -24.0 * in2, 72.0 * in2, 48.0 * in2);
    let disc = deployment::Rect::new(-12.0 * in2, -12.0 * in2, 24.0 * in2, 24.0 * in2);
    let phases = vec![
        deployment::Phase { side: 1, share: "half".into(), rect: disc, zones: zones_of("centre_disc_12"), gates: None },
        deployment::Phase { side: 0, share: "all".into(), rect: table, zones: zones_of("edge_band_12"), gates: None },
        deployment::Phase { side: 1, share: "rest".into(), rect: table, zones: zones_of("anywhere"), gates: None },
    ];
    let objs = vec![(0.0_f64, 0.0_f64)];
    let out = deployment::deploy_phased(&s1, &s2, &table, &table, &phases, [None, None], &objs, &empty_board(), 3, 4, 1, 15);
    let sides: Vec<i64> = out.sequence.iter().map(|e| e.0).collect();
    assert_eq!(sides, vec![2, 2, 1, 1, 1, 1, 1, 2, 2, 2], "defender half, attacker all, defender rest");
    let keys: Vec<&str> = out.sequence.iter().map(|e| e.1.as_str()).collect();
    assert_eq!(&keys[..2], ["d1", "d3"], "the 90- and 70-point units first");
    let fp = deployment::deploy_footprint_offsets(2, r, false);
    let stands_in = |side: &deployment::SideDeploy, key: &str, id: &str| {
        let p = side.placements.iter().find(|p| p.key == key).unwrap();
        let z = zones_of(id);
        fp.iter().all(|o| deployment::zones_contain(&z, (p.spot.0 + o.0, p.spot.1 + o.1)))
    };
    assert!(stands_in(&out.side2, "d1", "centre_disc_12") && stands_in(&out.side2, "d3", "centre_disc_12"));
    assert!(out.side1.placements.iter().all(|p| stands_in(&out.side1, &p.key, "edge_band_12")), "the attacker stands in the frame");
}

/// D8b: a side that reserves keeps what its phases left over off the table, in `reserved`; and an
/// arrival inside a catalog zone shape lands in it, clear of the enemy ring.
#[test]
fn leftover_units_are_reserved_and_an_arrival_stays_in_the_zone_shape() {
    let r = 0.016;
    let mk = |i: usize| deployment::UnitSpec {
        key: format!("u{i}"),
        model_count: 2,
        base_r_m: r,
        points: 100 - i as i64,
        footprint: deployment::deploy_footprint_offsets(2, r, false),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 2 }],
        ..Default::default()
    };
    let specs: Vec<_> = (0..5).map(mk).collect();
    let cat: serde_json::Value = serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    let disc = nml_core::objectives::zones_of_style(&cat["styles"]["centre_disc_12"]);
    let table = deployment::Rect::new(-36.0 * IN2M, -24.0 * IN2M, 72.0 * IN2M, 48.0 * IN2M);
    let rect = deployment::Rect::new(-12.0 * IN2M, -12.0 * IN2M, 24.0 * IN2M, 24.0 * IN2M);
    let phases = vec![deployment::Phase { side: 0, share: "half".into(), rect, zones: disc.clone(), gates: None }];
    let objs = vec![(0.0_f64, 0.0_f64)];
    let out = deployment::deploy_phased_reserving(&specs, &specs, &table, &table, &phases, [None, None], [true, false], &objs, &empty_board(), 3, 4, 1, 15);
    assert_eq!(out.side1.placements.len(), 2, "floor(5/2) deployed");
    assert_eq!(out.side1.reserved, vec!["u2", "u3", "u4"], "the rest set aside, in queue order after the points sort");
    assert_eq!(out.side2.placements.len(), 5, "a side without the reserve flag deploys everything");

    let zone = deployment::ArrivalZone::Rect(table);
    let enemy = [deployment::ArrivalEnemy { pos: (6.0 * IN2M, 0.0), min_dist_m: 0.0, pad_m: r }];
    let fp = deployment::deploy_footprint_offsets(2, r, false);
    let radius = deployment::deploy_footprint_radius(2, r);
    let mut occ = Vec::new();
    let spot = deployment::arrive_one_in(&zone, Some(&disc), &objs, &mut occ, &enemy, &[], 12.0 * IN2M, &empty_board(), radius, &fp, r, false, nml_core::acts::CURRENT_RULES_EPOCH);
    assert!(spot.0.is_finite(), "a legal spot exists inside the disc");
    assert!(fp.iter().all(|o| deployment::zones_contain(&disc, (spot.0 + o.0, spot.1 + o.1))), "every base in the disc: {spot:?}");
    assert!(((spot.0 - 6.0 * IN2M).hypot(spot.1)) > 12.0 * IN2M, "outside the 12\" ring: {spot:?}");
}


/// D7d: a phase's own gates bind that phase only. Side 2 puts half its army in the centre disc, then
/// side 1 deploys everywhere: with `min_from_enemy` on THAT phase every attacker base stays > 12" from
/// the defender's; the same phase without it crowds them.
#[test]
fn a_phase_gate_binds_its_phase() {
    let r = 0.016;
    let mk = |tag: &str, i: usize| deployment::UnitSpec {
        key: format!("{tag}{i}"),
        model_count: 2,
        base_r_m: r,
        points: 100 - i as i64,
        footprint: deployment::deploy_footprint_offsets(2, r, false),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 2 }],
        ..Default::default()
    };
    let s1: Vec<_> = (0..4).map(|i| mk("a", i)).collect();
    let s2: Vec<_> = (0..4).map(|i| mk("d", i)).collect();
    let cat: serde_json::Value = serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    let zones_of = |id: &str| nml_core::objectives::zones_of_style(&cat["styles"][id]);
    let table = deployment::Rect::new(-36.0 * IN2M, -24.0 * IN2M, 72.0 * IN2M, 48.0 * IN2M);
    let disc = deployment::Rect::new(-12.0 * IN2M, -12.0 * IN2M, 24.0 * IN2M, 24.0 * IN2M);
    let gate = deployment::Gates { min_from_enemy_m: 12.0 * IN2M, ..Default::default() };
    let objs = vec![(0.0_f64, 0.0_f64)];
    let near = |g: Option<deployment::Gates>| {
        let phases = vec![
            deployment::Phase { side: 1, share: "half".into(), rect: disc, zones: zones_of("centre_disc_12"), gates: None },
            deployment::Phase { side: 0, share: "all".into(), rect: table, zones: zones_of("anywhere"), gates: g },
        ];
        let out = deployment::deploy_phased(&s1, &s2, &table, &table, &phases, [None, None], &objs, &empty_board(), 3, 4, 1, 15);
        let fp = deployment::deploy_footprint_offsets(2, r, false);
        let enemy: Vec<(f64, f64)> = out.side2.placements.iter().take(2)
            .flat_map(|p| fp.iter().map(move |o| (p.spot.0 + o.0, p.spot.1 + o.1))).collect();
        out.side1.placements.iter()
            .flat_map(|p| fp.iter().map(move |o| (p.spot.0 + o.0, p.spot.1 + o.1)))
            .flat_map(|a| enemy.iter().map(move |e| (a.0 - e.0).hypot(a.1 - e.1)))
            .fold(f64::INFINITY, f64::min)
    };
    assert!(near(None) < 12.0 * IN2M, "ungated: the attacker crowds the defender's half");
    assert!(near(Some(gate)) > 12.0 * IN2M, "gated for that phase: every attacker base stays clear");
}

// ==== Re-Deployment by the book (EPOCH_122_REDEPLOY_BOOK) ====
//
// 3.6.1 army books, Re-Deployment (the Commander upgrade): once all other units are deployed, apart from units set
// aside, the owner may take up to two friendly units off the table and deploy them again; the players take turns
// placing Re-Deployment units, starting with whoever activates next.

fn redeploy_board() -> Terrain {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    Terrain::build(&plain)
}

fn redeploy_unit(key: &str, carrier: bool) -> UnitSpec {
    UnitSpec {
        key: key.into(),
        model_count: 1,
        base_r_m: 0.016,
        footprint: vec![(0.0, 0.0)],
        re_deploy: carrier,
        re_deploy_max_units: carrier.then_some(2),
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..Default::default()
    }
}

fn redeploy_side(spots: &[(&str, (f64, f64))]) -> deployment::SideDeploy {
    let mut side = deployment::SideDeploy::default();
    for (k, p) in spots {
        side.placements.push(deployment::Placement {
            key: (*k).into(),
            section: 2,
            scout: false,
            spot: *p,
            vanguard_pushed: false,
            models: deployment::place_unit_models(*p, 1),
        });
    }
    side
}

/// "remove up to two friendly units": at 122 a unit WITHOUT the rule re-places when its army holds it (the Commander
/// already stands on the best row and stays); at 121 only the carrier itself may move, so nothing moves.
#[test]
fn redeploy_moves_any_friendly_unit_at_epoch_122_only_carriers_at_epoch_121() {
    let board = redeploy_board();
    let specs1 = vec![redeploy_unit("commander", true), redeploy_unit("infantry", false)];
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    let objs = vec![(0.0_f64, -0.66_f64)];
    let start = [("commander", (0.0, -0.584)), ("infantry", (0.1, -0.35))];
    for (epoch, moved) in [(nml_core::acts::EPOCH_122_REDEPLOY_BOOK, vec!["infantry"]), (nml_core::acts::EPOCH_121_REINFORCEMENT_WHOLE_COPY, vec![])] {
        let (mut side1, mut side2) = (redeploy_side(&start), deployment::SideDeploy::default());
        let out = deployment::redeployment_pass_from(&specs1, &[], &mut side1, &mut side2, &zone_s, &zone_n, &objs, &board, 0, epoch);
        let keys: Vec<&str> = out.re_placed.iter().map(|r| r.key.as_str()).collect();
        assert_eq!(keys, moved, "epoch {epoch}: {:?}", out.re_placed);
        assert_eq!(out.events.len(), moved.len(), "one trace line per re-placed unit at {epoch}");
    }
    let mut side1 = redeploy_side(&start);
    let out = deployment::redeployment_pass_from(&specs1, &[], &mut side1, &mut deployment::SideDeploy::default(), &zone_s,
        &zone_n, &objs, &board, 0, nml_core::acts::EPOCH_122_REDEPLOY_BOOK);
    assert_eq!(out.events[0].rule, deployment::REDEPLOY_BOOK_RULE_TEXT, "the book's text rides the trace line");
    assert_eq!(side1.placements[1].spot, out.re_placed[0].to, "the placement moved");
}

/// "up to two": three units could gain, the army's cap is two - exactly two re-place, the third stands.
#[test]
fn redeploy_caps_at_two_units_per_army_at_epoch_122() {
    let board = redeploy_board();
    let specs1 = vec![redeploy_unit("commander", true), redeploy_unit("a", false), redeploy_unit("b", false), redeploy_unit("c", false)];
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    let objs = vec![(0.0_f64, -0.66_f64)];
    let mut side1 = redeploy_side(&[("commander", (0.0, -0.584)), ("a", (-0.1, -0.35)), ("b", (0.0, -0.35)), ("c", (0.1, -0.35))]);
    let out = deployment::redeployment_pass_from(&specs1, &[], &mut side1, &mut deployment::SideDeploy::default(), &zone_s,
        &zone_n, &objs, &board, 0, nml_core::acts::EPOCH_122_REDEPLOY_BOOK);
    assert_eq!(out.re_placed.len(), 2, "the cap is two: {:?}", out.re_placed);
    let stood = side1.placements.iter().skip(1).filter(|p| p.spot.1 == -0.35).count();
    assert_eq!(stood, 1, "one of the three stands: {:?}", side1.placements);
}

/// Re-Deployment alternates from the side that activates next: both armies hold the rule and have two units
/// worth moving each; the side that activates next places first and the sides alternate. At 121 the table's order:
/// side 1's carriers, then side 2's, whatever activates next.
#[test]
fn redeploy_alternates_from_the_side_that_activates_next_at_epoch_122_side_one_first_at_epoch_121() {
    let board = redeploy_board();
    let specs1 = vec![redeploy_unit("s1_cmd", true), redeploy_unit("s1_a", true), redeploy_unit("s1_b", false)];
    let specs2 = vec![redeploy_unit("s2_cmd", true), redeploy_unit("s2_a", true), redeploy_unit("s2_b", false)];
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    let objs = vec![(0.0_f64, -0.66_f64), (0.0_f64, 0.66_f64)];
    let run = |first: usize, epoch: u32| {
        let mut side1 = redeploy_side(&[("s1_cmd", (-0.1, -0.35)), ("s1_a", (0.0, -0.35)), ("s1_b", (0.1, -0.35))]);
        let mut side2 = redeploy_side(&[("s2_cmd", (-0.1, 0.35)), ("s2_a", (0.0, 0.35)), ("s2_b", (0.1, 0.35))]);
        let out = deployment::redeployment_pass_from(&specs1, &specs2, &mut side1, &mut side2, &zone_s, &zone_n, &objs, &board, first, epoch);
        out.re_placed.iter().map(|r| r.side).collect::<Vec<i64>>()
    };
    assert_eq!(run(1, nml_core::acts::EPOCH_122_REDEPLOY_BOOK), vec![2, 1, 2, 1], "side 2 activates next and starts");
    assert_eq!(run(0, nml_core::acts::EPOCH_122_REDEPLOY_BOOK), vec![1, 2, 1, 2], "side 1 activates next and starts");
    assert_eq!(run(1, nml_core::acts::EPOCH_121_REINFORCEMENT_WHOLE_COPY), vec![1, 1, 2, 2], "below the epoch: side 1 first, carriers only");
}

/// Who may be removed: units on the table only (a unit set aside in Ambush is not), and nothing when the army does not
/// hold the rule; a dead carrier grants nothing.
#[test]
fn redeploy_eligible_is_every_placed_unit_of_an_army_holding_the_rule_at_epoch_122() {
    let mut reserve = redeploy_unit("reserve", false);
    reserve.ambush = true;
    let specs = vec![redeploy_unit("commander", true), redeploy_unit("infantry", false), reserve];
    let side = redeploy_side(&[("commander", (0.0, -0.4)), ("infantry", (0.1, -0.4))]);
    assert_eq!(deployment::redeploy_eligible(&specs, &side), vec![0, 1], "placed units only");
    assert_eq!(deployment::redeploy_cap(&specs), 2);
    let plain = vec![redeploy_unit("infantry", false)];
    assert!(deployment::redeploy_eligible(&plain, &side).is_empty(), "no carrier, no Re-Deployment");
    let mut dead = redeploy_unit("commander", true);
    dead.model_count = 0;
    assert_eq!(deployment::redeploy_cap(&[dead, redeploy_unit("infantry", false)]), 0, "a dead carrier grants nothing");
}

/// The side's zone of record is the rectangle of the FIRST row in list order that stands on the table and is not a
/// Scout (`deployment::redeploy_side_zone`): a Scout's own band never decides it, the supplied full table stands when
/// no such row recorded one, and each side reads only its own rows. The row-zone pass agrees with the explicit-zone
/// pass for the rectangle the core picked.
#[test]
fn redeploy_side_zone_takes_the_first_recorded_non_scout_row_per_side() {
    let zone_s = deployment::Rect::new(-0.15, -0.6, 0.30, 0.30);
    let zone_n = deployment::Rect::new(-0.15, 0.3, 0.30, 0.30);
    let fallback = deployment::Rect::new(-0.6, -0.6, 1.2, 1.2);
    let objs = vec![(0.0_f64, -0.66_f64)];
    let board = redeploy_board();
    let start = [("commander", (0.0, -0.584)), ("infantry", (0.1, -0.35)), ("scout", (0.2, -0.5))];
    for scout_first in [true, false] {
        for north_first in [true, false] {
            let mut order: Vec<(&str, bool)> = if north_first {
                vec![("infantry", false), ("commander", true)]
            } else {
                vec![("commander", true), ("infantry", false)]
            };
            if scout_first { order.insert(0, ("scout", false)); } else { order.push(("scout", false)); }
            let mut specs: Vec<UnitSpec> = order.iter().map(|(k, carrier)| redeploy_unit(k, *carrier)).collect();
            if let Some(s) = specs.iter_mut().find(|s| s.key == "scout") { s.scout = true; }
            let row_zones: Vec<Option<deployment::Rect>> = order.iter().map(|(k, _)| match *k {
                "infantry" => Some(zone_n),
                "scout" => Some(if north_first { zone_s } else { zone_n }),
                _ => Some(zone_s),
            }).collect();
            let side = redeploy_side(&start);
            let want = if north_first { zone_n } else { zone_s };
            assert_eq!(deployment::redeploy_side_zone(&specs, &side, &row_zones, fallback), want,
                "scout_first {scout_first} north_first {north_first}");
            let (mut side_row, mut side_flat) = (side.clone(), side.clone());
            let mut empty = deployment::SideDeploy::default();
            let row_pass = deployment::redeployment_pass_from_row_zones(&specs, &[], &mut side_row,
                &mut deployment::SideDeploy::default(), &row_zones, &[], fallback, fallback, &objs, &board, 0,
                nml_core::acts::EPOCH_122_REDEPLOY_BOOK, usize::MAX);
            let flat_pass = deployment::redeployment_pass_from(&specs, &[], &mut side_flat, &mut empty, &want, &fallback,
                &objs, &board, 0, nml_core::acts::EPOCH_122_REDEPLOY_BOOK);
            assert_eq!(row_pass, flat_pass, "the row-zone pass agrees with the explicit zone");
            assert_eq!(row_pass.re_placed.is_empty(), north_first, "the north strip offers no 3-inch gain");
        }
    }
    // Boundary controls: no rectangle at all, and only Scouts with one, keep the supplied full table.
    let plain = vec![redeploy_unit("commander", true), redeploy_unit("infantry", false)];
    let side = redeploy_side(&start);
    assert_eq!(deployment::redeploy_side_zone(&plain, &side, &[None, None], fallback), fallback);
    let mut scouts = vec![redeploy_unit("a", false), redeploy_unit("b", false)];
    for s in &mut scouts { s.scout = true; }
    assert_eq!(deployment::redeploy_side_zone(&scouts, &side, &[Some(zone_s), Some(zone_n)], fallback), fallback);
    // A row that is not on the table records nothing for the side; the next placed non-Scout row decides.
    let specs_ghost = vec![redeploy_unit("ghost", false), redeploy_unit("infantry", false)];
    let side_ghost = redeploy_side(&[("infantry", (0.1, -0.35))]);
    assert_eq!(deployment::redeploy_side_zone(&specs_ghost, &side_ghost, &[Some(zone_s), Some(zone_n)], fallback), zone_n);
    // Sides are independent: side 2's row decides side 2 only.
    let specs2 = vec![redeploy_unit("s2_cmd", true)];
    let side2 = redeploy_side(&[("s2_cmd", (0.0, 0.584))]);
    assert_eq!(deployment::redeploy_side_zone(&specs2, &side2, &[Some(zone_n)], fallback), zone_n);
}

fn side_q(mission: &str, ai_neg_z: bool, ai_slot: i64) -> deployment::SideSetupQuery {
    serde_json::from_value(serde_json::json!({"mission": mission, "ai_neg_z": ai_neg_z, "ai_slot": ai_slot,
        "human_slot": 3 - ai_slot, "w_m": 6.0 * 0.3048, "d_m": 4.0 * 0.3048, "depth_m": 12.0 * 0.0254}))
    .expect("side query parses")
}

/// P-4: the side's strip is the full table width, 12" deep at the side's own long edge (the table's old
/// `zmin = -d/2 if ai_neg_z else d/2 - depth` in main.gd and arena_match.gd, bit for bit).
#[test]
fn side_zone_is_the_full_width_strip_at_the_sides_own_edge() {
    let (w, d, depth) = (6.0 * 0.3048, 4.0 * 0.3048, 12.0 * 0.0254);
    assert_eq!(deployment::side_zone(&side_q("duel", true, 1)), [-w / 2.0, -d / 2.0, w, depth]);
    assert_eq!(deployment::side_zone(&side_q("duel", false, 2)), [-w / 2.0, d / 2.0 - depth, w, depth]);
}

/// The strip's depth is the core's: a query without `depth_m` gets the 12" strip, bit for bit the `12.0 * 0.0254` the
/// table used to send.
#[test]
fn side_zone_depth_defaults_to_the_cores_twelve_inches() {
    let q: deployment::SideSetupQuery = serde_json::from_value(serde_json::json!({"mission": "duel", "ai_neg_z": false,
        "ai_slot": 2, "human_slot": 1, "w_m": 6.0 * 0.3048, "d_m": 4.0 * 0.3048}))
    .expect("a query without depth parses");
    assert_eq!(deployment::SIDE_DEPTH_IN, 12.0);
    assert_eq!(q.depth_m, 12.0 * 0.0254);
    assert_eq!(deployment::side_zone(&q), deployment::side_zone(&side_q("duel", false, 2)));
}

/// P-4: an owned-marker mission's `[-Z, +Z]` markers belong to whoever deploys at that edge, whatever the slot order;
/// every other mission owns nothing.
#[test]
fn side_marker_owners_follow_the_chosen_edge_on_owned_marker_missions_only() {
    use nml_core::acts::PENDING_EPOCH_MARKER_SPOTS as SPOTS;
    for mission in deployment::OWNED_MARKER_MISSIONS {
        assert_eq!(deployment::side_marker_owners(&side_q(mission, true, 1)), Some([1, 2]));
        assert_eq!(deployment::side_marker_owners(&side_q(mission, true, 2)), Some([2, 1]));
        assert_eq!(deployment::side_marker_owners(&side_q(mission, false, 1)), Some([2, 1]));
        assert_eq!(deployment::side_marker_owners(&side_q(mission, false, 2)), Some([1, 2]));
    }
    for mission in ["", "duel", "seize_ground", "ambush"] {
        assert_eq!(deployment::side_marker_owners(&side_q(mission, true, 2)), None, "{mission}");
    }
    let mut q = side_q("sabotage", true, 1);
    q.rules_epoch = SPOTS;
    assert_eq!(deployment::side_marker_owners(&q), None, "the layout names the owners from 270");
    q.rules_epoch = SPOTS - 1;
    assert_eq!(deployment::side_marker_owners(&q), Some([1, 2]));
    assert!(serde_json::from_str::<deployment::SideSetupQuery>(r#"{"mission": "sabotage"}"#).is_err(), "fail closed");
}

/// AoFS Advanced 3.6.1 p.6: the winner chooses one table edge. From EPOCH_175_AOFS_DEPLOY_ANY_EDGE (live in
/// CURRENT_RULES_EPOCH) an AoFS side may take a short edge; below it and for every other system the long edge stays.
/// A non-square table gets a depth-wide, table-deep strip.
#[test]
fn aofs_short_edge_is_the_sides_strip_from_epoch_175_only() {
    use nml_core::acts::{CURRENT_RULES_EPOCH, EPOCH_175_AOFS_DEPLOY_ANY_EDGE};
    let (w, d, depth) = (6.0 * 0.3048, 4.0 * 0.3048, 12.0 * 0.0254);
    let q = |mission: &str, system: &str, edge: &str, epoch: u32| serde_json::from_value::<deployment::SideSetupQuery>(
        serde_json::json!({"mission": mission, "ai_neg_z": true, "ai_slot": 1, "human_slot": 2,
            "w_m": w, "d_m": d, "system": system, "edge": edge, "rules_epoch": epoch})).unwrap();
    assert_eq!(deployment::side_zone(&q("duel", "aofs", "neg_x", EPOCH_175_AOFS_DEPLOY_ANY_EDGE - 1)), [-w / 2.0, -d / 2.0, w, depth]);
    for ep in [EPOCH_175_AOFS_DEPLOY_ANY_EDGE, CURRENT_RULES_EPOCH] {
        assert_eq!(deployment::side_zone(&q("duel", "aofs", "neg_x", ep)), [-w / 2.0, -d / 2.0, depth, d]);
        assert_eq!(deployment::side_zone(&q("duel", "aofs", "pos_x", ep)), [w / 2.0 - depth, -d / 2.0, depth, d]);
        for system in ["gf", "aof", "gff", ""] {
            assert_eq!(deployment::side_zone(&q("duel", system, "neg_x", ep)), [-w / 2.0, -d / 2.0, w, depth], "{system}");
        }
        assert_eq!(deployment::side_marker_owners(&q("sabotage", "aofs", "neg_x", ep)), Some([1, 2]));
        assert_eq!(deployment::side_marker_owners(&q("sabotage", "aofs", "pos_x", ep)), Some([2, 1]));
    }
}

/// The core answers the legal deployment edges and each edge's opposite: AoFS from epoch 175 (live in
/// CURRENT_RULES_EPOCH) offers all four, every other system and earlier epoch the two long edges.
#[test]
fn deploy_edges_answers_the_legal_edges_and_their_opposites() {
    use nml_core::acts::{CURRENT_RULES_EPOCH, EPOCH_175_AOFS_DEPLOY_ANY_EDGE};
    let pairs = |system: &str, epoch: u32| deployment::deploy_edges(system, epoch)
        .into_iter().map(|c| (c.edge, c.opposite)).collect::<Vec<_>>();
    let long = vec![("neg_z", "pos_z"), ("pos_z", "neg_z")];
    assert_eq!(pairs("aofs", EPOCH_175_AOFS_DEPLOY_ANY_EDGE - 1), long);
    for ep in [EPOCH_175_AOFS_DEPLOY_ANY_EDGE, CURRENT_RULES_EPOCH] {
        assert_eq!(pairs("aofs", ep), vec![
            ("neg_z", "pos_z"), ("pos_z", "neg_z"), ("neg_x", "pos_x"), ("pos_x", "neg_x")]);
        for system in ["gf", "aof", "gff", ""] {
            assert_eq!(pairs(system, ep), long, "{system}");
        }
    }
}

/// GF Core Rules v3.6.1 p.2 Transport(X) / Tough(X): parse exact rule ratings and reject prefix collisions.
#[test]
fn transport_capacity_and_tough_parse_book_rules_and_reject_prefix_collisions() {
    let s = |v: &[&str]| v.iter().map(|&r| r.to_string()).collect::<Vec<_>>();
    assert_eq!(deployment::transport_capacity_of_rules(&s(&["Fear", "Transport(11)"])), 11);
    assert_eq!(deployment::transport_capacity_of_rules(&s(&["Transport(6) (item)"])), 6);
    assert_eq!(deployment::transport_capacity_of_rules(&s(&[" Transport (8) "])), 8);
    assert_eq!(deployment::transport_capacity_of_rules(&s(&["Transport", "Fast"])), 0);
    assert_eq!(deployment::transport_capacity_of_rules(&s(&["Transport(-3)"])), 0);
    assert_eq!(deployment::transport_capacity_of_rules(&s(&["Transported(6)"])), 0);

    assert_eq!(deployment::transport_tough_of_rules(&s(&["Tough(3)", "Fearless"])), 3);
    assert_eq!(deployment::transport_tough_of_rules(&s(&["Tough(12)"])), 12);
    assert_eq!(deployment::transport_tough_of_rules(&s(&[" Tough (6) "])), 6);
    assert_eq!(deployment::transport_tough_of_rules(&s(&["Tough", "Hero"])), 0);
    assert_eq!(deployment::transport_tough_of_rules(&s(&["Tough(-2)"])), 0);
    assert_eq!(deployment::transport_tough_of_rules(&s(&["Toughness(3)"])), 0);
}

/// GF Core Rules v3.6.1 p.2 and GF Advanced Rulebook v3.6.0 p.15 Transport(X): per-model and joined-unit spaces.
#[test]
fn transport_model_and_unit_spaces_follow_the_361_book() {
    assert_eq!(deployment::model_embark_spaces(false, 0), 1);
    assert_eq!(deployment::model_embark_spaces(false, 1), 1);
    assert_eq!(deployment::model_embark_spaces(false, 2), 3);
    assert_eq!(deployment::model_embark_spaces(false, 3), 3);
    assert_eq!(deployment::model_embark_spaces(false, 4), deployment::UNTRANSPORTABLE);
    assert_eq!(deployment::model_embark_spaces(false, 5), deployment::UNTRANSPORTABLE);
    assert_eq!(deployment::model_embark_spaces(false, 6), deployment::UNTRANSPORTABLE);
    assert_eq!(deployment::model_embark_spaces(false, 12), deployment::UNTRANSPORTABLE);

    assert_eq!(deployment::model_embark_spaces(true, 0), 1);
    assert_eq!(deployment::model_embark_spaces(true, 3), 1);
    assert_eq!(deployment::model_embark_spaces(true, 6), 1);
    assert_eq!(deployment::model_embark_spaces(true, 7), deployment::UNTRANSPORTABLE);

    // Book example (GF Advanced v3.6.0 p.15): 10 regular models + Tough(3) Hero = 11 spaces.
    let mut book_squad = vec![(false, 0); 10];
    book_squad.push((true, 3));
    assert_eq!(deployment::unit_embark_spaces(&book_squad), 11);
    assert!(deployment::transport_fits(&book_squad, 11, 0));
    assert!(!deployment::transport_fits(&book_squad, 11, 1));
    assert!(!deployment::transport_fits(&book_squad, 6, 0));

    // One untransportable model keeps the whole unit out.
    let mixed = [(false, 0), (false, 4)];
    assert_eq!(deployment::unit_embark_spaces(&mixed), deployment::UNTRANSPORTABLE);
    assert!(!deployment::transport_fits(&mixed, 99, 0));
    assert_eq!(deployment::unit_embark_spaces(&[]), 0);
}

/// GF Core Rules v3.6.1 p.2 Transport(X): embark legality checks every refusal condition in order.
#[test]
fn transport_can_embark_checks_every_legality_gate_in_order() {
    use deployment::{can_embark, EmbarkCheck, EmbarkRefusal};
    let ok_base = EmbarkCheck {
        transport_capacity: 11,
        transport_destroyed: false,
        same_unit: false,
        friendly: true,
        unit_riding: false,
        transport_riding: false,
        unit_spaces: 5,
        transport_used_spaces: 6,
    };
    assert_eq!(can_embark(&ok_base), Ok(0));
    assert_eq!(can_embark(&EmbarkCheck { transport_capacity: 0, ..ok_base }), Err(EmbarkRefusal::NotATransport));
    assert_eq!(can_embark(&EmbarkCheck { transport_destroyed: true, ..ok_base }), Err(EmbarkRefusal::TransportDestroyed));
    assert_eq!(can_embark(&EmbarkCheck { same_unit: true, ..ok_base }), Err(EmbarkRefusal::SelfEmbark));
    assert_eq!(can_embark(&EmbarkCheck { friendly: false, ..ok_base }), Err(EmbarkRefusal::EnemyTransport));
    assert_eq!(can_embark(&EmbarkCheck { unit_riding: true, ..ok_base }), Err(EmbarkRefusal::AlreadyEmbarked));
    assert_eq!(can_embark(&EmbarkCheck { transport_riding: true, ..ok_base }), Err(EmbarkRefusal::TransportEmbarked));
    assert_eq!(
        can_embark(&EmbarkCheck { unit_spaces: deployment::UNTRANSPORTABLE, ..ok_base }),
        Err(EmbarkRefusal::Untransportable)
    );
    assert_eq!(
        can_embark(&EmbarkCheck { unit_spaces: 6, ..ok_base }),
        Err(EmbarkRefusal::NotEnoughSpace { need: 6, free: 5, capacity: 11 })
    );
}

/// Full transport fill order pipeline at deployment (GF 3.6.1 p.2, GF Advanced 3.6.0 p.15 & p.60):
/// capacities, joined-hero spaces, list-order fill across multiple transports, embark gate, and remaining drops.
#[test]
fn transport_fill_order_preserves_capacities_joined_units_and_list_order() {
    use deployment::{
        can_embark, fill_candidates, own_drops, transport_capacity_of_rules, transport_fill_spaces,
        unit_embark_spaces, EmbarkCheck, SideUnit,
    };
    let cap_11 = transport_capacity_of_rules(&["Transport(11)".into(), "Tough(6)".into()]);
    let cap_6 = transport_capacity_of_rules(&["Transport(6)".into()]);
    let mut joined_11_models = vec![(false, 0); 10];
    joined_11_models.push((true, 3));
    let need_joined = unit_embark_spaces(&joined_11_models);
    let need_ogres = unit_embark_spaces(&[(false, 3), (false, 3)]);
    let need_brute = unit_embark_spaces(&[(false, 4)]);
    let need_hero7 = unit_embark_spaces(&[(true, 7)]);
    assert_eq!((cap_11, cap_6, need_joined, need_ogres, need_brute, need_hero7), (11, 6, 11, 6, -1, -1));

    // Side list order: 0=apc(11), 1=squad+hero(11), 2=attached_hero, 3=ogres(6), 4=brute(-1), 5=van(6), 6=hero7(-1), 7=dead.
    let base_side = [
        SideUnit { alive: true, capacity: cap_11, ..Default::default() },
        SideUnit { alive: true, ..Default::default() },
        SideUnit { alive: true, attached: true, ..Default::default() },
        SideUnit { alive: true, ..Default::default() },
        SideUnit { alive: true, ..Default::default() },
        SideUnit { alive: true, capacity: cap_6, ..Default::default() },
        SideUnit { alive: true, ..Default::default() },
        SideUnit { alive: false, ..Default::default() },
    ];
    let raw_needs = [1, need_joined, 1, need_ogres, need_brute, 1, need_hero7, 0];
    let cands = fill_candidates(&base_side);
    assert_eq!(cands, vec![0, 1, 3, 4, 5, 6], "attached hero and destroyed unit never enter the fill");
    let caps: Vec<i64> = cands.iter().map(|&i| base_side[i].capacity).collect();
    let needs: Vec<i64> = cands.iter().map(|&i| raw_needs[i]).collect();

    let mut both_filled_seen = false;
    let mut ogres_in_apc_seen = false;
    for seed in 1_i64..=20 {
        let mut rng = GodotRng::new(seed);
        let pairs = transport_fill_spaces(&caps, &needs, &mut rng);
        let mut side = base_side;
        let mut used = vec![0_i64; side.len()];
        for (ti, ci) in pairs {
            let tr = cands[ti];
            let cargo = cands[ci];
            let check = EmbarkCheck {
                transport_capacity: side[tr].capacity,
                transport_destroyed: !side[tr].alive,
                same_unit: tr == cargo,
                friendly: true,
                unit_riding: side[cargo].riding,
                transport_riding: side[tr].riding,
                unit_spaces: raw_needs[cargo],
                transport_used_spaces: used[tr],
            };
            assert!(can_embark(&check).is_ok(), "seed {seed}: fill pair ({tr},{cargo}) must satisfy can_embark");
            side[cargo].riding = true;
            used[tr] += raw_needs[cargo];
        }
        assert!(!side[4].riding && !side[6].riding, "seed {seed}: untransportable units never embark");
        assert!(used[0] <= 11 && used[5] <= 6, "seed {seed}: capacities respected");
        if side[1].riding && side[3].riding {
            both_filled_seen = true;
            assert_eq!((used[0], used[5]), (11, 6));
        } else if side[3].riding && !side[1].riding {
            ogres_in_apc_seen = true;
            assert_eq!((used[0], used[5]), (6, 0));
        }
        let drops = own_drops(&side);
        assert!(!drops.contains(&2) && !drops.contains(&7), "attached hero and dead never drop");
        for (idx, u) in side.iter().enumerate() {
            if u.riding {
                assert!(!drops.contains(&idx), "seed {seed}: embarked cargo {idx} leaves drops");
            }
        }
    }
    assert!(both_filled_seen && ogres_in_apc_seen, "seeds must exercise both fill orders");
}

/// GF/AoF Core Rules v3.6.1 p.2 (Ambush & Scout) and GF Advanced Rulebook v3.6.0 p.59-60 (Solo AI Deployment):
/// `deploy_partitions` assigns sections (1..=3) and partitions drops into `reserved` (Ambush in roster order;
/// Ambush wins over Scout), `main` and `scouts` on the exact deploy RNG stream, matching all 100 pregame dumps.
#[test]
fn deploy_partitions_matches_stream_invariants_and_table_dumps() {
    use nml_core::deployment::{assign_sections, deploy_partitions, placement_order, split_into_groups, DeployPartitions};

    let mut empty_rng = GodotRng::new(99);
    let before = empty_rng.state_i64();
    assert_eq!(deploy_partitions(&[], &mut empty_rng), DeployPartitions::default());
    assert_eq!(empty_rng.state_i64(), before, "empty roster must draw nothing");

    // 0=normal, 1=scout, 2=ambush, 3=ambush+scout (Ambush wins), 4=normal, 5=scout
    let flags = [(false, false), (true, false), (false, true), (true, true), (false, false), (true, false)];
    let specs: Vec<UnitSpec> = flags.iter().map(|&(scout, ambush)| UnitSpec { scout, ambush, ..Default::default() }).collect();
    for seed in 1_i64..=20 {
        let mut ra = GodotRng::new(seed);
        let parts = deploy_partitions(&flags, &mut ra);
        let mut rb = GodotRng::new(seed);
        let groups = split_into_groups(specs.len(), &mut rb);
        let sections = assign_sections(groups.len(), &mut rb);
        let mut want_sec = vec![0_i64; specs.len()];
        for (g, members) in groups.iter().enumerate() {
            for &i in members { want_sec[i] = sections[g]; }
        }
        let order = placement_order(&specs, &mut rb);
        assert_eq!(parts.section_of, want_sec, "seed {seed}: sections");
        assert_eq!(parts.reserved, vec![2, 3], "seed {seed}: Ambush+Scout must land in reserved in roster order");
        assert_eq!(parts.main, order.iter().copied().filter(|&i| !specs[i].scout).collect::<Vec<_>>());
        assert_eq!(parts.scouts, order.iter().copied().filter(|&i| specs[i].scout).collect::<Vec<_>>());
        assert_eq!(ra.state_i64(), rb.state_i64(), "seed {seed}: RNG cursor");
        let mut covered: Vec<usize> = parts.reserved.iter().chain(&parts.main).chain(&parts.scouts).copied().collect();
        covered.sort_unstable();
        assert_eq!(covered, vec![0, 1, 2, 3, 4, 5], "seed {seed}: disjoint complete partition");
    }

    let dumps: Vec<serde_json::Value> = serde_json::from_str(include_str!("fixtures/pregame_draw_phases.json")).expect("fixture");
    assert!(dumps.len() >= 20);
    for d in &dumps {
        for slot in ["1", "2"] {
            let sd = &d["sides"][slot];
            let rows = sd["units"].as_array().unwrap();
            let f: Vec<(bool, bool)> = rows.iter().map(|r| (r[1].as_bool().unwrap(), r[2].as_bool().unwrap())).collect();
            let mut rng = GodotRng::new(sd["seed_value"].as_i64().unwrap());
            let _ = deployment::transport_fill(&vec![0_i64; f.len()], &mut rng);
            let parts = deploy_partitions(&f, &mut rng);
            let want_res: Vec<usize> = rows.iter().enumerate().filter(|(_, r)| r[2].as_bool().unwrap()).map(|(i, _)| i).collect();
            assert_eq!(parts.reserved, want_res);
            let got: Vec<&str> = parts.main.iter().chain(&parts.scouts).map(|&i| rows[i][0].as_str().unwrap()).collect();
            let want: Vec<&str> = sd["placement_order"].as_array().unwrap().iter().map(|v| v.as_str().unwrap()).collect();
            assert_eq!(got, want);
        }
    }
}

/// The roll-off favours neither side. GF / AoF Advanced Rulebook v3.6.0 p.4, ROLL-OFFS: each player rolls one die, the
/// higher result wins, ties re-roll; the winner deploys first and opens round 1 (p.7). Over 10,000 fresh seeds side 1
/// must win inside the 99 % band of a fair coin (50 % +/- 2.576 standard errors), and ties re-roll at the fair rate of
/// a 1-in-6 tie (0.2 extra pairs per roll-off on average). A seat that wins the roll-off more often would also take
/// the first turn more often, and an AI gate would read that as a seat edge.
#[test]
fn the_roll_off_favours_neither_side() {
    const SEEDS: i64 = 10_000;
    const Z99: f64 = 2.576;
    let rolls: Vec<_> = (0..SEEDS).map(deployment::roll_off_seeded).collect();
    let side1 = rolls.iter().filter(|r| r.winner == 1).count() as f64 / SEEDS as f64;
    let band = Z99 * (0.25 / SEEDS as f64).sqrt();
    assert!((side1 - 0.5).abs() <= band, "side 1 wins {:.2} % of {SEEDS} roll-offs, fair band 50 +/- {:.2} %", 100.0 * side1, 100.0 * band);
    assert!(rolls.iter().all(|r| r.winner == 1 || r.winner == 2), "every roll-off names a winner");
    let extra = rolls.iter().map(|r| r.attempts.len() - 1).sum::<usize>() as f64 / SEEDS as f64;
    // a tie per pair is 1/6, so the extra pairs per roll-off are (1/6) / (5/6) = 0.2 on average (sd about 0.49 per roll-off)
    assert!((extra - 0.2).abs() <= Z99 * (0.24 / SEEDS as f64).sqrt(), "{extra:.3} tie re-rolls per roll-off, fair 0.2");
    for r in &rolls {
        let (a, b) = *r.attempts.last().expect("a roll-off draws a pair");
        assert_eq!(deployment::roll_off_winner(a, b), r.winner, "the last pair decides: {:?}", r.attempts);
        assert!(r.attempts[..r.attempts.len() - 1].iter().all(|&(x, y)| x == y), "only ties re-roll: {:?}", r.attempts);
    }
}

/// With players: each side answers up to its first carrier's cap, one unit at a time, the opener first.
#[test]
fn redeployment_turns_alternate_and_one_unit_answers_a_turn() {
    use deployment::{redeploy_move, redeploy_turns};
    assert_eq!(redeploy_turns(&[(1, 2), (2, 2), (1, 5)], 1, &[], &[]), [1, 2, 1, 2]);
    assert_eq!(redeploy_turns(&[(1, 2), (2, 1)], 2, &[], &[]), [2, 1, 1]);
    assert_eq!(redeploy_turns(&[(2, 2)], 1, &[], &[]), [2, 2]);
    assert!(redeploy_turns(&[], 1, &[], &[]).is_empty());
    // the answers so far: a unit takes its side's next turn, a pass takes all of them; a later army changes nothing given
    assert_eq!(redeploy_turns(&[(1, 2), (2, 2)], 1, &[1], &[]), [2, 1, 2]);
    assert_eq!(redeploy_turns(&[(1, 2), (2, 2)], 1, &[1, 2], &[1]), [2]);
    assert!(redeploy_turns(&[(1, 2), (2, 2)], 1, &[1, 1], &[2]).is_empty());
    let ids = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    assert_eq!(redeploy_move(&ids(&["a"]), &ids(&[])), Ok(Some("a")));
    assert_eq!(redeploy_move(&ids(&[]), &ids(&[])), Ok(None));
    assert!(redeploy_move(&ids(&["a", "b"]), &ids(&[])).is_err());
    assert!(redeploy_move(&ids(&["a"]), &ids(&["a"])).is_err());
}

/// A one-at-a-time caller (the table alternating with a player): `limit` 1 re-places one unit, a unit marked
/// `re_deployed` is not picked again and counts against its side's cap of two; without either the call is as before.
#[test]
fn redeployment_one_at_a_time_marks_and_counts_what_already_moved() {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "cell_params": spots_fixture()["cell_params"]
    }))
    .unwrap();
    let board = Terrain::build(&plain);
    let zone = deployment::Rect::new(-0.6, -0.6, 1.2, 0.3);
    let objs = vec![(0.0_f64, 0.55_f64)];
    let keys = ["carrier", "friend", "third"];
    let spec = |key: &str, moved: bool| UnitSpec {
        key: key.into(), model_count: 1, base_r_m: 0.016, footprint: vec![(0.0, 0.0)], re_deploy: key == "carrier",
        re_deploy_max_units: Some(2), re_deployed: moved,
        model_shapes: vec![deployment::ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..Default::default()
    };
    let run = |moved: [bool; 3], limit: usize| {
        let specs: Vec<UnitSpec> = keys.iter().zip(moved).map(|(k, m)| spec(k, m)).collect();
        let mut side = deployment::SideDeploy::default();
        for (i, k) in keys.iter().enumerate() {
            let spot = (-0.4 + 0.4 * i as f64, -0.55);
            side.placements.push(deployment::Placement { key: k.to_string(), section: 1, scout: false, spot, vanguard_pushed: false,
                models: deployment::place_unit_models(spot, 1) });
        }
        deployment::redeployment_pass_from_row_zones(&specs, &[], &mut side, &mut deployment::SideDeploy::default(),
            &[None, None, None], &[], zone, zone, &objs, &board, 0, nml_core::acts::EPOCH_122_REDEPLOY_BOOK, limit)
            .re_placed.iter().map(|r| r.key.clone()).collect::<Vec<_>>()
    };
    let all = run([false; 3], usize::MAX);
    assert_eq!(all.len(), 2, "without a limit the side re-places up to its cap: {all:?}");
    let first = run([false; 3], 1);
    assert_eq!(first, all[..1], "a limit of one gives the first of them");
    let moved = keys.map(|k| first.contains(&k.to_string()));
    let second = run(moved, 1);
    assert_eq!(second.len(), 1);
    assert_ne!(second, first, "a moved unit is not picked again");
    let both = keys.map(|k| first.contains(&k.to_string()) || second.contains(&k.to_string()));
    assert!(run(both, 1).is_empty(), "two moved: the cap of two is used up");
}

/// The Python side builds unit dicts without the Re-Deployment keys: both stay optional.
#[test]
fn a_unit_without_the_redeployment_keys_still_reads() {
    let mut v = serde_json::to_value(UnitSpec::default()).unwrap();
    let dict = v.as_object_mut().unwrap();
    dict.remove("re_deploy");
    dict.remove("re_deployed");
    let spec: UnitSpec = serde_json::from_value(v).expect("an older dict reads");
    assert!(!spec.re_deploy && !spec.re_deployed);
}
