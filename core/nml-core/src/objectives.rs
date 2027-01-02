//! D8a (NML-1073 M5) — the rulebook-LEGAL objective layout, seeded, identical on
//! table and twin. A draw-for-draw mirror of `scripts/solo/objective_layout.gd`;
//! that file carries the long-form rationale and the book quotation.
//!
//! THE RULE (GF Advanced Rules v3.5.1, "PLACING OBJECTIVES", restated identically
//! in the Advanced Missions "MISSION OBJECTIVES" block): D3+2 markers; the players
//! roll-off and the winner picks who places the first; then they alternate placing
//! one marker each OUTSIDE the deployment zones and over 9" from other markers,
//! never in an unreachable position.
//!
//! WHAT THIS IS NOT: the book BOUNDS the placement, it never says WHERE the players
//! place. This is therefore a layout LEGAL BY THE RULES, not one PLACED BY THE
//! PLAYERS — candidates are drawn from a dedicated seeded stream and illegal ones
//! rejected. `first_placer`/`placed_by` are still rolled and carried so a real
//! placement doctrine can replace `draw` alone, leaving the stream and stamp intact.
//!
//! THE STREAM: one `GodotRng` seeded with the LAYOUT seed, drawn in the pinned order
//! `count -> roll-off -> placements`. NOT the table's global RNG (the terrain
//! layouter consumes it a data-dependent number of times, which is why D2 banked the
//! boards instead of porting it) and NOT `SoloController._rng` (extra draws there
//! would shift every recorded roll-off).
//!
//! ALL LEGALITY MATHS IS INTEGER — a 1" lattice against integer zone polygons — so
//! no float tie can make the two sides disagree.

use std::collections::HashMap;

use serde_json::Value;

use crate::rng::GodotRng;
use crate::terrain::{Terrain, CELL_IN, CONTAINER};

pub mod ground;
pub mod spots;

/// Book: "over 9 inches away from other markers".
pub const MARKER_GAP_IN: i64 = 9;
/// OURS, NOT THE BOOK'S — the book names an edge distance only for King of the Hill
/// / Mosh Pit, none for the generic alternate placement. Stamped so a reader sees it
/// was a choice. `objective_layout.gd:EDGE_MARGIN_IN`.
pub const EDGE_MARGIN_IN: i64 = 3;
/// Random attempts per marker before the deterministic sweep takes over.
pub const DRAW_CAP: usize = 1000;
/// `SoloController.roll_off`'s own tie cap.
pub const ROLL_OFF_CAP: usize = 100;

/// The stamp the recorder writes and this module re-derives.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Layout {
    pub count_roll: i64,
    pub first_placer: i64,
    pub layout_seed: i64,
    pub edge_margin_in: i64,
    pub positions: Vec<(i64, i64)>,
    pub placed_by: Vec<i64>,
    pub swept: i64,
    /// Battle-log lines of the AI's own placements (`generate_solo`); empty for the seeded draw.
    pub log: Vec<String>,
    /// Ambush's defender line from epoch 270 (the defender places first); empty otherwise.
    pub defender_line: String,
}

/// One polygon of a deployment zone, integer table-centred inches.
pub type Poly = Vec<[i64; 2]>;

/// The board as the legality test needs it: painted cells in the RECORDED 0-based
/// grid index, plus the grid dimension. `from_terrain` is the normal way in.
pub struct Cells {
    map: HashMap<(i64, i64), i32>,
    n: i64,
}

impl Cells {
    pub fn from_terrain(t: &Terrain) -> Cells {
        Cells { map: t.painted_cells().collect(), n: t.n() }
    }

    pub fn from_pairs(pairs: &[((i64, i64), i32)], n: i64) -> Cells {
        Cells { map: pairs.iter().copied().collect(), n }
    }

    /// `SchoolTerrain.cell_of` school_terrain.gd:52-53 — `int(floor(...))`.
    #[inline]
    fn type_at_in(&self, x_in: i64, z_in: i64) -> i32 {
        let cx = (x_in as f64 / CELL_IN + self.n as f64 / 2.0).floor() as i64;
        let cz = (z_in as f64 / CELL_IN + self.n as f64 / 2.0).floor() as i64;
        *self.map.get(&(cx, cz)).unwrap_or(&0)
    }
}

/// Answers the first placer among the two zone owners: `[1, 2]` keeps the rolled slot; any other pair
/// maps the rolled zone to the owner that deploys it.
pub(super) fn first_owner(owners: [i64; 2], rolled: i64) -> i64 {
    if owners.contains(&1) && owners.contains(&2) {
        return rolled;
    }
    owners[(rolled - 1).clamp(0, 1) as usize]
}

/// Answers the other owner of the pair.
pub(super) fn other_owner(owners: [i64; 2], owner: i64) -> i64 {
    if owners[0] == owner { owners[1] } else { owners[0] }
}

/// Answers which zone (1 = negative edge, 2 = positive edge) an owner deploys.
pub(super) fn zone_of_owner(owners: [i64; 2], owner: i64) -> i64 {
    if owners[0] == owner { 1 } else { 2 }
}

/// Ambush's defender battle-log line from epoch 270.
pub(super) fn defender_places_first(defender: i64) -> String {
    format!("{}: player {defender} (defender) places first", spots::MISSION_SPOTS_RULE)
}

/// `ObjectiveLayout.generate`. `count` is the mission's raw catalog value, taken as
/// the JSON `Value` so the GDScript type test (`spec is float or spec is int` FIRST,
/// only then the "d3+N" string) is mirrored exactly — a number never draws.
pub fn generate(
    layout_seed: i64,
    count: &Value,
    zones: &[Zone],
    cells: &Cells,
    table_w_in: f64,
    table_d_in: f64,
) -> Layout {
    layout(layout_seed, count, zones, cells, table_w_in, table_d_in, &HashMap::new(), None, None, [1, 2])
}

