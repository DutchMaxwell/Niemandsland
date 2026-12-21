//! `NmlCore.boardgen_layout`: the seeded 48 x 48 in heightfield board (`nml_core::boardgen`) as plain data.
//! Pure Rust (a `serde_json::Value`), so `cargo test` covers it without an engine; `lib.rs` only converts the
//! value to a `VarDictionary`.
use nml_core::boardgen::{self, plain::GENERATOR_VERSION, Layout, Symmetry, Theme, CELL_IN, LEVEL_IN};
use serde_json::{json, Value};

/// The layout's own JSON plus what a reader should not recompute: `level_in` (inches for level 0/1/2/3), `problems`
/// (what the accepted-board check still finds; empty = accepted) and, per connector, its cell coordinates and the
/// midpoint of the edge it crosses in board inches (origin at the board corner, x right, z down).
pub fn layout_value(seed: i64) -> Value { layout_value_themed(seed, "") }

/// The theme a flag value names: `ruintown`, `deepworks` or empty (= the original board), case-insensitive; anything else is unknown.
fn theme_of(id: &str) -> Option<Theme> {
    match id.trim().to_ascii_lowercase().as_str() { "" | "deepworks" => Some(Theme::Deepworks), "ruintown" => Some(Theme::RuinTown), _ => None }
}

/// [`layout_value`] for a theme. A town layout names itself (`theme`: "RuinTown"); a Deepworks layout carries no `theme` key, so it is
/// byte-identical to the one before themes. An unknown theme id gives the Deepworks board and an extra `problems` entry.
pub fn layout_value_themed(seed: i64, theme: &str) -> Value { layout_value_versioned(seed, theme, i64::from(GENERATOR_VERSION)) }

/// [`layout_value_themed`] as generator `version` (1 ..= `GENERATOR_VERSION`, the number in a board code) made it. A version
/// outside that range gives the current board and the extra problem "unknown generator version".
pub fn layout_value_versioned(seed: i64, theme: &str, version: i64) -> Value {
    let (known, v) = (theme_of(theme), version_of(version));
    let mut out = layout_value_of(&boardgen::generate_versioned(seed, Symmetry::Point180, known.unwrap_or_default(), v.unwrap_or(GENERATOR_VERSION)), known.is_none());
    if v.is_none() { out["problems"].as_array_mut().expect("problems").push(json!("unknown generator version")); }
    out
}

/// A generator version this build can make, or None.
fn version_of(version: i64) -> Option<u32> { u32::try_from(version).ok().filter(|v| (1..=GENERATOR_VERSION).contains(v)) }

/// [`layout_value_themed`] of a layout already in hand; `unknown` adds the "unknown theme" problem.
fn layout_value_of(layout: &Layout, unknown: bool) -> Value {
    let mut v = serde_json::to_value(layout).expect("layout JSON");
    let nx = layout.nx;
    v["level_in"] = json!(LEVEL_IN);
    if layout.theme == Theme::RuinTown { v["tower_in"] = json!(boardgen::plain::TOWER_IN); }   // a tall scenery tower's height to the core (towers plan T1); a Deepworks layout stays byte-identical
    v["problems"] = json!(layout.problems().into_iter().chain(unknown.then_some("unknown theme")).collect::<Vec<_>>());
    // Each landmark also names the core terrain class of its footprint (0 = none) and whether it is solid.
    v["landmarks"] = Value::Array(layout.landmarks.iter().map(|l| { let mut o = serde_json::to_value(l).expect("landmark JSON"); o["terrain"] = json!(l.kind.terrain_class()); o["solid"] = json!(l.kind.is_solid()); o }).collect());
    v["connectors"] = Value::Array(layout.connectors.iter().map(|c| {
        let ((lx, lz), (hx, hz)) = ((usize::from(c.low) % nx, usize::from(c.low) / nx), (usize::from(c.high) % nx, usize::from(c.high) / nx));
        let mid = |a: usize, b: usize| (a + b + 1) as f64 * f64::from(CELL_IN) / 2.0;
        json!({ "kind": c.kind, "low": c.low, "high": c.high, "low_xz": [lx, lz], "high_xz": [hx, hz], "edge_in": [mid(lx, hx), mid(lz, hz)] })
    }).collect());
    v
}