/// `generate`'s draw loop. `ai_cells`: the six cell centres of each slot that places by the Solo & Co-op procedure
/// (`generate_solo`); empty = the seeded legal draw for every marker, byte for byte the recorded layouts.
/// `single_placer`: when `Some(p)`, slot `p` places every marker instead of alternating after a roll-off.
#[allow(clippy::too_many_arguments)]
fn layout(layout_seed: i64, count: &Value, zones: &[Zone], cells: &Cells, table_w_in: f64, table_d_in: f64,
    ai_cells: &HashMap<i64, [(i64, i64); 6]>, single_placer: Option<i64>, forced_first: Option<i64>,
    owners: [i64; 2]) -> Layout {
    let mut rng = GodotRng::new(layout_seed);
    // Draw order, pinned: count, then the roll-off (skipped for a single-placer mission), then the placements.
    let count_roll = count_of(count, &mut rng);
    let first_placer = single_placer.or(forced_first).unwrap_or_else(|| first_owner(owners, roll_off(&mut rng)));
    let hx = (table_w_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let hz = (table_d_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let mut positions: Vec<(i64, i64)> = Vec::new();
    let mut swept = 0i64;
    let mut log: Vec<String> = Vec::new();
    for i in 0..count_roll {
        let placer = single_placer.unwrap_or_else(|| if i % 2 == 0 { first_placer } else { other_owner(owners, first_placer) });
        let mut line = None;
        let spot = match ai_cells.get(&placer) {
            Some(centres) => {
                let (spot, said) = solo_spot(&mut rng, centres, placer, &|x, z| is_legal(x, z, &positions, zones, cells));
                line = Some(said);
                spot
            }
            None => draw(&mut rng, hx, hz, &positions, zones, cells),
        };
        match spot.or_else(|| sweep(hx, hz, &positions, zones, cells).inspect(|_| swept += 1)) {
            Some(p) => {
                if let Some(said) = line {
                    log.push(format!("{said} ({}\", {}\")", p.0, p.1));
                }
                positions.push(p);
            }
            // No legal cell left at all: fewer markers, stamped honestly.
            None => {
                if forced_first.is_some() {
                    log.push(format!(
                        "{SOLO_OBJECTIVES_RULE}: player {placer} cannot place marker {} of {count_roll}: no legal spot left",
                        positions.len() + 1
                    ));
                }
                break;
            }
        }
    }
    let placed_by = (0..positions.len() as i64)
        .map(|i| single_placer.unwrap_or_else(|| if i % 2 == 0 { first_placer } else { other_owner(owners, first_placer) }))
        .collect();
    Layout {
        count_roll,
        first_placer,
        layout_seed,
        edge_margin_in: EDGE_MARGIN_IN,
        positions,
        placed_by,
        swept,
        log,
        defender_line: forced_first.map(defender_places_first).unwrap_or_default(),
    }
}

/// The rule's name in the battle log.
pub const SOLO_OBJECTIVES_RULE: &str = "Solo & Co-op: Objectives Set Up";
/// GF / AoF Advanced Rulebook v3.6.0 p.59, GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1 p.56 (Objectives Set Up):
/// the allowed area is cut into 6 equal parts; three along the long side and two across (the bands are never square).
pub const SOLO_CELL_COLS: i64 = 3;
pub const SOLO_CELL_ROWS: i64 = 2;
/// OURS, NOT THE BOOK'S: second-cell rolls before the sweep takes over (the book never says what happens when no move
/// toward any cell finds a legal spot).
pub const SOLO_CELL_TRIES: usize = 6;

/// `generate` with the Solo & Co-op procedure for the AI's own markers (GF / AoF Advanced Rulebook v3.6.0 p.59,
/// GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1 p.56, Objectives Set Up): every marker whose placer is in
/// `ai_slots` goes to the centre of a rolled one of six equal cells of the allowed area, or, when the legality gate
/// rejects that centre, toward a second rolled cell just far enough to pass it. Same stream, same count roll and
/// roll-off; a human's marker keeps the seeded draw. Below `EPOCH_187_SOLO_OBJECTIVE_SQUARES`, or with no AI slot,
/// this IS `generate`. `style`: the DeploymentCatalog style (per-side zones tell each AI its own edge).
#[allow(clippy::too_many_arguments)]
pub fn generate_solo(layout_seed: i64, count: &Value, style: &Value, cells: &Cells, table_w_in: f64, table_d_in: f64,
    ai_slots: &[i64], rules_epoch: u32) -> Layout {
    generate_solo_for(layout_seed, count, style, cells, table_w_in, table_d_in, ai_slots, None, None, rules_epoch)
}

/// `generate_solo` with an optional single placer (`Some(defender)` for Smash & Grab, where the defender sets up
/// every D3+2 marker instead of alternating). Gated by `EPOCH_191_SMASH_GRAB_DEFENDER_PLACES`: below 191 a
/// `Some(_)` call keeps the legacy alternating draw so recorded layouts stay byte-identical; from 191 every
/// marker belongs to `single_placer`, and when that slot is in `ai_slots` every marker follows the Solo & Co-op
/// procedure with one battle-log line each. `forced_first`: Ambush's defending player from epoch 270 on, the
/// slot that places before the other without a roll-off (ignored below 270 for the old dice).
#[allow(clippy::too_many_arguments)]
pub fn generate_solo_for(layout_seed: i64, count: &Value, style: &Value, cells: &Cells, table_w_in: f64,
    table_d_in: f64, ai_slots: &[i64], single_placer: Option<i64>, forced_first: Option<i64>, rules_epoch: u32) -> Layout {
    generate_solo_owned(layout_seed, count, style, cells, table_w_in, table_d_in, ai_slots, single_placer, forced_first,
        [1, 2], rules_epoch)
}

/// `generate_solo_for` with the owners of the two deployment zones: `owners[0]` deploys zone 1 (the negative edge),
/// `owners[1]` zone 2. `placed_by` and the log name these owners, so a marker's owner is the player who placed it,
/// never the zone number. `[1, 2]` keeps the old two-slot answer; `forced_first` is Ambush's defender from 270.
#[allow(clippy::too_many_arguments)]
pub(super) fn generate_solo_owned(layout_seed: i64, count: &Value, style: &Value, cells: &Cells, table_w_in: f64,
    table_d_in: f64, ai_slots: &[i64], single_placer: Option<i64>, forced_first: Option<i64>, owners: [i64; 2],
    rules_epoch: u32) -> Layout {
    let zones = zones_of_style(style);
    let (gate, active_placer) = match single_placer {
        Some(p) if crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_191_SMASH_GRAB_DEFENDER_PLACES) => (true, Some(p)),
        Some(_) => (false, None),
        None => (crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_187_SOLO_OBJECTIVE_SQUARES), None),
    };
    let mut ai_cells = HashMap::new();
    if gate {
        for &slot in ai_slots {
            if let Some(c) = solo_square_centres(&zones, table_w_in, table_d_in, solo_side_of(style, zone_of_owner(owners, slot))) {
                ai_cells.insert(slot, c);
            }
        }
    }
    let forced = if crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_MARKER_SPOTS) {
        forced_first
    } else {
        None
    };
    layout(layout_seed, count, &zones, cells, table_w_in, table_d_in, &ai_cells, active_placer, forced, owners)
}

/// The one marker of The Raid, The Rescue and Last Stand (GF / AoF Advanced Rulebook v3.6.0 p.26, GF: Firefight / AoF:
/// Skirmish Advanced Rules v3.6.1 p.24): the defender sets it up within `radius_in` of the table centre, so an AI
/// defender places it by the Solo & Co-op procedure over that disc (its bounding box cut into the six cells, a D6 from
/// a fresh stream on `layout_seed`). Legal: inside the disc and the edge margin, not on impassable terrain; no zones and
/// no marker gap (one marker). None below `EPOCH_190_MISSION_MARKER_SPOTS`. OURS, NOT THE BOOK'S: when no roll finds
/// a legal spot the marker stays on the centre. Returns the spot and its battle-log line.
#[allow(clippy::too_many_arguments)]
pub fn solo_disc_spot(layout_seed: i64, radius_in: i64, cells: &Cells, table_w_in: f64, table_d_in: f64, side: i64,
    placer: i64, rules_epoch: u32) -> Option<((i64, i64), String)> {
    if !crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_190_MISSION_MARKER_SPOTS) {
        return None;
    }
    let hx = ((table_w_in / 2.0) as i64 - EDGE_MARGIN_IN).min(radius_in);
    let hz = ((table_d_in / 2.0) as i64 - EDGE_MARGIN_IN).min(radius_in);
    let legal = |x: i64, z: i64| {
        x * x + z * z <= radius_in * radius_in && x.abs() <= hx && z.abs() <= hz && cells.type_at_in(x, z) != CONTAINER
    };
    let centres = solo_cell_centres((-hx, hx, -hz, hz), side);
    let (spot, said) = solo_spot(&mut GodotRng::new(layout_seed), &centres, placer, &legal);
    let said = if spot.is_none() { said.replace("takes the first legal spot", "stays on the table centre") } else { said };
    let p = spot.unwrap_or((0, 0));
    Some((p, format!("{said} ({}\", {}\")", p.0, p.1)))
}

/// VIP Escort (GF / AoF Advanced Rulebook v3.6.0 p.26, GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1 p.24): the
/// defender sets up its marker within `band_in` of any table edge, so an AI defender places it by the Solo & Co-op
/// procedure over that band (a D6 from a fresh stream on `layout_seed`). Legal: on the table, within the band, not on
/// impassable terrain (the book's band, as the human's pick shades it; no edge margin, one marker). OURS, NOT THE
/// BOOK'S: a band has no six equal squares, so the cells are six equal lengths of its centre line (`band_centres`); a
/// centre that is no legal spot moves straight toward another, as the procedure says; when none is found the marker
/// stays at the middle of its own edge (`side`). None below `EPOCH_190_MISSION_MARKER_SPOTS`. Integer inches.
#[allow(clippy::too_many_arguments)]
pub fn solo_band_spot(layout_seed: i64, band_in: i64, cells: &Cells, table_w_in: f64, table_d_in: f64, side: i64,
    placer: i64, rules_epoch: u32) -> Option<((i64, i64), String)> {
    if !crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_190_MISSION_MARKER_SPOTS) {
        return None;
    }
    let (wx, wz) = ((table_w_in / 2.0) as i64, (table_d_in / 2.0) as i64);
    let legal = |x: i64, z: i64| {
        x.abs() <= wx && z.abs() <= wz && (wx - x.abs()).min(wz - z.abs()) <= band_in && cells.type_at_in(x, z) != CONTAINER
    };
    let (ax, az) = (wx - band_in / 2, wz - band_in / 2);
    let (spot, said) = solo_spot(&mut GodotRng::new(layout_seed), &band_centres(ax, az, side), placer, &legal);
    let said = if spot.is_none() { said.replace("takes the first legal spot", "stays at the middle of its own edge") } else { said };
    let p = spot.unwrap_or((0, if side > 0 { az } else { -az }));
    Some((p, format!("{said} ({}\", {}\")", p.0, p.1)))
}