/// Plan step 27-pre P1: the ledges the core plays on for the board of `seed` / `theme` - the `tiers` (per-cell height in
/// inches, ladders) and the `solid_cells` of `boardgen::plain::to_plain`, the same conversion every selfplay board takes,
/// for the table to put into the terrain line it hands the core. The same layout as [`layout_value_themed`] draws.
/// GEN-2: it also names the board - `cells` (`to_plain`'s cover classes in the overlay's grid), `version`
/// (`GENERATOR_VERSION`), `digest` (16 hex of `board_hash`, what a save and an MP peer compare) and the layout's `problems`
/// (empty = accepted; an unknown theme adds "unknown theme"), so the table can re-roll a rejected seed.
pub fn tiers_value_themed(seed: i64, theme: &str) -> Value { tiers_value_versioned(seed, theme, i64::from(GENERATOR_VERSION)) }

/// [`tiers_value_themed`] as generator `version` made it; `version` names that version. Outside 1 ..= `GENERATOR_VERSION`:
/// the current board, `version` the current one, and the extra problem "unknown generator version".
pub fn tiers_value_versioned(seed: i64, theme: &str, version: i64) -> Value {
    let (known, v) = (theme_of(theme), version_of(version));
    let at = v.unwrap_or(GENERATOR_VERSION);
    let mut out = tiers_value_of(&boardgen::generate_versioned(seed, Symmetry::Point180, known.unwrap_or_default(), at), known.is_none(), at);
    if v.is_none() { out["problems"].as_array_mut().expect("problems").push(json!("unknown generator version")); }
    out
}

/// Marker-only exclusion. The Deepworks crane's 10" arm crosses the next three
/// 3" cells. Match BoardgenLandmarks._crane's turn back at the edge. The town
/// uses a statue in this slot. Neither movement nor the board digest changes.
fn overhead_cells(l: &Layout) -> Vec<usize> {
    let mut out = Vec::new();
    if l.theme != Theme::Deepworks { return out; }
    for m in l.landmarks.iter().filter(|m| m.kind == boardgen::LandmarkKind::Crane) {
        let (mut dx, mut dz) = [(1, 0), (0, 1), (-1, 0), (0, -1)][usize::from(m.turn % 4)];
        let cell = |i: i64, j: i64| {
            let (x, z) = (m.x as i64 + i, m.z as i64 + j);
            (x >= 0 && z >= 0 && x < l.nx as i64 && z < l.nz as i64).then(|| z as usize * l.nx + x as usize)
        };
        if cell(dx, dz).is_none() { dx = -dx; dz = -dz; }
        out.extend((1..=3).filter_map(|step| cell(dx * step, dz * step)));
    }
    out
}

/// [`tiers_value_themed`] of a layout already in hand, as generator `version` reads it (`plain::to_plain_at`: an older
/// board code keeps its board); `unknown` adds the "unknown theme" problem.
fn tiers_value_of(layout: &Layout, unknown: bool, version: u32) -> Value {
    let plain = boardgen::plain::to_plain_at(layout, version);
    let problems: Vec<&str> = layout.problems().into_iter().chain(unknown.then_some("unknown theme")).collect();
    json!({ "tiers": plain.tiers, "solid_cells": plain.solid_cells, "cells": plain.cells,
            "overhead_cells": overhead_cells(layout),
            "version": version, "digest": format!("{:016x}", boardgen::plain::board_hash(&plain)), "problems": problems })
}

/// GEN-15, the layout fallback (D-GEN6 / 7): the board a save or an MP host carries as its layout JSON (`layout_value_themed`'s
/// value as text; the keys only a reader needs are recomputed, unknown ones ignored), for a build whose generator makes
/// another board of the same seed. [`layout_value_themed`]'s value of that layout, or `{"problems": ["not a layout"]}`.
pub fn layout_value_from_json(text: &str) -> Value {
    serde_json::from_str::<Layout>(text).map_or_else(|_| json!({ "problems": ["not a layout"] }), |l| layout_value_of(&l, false))
}