/// The six cell centres of an edge band (integer inches): the midpoints of six equal lengths of its centre line, the
/// loop `|x| = ax` / `|z| = az`. Numbered from the corner on the AI's left of its own edge (`side`, the sign of that
/// edge's z; the side at +1 sees the loop turned half a turn, as in `solo_cell_centres`), along its own edge first.
pub fn band_centres(ax: i64, az: i64, side: i64) -> [(i64, i64); 6] {
    let (w, d) = (2.0 * ax as f64, 2.0 * az as f64);
    let at = |s: f64| {
        if s < w { (s - w / 2.0, -d / 2.0) }
        else if s < w + d { (w / 2.0, s - w - d / 2.0) }
        else if s < 2.0 * w + d { (w / 2.0 - (s - w - d), d / 2.0) }
        else { (-w / 2.0, d / 2.0 - (s - 2.0 * w - d)) }
    };
    let turn = if side > 0 { -1.0 } else { 1.0 };
    std::array::from_fn(|k| {
        let (x, z) = at((w + d) / 3.0 * (k as f64 + 0.5));
        ((turn * x).round() as i64, (turn * z).round() as i64)
    })
}

/// The six cell centres (integer inches) of the allowed area: the bounding box of the lattice points inside the edge
/// margin and outside every deployment zone, three cells along its long side and two across. Numbered 1-6 row by row
/// from the AI's left: `side` is the AI's own edge on the axis across (-1 or 1); row 1 is the one nearer that edge, and
/// the side at +1 sees the grid turned half a turn. None when no point is allowed.
pub fn solo_square_centres(zones: &[Zone], table_w_in: f64, table_d_in: f64, side: i64) -> Option<[(i64, i64); 6]> {
    let hx = (table_w_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let hz = (table_d_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let mut bbox: Option<(i64, i64, i64, i64)> = None;
    for x in -hx..=hx {
        for z in -hz..=hz {
            if zones.iter().any(|zone| in_zone(x, z, zone)) {
                continue;
            }
            let b = bbox.get_or_insert((x, x, z, z));
            *b = (b.0.min(x), b.1.max(x), b.2.min(z), b.3.max(z));
        }
    }
    bbox.map(|b| solo_cell_centres(b, side))
}

/// The six cell centres of a box `(x0, x1, z0, z1)` (integer inches), three along its long side and two across,
/// numbered as in `solo_square_centres`.
pub fn solo_cell_centres((x0, x1, z0, z1): (i64, i64, i64, i64), side: i64) -> [(i64, i64); 6] {
    let long_x = x1 - x0 >= z1 - z0;
    let (l0, ls, a0, as_) = if long_x { (x0, x1 - x0, z0, z1 - z0) } else { (z0, z1 - z0, x0, x1 - x0) };
    let mid = |from: i64, span: i64, k: i64, n: i64| (from as f64 + span as f64 * (2 * k + 1) as f64 / (2 * n) as f64).round() as i64;
    let mut out = [(0, 0); 6];
    for r in 0..SOLO_CELL_ROWS {
        for c in 0..SOLO_CELL_COLS {
            let (ar, lc) = if side > 0 { (SOLO_CELL_ROWS - 1 - r, SOLO_CELL_COLS - 1 - c) } else { (r, c) };
            let (l, a) = (mid(l0, ls, lc, SOLO_CELL_COLS), mid(a0, as_, ar, SOLO_CELL_ROWS));
            out[(r * SOLO_CELL_COLS + c) as usize] = if long_x { (l, a) } else { (a, l) };
        }
    }
    out
}

/// The edge a slot plays from, on the axis across the band: the sign of its zone's centroid there (-1 or 1). A slot
/// without a zone, or a centred one, takes slot 1 = -1, slot 2 = 1.
pub fn solo_side_of(style: &Value, slot: i64) -> i64 {
    let across_x = zone_axis_x(style);
    let mut sum = 0.0;
    for z in zones_of_list(&style["zones"][slot.to_string()]) {
        sum += match z {
            Zone::Poly(p) => p.iter().map(|v| if across_x { v[0] } else { v[1] } as f64).sum::<f64>() / p.len().max(1) as f64,
            Zone::Disc { c, .. } => if across_x { c[0] } else { c[1] },
        };
    }
    if sum > 0.0 { 1 } else if sum < 0.0 { -1 } else if slot == 2 { 1 } else { -1 }
}

/// Moves a marker from `from` toward `to` one inch at a time (lattice-rounded) and returns the first spot the legality
/// gate accepts: "just enough to be in a valid position". None when no spot on the way, `to` included, is legal.
pub fn solo_walk(from: (i64, i64), to: (i64, i64), pos: &[(i64, i64)], zones: &[Zone], cells: &Cells) -> Option<(i64, i64)> {
    walk(from, to, &|x, z| is_legal(x, z, pos, zones, cells))
}

fn walk(from: (i64, i64), to: (i64, i64), legal: &dyn Fn(i64, i64) -> bool) -> Option<(i64, i64)> {
    let (dx, dz) = ((to.0 - from.0) as f64, (to.1 - from.1) as f64);
    let n = (dx * dx + dz * dz).sqrt().ceil() as i64;
    (1..=n)
        .map(|i| (from.0 + (dx * i as f64 / n as f64).round() as i64, from.1 + (dz * i as f64 / n as f64).round() as i64))
        .find(|&(x, z)| legal(x, z))
}

/// One AI marker by the procedure: roll a cell (a D6 from the layout stream), its centre if legal, else roll a second
/// cell and walk toward it, up to `SOLO_CELL_TRIES` second rolls. Returns the spot (None: the caller sweeps) and the
/// battle-log line without its coordinates.
fn solo_spot(rng: &mut GodotRng, centres: &[(i64, i64); 6], placer: i64, legal: &dyn Fn(i64, i64) -> bool)
    -> (Option<(i64, i64)>, String) {
    let k = rng.randi_range(1, 6);
    let c1 = centres[(k - 1) as usize];
    let who = format!("{SOLO_OBJECTIVES_RULE}: player {placer} rolls cell {k}");
    if legal(c1.0, c1.1) {
        return (Some(c1), format!("{who} and places the marker at its centre"));
    }
    for _ in 0..SOLO_CELL_TRIES {
        let k2 = rng.randi_range(1, 6);
        if k2 == k {
            continue;
        }
        if let Some(p) = walk(c1, centres[(k2 - 1) as usize], legal) {
            return (Some(p), format!("{who}; its centre is not a legal spot, so the marker moves toward cell {k2}"));
        }
    }
    (None, format!("{who}; no move toward another cell finds a legal spot, so the marker takes the first legal spot"))
}


/// The players place the markers one at a time at the table (Objectives Set Up, alternating): one AI marker of ply
/// `ply` (0-based) given the markers `placed` so far. From `EPOCH_187_SOLO_OBJECTIVE_SQUARES` it follows the Solo &
/// Co-op procedure (GF / AoF Advanced Rulebook v3.6.0 p.59, GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1 p.56)
/// and returns its battle-log line; below it, the seeded legal draw. Each ply draws from its own stream (`layout_seed`
/// and `ply`), so one ply replays without the others. None: no legal spot is left.
#[allow(clippy::too_many_arguments)]
pub fn ai_ply(layout_seed: i64, ply: i64, placer: i64, placed: &[(i64, i64)], style: &Value, cells: &Cells,
    table_w_in: f64, table_d_in: f64, rules_epoch: u32) -> Option<((i64, i64), Option<String>)> {
    let zones = zones_of_style(style);
    let hx = (table_w_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let hz = (table_d_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let mut rng = GodotRng::new(layout_seed.wrapping_mul(PLY_SEED_STRIDE).wrapping_add(ply));
    let centres = solo_square_centres(&zones, table_w_in, table_d_in, solo_side_of(style, placer))
        .filter(|_| crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_187_SOLO_OBJECTIVE_SQUARES));
    let (spot, said) = match centres {
        Some(c) => solo_spot(&mut rng, &c, placer, &|x, z| is_legal(x, z, placed, &zones, cells)),
        None => (draw(&mut rng, hx, hz, placed, &zones, cells), String::new()),
    };
    let p = spot.or_else(|| sweep(hx, hz, placed, &zones, cells))?;
    Some((p, (!said.is_empty()).then(|| format!("{said} ({}\", {}\")", p.0, p.1))))
}

/// OURS: the multiplier that gives every ply of a layout seed its own stream (a large odd prime).
pub const PLY_SEED_STRIDE: i64 = 1_000_003;

/// Why a spot is no legal objective marker spot, in the order `is_legal` tests it.
#[derive(Debug, Clone, PartialEq)]
pub enum SpotRefusal {
    /// Within 9" (centre to centre, exactly 9" included) of marker `index` of `placed`, the nearest such one.
    TooClose { index: usize, dist_in: f64 },
    /// Inside a deployment zone, its boundary included.
    InZone,
    /// On impassable terrain.
    Impassable,
}

/// The reason `is_legal` rejects a spot, or None when it accepts it: one gate for a human click and the AI.
pub fn spot_refusal(x: i64, z: i64, placed: &[(i64, i64)], zones: &[Zone], cells: &Cells) -> Option<SpotRefusal> {
    let near = placed.iter().enumerate()
        .map(|(i, &(qx, qz))| (i, (x - qx) * (x - qx) + (z - qz) * (z - qz)))
        .filter(|&(_, d2)| d2 <= MARKER_GAP_IN * MARKER_GAP_IN)
        .min_by_key(|&(_, d2)| d2);
    if let Some((index, d2)) = near {
        return Some(SpotRefusal::TooClose { index, dist_in: (d2 as f64).sqrt() });
    }
    if zones.iter().any(|zone| in_zone(x, z, zone)) {
        return Some(SpotRefusal::InZone);
    }
    (cells.type_at_in(x, z) == CONTAINER).then_some(SpotRefusal::Impassable)
}

/// `ObjectiveLayout._count` — D3+2, or the mission's fixed int (which draws nothing).
pub fn count_of(spec: &Value, rng: &mut GodotRng) -> i64 {
    if spec.is_number() {
        let v = spec.as_i64().unwrap_or_else(|| spec.as_f64().map(|f| f as i64).unwrap_or(0));
        return v.max(1);
    }
    let s = spec.as_str().unwrap_or("d3+2").trim().to_lowercase();
    if let Some(rest) = s.strip_prefix("d3+") {
        if let Ok(add) = rest.parse::<i64>() {
            return rng.randi_range(1, 3) + add;
        }
    }
    rng.randi_range(1, 3) + 2
}

/// `ObjectiveLayout._roll_off` — with no doctrine to model the winner's CHOICE of who
/// places first, the winner places first.
pub fn roll_off(rng: &mut GodotRng) -> i64 {
    for _ in 0..ROLL_OFF_CAP {
        let d1 = rng.randi_range(1, 6);
        let d2 = rng.randi_range(1, 6);
        if d1 != d2 {
            return if d1 > d2 { 1 } else { 2 };
        }
    }
    1
}

fn draw(
    rng: &mut GodotRng,
    hx: i64,
    hz: i64,
    pos: &[(i64, i64)],
    zones: &[Zone],
    cells: &Cells,
) -> Option<(i64, i64)> {
    for _ in 0..DRAW_CAP {
        let x = rng.randi_range(-hx, hx);
        let z = rng.randi_range(-hz, hz);
        if is_legal(x, z, pos, zones, cells) {
            return Some((x, z));
        }
    }
    None
}

/// `ObjectiveLayout._sweep` — the deterministic fall-back, x ascending outermost.
/// Public: the doctrine modes keep this last resort (design 1) instead of a copy.
pub fn sweep(
    hx: i64,
    hz: i64,
    pos: &[(i64, i64)],
    zones: &[Zone],
    cells: &Cells,
) -> Option<(i64, i64)> {
    for x in -hx..=hx {
        for z in -hz..=hz {
            if is_legal(x, z, pos, zones, cells) {
                return Some((x, z));
            }
        }
    }
    None
}

/// The book's three constraints, exact in integers. Public: the gate's legality
/// self-test calls it, so one definition answers for both the rule and the check.
pub fn is_legal(x: i64, z: i64, pos: &[(i64, i64)], zones: &[Zone], cells: &Cells) -> bool {
    for &(qx, qz) in pos {
        let (dx, dz) = (x - qx, z - qz);
        // "over 9 inches" — exactly 9.0 is NOT over.
        if dx * dx + dz * dz <= MARKER_GAP_IN * MARKER_GAP_IN {
            return false;
        }
    }
    for zone in zones {
        if in_zone(x, z, zone) {
            return false;
        }
    }
    cells.type_at_in(x, z) != CONTAINER
}

/// A deployment zone element: a polygon (integer inches), or (Attack & Defend / runtime marker disc) a disc in inches.
/// `DeploymentCatalog.in_zone` is the table's twin.
#[derive(Debug, Clone, PartialEq)]
pub enum Zone {
    Poly(Poly),
    Disc { c: [f64; 2], r: f64 },
}

/// A point on the boundary counts as INSIDE for both shapes.
pub fn in_zone(px: i64, pz: i64, zone: &Zone) -> bool {
    match zone {
        Zone::Poly(poly) => in_poly(px, pz, poly),
        Zone::Disc { c, r } => {
            let (dx, dz) = (px as f64 - c[0], pz as f64 - c[1]);
            *r >= 0.0 && dx * dx + dz * dz <= r * r
        }
    }
}

/// `ObjectiveLayout._in_poly` — even-odd crossing in pure integers; a point ON the
/// boundary counts as INSIDE, so "outside the deployment zones" is strict.
pub fn in_poly(px: i64, pz: i64, poly: &Poly) -> bool {
    let m = poly.len();
    let mut inside = false;
    for i in 0..m {
        let a = poly[i];
        let b = poly[(i + m - 1) % m];
        let (ax, az, bx, bz) = (a[0], a[1], b[0], b[1]);
        if (bx - ax) * (pz - az) - (bz - az) * (px - ax) == 0
            && ax.min(bx) <= px
            && px <= ax.max(bx)
            && az.min(bz) <= pz
            && pz <= az.max(bz)
        {
            return true;
        }
        if (az > pz) != (bz > pz) {
            let d = bz - az;
            let lhs = (px - ax) * d;
            let rhs = (pz - az) * (bx - ax);
            if (d > 0 && lhs < rhs) || (d < 0 && lhs > rhs) {
                inside = !inside;
            }
        }
    }
    inside
}

/// The two players' zone polygons out of a `DeploymentCatalog` style, flattened —
/// the legality test does not care which side a polygon belongs to.
pub fn zones_of_style(style: &Value) -> Vec<Zone> {
    let mut out: Vec<Zone> = Vec::new();
    for pk in ["1", "2"] {
        if let Some(polys) = style.get("zones").and_then(|z| z.get(pk)) {
            out.extend(zones_of_list(polys));
        }
    }
    out
}

/// One player's zone list (`[polygon | {"disc": {c, r_in}}, ..]`) as `Zone`s.
pub fn zones_of_list(polys: &Value) -> Vec<Zone> {
    let mut out: Vec<Zone> = Vec::new();
    for poly in polys.as_array().map(|a| a.as_slice()).unwrap_or(&[]) {
        if let Some(d) = poly.get("disc") {
            let c = d.get("c").and_then(|c| c.as_array());
            let at = |i: usize| c.and_then(|c| c.get(i)).and_then(|v| v.as_f64()).unwrap_or(0.0);
            let r = d.get("r_in").and_then(|v| v.as_f64()).unwrap_or(0.0);
            out.push(Zone::Disc { c: [at(0), at(1)], r });
            continue;
        }
        let Some(pts) = poly.as_array() else { continue };
        out.push(Zone::Poly(
            pts.iter()
                .filter_map(|p| p.as_array())
                .filter(|p| p.len() >= 2)
                .map(|p| [p[0].as_f64().unwrap_or(0.0) as i64, p[1].as_f64().unwrap_or(0.0) as i64])
                .collect(),
        ));
    }
    out
}

/// True when the style's deployment zones stand on the x edges: the first zone is narrower in x than in z.
fn zone_axis_x(style: &Value) -> bool {
    let Some(poly) = style.get("zones").and_then(|z| z.get("1")).and_then(Value::as_array)
        .and_then(|a| a.first()).and_then(Value::as_array) else { return false };
    let (mut min_x, mut max_x, mut min_z, mut max_z) =
        (f64::INFINITY, f64::NEG_INFINITY, f64::INFINITY, f64::NEG_INFINITY);
    for p in poly.iter().filter_map(Value::as_array).filter(|p| p.len() >= 2) {
        let (x, z) = (p[0].as_f64().unwrap_or(0.0), p[1].as_f64().unwrap_or(0.0));
        min_x = min_x.min(x);
        max_x = max_x.max(x);
        min_z = min_z.min(z);
        max_z = max_z.max(z);
    }
    (max_x - min_x) < (max_z - min_z)
}

/// `MissionCatalog.marker_positions` `mission_catalog.gd:78-112` — the catalog's four
/// deterministic layouts (missions R2). `alternate` (Duel, Pitched Battle) returns
/// `[]` here, same as the table; callers keep using `generate` for it. `style` keeps
/// PER-SIDE identity (unlike the flattened `zones_of_style`), because
/// `deploy_zone_front` needs P1's centroid apart from P2's; positions come back
/// `[P1, P2]` — the order `owned_by = index + 1` (sabotage/demolition) relies on.
pub fn marker_positions(
    placement: &str,
    edge_in: f64,
    style: &Value,
    table_w_in: f64,
    table_d_in: f64,
) -> Vec<(f64, f64)> {
    let x_axis = zone_axis_x(style);
    let out: Vec<(f64, f64)> = match placement {
        "quarter_centres" => quarter_band_centres(style, table_w_in, table_d_in),
        "deploy_zone_centres" | "deploy_zone_front" => {
            let mut out = Vec::new();
            for pk in ["1", "2"] {
                let Some(first) = style
                    .get("zones")
                    .and_then(|z| z.get(pk))
                    .and_then(|v| v.as_array())
                    .and_then(|a| a.first())
                    .and_then(|p| p.as_array())
                else {
                    continue;
                };
                let (mut cx, mut cz, mut n) = (0.0, 0.0, 0.0);
                for p in first.iter().filter_map(|p| p.as_array()).filter(|p| p.len() >= 2) {
                    cx += p[0].as_f64().unwrap_or(0.0);
                    cz += p[1].as_f64().unwrap_or(0.0);
                    n += 1.0;
                }
                if n <= 0.0 {
                    continue;
                }
                cx /= n;
                cz /= n;
                if placement == "deploy_zone_front" {
                    if x_axis {
                        let s = if cx > 0.0 { 1.0 } else if cx < 0.0 { -1.0 } else { 0.0 };
                        cx = s * (table_w_in / 2.0 - edge_in);
                    } else {
                        let s = if cz > 0.0 { 1.0 } else if cz < 0.0 { -1.0 } else { 0.0 };
                        cz = s * (table_d_in / 2.0 - edge_in);
                    }
                }
                out.push((cx, cz));
            }
            out
        }
        "table_centre" => vec![(0.0, 0.0)],
        _ => Vec::new(),
    };
    // Audit §2.11 class-killer: the catalog may never again return a marker the
    // book's legality gate rejects. Checked for `quarter_centres` only —
    // `deploy_zone_front` legitimately sits ON the zone front by the book.
    if placement == "quarter_centres" {
        let zones = zones_of_style(style);
        let cells = Cells::from_pairs(&[], 30);
        for (i, &(x, z)) in out.iter().enumerate() {
            let others: Vec<(i64, i64)> = out
                .iter()
                .enumerate()
                .filter(|(j, _)| *j != i)
                .map(|(_, &(a, b))| (a as i64, b as i64))
                .collect();
            assert!(
                is_legal(x as i64, z as i64, &others, &zones, &cells),
                "marker ({x},{z}) is illegal — audit 2.11"
            );
        }
    }
    out
}

/// `quarter_centres`, RULE_FIDELITY_AUDIT_2026-09-13 §2.11. The book (GF Advanced
/// Rules v3.5.1 p.25 "Seize Ground", p.26 "Domination", identical wording) splits
/// the table area outside the deployment zones into 4 equal quarters with one marker at each centre — the band
/// between the zones, not the whole table. front_line's zones end at z = ±12, so the band is z in [-12, 12]
/// and the centres are (±18, ±6); the old whole-table quarters (±18, ±12) sat
/// exactly on each player's deployment line.
fn quarter_band_centres(style: &Value, table_w_in: f64, table_d_in: f64) -> Vec<(f64, f64)> {
    let x_axis = zone_axis_x(style);
    let (span, half) = if x_axis { (table_w_in, table_d_in / 4.0) } else { (table_d_in, table_w_in / 4.0) };
    let (mut lo, mut hi) = (-span / 2.0, span / 2.0);
    for (pk, from_side_1) in [("1", true), ("2", false)] {
        let first = style.get("zones").and_then(|z| z.get(pk)).and_then(|v| v.as_array())
            .and_then(|a| a.first()).and_then(|p| p.as_array());
        if let Some(first) = first {
            for p in first.iter().filter_map(|p| p.as_array()).filter(|p| p.len() >= 2) {
                let v = p[if x_axis { 0 } else { 1 }].as_f64().unwrap_or(0.0);
                if from_side_1 { lo = lo.max(v); } else { hi = hi.min(v); }
            }
        }
    }
    let depth = hi - lo;
    if x_axis {
        vec![(lo + depth / 4.0, -half), (lo + depth / 4.0, half),
            (lo + 3.0 * depth / 4.0, -half), (lo + 3.0 * depth / 4.0, half)]
    } else {
        vec![(-half, lo + depth / 4.0), (half, lo + depth / 4.0),
            (-half, lo + 3.0 * depth / 4.0), (half, lo + 3.0 * depth / 4.0)]
    }
}

/// GEN-20 (lead ruling 28.11.): on a generated board a fixed marker never stands in a solid cell. A marker that touches
/// one (its point inside or on the edge of a solid cell of `tiers`, the board centred on the table) moves to the
/// nearest spot that touches open ground only (level 0, not solid) inside its own band: a quarter centre stays in its
/// quarter of the non-deployment band, a zone-front marker stays on its zone front (it moves along it), the table
/// centre anywhere. A marker whose half-turn partner was placed first takes the partner's mirror, so both sides keep a
/// point-symmetric layout. No open spot in the band: the marker stays. `markers` are `marker_positions`'s output.
pub fn off_solid_cells(markers: &[(f64, f64)], placement: &str, tiers: &crate::terrain::TierGrid, solid: &[u16], x_axis: bool) -> Vec<(f64, f64)> {
    let (nx, nz, c) = (i64::from(tiers.nx), i64::from(tiers.nz), tiers.cell_in);
    let (ox, oz) = (-(nx as f64) * c / 2.0, -(nz as f64) * c / 2.0);
    let span = |v: f64, o: f64, n: i64| { let t = (v - o) / c; ((t.ceil() as i64 - 1).max(0), (t.floor() as i64).min(n - 1)) };
    let touched = |(x, z): (f64, f64)| {
        let ((x0, x1), (z0, z1)) = (span(x, ox, nx), span(z, oz, nz));
        (z0..=z1).flat_map(move |cz| (x0..=x1).map(move |cx| (cz * nx + cx) as usize)).collect::<Vec<_>>()
    };
    let is_solid = |i: usize| solid.contains(&(i as u16));
    let open = |p: (f64, f64)| { let t = touched(p); !t.is_empty() && t.iter().all(|&i| !is_solid(i) && tiers.level_in[i] == 0.0) };
    let centre = |i: i64, o: f64| o + (i as f64 + 0.5) * c;
    // a quarter of the band is half the gap between the near and the far quarter centres on each axis
    let quarter_hx = (markers.iter().map(|m| m.0).fold(f64::MIN, f64::max) - markers.iter().map(|m| m.0).fold(f64::MAX, f64::min)) / 2.0;
    let quarter_hz = (markers.iter().map(|m| m.1).fold(f64::MIN, f64::max) - markers.iter().map(|m| m.1).fold(f64::MAX, f64::min)) / 2.0;
    let mut out: Vec<(f64, f64)> = Vec::with_capacity(markers.len());
    for (k, &m) in markers.iter().enumerate() {
        if let Some(j) = markers[..k].iter().position(|p| (p.0 + m.0).abs() < 1e-9 && (p.1 + m.1).abs() < 1e-9 && m != (0.0, 0.0)) {
            out.push((-out[j].0, -out[j].1));
            continue;
        }
        if !touched(m).iter().any(|&i| is_solid(i)) {
            out.push(m);
            continue;
        }
        let cands: Vec<(f64, f64)> = match placement {
            "deploy_zone_front" | "deploy_zone_centres" if x_axis => (0..nz).map(|cz| (m.0, centre(cz, oz))).collect(),
            "deploy_zone_front" | "deploy_zone_centres" => (0..nx).map(|cx| (centre(cx, ox), m.1)).collect(),
            _ => (0..nz).flat_map(|cz| (0..nx).map(move |cx| (centre(cx, ox), centre(cz, oz)))).collect(),
        };
        let in_band = |p: &(f64, f64)| placement != "quarter_centres"
            || ((p.0 - m.0).abs() <= quarter_hx && (p.1 - m.1).abs() <= quarter_hz);
        let d2 = |p: &(f64, f64)| (p.0 - m.0).powi(2) + (p.1 - m.1).powi(2);
        let best = cands.into_iter().filter(|p| in_band(p) && open(*p))
            .min_by(|a, b| d2(a).total_cmp(&d2(b)).then(a.0.abs().total_cmp(&b.0.abs())).then(a.1.abs().total_cmp(&b.1.abs())));
        out.push(best.unwrap_or(m));
    }
    out
}

/// GEN-20, the one placement every reader takes (the table through its binding, the trainer through nml-core-py):
/// [`marker_positions`], moved off the solid cells of `board` (its tiers and solid cells) when one is given.
pub fn marker_positions_on(placement: &str, edge_in: f64, style: &Value, table_w_in: f64, table_d_in: f64,
    board: Option<(&crate::terrain::TierGrid, &[u16])>) -> Vec<(f64, f64)> {
    let markers = marker_positions(placement, edge_in, style, table_w_in, table_d_in);
    board.map_or_else(|| markers.clone(), |(t, s)| off_solid_cells(&markers, placement, t, s, zone_axis_x(style)))
}

/// GEN-20: the board a reader hands [`marker_positions_on`] as data - `{"tiers": {nx, nz, cell_in, level_in, ..},
/// "solid_cells": [..]}` (the table's `tiers_of_board`), or None for no board / anything else.
pub fn board_of(v: &Value) -> Option<(crate::terrain::TierGrid, Vec<u16>)> {
    let tiers = serde_json::from_value(v.get("tiers")?.clone()).ok()?;
    Some((tiers, serde_json::from_value(v.get("solid_cells").cloned().unwrap_or_default()).unwrap_or_default()))
}