/// GEN-15: [`tiers_value_versioned`]'s value of the layout JSON `text` (the core's ledges, cover cells and digest of a
/// carried board) as generator `version` (the record's) reads it - outside 1 ..= `GENERATOR_VERSION` the current one -,
/// or `{"problems": ["not a layout"]}`.
pub fn tiers_value_from_json(text: &str, version: i64) -> Value {
    let at = version_of(version).unwrap_or(GENERATOR_VERSION);
    serde_json::from_str::<Layout>(text).map_or_else(|_| json!({ "problems": ["not a layout"] }), |l| tiers_value_of(&l, false, at))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 27-pre P1: the binding's ledges are `to_plain`'s for both themes, and each cell's height is the level the drawn
    /// layout gives that cell (a ground cell 0, a raised one its LEVEL_IN step), so the core's board is the one on the table.
    #[test]
    fn the_tiers_are_the_drawn_layouts_own() {
        for (seed, theme) in [(7, ""), (42, "ruintown")] {
            let v = tiers_value_themed(seed, theme);
            let layout = boardgen::generate_themed(seed, Symmetry::Point180, theme_of(theme).unwrap());
            let want = boardgen::plain::to_plain(&layout);
            assert_eq!(v["tiers"], serde_json::to_value(&want.tiers).unwrap(), "seed {seed} {theme}");
            assert_eq!(v["solid_cells"], serde_json::to_value(&want.solid_cells).unwrap());
            let drawn = layout_value_themed(seed, theme);
            let heights = v["tiers"]["level_in"].as_array().unwrap();
            assert_eq!(heights.len(), drawn["cells"].as_array().unwrap().len());
            let plain_cells = drawn["cells"].as_array().unwrap().iter().zip(heights)
                .filter(|(c, _)| matches!(c["lot_kind"].as_str(), Some(k) if k != "Roofed" && k != "Tower"));
            for (c, h) in plain_cells {
                assert_eq!(h.as_f64().unwrap(), f64::from(LEVEL_IN[c["level"].as_u64().unwrap() as usize]), "seed {seed} {theme}");
            }
            assert!(heights.iter().any(|h| h.as_f64().unwrap() > 0.0), "a board with ledges");
        }
    }

    /// GEN-2: the binding names the board - its `cells` (cover classes in the overlay's grid), the generator `version`,
    /// the `digest` (16 hex of `board_hash`) a save and an MP peer compare, and the layout's `problems` for the re-roll.
    #[test]
    fn the_binding_names_the_board() {
        for (seed, theme) in [(42, ""), (42, "ruintown"), (7, "deepworks")] {
            let v = tiers_value_themed(seed, theme);
            let layout = boardgen::generate_themed(seed, Symmetry::Point180, theme_of(theme).unwrap());
            let plain = boardgen::plain::to_plain(&layout);
            assert_eq!(v["cells"], serde_json::to_value(&plain.cells).unwrap(), "seed {seed} {theme}");
            assert_eq!(v["version"], json!(boardgen::plain::GENERATOR_VERSION));
            assert_eq!(v["digest"], json!(format!("{:016x}", boardgen::plain::board_hash(&plain))));
            assert_eq!(v["problems"], layout_value_themed(seed, theme)["problems"]);
        }
        assert_eq!(tiers_value_versioned(42, "", 2)["digest"], json!("cbcd64fada596527"), "PINNED_SEED_42 of plain.rs");
        assert_eq!(tiers_value_versioned(42, "ruintown", 2)["digest"], json!("2372b74e20a083f5"), "PINNED_TOWN_42_V2 of plain.rs");
        assert_eq!(tiers_value_themed(42, "castle")["problems"], json!(["unknown theme"]));
    }

    /// GEN-15: a layout carried as text gives back the same drawn layout and the same core board (digest included) as its
    /// seed does, so a peer or a save whose generator moved still lays the board it was given; text that is no layout says so.
    #[test]
    fn a_carried_layout_is_the_board_of_its_seed() {
        for (seed, theme) in [(42, ""), (42, "ruintown"), (913_825, "deepworks")] {
            let text = layout_value_themed(seed, theme).to_string();
            assert_eq!(layout_value_from_json(&text), layout_value_themed(seed, theme), "seed {seed} {theme}");
            assert_eq!(tiers_value_from_json(&text, -1), tiers_value_themed(seed, theme), "seed {seed} {theme}");
            let old = layout_value_versioned(seed, theme, 2).to_string();
            assert_eq!(tiers_value_from_json(&old, 2), tiers_value_versioned(seed, theme, 2), "seed {seed} {theme} at version 2");
        }
        assert_eq!(tiers_value_from_json("{}", -1)["problems"], json!(["not a layout"]));
        assert_eq!(layout_value_from_json("not json")["problems"], json!(["not a layout"]));
    }

    /// Town square plan: a board code's version picks the board - RT-1-42 lays the version-1 board (its frozen digest),
    /// the current version the current board; a version this build does not make says so.
    #[test]
    fn a_version_names_its_board() {
        let old = tiers_value_versioned(42, "ruintown", 1);
        assert_eq!((old["version"].clone(), old["digest"].clone()), (json!(1), json!("acda780062931af3")), "PINNED_TOWN_42 of plain.rs");
        assert_eq!(layout_value_versioned(42, "ruintown", i64::from(GENERATOR_VERSION)), layout_value_themed(42, "ruintown"));
        assert_eq!(tiers_value_versioned(42, "", 1)["digest"], tiers_value_versioned(42, "", 2)["digest"], "the Deepworks board is the same at versions 1 and 2");
        // version 3: the same Deepworks layout, its solid landmarks (tank clusters, crane feet) written as solid cells
        let (v2, v3) = (tiers_value_versioned(42, "", 2), tiers_value_themed(42, ""));
        assert_eq!(v2["tiers"]["level_in"], v3["tiers"]["level_in"], "version 3 keeps the Deepworks layout");
        assert_eq!((v2["solid_cells"].clone(), v3["solid_cells"].as_array().map_or(0, Vec::len) > 0), (json!([]), true), "version 3 makes its tanks solid");
        for v in [0, i64::from(GENERATOR_VERSION) + 1] {
            assert_eq!(tiers_value_versioned(42, "ruintown", v)["problems"], json!(["unknown generator version"]), "version {v}");
            assert_eq!(layout_value_versioned(42, "ruintown", v)["problems"], json!(["unknown generator version"]), "version {v}");
        }
    }

    #[test]
    fn layout_is_a_full_board_with_heights_and_no_problems() {
        for seed in [1, 7, 42, 1000] {
            let v = layout_value(seed);
            assert_eq!(v["cells"].as_array().unwrap().len(), 256);
            assert_eq!(v["level_in"], json!([0, 3, 6, 9]));
            assert_eq!(v["board_in"], json!([48, 48]));
            assert_eq!(v["problems"], json!([]), "seed {seed}");
            assert!(v["cells"].as_array().unwrap().iter().all(|c| c["level"].as_u64().unwrap() <= 3));
        }
    }

    #[test]
    fn landmarks_carry_their_core_terrain_class() {
        let v = layout_value(42);
        let lms = v["landmarks"].as_array().unwrap();
        assert!(lms.len() == 2 || lms.len() == 4);
        for l in lms {
            let (kind, terrain) = (l["kind"].as_str().unwrap(), l["terrain"].as_i64().unwrap());
            let want = match kind { "TankCluster" | "Crane" => nml_core::terrain::CONTAINER, "Sump" => nml_core::terrain::DANGEROUS, _ => nml_core::terrain::NONE };
            assert_eq!((terrain, l["solid"].as_bool().unwrap()), (i64::from(want), matches!(kind, "TankCluster" | "Crane")), "{kind}");
        }
    }

    #[test]
    fn a_themed_layout_names_its_theme() {
        let town = layout_value_themed(7, "ruintown");
        assert_eq!((town["theme"].as_str(), &town["problems"]), (Some("RuinTown"), &json!([])));
        assert_ne!(town["cells"], layout_value(7)["cells"], "the town is another board");
        assert_eq!(layout_value_themed(7, " RuinTown ")["cells"], town["cells"], "ids are trimmed and case-insensitive");
        for id in ["", "deepworks"] { assert_eq!(layout_value_themed(42, id), layout_value(42)); }
        assert!(layout_value(42).get("theme").is_none(), "a Deepworks layout has no theme key (the recorded fixture stays byte-identical)");
    }

    #[test]
    fn an_unknown_theme_is_the_deepworks_board_with_a_problem() {
        let (v, plain) = (layout_value_themed(42, "castle"), layout_value(42));
        assert_eq!(v["problems"], json!(["unknown theme"]));
        assert_eq!((&v["cells"], v.get("theme")), (&plain["cells"], None));
    }

    #[test]
    fn layout_is_deterministic_per_seed_and_differs_between_seeds() {
        assert_eq!(layout_value(5), layout_value(5));
        assert_ne!(layout_value(5)["cells"], layout_value(6)["cells"]);
    }

    #[test]
    fn connectors_join_neighbours_one_level_apart_and_carry_their_edge() {
        let v = layout_value(42);
        let (cells, conns) = (v["cells"].as_array().unwrap(), v["connectors"].as_array().unwrap());
        assert!(!conns.is_empty());
        for c in conns {
            let (low, high) = (c["low"].as_u64().unwrap() as usize, c["high"].as_u64().unwrap() as usize);
            assert_eq!(cells[high]["level"].as_u64().unwrap(), cells[low]["level"].as_u64().unwrap() + 1);
            assert_eq!(c["kind"].as_str(), Some("Ladder"), "no stairs on a generated board");
            let (e, (lx, lz)) = (c["edge_in"].as_array().unwrap(), (low % 16, low / 16));
            let (ex, ez) = (e[0].as_f64().unwrap(), e[1].as_f64().unwrap());
            // The edge midpoint lies on the boundary of the low cell: half a cell from its centre along one axis only.
            let (dx, dz) = ((ex - (lx as f64 + 0.5) * 3.0).abs(), (ez - (lz as f64 + 0.5) * 3.0).abs());
            assert!((dx == 1.5 && dz == 0.0) || (dx == 0.0 && dz == 1.5), "edge {ex},{ez} of cell {lx},{lz}");
        }
    }
}
