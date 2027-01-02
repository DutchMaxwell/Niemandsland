//! NML-1152 step 2 — the arena pre-game's shared seam: the roll-off and the per-side
//! deploy seeds. The roll-off consumes the GAME stream (`solo._rng`, arena_match.gd:373
//! → :462) BEFORE deployment; each side's deployment gets a FRESH stream seeded
//! `game_seed + slot` attached to the SLOT (arena_match.gd:487), never the game stream.
//! `roll_off_traced` mirrors `SoloController.roll_off` (solo_controller.gd:7507-7524):
//! 2 `randi_range(1, 6)` draws per attempt, ties re-roll, cap 100 — trace kept because
//! the attempt count is data-dependent (the gate compares the FULL attempt list).

use crate::acts::{
    rule_on, EPOCH_16_FREE_PLACEMENT, EPOCH_33_REDEPLOYMENT, EPOCH_122_REDEPLOY_BOOK, EPOCH_123_PLACE_NO_STACK, EPOCH_126_DEPLOY_CARGO_ABOARD, EPOCH_128_DEPLOY_COHERENCY_HEIGHT, EPOCH_64_DEPLOY_LARGE_RESPOT, EPOCH_72_PLAYTEST_RULES,
    EPOCH_73_V36, EPOCH_105_ZONE_BASE_EDGE, EPOCH_113_ZONE_LAYOUT, EPOCH_114_ARRIVAL_LAYOUT, EPOCH_132_INFILTRATE_AURA_RING,
    EPOCH_135_MISSION_RESERVE_BASE, EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER,
    EPOCH_175_AOFS_DEPLOY_ANY_EDGE,
};
use crate::objectives::Zone;
use crate::rng::GodotRng;
use std::collections::HashMap;
use crate::terrain::{CONTAINER, DANGEROUS, RUINS, Terrain};

/// `SoloController.roll_off`'s tie cap (solo_controller.gd:7508).
pub const ROLL_OFF_CAP: usize = 100;

/// One roll-off outcome: every d6 pair in order, then the winner (1 or 2) —
/// the fixture's `roll_off_attempts` + `opener` (research knobs unset).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RollOff {
    pub attempts: Vec<(i64, i64)>,
    pub winner: i64,
}

/// One shape group of a unit's deployment models (step 6c): the unit's OWN
/// models first, then each attached hero's (solo_controller.gd:_deploy_models
/// :10239-10245) — `n` models carry this group's base at the group's Tough
/// scale. Derived py-side (`list_to_profile.deploy_base_groups`); the corpus
/// carries ≤ 2 groups (host + one hero), per-model toughs uniform.
///
/// Serde (step 7): the pyo3 binding marshals the trainer's plain dicts through
/// this exact shape — the `PlainTerrain` precedent (terrain.rs:69).
#[derive(Debug, Clone, PartialEq, serde::Deserialize, serde::Serialize)]
pub struct ModelShape {
    pub is_oval: bool,
    pub w_mm: i64,
    pub d_mm: i64,
    pub tough: i64,
    pub n: usize,
}

/// Pregame input for one unit, built py-side from the list profile (§3.2).
/// Serde = the binding's plain-dict schema, keys verbatim (step 7).
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct UnitSpec {
    /// The drawn zone the unit was deployed under (catalogue polygons and discs), as the finish asks it; empty = the
    /// rectangle alone. A later move of a block asks it too.
    #[serde(skip)]
    pub shapes: Vec<Zone>,
    /// The rectangle the unit was deployed under, its own (a Scout's is its band); the finish holds it to it.
    #[serde(skip)]
    pub zone: Option<Rect>,
    pub key: String,
    pub model_count: i64,
    /// After 6c this is NO production input (the ladder reads
    /// `deploy_base_radius_of`) — it stays as the gate's cross-check artifact
    /// (derived vs the dump's snapped value).
    pub base_r_m: f64,
    pub footprint: Vec<(f64, f64)>,
    pub scout: bool,
    pub ambush: bool,
    pub ignores_terrain: bool,
    pub vanguard: bool,
    /// The registry's `place_in` in metres — `RulesRegistry.unit_param(unit,
    /// "Vanguard", "place_in", 9.0)` (solo_controller.gd:9627) via
    /// list_to_profile.py's `_rules_of_primitive`; `None` = the table's 9"
    /// fallback (`VANGUARD_PLACE_M`, the corpus value). Read only under
    /// `vanguard`; the gate's dump back-fill omits the key.
    #[serde(default)]
    pub place_in_m: Option<f64>,
    /// `RulesRegistry.unit_rule_active(gu, "Re-Deployment")` (solo_controller.gd:9774)
    /// derived py-side like `vanguard`; serde-default so every pre-port spec dict
    /// (the gate's fixtures) replays unchanged.
    /// The unit follows a 6 in coherency chain (AoF: Skirmish): the shaped deploy layout keeps under it
    /// (`EPOCH_123_PLACE_NO_STACK`). serde-default false, so every recorded spec replays unchanged.
    #[serde(default)]
    pub skirmish: bool,
    #[serde(default)]
    pub re_deploy: bool,
    /// Re-Deployment: this unit was already deployed again (a one-at-a-time caller says so): not picked again, and it
    /// counts against its side's cap.
    #[serde(default)]
    pub re_deployed: bool,
    /// The registry entry's own `max_units` — `RulesRegistry.unit_param(gu,
    /// "Re-Deployment", "max_units", 2)` (solo_controller.gd:9778) via
    /// list_to_profile.py's `_rules_of_primitive`, the same read the
    /// `UnitStatic.re_deployment_max_units` stamp (unit.rs:1067) folds; `None`
    /// = the table's 2 fallback. Read ONCE from the FIRST carrier, exactly
    /// like the table's `carriers[0]` read.
    #[serde(default)]
    pub re_deploy_max_units: Option<i64>,
    /// The unit's list cost; orders a phase's units most-expensive-first (D7b, R5a). 0 = unknown.
    #[serde(default)]
    pub points: i64,
    pub transport_capacity: i64,
    /// The spaces this unit takes in a transport (`opr_army_manager.unit_embark_spaces`: its models, a non-Hero with
    /// Tough(3) up to 3 each; negative = untransportable). `None` = 1, the unit-count stand-in every pre-126 spec carries.
    /// Read by `deploy_begin`'s fill from `EPOCH_126_DEPLOY_CARGO_ABOARD`.
    #[serde(default)]
    pub embark_spaces: Option<i64>,
    /// The deploy yaw (the model node's `global_rotation.y`; 0.0 corpus-wide).
    pub facing_rad: f64,
    /// The true per-model shape groups (empty only for callers that never
    /// reach the settle pass — checked at the SettleUnit build).
    pub model_shapes: Vec<ModelShape>,
    /// A regiment that deploys as one block (`block_spec`), from `PENDING_EPOCH_AOFR_BLOCK_DEPLOY`; `None` = a loose unit.
    #[serde(skip)]
    pub block: Option<BlockSpec>,
}

/// A regiment's block as the placer sees it, in world metres round its centre at the yaw it deploys with.
#[derive(Debug, Clone, PartialEq)]
pub struct BlockSpec {
    pub yaw: f64,
    /// Every base of the whole rectangle, a short last rank's empty files among them, and every Hero beside it: all of
    /// them must stand in the zone and clear of other units.
    pub cells: Vec<(f64, f64)>,
    /// Where the models stand: the host's first, then the joined Heroes'.
    pub models: Vec<(f64, f64)>,
    /// From the centre of the largest base to its corner.
    pub corner_m: f64,
    /// Half the largest base's width and depth along the table's x and z (`yaw` is a quarter turn's multiple).
    pub half: (f64, f64),
}

impl BlockSpec {
    /// The circle round its centre that keeps the block's inch from every other unit's own circle.
    fn reach_m(&self) -> f64 {
        self.cells.iter().map(|o| o.0.hypot(o.1)).fold(0.0, f64::max) + self.corner_m + BLOCK_KEEP_OFF_M
    }
}

/// The block of `hosts` models on `host` bases (`[width, depth]`, metres) with its joined `heroes`' bases, `frontage`
/// files wide, facing `yaw` (AoF: Regiments Advanced Rules v3.6.1, Unit Formations and Deploying Armies; spec RG-13).
pub fn block_spec(host: [f64; 2], hosts: usize, heroes: &[[f64; 2]], frontage: usize, yaw: f64) -> BlockSpec {
    let (s, c) = yaw.sin_cos();
    let world = |v: &[[f64; 2]]| -> Vec<(f64, f64)> { v.iter().map(|&[x, z]| (x * c + z * s, z * c - x * s)).collect() };
    let slots = crate::regiment::hero_block_slots(host, hosts, heroes, frontage);
    let mut cells = crate::regiment::block_cells(host, hosts, heroes, frontage);
    cells.extend(slots.iter().skip(hosts));
    let corner_m = heroes.iter().chain([&host]).map(|b| b[0].hypot(b[1]) / 2.0).fold(0.0, f64::max);
    let (w, d) = heroes.iter().chain([&host]).fold((0.0_f64, 0.0_f64), |(w, d), b| (w.max(b[0] / 2.0), d.max(b[1] / 2.0)));
    let half = if c.abs() >= s.abs() { (w, d) } else { (d, w) };
    BlockSpec { yaw, cells: world(&cells), models: world(&slots), corner_m, half }
}

/// The yaw (Godot's `rotation.y`, front = local +Z) of a block that deploys in `zone` and faces straight across the table:
/// away from the table edge the zone's centre is nearest to. AI layer: the book leaves a unit's facing to its player.
pub fn across_yaw(zone: &Rect) -> f64 {
    use std::f64::consts::{FRAC_PI_2, PI};
    let c = zone.centre();
    match (c.1.abs() >= c.0.abs(), if c.1.abs() >= c.0.abs() { c.1 > 0.0 } else { c.0 > 0.0 }) {
        (true, true) => PI,
        (true, false) => 0.0,
        (false, true) => -FRAC_PI_2,
        (false, false) => FRAC_PI_2,
    }
}

/// AoF: Regiments Advanced Rules v3.6.1, General Movement: never within 1" of another unit's models.
pub(crate) const BLOCK_KEEP_OFF_M: f64 = 0.0254;

/// One unit's deployed result (slice 5/6 fill this; the gate compares it).
/// Serde = the binding's plain-dict schema (step 7): `spot`/`models` as
/// `[x, z]` pairs.
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct Placement {
    pub key: String,
    pub section: i64,
    pub scout: bool,
    pub spot: (f64, f64),
    pub vanguard_pushed: bool,
    pub models: Vec<(f64, f64)>,
}

/// One side's full deployment result — the fixture's `sides[slot]`. Serde =
/// the binding's return shape (step 7).
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct SideDeploy {
    pub seed_value: i64,
    pub fills: Vec<(String, String)>,
    pub placements: Vec<Placement>,
    pub reserved: Vec<String>,
    /// The per-move decision log — the twin's mirror of the table's
    /// `record_decision` deploy lines: one event per Vanguard push
    /// (solo_controller.gd:9158-9166), fields verbatim.
    #[serde(default)]
    pub events: Vec<DeployEvent>,
}

/// `SoloController.record_decision`'s deploy line for one Vanguard push
/// (solo_controller.gd:9158-9166) — the same shape the table writes, so a
/// caller logs the twin's rule application like the table's.
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct DeployEvent {
    pub kind: String,
    pub unit: String,
    pub rule: String,
    pub chosen: String,
    pub why: String,
    pub data: DeployEventData,
}

/// The table's `data` dict of the Vanguard deploy line: the pushed spot.
/// The Re-Deployment line's dict carries the re-place gain too
/// (`{"gain_in": snappedf(gain_in, 0.1)}`, solo_controller.gd:9812) —
/// `0.0` for the Vanguard events that predate the field (serde-default).
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct DeployEventData {
    pub x_m: f64,
    pub z_m: f64,
    #[serde(default)]
    pub gain_in: f64,
}

/// `SoloController.roll_off` with the trace kept (fallback winner 1 after the cap).
pub fn roll_off_traced(rng: &mut GodotRng) -> RollOff {
    let mut attempts = Vec::new();
    for _ in 0..ROLL_OFF_CAP {
        let d1 = rng.randi_range(1, 6);
        let d2 = rng.randi_range(1, 6);
        attempts.push((d1, d2));
        let winner = roll_off_winner(d1, d2);
        if winner != 0 {
            return RollOff { attempts, winner };
        }
    }
    RollOff { attempts, winner: 1 }
}

/// Who wins one pair of roll-off dice: side 1 rolled `a`, side 2 rolled `b`. GF / AoF Advanced Rulebook v3.6.0 p.4,
/// ROLL-OFFS: every player in the roll-off rolls one die and the highest wins; a tie forces new rolls until one side
/// wins. 1 or 2 for the higher die; 0 when the pair names no winner (a tie, which re-rolls, or a value that is no die result).
/// [`roll_off_traced`] judges every pair it draws with it, and the online guest judges the host's wire result with it.
pub fn roll_off_winner(a: i64, b: i64) -> i64 {
    if !(1..=6).contains(&a) || !(1..=6).contains(&b) || a == b {
        0
    } else if a > b {
        1
    } else {
        2
    }
}

/// The side that places the first Re-Deployment unit, from the deployment roll-off's `roll_off_winner` (1 or 2). The
/// army books (3.6.1, Re-Deployment): "Players alternate in placing Re-Deployment units, starting with the player that
/// activates next." Re-Deployment happens after deployment, before round 1, so the next activation is round 1's first
/// turn - GF / AoF Advanced Rulebook v3.6.0 p.7: "On the first round of the game, the player that won the deployment
/// roll-off gets the first turn." 0 when `roll_off_winner` names no side. [`redeployment_pass_from`] takes the answer
/// as its `first_side`.
pub fn redeploy_first_side(roll_off_winner: i64) -> i64 {
    if roll_off_winner == 1 || roll_off_winner == 2 { roll_off_winner } else { 0 }
}

/// The roll-off on a stream the core seeds itself: `GodotRng::new(seed)` is the table's `rng.seed = seed`, so a
/// caller that hands its deployment seed gets the dice its own generator drew (the guided deployment's `seed + 7`,
/// the online host's minted seed) without holding a generator. Rule (GF Advanced Rulebook 3.6.0 p.6/p.7): each
/// player rolls one die, the higher die wins, tied dice roll again; the winner deploys first and opens round 1.
pub fn roll_off_seeded(seed: i64) -> RollOff {
    roll_off_traced(&mut GodotRng::new(seed))
}

/// The per-side deploy seed, attached to the SLOT: `_seed + slot`
/// (arena_match.gd:487 → pregame_dump.gd `seed_value = seed_v + slot`).
pub fn side_seed_value(game_seed: i64, slot: i64) -> i64 {
    game_seed + slot
}

/// Roll-off winner deploys first (arena_match.gd:500).
pub fn deploy_order(winner: i64) -> [i64; 2] {
    if winner == 1 {
        [1, 2]
    } else {
        [2, 1]
    }
}

/// The missions whose two markers belong one to each side, each in its owner's deployment zone
/// (`missions.json` `markers.owned`: Sabotage, Demolition). Their markers come `[-Z, +Z]`
/// ([`crate::objectives::marker_positions`], the style's zone `"1"` then `"2"`).
pub const OWNED_MARKER_MISSIONS: [&str; 2] = ["sabotage", "demolition"];

/// The depth of the AI side's deployment strip from its long table edge, in inches ("the 12\" front-line zone on the
/// AI's table edge"); the catalog zone shapes refine the strip per mission.
pub const SIDE_DEPTH_IN: f64 = 12.0;

fn side_depth_m() -> f64 {
    SIDE_DEPTH_IN * crate::IN2M
}

/// A table edge a side may deploy along (AoFS Advanced 3.6.1 p.6: "one table edge").
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TableEdge {
    NegZ,
    PosZ,
    NegX,
    PosX,
}

impl TableEdge {
    fn parse(s: &str) -> Option<Self> {
        match s {
            "neg_z" => Some(Self::NegZ),
            "pos_z" => Some(Self::PosZ),
            "neg_x" => Some(Self::NegX),
            "pos_x" => Some(Self::PosX),
            _ => None,
        }
    }

    /// True for the first edge of each pair (the edge style zone "1" stands on after rotation).
    fn is_first(self) -> bool {
        matches!(self, Self::NegZ | Self::NegX)
    }
}

fn long_edge(ai_neg_z: bool) -> TableEdge {
    if ai_neg_z { TableEdge::NegZ } else { TableEdge::PosZ }
}

/// One legal deployment edge and its opposite edge on the same axis.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct EdgeChoice {
    pub edge: &'static str,
    pub opposite: &'static str,
}

/// The table edges a roll-off winner may choose for `system` at `rules_epoch`.
pub fn deploy_edges(system: &str, rules_epoch: u32) -> Vec<EdgeChoice> {
    let long = [
        EdgeChoice { edge: "neg_z", opposite: "pos_z" },
        EdgeChoice { edge: "pos_z", opposite: "neg_z" },
    ];
    deploy_edges_tail(system, rules_epoch, long)
}

fn deploy_edges_tail(system: &str, rules_epoch: u32, long: [EdgeChoice; 2]) -> Vec<EdgeChoice> {
    if any_edge(system, rules_epoch) {
        vec![
            long[0], long[1],
            EdgeChoice { edge: "neg_x", opposite: "pos_x" },
            EdgeChoice { edge: "pos_x", opposite: "neg_x" },
        ]
    } else {
        long.to_vec()
    }
}

fn any_edge(system: &str, rules_epoch: u32) -> bool {
    system == "aofs" && rule_on(rules_epoch, EPOCH_175_AOFS_DEPLOY_ANY_EDGE)
}

/// The edge the AI deploys on: AoFS from epoch 175 may take any requested edge; every other
/// system and every earlier epoch keep the long edge (`ai_neg_z`).
fn side_edge(q: &SideSetupQuery) -> TableEdge {
    if any_edge(&q.system, q.rules_epoch) {
        TableEdge::parse(&q.edge).unwrap_or_else(|| long_edge(q.ai_neg_z))
    } else {
        long_edge(q.ai_neg_z)
    }
}

/// One side's deployment setup after the roll-off winner picked the edges (`_solo_deploy_begin_side`,
/// the arena's `_deploy_side`): the deploying side's slot and edge, the other side's slot and the
/// table in metres. `depth_m` defaults to [`SIDE_DEPTH_IN`] (a caller only names it to measure another strip).
#[derive(Debug, Clone, PartialEq, serde::Deserialize)]
pub struct SideSetupQuery {
    pub mission: String,
    pub ai_neg_z: bool,
    pub ai_slot: i64,
    pub human_slot: i64,
    pub w_m: f64,
    pub d_m: f64,
    #[serde(default = "side_depth_m")]
    pub depth_m: f64,
    #[serde(default)]
    pub system: String,
    #[serde(default)]
    pub edge: String,
    #[serde(default)]
    pub rules_epoch: u32,
}

/// The side's strip `[x, z, w, h]` in metres: `depth_m` deep at its edge, the table centred on the origin.
pub fn side_zone(q: &SideSetupQuery) -> [f64; 4] {
    let depth = q.depth_m;
    match side_edge(q) {
        TableEdge::NegZ => [-q.w_m / 2.0, -q.d_m / 2.0, q.w_m, depth],
        TableEdge::PosZ => [-q.w_m / 2.0, q.d_m / 2.0 - depth, q.w_m, depth],
        TableEdge::NegX => [-q.w_m / 2.0, -q.d_m / 2.0, depth, q.d_m],
        TableEdge::PosX => [q.w_m / 2.0 - depth, -q.d_m / 2.0, depth, q.d_m],
    }
}

/// Who owns the `[-Z, +Z]` markers of an owned-marker mission: the player who deploys at that edge,
/// as chosen at the roll-off (not the slot order). `None` for every other mission.
pub fn side_marker_owners(q: &SideSetupQuery) -> Option<[i64; 2]> {
    if rule_on(q.rules_epoch, crate::acts::PENDING_EPOCH_MARKER_SPOTS) {
        return None;
    }
    if !OWNED_MARKER_MISSIONS.contains(&q.mission.as_str()) {
        return None;
    }
    Some(if side_edge(q).is_first() { [q.ai_slot, q.human_slot] } else { [q.human_slot, q.ai_slot] })
}

// ---- the per-side deploy stream's draw phases (NML-1152 step 3). `deploy_begin`
// (solo_controller.gd:8943-9047) seeds a FRESH rng per side (:8944-8945) and
// consumes it IN ORDER: transport fill (:8957-8976) → split_into_groups (:8986)
// → assign_sections (:8987) → placement_order (:9038, step 3b). Placement draws NOTHING.

/// `AiDeployment._shuffle` (ai_deployment.gd:239-244): Fisher-Yates, one
/// `randi_range(0, i)` draw per swap, top index down to 1.
fn shuffle(v: &mut [usize], rng: &mut GodotRng) {
    for i in (1..v.len()).rev() {
        let j = rng.randi_range(0, i as i64) as usize;
        v.swap(i, j);
    }
}

/// `AiDeployment.split_into_groups` (ai_deployment.gd:15-23): indices shuffled,
/// then dealt into 3 groups of equal size as far as possible (`k % 3`).
pub fn split_into_groups(count: usize, rng: &mut GodotRng) -> Vec<Vec<usize>> {
    let mut idx: Vec<usize> = (0..count).collect();
    shuffle(&mut idx, rng);
    let mut groups: Vec<Vec<usize>> = vec![Vec::new(), Vec::new(), Vec::new()];
    for (k, &i) in idx.iter().enumerate() {
        groups[k % 3].push(i);
    }
    groups
}

/// `AiDeployment.assign_sections` (ai_deployment.gd:27-43): one D3 per group,
/// the whole roll re-done while ALL groups would share one section; a single
/// group returns after its one draw (:34-35).
pub fn assign_sections(group_count: usize, rng: &mut GodotRng) -> Vec<i64> {
    if group_count == 0 {
        return Vec::new();
    }
    loop {
        let sections: Vec<i64> = (0..group_count).map(|_| rng.randi_range(1, 3)).collect();
        if group_count == 1 || sections.iter().any(|&s| s != sections[0]) {
            return sections;
        }
    }
}

/// `AiDeployment.placement_order` (ai_deployment.gd:54-67, called at
/// solo_controller.gd:9038): units deploy one at a time in RANDOM order —
/// normals shuffled, scouts shuffled after them, scouts deploy LAST, ambush
/// units excluded entirely (reserve, arrive round 2). Draw order: n_normal−1
/// Fisher-Yates draws, then n_scout−1. Returns spec indices in deploy order.
pub fn placement_order(specs: &[UnitSpec], rng: &mut GodotRng) -> Vec<usize> {
    let mut normal: Vec<usize> = Vec::new();
    let mut scouts: Vec<usize> = Vec::new();
    for (i, s) in specs.iter().enumerate() {
        if s.ambush {
            continue;
        }
        if s.scout {
            scouts.push(i);
        } else {
            normal.push(i);
        }
    }
    shuffle(&mut normal, rng);
    shuffle(&mut scouts, rng);
    normal.extend(scouts);
    normal
}

/// One side's deployment partitions and queue order after transport fill
/// (GF/AoF Core Rules v3.6.1 p.2 Ambush & Scout; GF Advanced Rulebook v3.6.0 p.59-60 Solo AI Deployment):
/// every own drop is assigned a table section (`section_of`, 1..=3) and partitioned into:
/// - `reserved`: Ambush drops in roster order (Ambush takes precedence over Scout when a unit carries both);
/// - `main`: non-Ambush, non-Scout drops in drawn deployment order;
/// - `scouts`: non-Ambush Scout drops in drawn deployment order (deployed after all other units).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DeployPartitions {
    pub section_of: Vec<i64>,
    pub main: Vec<usize>,
    pub scouts: Vec<usize>,
    pub reserved: Vec<usize>,
}

/// Partition a side's own drops (`(scout, ambush)` in roster order) into Ambush reserve, main queue and Scout queue,
/// and draw each drop's deployment section and queue order on `rng` (groups -> sections -> placement order).
pub fn deploy_partitions(units: &[(bool, bool)], rng: &mut GodotRng) -> DeployPartitions {
    if units.is_empty() {
        return DeployPartitions::default();
    }
    let specs: Vec<UnitSpec> =
        units.iter().map(|&(scout, ambush)| UnitSpec { scout, ambush, ..UnitSpec::default() }).collect();
    let mut section_of = vec![0_i64; specs.len()];
    let groups = split_into_groups(specs.len(), rng);
    let sections = assign_sections(groups.len(), rng);
    for (g, members) in groups.iter().enumerate() {
        for &i in members {
            section_of[i] = sections[g];
        }
    }
    let reserved: Vec<usize> = specs.iter().enumerate().filter(|(_, s)| s.ambush).map(|(i, _)| i).collect();
    let mut main = Vec::new();
    let mut scouts = Vec::new();
    for i in placement_order(&specs, rng) {
        if specs[i].scout {
            scouts.push(i);
        } else {
            main.push(i);
        }
    }
    DeployPartitions { section_of, main, scouts, reserved }
}

/// `deploy_begin`'s transport fill (solo_controller.gd:8957-8976). The caller
/// passes capacities of alive, unattached, not-already-embarked units in
/// game-unit list order. Each transport (capacity > 0, list order) loads random
/// non-transport units up to its cargo limit: one `randi_range(0, len-1)` draw
/// per pop from a duplicated candidate pool until drained — the final pop (one
/// candidate left) draws NOTHING (the engine's `randi_range(0,0)` fast path).
/// The capacity gate here counts UNITS (every pick needs one space): the
/// stand-in the transport-free corpus lists were pinned with. The table asks
/// `transport_fill_spaces` with each unit's real spaces. Returns
/// (transport, cargo) index pairs.
pub fn transport_fill(capacities: &[i64], rng: &mut GodotRng) -> Vec<(usize, usize)> {
    transport_fill_spaces(capacities, &vec![1; capacities.len()], rng)
}

/// GF 3.6.1 p.2 Transport. Each base must fit fully within 6" of the
/// transport edge. Keep the table's slot order and spacing in metres.
/// The caller supplies the preferred XZ heading and the live blockers.
pub fn passenger_exit(origin: [f32; 3], transport_r: f64, heading: f64, radii: &[f64],
    blockers: &[([f32; 3], f64)]) -> Vec<[f32; 3]>
{
    use crate::geom::{add, length, mul, sub};
    use std::f64::consts::PI;
    const GAP: f64 = 0.012;
    let mut placed = Vec::with_capacity(radii.len());
    for &r in radii {
        let mut slot = None;
        'rings: for ring in 0..6 {
            let dist = transport_r + r + GAP + f64::from(ring) * (2.0 * r + GAP);
            if (dist - transport_r) + r > 6.0 * crate::IN2M { break; }
            let step = 2.0 * ((r + GAP * 0.5) / dist).clamp(0.05, 0.95).asin();
            let mut k = 0;
            while f64::from(k) * step < PI + step {
                for &side in if k == 0 { &[0.0][..] } else { &[1.0, -1.0][..] } {
                    let angle = heading + side * f64::from(k) * step;
                    // Godot narrows both the direction and the scale before adding the offset.
                    let p = add(origin, mul([angle.cos() as f32, 0.0, angle.sin() as f32], dist));
                    if blockers.iter().chain(&placed).all(|&(other, radius)|
                        f64::from(length(sub(p, other))) >= r + radius + 0.001)
                    {
                        slot = Some(p);
                        break 'rings;
                    }
                }
                k += 1;
            }
        }
        let Some(p) = slot else { return Vec::new() };
        placed.push((p, r));
    }
    placed.into_iter().map(|(p, _)| p).collect()
}

/// Sentinel returned by [`model_embark_spaces`] and [`unit_embark_spaces`] when a model or unit may never embark.
pub const UNTRANSPORTABLE: i64 = -1;

fn rated_rule(rules: &[String], rule_name: &str) -> i64 {
    for r in rules {
        let s = r.trim();
        let Some(rest) = s.strip_prefix(rule_name) else { continue };
        let Some(after_open) = rest.trim_start().strip_prefix('(') else { continue };
        let Some((inner, _)) = after_open.split_once(')') else { continue };
        return inner.trim().parse::<i64>().unwrap_or(0).max(0);
    }
    0
}

/// GF Core Rules v3.6.1 p.2 Transport(X): cargo capacity X from a unit's own special rules; 0 when not a transport.
pub fn transport_capacity_of_rules(rules: &[String]) -> i64 {
    rated_rule(rules, "Transport")
}

/// GF Core Rules v3.6.1 p.2 Tough(X): Tough rating X from a unit member's own special rules; 0 when absent.
pub fn transport_tough_of_rules(rules: &[String]) -> i64 {
    rated_rule(rules, "Tough")
}

/// GF Core Rules v3.6.1 p.2 and GF Advanced Rulebook v3.6.0 p.15 Transport(X): spaces one model occupies inside a
/// transport, or [`UNTRANSPORTABLE`] when it may never embark. Heroes up to Tough(6) occupy 1 space; regular models
/// (Tough 0..=1) occupy 1 space; non-Heroes with Tough(2..=3) occupy 3 spaces; all higher Tough ratings cannot embark.
pub fn model_embark_spaces(hero: bool, tough: i64) -> i64 {
    let t = tough.max(0);
    if hero {
        if t <= 6 { 1 } else { UNTRANSPORTABLE }
    } else if t > 3 {
        UNTRANSPORTABLE
    } else if t >= 2 {
        3
    } else {
        1
    }
}

/// GF Core Rules v3.6.1 p.2 and GF Advanced Rulebook v3.6.0 p.15 Transport(X): total spaces a unit's living models
/// (host and joined Heroes) occupy, or [`UNTRANSPORTABLE`] if any model cannot embark (the unit embarks whole).
pub fn unit_embark_spaces(models: &[(bool, i64)]) -> i64 {
    let mut total = 0i64;
    for &(hero, tough) in models {
        let s = model_embark_spaces(hero, tough);
        if s == UNTRANSPORTABLE {
            return UNTRANSPORTABLE;
        }
        total += s;
    }
    total
}

/// GF Core Rules v3.6.1 p.2 Transport(X): whether a unit's models fit into `capacity` spaces with `used` already taken.
pub fn transport_fits(models: &[(bool, i64)], capacity: i64, used: i64) -> bool {
    let need = unit_embark_spaces(models);
    need != UNTRANSPORTABLE && used + need <= capacity
}

/// State facts for the Transport(X) embark legality gate ([`can_embark`]).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct EmbarkCheck {
    pub transport_capacity: i64,
    pub transport_destroyed: bool,
    pub same_unit: bool,
    pub friendly: bool,
    pub unit_riding: bool,
    pub transport_riding: bool,
    pub unit_spaces: i64,
    pub transport_used_spaces: i64,
}

/// Why [`can_embark`] refused an embark attempt, in gate priority order.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EmbarkRefusal {
    NotATransport,
    TransportDestroyed,
    SelfEmbark,
    EnemyTransport,
    AlreadyEmbarked,
    TransportEmbarked,
    Untransportable,
    NotEnoughSpace { need: i64, free: i64, capacity: i64 },
}

impl EmbarkRefusal {
    pub fn code(self) -> &'static str {
        match self {
            Self::NotATransport => "not_a_transport",
            Self::TransportDestroyed => "transport_destroyed",
            Self::SelfEmbark => "self_embark",
            Self::EnemyTransport => "enemy_transport",
            Self::AlreadyEmbarked => "already_embarked",
            Self::TransportEmbarked => "transport_embarked",
            Self::Untransportable => "untransportable",
            Self::NotEnoughSpace { .. } => "no_space",
        }
    }
}

/// GF Core Rules v3.6.1 p.2 Transport(X): embark legality gate for one candidate unit and transport.
/// Returns `Ok(free_after)` (remaining spaces after embarking) or the first [`EmbarkRefusal`].
pub fn can_embark(q: &EmbarkCheck) -> Result<i64, EmbarkRefusal> {
    if q.transport_capacity <= 0 {
        return Err(EmbarkRefusal::NotATransport);
    }
    if q.transport_destroyed {
        return Err(EmbarkRefusal::TransportDestroyed);
    }
    if q.same_unit {
        return Err(EmbarkRefusal::SelfEmbark);
    }
    if !q.friendly {
        return Err(EmbarkRefusal::EnemyTransport);
    }
    if q.unit_riding {
        return Err(EmbarkRefusal::AlreadyEmbarked);
    }
    if q.transport_riding {
        return Err(EmbarkRefusal::TransportEmbarked);
    }
    if q.unit_spaces < 0 {
        return Err(EmbarkRefusal::Untransportable);
    }
    let free = q.transport_capacity - q.transport_used_spaces;
    if q.unit_spaces > free {
        return Err(EmbarkRefusal::NotEnoughSpace { need: q.unit_spaces, free, capacity: q.transport_capacity });
    }
    Ok(free - q.unit_spaces)
}

/// `transport_fill` with the engine's space count (`can_embark`,
/// opr_army_manager.gd: `unit_embark_spaces` vs `cap - transport_used_spaces`):
/// `needs[i]` = the spaces unit `i` takes (its models, joined heroes included;
/// negative = untransportable). Every pool unit is drawn once per transport, as
/// before, and loads only when its spaces fit what is left, so a squad too big
/// for the hold never blocks a smaller unit drawn after it. The draw sequence
/// is `transport_fill`'s, draw for draw. Returns (transport, cargo) pairs.
pub fn transport_fill_spaces(capacities: &[i64], needs: &[i64], rng: &mut GodotRng) -> Vec<(usize, usize)> {
    let mut fills: Vec<(usize, usize)> = Vec::new();
    let mut pool: Vec<usize> = (0..capacities.len()).filter(|&i| capacities[i] <= 0).collect();
    for (tr, &cap) in capacities.iter().enumerate() {
        if cap <= 0 {
            continue;
        }
        let mut tries = pool.clone();
        let mut used = 0i64;
        while !tries.is_empty() {
            let pick = tries.remove(rng.randi_range(0, tries.len() as i64 - 1) as usize);
            let need = needs.get(pick).copied().unwrap_or(1);
            if need >= 0 && used + need <= cap {
                used += need;
                let at = pool.iter().position(|&p| p == pick).expect("pick in pool");
                pool.remove(at);
                fills.push((tr, pick));
            }
        }
    }
    fills
}

/// One unit of a side as its deployment sees it, in game-unit list order (`deploy_begin`, `_solo_deploy_begin_side`).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SideUnit {
    pub alive: bool,
    /// A Hero joined to a unit: it deploys with its host, never as its own drop.
    pub attached: bool,
    /// Inside a transport: the cargo rides with its transport, never as its own drop (Transport).
    pub riding: bool,
    /// Cargo capacity in spaces (0 = not a transport).
    pub capacity: i64,
    /// Holds Scout (own or granted).
    pub scout: bool,
    /// Already set aside in reserve (Ambush and the like): it arrives later, never in a deployment stage.
    pub reserved: bool,
    /// D7 — the unit's Ambush reserve claim (`reserve_claim`): GF v3.6 p.13 Ambush sets it aside before deployment.
    pub ambush: bool,
    /// D7 — it stands on the table as deployed: a unit already placed was not set aside.
    pub deployed: bool,
}

/// The transport fill's candidates (official Solo rules p.58, "the AI must always place random units in each
/// [transport]"), indices into `units` in list order: alive, not joined to a host, and either a transport or a unit
/// not already riding. [`transport_fill_spaces`] takes their capacities in this order.
pub fn fill_candidates(units: &[SideUnit]) -> Vec<usize> {
    units.iter().enumerate()
        .filter(|(_, u)| u.alive && !u.attached && (u.capacity > 0 || !u.riding))
        .map(|(i, _)| i)
        .collect()
}

/// The side's own drops after the fill, indices into `units` in list order: alive, not joined to a host (it deploys
/// with its host), not riding (it deploys inside its transport). [`placement_order`] queues exactly these.
pub fn own_drops(units: &[SideUnit]) -> Vec<usize> {
    units.iter().enumerate()
        .filter(|(_, u)| u.alive && !u.attached && !u.riding)
        .map(|(i, _)| i)
        .collect()
}

/// The player's units the Scout stage holds back (Scout: "May be set aside before deployment. After all other units
/// are deployed ..."), indices into `units` in list order: alive, Scout, not joined to a host, not set aside in reserve.
pub fn scouts_set_aside(units: &[SideUnit]) -> Vec<usize> {
    units.iter().enumerate()
        .filter(|(_, u)| u.alive && u.scout && !u.attached && !u.reserved)
        .map(|(i, _)| i)
        .collect()
}

/// D7 — the units Ambush sets aside before deployment (GF v3.6 p.13), indices into `units` in list order:
/// alive, the reserve claim, not joined to a host (it deploys with it), not riding a transport (cargo rides
/// its transport, S1.5), not already held, not deployed.
pub fn ambush_set_aside(units: &[SideUnit]) -> Vec<usize> {
    units.iter().enumerate()
        .filter(|(_, u)| u.alive && u.ambush && !u.attached && !u.riding && !u.reserved && !u.deployed)
        .map(|(i, _)| i)
        .collect()
}

/// A side's units that deploy in the main stage and count for its turn order, indices into `units` in list order:
/// alive, not joined to a host (it deploys with it), not a Scout (the Scout stage comes after all other units), not set
/// aside in reserve (Ambush and the like arrive later). A unit riding a transport still counts, as on the table.
pub fn main_stage_units(units: &[SideUnit]) -> Vec<usize> {
    units.iter().enumerate()
        .filter(|(_, u)| u.alive && !u.attached && !u.scout && !u.reserved)
        .map(|(i, _)| i)
        .collect()
}

// ---- the deployment terrain geometry (NML-1152 step 4a). A spot must pass the
// blocked test of `make_blocked_tests` (ai_deployment.gd:292-331): the Godot
// physics probe against SOLID props (hits_prop, :300-309 — not directly
// portable; banked as blocker discs since NML-1155, see the PROP layer below),
// the container/ruin WALL segments at 0.02 m clearance (:301-316), and the
// terrain class (:317-330). Strider/Flying units take the FLYING class test
// instead of the walker one (solo_controller.gd:9110-9112). All sample-point
// math mirrors GDScript's f32 `Vector2` at the narrowing boundary. The
// invalid-Callable path (ai_deployment.gd:175, terrain ignored entirely) has no
// twin here — the caller decides per UnitSpec whether to test at all.

/// `DEPLOY_WALL_CLEARANCE_M` (ai_deployment.gd:268).
pub const DEPLOY_WALL_CLEARANCE_M: f64 = 0.02;
/// `TERRAIN_SAMPLE_STEP_M` — half a 3" terrain cell (ai_deployment.gd:211).
pub(crate) const TERRAIN_SAMPLE_STEP_M: f64 = 0.0381;

// ---- the PROP layer (NML-1155): the banked stand-in for `hits_prop`
// (ai_deployment.gd:300-309), the Godot physics probe that is NOT directly
// portable (design §4.3). The bank v2 (`tools/terrain_bank_dump.gd`) carries
// each solid prop's XZ incircle disc (`Terrain::blockers_m`, world metres);
// the probe is a 0.02 m sphere hovering at 0.07 m over a 2.5"-high box (top
// ≈ 0.0615 m, terrain_overlay.gd:19 + :2890), so the sphere's 2D reach past
// the box surface is sqrt(0.02² − 0.0085²) ≈ 0.0181 m — the twin's full
// 0.02 over-blocks that sliver by 1.9 mm, BUT the wall layer already blocks
// a 0.02 m band around every banked prop's own OBB edges (the dump harvests
// `walls` from the same overlay pass that spawns the boxes,
// terrain_overlay.gd:2834-2843), so prop_blocked ⊆ wall_blocked for every
// banked disc and the twin mirrors the TABLE's law, not the probe's sliver.
// Measured on the 100 fixture dumps: 0 of the 1036 table-tested recorded
// spots flip.

/// The probe sphere's radius (ai_deployment.gd:296).
pub const PROBE_RADIUS_M: f64 = 0.02;

/// One probe-sphere-vs-blocker test (ai_deployment.gd:300-309). NML-1152 step
/// 4d: banks WITH `blocker_boxes` test the REAL collision footprints — exact
/// circle-vs-OBB, the sample point against the oriented box the dump harvested
/// from the body's CollisionShape3D + global transform (containers
/// terrain_overlay.gd:2886-2891/:3153-3158, shell + procedural walls
/// :1967-1972/:2062-2067, corner posts :1910-1915), dilated by that box's own
/// `reach` — the probe sphere's XZ reach past THIS box (0.02² − dy²)¹ᐟ² with
/// dy the sphere's y-gap to the box, dump-side per box). This closes the
/// 2.1 mm ring the WALL layer cannot: `walls` carries wall-body centrelines,
/// its band reaches only 0.02 − 0.125" past a wall surface, the probe reaches
/// 0.0189 m (measured). Banks WITHOUT the key keep the incircle-disc law below
/// (default-preserving); the box law REPLACES the discs when present — the
/// discs are the containers' incircles, strictly inside the wall band around
/// the box outline (the step-4c derivation), so mixing both would only add
/// boundary noise.
pub fn prop_blocked(board: &Terrain, p: (f64, f64)) -> bool {
    let boxes = board.blocker_boxes_m();
    if !boxes.is_empty() {
        return boxes.iter().any(|b| {
            let (dx, dy) = (p.0 - b[0], p.1 - b[1]);
            // The dump's angle θ = atan2(−basis.x.z, basis.x.x): the box's
            // local X axis is (cos θ, −sin θ) in the (x, z) frame, its local
            // Z axis (sin θ, cos θ) — Godot yaw (Basis from rotation.y).
            let (c, s) = (b[4].cos(), b[4].sin());
            let (lx, ly) = (dx * c - dy * s, dx * s + dy * c);
            let (qx, qy) = (lx.clamp(-b[2], b[2]), ly.clamp(-b[3], b[3]));
            let (ex, ey) = (lx - qx, ly - qy);
            (ex * ex + ey * ey).sqrt() < b[5]
        });
    }
    board.blockers_m().iter().any(|b| {
        let (dx, dy) = (p.0 - b[0], p.1 - b[1]);
        (dx * dx + dy * dy).sqrt() < b[2] + PROBE_RADIUS_M
    })
}

/// `AiDeployment.footprint_margins` (ai_deployment.gd:78-87): per-axis zone
/// margins from the REAL footprint (the Bug-19 fix); an empty footprint
/// (regiment tray) falls back to the circumradius on both axes.
pub fn footprint_margins(radius: f64, footprint: &[(f64, f64)], base_r: f64) -> (f64, f64) {
    if footprint.is_empty() {
        return (radius, radius);
    }
    let (mut mx, mut my) = (0.0f64, 0.0f64);
    for off in footprint {
        mx = mx.max(off.0.abs());
        my = my.max(off.1.abs());
    }
    (mx + base_r, my + base_r)
}

/// `AiDeployment._base_edge_offsets` (ai_deployment.gd:200-205): the centre plus
/// the eight base-edge points (cardinals + diagonals) at radius `r`; a zero
/// radius collapses to the centre alone. f32 at every Vector2 boundary.
fn base_edge_offsets(r: f64) -> Vec<[f32; 2]> {
    if r <= 0.0 {
        return vec![[0.0, 0.0]];
    }
    let diag = (r * 0.70710678) as f32;
    let rr = r as f32;
    vec![
        [0.0, 0.0],
        [rr, 0.0],
        [-rr, 0.0],
        [0.0, rr],
        [0.0, -rr],
        [diag, diag],
        [diag, -diag],
        [-diag, diag],
        [-diag, -diag],
    ]
}

/// `AiDeployment._disc_sample_offsets` (ai_deployment.gd:217-234, Bug 29): a
/// COMPLETE sampler for a base disc of radius `r`. A small base (r ≤ one step)
/// reduces to the 9-point check; a large base densifies on a grid no coarser
/// than half a terrain cell so no blocked cell can hide between samples, then
/// appends the exact edge ring — NOT de-duplicated (the table's sample
/// multiset is mirrored verbatim; `blocked_count` shares it in slice 5).
pub fn disc_sample_offsets(r: f64) -> Vec<[f32; 2]> {
    if r <= TERRAIN_SAMPLE_STEP_M {
        return base_edge_offsets(r);
    }
    let mut offsets = vec![[0.0f32, 0.0]];
    let n = (r / TERRAIN_SAMPLE_STEP_M).ceil() as i64;
    let step = r / n as f64;
    for i in -n..=n {
        for j in -n..=n {
            if i == 0 && j == 0 {
                continue;
            }
            let o = [(i as f64 * step) as f32, (j as f64 * step) as f32];
            let len = (o[0] * o[0] + o[1] * o[1]).sqrt();
            if len as f64 <= r + 0.0001 {
                offsets.push(o);
            }
        }
    }
    for e in base_edge_offsets(r) {
        if e != [0.0f32, 0.0] {
            offsets.push(e);
        }
    }
    offsets
}

/// `MovementPlanner.point_seg_distance` (movement_planner.gd:168-174) in the
/// planner's 0-origin INCH frame — the frame `Terrain::walls_in` stores wall
/// segments in. Distances scale by 1/in2m exactly, so the metre EPS
/// (movement_planner.gd:24) rescales with them for the degenerate-segment gate;
/// `in2m` is the board's own scale (the one `set_walls_world_m` used).
fn point_seg_distance_in(p: [f32; 2], a: [f32; 2], b: [f32; 2], in2m: f64) -> f32 {
    let eps2 = (0.0001f64 * 0.0001 / (in2m * in2m)) as f32;
    let (abx, aby) = (b[0] - a[0], b[1] - a[1]);
    let len2 = abx * abx + aby * aby;
    if len2 < eps2 {
        return ((p[0] - a[0]) * (p[0] - a[0]) + (p[1] - a[1]) * (p[1] - a[1])).sqrt();
    }
    // GDScript divides in f64 (Vector2 dot/length_squared widen at the Variant),
    // clamps in f64, then narrows back for the `ab * t` multiply (:173-174).
    let dot = (p[0] - a[0]) * abx + (p[1] - a[1]) * aby;
    let t = ((dot as f64 / len2 as f64).clamp(0.0, 1.0)) as f32;
    let (qx, qy) = (a[0] + abx * t, a[1] + aby * t);
    ((p[0] - qx) * (p[0] - qx) + (p[1] - qy) * (p[1] - qy)).sqrt()
}

/// The WALL layer (`near_wall`, ai_deployment.gd:312-316): a point within
/// `DEPLOY_WALL_CLEARANCE_M` of any wall segment is blocked. Segments ride the
/// banked board (`Terrain::walls_in`); the test runs in the inch frame where
/// distances are frame-exact and only the threshold converts — frame-equivalent
/// to the table's metre-space test up to f32 storage noise, NOT bit-identical.
pub fn wall_blocked(board: &Terrain, p: (f64, f64)) -> bool {
    let q = board.to_inch([p.0 as f32, 0.0, p.1 as f32]);
    let clear_in = DEPLOY_WALL_CLEARANCE_M / board.in2m();
    let in2m = board.in2m();
    board
        .walls_in_tiered() // a tier board's cliffs are walls too (heightfield plan step 14); no tiers: `walls_in`
        .iter()
        .any(|s| (point_seg_distance_in(q, s[0], s[1], in2m) as f64) < clear_in)
}

/// The CELL layer of `blocked_normal` / `blocked_flying` (ai_deployment.gd:317-330):
/// a walker rejects DANGEROUS + CONTAINER, a Strider/Flying unit rejects
/// CONTAINER + RUINS; FOREST floors are legal for both (deploy doctrine).
/// `p` is world metres, exactly what `get_terrain_at_world_position` takes.
pub fn cell_blocked(board: &Terrain, p: (f64, f64), flying: bool) -> bool {
    if board.solid_at(p.0 / board.in2m(), p.1 / board.in2m()) {
        return true;
    }
    let t = board.type_at([p.0 as f32, 0.0, p.1 as f32]);
    if flying {
        t == CONTAINER || t == RUINS
    } else {
        t == DANGEROUS || t == CONTAINER
    }
}

/// `spot_blocked`: the per-spot TERRAIN
/// test. The centre first; then, with a model grid, EVERY model's base (centre
/// + dense disc samples, edges computed once and NOT zero-filtered — the model
///   centre itself is a sample) with sample points added in f32 like the table's
///   `p + off + e`; else the dense disc of `probe_radius` (regiment trays, centre
///   already tested). Each sample runs the three layers: props (the banked
///   probe stand-in), walls, cells — the table's order is probe → walls → cells
///   (ai_deployment.gd:317-330); OR is order-free.
pub fn spot_blocked(
    board: &Terrain,
    p: (f64, f64),
    flying: bool,
    probe_radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
) -> bool {
    if wall_blocked(board, p) || cell_blocked(board, p, flying) || prop_blocked(board, p) {
        return true;
    }
    let (px, py) = (p.0 as f32, p.1 as f32);
    let hit = |q: [f32; 2]| {
        cell_blocked(board, (q[0] as f64, q[1] as f64), flying)
            || wall_blocked(board, (q[0] as f64, q[1] as f64))
            || prop_blocked(board, (q[0] as f64, q[1] as f64))
    };
    if !footprint.is_empty() {
        let edges = disc_sample_offsets(base_r);
        for off in footprint {
            let m = [px + off.0 as f32, py + off.1 as f32];
            if edges.iter().any(|e| hit([m[0] + e[0], m[1] + e[1]])) || straddles_tiers(board, (m[0] as f64, m[1] as f64), &edges) {
                return true;
            }
        }
        return false;
    }
    if probe_radius <= 0.0 {
        return false;
    }
    let ring = disc_sample_offsets(probe_radius);
    ring.iter().any(|e| *e != [0.0f32, 0.0] && hit([px + e[0], py + e[1]])) || straddles_tiers(board, p, &ring)
}

/// Heightfield plan step 14 (R10): a base never stands partly over a tier edge - one of its rim samples reads another tier
/// level than its centre. A board with no tiers reads level 0 everywhere: never.
pub(crate) fn straddles_tiers(board: &Terrain, c: (f64, f64), ring: &[[f32; 2]]) -> bool {
    let m = board.in2m();
    let level = |x: f64, z: f64| board.tier_in_at(x / m, z / m);
    let here = level(c.0, c.1);
    ring.iter().any(|e| level(c.0 + f64::from(e[0]), c.1 + f64::from(e[1])) != here)
}

// ---- the compact deployment grid (NML-1152 step 4b). TWO grids exist on the
// table: the CHECK grid below (base-aware spacing, squarest √n columns above
// 10 models, whole footprint shrunk under the coherency span cap) that the
// spot search tests every model base against (solo_controller.gd:10273-10303),
// and the FIXED 0.04 m place grid that actually drops the models
// (`_place_unit_at`, :10329-10346) — the settle pass then repairs overlaps.
// The twin's UnitSpec.footprint carries the check grid; models come from slice 6.

/// `DEPLOY_SPACING_M` — model-centre spacing of the compact grid
/// (solo_controller.gd:10233).
pub const DEPLOY_SPACING_M: f64 = 0.04;
/// `DEPLOY_COLS` — models per rank in the fixed place grid (:10234).
pub const DEPLOY_COLS: usize = 5;

/// `_deploy_footprint_radius` (solo_controller.gd:10251-10258): the circumradius
/// of the compact grid at FIXED `DEPLOY_COLS` ranks (not the √n law below — the
/// table's two helpers disagree there; mirrored as-is), plus the largest base
/// radius and a 1 cm allowance. This is best_spot's `radius`/`probe_radius`.
pub fn deploy_footprint_radius(model_count: usize, base_r: f64) -> f64 {
    let n = model_count.max(1);
    let cols = n.min(DEPLOY_COLS) as f64;
    let rows = ((n as f64) / (DEPLOY_COLS as f64)).ceil();
    let half_w = (cols - 1.0) * DEPLOY_SPACING_M * 0.5;
    let half_d = (rows - 1.0) * DEPLOY_SPACING_M * 0.5;
    (half_w * half_w + half_d * half_d).sqrt() + base_r + 0.01
}

/// `deploy_footprint_offsets`: the per-model
/// XZ offsets the spot search CHECKS. Spacing adapts to the base
/// (≥ 2·base_r + 6 mm), the grid goes squarest-√n above 10 models, and the
/// whole footprint is shrunk under the coherency span cap (9", or 6" for the
/// skirmish systems — GF and GFF Core Rules v3.6.1, p. 1, Movement) so a fresh deploy passes its
/// own gate. GDScript floats are f64 throughout — no f32 boundary here.
pub fn deploy_footprint_offsets(model_count: usize, base_r: f64, skirmish: bool) -> Vec<(f64, f64)> {
    let n = model_count;
    if n == 0 {
        return Vec::new();
    }
    let mut spacing = DEPLOY_SPACING_M.max(2.0 * base_r + 0.006);
    let cols = if n <= 2 * DEPLOY_COLS {
        n.min(DEPLOY_COLS)
    } else {
        ((n as f64).sqrt().ceil()) as usize
    };
    let rows = n.div_ceil(cols);
    let chain_cap_in = if skirmish { 6.0 } else { 9.0 };
    let span_cap = (chain_cap_in - 0.5) * 0.0254;
    let grid_diag = (((cols - 1) as f64).powi(2) + ((rows - 1) as f64).powi(2)).sqrt();
    if grid_diag > 0.001 && grid_diag * spacing + 2.0 * base_r > span_cap {
        spacing = (2.0 * base_r + 0.002).max((span_cap - 2.0 * base_r) / grid_diag);
    }
    (0..n)
        .map(|i| {
            let (col, row) = ((i % cols) as f64, (i / cols) as f64);
            (
                (col - (cols - 1) as f64 * 0.5) * spacing,
                (row - (rows - 1) as f64 * 0.5) * spacing,
            )
        })
        .collect()
}

/// `EPOCH_123_PLACE_NO_STACK`: the half extents (x, z) of the unit's widest base, world metres, at its deploy facing -
/// an oval base's ellipse bounds, a round base its radius; floored like `deploy_base_radius_of`.
pub fn deploy_base_extents_of(spec: &UnitSpec) -> (f64, f64) {
    let (mut ex, mut ez) = (0.016f64, 0.016f64);
    for g in &spec.model_shapes {
        let geo = SettleShapeGeom::build(g.is_oval, g.w_mm, g.d_mm, g.tough, spec.facing_rad);
        let (x, z) = if geo.oval {
            let (c, s) = ((geo.yaw as f64).cos(), (geo.yaw as f64).sin());
            ((geo.semi_x * c).hypot(geo.semi_z * s), (geo.semi_x * s).hypot(geo.semi_z * c))
        } else {
            (geo.radius, geo.radius)
        };
        ex = ex.max(x);
        ez = ez.max(z);
    }
    (ex, ez)
}

/// `EPOCH_123_PLACE_NO_STACK`: `deploy_footprint_offsets` with the spacing taken per axis from the base extents
/// (`ext`, half widths): neighbours in a row stand 6 mm apart edge to edge, so a placed unit is coherent ("within 1 in
/// of at least one other member", GF/AoF 3.6.0 core rules p.1) whatever its base shape; below, the spacing was twice the
/// bounding radius in both axes, which left a 35x60 mm oval cavalry row 1.44 in apart. Same column law and the same
/// shrink under the chain cap (9 in, 6 in for skirmish).
pub fn deploy_footprint_offsets_shaped(model_count: usize, ext: (f64, f64), skirmish: bool) -> Vec<(f64, f64)> {
    let n = model_count;
    if n == 0 {
        return Vec::new();
    }
    let (mut sx, mut sz) = (DEPLOY_SPACING_M.max(2.0 * ext.0 + 0.006), DEPLOY_SPACING_M.max(2.0 * ext.1 + 0.006));
    let cols = if n <= 2 * DEPLOY_COLS { n.min(DEPLOY_COLS) } else { ((n as f64).sqrt().ceil()) as usize };
    let rows = n.div_ceil(cols);
    let span_cap = ((if skirmish { 6.0 } else { 9.0 }) - 0.5) * 0.0254;
    let reach = ext.0.max(ext.1);
    let span = ((cols - 1) as f64 * sx).hypot((rows - 1) as f64 * sz);
    if span > 0.001 && span + 2.0 * reach > span_cap {
        let f = (span_cap - 2.0 * reach) / span;
        sx = (2.0 * ext.0 + 0.002).max(sx * f);
        sz = (2.0 * ext.1 + 0.002).max(sz * f);
    }
    (0..n)
        .map(|i| {
            let (col, row) = ((i % cols) as f64, (i / cols) as f64);
            ((col - (cols - 1) as f64 * 0.5) * sx, (row - (rows - 1) as f64 * 0.5) * sz)
        })
        .collect()
}

// ---- the SPOT SEARCH (NML-1152 step 5). `SoloController._deploy_place_id`
// (solo_controller.gd:9086-9170) minus the scout band (slice 6) and the M2b
// zone-test composite (the arena harness passes NO zone test,
// tools/arena_match.gd:989 — default invalid Callable): the objective-near
// scan (ai_deployment.gd:97-115), the fallback ladder (:9131-9145) and
// least_blocked_spot (ai_deployment.gd:125-165). Draw-free; f32 at every
// Godot Vector2/Rect2 boundary (real_t), f64 arithmetic between them —
// exactly GDScript's floats (its scalar `float` is a double).

/// Step 8b (the 3.6 books p.6, "fully within 12 in"): is a base of radius `r_m` centred at world-metre `p` wholly inside
/// the zones - its centre and the eight rim points of `base_edge_offsets`?
pub fn zones_contain_base(zones: &[Zone], p: (f64, f64), r_m: f64) -> bool {
    base_edge_offsets(r_m).iter().all(|o| zones_contain(zones, (p.0 + f64::from(o[0]), p.1 + f64::from(o[1]))))
}

/// The deploy placer's zone test for one base: from `EPOCH_105_ZONE_BASE_EDGE` the whole base, below it the centre.
pub fn zone_admits_base(zones: &[Zone], p: (f64, f64), base_r: f64, rules_epoch: u32) -> bool {
    if rule_on(rules_epoch, EPOCH_105_ZONE_BASE_EDGE) { zones_contain_base(zones, p, base_r) } else { zones_contain(zones, p) }
}

/// D5: is the world-metre point inside a catalog zone list (the twin of the table's
/// `DeploymentCatalog.zone_test`; the disc boundary counts as inside)?
pub fn zones_contain(zones: &[Zone], p: (f64, f64)) -> bool {
    let (x, z) = (p.0 / crate::IN2M, p.1 / crate::IN2M);
    zones.iter().any(|zn| match zn {
        Zone::Disc { c, r } => (x - c[0]).hypot(z - c[1]) <= *r,
        Zone::Poly(poly) => {
            let (mut inside, mut j) = (false, poly.len().wrapping_sub(1));
            for i in 0..poly.len() {
                let (a, b) = (poly[i], poly[j]);
                if (a[1] as f64 > z) != (b[1] as f64 > z)
                    && x < (b[0] - a[0]) as f64 * (z - a[1] as f64) / (b[1] - a[1]) as f64 + a[0] as f64
                {
                    inside = !inside;
                }
                j = i;
            }
            inside
        }
    })
}

/// Catalogue board-size key in whole inches (e.g. `"48x48"`, `"72x48"`).
pub fn board_size_key(board_in: [f64; 2]) -> String {
    format!("{}x{}", board_in[0].round() as i64, board_in[1].round() as i64)
}

/// Firefight step 8: every zone element must lie inside the centred `board_in` rectangle
/// (`[-w/2, w/2] x [-d/2, d/2]`); a 72x48 zone on a 48x48 board is refused.
pub fn zones_fit_board(zones: &[Zone], board_in: [f64; 2]) -> Result<(), String> {
    if board_in[0] <= 0.0 || board_in[1] <= 0.0 {
        return Err(format!("invalid board size {}x{}", board_in[0], board_in[1]));
    }
    let (hx, hz, eps) = (board_in[0] * 0.5, board_in[1] * 0.5, 1e-6);
    let key = board_size_key(board_in);
    for zn in zones {
        match zn {
            Zone::Poly(pts) => {
                if pts.is_empty() {
                    return Err(format!("empty deployment zone polygon for board {key}"));
                }
                for &[x, z] in pts {
                    if (x as f64).abs() > hx + eps || (z as f64).abs() > hz + eps {
                        return Err(format!(
                            "deployment zone vertex ({x}, {z}) exceeds {key} board half-extents ({hx}, {hz})"
                        ));
                    }
                }
            }
            Zone::Disc { c, r } => {
                if c[0].abs() + *r > hx + eps || c[1].abs() + *r > hz + eps {
                    return Err(format!(
                        "deployment zone disc ({}, {}) r={r} exceeds {key} board half-extents ({hx}, {hz})",
                        c[0], c[1]
                    ));
                }
            }
        }
    }
    Ok(())
}

/// Firefight step 8: look up `[player1_zones, player2_zones]` for `style_id` on a board of size
/// `board_in` from `assets/solo/deployments.json`. Per-board entries live under `"boards"[key]`;
/// `"72x48"` falls back to the legacy top-level `"styles"` map. Every returned zone is validated
/// to fit `board_in`.
pub fn catalog_zones_for_board(
    catalog: &serde_json::Value,
    style_id: &str,
    board_in: [f64; 2],
) -> Result<[Vec<Zone>; 2], String> {
    let key = board_size_key(board_in);
    let style = catalog
        .get("boards")
        .and_then(|b| b.get(&key))
        .and_then(|m| m.get(style_id))
        .or_else(|| {
            if key == "72x48" {
                catalog.get("styles").and_then(|s| s.get(style_id))
            } else {
                None
            }
        })
        .ok_or_else(|| format!("deployment style {style_id:?} is not defined for board {key}"))?;
    let side = |pk: &str| -> Result<Vec<Zone>, String> {
        let polys = style
            .get("zones")
            .and_then(|z| z.get(pk))
            .ok_or_else(|| format!("deployment style {style_id:?} for board {key} lacks player {pk} zones"))?;
        let zones = crate::objectives::zones_of_list(polys);
        if zones.is_empty() {
            return Err(format!("deployment style {style_id:?} for board {key} has empty player {pk} zones"));
        }
        zones_fit_board(&zones, board_in)?;
        Ok(zones)
    };
    Ok([side("1")?, side("2")?])
}

/// `best_spot`'s scan step at the call site (solo_controller.gd:9121).
pub const DEPLOY_SPOT_STEP_M: f64 = 0.025;
/// `least_blocked_spot`'s coarser step (solo_controller.gd:9144).
pub const LEAST_BLOCKED_STEP_M: f64 = 0.05;
/// `AiDeployment.FORWARD_EDGE_W` (ai_deployment.gd:94): A/B-REJECTED at any
/// other weight, 0 keeps the plumbing.
const FORWARD_EDGE_W: f64 = 0.0;
/// The scan boundary slop (ai_deployment.gd:102/:104/:132/:134 literal 0.0001).
const SCAN_EPS: f64 = 0.0001;
/// `RulesRegistry.unit_param(unit, "Vanguard", "place_in", 9.0)`
/// (solo_controller.gd:9627), world metres.
pub const VANGUARD_PLACE_M: f64 = 9.0 * 0.0254;

/// The table's `rule` text of the Vanguard deploy line
/// (solo_controller.gd:9161), verbatim — the 9" is the rule's official band
/// even when `place_in` moves the push.
pub const VANGUARD_RULE_TEXT: &str =
    "Vanguard: after deploying, the unit may be placed within 9\" — pushed toward the enemy side";

/// The table's `rule` text of the Vanguard FREE placement line (epoch 16,
/// `EPOCH_16_FREE_PLACEMENT`): the book's own words, verbatim — the sweeps'
/// defect quote. The old `VANGUARD_RULE_TEXT` stays for the epoch-15 leg.
pub const VANGUARD_FREE_RULE_TEXT: &str =
    "Vanguard: after deploying, the unit may be placed anywhere fully within 9\" of its position";
/// UX-13: the 3.6 Scout gap in inches and the fallback deploy-line text.
pub const SCOUT_GAP_IN: f64 = 9.0;
pub const SCOUT_GAP_FALLBACK_RULE_TEXT: &str =
    "Scout gap: no spot more than 9\" from enemy units that are not Scouts in the band — set up in its own zone";
/// UX-14: the 3.6 Vanguard gap in inches and the free-placement line at 73.
pub const VANGUARD_GAP_IN: f64 = 9.0;
pub const VANGUARD_GAP_RULE_TEXT: &str =
    "Vanguard: after deploying, the unit may be placed anywhere fully within 9\" of its position, more than 9\" from enemy units that do not have Vanguard";

/// The free placement's table-bound margin — the table's own movement law
/// (`solo_controller.gd:16 BOUNDS_MARGIN_M`, `_clamp_to_bounds` clamps the
/// centre to the half extents minus this). The epoch-16 free scan is the first
/// placement that can walk off the table (the ladder is zone-bound, the
/// directional push goes centre-ward), so the bound rides the same law instead
/// of a new one. Core reads the bound off `Terrain::board_in()`, the table off
/// `_table_half_extents()`.
pub const VANGUARD_BOUNDS_MARGIN_M: f64 = 0.02;

/// Godot `Rect2` at the real_t boundary: construction and `end`/`get_center`
/// narrow to f32; the scan arithmetic between boundaries runs f64.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rect {
    pub pos: (f64, f64),
    pub size: (f64, f64),
}

impl Rect {
    pub fn new(x: f64, y: f64, w: f64, h: f64) -> Rect {
        Rect {
            pos: (x as f32 as f64, y as f32 as f64),
            size: (w as f32 as f64, h as f32 as f64),
        }
    }
    /// `Rect2.end` — position + size (Vector2 add, f32).
    pub fn end(&self) -> (f64, f64) {
        (
            (self.pos.0 as f32 + self.size.0 as f32) as f64,
            (self.pos.1 as f32 + self.size.1 as f32) as f64,
        )
    }
    /// `Rect2.has_point` — left/top INCLUSIVE, right/bottom EXCLUSIVE, every
    /// comparison at real_t (f32, Godot's Rect2 law).
    pub fn has_point(&self, p: (f64, f64)) -> bool {
        let end = self.end();
        (p.0 as f32) >= (self.pos.0 as f32)
            && (p.0 as f32) < (end.0 as f32)
            && (p.1 as f32) >= (self.pos.1 as f32)
            && (p.1 as f32) < (end.1 as f32)
    }
    /// `Rect2.get_center` — position + size/2 (f32).
    pub fn centre(&self) -> (f64, f64) {
        (
            (self.pos.0 as f32 + self.size.0 as f32 / 2.0) as f64,
            (self.pos.1 as f32 + self.size.1 as f32 / 2.0) as f64,
        )
    }
}

/// `Vector2.distance_to` — subtract, dot, sqrt all at real_t.
fn v2_dist(a: (f64, f64), b: (f64, f64)) -> f64 {
    let (dx, dy) = (b.0 as f32 - a.0 as f32, b.1 as f32 - a.1 as f32);
    (dx * dx + dy * dy).sqrt() as f64
}

/// `Vector2 + Vector2` at the real_t boundary.
fn v2_add(a: (f64, f64), b: (f64, f64)) -> (f64, f64) {
    ((a.0 as f32 + b.0 as f32) as f64, (a.1 as f32 + b.1 as f32) as f64)
}

/// One `occupied` entry — `{"pos": Vector2, "radius": float}` (solo_controller.gd:9170).
/// `Deserialize` so the py seam can hand these in as plain dicts (the
/// module's JSON marshalling contract, `nml-core-py/src/lib.rs`).
/// D6b — Attack & Defend distance gates for one side's main placements, in METRES (0 = no such
/// gate). The twin of `SoloController._deploy_gates` (D6a): a disc per enemy base and marker the
/// search may not enter, and the friend reach (a unit after the side's first stays within it).
#[derive(Debug, Clone, Copy, Default, PartialEq, serde::Deserialize)]
pub struct Gates {
    #[serde(default)]
    pub min_from_enemy_m: f64,
    #[serde(default)]
    pub max_from_friend_m: f64,
    #[serde(default)]
    pub min_from_marker_m: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, serde::Deserialize)]
pub struct Occupied {
    pub pos: (f64, f64),
    pub radius: f64,
}

/// Which distance gate a placed unit breaks (`gate_break`), with the gate's inches.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum GateBreak {
    FromEnemy(f64),
    FromMarker(f64),
    FromFriend(f64),
}

/// A mission's distance gates for a unit a player placed (Attack & Defend phases, mission reserve arrivals), in
/// inches, 0 = no such gate: more than `min_from_enemy_in` from every enemy base and `min_from_marker_in` from every
/// objective marker, base edge to base edge (a marker is a point); within `max_from_friend_in` of a friendly base when
/// one stands. The first broken gate in that order, or `None`.
pub fn gate_break(
    unit: &[Occupied], min_from_enemy_in: f64, min_from_marker_in: f64, max_from_friend_in: f64,
    enemies: &[Occupied], markers: &[(f64, f64)], friends: &[Occupied],
) -> Option<GateBreak> {
    let gap = |a: &Occupied, p: (f64, f64), r: f64| (a.pos.0 - p.0).hypot(a.pos.1 - p.1) - a.radius - r;
    let m = |inches: f64| inches * crate::IN2M;
    if min_from_enemy_in > 0.0 && unit.iter().any(|u| enemies.iter().any(|e| gap(u, e.pos, e.radius) <= m(min_from_enemy_in))) {
        return Some(GateBreak::FromEnemy(min_from_enemy_in));
    }
    if min_from_marker_in > 0.0 && unit.iter().any(|u| markers.iter().any(|&p| gap(u, p, 0.0) <= m(min_from_marker_in))) {
        return Some(GateBreak::FromMarker(min_from_marker_in));
    }
    let near = |u: &Occupied| friends.iter().any(|f| gap(u, f.pos, f.radius) <= m(max_from_friend_in));
    if max_from_friend_in > 0.0 && !friends.is_empty() && !unit.iter().any(near) {
        return Some(GateBreak::FromFriend(max_from_friend_in));
    }
    None
}

/// `AiDeployment.section_rect` (ai_deployment.gd:47-49): the zone's third-strip
/// for section 1-3; `w` divides in f64, the Rect2 ctor narrows.
pub fn section_rect(zone: &Rect, section: i64) -> Rect {
    let w = zone.size.0 / 3.0;
    Rect::new(
        zone.pos.0 + w * (section.clamp(1, 3) - 1) as f64,
        zone.pos.1,
        w,
        zone.size.1,
    )
}

/// `AiDeployment._nearest_objective_distance` (ai_deployment.gd:257-263): the
/// nearest marker; none at all → the rect centre (coherent form-up).
pub fn nearest_objective_distance(p: (f64, f64), objectives: &[(f64, f64)], r: &Rect) -> f64 {
    if objectives.is_empty() {
        return v2_dist(p, r.centre());
    }
    objectives.iter().map(|o| v2_dist(p, *o)).fold(f64::INFINITY, f64::min)
}

/// `spot_free`: `<` blocks, so free
/// is the f32 distance NOT below the f64 radius sum.
fn spot_free(p: (f64, f64), radius: f64, occupied: &[Occupied]) -> bool {
    occupied.iter().all(|o| v2_dist(p, o.pos) >= radius + o.radius)
}

/// `AiDeployment.best_spot` (ai_deployment.gd:97-115): y-outer/x-inner scan,
/// `x` restarting per row from the same expression (:103), repeated `+= step`
/// in f64, and a strict `<` that keeps the FIRST minimum in scan order — the
/// iteration order and tie rule are part of the law. Candidates narrow to f32
/// like the `Vector2(x, y)` ctor; the margins narrow like the Vector2
/// `footprint_margins` returns. Blocked law via `blocked` (the caller binds
/// board + unit shape — the invalid-Callable path of :106 is `|_| false`).
#[allow(clippy::too_many_arguments)]
pub fn best_spot(
    section: &Rect,
    objectives: &[(f64, f64)],
    occupied: &[Occupied],
    radius: f64,
    blocked: &dyn Fn((f64, f64)) -> bool,
    step: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    forward_y: f64,
) -> (f64, f64) {
    let (mut best, mut best_score) = ((f64::INFINITY, f64::INFINITY), f64::INFINITY);
    each_spot(section, occupied, radius, blocked, step, footprint, base_r, &mut |p| {
        let mut score = nearest_objective_distance(p, objectives, section);
        if forward_y != f64::INFINITY {
            score += FORWARD_EDGE_W * (p.1 - forward_y).abs();
        }
        if score < best_score {
            best_score = score;
            best = p;
        }
    });
    best
}

/// Every free spot of `section` in [`best_spot`]'s scan order.
#[allow(clippy::too_many_arguments)]
fn each_spot(
    section: &Rect, occupied: &[Occupied], radius: f64, blocked: &dyn Fn((f64, f64)) -> bool, step: f64,
    footprint: &[(f64, f64)], base_r: f64, visit: &mut dyn FnMut((f64, f64)),
) {
    let (mx, my) = footprint_margins(radius, footprint, base_r);
    let (mx, my) = (mx as f32 as f64, my as f32 as f64);
    let end = section.end();
    let mut y = section.pos.1 + my;
    while y <= end.1 - my + SCAN_EPS {
        let mut x = section.pos.0 + mx;
        while x <= end.0 - mx + SCAN_EPS {
            let p = (x as f32 as f64, y as f32 as f64);
            if spot_free(p, radius, occupied) && !blocked(p) {
                visit(p);
            }
            x += step;
        }
        y += step;
    }
}

/// How many of a late move's best spots the judge is asked before the block stays where it is.
const LATE_MOVE_TRIES: usize = 256;

/// The first of `spots` `(score, spot)`, lowest score first (ties keep the scan's order), that `stands`.
fn first_standing(mut spots: Vec<(f64, (f64, f64))>, stands: &dyn Fn((f64, f64)) -> bool) -> Option<(f64, f64)> {
    spots.sort_by(|a, b| a.0.total_cmp(&b.0));
    spots.into_iter().take(LATE_MOVE_TRIES).map(|s| s.1).find(|&p| stands(p))
}

/// A unit's bases at `models` as the finish judges them: a block's are squares in the yaw it deploys with, which is not
/// its facing before that move.
fn judged_at(spec: &UnitSpec, models: &[(f64, f64)], rules_epoch: u32) -> Vec<JudgedBase> {
    let blocks = if spec.block.is_some() { vec![0; models.len()] } else { Vec::new() };
    settle_shape_geoms_blocks(spec, rules_epoch, &blocks)
        .iter()
        .zip(models)
        .map(|(g, m)| g.settle_shape([m.0 as f32, m.1 as f32]).as_judged())
        .map(|b| JudgedBase { yaw: spec.block.as_ref().map_or(b.yaw, |k| k.yaw as f32), ..b })
        .collect()
}

/// A move after the deployment sets a unit down only where the finish would let it stand: every base of it (`models`, its
/// joined Hero's too) on the table, off walls and forbidden ground and on no base of `others` (`impossible_rest_on`), and wholly
/// on its `ground` rectangle and wholly in the drawn `zones` (`base_in_zones`; neither for a move that may leave them).
#[allow(clippy::too_many_arguments)]
fn unit_may_stand(spec: &UnitSpec, models: &[(f64, f64)], others: &[JudgedBase], board: &Terrain, ground: Option<Rect>, zones: &[Zone], rules_epoch: u32) -> bool {
    let mut all = judged_at(spec, models, rules_epoch);
    let n = all.len();
    all.extend_from_slice(others);
    let ids: Vec<i64> = (0..all.len()).map(|i| if i < n { 0 } else { -1 }).collect();
    let t = SETTLE_EDGE_TOL_M;
    let on_ground = |c: &JudgedBase| ground.is_none_or(|g| {
        c.pos.0 >= g.pos.0 - t && c.pos.0 <= g.end().0 + t && c.pos.1 >= g.pos.1 - t && c.pos.1 <= g.end().1 + t
    });
    all[..n].iter().all(|b| b.outline().iter().all(on_ground))
        && (zones.is_empty() || all[..n].iter().all(|b| base_in_zones(zones, b.pos, (b.semi_x, b.semi_z), f64::from(b.yaw))))
        && impossible_rest_on(&all, &ids, board, board.walls_world_tiered_m(), n, 1).is_empty()
}

// ---- the veto, the push, the ladder (NML-1152 step 5b). Wall geometry runs in
// WORLD METRES — the shape `main.gd:2316`'s walls_provider hands the planner
// (`get_wall_segments_world()`, Vector2 = f32) — and its SCALAR arithmetic is
// f64 on widened f32 components (GDScript floats are doubles; only Vector2 ops
// are real_t — the deployment.rs:303-313 precedent).

/// One wall segment, world metres, f32 at the Vector2 boundary.
pub type WallSeg = [[f32; 2]; 2];

/// `MovementPlanner._orient` (movement_planner.gd:91-93): signed area ×2 of
/// triangle abc — >0 left turn, <0 right turn, ~0 collinear; f64 products of
/// widened f32 components.
fn orient(a: [f32; 2], b: [f32; 2], c: [f32; 2]) -> f64 {
    let (ax, ay, bx, by, cx, cy) =
        (a[0] as f64, a[1] as f64, b[0] as f64, b[1] as f64, c[0] as f64, c[1] as f64);
    (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
}

/// `MovementPlanner._on_segment` (:96-99): collinear point in the bbox + EPS.
fn on_segment(a: [f32; 2], b: [f32; 2], p: [f32; 2]) -> bool {
    let (ax, bx, px) = (a[0] as f64, b[0] as f64, p[0] as f64);
    let (ay, by, py) = (a[1] as f64, b[1] as f64, p[1] as f64);
    px >= ax.min(bx) - SCAN_EPS
        && px <= ax.max(bx) + SCAN_EPS
        && py >= ay.min(by) - SCAN_EPS
        && py <= ay.max(by) + SCAN_EPS
}

/// `MovementPlanner.segments_cross` (movement_planner.gd:104-133): touching
/// counts as crossing (a path grazing a wall end is blocked — the safe side).
fn segments_cross(p1: [f32; 2], p2: [f32; 2], p3: [f32; 2], p4: [f32; 2]) -> bool {
    let (d1, d2, d3, d4) =
        (orient(p3, p4, p1), orient(p3, p4, p2), orient(p1, p2, p3), orient(p1, p2, p4));
    if ((d1 > 0.0 && d2 < 0.0) || (d1 < 0.0 && d2 > 0.0))
        && ((d3 > 0.0 && d4 < 0.0) || (d3 < 0.0 && d4 > 0.0))
    {
        return true;
    }
    (d1.abs() <= SCAN_EPS && on_segment(p3, p4, p1))
        || (d2.abs() <= SCAN_EPS && on_segment(p3, p4, p2))
        || (d3.abs() <= SCAN_EPS && on_segment(p1, p2, p3))
        || (d4.abs() <= SCAN_EPS && on_segment(p1, p2, p4))
}

/// `MovementPlanner.path_crosses_wall` (movement_planner.gd:141-145).
fn path_crosses_wall(a: (f64, f64), b: (f64, f64), walls: &[WallSeg]) -> bool {
    let (af, bf) = ([a.0 as f32, a.1 as f32], [b.0 as f32, b.1 as f32]);
    walls.iter().any(|w| segments_cross(af, bf, w[0], w[1]))
}

/// `SoloController._deploy_footprint_bisected` (solo_controller.gd:9584-9598):
/// a formation grid a wall cuts in half is vetoed — any model-to-model link
/// within one grid pitch + slack (f64) that crosses a wall. `a`/`b` are
/// Vector2 adds (f32), the distance gate f32-vs-f64 exactly like `spot_free`.
pub fn footprint_bisected(
    spot: (f64, f64),
    footprint: &[(f64, f64)],
    base_r: f64,
    walls: &[WallSeg],
) -> bool {
    if walls.is_empty() || footprint.len() <= 1 {
        return false;
    }
    let link_max = base_r * 3.0 + 0.03;
    for i in 0..footprint.len() {
        for j in i + 1..footprint.len() {
            let a = v2_add(spot, footprint[i]);
            let b = v2_add(spot, footprint[j]);
            if v2_dist(a, b) > link_max {
                continue;
            }
            if path_crosses_wall(a, b, walls) {
                return true;
            }
        }
    }
    false
}

/// `DEPLOY_EXIT_REACH_M` (solo_controller.gd, PR #1032): one 12" move — the
/// ray a base must be able to slide along to leave its spot.
const DEPLOY_EXIT_REACH_M: f64 = 0.3048;

/// `DEPLOY_EXIT_DIRS`: the 16 exit rays the table sweeps.
const DEPLOY_EXIT_DIRS: usize = 16;

/// `DEPLOY_EXIT_CLEARANCE_PAD_M`: below the 2 cm deploy wall margin — the
/// base starts clear.
const DEPLOY_EXIT_CLEARANCE_PAD_M: f64 = 0.005;

/// `SoloController._deploy_footprint_boxed` (solo_controller.gd, PR #1032):
/// the deploy exit veto — no straight 12" ray out of the base's clearance is
/// free of the rest walls, so the spot is boxed: mark it occupied and
/// re-search. Precision mirrors the table's f32 Vector2 ops: `p`/`p + ray`
/// are Vector2 adds (f32, via `v2_add`), the ray's `cos/sin` of
/// `TAU * k / 16` in f64 (GDScript floats) narrowed to f32 by the Vector2
/// ctor, the 0.3048 scalar narrowed to f32 by `Vector2 * float`; the
/// clearance stays f64 (a GDScript float), widened components only.
pub fn footprint_boxed(
    spot: (f64, f64),
    footprint: &[(f64, f64)],
    base_r: f64,
    walls: &[WallSeg],
) -> bool {
    if walls.is_empty() {
        return false;
    }
    let clearance = base_r + DEPLOY_EXIT_CLEARANCE_PAD_M;
    let zero = [(0.0_f64, 0.0_f64)];
    let offsets: &[(f64, f64)] = if footprint.is_empty() { &zero } else { footprint };
    for k in 0..DEPLOY_EXIT_DIRS {
        let ang = std::f64::consts::TAU * k as f64 / DEPLOY_EXIT_DIRS as f64;
        let ray = (
            ((ang.cos() as f32) * (DEPLOY_EXIT_REACH_M as f32)) as f64,
            ((ang.sin() as f32) * (DEPLOY_EXIT_REACH_M as f32)) as f64,
        );
        let mut clear = true;
        for off in offsets {
            let p = v2_add(spot, *off);
            let end = v2_add(p, ray);
            let (pf, cf) = ([p.0 as f32, p.1 as f32], [end.0 as f32, end.1 as f32]);
            for w in walls {
                if crate::mv::cost::wall_blocks(pf, cf, w[0], w[1], clearance) {
                    clear = false;
                    break;
                }
            }
            if !clear {
                break;
            }
        }
        if clear {
            return false;
        }
    }
    true
}

/// `SoloController._deploy_spot_clear` (solo_controller.gd:9640-9652): the
/// vanguard candidate's legality — occupied rings, per-MODEL-CENTRE terrain
/// (no base edges: the table's own law) and no wall bisect.
#[allow(clippy::too_many_arguments)]
fn deploy_spot_clear(
    spot: (f64, f64),
    occupied: &[Occupied],
    blocked: &dyn Fn((f64, f64)) -> bool,
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    walls: &[WallSeg],
) -> bool {
    if occupied.iter().any(|o| v2_dist(spot, o.pos) < radius + o.radius) {
        return false;
    }
    let (sx, sy) = (spot.0 as f32, spot.1 as f32);
    if footprint
        .iter()
        .any(|off| blocked(((sx + off.0 as f32) as f64, (sy + off.1 as f32) as f64)))
    {
        return false;
    }
    !footprint_bisected(spot, footprint, base_r, walls)
}

/// `SoloController._vanguard_push` (solo_controller.gd:9620-9635): toward the
/// table centre at 100/75/50/25 % of the 9" placement (`push_m` — the
/// registry's place_in, 9.0 in the corpus), first legal candidate wins; the
/// pushed spot MAY leave the zone. Vector2·scalar narrows the scalar to f32.
/// THE EPOCH-15 LEG (`EPOCH_16_FREE_PLACEMENT`): every corpus recorded before
/// the free-placement fix replays through this directional push, byte-exactly
/// as recorded.
#[allow(clippy::too_many_arguments)]
pub fn vanguard_push(
    spot: (f64, f64),
    zone: &Rect,
    occupied: &[Occupied],
    blocked: &dyn Fn((f64, f64)) -> bool,
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    walls: &[WallSeg],
    push_m: f64,
) -> (f64, f64) {
    let c = zone.centre();
    let (mut fx, mut fy) = (0.0f32 - c.0 as f32, 0.0f32 - c.1 as f32);
    let len = (fx * fx + fy * fy).sqrt();
    if (len as f64) < 0.001 {
        return spot;
    }
    fx /= len;
    fy /= len;
    for frac in [1.0f64, 0.75, 0.5, 0.25] {
        let s = (push_m * frac) as f32;
        let cand = v2_add(spot, ((fx * s) as f64, (fy * s) as f64));
        if deploy_spot_clear(cand, occupied, blocked, radius, footprint, base_r, walls) {
            return cand;
        }
    }
    spot
}

/// The epoch-16 Vanguard FREE placement (`EPOCH_16_FREE_PLACEMENT`,
/// GF Battle Brothers v3.6.1, Vanguard — the sweeps A/C fix): the rule's
/// "may be placed anywhere fully within 9\" of its position" as a free choice,
/// not the directional push. THE SCAN LAW (the table mirrors it line-for-line,
/// every float boundary included, or recorded games diverge): 0.025 m
/// candidates (`DEPLOY_SPOT_STEP_M`) over the disc's bounding box — built with
/// the scalar ctor so the f64 arithmetic narrows at the same `Rect2` ctor the
/// table's `Rect2(...)` hits; `x` restarting per row from the same expression,
/// repeated `+= step` in f64, `<= end + SCAN_EPS` bounds, candidates narrowed
/// like the `Vector2` ctor, y-outer/x-inner — `best_spot`'s own scan law
/// (:645-688). Admissible = the base fits the radius (`v2_dist + base_r <=
/// push_m + SCAN_EPS` — "fully within" honest), the centre stays on the table
/// (the repo's movement-bound law, `VANGUARD_BOUNDS_MARGIN_M`) and
/// `deploy_spot_clear` passes. The CURRENT spot is seeded FIRST with its own
/// score; a candidate wins on a STRICT `<` of `nearest_objective_distance`
/// (first minimum in scan order) — so the unit only moves when a legal spot is
/// strictly closer to the nearest objective, and core and table pick the same
/// spot from the same state.
#[allow(clippy::too_many_arguments)]
pub fn vanguard_free_place(
    spot: (f64, f64),
    occupied: &[Occupied],
    objectives: &[(f64, f64)],
    blocked: &dyn Fn((f64, f64)) -> bool,
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    walls: &[WallSeg],
    push_m: f64,
    board: &Terrain,
) -> (f64, f64) {
    let bounds = vanguard_bounds(spot, push_m);
    let mut best = spot;
    let mut best_score = nearest_objective_distance(spot, objectives, &bounds);
    each_vanguard_spot(spot, occupied, blocked, radius, footprint, base_r, walls, push_m, board, &mut |p| {
        let score = nearest_objective_distance(p, objectives, &bounds);
        if score < best_score {
            best_score = score;
            best = p;
        }
    });
    best
}

fn vanguard_bounds(spot: (f64, f64), push_m: f64) -> Rect {
    Rect::new(spot.0 - push_m, spot.1 - push_m, 2.0 * push_m, 2.0 * push_m)
}

/// Every clear spot of [`vanguard_free_place`] in its scan order.
#[allow(clippy::too_many_arguments)]
fn each_vanguard_spot(
    spot: (f64, f64), occupied: &[Occupied], blocked: &dyn Fn((f64, f64)) -> bool, radius: f64, footprint: &[(f64, f64)],
    base_r: f64, walls: &[WallSeg], push_m: f64, board: &Terrain, visit: &mut dyn FnMut((f64, f64)),
) {
    let (in2m, board_in) = (board.in2m(), board.board_in());
    let (hx, hy) = (
        board_in[0] * in2m * 0.5 - VANGUARD_BOUNDS_MARGIN_M,
        board_in[1] * in2m * 0.5 - VANGUARD_BOUNDS_MARGIN_M,
    );
    let bounds = vanguard_bounds(spot, push_m);
    let end = bounds.end();
    let mut y = bounds.pos.1;
    while y <= end.1 + SCAN_EPS {
        let mut x = bounds.pos.0;
        while x <= end.0 + SCAN_EPS {
            let p = (x as f32 as f64, y as f32 as f64);
            if p.0 >= -hx
                && p.0 <= hx
                && p.1 >= -hy
                && p.1 <= hy
                && v2_dist(p, spot) + base_r <= push_m + SCAN_EPS
                && deploy_spot_clear(p, occupied, blocked, radius, footprint, base_r, walls)
            {
                visit(p);
            }
            x += DEPLOY_SPOT_STEP_M;
        }
        y += DEPLOY_SPOT_STEP_M;
    }
}

/// `LARGE_BASE_RADIUS_IN` (solo_controller.gd "Big-base maneuvering"): a base
/// whose bounding radius reaches this counts as LARGE — the DEPLOYLARGE respot
/// trigger. A planning convention, not a rule value.
pub const LARGE_BASE_RADIUS_IN: f64 = 1.5;
/// `LARGE_ZONE_SPOT_BEHIND_M` (solo_controller.gd, 6"): the section spot must
/// lag the forward edge by more than this before ONE whole-zone re-search may
/// take a nearer forward spot (DEPLOYLARGE).
pub const LARGE_ZONE_SPOT_BEHIND_M: f64 = 0.1524;

/// How the ladder landed: the spot, which rung produced it (0 = section scan,
/// 1 = whole-zone fallback, 2 = crowded/occupied-cleared, 3 = least_blocked —
/// the table's own `spot_why` ladder), how many wall-bisect marks were
/// appended (they persist in `occupied`, solo_controller.gd:9128), and whether
/// the Vanguard push moved the unit (the dump's `vanguard_pushed`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PlaceOutcome {
    pub spot: (f64, f64),
    pub rung: u8,
    pub bisect_marks: u8,
    pub pushed: bool,
    /// The pre-push spot (== `spot` when the push did not move the unit) —
    /// the table's `chosen` distance source, `spot.distance_to(v_spot)`
    /// (solo_controller.gd:9162).
    pub pushed_from: (f64, f64),
    /// DEPLOYLARGE (solo_controller.gd `_deploy_place_id`, `spot_why` echo):
    /// the whole-zone forward respot fired over the section spot. Not
    /// serialized — a planning-diagnostic flag.
    pub zone_forward_respotted: bool,
    /// A block's Vanguard move had spots worth taking and the judge passed none of them: it stays.
    pub stayed: bool,
}

/// `SoloController._deploy_place_id` (solo_controller.gd:9086-9170) for the
/// MAIN queue (the scout's 12" band is slice 6): objective-near scan in the
/// unit's section, then the LADDER in the table's exact order — wall-bisect
/// veto (≤4, marks at 0.6·radius PERSIST in `occupied`, :9128) → whole-zone
/// (:9132) → crowded, occupied CLEARED (:9138) → least_blocked at 0.05
/// (:9144) — then the Vanguard push and this spot joins `occupied` at full
/// radius (:9170).
#[allow(clippy::too_many_arguments)]
pub fn deploy_place_id(
    zone: &Rect,
    sec: &Rect,
    forward_y: f64,
    objectives: &[(f64, f64)],
    occupied: &mut Vec<Occupied>,
    board: &Terrain,
    walls: &[WallSeg],
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    flying: bool,
    vanguard: bool,
    push_m: f64,
    rules_epoch: u32,
) -> PlaceOutcome {
    deploy_place_id_in(
        zone, sec, forward_y, objectives, occupied, board, walls, radius, footprint, base_r, flying,
        vanguard, push_m, rules_epoch, None,
    )
}

/// D5 (`_deploy_place_id` M2b composite): `zones` = a catalog zone shape the rect `zone` only
/// bounds; outside it counts as BLOCKED ground for every spot search (the table's `ztest`), while
/// the Vanguard move measures terrain only. `None` = `deploy_place_id`, byte-identical.
#[allow(clippy::too_many_arguments)]
pub fn deploy_place_id_in(
    zone: &Rect,
    sec: &Rect,
    forward_y: f64,
    objectives: &[(f64, f64)],
    occupied: &mut Vec<Occupied>,
    board: &Terrain,
    walls: &[WallSeg],
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    flying: bool,
    vanguard: bool,
    push_m: f64,
    rules_epoch: u32,
    zones: Option<&[Zone]>,
) -> PlaceOutcome {
    deploy_place_id_gated(
        zone, sec, forward_y, objectives, occupied, board, walls, radius, footprint, base_r, flying,
        vanguard, push_m, rules_epoch, zones, None, &[],
    )
}

/// D6b: `deploy_place_id_in` plus the distance `gates` over the enemy's placed `enemy` bases
/// (`Occupied` = base centre + radius). `None` = `deploy_place_id_in`, byte-identical.
#[allow(clippy::too_many_arguments)]
pub fn deploy_place_id_gated(
    zone: &Rect,
    sec: &Rect,
    forward_y: f64,
    objectives: &[(f64, f64)],
    occupied: &mut Vec<Occupied>,
    board: &Terrain,
    walls: &[WallSeg],
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    flying: bool,
    vanguard: bool,
    push_m: f64,
    rules_epoch: u32,
    zones: Option<&[Zone]>,
    gates: Option<&Gates>,
    enemy: &[Occupied],
) -> PlaceOutcome {
    deploy_place_id_reach(zone, sec, forward_y, objectives, occupied, board, walls, radius, footprint, base_r, flying,
        vanguard, push_m, rules_epoch, zones, gates, enemy, &[])
}

/// `deploy_place_id_gated` with the friend reach measured on real bases: with `friend_bases` (the side's placed model
/// bases) a spot is near a friend only when one of the unit's own footprint bases stands within the reach of one of
/// them, base edge to base edge (the gate a human placement is judged by, `gate_break`). Empty = the footprint-disc
/// reach of `deploy_place_id_gated`, byte-identical.
#[allow(clippy::too_many_arguments)]
pub fn deploy_place_id_reach(
    zone: &Rect,
    sec: &Rect,
    forward_y: f64,
    objectives: &[(f64, f64)],
    occupied: &mut Vec<Occupied>,
    board: &Terrain,
    walls: &[WallSeg],
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    flying: bool,
    vanguard: bool,
    push_m: f64,
    rules_epoch: u32,
    zones: Option<&[Zone]>,
    gates: Option<&Gates>,
    enemy: &[Occupied],
    friend_bases: &[Occupied],
) -> PlaceOutcome {
    deploy_place_id_placed(zone, sec, forward_y, objectives, occupied, board, walls, radius, footprint, base_r, flying,
        vanguard, push_m, rules_epoch, zones, gates, enemy, friend_bases, &[], None, None)
}

/// Does a square base of half extents `half` at `m` lie wholly in the union of the drawn zones? It does when its corners
/// do and no border of the union runs through it. A disc is convex, so four corners in one settle it; otherwise the
/// polygons answer alone: a disc takes a base only whole. Asked a micrometre inside, where a rounded position of a flush
/// base cannot turn it; a gap between two borders that is narrower still is not seen. `yaw` is the base's turn.
pub(crate) fn base_in_zones(zones: &[Zone], m: (f64, f64), (hw, hd): (f64, f64), yaw: f64) -> bool {
    const IN: f64 = 1e-6;
    let (cw, cd) = (hw - IN, hd - IN);
    let corners = [(-cw, -cd), (cw, -cd), (-cw, cd), (cw, cd)];
    // the base's own frame, where it is a straight rectangle at the origin: polygon points go in, asked points come out
    let (sin, cos) = yaw.sin_cos();
    let local = |x: f64, z: f64| ((x - m.0) * cos - (z - m.1) * sin, (x - m.0) * sin + (z - m.1) * cos);
    let in_one = |z: &Zone, q: (f64, f64)| zones_contain(std::slice::from_ref(z), (m.0 + q.0 * cos + q.1 * sin, m.1 - q.0 * sin + q.1 * cos));
    if zones.iter().any(|z| matches!(z, Zone::Disc { .. }) && corners.iter().all(|&c| in_one(z, c))) { return true }
    let covered = |q: (f64, f64)| zones.iter().any(|z| matches!(z, Zone::Poly(_)) && in_one(z, q));
    // every polygon edge, in metres from the base's centre
    let edges = || zones.iter().filter_map(|z| if let Zone::Poly(p) = z { Some(p) } else { None }).flat_map(|p| {
        (0..p.len()).map(move |i| [p[i], p[(i + 1) % p.len()]].map(|v| local(v[0] as f64 * crate::IN2M, v[1] as f64 * crate::IN2M)))
    });
    let cross = |a: (f64, f64), b: (f64, f64)| a.0 * b.1 - a.1 * b.0;
    corners.iter().all(|&c| covered(c)) && !edges().any(|[a, b]| {
        // the part of this edge inside the base, cut where another edge crosses or runs along it
        let d = (b.0 - a.0, b.1 - a.1);
        let len = d.0.hypot(d.1);
        let (mut t0, mut t1) = (0.0f64, 1.0f64);
        for (p, q) in [(-d.0, a.0 + cw), (d.0, cw - a.0), (-d.1, a.1 + cd), (d.1, cd - a.1)] {
            if p < 0.0 { t0 = t0.max(q / p) } else if p > 0.0 { t1 = t1.min(q / p) } else if q <= 0.0 { return false }
        }
        if len <= 0.0 || t1 <= t0 { return false }
        let mut cuts = vec![t0, t1];
        for [c, e] in edges() {
            let (f, ac) = ((e.0 - c.0, e.1 - c.1), (c.0 - a.0, c.1 - a.1));
            let at = |v: (f64, f64)| ((v.0 - a.0) * d.0 + (v.1 - a.1) * d.1) / (len * len);
            let turn = cross(d, f);
            if turn != 0.0 && (-1e-9..=1.0 + 1e-9).contains(&(cross(ac, d) / turn)) {
                cuts.push(cross(ac, f) / turn);
            } else if turn == 0.0 && cross(ac, d) == 0.0 {
                cuts.extend([at(c), at(e)]);
            }
        }
        cuts.retain(|t| (t0..=t1).contains(t));
        cuts.sort_by(f64::total_cmp);
        // a piece is a border of the union when one side of its middle lies in no zone; a piece of no length is none
        cuts.windows(2).filter(|w| (w[1] - w[0]) * len > 1e-9).any(|w| {
            let t = (w[0] + w[1]) / 2.0;
            let (mid, side) = ((a.0 + d.0 * t, a.1 + d.1 * t), (-d.1 / len * IN, d.0 / len * IN));
            !covered((mid.0 + side.0, mid.1 + side.1)) || !covered((mid.0 - side.0, mid.1 - side.1))
        })
    })
}

/// Does a square base of half extents `half` at `m` lie wholly in the zone, on ground it may stand on and through no
/// wall? The ground's part of the deployment's judge (`impossible_rest_on`), with the dangerous ground the search avoids.
fn base_fits(board: &Terrain, walls: &[WallSeg], m: (f64, f64), (hw, hd): (f64, f64), zone: &Rect, zones: Option<&[Zone]>, flying: bool) -> bool {
    let end = zone.end();
    let corners = [(-hw, -hd), (hw, -hd), (-hw, hd), (hw, hd)].map(|(x, z)| (m.0 + x, m.1 + z));
    let inside = corners.iter().all(|&c| c.0 >= zone.pos.0 - 1e-6 && c.0 <= end.0 + 1e-6 && c.1 >= zone.pos.1 - 1e-6
        && c.1 <= end.1 + 1e-6);
    let rect = crate::terrain::Obb { c: [m.0, m.1], he: [hw + 0.002, hd + 0.002], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    let wall = |&[a, b]: &WallSeg| crate::regiment_terrain::crosses_rect(&rect, [a[0] as f64, a[1] as f64], [b[0] as f64, b[1] as f64]);
    inside && !walls.iter().any(wall) && !crate::regiment_terrain::any_point(&rect, |q| cell_blocked(board, (q[0], q[1]), flying) || prop_blocked(board, (q[0], q[1])))
        // the placement's half extents already lie along the table, so it asks them unturned
        && zones.is_none_or(|z| base_in_zones(z, m, (hw, hd), 0.0))
}

/// `deploy_place_id_reach` that knows the side's PLACED model bases (`placed`, `[x, z, base radius]`). From
/// `EPOCH_123_PLACE_NO_STACK`, when neither the section nor the whole zone has a spot clear of the placed units'
/// footprint discs, the search goes on against the real bases instead of dropping every placed unit (the old rung 2,
/// which put every such unit on the same objective-near spot, stacked); with no spot clear of every base either, the
/// unit takes the zone spot whose bases overlap the fewest placed bases (rung 3, logged by the caller). Below the
/// epoch, and with `placed` empty and no block, byte-identical to `deploy_place_id_reach`.
///
/// `block_half` names a Regiments block (`BlockSpec::half`): no base of it may end over the table's edge (the Vanguard
/// move is not held to the zone), and against the placed bases it is judged as the rectangles it is, 1" apart, not as
/// the circles that fill a zone long before its ground is full.
#[allow(clippy::too_many_arguments)]
pub fn deploy_place_id_placed(
    zone: &Rect,
    sec: &Rect,
    forward_y: f64,
    objectives: &[(f64, f64)],
    occupied: &mut Vec<Occupied>,
    board: &Terrain,
    walls: &[WallSeg],
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    flying: bool,
    vanguard: bool,
    push_m: f64,
    rules_epoch: u32,
    zones: Option<&[Zone]>,
    gates: Option<&Gates>,
    enemy: &[Occupied],
    friend_bases: &[Occupied],
    placed: &[Occupied],
    block_half: Option<(f64, f64)>,
    stands: Option<&dyn Fn((f64, f64)) -> bool>,
) -> PlaceOutcome {
    let [bw, bd] = board.board_in().map(|v| v * board.in2m() / 2.0 + 1e-6);
    // asked of the spot and of every footprint point moved onto it, so a block's every base stays on a table with edges
    let over_edge = |p: (f64, f64)| bw > 1e-3 && block_half.is_some_and(|(hw, hd)| p.0.abs() + hw > bw || p.1.abs() + hd > bd);
    let terrain_only =
        |p: (f64, f64)| over_edge(p) || spot_blocked(board, p, flying, radius, footprint, base_r);
    // discs the search may not enter: gate + radius around every enemy base, the marker gate around
    // each marker (constant for this placement; the retry marks live in `occupied`)
    let mut gate_occ: Vec<Occupied> = Vec::new();
    if let Some(g) = gates {
        if g.min_from_enemy_m > 0.0 {
            gate_occ.extend(enemy.iter().map(|e| Occupied { pos: e.pos, radius: g.min_from_enemy_m + e.radius }));
        }
        if g.min_from_marker_m > 0.0 {
            gate_occ.extend(objectives.iter().map(|&pos| Occupied { pos, radius: g.min_from_marker_m }));
        }
    }
    let friends: Vec<Occupied> = match gates {
        Some(g) if g.max_from_friend_m > 0.0 => occupied.clone(),
        _ => Vec::new(),
    };
    let reach = gates.map_or(0.0, |g| g.max_from_friend_m);
    let with_gates = |o: &[Occupied]| -> Vec<Occupied> {
        let mut v = o.to_vec();
        v.extend(gate_occ.iter().copied());
        v
    };
    // wholly within the zone: EVERY footprint base counts, not just the unit's centre - and from step 8b's epoch each
    // whole base, not its centre
    let outside = |z: &[Zone], p: (f64, f64)| match block_half {
        // a block's bases are the squares its deployment is judged by, so every scan asks them whole
        Some(half) => footprint.iter().any(|o| !base_in_zones(z, (p.0 + o.0, p.1 + o.1), half, 0.0)),
        None if footprint.is_empty() => !zone_admits_base(z, p, base_r, rules_epoch),
        None => footprint.iter().any(|o| !zone_admits_base(z, (p.0 + o.0, p.1 + o.1), base_r, rules_epoch)),
    };
    // the ground first: a zone is sampled only where the ground is free
    let zone_blocked = |p: (f64, f64)| terrain_only(p) || zones.is_some_and(|z| outside(z, p));
    // the friend reach: not near any friend placed so far = blocked (the side's first unit is free)
    let near_a_friend = |p: (f64, f64)| {
        if friends.is_empty() || reach <= 0.0 {
            return true;
        }
        let near = if friend_bases.is_empty() {
            friends.iter().any(|f| ((p.0 - f.pos.0).powi(2) + (p.1 - f.pos.1).powi(2)).sqrt() <= radius + f.radius + reach)
        } else {
            let own: Vec<(f64, f64)> = if footprint.is_empty() { vec![(0.0, 0.0)] } else { footprint.to_vec() };
            own.iter().any(|o| {
                friend_bases.iter().any(|f| {
                    ((p.0 + o.0 - f.pos.0).powi(2) + (p.1 + o.1 - f.pos.1).powi(2)).sqrt() - base_r - f.radius <= reach
                })
            })
        };
        near
    };
    let blocked = |p: (f64, f64)| !near_a_friend(p) || zone_blocked(p);
    let mut spot = best_spot(
        sec, objectives, &with_gates(occupied), radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, forward_y,
    );
    // DEPLOYLARGE (solo_controller.gd `_deploy_place_id`, the static switch
    // `large_zone_search`), gated from `EPOCH_64_DEPLOY_LARGE_RESPOT` so every
    // earlier corpus re-deploys as it was recorded (#1048 shipped it ungated):
    // a LARGE base confined to its section may sit far behind the zone's
    // forward edge while a neighbour section still holds a legal forward spot
    // — ONE whole-zone re-search takes the nearer spot, chosen BEFORE the
    // wall-bisect retry loop so the loop runs on the final spot either way.
    // Scouts replay this inertly: their section IS the (extended) zone, so the
    // re-search returns the same spot and the strict `<` never fires.
    let sec_behind = (spot.1 - forward_y).abs();
    let mut zone_forward_respotted = false;
    if rule_on(rules_epoch, EPOCH_64_DEPLOY_LARGE_RESPOT)
        && !spot.0.is_infinite()
        && forward_y != f64::INFINITY
        && base_r >= LARGE_BASE_RADIUS_IN * crate::IN2M
        && sec_behind > LARGE_ZONE_SPOT_BEHIND_M
    {
        let zone_spot = best_spot(
            zone, objectives, &with_gates(occupied), radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r,
            forward_y,
        );
        if !zone_spot.0.is_infinite() && (zone_spot.1 - forward_y).abs() < sec_behind {
            spot = zone_spot;
            zone_forward_respotted = true;
        }
    }
    let (mut rung, mut marks, mut pushed) = (0u8, 0u8, false);
    let mut pushed_from = spot;
    let mut stayed = false;
    for _ in 0..4 {
        // Two vetoes share one retry (solo_controller.gd `_deploy_place_id`): a wall
        // bisecting the formation, or walls boxing the base in (PR #1032 exit test).
        if spot.0.is_infinite()
            || !(footprint_bisected(spot, footprint, base_r, walls)
                || footprint_boxed(spot, footprint, base_r, walls))
        {
            break;
        }
        occupied.push(Occupied { pos: spot, radius: radius * 0.6 });
        marks += 1;
        spot = best_spot(
            sec, objectives, &with_gates(occupied), radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, forward_y,
        );
    }
    if spot.0.is_infinite() {
        rung = 1;
        spot = best_spot(
            zone, objectives, &with_gates(occupied), radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, forward_y,
        );
    }
    // a block's last scans start flush: the first row and column stand its own half extent of each axis inside the zone
    let flush = block_half.map(|(hw, hd)| {
        let (x, y) = footprint.iter().fold((0.0f64, 0.0f64), |m, o| (m.0.max(o.0.abs()), m.1.max(o.1.abs())));
        [(x + hw, y + hd)]
    });
    let stacks = rule_on(rules_epoch, EPOCH_123_PLACE_NO_STACK) && !placed.is_empty();
    if spot.0.is_infinite() && (stacks || block_half.is_some()) {
        let own: Vec<(f64, f64)> = if footprint.is_empty() { vec![(0.0, 0.0)] } else { footprint.to_vec() };
        let touches = |m: (f64, f64), b: &Occupied| match block_half {
            None => v2_dist(m, b.pos) < base_r + b.radius + BASE_CLEAR_M,
            Some((hw, hd)) => {
                let gap = |d: f64, half: f64| (d.abs() - half - b.radius).max(0.0); // a placed base read as a square
                gap(m.0 - b.pos.0, hw).hypot(gap(m.1 - b.pos.1, hd)) < BLOCK_KEEP_OFF_M
            }
        };
        let clashes = |p: (f64, f64)| -> usize {
            own.iter().map(|o| placed.iter().filter(|b| touches((p.0 + o.0, p.1 + o.1), b)).count()).sum()
        };
        rung = 2;
        let clear = |p: (f64, f64)| blocked(p) || clashes(p) > 0;
        // as a footprint of no radius, the flush corner is exactly the margin the scans start at
        let (scan, scan_r) = flush.as_ref().map_or((footprint, base_r), |f| (&f[..], 0.0));
        spot = match block_half {
            None => best_spot(zone, objectives, &gate_occ, radius, &clear, DEPLOY_SPOT_STEP_M, footprint, base_r, forward_y),
            // a block is asked base by base, rectangle by rectangle, as its deployment is judged: the corner circles of
            // the scan above close ground a block fits on
            Some(half) => {
                let free = |p: (f64, f64)| near_a_friend(p) && footprint.iter().all(|o| {
                    let m = (p.0 + o.0, p.1 + o.1);
                    !over_edge(m) && base_fits(board, walls, m, half, zone, zones, flying) && !placed.iter().any(|b| touches(m, b))
                });
                best_spot(zone, objectives, &gate_occ, radius, &|p| !free(p), DEPLOY_SPOT_STEP_M, scan, scan_r, forward_y)
            }
        };
        if spot.0.is_infinite() {
            rung = 3;
            spot = least_overlap_spot(zone, objectives, radius, scan, scan_r, &blocked, &clashes);
        }
    }
    if spot.0.is_infinite() && rung < 2 {
        rung = 2;
        spot = best_spot(
            zone, objectives, &gate_occ, radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, forward_y,
        );
    }
    if spot.0.is_infinite() {
        rung = 3;
        spot = least_blocked_spot(zone, objectives, radius, &blocked, LEAST_BLOCKED_STEP_M, base_r, footprint);
    }
    if vanguard {
        pushed_from = spot;
        // EPOCH_16_FREE_PLACEMENT: the free choice from 16, the directional
        // push below — the frozen constant, never CURRENT_RULES_EPOCH (#928).
        // UX-14: from 73 the extended enemy discs keep the 9" Vanguard gap.
        let gap_occ: Vec<Occupied>;
        let occ_for_v: &[Occupied] = if rule_on(rules_epoch, EPOCH_73_V36) {
            gap_occ = occupied
                .iter()
                .copied()
                .chain(enemy.iter().map(|e| Occupied { pos: e.pos, radius: e.radius + VANGUARD_GAP_IN * 0.0254 }))
                .collect();
            &gap_occ
        } else {
            occupied.as_slice()
        };
        let v = if let Some(stands) = stands {
            let bounds = vanguard_bounds(spot, push_m);
            let near = |p| nearest_objective_distance(p, objectives, &bounds);
            let mut spots = Vec::new();
            each_vanguard_spot(spot, occ_for_v, &terrain_only, radius, footprint, base_r, walls, push_m, board, &mut |p| {
                if near(p) < near(spot) {
                    spots.push((near(p), p));
                }
            });
            let mut gainful = false;   // a better spot exists, free or not: then staying is worth a line
            each_vanguard_spot(spot, &[], &|_| false, radius, footprint, base_r, &[], push_m, board, &mut |p| gainful |= near(p) < near(spot));
            let found = first_standing(spots, stands);
            stayed = gainful && found.is_none();
            found.unwrap_or(spot)
        } else if rule_on(rules_epoch, EPOCH_16_FREE_PLACEMENT) {
            vanguard_free_place(
                spot, occ_for_v, objectives, &terrain_only, radius, footprint, base_r, walls, push_m,
                board,
            )
        } else {
            vanguard_push(spot, zone, occ_for_v, &terrain_only, radius, footprint, base_r, walls, push_m)
        };
        if v != spot {
            spot = v;
            pushed = true;
        }
    }
    occupied.push(Occupied { pos: spot, radius });
    PlaceOutcome { spot, rung, bisect_marks: marks, pushed, pushed_from, zone_forward_respotted, stayed }
}

/// `blocked_count`: blocked SAMPLE
/// count over the exact multiset `spot_blocked` early-returns on — "0 here" ==
/// "clear there". Neither branch skips the zero edge, so the centre
/// counts too. `(p + off) + e` stays left-associated f32.
fn blocked_count(
    p: (f64, f64),
    blocked: &dyn Fn((f64, f64)) -> bool,
    base_r: f64,
    footprint: &[(f64, f64)],
) -> i64 {
    let edges = disc_sample_offsets(base_r);
    let (px, py) = (p.0 as f32, p.1 as f32);
    let mut n = 0i64;
    if !footprint.is_empty() {
        for off in footprint {
            let m = [px + off.0 as f32, py + off.1 as f32];
            for e in &edges {
                if blocked(((m[0] + e[0]) as f64, (m[1] + e[1]) as f64)) {
                    n += 1;
                }
            }
        }
        return n;
    }
    for e in &edges {
        if blocked(((px + e[0]) as f64, (py + e[1]) as f64)) {
            n += 1;
        }
    }
    n
}

/// The clearance between two placed bases the no-stack search keeps (1 mm: bases may touch, not overlap).
pub const BASE_CLEAR_M: f64 = 0.001;

/// The trace line of a unit that found no spot clear of the placed units (`EPOCH_123_PLACE_NO_STACK` rung 3).
pub const NO_ROOM_RULE_TEXT: &str = "Deployment: units deploy wholly within the deployment zone - no free spot is left, so the unit takes the spot that overlaps the fewest placed models";

/// `EPOCH_123_PLACE_NO_STACK` rung 3: the zone has no spot clear of every placed base. The book has no rule for an
/// army that does not fit its zone (GF/AoF 3.6.0: units deploy wholly within the deployment zone), so the unit takes
/// the terrain-legal zone spot whose bases overlap the FEWEST placed bases, tie toward the nearest objective (first
/// in scan order); with no terrain-legal spot at all, the fewest overlaps anywhere in the zone. Never the old stack on
/// one spot. `None` objective list = the zone centre wins ties.
fn least_overlap_spot(
    zone: &Rect,
    objectives: &[(f64, f64)],
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    blocked: &dyn Fn((f64, f64)) -> bool,
    clashes: &dyn Fn((f64, f64)) -> usize,
) -> (f64, f64) {
    let (mx, my) = footprint_margins(radius, footprint, base_r);
    let end = zone.end();
    let near = |p: (f64, f64)| objectives.iter().map(|o| v2_dist(p, *o)).fold(f64::INFINITY, f64::min);
    let mut best = zone.centre();
    let mut best_key = (true, usize::MAX, f64::INFINITY);
    let mut y = zone.pos.1 + my;
    while y <= end.1 - my + SCAN_EPS {
        let mut x = zone.pos.0 + mx;
        while x <= end.0 - mx + SCAN_EPS {
            let p = (x, y);
            let key = (blocked(p), clashes(p), near(p));
            if key < best_key {
                best_key = key;
                best = p;
            }
            x += DEPLOY_SPOT_STEP_M;
        }
        y += DEPLOY_SPOT_STEP_M;
    }
    best
}

/// `AiDeployment.least_blocked_spot` (ai_deployment.gd:125-144): fewest blocked
/// samples, tie toward the nearest objective. THE DEGENERATE INITIAL VALUE is
/// law: `best` starts at the zone centre, and a footprint whose margins cannot
/// fit the zone never reaches a candidate — the centre returns UNTESTED (the
/// fixture's 20 zone-centre landings pin it).
#[allow(clippy::too_many_arguments)]
pub fn least_blocked_spot(
    zone: &Rect,
    objectives: &[(f64, f64)],
    radius: f64,
    blocked: &dyn Fn((f64, f64)) -> bool,
    step: f64,
    base_r: f64,
    footprint: &[(f64, f64)],
) -> (f64, f64) {
    let mut best = zone.centre();
    let (mut best_blocked, mut best_score) = (f64::INFINITY, f64::INFINITY);
    let (mx, my) = footprint_margins(radius, footprint, base_r);
    let (mx, my) = (mx as f32 as f64, my as f32 as f64);
    let end = zone.end();
    let mut y = zone.pos.1 + my;
    while y <= end.1 - my + SCAN_EPS {
        let mut x = zone.pos.0 + mx;
        while x <= end.0 - mx + SCAN_EPS {
            let p = (x as f32 as f64, y as f32 as f64);
            let bc = blocked_count(p, blocked, base_r, footprint);
            let score = nearest_objective_distance(p, objectives, zone);
            if (bc as f64) < best_blocked || ((bc as f64) == best_blocked && score < best_score) {
                best_blocked = bc as f64;
                best_score = score;
                best = p;
            }
            x += step;
        }
        y += step;
    }
    best
}

// ---- the SIDE PIPELINE (NML-1152 step 6a). `deploy_begin` + the queue drain +
// `_place_unit_at`, replayed end-to-end: one fresh GodotRng per side seeded
// `seed_value` (solo_controller.gd:8944-8945) drawn IN ORDER — transport fill
// (:8957-8976) → split_into_groups (:8986) → assign_sections (:8987) →
// placement_order (:9038) — then each unit lands through the step-5 ladder and
// drops its models on the FIXED 0.04 m place grid (:10329-10346). The OCCUPIED
// set is the twin's OWN placements (:9044 `occupied: []`, appended per unit at
// :9170) — no longer the recorded spots; this is what makes the replay
// end-to-end. Two dispatched deferrals: the `deploy_finish` settle pass is step
// 6b, so `models` here are the PRE-settle grid (the fixture's `models` are the
// SETTLED node positions — the comparison classifies, it does not bit-assert);
// the scouts' 12" forward band is step 6b too — until then a scout searches
// its own section rect (the corpus carries 0 scouts either way). Latent gap,
// corpus-inert: filled cargo must leave the deploying roster before groups
// (:8981-8982) — the spec list is post-fill in production, all caps 0 here.

/// A deployed loose unit's models (`_place_unit_at`'s `checked` leg): from `EPOCH_113_ZONE_LAYOUT` they stand on the
/// footprint the placer tested (`footprint`, the spec's `deploy_footprint_offsets`), each offset a Vector2 (f32) added to
/// the spot and narrowed once more at the Vector3 ctor; below it - or when the footprint does not cover exactly the unit's
/// models - `place_unit_models`' fixed grid.
pub fn place_deployed_models(spot: (f64, f64), n: usize, footprint: &[(f64, f64)], rules_epoch: u32) -> Vec<(f64, f64)> {
    on_checked_footprint(spot, n, footprint, rule_on(rules_epoch, EPOCH_113_ZONE_LAYOUT), "Deployment")
}

/// An arriving unit's models (`_finish_reserve_arrival` -> `_place_unit_at`'s `checked` leg): from
/// `EPOCH_114_ARRIVAL_LAYOUT` they stand on the footprint the arrival spot was checked with; below it the fixed grid.
pub fn place_arrived_models(spot: (f64, f64), n: usize, footprint: &[(f64, f64)], rules_epoch: u32) -> Vec<(f64, f64)> {
    on_checked_footprint(spot, n, footprint, rule_on(rules_epoch, EPOCH_114_ARRIVAL_LAYOUT), "Arrival")
}

/// The checked footprint around `spot` when `on`; the fixed grid below its epoch, or - logged - when the footprint does
/// not cover exactly the unit's models (a joined hero's models ride along).
fn on_checked_footprint(spot: (f64, f64), n: usize, footprint: &[(f64, f64)], on: bool, what: &str) -> Vec<(f64, f64)> {
    if !on {
        return place_unit_models(spot, n);
    }
    if footprint.len() != n {
        crate::sim::trace_rule("placement", what, &format!("{n} models, footprint of {} - the fixed grid", footprint.len()));
        return place_unit_models(spot, n);
    }
    let at = |s: f64, o: f64| ((s as f32 as f64) + (o as f32 as f64)) as f32 as f64;
    footprint.iter().map(|o| (at(spot.0, o.0), at(spot.1, o.1))).collect()
}

/// `_place_unit_at`'s loose-formation branch (solo_controller.gd:10329-10346):
/// the unit's `n` models on the FIXED compact grid — `cols = min(n, 5)` ranks
/// of `DEPLOY_COLS`, model i at column `i % DEPLOY_COLS` / row
/// `i / DEPLOY_COLS`, centred on the spot. GDScript scalars are doubles, the
/// Vector3 ctor narrows once to f32 — the scalar expression runs f64 and
/// narrows at the ctor. (The regiment-tray branch above it never occurs in the
/// corpus — no regiments.)
pub fn place_unit_models(spot: (f64, f64), n: usize) -> Vec<(f64, f64)> {
    if n == 0 {
        return Vec::new();
    }
    let cols = n.min(DEPLOY_COLS) as f64;
    let rows = n.div_ceil(DEPLOY_COLS) as f64;
    (0..n)
        .map(|i| {
            let (col, row) = ((i % DEPLOY_COLS) as f64, (i / DEPLOY_COLS) as f64);
            (
                ((spot.0 as f32 as f64) + (col - (cols - 1.0) * 0.5) * DEPLOY_SPACING_M) as f32 as f64,
                ((spot.1 as f32 as f64) + (row - (rows - 1.0) * 0.5) * DEPLOY_SPACING_M) as f32 as f64,
            )
        })
        .collect()
}

/// Which layout a unit put down at its spot takes (`SoloController._place_unit_at`): the footprint the deploy placer
/// checked, the footprint a reserve arrival was checked with, or the fixed grid (an unchecked drop).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlaceLeg {
    Fixed,
    Deploy,
    Arrival,
}

/// The checked deployment footprint of `n` models with the widest base radius `base_r` (`deploy_footprint_offsets`),
/// shrunk under the coherency chain of `system`'s book at `rules_epoch` (6" or 9", `Book::chain_in_at`).
pub fn deploy_footprint_for(n: usize, base_r: f64, system: &str, rules_epoch: u32) -> Vec<(f64, f64)> {
    deploy_footprint_offsets(n, base_r, crate::rules::book(system).chain_in_at(rules_epoch) <= 6.0)
}

/// A unit's `n` models (its own and its joined heroes') put down at `spot` (`_place_unit_at`'s loose branch): the
/// footprint its leg checked (`place_deployed_models` / `place_arrived_models`, each from its epoch) or the fixed grid.
/// A regiment whose tray is gone has no footprint of its own (its block is the tray's) and takes the fixed grid.
// The table drop's inputs one to one (parity-critical); a bundling struct would only rename them.
#[allow(clippy::too_many_arguments)]
pub fn place_loose_models(
    spot: (f64, f64),
    n: usize,
    base_r: f64,
    system: &str,
    regiment: bool,
    leg: PlaceLeg,
    rules_epoch: u32,
) -> Vec<(f64, f64)> {
    if regiment {
        return place_unit_models(spot, n);
    }
    match leg {
        PlaceLeg::Fixed => place_unit_models(spot, n),
        PlaceLeg::Deploy => place_deployed_models(spot, n, &deploy_footprint_for(n, base_r, system, rules_epoch), rules_epoch),
        PlaceLeg::Arrival => place_arrived_models(spot, n, &deploy_footprint_for(n, base_r, system, rules_epoch), rules_epoch),
    }
}

/// `_place_unit_at`'s regiment branch: the `n` models of the heroes joined to a regiment stand in one row directly
/// behind its block, 8 cm toward the own table edge (+z when the spot lies in the +z half, else -z), `DEPLOY_SPACING_M`
/// apart from the spot's x. GDScript doubles narrowed at the Vector3 ctor, like `place_unit_models`.
pub fn regiment_hero_models(spot: (f64, f64), n: usize) -> Vec<(f64, f64)> {
    let (sx, sz) = (spot.0 as f32 as f64, spot.1 as f32 as f64);
    let back = if sz > 0.0 { 0.08 } else { -0.08 };
    (0..n).map(|i| ((sx + i as f64 * DEPLOY_SPACING_M) as f32 as f64, (sz + back) as f32 as f64)).collect()
}

/// `_place_unit_at`'s regiment branch from `PENDING_EPOCH_AOFR_HERO_FRONT_ROW`: the block of `n` host models on `host`
/// bases (`[width, depth]`, metres) with its joined heroes' bases `heroes`, laid out in the tray's frame at `frontage`
/// (`regiment::hero_block_slots`: a fitting hero stands first in the front row, the others next to it). Empty before the
/// epoch: the tray lays out its own models and the heroes stand in `regiment_hero_models`' row behind.
pub fn regiment_block_slots(host: [f64; 2], n: usize, heroes: &[[f64; 2]], frontage: usize, rules_epoch: u32) -> Vec<[f64; 2]> {
    regiment_block_seats(host, n, frontage, heroes, frontage, rules_epoch).map_or_else(Vec::new, |seats| seats.0)
}

/// `regiment_block_slots` with the depth in metres the block stands on them (`regiment::hero_block_seats`), so that the
/// tray's front edge and the core's anchor are one line, and with the models the unit started with, which decide the fit;
/// `None` before the epoch.
pub fn regiment_block_seats(host: [f64; 2], n: usize, start_models: usize, heroes: &[[f64; 2]], frontage: usize, rules_epoch: u32) -> Option<(Vec<[f64; 2]>, f64)> {
    rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_HERO_FRONT_ROW).then(|| crate::regiment::hero_block_seats(host, n, start_models, heroes, frontage))
}

/// One side's whole pregame (design §3.2): `deploy_begin`'s draw phases on a
/// FRESH stream, then the queue drain — normals first, scouts last, ambush
/// reserved — through the table's placement ladder, occupied growing from the
/// twin's OWN placements. Walls for the bisect veto ride the board's own
/// load-time world-metre store (`Terrain::walls_world_m` — re-deriving from
/// the inch frame would quantize twice and shift by the frame offset).
/// One side mid-deployment: everything `deploy_begin` (solo_controller.gd
/// :8950-9047) computed, plus the two queues the per-unit turns pop from and
/// the side's OWN `occupied` list (`_deploy_alt["occupied"]`, :9044, appended
/// per unit at :9170) — never the enemy's: the ladder scores objectives, the
/// side's own footprints and terrain, nothing across the table.
pub struct SideQueue {
    pub out: SideDeploy,
    main: Vec<usize>,
    scouts: Vec<usize>,
    section_of: Vec<i64>,
    occupied: Vec<Occupied>,
    zone: Rect,
    /// D5: the catalog zone shape inside `zone`, main queue only (scouts stay rect-only).
    zones: Option<Vec<Zone>>,
    /// D6b: the side's distance gates (main queue only), None = today's path.
    gates: Option<Gates>,
    forward_y: f64,
    /// The side's placed model bases for the friend reach (`deploy_place_id_reach`); empty = the footprint-disc reach.
    friend_bases: Vec<Occupied>,
    /// The side's placed model bases for the no-stack search (`EPOCH_123_PLACE_NO_STACK`), grown after each placement.
    placed_bases: Vec<Occupied>,
    /// The opposing Vanguard units' placed bases, for the judge of a block's Vanguard move.
    vanguard_bases: Vec<Occupied>,
}

/// `deploy_begin` (solo_controller.gd:8950-9047) ALONE: the side's whole draw
/// phase on a fresh stream — transport fill, `split_into_groups`,
/// `assign_sections`, `placement_order` — split into the MAIN queue and the
/// SCOUT queue (:9036-9042, scouts deploy in their own phase after all other
/// units). Nobody placed. Same draws in the same order as the old all-at-once
/// body, so every recorded seed still replays byte-identically.
///
/// From `EPOCH_126_DEPLOY_CARGO_ABOARD` the fill counts each candidate's `embark_spaces` (the table's `deploy_fill` door
/// with `unit_embark_spaces`) and the filled cargo leaves the roster before the groups, sections and order are drawn: it
/// rides its transport and is never its own drop or its own Ambush reserve (`SoloController.deploy_begin`'s `all_units`).
fn deploy_begin(specs: &[UnitSpec], zone: &Rect, seed_value: i64, rules_epoch: u32) -> SideQueue {
    let mut rng = GodotRng::new(seed_value);
    let caps: Vec<i64> = specs.iter().map(|s| s.transport_capacity).collect();
    let aboard_on = rule_on(rules_epoch, EPOCH_126_DEPLOY_CARGO_ABOARD);
    let fills = if aboard_on {
        let needs: Vec<i64> = specs.iter().map(|s| s.embark_spaces.unwrap_or(1)).collect();
        transport_fill_spaces(&caps, &needs, &mut rng)
    } else {
        transport_fill(&caps, &mut rng)
    };
    let roster: Vec<usize> = if aboard_on {
        (0..specs.len()).filter(|&i| !fills.iter().any(|&(_, c)| c == i)).collect()
    } else {
        (0..specs.len()).collect()
    };
    let out = SideDeploy {
        seed_value,
        fills: fills
            .iter()
            .map(|&(t, c)| (specs[t].key.clone(), specs[c].key.clone()))
            .collect(),
        placements: Vec::new(),
        reserved: Vec::new(),
        events: Vec::new(),
    };
    let end = zone.end();
    let mut q = SideQueue {
        out,
        main: Vec::new(),
        scouts: Vec::new(),
        section_of: vec![0i64; specs.len()],
        occupied: Vec::new(),
        zone: *zone,
        zones: None,
        gates: None,
        forward_y: if zone.pos.1.abs() < end.1.abs() { zone.pos.1 } else { end.1 },
        friend_bases: Vec::new(),
        placed_bases: Vec::new(),
        vanguard_bases: Vec::new(),
    };
    if roster.is_empty() {
        return q; // deploy_begin's empty-roster early return (:8984)
    }
    let flags: Vec<(bool, bool)> = roster.iter().map(|&i| (specs[i].scout, specs[i].ambush)).collect();
    let parts = deploy_partitions(&flags, &mut rng);
    for (j, &s) in parts.section_of.iter().enumerate() {
        q.section_of[roster[j]] = s;
    }
    q.out.reserved = parts.reserved.into_iter().map(|j| specs[roster[j]].key.clone()).collect();
    q.main = parts.main.into_iter().map(|j| roster[j]).collect();
    q.scouts = parts.scouts.into_iter().map(|j| roster[j]).collect();
    q
}

/// ONE deployment turn: `deploy_next_one` / `deploy_next_scout`
/// (solo_controller.gd:9078-9091) into `_deploy_place_id` (:9093-9178) — the
/// unit at spec index `i` lands through the step-5 ladder and drops its models
/// on the FIXED 0.04 m place grid, its footprint joining the side's `occupied`.
#[allow(clippy::too_many_arguments)] // the placement context rides as arguments, like deploy_place_id
fn deploy_place_next(
    q: &mut SideQueue,
    specs: &[UnitSpec],
    i: usize,
    objectives: &[(f64, f64)],
    board: &Terrain,
    walls: &[WallSeg],
    rules_epoch: u32,
    enemy: &[Occupied],
) {
    let s = &specs[i];
    let (zone, section, forward_y) = (q.zone, q.section_of[i], q.forward_y);
    // the ladder threads ONE unit-max radius (solo_controller.gd:9106) —
    // the derived deploy radius over host + attached heroes (:10263-10267)
    let base_r = deploy_base_radius_of(s);
    // EPOCH_123_PLACE_NO_STACK: the unit is laid out by its real base extents (an oval cavalry row stays coherent) and
    // its occupancy disc is that layout's own circumradius; below the epoch the caller's footprint and the fixed grid.
    let shaped = s.block.is_none() && rule_on(rules_epoch, EPOCH_123_PLACE_NO_STACK) && !s.footprint.is_empty();
    let footprint: Vec<(f64, f64)> = if let Some(b) = &s.block {
        b.cells.clone()
    } else if shaped {
        deploy_footprint_offsets_shaped(s.model_count.max(0) as usize, deploy_base_extents_of(s), s.skirmish)
    } else {
        s.footprint.clone()
    };
    let radius = if let Some(b) = &s.block {
        b.reach_m()
    } else if shaped {
        footprint.iter().map(|o| o.0.hypot(o.1)).fold(0.0, f64::max) + base_r + 0.01
    } else {
        deploy_footprint_radius(s.model_count.max(0) as usize, base_r)
    };
    let placed = q.placed_bases.clone(); // a placed base's radius is its half width
    let block_half = s.block.as_ref().map(|b| b.half);
    let s_footprint = &footprint;
    // B9 Scout (:9098-9102): a scout searches its zone EXTENDED forward by the
    // epoch's band (whole-width, `scout_extended_zone_at`), forward_y recomputed
    // on the band, and its zone-of-record for the settle containment is the band.
    let (unit_zone, sec, fwd) = if s.scout {
        let ext = scout_extended_zone_at(&zone, forward_y, rules_epoch);
        let e = ext.end();
        let fwd_ext = if ext.pos.1.abs() < e.1.abs() { ext.pos.1 } else { e.1 };
        (ext, ext, fwd_ext)
    } else {
        (zone, section_rect(&zone, section), forward_y)
    };
    // the push band: the registry's place_in when the list carries it,
    // the table's 9" fallback otherwise (solo_controller.gd:9627)
    let push_m = s.place_in_m.unwrap_or(VANGUARD_PLACE_M);
    // UX-13: the scout's gap gate rides the existing distance-gate discs.
    let scout_gap_m = if s.scout && rule_on(rules_epoch, EPOCH_73_V36) { SCOUT_GAP_IN * 0.0254 } else { 0.0 };
    let scout_gate = (scout_gap_m > 0.0).then_some(Gates { min_from_enemy_m: scout_gap_m, ..Default::default() });
    let occ_len = q.occupied.len();
    // a late move asks the judge; the opposing Vanguard units are on no other list of it, an inch off each
    let opposing: Vec<JudgedBase> = q.vanguard_bases.iter().map(|b| {
        let he = b.radius + BLOCK_KEEP_OFF_M;
        JudgedBase { pos: b.pos, radius: 0.0, oval: false, semi_x: he, semi_z: he, yaw: 0.0, square: true }
    }).collect();
    let (n, layout) = (s.model_count.max(0) as usize, s.block.as_ref().map_or(s_footprint, |b| &b.models));
    let stands = |p: (f64, f64)| unit_may_stand(s, &place_deployed_models(p, n, layout, rules_epoch), &opposing, board, None, &[], rules_epoch);
    let judged = s.block.is_some() || rule_on(rules_epoch, crate::acts::PENDING_EPOCH_LOOSE_VANGUARD_JUDGE);
    let late = judged.then_some(&stands as &dyn Fn((f64, f64)) -> bool);
    let mut o = deploy_place_id_placed(
        &unit_zone, &sec, fwd, objectives, &mut q.occupied, board, walls,
        radius, s_footprint, base_r, s.ignores_terrain, s.vanguard, push_m, rules_epoch,
        if s.scout { None } else { q.zones.as_deref() },
        if s.scout { scout_gate.as_ref() } else { q.gates.as_ref() },
        enemy, &q.friend_bases, &placed, block_half, late,
    );
    // No band spot clears the gap: fall back to the non-Scout path in its own zone.
    if scout_gap_m > 0.0 && scout_enemy_gap_in(o.spot, s_footprint, base_r, enemy) <= SCOUT_GAP_IN {
        q.occupied.truncate(occ_len);
        o = deploy_place_id_placed(
            &zone, &section_rect(&zone, section), forward_y, objectives, &mut q.occupied, board, walls,
            radius, s_footprint, base_r, s.ignores_terrain, s.vanguard, push_m, rules_epoch,
            None, None, enemy, &[], &[], block_half, late,
        );
        q.out.events.push(DeployEvent {
            kind: "deploy".into(), unit: s.key.clone(), rule: SCOUT_GAP_FALLBACK_RULE_TEXT.into(),
            chosen: format!("{:.1}\" from nearest non-Scout enemy", scout_enemy_gap_in(o.spot, s_footprint, base_r, enemy)),
            why: "scout gap fallback".into(),
            data: DeployEventData { x_m: o.spot.0, z_m: o.spot.1, gain_in: 0.0 },
        });
    }
    q.out.placements.push(Placement {
        key: s.key.clone(),
        section,
        scout: s.scout,
        spot: o.spot,
        vanguard_pushed: o.pushed,
        models: place_deployed_models(o.spot, n, layout, rules_epoch),
    });
    if rule_on(rules_epoch, EPOCH_123_PLACE_NO_STACK) {
        if let Some(p) = q.out.placements.last() {
            q.placed_bases.extend(p.models.iter().map(|&m| Occupied { pos: m, radius: base_r }));
        }
        if o.rung == 3 {
            q.out.events.push(DeployEvent {
                kind: "deploy".into(), unit: s.key.clone(), rule: NO_ROOM_RULE_TEXT.into(),
                chosen: "fewest overlapping bases".into(),
                why: "no spot in the deployment zone is clear of the units already placed".into(),
                data: DeployEventData { x_m: o.spot.0, z_m: o.spot.1, gain_in: 0.0 },
            });
        }
    }
    // the table's per-move log line (record_decision, :9158-9166): one
    // event per Vanguard push, `chosen` the ACTUAL distance — the table's
    // `spot.distance_to(v_spot) / INCHES_TO_METERS`, the f32 v2_dist law.
    if o.stayed {
        let mut stays = stays_event(&s.key, VANGUARD_FREE_RULE_TEXT, o.spot);
        if s.block.is_none() { stays.why = "no spot worth the move is one the unit may stand on".into(); }
        q.out.events.push(stays);
    }
    if o.pushed {
        // The epoch-aware log law: from `EPOCH_16_FREE_PLACEMENT` the event is
        // the book's own free-placement words with the ACTUAL repositioning
        // distance; below, the directional-push texts the corpus was recorded
        // with, verbatim.
        let free = rule_on(rules_epoch, EPOCH_16_FREE_PLACEMENT);
        q.out.events.push(DeployEvent {
            kind: "deploy".into(),
            unit: s.key.clone(),
            rule: if free && rule_on(rules_epoch, EPOCH_73_V36) {
                VANGUARD_GAP_RULE_TEXT.into()
            } else if free {
                VANGUARD_FREE_RULE_TEXT.into()
            } else {
                VANGUARD_RULE_TEXT.into()
            },
            chosen: if free {
                format!("{:.1}\" repositioned", v2_dist(o.pushed_from, o.spot) / 0.0254)
            } else {
                format!("+{:.1}\" forward", v2_dist(o.pushed_from, o.spot) / 0.0254)
            },
            why: if free {
                "vanguard free placement".into()
            } else {
                "vanguard forward placement".into()
            },
            data: DeployEventData { x_m: o.spot.0, z_m: o.spot.1, gain_in: 0.0 },
        });
    }
}

/// One placed enemy base passed into `deploy_turn_for_enemies` (`NmlCore.deploy_place`): the base disc (`Occupied`)
/// plus the core-derived `scout` (`deploy_scout`) and `vanguard` (`deploy_unit_kind`) facts of its owning unit.
#[derive(Clone, Copy, Debug)]
pub struct DeployEnemyBase {
    pub base: Occupied,
    pub scout: bool,
    pub vanguard: bool,
}

/// Which placed enemy bases count for `spec`'s live deployment turn (`NmlCore.deploy_place`), `gated` = the side
/// deploys under mission distance gates. From `EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER` the filter is `place_turn`'s: all
/// of them under gates (GF / AoF Advanced v3.6.0 p.25), else under v3.6 a Scout ignores enemy Scouts (p.14) and a
/// Vanguard unit enemy Vanguards (v3.6.1 army books), else none. Below it a Scout ignores enemy Scout bases and every
/// other unit sees them all (the pre-door live table).
pub fn deploy_turn_enemy_bases(spec: &UnitSpec, gated: bool, enemies: &[DeployEnemyBase], rules_epoch: u32) -> Vec<Occupied> {
    if !rule_on(rules_epoch, EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER) {
        return enemies.iter().filter(|e| !(spec.scout && e.scout)).map(|e| e.base).collect();
    }
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    let counts = |e: &DeployEnemyBase| {
        if gated {
            true
        } else if spec.scout && v36 {
            !e.scout
        } else if !spec.scout && v36 && spec.vanguard {
            !e.vanguard
        } else {
            false
        }
    };
    enemies.iter().filter(|e| counts(e)).map(|e| e.base).collect()
}

/// `deploy_turn` taking unfiltered enemy bases with their core-derived `scout` flags (`NmlCore.deploy_place`): the
/// core decides which enemy bases apply (`deploy_turn_enemy_bases`) instead of asking the table to pre-filter them.
#[allow(clippy::too_many_arguments)]
pub fn deploy_turn_for_enemies(
    spec: &UnitSpec,
    section: i64,
    zone: &Rect,
    zones: Option<&[Zone]>,
    gates: Option<&Gates>,
    occupied: &mut Vec<Occupied>,
    friends: &[Occupied],
    enemies: &[DeployEnemyBase],
    objectives: &[(f64, f64)],
    board: &Terrain,
    rules_epoch: u32,
) -> (Placement, Vec<DeployEvent>) {
    let filtered = deploy_turn_enemy_bases(spec, gates.is_some(), enemies, rules_epoch);
    let vanguards: Vec<Occupied> = enemies.iter().filter(|e| e.vanguard).map(|e| e.base).collect();
    deploy_turn_beside(spec, section, zone, zones, gates, occupied, friends, &filtered, &vanguards, objectives, board, rules_epoch)
}

/// One AI deployment turn for the live game (`NmlCore.deploy_place`): `spec` lands in `zone` (its `section`, or the
/// Scout band) through the same ladder a whole-side deployment uses, against the side's own `occupied` discs so far
/// (the search's retry marks and the new footprint are appended), the side's placed model bases (`friends`, the friend
/// reach measured base edge to base edge) and the enemy's placed bases. Returns the placement and the turn's rule lines
/// (Vanguard push, Scout gap fallback).
#[allow(clippy::too_many_arguments)]
pub fn deploy_turn(
    spec: &UnitSpec,
    section: i64,
    zone: &Rect,
    zones: Option<&[Zone]>,
    gates: Option<&Gates>,
    occupied: &mut Vec<Occupied>,
    friends: &[Occupied],
    enemy: &[Occupied],
    objectives: &[(f64, f64)],
    board: &Terrain,
    rules_epoch: u32,
) -> (Placement, Vec<DeployEvent>) {
    deploy_turn_beside(spec, section, zone, zones, gates, occupied, friends, enemy, &[], objectives, board, rules_epoch)
}

/// [`deploy_turn`] told where the opposing Vanguard units stand.
#[allow(clippy::too_many_arguments)]
fn deploy_turn_beside(
    spec: &UnitSpec, section: i64, zone: &Rect, zones: Option<&[Zone]>, gates: Option<&Gates>, occupied: &mut Vec<Occupied>,
    friends: &[Occupied], enemy: &[Occupied], vanguards: &[Occupied], objectives: &[(f64, f64)], board: &Terrain, rules_epoch: u32,
) -> (Placement, Vec<DeployEvent>) {
    let end = zone.end();
    let mut q = SideQueue {
        out: SideDeploy::default(),
        main: Vec::new(),
        scouts: Vec::new(),
        section_of: vec![section],
        occupied: std::mem::take(occupied),
        zone: *zone,
        zones: zones.map(<[Zone]>::to_vec),
        gates: gates.copied(),
        forward_y: if zone.pos.1.abs() < end.1.abs() { zone.pos.1 } else { end.1 },
        friend_bases: friends.to_vec(),
        placed_bases: friends.to_vec(),
        vanguard_bases: vanguards.to_vec(),
    };
    deploy_place_next(&mut q, std::slice::from_ref(spec), 0, objectives, board, board.walls_world_tiered_m(), rules_epoch, enemy);
    *occupied = q.occupied;
    (q.out.placements.pop().unwrap_or_default(), q.out.events)
}

/// One side's whole pregame (design §3.2) in WHOLE-SIDE order: `deploy_begin`,
/// then the queue drained in one go — normals first, scouts last, ambush
/// reserved (`deploy_remaining`, :9200-9212). THE entry point every recorded
/// fixture and every existing caller replays through; the begin/turn split
/// above changed no draw, no order and no placement. Walls for the bisect veto
/// ride the board's own load-time world-metre store (`Terrain::walls_world_m` —
/// re-deriving from the inch frame would quantize twice and shift by the frame
/// offset).
pub fn deploy_side(
    specs: &[UnitSpec],
    zone: &Rect,
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed_value: i64,
    rules_epoch: u32,
) -> SideDeploy {
    deploy_side_in(specs, zone, None, objectives, board, seed_value, rules_epoch)
}

/// `deploy_side` inside a catalog zone shape (D5); `None` = `deploy_side`.
pub fn deploy_side_in(
    specs: &[UnitSpec],
    zone: &Rect,
    zones: Option<&[Zone]>,
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed_value: i64,
    rules_epoch: u32,
) -> SideDeploy {
    deploy_side_gated(specs, zone, zones, None, &[], objectives, board, seed_value, rules_epoch)
}

/// `deploy_side_in` under distance `gates` against the enemy's already placed `enemy` bases (D6b).
#[allow(clippy::too_many_arguments)]
pub fn deploy_side_gated(
    specs: &[UnitSpec],
    zone: &Rect,
    zones: Option<&[Zone]>,
    gates: Option<&Gates>,
    enemy: &[Occupied],
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed_value: i64,
    rules_epoch: u32,
) -> SideDeploy {
    let mut q = deploy_begin(specs, zone, seed_value, rules_epoch);
    q.zones = zones.map(|z| z.to_vec());
    q.gates = gates.copied();
    let walls = board.walls_world_tiered_m();
    let order: Vec<usize> = q.main.iter().chain(q.scouts.iter()).copied().collect();
    for i in order {
        deploy_place_next(&mut q, specs, i, objectives, board, walls, rules_epoch, enemy);
    }
    // The FINISH (deploy_finish, solo_controller.gd:9180-9188) is NOT run
    // here — step 6d split placement from the finish so the caller drives the
    // table's per-side finish order: the first finish sweeps the first
    // deployer's units (the other army stands on its side tray with live
    // nodes — the sweeps walk it too, but tray rows are provably
    // overlap-free, link-coherent within the 9" chain and off forbidden
    // terrain, so every sweep is zero-delta there; units that later place are
    // additionally erased by `_place_unit_at`), the second finish re-sweeps
    // BOTH rosters (the repair and the resolve CROSS SLOTS, :9228-9232).
    // `settle_units` rebuilds the live state, `deploy_finish_all` runs one
    // finish pass.
    q.out
}

/// D7b — an Attack & Defend deployment phase: which side deploys, how much of its main army, where.
#[derive(Debug, Clone, PartialEq)]
pub struct Phase {
    /// 0 = side 1, 1 = side 2.
    pub side: usize,
    /// "half" | "all" | "rest".
    pub share: String,
    pub rect: Rect,
    pub zones: Vec<Zone>,
    /// The phase's OWN distance gates (D7d); `None` = the side's role gates.
    pub gates: Option<Gates>,
}

/// Units a phase's share covers for a side with `total` main units of which `placed` already
/// stand: half = floor(n / 2) (R5a), all, rest = what is left. The twin of
/// `SoloController.phase_quota`.
pub fn phase_quota(share: &str, total: usize, placed: usize) -> usize {
    match share {
        "half" => total / 2,
        "rest" => total.saturating_sub(placed),
        _ => total,
    }
}

/// D6 — the stages a deployment passes, in order: the one-for-one MAIN alternation (or the Attack & Defend
/// PHASEs and their leftover TAIL), then the SCOUT alternation, then DONE.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, serde::Deserialize, serde::Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DeployStage {
    #[default]
    Main,
    Phase,
    Tail,
    Scout,
    Done,
}

/// D6 — what the deployment has done so far, at one hand-over (`deploy_next`). Index 0 = slot 1.
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize)]
#[serde(default)]
pub struct TurnState {
    /// The roll-off winner's slot (1|2; anything else = 1): it places first in the main and the Scout stage.
    pub first: u8,
    /// The stage the last answer named (a fresh deployment: `Main`).
    pub stage: DeployStage,
    /// The slot that placed last in `stage`; `None` = the stage has just begun.
    pub last: Option<u8>,
    /// The catalog's phases as (side 0|1, share); empty = the one-for-one alternation.
    pub phases: Vec<(usize, String)>,
    pub phase_i: usize,
    /// Units the current phase's side has placed in that phase so far.
    pub phase_done: usize,
    pub main_total: [usize; 2],
    pub main_placed: [usize; 2],
    pub scouts_total: [usize; 2],
    pub scouts_placed: [usize; 2],
    /// A side that declared it has no main unit left (the main stage and the tail).
    pub out: [bool; 2],
    /// A side that declared it has no Scout left.
    pub scouts_out: [bool; 2],
    /// A side whose leftovers after the phases are set aside in reserve (D8b) instead of deployed.
    pub reserve: [bool; 2],
}

/// D6 — the answer at one hand-over: which stage, which slot places now (`None` = the deployment is done) and how
/// many units it owes in this turn; `reserved` = the main units each side sets aside once the phases are over.
#[derive(Debug, Clone, PartialEq, Eq, Default, serde::Serialize)]
pub struct TurnStep {
    pub stage: DeployStage,
    pub slot: Option<u8>,
    pub owed: usize,
    pub phase_i: usize,
    pub reserved: [usize; 2],
    /// No turn of the other side comes before this side's next placement (it places its rest, its phase or its tail).
    pub alone: bool,
    /// This answer begins phase `phase_i`: its side has placed nothing in it yet.
    pub opens: bool,
    /// The phases passed on the way to this answer because they owed nothing, in order.
    pub skipped: Vec<usize>,
}

/// One-by-one alternation (GF v3.6 p.6 "the players continue alternating in placing one unit each"): the side
/// after `last` (or `first` when the stage begins) places, a dry side is skipped, and a side alone places all it
/// has left. `None` = both sides are dry.
fn alternate(first: u8, last: Option<u8>, left: [usize; 2]) -> Option<(u8, usize, bool)> {
    let has = |s: u8| left[usize::from(s - 1)] > 0;
    let want = last.filter(|s| (1..=2).contains(s)).map_or(first, |s| 3 - s);
    let slot = [want, 3 - want].into_iter().find(|&s| has(s))?;
    let alone = !has(3 - slot);
    Some((slot, if alone { left[usize::from(slot - 1)] } else { 1 }, alone))
}

/// D6 — the ONE source of the deployment's turn order: whose turn it is at this hand-over, in which stage, and
/// how many units that side owes now. Both core loops (`deploy_interleaved_gated`, `deploy_phased_reserving`)
/// and the table's deployment FSM (`NmlCore.deploy_turn`) follow it. A phase owes `phase_quota` of its side's
/// main units counted from the phase's start; after the last phase a `reserve` side sets its leftovers aside and
/// any other side places them; the Scout stage alternates from `first` once no main unit is owed.
pub fn deploy_next(st: &TurnState) -> TurnStep {
    let first = if st.first == 2 { 2 } else { 1 };
    let main_left = |k: usize| st.main_total[k].saturating_sub(st.main_placed[k]);
    // what each side still has in `stage`; an `out` / `scouts_out` declaration holds for the caller's stage only
    let left = |stage: DeployStage, scouts: bool| {
        [0, 1].map(|k| match (stage == st.stage && if scouts { st.scouts_out[k] } else { st.out[k] }, scouts) {
            (true, _) => 0,
            (false, true) => st.scouts_total[k].saturating_sub(st.scouts_placed[k]),
            (false, false) => main_left(k),
        })
    };
    let reserved = [0, 1].map(|k| if st.reserve[k] { main_left(k) } else { 0 });
    let (mut stage, mut last, mut phase_i, mut done) = (st.stage, st.last, st.phase_i, st.phase_done);
    let mut skipped = Vec::new();
    let step = |stage, slot: Option<u8>, owed, phase_i, alone, opens, skipped| TurnStep {
        stage, slot, owed, phase_i, reserved, alone, opens, skipped,
    };
    loop {
        match stage {
            DeployStage::Main if !st.phases.is_empty() => (stage, phase_i, done) = (DeployStage::Phase, 0, 0),
            DeployStage::Main | DeployStage::Scout => {
                let scouts = stage == DeployStage::Scout;
                if let Some((slot, owed, alone)) = alternate(first, last, left(stage, scouts)) {
                    return step(stage, Some(slot), owed, phase_i, alone, false, skipped);
                }
                (stage, last) = if scouts { (DeployStage::Done, None) } else { (DeployStage::Scout, None) };
            }
            DeployStage::Phase => {
                let Some((k, share)) = st.phases.get(phase_i) else {
                    stage = DeployStage::Tail;
                    continue;
                };
                let k = (*k).min(1);
                let start = st.main_placed[k].saturating_sub(done);
                let n = phase_quota(share, st.main_total[k], start).min(st.main_total[k].saturating_sub(start));
                if done < n {
                    return step(stage, Some(k as u8 + 1), n - done, phase_i, true, done == 0, skipped);
                }
                if !(st.stage == DeployStage::Phase && st.phase_done > 0 && phase_i == st.phase_i) {
                    skipped.push(phase_i);   // a phase owing nothing, never begun
                }
                (phase_i, done) = (phase_i + 1, 0);
            }
            DeployStage::Tail => {
                let owed = left(stage, false);
                if let Some(k) = (0..2).find(|&k| !st.reserve[k] && owed[k] > 0) {
                    return step(stage, Some(k as u8 + 1), owed[k], phase_i, true, false, skipped);
                }
                (stage, last) = (DeployStage::Scout, None);
            }
            DeployStage::Done => return step(stage, None, 0, phase_i, false, false, skipped),
        }
    }
}

/// One placement of a `deploy_next` turn: the enemy bases the placement measures against (the side's gates: all of
/// them; else under v3.6 a Scout ignores the enemy's Scouts and a Vanguard unit the enemy's Vanguard; else none),
/// then the place, recorded in `sequence`.
#[allow(clippy::too_many_arguments)]
fn place_turn(
    q: &mut [SideQueue; 2],
    specs: [&[UnitSpec]; 2],
    k: usize,
    i: usize,
    scouts: bool,
    objectives: &[(f64, f64)],
    board: &Terrain,
    rules_epoch: u32,
    sequence: &mut Vec<(i64, String)>,
) {
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    let enemy = if q[k].gates.is_some() {
        placed_bases(&q[1 - k], specs[1 - k], BaseFilter::All)
    } else if scouts && v36 {
        placed_bases(&q[1 - k], specs[1 - k], BaseFilter::NonScout)
    } else if !scouts && v36 && specs[k][i].vanguard {
        placed_bases(&q[1 - k], specs[1 - k], BaseFilter::NonVanguard)
    } else {
        Vec::new()
    };
    q[k].vanguard_bases = q[1 - k].out.placements.iter()
        .filter_map(|p| specs[1 - k].iter().find(|s| s.key == p.key && s.vanguard).map(|s| (p, s)))
        .flat_map(|(p, s)| {
            let radius = s.block.as_ref().map_or_else(|| deploy_base_radius_of(s), |b| b.half.0.max(b.half.1));
            p.models.iter().map(move |&pos| Occupied { pos, radius })
        })
        .collect();
    deploy_place_next(&mut q[k], specs[k], i, objectives, board, board.walls_world_tiered_m(), rules_epoch, &enemy);
    sequence.push((k as i64 + 1, specs[k][i].key.clone()));
}

/// Both sides' placements in the order `deploy_next` names, from `st`; `before` sees every answer first (the
/// phased loop sets the phase's zone there). Returns the cross-side placement sequence.
#[allow(clippy::too_many_arguments)]
fn run_turns(
    q: &mut [SideQueue; 2],
    specs: [&[UnitSpec]; 2],
    mut st: TurnState,
    objectives: &[(f64, f64)],
    board: &Terrain,
    rules_epoch: u32,
    mut before: impl FnMut(&mut [SideQueue; 2], &TurnStep),
) -> Vec<(i64, String)> {
    let mut sequence = Vec::new();
    loop {
        let step = deploy_next(&st);
        before(q, &step);
        let Some(slot) = step.slot else { return sequence };
        let (k, scouts) = (usize::from(slot - 1), step.stage == DeployStage::Scout);
        for _ in 0..step.owed {
            let n = if scouts { &mut st.scouts_placed[k] } else { &mut st.main_placed[k] };
            let i = if scouts { q[k].scouts[*n] } else { q[k].main[*n] };
            *n += 1;
            place_turn(q, specs, k, i, scouts, objectives, board, rules_epoch, &mut sequence);
        }
        let same_phase = st.stage == DeployStage::Phase && st.phase_i == step.phase_i;
        st.phase_done = if same_phase { st.phase_done } else { 0 } + step.owed;
        (st.stage, st.last, st.phase_i) = (step.stage, Some(slot), step.phase_i);
    }
}

/// Both armies deployed in the catalog's PHASES (D7b): each phase's side places its quota of main
/// units, most expensive first (stable), inside the phase's zone; gates ride per side. Whatever the
/// phases leave over deploys in the last phase's zone, then the scouts alternate from `first` in
/// each side's ORIGINAL zone — exactly the table's flow (`_solo_phase_start`).
#[allow(clippy::too_many_arguments)]
pub fn deploy_phased(
    specs1: &[UnitSpec],
    specs2: &[UnitSpec],
    zone1: &Rect,
    zone2: &Rect,
    phases: &[Phase],
    gates: [Option<&Gates>; 2],
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed1: i64,
    seed2: i64,
    first: i64,
    rules_epoch: u32,
) -> InterleavedDeploy {
    deploy_phased_reserving(
        specs1, specs2, zone1, zone2, phases, gates, [false, false], objectives, board, seed1, seed2, first, rules_epoch,
    )
}

/// `deploy_phased` where a side with `reserve[k]` SETS ASIDE what its phases left over instead of
/// deploying it (D8b: the Attack & Defend reserve rule): the leftover keys join `reserved`, off the
/// table until a round-start arrival brings them in.
#[allow(clippy::too_many_arguments)]
pub fn deploy_phased_reserving(
    specs1: &[UnitSpec],
    specs2: &[UnitSpec],
    zone1: &Rect,
    zone2: &Rect,
    phases: &[Phase],
    gates: [Option<&Gates>; 2],
    reserve: [bool; 2],
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed1: i64,
    seed2: i64,
    first: i64,
    rules_epoch: u32,
) -> InterleavedDeploy {
    let specs = [specs1, specs2];
    let mut q = [deploy_begin(specs1, zone1, seed1, rules_epoch), deploy_begin(specs2, zone2, seed2, rules_epoch)];
    let home = [(q[0].zone, q[0].forward_y), (q[1].zone, q[1].forward_y)];
    for k in 0..2 {
        q[k].gates = gates[k].copied();
        let sp = specs[k];
        q[k].main.sort_by_key(|&i| std::cmp::Reverse(sp[i].points));
    }
    let st = TurnState {
        first: if first == 2 { 2 } else { 1 },
        stage: DeployStage::Phase,
        phases: phases.iter().map(|ph| (ph.side, ph.share.clone())).collect(),
        main_total: [q[0].main.len(), q[1].main.len()],
        scouts_total: [q[0].scouts.len(), q[1].scouts.len()],
        reserve,
        ..TurnState::default()
    };
    let (mut zoned, mut homed) = (0usize, false);
    // every phase the answers pass sets its side's zone and gates (a phase owing nothing too); the scouts and
    // whatever comes after the phases stand in the sides' ORIGINAL zones, the reserve sides' leftovers set aside
    let sequence = run_turns(&mut q, specs, st, objectives, board, rules_epoch, |q, step| {
        let upto = if step.stage == DeployStage::Phase { step.phase_i + 1 } else { phases.len() };
        for ph in &phases[zoned.min(upto)..upto] {
            let k = ph.side;
            let end = ph.rect.end();
            q[k].zone = ph.rect;
            q[k].forward_y = if ph.rect.pos.1.abs() < end.1.abs() { ph.rect.pos.1 } else { end.1 };
            q[k].zones = Some(ph.zones.clone());
            q[k].gates = ph.gates.or(gates[k].copied());
        }
        zoned = zoned.max(upto);
        if matches!(step.stage, DeployStage::Scout | DeployStage::Done) && !homed {
            homed = true;
            for k in 0..2 {
                let n = q[k].main.len();
                let keys: Vec<String> = q[k].main[n - step.reserved[k]..].iter().map(|&i| specs[k][i].key.clone()).collect();
                q[k].out.reserved.extend(keys);
                q[k].zone = home[k].0;
                q[k].forward_y = home[k].1;
                q[k].zones = None;
                q[k].gates = gates[k].copied();
            }
        }
    });
    let [q1, q2] = q;
    InterleavedDeploy { side1: q1.out, side2: q2.out, sequence }
}

/// Both armies deployed the RULEBOOK way, plus the order they went down in.
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct InterleavedDeploy {
    pub side1: SideDeploy,
    pub side2: SideDeploy,
    /// `[(slot, unit key)]` in placement order — the CROSS-SIDE fact neither
    /// side's `placements` can carry (tools/pregame_dump.gd writes the table's
    /// own as `placement_sequence`). Alternating reads 1,2,1,2…; whole-side
    /// deployment reads 1,1,1,2,2,2, which is what the interleave gate rejects.
    pub sequence: Vec<(i64, String)>,
}

/// GF Advanced Rules v3.5.1 p.6, "DEPLOYING ARMIES": the roll-off winner
/// "places one unit", the opposing player "places one unit", and "the players
/// continue alternating in placing one unit each, until all units have been
/// deployed" — then the Scout phase alternates the same way, AFTER every normal
/// unit of BOTH armies is down (B9), Ambush never queued. `first` = the
/// winner's slot (`deploy_order`). A side whose queue has run dry is skipped,
/// so the longer roster finishes alone. Each side keeps its OWN `occupied`,
/// exactly like the table's per-side `_deploy_alt` — which is why alternating
/// reorders the placements without moving one of them.
#[allow(clippy::too_many_arguments)]
pub fn deploy_interleaved(
    specs1: &[UnitSpec],
    specs2: &[UnitSpec],
    zone1: &Rect,
    zone2: &Rect,
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed1: i64,
    seed2: i64,
    first: i64,
    rules_epoch: u32,
) -> InterleavedDeploy {
    deploy_interleaved_in(
        specs1, specs2, zone1, zone2, [None, None], objectives, board, seed1, seed2, first, rules_epoch,
    )
}

/// The footprint bases a side has placed so far, as `Occupied` (spot + footprint offset, base radius).
#[derive(Clone, Copy, PartialEq, Eq)]
enum BaseFilter {
    All,
    NonScout,
    NonVanguard,
}

fn placed_bases(q: &SideQueue, specs: &[UnitSpec], filter: BaseFilter) -> Vec<Occupied> {
    let mut out = Vec::new();
    for p in &q.out.placements {
        if let Some(s) = specs.iter().find(|s| s.key == p.key) {
            match filter {
                BaseFilter::NonScout if s.scout => continue,
                BaseFilter::NonVanguard if s.vanguard => continue,
                _ => {}
            }
            let radius = deploy_base_radius_of(s);
            out.extend(s.footprint.iter().map(|o| Occupied { pos: (p.spot.0 + o.0, p.spot.1 + o.1), radius }));
        }
    }
    out
}

/// `deploy_interleaved` inside catalog zone shapes (D5); `[None, None]` = `deploy_interleaved`.
#[allow(clippy::too_many_arguments)]
pub fn deploy_interleaved_in(
    specs1: &[UnitSpec],
    specs2: &[UnitSpec],
    zone1: &Rect,
    zone2: &Rect,
    zones: [Option<&[Zone]>; 2],
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed1: i64,
    seed2: i64,
    first: i64,
    rules_epoch: u32,
) -> InterleavedDeploy {
    deploy_interleaved_gated(
        specs1, specs2, zone1, zone2, zones, [None, None], objectives, board, seed1, seed2, first, rules_epoch,
    )
}

/// `deploy_interleaved_in` under per-side distance `gates` (D6b); the enemy bases are the other
/// side's placements so far. `[None, None]` = `deploy_interleaved_in`.
#[allow(clippy::too_many_arguments)]
pub fn deploy_interleaved_gated(
    specs1: &[UnitSpec],
    specs2: &[UnitSpec],
    zone1: &Rect,
    zone2: &Rect,
    zones: [Option<&[Zone]>; 2],
    gates: [Option<&Gates>; 2],
    objectives: &[(f64, f64)],
    board: &Terrain,
    seed1: i64,
    seed2: i64,
    first: i64,
    rules_epoch: u32,
) -> InterleavedDeploy {
    let mut q = [deploy_begin(specs1, zone1, seed1, rules_epoch), deploy_begin(specs2, zone2, seed2, rules_epoch)];
    q[0].zones = zones[0].map(|z| z.to_vec());
    q[1].zones = zones[1].map(|z| z.to_vec());
    q[0].gates = gates[0].copied();
    q[1].gates = gates[1].copied();
    let st = TurnState {
        first: if first == 2 { 2 } else { 1 },
        main_total: [q[0].main.len(), q[1].main.len()],
        scouts_total: [q[0].scouts.len(), q[1].scouts.len()],
        ..TurnState::default()
    };
    let sequence = run_turns(&mut q, [specs1, specs2], st, objectives, board, rules_epoch, |_, _| {});
    let [q1, q2] = q;
    InterleavedDeploy { side1: q1.out, side2: q2.out, sequence }
}

// ==== Re-Deployment (STANDALONE_SWEEP, epoch 33) ====
//
// GF v3.5.1 p.15: after all other units are deployed, apart from units set
// aside, the owner may take up to two friendly units off the table and deploy
// them again. The table executes it at the game-start transition —
// `redeployment_pass()` (solo_controller.gd:9762-9816), invoked from
// main.gd:1165-1174 — right after the opponent's final setup is down, exactly
// the moment this twin's caller reaches once BOTH sides are deployed. The
// core only stamped `re_deployment_max_units` (unit.rs:1067) and never
// re-placed anyone; from `EPOCH_33_REDEPLOYMENT` this pass mirrors the
// table's pass line for line. Below it the carrier stays where it first
// stood — every recorded game replays unchanged.

/// `REDEPLOY_MIN_GAIN_IN` (solo_controller.gd:9754): re-place only when the
/// new spot is at least this much nearer a marker.
pub const REDEPLOY_MIN_GAIN_IN: f64 = 3.0;

/// The record_decision rule text (solo_controller.gd:9810).
pub const REDEPLOY_RULE_TEXT: &str = "Re-Deployment: after all other units are deployed, remove up to two friendly units and deploy them again";

/// One re-placed carrier: the `[{unit, gain_in}]` row the table's pass
/// returns (solo_controller.gd:9813), plus the side (1|2) and both spots.
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct Redeployed {
    pub side: i64,
    pub key: String,
    pub from: (f64, f64),
    pub to: (f64, f64),
    pub gain_in: f64,
}

/// The pass's outcome: one `record_decision`-shaped event per re-placed unit
/// (the rules-must-log law) beside the re-place rows.
#[derive(Debug, Clone, PartialEq, Default, serde::Deserialize, serde::Serialize)]
pub struct RedeployPass {
    pub re_placed: Vec<Redeployed>,
    pub events: Vec<DeployEvent>,
}

/// The table's `redeployment_pass` (solo_controller.gd:9762-9816) after BOTH
/// sides are deployed — the same game-start counter-deploy moment
/// (main.gd:1165-1174). Carrier filter (:9768-9777): list order, alive
/// (`model_count > 0`), not in reserve (`!ambush`), not attached (attached
/// heroes never enter the spec list — deploy_begin :9340-9347 folds them
/// into the host), the rule active (`re_deploy`), a recorded deploy zone (a
/// placement exists). `max_units` read ONCE from the FIRST carrier (:9778).
/// Per carrier: `best_spot` over the RECORDED zone (the side zone; a scout's
/// the epoch's extended band — `_deploy_place_id` rebinds it before :9496 stores
/// it) at the table's 0.025 m step (:9800), the Strider/Flying blocked law
/// (:9788-9789), the CURRENT post-deploy occupied truth of every OTHER
/// on-table unit, both sides (:9792-9799), the VANGUARD scan's own
/// deterministic tie-break (strict `<`, first minimum in scan order). Gain
/// law (:9803-9806): a spot only wins when >= `REDEPLOY_MIN_GAIN_IN` nearer
/// the nearest objective (`v2_dist` in `redeploy_scan`). The
/// re-place moves the placement (spot + fixed-grid models, `_place_unit_at`
/// :9808) and logs the record_decision line (:9809-9812) — one trace line
/// per re-placed unit, the gain snapped to 0.1" in `data.gain_in`. The core
/// has no human slot: both sides run the book's "may", slots in list order
/// (side 1 then side 2), a later scan seeing the earlier re-place's NEW
/// position — the table's per-carrier rebuild (:9794) sees the same truth.
#[allow(clippy::too_many_arguments)]
pub fn redeployment_pass(
    specs1: &[UnitSpec], specs2: &[UnitSpec], side1: &mut SideDeploy, side2: &mut SideDeploy,
    zone1: &Rect, zone2: &Rect, objectives: &[(f64, f64)], board: &Terrain, rules_epoch: u32,
) -> RedeployPass {
    redeployment_pass_from(specs1, specs2, side1, side2, zone1, zone2, objectives, board, 0, rules_epoch)
}

/// The book's rule text, the trace line's `rule` from `EPOCH_122_REDEPLOY_BOOK`.
pub const REDEPLOY_BOOK_RULE_TEXT: &str = "Re-Deployment: after all other units are deployed, remove up to two friendly units and deploy them again; players alternate, starting with the player that activates next";

/// Re-Deployment with players (3.6.1 army books, "Players alternate in placing Re-Deployment units, starting with the
/// player that activates next"): the sides still to answer, one entry per unit they may move. `carriers` are
/// `(side, max_units)` rows; a side's cap is its first carrier's (a second carrier adds nothing); side `first` opens.
/// `used` holds one entry per unit already deployed again (it takes that side's next turn), `passed` the sides that
/// passed (they have no turn left).
pub fn redeploy_turns(carriers: &[(i64, i64)], first: i64, used: &[i64], passed: &[i64]) -> Vec<i64> {
    let cap = |side| carriers.iter().find(|c| c.0 == side).map_or(0, |c| c.1.max(0));
    let order = if first == 2 { [2, 1] } else { [1, 2] };
    let mut turns: Vec<i64> = (0..cap(1).max(cap(2))).flat_map(|i| order.into_iter().filter(move |&s| cap(s) > i)).collect();
    for side in used {
        if let Some(i) = turns.iter().position(|t| t == side) { turns.remove(i); }
    }
    turns.retain(|t| !passed.contains(t));
    turns
}

/// What the side on turn moved before it asked to start again: one unit not yet deployed again is its placement
/// (`Ok(Some)`), nothing is no answer (`Ok(None)`); two units, or one already deployed again, are refused.
pub fn redeploy_move<'a>(moved: &'a [String], done: &[String]) -> Result<Option<&'a str>, &'static str> {
    match moved {
        [] => Ok(None),
        [one] if !done.contains(one) => Ok(Some(one)),
        _ => Err("move ONE unit that has not been deployed again"),
    }
}

/// Which units of a side may be removed and deployed again (3.6.1 army books, Re-Deployment: "you may remove up to two
/// friendly units from the table"): every living unit of the side standing on the table (placed, not set aside), in
/// list order, when the side holds the rule; empty otherwise. A unit holds the rule when it or a hero joined to it
/// carries it (`re_deploy`; the spec builder folds a joined hero's rules into its host).
pub fn redeploy_eligible(specs: &[UnitSpec], side: &SideDeploy) -> Vec<usize> {
    if redeploy_cap(specs) == 0 { return Vec::new(); }
    specs.iter().enumerate().filter_map(|(i, s)| {
        let placed = side.placements.iter().any(|p| p.key == s.key);
        (s.model_count > 0 && !s.ambush && !s.re_deployed && placed).then_some(i)
    }).collect()
}

/// How many units the side may re-deploy: the first living carrier's `max_units` (2 when the entry names none), 0 when
/// no living unit of the side holds the rule. One cap per side: a second carrier does not add two more.
pub fn redeploy_cap(specs: &[UnitSpec]) -> usize {
    specs.iter().find(|s| s.re_deploy && s.model_count > 0).map_or(0, |s| s.re_deploy_max_units.unwrap_or(2).max(0) as usize)
}

/// Who carries Re-Deployment for the unit `p` at `rules_epoch` (3.6.1 army books, Re-Deployment; the table asked this
/// through `NmlCore.redeploy_carrier` in place of its own registry walk): `(0, max_units)` when the unit itself
/// carries it, `(k + 1, max_units)` when its k-th ALIVE attached hero does (the `redeploy_carrier_of` order,
/// solo_controller.gd:8760-8762), `(-1, 0)` when none. The host leg is [`crate::unit::unit_rule_active`]; a hero leg
/// is the same read on a living joined hero's rule list under the army's book — a joined hero fields the army's book
/// (opr_army_manager.gd:2338-2363), so its `(system, faction)` keys are the host's, and
/// `Profile.attached_hero_rules` carries ALIVE heroes only, in attach order. The rule is the core's; the table only
/// packs the profile.
pub fn redeploy_carrier(reg: &mut crate::rules::Registries, p: &crate::state::Profile, rules_epoch: u32) -> (i64, i64) {
    use crate::rules::has_special_rule;
    const RULE: &str = "Re-Deployment";
    reg.set_rules_epoch(rules_epoch);
    if crate::unit::unit_rule_active(reg, p, RULE) {
        return (0, crate::unit::re_deployment_max_units_of(reg, p, rules_epoch));
    }
    // The table walks the heroes when the registry cannot answer for the unit (rules_registry.gd unit_rule_active:
    // own rule, or the faction/common primitive). The profile carries no per-hero faction, and every join shares the
    // host's army book, so the host's keys resolve the hero's list too.
    let map_gate = {
        let map = reg.rules_for(&p.game_system);
        map.empty || map.has_primitive(&p.faction_folder, RULE)
    };
    if map_gate {
        for (k, hero) in p.attached_hero_rules.iter().enumerate() {
            if has_special_rule(hero, RULE) {
                // Ungated read on purpose: `re_deployment_max_units_of` gates on the HOST's `unit_rule_active`
                // (unit.rs:6434) and would answer 0 for a hero carrier, while the table read the CARRIER's entry
                // ungated (`RulesRegistry.unit_param(carrier, ...)`, solo_controller.gd:8729).
                let max_units = {
                    let map = reg.rules_for(&p.game_system);
                    match map.lookup(&p.faction_folder, RULE) {
                        Some(e) => e.param_i("max_units", 2).max(0),
                        None => 2, // the table's own fallback (unit.rs:6439)
                    }
                };
                return (k as i64 + 1, max_units);
            }
        }
    }
    (-1, 0)
}

/// The unit's Scout flag as the Re-Deployment pass read it (`RulesRegistry.unit_rule_active(unit, "Scout")`,
/// solo_controller.gd:8668/8673): the own-rule read under the faction's primitive gate, exactly [`crate::unit::
/// unit_rule_active`]. Distinct from [`deploy_scout`] on purpose (that is `SoloController.unit_has_scout`'s item-grant
/// read); the pass used this one. The rule is the core's; the table only packs the profile.
pub fn redeploy_scout(reg: &mut crate::rules::Registries, p: &crate::state::Profile, rules_epoch: u32) -> bool {
    reg.set_rules_epoch(rules_epoch);
    crate::unit::unit_rule_active(reg, p, "Scout")
}

/// The rule facts one Re-Deployment query row needs (`SoloController.redeployment_pass`, solo_controller.gd:8668-8676):
/// the Scout flag, Strider / Flying, the book's skirmish chain, and the unit's Re-Deployment carrier. Every field is an
/// existing core read ([`redeploy_scout`], [`deploy_unit_kind`], [`redeploy_carrier`]); this only packs them behind one
/// door so the table reads no rule itself.
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize)]
pub struct RedeployUnitFacts {
    /// `RulesRegistry.unit_rule_active(unit, "Scout")`.
    pub scout: bool,
    /// Strider or Flying ([`deploy_unit_kind`]'s `ignores_terrain`).
    pub ignores_terrain: bool,
    /// The unit's book keeps a coherency chain of 6" or less ([`deploy_unit_kind`]'s `skirmish`).
    pub skirmish: bool,
    /// [`redeploy_carrier`]'s carrier: -1 nobody, 0 the unit itself, k >= 1 its k-th living attached hero.
    pub hero_index: i64,
    /// The carrier's book entry `max_units` (2 when the entry names none, 0 when nobody carries).
    pub max_units: i64,
}

/// The Re-Deployment row's rule facts of the unit `p` at `rules_epoch`, for `NmlCore.redeploy_unit_facts`.
pub fn redeploy_unit_facts(reg: &mut crate::rules::Registries, p: &crate::state::Profile, rules_epoch: u32) -> RedeployUnitFacts {
    let scout = redeploy_scout(reg, p, rules_epoch);
    let kind = deploy_unit_kind(reg, p, rules_epoch);
    let (hero_index, max_units) = redeploy_carrier(reg, p, rules_epoch);
    RedeployUnitFacts { scout, ignores_terrain: kind.ignores_terrain, skirmish: kind.skirmish, hero_index, max_units }
}

/// The rectangle a side's Re-Deployment scans keep to (`SoloController.redeployment_pass`, solo_controller.gd:8671-8674):
/// the recorded zone of the FIRST row of the side, in list order, that stands on the table and is not a Scout; the
/// supplied `fallback` (the full table) when no such row recorded one. A Scout's rectangle is its own extended band and
/// never the side's zone of record; a row without a rectangle recorded none.
pub fn redeploy_side_zone(specs: &[UnitSpec], side: &SideDeploy, row_zones: &[Option<Rect>], fallback: Rect) -> Rect {
    for (i, s) in specs.iter().enumerate() {
        if s.scout { continue; }
        if !side.placements.iter().any(|p| p.key == s.key) { continue; }
        if let Some(Some(zone)) = row_zones.get(i) { return *zone; }
    }
    fallback
}

/// [`redeployment_pass_from`] with each row's OPTIONAL recorded rectangle: the side's zone of record is
/// [`redeploy_side_zone`] of that side (first recorded non-Scout row on the table), `fallback1`/`fallback2` the supplied
/// full-table rectangle of each side. The table hands the rectangles over; which one a side scans in is the core's.
#[allow(clippy::too_many_arguments)]
pub fn redeployment_pass_from_row_zones(
    specs1: &[UnitSpec], specs2: &[UnitSpec], side1: &mut SideDeploy, side2: &mut SideDeploy,
    row_zones1: &[Option<Rect>], row_zones2: &[Option<Rect>], fallback1: Rect, fallback2: Rect,
    objectives: &[(f64, f64)], board: &Terrain, first_side: usize, rules_epoch: u32, limit: usize,
) -> RedeployPass {
    let zone1 = redeploy_side_zone(specs1, side1, row_zones1, fallback1);
    let zone2 = redeploy_side_zone(specs2, side2, row_zones2, fallback2);
    redeployment_pass_limited(specs1, specs2, side1, side2, &zone1, &zone2, objectives, board, first_side, rules_epoch, limit)
}

/// [`redeployment_pass`] with the side that activates next (`first_side` 0 = side 1, 1 = side 2). From
/// `EPOCH_122_REDEPLOY_BOOK` the book's law: each side holding the rule may re-place up to [`redeploy_cap`] of its
/// [`redeploy_eligible`] units, the sides alternate one unit at a time starting with `first_side`, and a side that finds
/// no unit worth moving is done while the other goes on. WHICH unit a side moves is a choice (the core's own pick for its
/// simulated games: the largest gain toward the nearest objective, first in list order on a tie, at least
/// `REDEPLOY_MIN_GAIN_IN`); the core owns who may be moved, how many and in which order. Below the epoch the table's
/// carrier-only pass, side 1 first.
#[allow(clippy::too_many_arguments)]
pub fn redeployment_pass_from(
    specs1: &[UnitSpec], specs2: &[UnitSpec], side1: &mut SideDeploy, side2: &mut SideDeploy,
    zone1: &Rect, zone2: &Rect, objectives: &[(f64, f64)], board: &Terrain, first_side: usize, rules_epoch: u32,
) -> RedeployPass {
    redeployment_pass_limited(specs1, specs2, side1, side2, zone1, zone2, objectives, board, first_side, rules_epoch, usize::MAX)
}

/// [`redeployment_pass_from`] that re-places at most `limit` units in this call: the table's alternation with a player
/// asks for one at a time, marking what already moved (`UnitSpec::re_deployed`).
#[allow(clippy::too_many_arguments)]
fn redeployment_pass_limited(
    specs1: &[UnitSpec], specs2: &[UnitSpec], side1: &mut SideDeploy, side2: &mut SideDeploy,
    zone1: &Rect, zone2: &Rect, objectives: &[(f64, f64)], board: &Terrain, first_side: usize, rules_epoch: u32, limit: usize,
) -> RedeployPass {
    let mut out = RedeployPass::default();
    if !rule_on(rules_epoch, EPOCH_33_REDEPLOYMENT) { return out; } // below: the choice stays table-side
    let specs = [specs1, specs2];
    let zones = [*zone1, *zone2];
    let sides = [side1, side2];
    // The post-deploy truth every scan measures against (:9793-9799): every
    // placed unit of BOTH sides, centre + unit-max radius (the
    // `_deploy_footprint_radius(ou)` of :9799, the FIXED-cols twin).
    let mut occ: Vec<(usize, String, Occupied)> = Vec::new();
    for side in 0..2 {
        for p in &sides[side].placements {
            if let Some(s) = specs[side].iter().find(|s| s.key == p.key) {
                let br = deploy_base_radius_of(s);
                let n = s.model_count.max(0) as usize;
                let radius = s.block.as_ref().map_or_else(|| deploy_footprint_radius(n, br), BlockSpec::reach_m);
                occ.push((side, p.key.clone(), Occupied { pos: p.spot, radius }));
            }
        }
    }
    if rule_on(rules_epoch, EPOCH_122_REDEPLOY_BOOK) {
        let mut pool = [redeploy_eligible(specs[0], sides[0]), redeploy_eligible(specs[1], sides[1])];
        let mut left = [0, 1].map(|side| if pool[side].is_empty() { 0 } else {
            redeploy_cap(specs[side]).saturating_sub(specs[side].iter().filter(|s| s.re_deployed).count())
        });
        let mut turn = first_side.min(1);
        let mut stays: Vec<DeployEvent> = Vec::new();
        while (left[0] > 0 || left[1] > 0) && out.re_placed.len() < limit {
            // a limited call is one side's turn of the table's alternation: the other side is not asked in it
            if limit < usize::MAX && turn != first_side.min(1) { break; }
            if left[turn] > 0 {
                let mut best: Option<(usize, (f64, f64), f64)> = None;
                for &ci in &pool[turn] {
                    let Some(p) = sides[turn].placements.iter().find(|p| p.key == specs[turn][ci].key) else { continue };
                    let (s, mut stayed) = (&specs[turn][ci], false);
                    // every other unit's own bases, as it stands now: the mover is not among them
                    let others: Vec<JudgedBase> = (0..2).filter(|_| s.block.is_some()).flat_map(|k| {
                        sides[k].placements.iter().filter(move |o| k != turn || o.key != s.key)
                            .filter_map(move |o| specs[k].iter().find(|x| x.key == o.key).map(|x| judged_at(x, &o.models, rules_epoch)))
                    }).flatten().collect();
                    let scan = redeploy_scan(s, turn, p.spot, &zones[turn], specs[1 - turn], &occ, objectives, board, rules_epoch, &others, &mut stayed);
                    if stayed && !stays.iter().any(|e| e.unit == s.key) {
                        stays.push(stays_event(&s.key, REDEPLOY_BOOK_RULE_TEXT, p.spot));
                    }
                    if let Some((spot, gain_in)) = scan {
                        if best.is_none_or(|b| gain_in > b.2) { best = Some((ci, spot, gain_in)); }
                    }
                }
                match best {
                    None => left[turn] = 0, // nothing worth moving: this side is done
                    Some((ci, spot, gain_in)) => {
                        redeploy_apply(&specs[turn][ci], turn, spot, gain_in, sides[turn], &mut occ, &mut out, REDEPLOY_BOOK_RULE_TEXT, rules_epoch);
                        pool[turn].retain(|&x| x != ci);
                        left[turn] -= 1;
                    }
                }
            }
            turn = 1 - turn;
        }
        // a later turn may still have found the unit a spot: only those that never moved are logged as staying
        stays.retain(|e| !out.re_placed.iter().any(|r| r.key == e.unit));
        out.events.extend(stays);
        return out;
    }
    for side in 0..2 {
        // (solo_controller.gd:9768-9777) — list order, the five filters.
        let carriers: Vec<usize> = specs[side].iter().enumerate().filter_map(|(i, s)| {
            let placed = sides[side].placements.iter().any(|p| p.key == s.key);
            (s.re_deploy && s.model_count > 0 && !s.ambush && placed).then_some(i)
        }).collect();
        if carriers.is_empty() { continue; }
        let max_units = specs[side][carriers[0]].re_deploy_max_units.unwrap_or(2) as usize; // (:9778)
        let mut moved = 0usize;
        for &ci in &carriers {
            if moved >= max_units { break; } // (:9780-9782)
            let s = &specs[side][ci];
            let Some(cur) = sides[side].placements.iter().find(|p| p.key == s.key).map(|p| p.spot) else { continue };
            let Some((spot, gain_in)) = redeploy_scan(s, side, cur, &zones[side], specs[1 - side], &occ, objectives, board, rules_epoch, &[], &mut false) else { continue };
            redeploy_apply(s, side, spot, gain_in, sides[side], &mut occ, &mut out, REDEPLOY_RULE_TEXT, rules_epoch);
            moved += 1;
        }
    }
    out
}

/// One unit's re-deployment scan: the best spot in its zone of record and the gain in inches toward the nearest
/// objective, `None` when no spot exists or the gain is below `REDEPLOY_MIN_GAIN_IN`.
/// `chosen` of a move that has nowhere to set its block down.
pub const STAYS_CHOSEN: &str = "stays where it is";

/// The log line of a late move that has nowhere to set its block down.
fn stays_event(key: &str, rule: &str, at: (f64, f64)) -> DeployEvent {
    DeployEvent {
        kind: "deploy".into(), unit: key.into(), rule: rule.into(), chosen: STAYS_CHOSEN.into(),
        why: "no spot worth the move is one the block may stand on".into(),
        data: DeployEventData { x_m: at.0, z_m: at.1, gain_in: 0.0 },
    }
}

#[allow(clippy::too_many_arguments)]
fn redeploy_scan(
    s: &UnitSpec, side: usize, cur: (f64, f64), zone: &Rect, other_specs: &[UnitSpec], occ: &[(usize, String, Occupied)],
    objectives: &[(f64, f64)], board: &Terrain, rules_epoch: u32, others: &[JudgedBase], stayed: &mut bool,
) -> Option<((f64, f64), f64)> {
    // The zone of record (:9784): the side zone; a scout's the epoch's
    // extended band (:9432-9435 rebinds it before :9496 stores it).
    let end = zone.end();
    let forward_y = if zone.pos.1.abs() < end.1.abs() { zone.pos.1 } else { end.1 };
    // a block is asked of the rectangle recorded as its own, a Scout's band included; else of the side's zone
    let side_zone = || if s.scout { scout_extended_zone_at(zone, forward_y, rules_epoch) } else { *zone };
    let zone_of = s.block.as_ref().and(s.zone).unwrap_or_else(side_zone);
    let base_r = deploy_base_radius_of(s);
    let n = s.model_count.max(0) as usize;
    // a regiment is re-placed as the block it deployed as (`BlockSpec`), any other unit as its loose grid
    let (footprint, radius) = s.block.as_ref().map_or_else(|| (&s.footprint, deploy_footprint_radius(n, base_r)), |b| (&b.cells, b.reach_m()));
    // Strider/Flying pick the flying blocked law (:9788-9789); the twin
    // binds the board once — :9790-9791's invalid-Callable fallback has
    // no twin counterpart.
    let blocked = |p: (f64, f64)| spot_blocked(board, p, s.ignores_terrain, radius, footprint, base_r);
    // Occupied = every OTHER on-table unit, both sides, CURRENT truth
    // (:9792-9799), the unit itself excluded.
    let mut occ_view: Vec<Occupied> = occ.iter().filter(|(os, ok, _)| !(os == &side && ok == &s.key)).map(|(_, _, o)| *o).collect();
    // UX-13: a re-deployed Scout keeps the gap; no fallback (optional re-placement).
    if s.scout && rule_on(rules_epoch, EPOCH_73_V36) {
        for (os, ok, o) in occ {
            let scout = other_specs.iter().any(|x| &x.key == ok && x.scout);
            if os != &side && !scout {
                occ_view.push(Occupied { pos: o.pos, radius: o.radius + SCOUT_GAP_IN * 0.0254 });
            }
        }
    }
    // The table's scan (:9800): step 0.025 (DEPLOY_SPOT_STEP_M), probe =
    // the unit-max radius (folded into the closure like
    // deploy_place_id), no forward bias — #930's `vanguard_free_place`
    // scan law with its own deterministic tie-break (strict `<`, first
    // minimum in scan order).
    // `v2_dist` in `nd`: f32 distance at the Vector2 boundary followed by the AI's 3" gain gate.
    let nd = |p: (f64, f64)| objectives.iter().map(|o| v2_dist(p, *o)).fold(f64::INFINITY, f64::min);
    let gain = |p: (f64, f64)| (nd(cur) - nd(p)) / 0.0254;
    let spot = if let Some(b) = &s.block {
        let mut spots = Vec::new();
        each_spot(&zone_of, &occ_view, radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, &mut |p| {
            if gain(p) >= REDEPLOY_MIN_GAIN_IN {
                spots.push((nearest_objective_distance(p, objectives, &zone_of), p));
            }
        });
        let mut gainful = false;   // a spot worth the move exists, free or not: then staying is worth a line
        each_spot(&zone_of, &[], radius, &|_| false, DEPLOY_SPOT_STEP_M, footprint, base_r, &mut |p| gainful |= gain(p) >= REDEPLOY_MIN_GAIN_IN);
        let found = first_standing(spots, &|p| {
            let models = place_deployed_models(p, b.models.len(), &b.models, rules_epoch);
            unit_may_stand(s, &models, others, board, s.zone, &s.shapes, rules_epoch)
        });
        *stayed = gainful && found.is_none();
        found?
    } else {
        best_spot(&zone_of, objectives, &occ_view, radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, f64::INFINITY)
    };
    if spot.0.is_infinite() { return None; }
    let gain_in = gain(spot);
    (gain_in >= REDEPLOY_MIN_GAIN_IN).then_some((spot, gain_in))
}

/// Re-place one unit at `spot`: `_place_unit_at` (:9808) moves the spot AND the fixed-grid models, the occupied truth
/// follows, and one trace line (the rules-must-log law) plus the re-place row are written.
#[allow(clippy::too_many_arguments)]
fn redeploy_apply(
    s: &UnitSpec, side: usize, spot: (f64, f64), gain_in: f64, deploy: &mut SideDeploy,
    occ: &mut [(usize, String, Occupied)], out: &mut RedeployPass, rule: &str, rules_epoch: u32,
) {
    let Some(pl) = deploy.placements.iter_mut().find(|p| p.key == s.key) else { return };
    let cur = pl.spot;
    pl.spot = spot;
    pl.models = place_deployed_models(spot, s.model_count.max(0) as usize, s.block.as_ref().map_or(&s.footprint, |b| &b.models), rules_epoch);
    for o in occ.iter_mut() { if o.0 == side && o.1 == s.key { o.2.pos = spot; } }
    // `snappedf(gain_in, 0.1)` (:9812) — Godot's nearest-multiple snap.
    let gain_snapped = (gain_in / 0.1 + 0.5).floor() * 0.1;
    out.events.push(DeployEvent {
        kind: "deploy".into(), unit: s.key.clone(), rule: rule.into(),
        chosen: format!("re-placed {:.1}\" nearer a marker", gain_in),
        why: "counter-deploy at game start".into(),
        data: DeployEventData { x_m: spot.0, z_m: spot.1, gain_in: gain_snapped },
    });
    out.re_placed.push(Redeployed { side: side as i64 + 1, key: s.key.clone(), from: cur, to: spot, gain_in });
}
// ---- the SETTLE pass (NML-1152 step 6b): `deploy_finish` →
// `resolve_deploy_overlaps`, 4 Gauss-Seidel
// sweeps over every on-table unit: (a) separate the unit's OWN bases to
// contact, (b) shift the WHOLE unit rigidly out of every other unit's bases
// (wall-clamped), per-model projected out of forbidden rest, (c) re-separate
// own, (d) minimal whole-unit re-shift into the recorded zone. Step 6c: every
// model carries its TRUE base shape — `shape_for_model`'s ROUND/OVAL law
// (separation_checker.gd:267-279) at the model's Tough scale, the host's
// models first then each attached hero's (`_deploy_models` :10239-10245).
// Godot's Vector2 is f32 (real_t) while GDScript scalars are f64 — centres and
// the resultant accumulate in f32, radii and edge gaps in f64, narrowed at
// every Vector2 boundary, exactly like the table.

/// `OPRApiClient._base_size_from_tough` (opr_api_client.gd:704-715) — the base
/// long edge (mm) a model's Tough alone justifies. 0 = normal infantry.
pub fn base_size_from_tough(tough: i64) -> f64 {
    if tough >= 18 {
        150.0
    } else if tough >= 12 {
        120.0
    } else if tough >= 9 {
        80.0
    } else if tough >= 6 {
        60.0
    } else if tough >= 3 {
        40.0
    } else {
        0.0
    }
}

/// One model's settle geometry: `SeparationChecker.shape_for_model`
/// (separation_checker.gd:267-279) at the group's Tough scale
/// (`OPRArmyManager.model_base_long_mm`, opr_army_manager.gd:1459-1460 — the
/// unit base vs the Tough-justified edge, never smaller) and the unit's deploy
/// yaw. Round reads the long edge (base_size_round); oval keeps w×d.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SettleShapeGeom {
    pub oval: bool,
    /// A regiment block's square/rectangular base: true w x d extents, not a round disc.
    pub square: bool,
    pub radius: f64,
    pub semi_x: f64,
    pub semi_z: f64,
    pub yaw: f32,
}

impl SettleShapeGeom {
    fn build(is_oval: bool, w_mm: i64, d_mm: i64, tough: i64, yaw: f64) -> Self {
        Self::build_kind(is_oval, false, w_mm, d_mm, tough, yaw)
    }

    fn build_kind(is_oval: bool, square: bool, w_mm: i64, d_mm: i64, tough: i64, yaw: f64) -> Self {
        let long = (w_mm.max(d_mm)) as f64;
        let scale = if square { 1.0 } else { long.max(base_size_from_tough(tough)) / long.max(1.0) };
        let (oval, radius, semi_x, semi_z) = if square {
            (false, 0.0, w_mm as f64 / 2000.0, d_mm as f64 / 2000.0)
        } else if is_oval {
            (true, 0.0, (w_mm as f64 / 2.0) * 0.001 * scale, (d_mm as f64 / 2.0) * 0.001 * scale)
        } else {
            (false, long / 2.0 * 0.001 * scale, 0.0, 0.0)
        };
        SettleShapeGeom { oval, square, radius, semi_x, semi_z, yaw: yaw as f32 }
    }

    /// `BaseShape.bounding_radius` (separation_checker.gd:137-140); a square/rect base's corner distance.
    fn bounding_radius(&self) -> f64 {
        if self.square || self.oval {
            return (self.semi_x * self.semi_x + self.semi_z * self.semi_z).sqrt();
        }
        self.radius
    }

    /// Half extents along world x and z for the zone rectangle: a square's turned rectangle, otherwise its bounding
    /// radius.
    fn zone_extent_m(&self) -> (f64, f64) {
        if self.square {
            let (s, c) = f64::from(self.yaw).sin_cos();
            (c.abs() * self.semi_x + s.abs() * self.semi_z, s.abs() * self.semi_x + c.abs() * self.semi_z)
        } else {
            let r = self.bounding_radius();
            (r, r)
        }
    }

    /// Whether the whole base lies in the catalog zone `shapes`: a square by its four corners, otherwise its bounding
    /// circle.
    fn shape_holds(&self, center: (f64, f64), shapes: &[Zone]) -> bool {
        if self.square {
            crate::terrain::obb_edges_m([center.0, center.1], [self.semi_x, self.semi_z], f64::from(self.yaw))
                .iter()
                .all(|&(p, _)| zones_contain(shapes, (p[0], p[1])))
        } else {
            zones_contain_base(shapes, center, self.bounding_radius())
        }
    }

    fn settle_shape(&self, center: [f32; 2]) -> SettleShape {
        SettleShape {
            center,
            y_in: 0.0,
            oval: self.oval,
            square: self.square,
            radius: self.radius,
            semi_x: self.semi_x,
            semi_z: self.semi_z,
            yaw: self.yaw,
        }
    }
}

impl SettleUnit {
    /// The unit's live bases for the coherency gates. From `EPOCH_128_DEPLOY_COHERENCY_HEIGHT` each stands at the surface
    /// under its centre (GF p.12: a different elevation links at 3"); below it every base is at 0, the flat rule.
    fn coherency_shapes(&self, board: &Terrain, rules_epoch: u32) -> Vec<SettleShape> {
        let lifted = rule_on(rules_epoch, EPOCH_128_DEPLOY_COHERENCY_HEIGHT);
        let at = |m: [f32; 2]| crate::sight::surface_y_m(board, [m[0] as f64, m[1] as f64], rules_epoch) / crate::IN2M;
        let shape = |(m, g): (&[f32; 2], &SettleShapeGeom)| SettleShape { y_in: if lifted { at(*m) } else { 0.0 }, ..g.settle_shape(*m) };
        self.models.iter().zip(&self.geoms).map(shape).collect()
    }
}

/// GF p.11 links a pair at 1" edge to edge; p.12 CLIMBABLE TERRAIN allows 3" to models at different elevations (heights
/// more than 1" apart: short terrain up to 1" is ignored). Flat bases (`y_in` 0) always read 1".
fn coherency_linked(a: &SettleShape, b: &SettleShape) -> bool {
    let limit = if (a.y_in - b.y_in).abs() > COHERENCY_ELEVATION_IN { COHERENCY_ELEVATED_LINK_IN } else { COHERENCY_LINK_IN };
    edge_distance_in(a, b) <= limit
}

/// Per-model settle geometry for one spec, expanded in `_deploy_models` order
/// (:10239-10245 — host models first, then each attached hero's).
pub fn settle_shape_geoms(spec: &UnitSpec, rules_epoch: u32) -> Vec<SettleShapeGeom> {
    settle_shape_geoms_blocks(spec, rules_epoch, &[])
}

/// `settle_shape_geoms` with the per-model block numbers (`blocks` shorter = -1): a non-negative number marks a
/// regiment block's square/rectangular base, shared by the block's own models and its joined Heroes.
pub fn settle_shape_geoms_blocks(spec: &UnitSpec, rules_epoch: u32, blocks: &[i64]) -> Vec<SettleShapeGeom> {
    let mut out = Vec::new();
    let turn = f64::from(crate::geom::base_turn(spec.facing_rad as f32, rules_epoch));
    let mut i = 0;
    for g in &spec.model_shapes {
        for _ in 0..g.n {
            let square = blocks.get(i).copied().unwrap_or(-1) >= 0;
            let yaw = if square { spec.facing_rad } else { turn };
            out.push(SettleShapeGeom::build_kind(g.is_oval, square, g.w_mm, g.d_mm, g.tough, yaw));
            i += 1;
        }
    }
    out
}

/// `solo_controller.gd:_deploy_base_radius` (:10263-10267): the largest
/// bounding radius among the unit's deployment models (host + attached
/// heroes), floored at `SeparationChecker.DEFAULT_BASE_RADIUS_M` (0.016) —
/// the scalar the footprint/ladder law consumes.
pub fn deploy_base_radius_of(spec: &UnitSpec) -> f64 {
    if let Some(b) = &spec.block {
        return b.corner_m; // square bases: the circle through the corners
    }
    let mut r = 0.016f64;
    for g in &spec.model_shapes {
        r = r.max(SettleShapeGeom::build(g.is_oval, g.w_mm, g.d_mm, g.tough, spec.facing_rad).bounding_radius());
    }
    r
}

/// One on-table unit during the settle: live model centres (f32, the
/// `Vector3.global_position` boundary), each model's base geometry (same
/// order as `models`), its recorded containment zone (`_deploy_zone_of` —
/// the side zone, the scout's extended band for scouts; Vanguard pushes
/// erase it, :9159 — corpus-inert).
#[derive(Debug, Clone)]
pub struct SettleUnit {
    pub models: Vec<[f32; 2]>,
    pub geoms: Vec<SettleShapeGeom>,
    pub zone: Rect,
    /// The unit's Strider/Flying law (:9246 picks the coherency repair's
    /// blocked variant from it) — `UnitSpec.ignores_terrain`'s predicate.
    pub flying: bool,
    /// The unit's deploy footprint — the reform's per-model grid offsets
    /// (`deploy_footprint_offsets`) the post-repair boxed re-check consumes
    /// (DEPLOYCOH). Empty for a single-model unit.
    pub footprint: Vec<(f64, f64)>,
    /// The catalog zone shape the unit was deployed under (a phased Attack & Defend mission's disc / band / polygon,
    /// `DeploymentCatalog.zone_shapes`); empty = the `zone` rectangle alone. Every whole base must stay inside it.
    pub shapes: Vec<Zone>,
    /// The unit's coherency span in inches (its rules book chain: 6" for AoF: Skirmish, 9" otherwise); the repair and
    /// the verdict hold the unit to it. The pregame pipeline (gf corpus) passes `COHERENCY_CHAIN_IN`.
    pub chain_in: f64,
    /// One block number per model (`deploy_settle` query `blocks`): models sharing a non-negative number form one
    /// rigid regiment block (host and joined Heroes); -1 is a loose model. Empty = every model loose.
    pub blocks: Vec<i64>,
}

/// A base for the settle math: f32 centre (Vector2), f64 extents (the
/// BaseShape's Variant floats), f32 yaw.
#[derive(Debug, Clone, Copy)]
struct SettleShape {
    center: [f32; 2],
    /// The height the model stands at, inches (`sight::surface_y_m`); 0 below `EPOCH_128_DEPLOY_COHERENCY_HEIGHT`.
    y_in: f64,
    oval: bool,
    square: bool,
    radius: f64,
    semi_x: f64,
    semi_z: f64,
    yaw: f32,
}

impl SettleShape {
    fn bounding_radius(&self) -> f64 {
        if self.square || self.oval {
            return (self.semi_x * self.semi_x + self.semi_z * self.semi_z).sqrt();
        }
        self.radius
    }

    /// `SeparationChecker._min_extent` (:331-334).
    fn min_extent(&self) -> f64 {
        if !self.oval {
            return self.radius;
        }
        self.semi_x.min(self.semi_z)
    }

    fn as_judged(&self) -> JudgedBase {
        JudgedBase {
            pos: (self.center[0] as f64, self.center[1] as f64),
            radius: self.radius,
            oval: self.oval,
            semi_x: self.semi_x,
            semi_z: self.semi_z,
            yaw: self.yaw,
            square: self.square,
        }
    }
}

/// `SeparationChecker._support_extent` (:307-319) — distance (metres) from the
/// shape's centre to its boundary along unit-direction `dir`: round exact;
/// oval the ellipse support, `dir.rotated(yaw)` computed in f32 (Vector2 is
/// real_t — the angle narrows BEFORE the f32 sin/cos), then the formula in f64
/// with the table's left-to-right product order.
fn support_extent(shape: &SettleShape, dir: [f32; 2]) -> f64 {
    if !shape.oval {
        return shape.radius;
    }
    let ang = shape.yaw;
    let (sn, c) = (ang.sin(), ang.cos());
    let lx = (dir[0] * c - dir[1] * sn) as f64;
    let ly = (dir[0] * sn + dir[1] * c) as f64;
    let a = shape.semi_x;
    let b = shape.semi_z;
    let denom = ((b * b * lx) * lx + (a * a * ly) * ly).sqrt();
    if denom < 0.00001 {
        return (a + b) * 0.5;
    }
    (a * b) / denom
}

/// `SeparationChecker._edge_distance_meters` (:290-302) + `edge_distance`
/// (:147-150): round-round exact (:294-295); oval-involved via centre-line
/// support witnesses (:297-302, concentric fallback −min extent :300) — no
/// RECT branch exists (`shape_for_model` has none). Vector2 f32 centres and
/// direction, f64 extents, ÷ INCHES_TO_METERS → inches, f64.
/// For an oval the centre-line measure can leave up to about one millimetre of
/// overlap beside a 60x35 oval still positive; every loose gap uses this measure.
fn edge_distance_in(a: &SettleShape, b: &SettleShape) -> f64 {
    if a.square || b.square {
        return a.as_judged().gap_in(&b.as_judged(), crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE);
    }
    if !a.oval && !b.oval {
        let (dx, dy) = (a.center[0] - b.center[0], a.center[1] - b.center[1]);
        return (((dx * dx + dy * dy).sqrt()) as f64 - a.radius - b.radius) / 0.0254;
    }
    let dx = b.center[0] - a.center[0];
    let dy = b.center[1] - a.center[1];
    let center_dist = (dx * dx + dy * dy).sqrt();
    if (center_dist as f64) < 0.00001 {
        return -a.min_extent().min(b.min_extent());
    }
    let dir = [dx / center_dist, dy / center_dist];
    (center_dist as f64 - support_extent(a, dir) - support_extent(b, [-dir[0], -dir[1]])) / 0.0254
}

/// UX-13: edge-to-edge inches to the nearest placed non-Scout enemy model; UX-14 reuses this.
pub(crate) fn scout_enemy_gap_in(
    spot: (f64, f64), footprint: &[(f64, f64)], base_r: f64, enemy: &[Occupied],
) -> f64 {
    let one = [(0.0f64, 0.0f64)];
    let offs: &[(f64, f64)] = if footprint.is_empty() { &one } else { footprint };
    let round = |c: (f64, f64), r: f64| SettleShape {
        center: [c.0 as f32, c.1 as f32], y_in: 0.0, oval: false, square: false, radius: r, semi_x: 0.0, semi_z: 0.0, yaw: 0.0,
    };
    let mut best = f64::INFINITY;
    for o in offs {
        for e in enemy {
            best = best.min(edge_distance_in(&round((spot.0 + o.0, spot.1 + o.1), base_r), &round(e.pos, e.radius)));
        }
    }
    best
}

/// UX-12 (`EPOCH_73_V36`): the Scout band's depth in inches — 9" from the
/// rules 3.6 epoch on, 12" below it (`SoloController.scout_band_in`).
pub fn scout_band_in(rules_epoch: u32) -> f64 {
    if rule_on(rules_epoch, EPOCH_73_V36) { 9.0 } else { 12.0 }
}

/// B9: the Scout band below the rules 3.6 epoch (12"), for callers that carry
/// no epoch; `scout_extended_zone_at` is the epoch-aware band.
pub fn scout_extended_zone(zone: &Rect, forward_y: f64) -> Rect {
    scout_extended_zone_at(zone, forward_y, EPOCH_72_PLAYTEST_RULES)
}

/// B9: the deployment zone extended toward the table centre by the epoch's
/// Scout band (`scout_band_in`) — solo_controller.gd `scout_extended_zone`
/// (Rect2 ctor + Vector2 size add f32).
pub fn scout_extended_zone_at(zone: &Rect, forward_y: f64, rules_epoch: u32) -> Rect {
    let ext = scout_band_in(rules_epoch) * 0.0254;
    let e = zone.end();
    if (forward_y - e.1).abs() < (forward_y - zone.pos.1).abs() {
        Rect::new(zone.pos.0, zone.pos.1, zone.size.0, zone.size.1 + ext)
    } else {
        Rect::new(zone.pos.0, zone.pos.1 - ext, zone.size.0, zone.size.1 + ext)
    }
}

/// UX-13 (`EPOCH_73_V36`): the Scout gap in inches to enemy units that are not
/// Scouts - 9" from the rules 3.6 epoch on, none below it (`deploy_break`'s limit).
pub fn scout_gap_in(rules_epoch: u32) -> f64 {
    if rule_on(rules_epoch, EPOCH_73_V36) { 9.0 } else { 0.0 }
}

/// The zone the deployment finish (`deploy_settle`) holds a freshly placed AI
/// unit to: none for a Vanguard unit the placement pushed ahead (it may stand
/// outside its zone), the epoch's Scout band zone for a Scout (a rectangle, no
/// catalog shape), else the side's zone under its catalog shape. Returns
/// `(rect, shaped)`. In f32 like the table's `Rect2`: the band grows from the
/// zone edge nearer the table centre.
pub fn placed_containment(zone: [f32; 4], scout: bool, pushed: bool, rules_epoch: u32) -> Option<([f32; 4], bool)> {
    if pushed {
        return None;
    }
    if !scout {
        return Some((zone, true));
    }
    let (y, h) = (zone[1], zone[3]);
    let end = y + h;
    let forward = f64::from(if f64::from(y).abs() < f64::from(end).abs() { y } else { end });
    let ext = (scout_band_in(rules_epoch) * 0.0254) as f32;
    if (forward - f64::from(end)).abs() < (forward - f64::from(y)).abs() {
        Some(([zone[0], y, zone[2], h + ext], false))
    } else {
        Some(([zone[0], y - ext, zone[2], h + ext], false))
    }
}

/// The enemy bases the Scout gap is measured to ("over 9" away from non-Scout
/// enemy units", GF / AoF 3.6): a base of a Scout unit, of a unit in reserve or
/// of a unit off the table does not count. `facts[k]` = `[scout, reserved,
/// off_table]` of base k's unit; returns the kept indices.
pub fn scout_gap_foes(facts: &[[bool; 3]]) -> Vec<usize> {
    facts.iter().enumerate().filter(|(_, f)| !f.iter().any(|&b| b)).map(|(k, _)| k).collect()
}

/// `SeparationResolver` constants (separation_resolver.gd:46-59).
const RESOLVE_EPSILON_IN: f64 = 0.01;
const MAX_OVERLAP_ITERATIONS: usize = 24;
const ESCAPE_SCAN_DIRECTIONS: usize = 24;
/// `SeparationZone.EPSILON_M` (separation_zone.gd:44) squared, f32 like the
/// `length_squared` it is compared against.
const SEP_EPSILON_M2: f32 = 1.0e-10;

/// `SeparationResolver.resolve_overlaps` (separation_resolver.gd:98-128): the
/// item is RIGID — every relaxation step translates ALL its shapes by one
/// f32 Vector2 — so the returned translation applies to the caller's own
/// copy. Resultant of penetration vectors (inches, f32 accumulation) ×
/// INCHES_TO_METERS per step; ≤ 24 iterations; the symmetric-wedge case
/// (resultant cancels, overlap remains) breaks to the escape scan; the scan
/// also runs after a completed non-clearing loop. Returns the total applied
/// translation (metres, f32 components).
fn resolve_overlaps(item: &mut [SettleShape], obstacles: &[SettleShape]) -> [f32; 2] {
    if item.is_empty() || obstacles.is_empty() {
        return [0.0, 0.0];
    }
    let mut applied = [0.0f32, 0.0];
    for _ in 0..MAX_OVERLAP_ITERATIONS {
        let mut resultant = [0.0f32, 0.0];
        let mut deepest = 0.0f64;
        for s in item.iter() {
            for o in obstacles {
                let overlap = -edge_distance_in(s, o);
                if overlap <= RESOLVE_EPSILON_IN {
                    continue;
                }
                let mut axis = [s.center[0] - o.center[0], s.center[1] - o.center[1]];
                if axis[0] * axis[0] + axis[1] * axis[1] < SEP_EPSILON_M2 {
                    axis = [1.0, 0.0]; // Vector2.RIGHT — concentric escape axis
                }
                let len = (axis[0] * axis[0] + axis[1] * axis[1]).sqrt();
                let ov = overlap as f32; // Vector2 * float narrows the scalar
                resultant[0] += axis[0] / len * ov;
                resultant[1] += axis[1] / len * ov;
                deepest = deepest.max(overlap);
            }
        }
        if deepest <= RESOLVE_EPSILON_IN {
            return applied; // cleared
        }
        let rlen = (resultant[0] * resultant[0] + resultant[1] * resultant[1]).sqrt() as f64;
        if rlen < RESOLVE_EPSILON_IN {
            break; // symmetric wedge — the escape scan takes over
        }
        let step = [resultant[0] * 0.0254, resultant[1] * 0.0254];
        for s in item.iter_mut() {
            s.center[0] += step[0];
            s.center[1] += step[1];
        }
        applied[0] += step[0];
        applied[1] += step[1];
    }
    let esc = escape_to_clear(item, obstacles);
    applied[0] += esc[0];
    applied[1] += esc[1];
    applied
}

/// `SeparationResolver._travel_to_clear_along` (:156-170): the smallest slide
/// along unit direction `u` that clears every pair on BOUNDING circles — per
/// pair the quadratic's upper root, max across pairs. f32 centre math, f64
/// travel.
fn travel_to_clear_along(item: &[SettleShape], obstacles: &[SettleShape], u: [f32; 2]) -> f64 {
    let mut travel = 0.0f64;
    for s in item {
        for o in obstacles {
            let r_sum = s.bounding_radius() + o.bounding_radius();
            let (ex, ey) = (s.center[0] - o.center[0], s.center[1] - o.center[1]);
            let e_len_sq = (ex * ex + ey * ey) as f64;
            if e_len_sq >= r_sum * r_sum {
                continue;
            }
            let e_dot_u = (ex * u[0] + ey * u[1]) as f64;
            let disc = e_dot_u * e_dot_u - e_len_sq + r_sum * r_sum;
            let t_pair = -e_dot_u + disc.max(0.0).sqrt();
            travel = travel.max(t_pair);
        }
    }
    travel
}

/// `SeparationResolver._escape_to_clear` (:136-150): scan 24 directions, take
/// the one needing the least travel, translate the item there. Returns the
/// step (metres) — ZERO when already clear.
fn escape_to_clear(item: &mut [SettleShape], obstacles: &[SettleShape]) -> [f32; 2] {
    let (mut best_dir, mut best_travel) = ([0.0f32, 0.0], f64::INFINITY);
    for k in 0..ESCAPE_SCAN_DIRECTIONS {
        let ang = std::f64::consts::TAU * k as f64 / ESCAPE_SCAN_DIRECTIONS as f64;
        let u = [ang.cos() as f32, ang.sin() as f32]; // Vector2 ctor narrows
        let travel = travel_to_clear_along(item, obstacles, u);
        if travel < best_travel {
            best_travel = travel;
            best_dir = u;
        }
    }
    // also true for NaN: a NaN travel is no travel
    #[allow(clippy::neg_cmp_op_on_partial_ord)]
    if !(best_travel > 0.0) || best_travel == f64::INFINITY {
        return [0.0, 0.0];
    }
    let step = [best_dir[0] * best_travel as f32, best_dir[1] * best_travel as f32];
    for s in item.iter_mut() {
        s.center[0] += step[0];
        s.center[1] += step[1];
    }
    step
}

/// `_world_forbidden` (solo_controller.gd:6790-6800): (i) terrain —
/// `TerrainRules.base_in_terrain` (:108-122): the base CENTRE plus a 16-point
/// ring at the base edge, `is_forbidden_rest` = CONTAINER only
/// (terrain_rules.gd:80-88; the ring offset narrows at the Vector3 ctor);
/// (ii) wall segments at `radius + WALL_REST_CLEARANCE_M` (0.002 m,
/// solo_controller.gd:6775) — `MovementPlanner.point_seg_distance` called with
/// world-metre walls, so the metre EPS applies (the planner helper is
/// frame-free; `point_seg_distance_in` with in2m = 1 reproduces it). Pub for
/// the step-6e test's tray-inertness assert (tray rows must sit off forbidden
/// rest — the finish sweeps walk tray units too).
pub fn world_forbidden(board: &Terrain, walls: &[WallSeg], p: (f64, f64), r: f64) -> bool {
    let on_container = |q: [f32; 2]| board.type_at([q[0], 0.0, q[1]]) == CONTAINER;
    if on_container([p.0 as f32, p.1 as f32]) {
        return true;
    }
    if r > 0.0
        && (0..16).any(|k| {
            let ang = std::f64::consts::TAU * k as f64 / 16.0;
            let e = [(p.0 as f32) + (ang.cos() * r) as f32, (p.1 as f32) + (ang.sin() * r) as f32];
            on_container(e)
        })
    {
        return true;
    }
    let q = [p.0 as f32, p.1 as f32];
    walls.iter().any(|w| {
        (point_seg_distance_in(q, w[0], w[1], 1.0) as f64) <= r + 0.002
    })
}

/// `resolve_deploy_overlaps_fixed`: 4 sweeps
/// (`OVERLAP_GATE_PASSES`) over every on-table unit in array order.
/// External obstacles = every OTHER unit's CURRENT bases (live positions,
/// aircraft excluded — none in the corpus).
pub fn resolve_deploy_overlaps(units: &mut [SettleUnit], board: &Terrain, walls: &[WallSeg]) {
    resolve_deploy_overlaps_fixed(units, &vec![false; units.len()], board, walls)
}

/// `resolve_deploy_overlaps` with FIXED units (D5 ruling A: a player's placed unit): a fixed unit is never moved,
/// it stays an obstacle every other unit is pushed off.
pub fn resolve_deploy_overlaps_fixed(units: &mut [SettleUnit], fixed: &[bool], board: &Terrain, walls: &[WallSeg]) {
    assert_eq!(fixed.len(), units.len(), "one fixed flag per unit");
    for _sweep in 0..4 {
        for ui in 0..units.len() {
            if fixed[ui] {
                continue;
            }
            let n = units[ui].models.len();
            if n == 0 {
                continue;
            }
            // (a) INTERNAL (:9511-9524): 4 passes of per-model Gauss-Seidel —
            // each model's shape against ALL its own unit's others, shapes
            // mutated in place, cfg written back after the passes.
            {
                let mut shapes: Vec<SettleShape> = units[ui]
                    .models
                    .iter()
                    .zip(&units[ui].geoms)
                    .map(|(m, g)| g.settle_shape(*m))
                    .collect();
                for _p in 0..4 {
                    for i in 0..n {
                        let others: Vec<SettleShape> = (0..n)
                            .filter(|&j| j != i)
                            .map(|j| shapes[j])
                            .collect();
                        let mut item = [shapes[i]];
                        resolve_overlaps(&mut item, &others);
                        shapes[i] = item[0];
                    }
                }
                for (i, s) in shapes.iter().enumerate() {
                    units[ui].models[i] = s.center;
                }
            }
            // (b) EXTERNAL (:9525-9542): the whole unit as ONE rigid item
            // against every other unit's live bases; the returned translation
            // is wall-clamped (ANY model's path crossing → dropped entirely,
            // overlap debt stays, :9529-9538), then every model is projected
            // out of forbidden rest (:9539-9542).
            let obstacles: Vec<SettleShape> = units
                .iter()
                .enumerate()
                .filter(|&(uj, _)| uj != ui)
                .flat_map(|(_, u)| {
                    u.models
                        .iter()
                        .zip(&u.geoms)
                        .map(move |(m, g)| g.settle_shape(*m))
                })
                .collect();
            let mut shapes: Vec<SettleShape> = units[ui]
                .models
                .iter()
                .zip(&units[ui].geoms)
                .map(|(m, g)| g.settle_shape(*m))
                .collect();
            let delta = resolve_overlaps(&mut shapes, &obstacles);
            let mut delta = delta;
            if (delta[0] * delta[0] + delta[1] * delta[1]).sqrt() as f64 > 0.0005 {
                for m in units[ui].models.iter() {
                    if path_crosses_wall(
                        (m[0] as f64, m[1] as f64),
                        ((m[0] + delta[0]) as f64, (m[1] + delta[1]) as f64),
                        walls,
                    ) {
                        delta = [0.0, 0.0];
                        break;
                    }
                }
            }
            for (m, g) in units[ui]
                .models
                .iter_mut()
                .zip(&units[ui].geoms)
            {
                let projected = project_out_forbidden(
                    board,
                    walls,
                    ((m[0] + delta[0]) as f64, (m[1] + delta[1]) as f64),
                    g.bounding_radius(),
                );
                *m = [projected.0 as f32, projected.1 as f32];
            }
            // (c) re-separate own to contact (:9543-9557) — same shape as (a).
            {
                let mut shapes: Vec<SettleShape> = units[ui]
                    .models
                    .iter()
                    .zip(&units[ui].geoms)
                    .map(|(m, g)| g.settle_shape(*m))
                    .collect();
                for _p in 0..4 {
                    for i in 0..n {
                        let others: Vec<SettleShape> = (0..n)
                            .filter(|&j| j != i)
                            .map(|j| shapes[j])
                            .collect();
                        let mut item = [shapes[i]];
                        resolve_overlaps(&mut item, &others);
                        shapes[i] = item[0];
                    }
                }
                for (i, s) in shapes.iter().enumerate() {
                    units[ui].models[i] = s.center;
                }
            }
            // (d) ZONE containment (:9558-9576, Bug 8): if any base left the
            // unit's recorded zone, shift the WHOLE unit minimally back in —
            // dropped when the shift would tunnel any model through a wall.
            // Per-model zone extent both here and in the shift (`resolve_deploy_overlaps_fixed`
            // reads `geoms[i].zone_extent_m()` inside both loops).
            let zone = units[ui].zone;
            let zend = zone.end();
            let extent_at =
                |i: usize| -> (f64, f64) { units[ui].geoms[i].zone_extent_m() };
            let out_of_zone = units[ui]
                .models
                .iter()
                .enumerate()
                .any(|(i, m)| {
                    let (ex, ez) = extent_at(i);
                    (m[0] as f64 - ex) < zone.pos.0
                        || (m[0] as f64 + ex) > zend.0
                        || (m[1] as f64 - ez) < zone.pos.1
                        || (m[1] as f64 + ez) > zend.1
                });
            let out_of_zone = out_of_zone || !shapes_hold(&units[ui].shapes, &units[ui].models, &units[ui].geoms, (0.0, 0.0));
            if out_of_zone {
                let mut shift = (0.0f64, 0.0f64);
                for (i, m) in units[ui].models.iter().enumerate() {
                    let (ex, ez) = extent_at(i);
                    let (px, pz) = (m[0] as f64, m[1] as f64);
                    shift.0 = shift.0.max(zone.pos.0 - (px - ex + shift.0));
                    shift.0 = shift.0.min(zend.0 - (px + ex + shift.0));
                    shift.1 = shift.1.max(zone.pos.1 - (pz - ez + shift.1));
                    shift.1 = shift.1.min(zend.1 - (pz + ez + shift.1));
                }
                // `resolve_deploy_overlaps_fixed`'s shape leg (D5): a non-rectangular zone - walk the whole unit toward the
                // zone rectangle's centre in 0.25 in steps (at most 80) until every whole base passes the shape test.
                if !units[ui].shapes.is_empty() {
                    let c = units[ui].models[0];
                    let centre = zone.centre();
                    let (dx, dz) = (centre.0 - c[0] as f64 - shift.0, centre.1 - c[1] as f64 - shift.1);
                    let len = dx.hypot(dz);
                    if len > 1e-9 {
                        let step = (dx / len * 0.25 * crate::IN2M, dz / len * 0.25 * crate::IN2M);
                        for _ in 0..80 {
                            if shapes_hold(&units[ui].shapes, &units[ui].models, &units[ui].geoms, shift) {
                                break;
                            }
                            shift = (shift.0 + step.0, shift.1 + step.1);
                        }
                    }
                }
                let zshift = [shift.0 as f32, shift.1 as f32]; // Vector2 ctor
                let wall_ok = !units[ui].models.iter().any(|m| {
                    path_crosses_wall(
                        (m[0] as f64, m[1] as f64),
                        ((m[0] + zshift[0]) as f64, (m[1] + zshift[1]) as f64),
                        walls,
                    )
                });
                if wall_ok {
                    for m in units[ui].models.iter_mut() {
                        *m = [m[0] + zshift[0], m[1] + zshift[1]];
                    }
                }
            }
        }
    }
}

/// Every base of `models` wholly inside the unit's catalog zone shape (`shapes_hold`'s shape leg), shifted by `shift`;
/// a square by its four corners, otherwise by its bounding circle; true when the unit has no shape.
fn shapes_hold(shapes: &[Zone], models: &[[f32; 2]], geoms: &[SettleShapeGeom], shift: (f64, f64)) -> bool {
    shapes.is_empty()
        || models.iter().zip(geoms).all(|(m, g)| {
            g.shape_holds((m[0] as f64 + shift.0, m[1] as f64 + shift.1), shapes)
        })
}

/// `project_out_forbidden`: a base at
/// rest in forbidden ground walks OUT on 16 compass directions × expanding
/// 1 cm rings up to 0.20 m (`TERRAIN_OUT_STEP/MAX/DIRS`, :151-154), lowest-x
/// then lowest-z within a ring (OVERLAP_EPS_M 5e-4 tie-break), clamped to the
/// table (BOUNDS_MARGIN_M 0.02 inside the 6×4 ft half-extents, :8894-8897).
/// Returns the input unchanged when clear or when no clear point is in range.
fn project_out_forbidden(board: &Terrain, walls: &[WallSeg], p: (f64, f64), r: f64) -> (f64, f64) {
    if !world_forbidden(board, walls, p, r) {
        return p;
    }
    let eps = 5.0e-4;
    let clamp = |q: (f64, f64)| {
        // clampf in f64, narrowed by the Vector3 ctor (solo_controller.gd:8894-8897)
        (
            (q.0).clamp(-0.9144 + 0.02, 0.9144 - 0.02) as f32 as f64,
            (q.1).clamp(-0.6096 + 0.02, 0.6096 - 0.02) as f32 as f64,
        )
    };
    let mut dist = 0.01f64;
    while dist <= 0.20 + eps {
        let mut best = p;
        let mut found = false;
        for k in 0..16 {
            let ang = std::f64::consts::TAU * k as f64 / 16.0;
            // pos + Vector3(cos·dist, 0, sin·dist): the offset narrows at the ctor
            let c = clamp((
                ((p.0 as f32) + (ang.cos() * dist) as f32) as f64,
                ((p.1 as f32) + (ang.sin() * dist) as f32) as f64,
            ));
            if world_forbidden(board, walls, c, r) {
                continue;
            }
            if !found
                || c.0 < best.0 - eps
                || ((c.0 - best.0).abs() <= eps && c.1 < best.1 - eps)
            {
                best = c;
                found = true;
            }
        }
        if found {
            return best;
        }
        dist += 0.01;
    }
    p
}

/// The live settle state of one finished side, rebuilt from its `SideDeploy`
/// — the builder step 6d lifted OUT of `deploy_side`: the table settles
/// through `deploy_finish` per side and the SECOND side's finish re-sweeps
/// the FIRST side's live units (:9228-9232), so the caller drives the
/// finishes. Roster order, non-ambush units, each paired with its placement
/// index for the write-back; the recorded zone is the side zone (the scout's
/// extended band for scouts — the `zone_of_record` law, :9098-9102); the
/// repair's blocked variant rides `ignores_terrain` (= Strider/Flying,
/// :9246). The f64 placement models re-narrow to the f32 state losslessly
/// (they were widened from it); the group-sum mismatch fails loudly (6c).
/// Carries no epoch: a scout's band is the pre-3.6 12" (`settle_units_at`).
pub fn settle_units(specs: &[UnitSpec], sd: &SideDeploy, zone: &Rect) -> Vec<(usize, SettleUnit)> {
    settle_units_at(specs, sd, zone, EPOCH_72_PLAYTEST_RULES)
}

/// `settle_units` with the scouts' zone of record the epoch's Scout band (UX-12).
pub fn settle_units_at(specs: &[UnitSpec], sd: &SideDeploy, zone: &Rect, rules_epoch: u32) -> Vec<(usize, SettleUnit)> {
    let end = zone.end();
    let forward_y = if zone.pos.1.abs() < end.1.abs() { zone.pos.1 } else { end.1 };
    let place_at: HashMap<String, usize> = sd
        .placements
        .iter()
        .enumerate()
        .map(|(i, p)| (p.key.clone(), i))
        .collect();
    specs
        .iter()
        .enumerate()
        .filter(|(_, s)| !s.ambush)
        .map(|(si, s)| {
            let pi = place_at[&s.key];
            let p = &sd.placements[pi];
            let geoms = settle_shape_geoms(&specs[si], rules_epoch);
            assert_eq!(
                geoms.len(), p.models.len(),
                "unit {}: model_shapes sum {} != model_count {}",
                specs[si].key, geoms.len(), p.models.len()
            );
            (
                pi,
                SettleUnit {
                    models: p.models.iter().map(|m| [m.0 as f32, m.1 as f32]).collect(),
                    geoms,
                    zone: if s.scout { scout_extended_zone_at(zone, forward_y, rules_epoch) } else { *zone },
                    flying: s.ignores_terrain,
                    footprint: s.footprint.clone(),
                    chain_in: COHERENCY_CHAIN_IN,
                    shapes: Vec::new(),
                    blocks: Vec::new(),
                },
            )
        })
        .collect()
}

/// One `deploy_finish` pass (solo_controller.gd:9180-9188) over the ON-TABLE
/// units in `get_all_game_units` order (slot-1 roster then slot-2 —
/// opr_army_manager.gd:2061-2065 walks `game_units.values()` insertion order;
/// the 6b UNSURE-(a) assumption is thereby PROVEN: main.gd:1785/:1806-1810
/// insert slot 1 before slot 2, and each army's roster order matches the
/// dump's). The overlap resolve, then ≤ 2 repair rounds —
/// `repair_deploy_coherency_fixed`, each REPAIRING round followed by
/// another resolve (:9184-9188). The repair's RETURN is `forced_any` — set
/// ONLY by FORCED (overlap-allowed) re-placements (:9265-9266, :9295-9296),
/// not by free ones — so a free-only repair still ends the loop.
///
/// Step 6e: `tray` is the PRE-GAME side-tray layout (pregame_dump.gd
/// `tray_models` — INPUT, not an answer): every model of BOTH armies still
/// standing on its side tray at THIS finish's moment (centre f32 + bounding
/// radius f64, both at the dump's 1e-4 snap — the same accepted dump frame as
/// spots/models). `deploy_spot_free` checks the snapshot of those
/// live node XZ through BOTH finishes: the first finish sees the whole second
/// army on its tray, the second sees the ambush/undeployed remainders. The
/// twin's own self-play has no trays — callers pass `&[]` (the default-empty
/// guard: an empty chain yields the 6d snapshot byte-identically).
pub fn deploy_finish_all(
    units: &mut [SettleUnit],
    board: &Terrain,
    walls: &[WallSeg],
    tray: &[([f32; 2], f64)],
    rules_epoch: u32,
) {
    deploy_finish_fixed(units, &vec![false; units.len()], board, walls, tray, rules_epoch)
}

/// `deploy_finish_all` with FIXED units (D5 ruling A): the finish never moves a fixed unit's models; they stay
/// obstacles for the resolve and the repair. All-false = `deploy_finish_all`.
pub fn deploy_finish_fixed(
    units: &mut [SettleUnit],
    fixed: &[bool],
    board: &Terrain,
    walls: &[WallSeg],
    tray: &[([f32; 2], f64)],
    rules_epoch: u32,
) {
    resolve_deploy_overlaps_fixed(units, fixed, board, walls);
    for _round in 0..2 {
        if repair_deploy_coherency_fixed(units, fixed, board, walls, tray, rules_epoch) {
            resolve_deploy_overlaps_fixed(units, fixed, board, walls);
        } else {
            break;
        }
    }
}

// ---- NML-1152 step 6d2: `repair_deploy_coherency`
// — the post-settle coherency repair. Draw-free. Every unit
// outside its largest 1"-link component gets its stragglers re-placed onto
// the nearest legal free ring spot around the component; a link-coherent but
// over-spread unit pulls its farthest-out model to FORCED contact beside the
// innermost one (the SPREAD case, diagnosis run 8). Skips: reserve/ambush
// units never enter `units`; regiments and attached (separate) heroes are
// corpus-absent — unported with the 6b branches (:9242-9245). The pass
// crosses slots (the SECOND side's finish re-heals the FIRST side's,
// :9228-9232) — the caller's array IS the cross-slot walk order.

/// `CoherencyChecker` constants (:10, :13): the 1" edge link and the 9" max
/// chain. The skirmish variant (:18, 6" — `is_skirmish_system` :64-65 reads
/// game_system gff/aofs) is corpus-absent; unported with the regiments so a
/// future skirmish corpus trips loudly instead of silently.
pub const COHERENCY_LINK_IN: f64 = 1.0;
/// The link across a different elevation (GF p.12), from `EPOCH_128_DEPLOY_COHERENCY_HEIGHT`.
pub const COHERENCY_ELEVATED_LINK_IN: f64 = 3.0;
/// Heights that differ by more than this are a different elevation (GF p.12: terrain up to 1" tall is ignored).
pub const COHERENCY_ELEVATION_IN: f64 = 1.0;
pub const COHERENCY_CHAIN_IN: f64 = 9.0;

/// `MoveIntent.anchor_of` (move_intent.gd:18-24): the table-plane centroid —
/// Vector3 sum accumulated in f32 per component, divided by `float(n)`
/// narrowed to real_t (f32 division). Empty set → ZERO (unreachable here).
fn anchor_of(pts: &[[f32; 2]]) -> [f32; 2] {
    let (mut sx, mut sy) = (0.0f32, 0.0f32);
    for p in pts {
        sx += p[0];
        sy += p[1];
    }
    let n = pts.len() as f32;
    [sx / n, sy / n]
}

/// `deploy_spot_free`: NO on-table base (any unit, any side —
/// both slots' units incl. attached heroes) overlaps a base of radius `r` at
/// `cand`. `all` is the LIVE flat snapshot of every model (centre, bounding
/// radius) — and, step 6e, the SIDE-TRAY models: the table's walk reads every
/// alive model's node XZ (:9360-9364), and models still standing on the army
/// trays (|x| >= 1.0244 m on the 6'x4' arena — opr_army_manager.gd:1182-1212
/// + the row packer) veto ring candidates near the lateral zone edges exactly
///   like placed ones. ONLY the moving model itself is excluded
///   (`mi == moving`, :9362) — the straggler's own unit's other models DO
///   block. The Vector2 gap length is f32, the radii sum f64
///   (`model_base_radius_m` = the shape's bounding radius), narrowed at the
///   comparison (:9364-9365); the 0.002 m is the wall-rest clearance constant
///   reused inline (:9365, :6775).
fn deploy_spot_free(cand: (f32, f32), r: f64, moving: usize, all: &[([f32; 2], f64)]) -> bool {
    for (k, (pos, r_m)) in all.iter().enumerate() {
        if k == moving {
            continue;
        }
        let (dx, dy) = (cand.0 - pos[0], cand.1 - pos[1]);
        let gap = (dx * dx + dy * dy).sqrt(); // Vector2.length — f32
        if (gap as f64) < r + r_m + 0.002 {
            return false;
        }
    }
    true
}

/// `deploy_ring_spot`: the nearest legal free ring spot for the
/// straggler `idx` around the component's models — component models nearest
/// the straggler FIRST (the smallest legal correction wins; the sort key is
/// `Vector3.distance_to` in f32 — every model of a unit shares one y, so the
/// 3D distance equals this 2D one; GDScript's sort is UNSTABLE, exact f32
/// ties are an accepted residual), two ring slack radii (0.5"/0.85", both
/// inside the 1" link band) × 24 angles. FORCED mode (`require_free = false`)
/// skips BOTH gates — terrain and bases — and always returns the FIRST
/// candidate (comp non-empty ⇒ Some). The blocked test is the SINGLE-POINT
/// callable (:9341 — no disc sampling here, unlike the ladder): walls at
/// 0.02 m, cells by the unit's Strider/Flying variant, props. The Vector3
/// ctor narrows the f64 candidate (centre f32 widened, cos·ring f64).
///
/// Brief DEPLOYCOH (:9982-9988, the static switch `repair_in_zone` mirrored
/// UNGATED): the zone + table-edge gate runs BEFORE the require_free gates —
/// in FORCED mode too (overlap is the one allowance, never off-zone or
/// off-table); `zone = None` skips the ZONE rule, never the table rule. With
/// a finite `forward_y` the walk returns the candidate NEAREST the forward
/// edge instead of the first legal one (the boxed re-check's second attempt
/// bias); INFINITY keeps the first-candidate law.
#[allow(clippy::too_many_arguments)]
fn deploy_ring_spot(
    geoms: &[SettleShapeGeom],
    pts: &[[f32; 2]],
    comp: &[usize],
    idx: usize,
    board: &Terrain,
    _walls: &[WallSeg],
    flying: bool,
    all: &[([f32; 2], f64)],
    moving: usize,
    require_free: bool,
    zone: Option<&Rect>,
    shapes: &[Zone],
    zone_base_r: f64,
    forward_y: f64,
) -> Option<(f32, f32)> {
    let r_i = geoms[idx].bounding_radius();
    let straggler = pts[idx];
    let key = |j: usize| -> f32 {
        let (dx, dy) = (straggler[0] - pts[j][0], straggler[1] - pts[j][1]);
        (dx * dx + dy * dy).sqrt()
    };
    // The table-edge gate's half extents — the table's own read
    // (`_table_half_extents`, a 4x4 ft default), the margin `base_r + 1"`.
    let [bw_in, bd_in] = board.board_in();
    let (hx, hy) = (
        (if bw_in > 0.0 { bw_in } else { 48.0 }) * crate::IN2M * 0.5,
        (if bd_in > 0.0 { bd_in } else { 48.0 }) * crate::IN2M * 0.5,
    );
    let edge_margin = zone_base_r + crate::IN2M;
    let (mut best, mut best_fwd) = (None::<(f32, f32)>, f64::INFINITY);
    let mut order: Vec<usize> = comp.to_vec();
    order.sort_by(|&a, &b| key(a).partial_cmp(&key(b)).unwrap());
    for &j in &order {
        let r_j = geoms[j].bounding_radius();
        let centre = pts[j];
        for slack_in in [0.5f64, 0.85f64] {
            let ring = r_i + r_j + slack_in * 0.0254;
            for step in 0..24 {
                let ang = std::f64::consts::TAU * step as f64 / 24.0;
                let cand = (
                    (centre[0] as f64 + ang.cos() * ring) as f32,
                    (centre[1] as f64 + ang.sin() * ring) as f32,
                );
                // Zone + table-edge gate (DEPLOYCOH, `deploy_ring_spot`,
                // GF Core Rules v3.6.1, p. 1, Deployment): inside the unit's recorded zone (Rect2
                // has_point) and at least base_r + 1" off every table edge —
                // in FORCED mode too.
                let p64 = (cand.0 as f64, cand.1 as f64);
                if let Some(zr) = zone {
                    if !zr.has_point(p64) {
                        continue;
                    }
                    // D5 `zones_contain_base`: the whole base inside the catalog zone shape, not only its rect
                    if !shapes.is_empty() && !zones_contain_base(shapes, p64, zone_base_r) {
                        continue;
                    }
                }
                if p64.0.abs() > hx - edge_margin || p64.1.abs() > hy - edge_margin {
                    continue;
                }
                if require_free {
                    // the single-point callable takes the f32 candidate (the
                    // Vector2 ctor adds no narrowing — widened for the f64
                    // helpers without drift)
                    if wall_blocked(board, p64)
                        || cell_blocked(board, p64, flying)
                        || prop_blocked(board, p64)
                    {
                        continue;
                    }
                    if !deploy_spot_free(cand, r_i, moving, all) {
                        continue;
                    }
                }
                if forward_y != f64::INFINITY {
                    let fwd = (cand.1 as f64 - forward_y).abs();
                    if fwd < best_fwd {
                        best_fwd = fwd;
                        best = Some(cand);
                    }
                    continue;
                }
                return Some(cand);
            }
        }
    }
    best
}

/// `largest_link_component`: the largest 1"-edge-link
/// component (CoherencyChecker's link graph, BFS with a STACK — pop_back,
/// seen marked when PUSHED, starts ascending 0..n, strict > keeps the
/// first-largest). `edge_distance_in` = SeparationChecker.edge_distance.
fn largest_link_component(shapes: &[SettleShape]) -> Vec<usize> {
    let n = shapes.len();
    let mut seen = vec![false; n];
    let mut best: Vec<usize> = Vec::new();
    for start in 0..n {
        if seen[start] {
            continue;
        }
        let mut comp = vec![start];
        let mut queue = vec![start];
        seen[start] = true;
        while let Some(cur) = queue.pop() {
            for other in 0..n {
                if seen[other] {
                    continue;
                }
                if coherency_linked(&shapes[cur], &shapes[other]) {
                    seen[other] = true;
                    queue.push(other);
                    comp.push(other);
                }
            }
        }
        if comp.len() > best.len() {
            best = comp;
        }
    }
    best
}

/// `_config_coherent_world` (:6832-6860) via `unit_coherent_now` (:8514-8520,
/// the 9" chain for non-skirmish units): a SINGLE 1"-link component (BFS from
/// model 0 ONLY — a smaller model-0 component fails even when a larger one
/// exists, :6841-6854) AND every pair's edge gap within the max chain
/// (:6856-6859). n ≤ 1 is coherent.
fn config_coherent(shapes: &[SettleShape], max_chain_in: f64) -> bool {
    let n = shapes.len();
    if n <= 1 {
        return true;
    }
    let mut visited = vec![false; n];
    visited[0] = true;
    let mut queue = vec![0usize];
    let mut seen = 1usize;
    while let Some(cur) = queue.pop() {
        for other in 0..n {
            if visited[other] {
                continue;
            }
            if coherency_linked(&shapes[cur], &shapes[other]) {
                visited[other] = true;
                seen += 1;
                queue.push(other);
            }
        }
    }
    if seen < n {
        return false;
    }
    for i in 0..n {
        for j in (i + 1)..n {
            if edge_distance_in(&shapes[i], &shapes[j]) > max_chain_in {
                return false;
            }
        }
    }
    true
}

/// `repair_deploy_coherency_fixed`. Per pass (≤ 8 — each re-links one
/// straggler or shrinks the span one step, :9247): the coherent gate and the
/// component are computed from the LIVE positions at the TOP of the pass;
/// `pts` is then a STALE snapshot — ring-spot centres, sort keys, the
/// straggler position and the SPREAD anchor all read it (:9251, :9276-9290),
/// while the spot-free check sees LIVE positions (the node is written
/// immediately, :9270 — earlier same-pass moves block at their NEW spots).
/// `all` is rebuilt per straggler (live). The return is `forced_any`. The
/// step-6e `tray` rows ride the END of every `all` build — the moving index
/// (`prefix + i`) indexes only the units' models, so a tray row can never be
/// the excluded mover; the spot-free OR is order-free.
pub fn repair_deploy_coherency(
    units: &mut [SettleUnit],
    board: &Terrain,
    walls: &[WallSeg],
    tray: &[([f32; 2], f64)],
    rules_epoch: u32,
) -> bool {
    repair_deploy_coherency_fixed(units, &vec![false; units.len()], board, walls, tray, rules_epoch)
}

/// `repair_deploy_coherency` with FIXED units: a fixed unit is never repaired (its bases still block ring spots).
pub fn repair_deploy_coherency_fixed(
    units: &mut [SettleUnit],
    fixed: &[bool],
    board: &Terrain,
    walls: &[WallSeg],
    tray: &[([f32; 2], f64)],
    rules_epoch: u32,
) -> bool {
    assert_eq!(fixed.len(), units.len(), "one fixed flag per unit");
    let mut forced_any = false;
    for ui in 0..units.len() {
        if fixed[ui] {
            continue;
        }
        let flying = units[ui].flying;
        // The repair's base radius — the table's `_deploy_base_radius` over
        // the unit's own models (:10263): the largest bounding radius floored
        // at 0.016. Drives the zone/table-edge gate margin and the boxed
        // re-check (DEPLOYCOH).
        let zone_base_r =
            units[ui].geoms.iter().map(|g| g.bounding_radius()).fold(0.016f64, f64::max);
        let mut unit_moved = false;
        for _pass in 0..8 {
            let n = units[ui].models.len();
            if n <= 1 {
                break;
            }
            let shapes = units[ui].coherency_shapes(board, rules_epoch);
            if config_coherent(&shapes, units[ui].chain_in) {
                break;
            }
            let pts: Vec<[f32; 2]> = units[ui].models.clone(); // stale snapshot
            let comp = largest_link_component(&shapes);
            let mut in_comp = vec![false; n];
            for &c in &comp {
                in_comp[c] = true;
            }
            let prefix: usize = units[..ui].iter().map(|u| u.models.len()).sum();
            let mut moved_one = false;
            for (i, &linked) in in_comp.iter().enumerate() {
                if linked {
                    continue;
                }
                let all: Vec<([f32; 2], f64)> = units
                    .iter()
                    .flat_map(|u| {
                        u.models
                            .iter()
                            .zip(&u.geoms)
                            .map(move |(m, g)| (*m, g.bounding_radius()))
                    })
                    .chain(tray.iter().copied())
                    .collect();
                let moving = prefix + i;
                let mut spot = deploy_ring_spot(
                    &units[ui].geoms, &pts, &comp, i, board, walls, flying, &all, moving, true,
                    Some(&units[ui].zone), &units[ui].shapes.clone(), zone_base_r, f64::INFINITY,
                );
                if spot.is_none() {
                    // packed zone — FORCE contact beside the group (:9262-9266);
                    // forced_any only on SUCCESS (:9265-9266)
                    spot = deploy_ring_spot(
                        &units[ui].geoms, &pts, &comp, i, board, walls, flying, &all, moving,
                        false, Some(&units[ui].zone), &units[ui].shapes.clone(), zone_base_r, f64::INFINITY,
                    );
                    if spot.is_some() {
                        forced_any = true;
                    }
                }
                if let Some(s) = spot {
                    units[ui].models[i] = [s.0, s.1]; // Vector3 ctor — f32
                    moved_one = true;
                }
            }
            if !moved_one && comp.len() == n {
                // SPREAD case (:9272-9296): link-coherent but wider than the
                // 9" span — pull the farthest-out model to FORCED contact
                // beside the innermost one; every pass shrinks the span. The
                // forced call cannot fail (comp = [near_j] non-empty).
                let anchor = anchor_of(&pts);
                let (mut far_i, mut near_j) = (0usize, 0usize);
                let (mut dmax, mut dmin) = (-1.0f64, f64::INFINITY);
                for (i, p) in pts.iter().enumerate() {
                    let (dx, dy) = (anchor[0] - p[0], anchor[1] - p[1]);
                    let dd = ((dx * dx + dy * dy).sqrt()) as f64; // distance_to f32
                    if dd > dmax {
                        dmax = dd;
                        far_i = i;
                    }
                    if dd < dmin {
                        dmin = dd;
                        near_j = i;
                    }
                }
                if far_i != near_j {
                    let all: Vec<([f32; 2], f64)> = units
                        .iter()
                        .flat_map(|u| {
                            u.models
                                .iter()
                                .zip(&u.geoms)
                                .map(move |(m, g)| (*m, g.bounding_radius()))
                        })
                        .chain(tray.iter().copied())
                        .collect();
                    if let Some(s2) = deploy_ring_spot(
                        &units[ui].geoms, &pts, &[near_j], far_i, board, walls, flying, &all,
                        prefix + far_i, false, Some(&units[ui].zone), &units[ui].shapes.clone(), zone_base_r,
                        f64::INFINITY,
                    ) {
                        units[ui].models[far_i] = [s2.0, s2.1];
                        moved_one = true;
                        forced_any = true;
                    }
                }
            }
            if moved_one {
                // _broadcast_positions + the deploy decision records are
                // harness cosmetics — no positions (:9297-9302).
                unit_moved = true;
            } else {
                break; // FAILED record + avoid spinning (:9303-9311)
            }
        }
        if unit_moved {
            // Brief DEPLOYCOH (:9939-9950): a repair may push the unit's own
            // footprint AGAINST a table-edge wall — re-check the boxed verdict
            // on the unit's NEW centroid; boxed -> ONE more straggler pass
            // biased toward the zone's forward edge. Two attempts, then stop.
            let cen = anchor_of(&units[ui].models);
            if footprint_boxed(
                (cen[0] as f64, cen[1] as f64),
                &units[ui].footprint,
                zone_base_r,
                walls,
            ) {
                let end = units[ui].zone.end();
                let fwd_y = if units[ui].zone.pos.1.abs() < end.1.abs() {
                    units[ui].zone.pos.1
                } else {
                    end.1
                };
                repair_once_toward_forward(units, ui, board, walls, tray, zone_base_r, fwd_y, rules_epoch);
            }
        }
    }
    forced_any
}

/// `repair_once_toward_forward` (brief DEPLOYCOH): the boxed
/// re-check's second repair attempt — the FIRST repair drove the unit's own
/// footprint against a table-edge wall, so ONE more straggler pass, biased
/// toward the zone's forward edge, pulls the unit's centre back into free
/// space. Bounded: a single pass, free spots only (`require_free = true`).
#[allow(clippy::too_many_arguments)]
fn repair_once_toward_forward(
    units: &mut [SettleUnit],
    ui: usize,
    board: &Terrain,
    walls: &[WallSeg],
    tray: &[([f32; 2], f64)],
    zone_base_r: f64,
    forward_y: f64,
    rules_epoch: u32,
) {
    if units[ui].models.len() <= 1 {
        return;
    }
    let flying = units[ui].flying;
    let n = units[ui].models.len();
    let shapes = units[ui].coherency_shapes(board, rules_epoch);
    if config_coherent(&shapes, units[ui].chain_in) {
        return;
    }
    let pts: Vec<[f32; 2]> = units[ui].models.clone();
    let comp = largest_link_component(&shapes);
    let mut in_comp = vec![false; n];
    for &c in &comp {
        in_comp[c] = true;
    }
    let prefix: usize = units[..ui].iter().map(|u| u.models.len()).sum();
    for (i, &linked) in in_comp.iter().enumerate() {
        if linked {
            continue;
        }
        let all: Vec<([f32; 2], f64)> = units
            .iter()
            .flat_map(|u| {
                u.models
                    .iter()
                    .zip(&u.geoms)
                    .map(move |(m, g)| (*m, g.bounding_radius()))
            })
            .chain(tray.iter().copied())
            .collect();
        let moving = prefix + i;
        if let Some(s) = deploy_ring_spot(
            &units[ui].geoms, &pts, &comp, i, board, walls, flying, &all, moving, true,
            Some(&units[ui].zone), &units[ui].shapes.clone(), zone_base_r, forward_y,
        ) {
            units[ui].models[i] = [s.0, s.1];
        }
    }
}

// ---- the AMBUSH ARRIVAL (SPEC ambush arrival S3 + S5).
// `SoloController._try_place_reserve_unit` (solo_controller.gd:10044-10112),
// the shared core of the AI's paced arrival and the human's guided one. It is
// NOT `deploy_place_id`'s ladder: no wall-bisect loop, no vanguard push, no
// `least_blocked_spot` fallback — a unit with no legal spot simply STAYS in
// reserve for a later round (:10098-10099), never force-placed. Every
// primitive below (`best_spot`, `spot_blocked`, `Occupied`, `Rect`) is reused
// unchanged; the genuinely new content is the ring arithmetic and the beacon
// waiver.

/// `AMBUSH_MIN_ENEMY_DIST_M` (solo_controller.gd:9606) — the plain Ambush
/// arrival ring, 9" ("arrivals deploy MORE THAN 9" from enemy units"). The
/// Infiltrate ring replaces it for an infiltrator (`arrival_rings`).
pub const AMBUSH_MIN_ENEMY_DIST_M: f64 = 0.2286;
/// `AMBUSH_BEACON_RADIUS_IN` (:9766) — a beacon MODEL's waiver circle, 6",
/// registry-tuned per carrier (`beacon_radius_m`, :9775-9777) which is why the
/// value rides on each `ArrivalBeacon` rather than being read here.
pub const AMBUSH_BEACON_RADIUS_IN: f64 = 6.0;
/// `BEACON_EPS_M` (:9770) — 0.5 mm of ruler tolerance so "within 6"" is not
/// lost to float noise. The one slack in the waiver; a spot beyond it is out.
pub const BEACON_EPS_M: f64 = 0.0005;
/// `AMBUSH_BEACON_NOTICE_IN` (solo_controller.gd) — a beacon this close to an arrival that it did NOT cover is still
/// named in the battle log, so an unapplied waiver never reads like a missed check.
pub const AMBUSH_BEACON_NOTICE_IN: f64 = 12.0;

/// One enemy MODEL as the arrival search sees it (main.gd:10515-10533). A
/// reserve enemy projects nothing at all (:10523 skips `unit_in_reserve`), so
/// it never reaches this list.
/// `Deserialize` so the py seam can hand these in as plain dicts (the
/// module's JSON marshalling contract, `nml-core-py/src/lib.rs`).
#[derive(Debug, Clone, Copy, PartialEq, serde::Deserialize)]
pub struct ArrivalEnemy {
    pub pos: (f64, f64),
    /// `repel_ambush_dist_m` of this model's UNIT (solo_controller.gd:9724-9727),
    /// `0.0` without Repel Ambushers — the ring the DEFENDER projects.
    pub min_dist_m: f64,
    /// The enemy MODEL's own base radius: the book measures closest point to
    /// closest point, and the arriving side's spread is already inside
    /// `radius`, so only the enemy's base edge rides in here (main.gd:10531).
    pub pad_m: f64,
}

/// One live friendly beacon MODEL (`beacon_points`, solo_controller.gd:9781+):
/// a carrier still in reserve or inside a transport projects nothing, so it
/// never reaches this list either.
/// `Deserialize` so the py seam can hand these in as plain dicts (the
/// module's JSON marshalling contract, `nml-core-py/src/lib.rs`).
#[derive(Debug, Clone, Copy, PartialEq, serde::Deserialize)]
pub struct ArrivalBeacon {
    pub pos: (f64, f64),
    /// `beacon_radius_m(carrier)` — the registry's `beacon_in` in metres.
    pub radius_m: f64,
}

/// `Rect2(bpos - Vector2(brad, brad), Vector2(brad * 2, brad * 2))`
/// (solo_controller.gd:10065): the beacon circle's bounding box. The Vector2
/// ctor narrows `brad` once, the subtraction runs at f32, and the size is the
/// f64 doubling narrowed at its own ctor — three separate real_t boundaries.
pub(crate) fn beacon_box(b: &ArrivalBeacon) -> Rect {
    let r32 = b.radius_m as f32;
    Rect::new(
        (b.pos.0 as f32 - r32) as f64,
        (b.pos.1 as f32 - r32) as f64,
        (b.radius_m * 2.0) as f32 as f64,
        (b.radius_m * 2.0) as f32 as f64,
    )
}

/// `Rect2::intersection` — the overlap, or `Rect2()` (all zeros) when the two
/// do not intersect. Godot's `intersects` excludes the borders, so a
/// zero-width touch is NOT an intersection; the caller's `size <= 0` guard
/// (:10063) then reads the same either way.
pub(crate) fn rect_intersection(a: &Rect, b: &Rect) -> Rect {
    let (ae, be) = (a.end(), b.end());
    if a.pos.0 >= be.0 || ae.0 <= b.pos.0 || a.pos.1 >= be.1 || ae.1 <= b.pos.1 {
        return Rect::new(0.0, 0.0, 0.0, 0.0);
    }
    let pos = (a.pos.0.max(b.pos.0), a.pos.1.max(b.pos.1));
    let end = (ae.0.min(be.0), ae.1.min(be.1));
    Rect::new(pos.0, pos.1, end.0 - pos.0, end.1 - pos.1)
}

/// WHERE an arriving unit may be put down. Until wave 4 this was one bare
/// `&Rect` — the whole table for an Ambush arrival (main.gd:10428-10431) — and
/// `Rect` is that parameter, byte for byte: `search_rect` hands the same
/// rectangle to `best_spot` and `admits` never refuses a spot.
///
/// `EdgeStrip` is the second shape the table actually uses and a rectangle
/// cannot express: "fully within 12\" of ANY table edge"
/// (`SoloController.REINFORCEMENT_EDGE_IN`, solo_controller.gd:5981 — the same
/// band `PlacementGhost.edge_strip_zone` draws for the human, :36/:80). It is
/// deliberately NOT "the table minus its inner rectangle": the table's law is
/// fully inside at least ONE of the four bands (`reinforcement_spot_in_strip`,
/// :6089-6098), which is STRICTER at the corners — a base straddling the left
/// band and the near band diagonally is fully inside neither, and the table
/// refuses it while a hole-in-a-rect test would wave it through.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum ArrivalZone {
    /// Every caller before wave 4.
    Rect(Rect),
    /// `table` is the table rectangle, `band_m` the band's depth in metres.
    EdgeStrip { table: Rect, band_m: f64 },
    /// A unit "within `band_m` of any table edge" as the rulebook measures every distance: from the closest point of the
    /// unit's closest base (AoF: Regiments Advanced Rules v3.6.1 p.5; openspec aofr-361 L15 / RG-14). Every base stands
    /// on `table`, and ONE base reaches into the band, so a block deeper than the band still arrives with its rear edge
    /// at the table edge. Built only by `edge_band_zone` (aofr Infiltrate 6"; the Regiments Ambush 1" reads it later).
    EdgeReach { table: Rect, band_m: f64 },
    /// The table's summon shape (SPAWN_DESIGN_2026-09-08 §3.5): a CIRCLE of
    /// `radius_m` around a centre — `PlacementGhost.circle_zone`
    /// (placement_ghost.gd:31) fed `place_in * 0.0254 + anchor_radius`
    /// (main.gd:17505), so the anchor's own base radius rides in the radius
    /// and the caller never adds it again. `table` is the board the search's
    /// bounding square clamps against; the circle's ghost lives on a table.
    Circle { center: (f64, f64), radius_m: f64, table: Rect },
}

impl ArrivalZone {
    /// The rectangle `best_spot` scans. The strip scans the WHOLE table and
    /// rejects per spot, exactly as the table's own lattice does
    /// (:6117-6120 walks the full rect and asks `reinforcement_spot_in_strip`
    /// inside it) — a band is four rectangles, and scanning them separately
    /// would change `best_spot`'s single y-outer/x-inner order, which is law.
    ///
    /// The circle does the same: it scans its table-CLAMPED bounding square
    /// and rejects per spot (§3.5, mirroring the strip) — scanning the
    /// circle's four arcs separately would change `best_spot`'s single
    /// y-outer/x-inner order, which is law. The clamp keeps the lattice on
    /// the board; the inside-circle predicate below refuses the corner spots
    /// the square would otherwise offer.
    pub fn search_rect(&self) -> Rect {
        match self {
            ArrivalZone::Rect(r) => *r,
            ArrivalZone::EdgeStrip { table, .. } | ArrivalZone::EdgeReach { table, .. } => *table,
            ArrivalZone::Circle { center, radius_m, table } => {
                let r = *radius_m;
                let (x0, z0) = ((center.0 - r).max(table.pos.0), (center.1 - r).max(table.pos.1));
                let (x1, z1) = (
                    (center.0 + r).min(table.pos.0 + table.size.0),
                    (center.1 + r).min(table.pos.1 + table.size.1),
                );
                Rect::new(x0, z0, (x1 - x0).max(0.0), (z1 - z0).max(0.0))
            }
        }
    }

    /// Whether `p` is a legal unit CENTRE for this shape. A rectangle admits
    /// everything `best_spot` already offers — its own footprint margins keep
    /// the unit inside the rect (:665-666), so this adds nothing and moves
    /// nothing.
    ///
    /// The strip asks the table's question of EVERY model base
    /// (`PlacementGhost.validate` :71-78 walks the shape), at `base_r` with a
    /// model grid and at `radius` for a bare regiment tray — the same split
    /// `spot_blocked` makes. Offsets add in f32 like the table's `p + off`.
    pub fn admits(
        &self,
        p: (f64, f64),
        radius: f64,
        footprint: &[(f64, f64)],
        base_r: f64,
    ) -> bool {
        match self {
            ArrivalZone::Rect(_) => true,
            ArrivalZone::Circle { center, radius_m, .. } => {
                if footprint.is_empty() {
                    return base_in_circle(p, radius, *center, *radius_m);
                }
                footprint
                    .iter()
                    .all(|off| base_in_circle(v2_add(p, *off), base_r, *center, *radius_m))
            }
            ArrivalZone::EdgeStrip { table, band_m } => {
                if footprint.is_empty() {
                    return base_in_strip(p, radius, table, *band_m);
                }
                footprint.iter().all(|off| base_in_strip(v2_add(p, *off), base_r, table, *band_m))
            }
            ArrivalZone::EdgeReach { table, band_m } => {
                let bases: Vec<((f64, f64), f64)> = if footprint.is_empty() {
                    vec![(p, radius)]
                } else {
                    footprint.iter().map(|off| (v2_add(p, *off), base_r)).collect()
                };
                bases.iter().all(|&(q, r)| base_edge_gap(q, r, table) >= 0.0)
                    && bases.iter().any(|&(q, r)| base_edge_gap(q, r, table) <= *band_m as f32)
            }
        }
    }
}

/// `PlacementGhost.validate`: a hand-placed formation is legal when every base `(x, z, r)` stands fully within `zone`,
/// its centre lies on `bounds` (Godot's half-open `Rect2.has_point`) and it overlaps no `blockers` base. A regiment
/// tray rides in as one base of the tray's radius, so its legality is the tray's, as on the table. A `Rect` zone places
/// no zone restriction (only bounds and blockers), like the ghost's unknown zone kind.
pub fn ghost_legal(zone: &ArrivalZone, bases: &[(f64, f64, f64)], blockers: &[Occupied], bounds: &Rect) -> bool {
    let end = bounds.end();
    bases.iter().all(|&(x, z, r)| {
        let (px, pz) = (x as f32, z as f32);
        zone.admits((x, z), r, &[], r)
            && px >= bounds.pos.0 as f32
            && px < end.0 as f32
            && pz >= bounds.pos.1 as f32
            && pz < end.1 as f32
            && blockers.iter().all(|b| {
                let (dx, dz) = (px - b.pos.0 as f32, pz - b.pos.1 as f32);
                (dx * dx + dz * dz).sqrt() >= (r + b.radius) as f32
            })
    })
}

/// `PlacementGhost.circle_zone`'s test (placement_ghost.gd:31) as the spot
/// search asks it (SPAWN_DESIGN_2026-09-08 §3.5): a base of radius `r`
/// centred at `p` stands fully inside the circle when the point of the base
/// FARTHEST from the centre — `|p - center| + r` — is still within
/// `radius_m`. Compared at f32, where Godot compares them.
fn base_in_circle(p: (f64, f64), r: f64, center: (f64, f64), radius_m: f64) -> bool {
    let (px, pz) = (p.0 as f32, p.1 as f32);
    let (cx, cz) = (center.0 as f32, center.1 as f32);
    let m = radius_m as f32;
    let dx = px - cx;
    let dz = pz - cz;
    (dx * dx + dz * dz).sqrt() + r as f32 <= m
}

/// `SoloController.reinforcement_spot_in_strip` (solo_controller.gd:6089-6098):
/// a base of radius `r` centred at `p` stands FULLY on the table AND FULLY
/// within `band_m` of at least one edge — "fully within m of edge E" being
/// "the point of the base FARTHEST from E is still within m of E". Compared at
/// f32, where Godot compares them.
fn base_in_strip(p: (f64, f64), r: f64, table: &Rect, band_m: f64) -> bool {
    let (px, pz, rr) = (p.0 as f32, p.1 as f32, r as f32);
    let end = table.end();
    let (x0, z0) = (table.pos.0 as f32, table.pos.1 as f32);
    let (x1, z1) = (end.0 as f32, end.1 as f32);
    if px - rr < x0 || px + rr > x1 || pz - rr < z0 || pz + rr > z1 {
        return false; // a model may not hang off the table
    }
    let m = band_m as f32;
    (px + rr) - x0 <= m || x1 - (px - rr) <= m || (pz + rr) - z0 <= m || z1 - (pz - rr) <= m
}

/// Metres from the CLOSEST point of a base of radius `r` centred at `p` to the nearest edge of `table` (negative when the
/// base hangs off it), compared at f32 like `base_in_strip`.
fn base_edge_gap(p: (f64, f64), r: f64, table: &Rect) -> f32 {
    let (px, pz, rr) = (p.0 as f32, p.1 as f32, r as f32);
    let end = table.end();
    let (x0, z0, x1, z1) = (table.pos.0 as f32, table.pos.1 as f32, end.0 as f32, end.1 as f32);
    (px - x0).min(x1 - px).min(pz - z0).min(z1 - pz) - rr
}

/// The arrival spot for ONE reserve unit, or `(INF, INF)` when the table has
/// none right now — in which case the unit stays in reserve for a later round.
/// On success the spot is booked into `occupied` (the table books it inside
/// `_finish_reserve_arrival`, :10120), so the next unit of the same alternating
/// round sees it. Nothing else is written: `arrive_unit` owns the state.
///
/// TWO passes, in the table's order and for the table's reason (:10048-10051):
///
/// 1. **Ambush Beacon** (:10057-10077) — each friendly beacon's circle,
///    intersected with the zone, searched against `occupied` ALONE. Inside the
///    circle EVERY enemy distance restriction is waived (maintainer ruling:
///    "distance restrictions", plural — the 9"/3" ring AND Repel Ambushers'
///    12"). Trying it FIRST is what makes the AI play a rule it owns instead of
///    merely being allowed to. A box corner outside the circle is rejected by
///    the explicit distance re-check.
/// 2. **the ringed search** (:10084-10097) — one `best_spot` over the WHOLE
///    arrival zone (`main.gd:10428-10431`; not a deployment section) with one
///    extra `Occupied` per enemy MODEL at `max(own_ring_m, min_dist_m) +
///    pad_m`. That `max` IS Repel Ambushers: 12" beats even the 3" Infiltrate
///    concession.
///
/// `forward_y` is `INFINITY` (the arrival call site passes none), so
/// `best_spot`'s scan order and its strict `<` first-minimum tie rule decide
/// the spot alone.
#[allow(clippy::too_many_arguments)]
pub fn arrive_one(
    zone: &ArrivalZone,
    objectives: &[(f64, f64)],
    occupied: &mut Vec<Occupied>,
    enemies: &[ArrivalEnemy],
    beacons: &[ArrivalBeacon],
    own_ring_m: f64,
    board: &Terrain,
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    flying: bool,
) -> (f64, f64) {
    arrive_one_in(
        zone, None, objectives, occupied, enemies, beacons, own_ring_m, board, radius, footprint, base_r, flying,
        crate::acts::CURRENT_RULES_EPOCH,
    )
}

/// D8b: `arrive_one` inside a catalog zone SHAPE (a disc, a frame): every footprint base must stand in
/// it, on top of `zone`'s own law (the rect only bounds the search). `None` = `arrive_one`. From
/// `EPOCH_135_MISSION_RESERVE_BASE` every base stands wholly in the shape, below it the model centres (a regiment: its tray).
#[allow(clippy::too_many_arguments)]
pub fn arrive_one_in(
    zone: &ArrivalZone,
    shape: Option<&[Zone]>,
    objectives: &[(f64, f64)],
    occupied: &mut Vec<Occupied>,
    enemies: &[ArrivalEnemy],
    beacons: &[ArrivalBeacon],
    own_ring_m: f64,
    board: &Terrain,
    radius: f64,
    footprint: &[(f64, f64)],
    base_r: f64,
    flying: bool,
    rules_epoch: u32,
) -> (f64, f64) {
    arrive_one_with_beacon(
        zone, shape, objectives, occupied, enemies, beacons, own_ring_m, 0.0, board, radius, footprint, base_r, flying,
        rules_epoch,
    )
    .0
}

/// Core arrival search returning `(spot, beacon_index)` (`None` for the ringed pass or no spot).
/// `min_from_marker_m > 0.0` adds objective-marker keep-out discs without mutating `occupied`.
#[allow(clippy::too_many_arguments)]
fn arrive_one_with_beacon(
    zone: &ArrivalZone, shape: Option<&[Zone]>, objectives: &[(f64, f64)], occupied: &mut Vec<Occupied>,
    enemies: &[ArrivalEnemy], beacons: &[ArrivalBeacon], own_ring_m: f64, min_from_marker_m: f64,
    board: &Terrain, radius: f64, footprint: &[(f64, f64)], base_r: f64, flying: bool, rules_epoch: u32,
) -> ((f64, f64), Option<usize>) {
    // Q3 (GF v3.6.0 Advanced p.6 "fully within 12\"", Core Rules "within 12\"" for the same placement): from 135 a
    // mission reserve stands wholly in its shape, the human judge's test too (`mission_reserve_judge`).
    let whole = rule_on(rules_epoch, EPOCH_135_MISSION_RESERVE_BASE);
    let in_shape = |z: &[Zone], q: (f64, f64), r: f64| if whole { zones_contain_base(z, q, r) } else { zones_contain(z, q) };
    let blocked = |p: (f64, f64)| {
        !zone.admits(p, radius, footprint, base_r)
            || shape.is_some_and(|z| {
                if footprint.is_empty() { !in_shape(z, p, radius) }
                else { footprint.iter().any(|o| !in_shape(z, (p.0 + o.0, p.1 + o.1), base_r)) }
            })
            || spot_blocked(board, p, flying, radius, footprint, base_r)
    };
    let mut base_occ;
    let occ_for_beacons: &[Occupied] = if min_from_marker_m > 0.0 && !objectives.is_empty() {
        base_occ = occupied.clone();
        for &mk in objectives { base_occ.push(Occupied { pos: mk, radius: min_from_marker_m }); }
        &base_occ
    } else { occupied };
    for (idx, b) in beacons.iter().enumerate() {
        let bzone = rect_intersection(&beacon_box(b), &zone.search_rect());
        if bzone.size.0 <= 0.0 || bzone.size.1 <= 0.0 { continue; }
        let s = best_spot(&bzone, objectives, occ_for_beacons, radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, f64::INFINITY);
        if s.0 == f64::INFINITY || v2_dist(s, b.pos) > b.radius_m + BEACON_EPS_M { continue; }
        occupied.push(Occupied { pos: s, radius });
        return (s, Some(idx));
    }
    let rect = zone.search_rect();
    let spot = if enemies.is_empty() {
        best_spot(&rect, objectives, occ_for_beacons, radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, f64::INFINITY)
    } else {
        let mut search = occ_for_beacons.to_vec();
        for e in enemies { search.push(Occupied { pos: e.pos, radius: own_ring_m.max(e.min_dist_m) + e.pad_m }); }
        best_spot(&rect, objectives, &search, radius, &blocked, DEPLOY_SPOT_STEP_M, footprint, base_r, f64::INFINITY)
    };
    if spot.0 == f64::INFINITY { return ((f64::INFINITY, f64::INFINITY), None); }
    occupied.push(Occupied { pos: spot, radius });
    (spot, None)
}

/// Complete outcome of one AI Ambush or reserve arrival placement (`arrive_one_plan`).
#[derive(Debug, Clone, PartialEq)]
pub struct ArrivalPlan {
    pub spot: (f64, f64),
    pub positions: Vec<(f64, f64)>,
    pub radius: f64,
    pub beacon_index: Option<usize>,
    /// The tray yaw of a regiment that arrives as one block (`regiment_arrival`); then `radius` is 0. `None` = a loose unit.
    pub yaw: Option<f64>,
}

/// Mission-reserve arrival configuration from the deployment catalog (`SoloController._mission_arrival`):
/// catalog zone shapes and minimum distances from enemies and objective markers in inches.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct MissionArrival {
    pub zones: Vec<Zone>,
    pub min_from_enemy_in: f64,
    pub min_from_marker_in: f64,
}

/// Raw arrival facts handed across the `arrive_one` door so the rules core decides:
/// 1. Ambush Beacon waiver (GF/AoF v3.6 Attack & Defend mission reserves receive no Ambush Beacon waiver),
/// 2. arrival distances and zone shape (mission distances/zones vs the unit's own Ambush/Infiltrate ring),
/// 3. terrain class (GF/AoF v3.6 core rules: `Strider` or `Flying` ignores difficult and dangerous terrain).
#[derive(Debug, Clone, Default)]
pub struct ArrivalFacts<'a> {
    pub mission_reserve: bool,
    pub mission_arrival: Option<&'a MissionArrival>,
    /// The unit's own arrival ring in metres (`arrival_rings` output, or direct caller value).
    pub own_ring_m: f64,
    /// The unit's own edge band in metres (`arrival_rings`' `edge_band_m`; 0 = anywhere). A mission reserve ignores it.
    pub own_edge_band_m: f64,
    /// Caller-supplied objective-marker keep-out in metres when not overridden by `mission_arrival`.
    pub min_from_marker_m: f64,
    /// Raw special-rule names of the arriving unit; `None` falls back to `flying` for legacy callers.
    pub special_rules: Option<&'a [String]>,
    /// Backwards-compatible terrain-class flag used only when `special_rules` is `None`.
    pub flying: bool,
}

/// Effective arrival policy resolved by the rules core from [`ArrivalFacts`] (`resolve_arrival_policy`).
#[derive(Debug, Clone, PartialEq)]
pub struct ArrivalPolicy<'a> {
    pub beacons: &'a [ArrivalBeacon],
    pub shape: Option<&'a [Zone]>,
    pub own_ring_m: f64,
    /// The band from any table edge the arrival must land within, in metres (0 = the zone as given).
    pub edge_band_m: f64,
    pub min_from_marker_m: f64,
    pub flying: bool,
}

/// Resolves the three reserve-arrival rule questions from raw unit and mission facts:
/// 1. A mission reserve (`mission_reserve` with an active `mission_arrival` config) receives no Ambush Beacon waiver.
/// 2. A mission reserve uses `mission_arrival`'s `min_from_enemy_in`, `min_from_marker_in` (converted to metres) and
///    non-empty `zones` shape; otherwise the unit's own arrival ring, caller marker distance and caller shape apply.
/// 3. When `special_rules` is provided, terrain class `flying` holds iff the unit has `Strider` or `Flying`
///    (same rule check as [`deploy_unit_kind`]); otherwise the backwards-compatible `flying` flag applies.
pub fn resolve_arrival_policy<'a>(
    facts: &ArrivalFacts<'a>,
    shape: Option<&'a [Zone]>,
    beacons: &'a [ArrivalBeacon],
) -> ArrivalPolicy<'a> {
    let mission_land = facts.mission_reserve && facts.mission_arrival.is_some();
    let (active_beacons, active_shape, own_ring_m, edge_band_m, min_from_marker_m) = match (mission_land, facts.mission_arrival) {
        (true, Some(ma)) => (
            &[][..],
            if ma.zones.is_empty() { shape } else { Some(ma.zones.as_slice()) },
            ma.min_from_enemy_in * crate::IN2M,
            0.0,
            ma.min_from_marker_in * crate::IN2M,
        ),
        _ => (beacons, shape, facts.own_ring_m, facts.own_edge_band_m, facts.min_from_marker_m),
    };
    let flying = match facts.special_rules {
        Some(rules) => {
            crate::rules::has_special_rule(rules, "Strider") || crate::rules::has_special_rule(rules, "Flying")
        }
        None => facts.flying,
    };
    ArrivalPolicy { beacons: active_beacons, shape: active_shape, own_ring_m, edge_band_m, min_from_marker_m, flying }
}

/// The arrival zone narrowed to "within `band_m` metres of any table edge": a table `Rect` becomes the `EdgeReach` of
/// that depth (every base on the table, the closest point of the closest base within the band, so a deep block still
/// arrives); a band of 0, or a zone that is already shaped, stays. Not `EdgeStrip`, which demands every base FULLY
/// inside the band (the reserve strip). AoF: Regiments 3.6.1 Infiltrate reads 6" (`PENDING_EPOCH_AOFR_INFILTRATE_EDGE`);
/// its Ambush ("within 1\" of any table edge") is meant to read the same helper.
pub fn edge_band_zone(zone: &ArrivalZone, band_m: f64) -> ArrivalZone {
    match zone {
        ArrivalZone::Rect(table) if band_m > 0.0 => ArrivalZone::EdgeReach { table: *table, band_m },
        other => *other,
    }
}

/// Computes the arrival spot and per-model landing layout after resolving [`ArrivalFacts`] in the rules core.
/// Returns `None` when no legal spot exists (the unit stays in reserve; `occupied` is unchanged).
#[allow(clippy::too_many_arguments)]
pub fn arrive_one_plan_for_facts(
    zone: &ArrivalZone, shape: Option<&[Zone]>, objectives: &[(f64, f64)], occupied: &mut Vec<Occupied>,
    enemies: &[ArrivalEnemy], beacons: &[ArrivalBeacon], facts: &ArrivalFacts<'_>,
    board: &Terrain, model_count: usize, base_r: f64, regiment: bool, system: &str, rules_epoch: u32,
) -> Option<ArrivalPlan> {
    let policy = resolve_arrival_policy(facts, shape, beacons);
    arrive_one_plan(
        &edge_band_zone(zone, policy.edge_band_m), policy.shape, objectives, occupied, enemies, policy.beacons, policy.own_ring_m,
        policy.min_from_marker_m, board, model_count, base_r, policy.flying, regiment, system, rules_epoch,
    )
}

/// Computes the arrival spot and per-model landing layout for one AI Ambush or mission reserve unit.
/// Returns `None` when no legal spot exists (the unit stays in reserve; `occupied` is unchanged).
#[allow(clippy::too_many_arguments)]
pub fn arrive_one_plan(
    zone: &ArrivalZone, shape: Option<&[Zone]>, objectives: &[(f64, f64)], occupied: &mut Vec<Occupied>,
    enemies: &[ArrivalEnemy], beacons: &[ArrivalBeacon], own_ring_m: f64, min_from_marker_m: f64,
    board: &Terrain, model_count: usize, base_r: f64, flying: bool, regiment: bool, system: &str, rules_epoch: u32,
) -> Option<ArrivalPlan> {
    if model_count == 0 { return None; }
    let radius = deploy_footprint_radius(model_count, base_r);
    let skirmish = crate::rules::book(system).chain_in_at(rules_epoch) <= crate::mv::SKIRMISH_CHAIN_IN;
    let footprint = if regiment { Vec::new() } else { deploy_footprint_offsets(model_count, base_r, skirmish) };
    let (spot, beacon_index) = arrive_one_with_beacon(
        zone, shape, objectives, occupied, enemies, beacons, own_ring_m, min_from_marker_m,
        board, radius, &footprint, base_r, flying, rules_epoch,
    );
    if !spot.0.is_finite() || !spot.1.is_finite() { return None; }
    let positions = if regiment { Vec::new() } else { place_arrived_models(spot, model_count, &footprint, rules_epoch) };
    Some(ArrivalPlan { spot, positions, radius, beacon_index, yaw: None })
}

/// `_finish_reserve_arrival`'s state half (solo_controller.gd:10118-10123) plus
/// the `capture()` reading that follows it (battle_sim.gd:1477-1489): the unit
/// comes back onto the table with the strength it PARKED, not with a fresh one
/// — Ambush Re-Deployment withdraws a DAMAGED unit (:9951-9958), so `wounds`
/// come from `dormant_wounds` and never from `Profile.wounds_max`.
///
/// The dormant keys are cleared because `capture()` writes them only inside its
/// `if dormant:` arm: a unit back on the table has none, and leaving stale ones
/// would let a second arrival read a strength that was already spent.
/// `earliest_arrival_round` goes back to `-1` for the same reason (:1544 is in
/// that same arm). `ambush_arrived_round` is the stamp `score.rs:60/:74-93`
/// already reads: no seizing or contesting in the round a unit arrives.
///
/// Arriving is DEPLOYMENT, not an activation — `activated` is deliberately not
/// touched, so the unit can still act this round (:10121).
/// S5, the seam the core has never had: a live unit leaves the table INTO
/// reserve. `arrive_unit` below is its inverse, and the two disagree on
/// exactly one thing — `arrive_unit` restores the strength a unit PARKED, this
/// parks a FRESH one. That is the rule, not an oversight: Ambush
/// Re-Deployment withdraws a damaged unit and gets the damaged unit back
/// (:9951-9958), while Reinforcement removes the unit "as destroyed" and
/// places "a new COPY of it" (main.gd:10303-10307 rebuilds the copy at full
/// starting size from the original's own army-list entry).
///
/// The table has two GameUnits for this — the original stays off the table
/// with a spent stamp, the copy is a new runtime unit — and the core has ONE
/// roster index, so the copy comes back at the same index. `reinforcement_used`
/// is what stands in for "the copy does not have the rule".
///
/// Shaken and Fatigue go with the unit that left (main.gd:10237-10240 clears
/// both at the sacrifice): the copy arrives fresh, and a Shaken flag surviving
/// the withdraw would return a unit already in the state that triggered it.
/// `activated` is deliberately NOT touched — the withdraw is not an
/// activation, exactly as the arrival is not one.
pub fn withdraw_as_destroyed(st: &mut crate::state::State, i: usize, round_no: i64) {
    let n = st.profiles.list[st.roster.profile[i]].model_count.max(1);
    let mut wounds = st.profiles.list[st.roster.profile[i]].wounds_max.clone();
    // A header that ships fewer `wounds_max` entries than models would hand
    // `arrive_unit` a short wounds vector for a full-strength unit; pad with
    // the last profiled model rather than returning a unit that cannot be
    // indexed.
    let fallback = wounds.last().copied().unwrap_or(1);
    wounds.resize(n as usize, fallback);
    st.dormant_models[i] = n;
    st.dormant_wounds[i] = wounds;
    st.positions[i] = Vec::new();
    st.wounds[i] = Vec::new();
    st.clear_models(i);
    st.kits_drop(i); // tray-exact S1b: no models, no kits (an arrival starts with none)
    st.alive[i] = 0;
    st.shaken[i] = false;
    st.fatigued[i] = false;
    st.dormant[i] = true;
    st.ambush_arrived_round[i] = -1;
    st.earliest_arrival_round[i] = round_no + 1;
}

/// D11b (Last Stand, R8a): every unit of `side` that stands destroyed (no models, not parked, not
/// recycled before) goes back into reserve ONCE as a fresh full-strength copy (`withdraw_as_destroyed`)
/// and is marked in the `reinforcement_used` ledger, so its own destruction is final. Returns the
/// roster indices recycled, in roster order.
pub fn recycle_destroyed(st: &mut crate::state::State, side: i64, round_no: i64) -> Vec<usize> {
    let mut out = Vec::new();
    for i in 0..st.units() {
        if st.player[i] != side || st.dormant[i] || st.alive[i] > 0 || st.reinforcement_used[i] {
            continue;
        }
        withdraw_as_destroyed(st, i, round_no);
        st.reinforcement_used[i] = true;
        out.push(i);
    }
    out
}

/// D8a mission reserves (Attack & Defend): a held unit arrives this round when the round has reached
/// `from_round` and its die (`faces`, one per held unit in held order) shows `arrive_on` or more.
pub fn mission_arrivals(faces: &[i64], round_no: i64, from_round: i64, arrive_on: i64) -> Vec<bool> {
    faces.iter().map(|&d| round_no >= from_round && d >= arrive_on).collect()
}

/// D8a mission reserves: draw one d6 per held unit in held order on `rng` and judge each against `from_round` and
/// `arrive_on` via [`mission_arrivals`]. Before `from_round` (or when `count == 0`), draws nothing.
pub fn mission_arrival_draw(
    rng: &mut crate::rng::GodotRng, count: usize, round_no: i64, from_round: i64, arrive_on: i64,
) -> (Vec<i64>, Vec<bool>) {
    if round_no < from_round || count == 0 {
        return (Vec::new(), Vec::new());
    }
    let faces: Vec<i64> = (0..count).map(|_| rng.randi_range(1, 6)).collect();
    let arrives = mission_arrivals(&faces, round_no, from_round, arrive_on);
    (faces, arrives)
}

/// D11a (Last Stand, R8a): at a round start (from `from_round` on, recycle missions only) a side with
/// held mission reserves and no unit standing on the table loses those reserves.
pub fn mission_reserves_lost(recycle: bool, round_no: i64, from_round: i64, on_table: usize, held: usize) -> bool {
    recycle && round_no >= from_round && on_table == 0 && held > 0
}

/// D11a: a covered side's unit destroyed for the FIRST time returns to reserve as one full-strength copy;
/// a copy (`recycled`), a unit still held in reserve and a unit whose copy exists already do not.
pub fn mission_recycle_due(recycle: bool, covered: bool, recycled: bool, held: bool, copy_made: bool) -> bool {
    recycle && covered && !recycled && !held && !copy_made
}

/// D8a/D11a — a mission's reserve rule as the catalog writes it (`assets/solo/missions.json` "reserves"); a key the
/// entry leaves out takes the table's default. GF v3.6.0 Advanced Missions p.26: The Rescue "Players may only deploy up
/// to half of their units, and keep the other half in reserves", Last Stand "When an attacker's unit is fully destroyed
/// for the first time, it is placed in reserves".
#[derive(Debug, Clone, PartialEq)]
pub struct MissionReserveRule {
    /// The sides the rule covers: "both", "attacker" or "defender".
    pub who: String,
    /// Last Stand: a covered side's destroyed unit comes back once, and a side with nothing on the table loses them.
    pub recycle: bool,
    /// The die each held unit needs.
    pub arrive_on: i64,
    /// The first round a held unit rolls. The Rescue says "at the beginning of each round after the first", Last Stand
    /// "at the beginning of each round"; both are round 2, because a Last Stand unit is destroyed in round 1 at the
    /// earliest and so is first held at the start of round 2 (lead ruling 10.12.: one `from_round`).
    pub from_round: i64,
}

impl Default for MissionReserveRule {
    fn default() -> Self {
        Self { who: "both".into(), recycle: false, arrive_on: 4, from_round: 2 }
    }
}

/// The slots a mission reserve rule covers, attacker first: `who` "both" or the role's own name.
pub fn mission_reserve_sides(rule: &MissionReserveRule, attacker: i64, defender: i64) -> Vec<i64> {
    [("attacker", attacker), ("defender", defender)].into_iter()
        .filter(|(role, _)| rule.who == "both" || rule.who == *role).map(|(_, slot)| slot).collect()
}

/// One unit of a side at a round start, in roster order: `[side, alive, mission, held]` (`mission` = set aside as a
/// mission reserve, `held` = still off the table in reserve).
pub type MissionUnit = (i64, bool, bool, bool);

/// One covered side's mission reserves at a round start (`mission_reserve_round`); indices into the caller's rows.
#[derive(Debug, Clone, PartialEq)]
pub struct MissionSide {
    pub slot: i64,
    /// Alive mission reserves still held, in roster order.
    pub held: Vec<usize>,
    /// The alive units not held in reserve. A unit still held off the table (a mission reserve or an ordinary Ambush
    /// reserve) is not "on the table" (Last Stand: "if at the beginning of a round the attacker has no units on the
    /// table"; lead ruling 10.12. Q1: book literal).
    pub on_table: usize,
    /// Last Stand: the attacker starts a round without a unit on the table, so every unit it still holds in reserve is
    /// lost (`mission_reserves_lost` applies to the whole unfielded pool).
    pub lost: bool,
    /// The units destroyed by that loss: every alive unit held in reserve, mission reserves and ordinary Ambush
    /// reserves alike ("any remaining reserves"; lead ruling 10.12., consistent with Q1). Empty without a loss.
    pub lost_units: Vec<usize>,
    /// The held units that roll this round's die: none before `from_round` or after a loss. A unit whose roll
    /// succeeded but did not land rolls again next round (ruling 10.12. Q6: every unit in reserve rolls each round).
    pub rolls: Vec<usize>,
}

/// D8a — whether a mission's reserve arrivals are open at the start of `round_no` (dice rolled, zone and gates set).
pub fn mission_arrivals_open(rule: &MissionReserveRule, round_no: i64) -> bool {
    round_no >= rule.from_round
}

/// D8a/D11a — the round start of a mission's reserves, per covered side (attacker first).
pub fn mission_reserve_round(rule: &MissionReserveRule, attacker: i64, defender: i64, units: &[MissionUnit],
        round_no: i64) -> Vec<MissionSide> {
    mission_reserve_sides(rule, attacker, defender).into_iter().map(|slot| {
        let alive: Vec<usize> = (0..units.len()).filter(|&i| units[i].0 == slot && units[i].1).collect();
        let held: Vec<usize> = alive.iter().copied().filter(|&i| units[i].2 && units[i].3).collect();
        let reserves: Vec<usize> = alive.iter().copied().filter(|&i| units[i].3).collect();
        let on_table = alive.len() - reserves.len();
        let lost = mission_reserves_lost(rule.recycle, round_no, rule.from_round, on_table, reserves.len());
        let rolls = if lost || !mission_arrivals_open(rule, round_no) { Vec::new() } else { held.clone() };
        let lost_units = if lost { reserves } else { Vec::new() };
        MissionSide { slot, held, on_table, lost, lost_units, rolls }
    }).collect()
}

/// A unit a player placed from reserve: is it a mission reserve, its centre and its model bases.
#[derive(Debug, Clone, PartialEq)]
pub struct PlacedReserve {
    pub mission: bool,
    pub centre: (f64, f64),
    pub models: Vec<Occupied>,
}

/// What a mission reserve placement breaks (`mission_reserve_judge`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum ReserveBreak {
    Zone,
    Gate(GateBreak),
}

/// D8a — the first mission reserve of a player's hand-over that breaks its arrival rule, with its index: the zone
/// first (every model base wholly inside, `zones_contain_base`, the AI placer's test from EPOCH_135; GF v3.6.0
/// Advanced p.6 "fully within 12\"" = Core Rules "within 12\"" for a placed unit; a unit without models: its centre),
/// then the mission's gates against `enemies` and `markers` (`gate_break`, no friend gate). Units that are no mission
/// reserve are not judged. The table warns on this answer and the placement stands (maintainer ruling 29.11.: a human rule break at
/// the table is warned and allowed).
pub fn mission_reserve_judge(zones: &[Zone], min_from_enemy_in: f64, min_from_marker_in: f64, placed: &[PlacedReserve],
        enemies: &[Occupied], markers: &[(f64, f64)]) -> Option<(usize, ReserveBreak)> {
    placed.iter().enumerate().filter(|(_, u)| u.mission).find_map(|(i, u)| {
        let outside = if u.models.is_empty() { !zones_contain(zones, u.centre) }
            else { u.models.iter().any(|m| !zones_contain_base(zones, m.pos, m.radius)) };
        if outside {
            return Some((i, ReserveBreak::Zone));
        }
        gate_break(&u.models, min_from_enemy_in, min_from_marker_in, 0.0, enemies, markers, &[])
            .map(|g| (i, ReserveBreak::Gate(g)))
    })
}

/// Puts a parked unit back on the table at `spot`, in the round `round_no`.
/// The STATICS ride in explicitly since the S5 template seam (SPAWN_DESIGN
/// _2026-09-08 §3.3): the caller owns which profile's shape the unit comes
/// back in — the Reinforcement path (the one production caller until the
/// Spawn beat, 2b-2) hands the unit's own, the Spawn beat will hand the
/// NAMED TEMPLATE's (`UnitStatic.base_radius` for the model bases; the
/// wounds parked on the slot stay the caller's business).
pub fn arrive_unit(
    st: &mut crate::state::State,
    i: usize,
    spot: (f64, f64),
    round_no: i64,
    us: &crate::unit::UnitStatic,
    footprint: &[(f64, f64)],
    rules_epoch: u32,
) {
    let n = st.dormant_models[i].max(0) as usize;
    let base_r = us.base_radius;
    st.positions[i] = place_arrived_models(spot, n, footprint, rules_epoch).into_iter().map(|(x, z)| [x, 0.0, z]).collect();
    st.wounds[i] = std::mem::take(&mut st.dormant_wounds[i]);
    st.replace_models(i, vec![base_r; n]);
    st.kits_drop(i); // tray-exact S1b: the arriving bodies' kits are unknown here
    st.alive[i] = n as i64;
    st.dormant_models[i] = 0;
    st.dormant[i] = false;
    st.earliest_arrival_round[i] = -1;
    st.ambush_arrived_round[i] = round_no;
    // AoF: Regiments: the block's frame stands with its models (`PENDING_EPOCH_AOFR_BLOCK_MOVE`), its facing as it was:
    // moved by the mean of each model's way from its own slot, right with a short last rank and a Hero in the row.
    let new = rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE);
    if let Some(b) = crate::regiment::block(st, i).filter(|_| new) {
        let slots = crate::regiment::own_slots(st, i, &b);
        let way = st.positions[i].iter().zip(slots).map(|(p, s)| (p, b.to_world(s)))
            .fold([0.0, 0.0], |sum, (p, at)| [sum[0] + p[0] - at[0], sum[1] + p[2] - at[2]]);
        if let Some(pose) = st.regiment[i].as_mut() {
            pose.anchor = [pose.anchor[0] + way[0] / n as f64, 0.0, pose.anchor[2] + way[1] / n as f64];
        }
    }
}

/// The arrival stamp a rule-created unit carries: a unit a Spawn or Split rule places counts as having
/// arrived in the round it appears — the SAME `ambush_arrived_round` stamp `arrive_unit` writes above,
/// which `score::can_hold_marker` and the Ambushing-Piercing-Shot read already consume. Rules 3.6
/// (row UX-16): such a unit can neither seize nor contest an objective on that round; rules 3.5 below
/// `EPOCH_73_V36` kept no stamp, so `-1` = none. `origin` is the table's creation origin: `"spawn"` and
/// `"split"` are rule-unit arrivals, every other origin (Reinforcement, an import) is not.
pub fn arrival_stamp(origin: &str, origin_round: i64, rules_epoch: u32) -> i64 {
    if !matches!(origin, "spawn" | "split") || !rule_on(rules_epoch, EPOCH_73_V36) {
        return -1;
    }
    origin_round
}

pub struct SpawnOffer {
    pub key: String,
    pub eligible: bool,
    pub reach: f64,
}

/// GF 3.6.1 Alien Hives, Spawn: once per model, on activation. A decline
/// suppresses the rest of this round only. Both maps belong to this member.
/// None means this row must leave even the presence of the maps untouched.
pub fn spawn_offer(
    reserve: bool, entry: &crate::rules::Entry, slot: i64, raw: &str, round: i64,
    usage: impl FnOnce(&str) -> (bool, i64),
) -> Option<SpawnOffer> {
    if reserve || !entry.has_primitive() || crate::rules::movement_rule_base_name(raw) != "Spawn" {
        return None;
    }
    let key = format!("{slot}:{raw}");
    let (spent, offered) = usage(&key);
    let eligible = offered != round && !(entry.param_b_or("once_per_game", true) && spent);
    Some(SpawnOffer { key, eligible, reach: entry.param_f("place_in", 0.0) })
}

/// GF 3.6.1 Alien Hives, Spawn. The offer already holds this round. Only
/// insertion consumes the model's use, under the key captured before placement.
pub fn spawn_commit(offer_key: &str, inserted: bool) -> Option<&str> {
    inserted.then_some(offer_key)
}

pub struct RuleUnitCreation<'a> {
    pub origin: &'a str,
    pub round: i64,
    pub arrived: i64,
    pub activated: bool,
}

/// GF v3.6.1 Alien Hives, Spawn (living model) and Daemons of Change, Split (last casualty).
/// The placement solver or hand ghost already checked the 6" circle. A missing profile has
/// size zero. Only a complete, accepted formation can enter play and receive an arrival stamp.
pub fn rule_unit_creation(
    origin: &str, anchor_alive: bool, profile_size: i64, accepted: bool, placed: usize, round: i64, rules_epoch: u32,
) -> Option<RuleUnitCreation<'_>> {
    if !matches!((origin, anchor_alive), ("spawn", true) | ("split", false))
        || !accepted || profile_size <= 0 || placed != profile_size as usize
    {
        return None;
    }
    Some(RuleUnitCreation { origin, round, arrived: arrival_stamp(origin, round, rules_epoch), activated: false })
}

/// One placed base for `deploy_break`: world metres, its scalar radius (the zone and edge tests) and its true shape
/// (round, an oval's semi-axes and yaw, or a regiment's `square` base with its half width and depth and its tray's yaw:
/// the Scout gap is measured base edge to base edge, a square base's zone and edge by its corners).
#[derive(Debug, Clone, Copy)]
pub struct JudgedBase {
    pub pos: (f64, f64),
    pub radius: f64,
    pub oval: bool,
    pub semi_x: f64,
    pub semi_z: f64,
    pub yaw: f32,
    pub square: bool,
}

impl JudgedBase {
    fn rect(&self) -> crate::terrain::Obb {
        crate::terrain::Obb {
            c: [self.pos.0, self.pos.1], he: [self.semi_x, self.semi_z], yaw: f64::from(self.yaw), kind: crate::terrain::NONE, slabs: Vec::new(),
        }
    }

    /// What must stand in the zone: a round or oval base as it is, a square base's four corners.
    fn outline(&self) -> Vec<JudgedBase> {
        if !self.square {
            return vec![*self];
        }
        let o = self.rect();
        crate::terrain::obb_edges_m(o.c, o.he, o.yaw).iter().map(|(p, _)| JudgedBase { pos: (p[0], p[1]), radius: 0.0, square: false, ..*self }).collect()
    }

    /// Base edge to base edge, inches; two loose bases turned as `rules_epoch` reads them, a square one against anything as it stands.
    fn gap_in(&self, other: &JudgedBase, rules_epoch: u32) -> f64 {
        use crate::regiment::{obb_signed_disc_gap_m, obb_signed_gap_m, obb_signed_oval_gap_m};
        match (self.square, other.square) {
            (true, true) => obb_signed_gap_m(&self.rect(), &other.rect()) / crate::IN2M,
            (true, false) if other.oval => {
                obb_signed_oval_gap_m(&self.rect(), [other.pos.0, other.pos.1], [other.semi_x, other.semi_z], f64::from(other.yaw)) / crate::IN2M
            }
            (true, false) => obb_signed_disc_gap_m(&self.rect(), [other.pos.0, other.pos.1], other.radius) / crate::IN2M,
            (false, true) => other.gap_in(self, rules_epoch),
            (false, false) => edge_distance_in(&self.shape(rules_epoch), &other.shape(rules_epoch)),
        }
    }

    fn shape(&self, rules_epoch: u32) -> SettleShape {
        SettleShape {
            center: [self.pos.0 as f32, self.pos.1 as f32], y_in: 0.0, oval: self.oval, square: false, radius: self.radius,
            semi_x: self.semi_x, semi_z: self.semi_z, yaw: crate::geom::base_turn(self.yaw, rules_epoch),
        }
    }

    /// Axis-aligned half extents of the true base shape, metres.
    fn edge_extent_m(&self) -> (f64, f64) {
        if self.square {
            let (s, c) = f64::from(self.yaw).sin_cos();
            (c.abs() * self.semi_x + s.abs() * self.semi_z, s.abs() * self.semi_x + c.abs() * self.semi_z)
        } else if self.oval {
            let (s, c) = f64::from(self.yaw).sin_cos();
            (((self.semi_x * c).powi(2) + (self.semi_z * s).powi(2)).sqrt(),
             ((self.semi_x * s).powi(2) + (self.semi_z * c).powi(2)).sqrt())
        } else {
            (self.radius, self.radius)
        }
    }
}

impl JudgedBase {
    /// The base with its outline drawn in by `by_m` metres.
    fn inset(&self, by_m: f64) -> JudgedBase {
        JudgedBase { radius: self.radius - by_m, semi_x: self.semi_x - by_m, semi_z: self.semi_z - by_m, ..*self }
    }

    /// Circles inside the base that fill it, `(centre, radius)` in metres, for the ground tests that read circles: one for a
    /// round base, a row along the longer axis for an oval or a square one.
    fn inner_circles(&self) -> Vec<((f64, f64), f64)> {
        if !self.oval && !self.square {
            return vec![(self.pos, self.radius)];
        }
        let (long, short) = (self.semi_x.max(self.semi_z), self.semi_x.min(self.semi_z));
        // the largest circle inside an ellipse centred `at` along its long axis; the last one touches the tip
        let reach = if self.square { long - short } else { (long * long - short * short) / long };
        let fits = |at: f64| if self.square || at == 0.0 { short } else { short * (1.0 - at * at / (long * long - short * short)).sqrt() };
        let (s, c) = f64::from(self.yaw).sin_cos();
        let axis = if self.semi_x >= self.semi_z { (c, -s) } else { (s, c) };
        [-1.0, -0.5, 0.0, 0.5, 1.0].map(|k: f64| {
            let at = k * reach;
            ((self.pos.0 + axis.0 * at, self.pos.1 + axis.1 * at), fits(at))
        }).into_iter().collect()
    }
}

/// Why a base cannot physically stand where it is (`impossible_rest`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Impossible {
    /// Part of it is past the table edge.
    OffTable,
    /// It rests on impassable ground (`world_forbidden`).
    Ground,
    /// It stands on base `on`.
    Stacked { on: usize },
}

/// The bases that cannot physically stand where they are, each with its first reason: the table edge, impassable ground,
/// another base. Physical facts about true base shapes as they stand, so no rules epoch; a rule break (the zone, coherency,
/// the 1" to an enemy) is `deploy_break`'s. Less than 0.5 mm is contact. `block[i]` numbers the regiment block base `i` is
/// ranked in (-1 = loose): the tray sets a block's bases against each other, they are not measured among themselves.
pub fn impossible_rest(bases: &[JudgedBase], block: &[i64], board: &Terrain) -> Vec<(usize, Impossible)> {
    impossible_rest_on(bases, block, board, board.walls_world_tiered_m(), bases.len(), usize::MAX)
}

/// Whether one of the first `new` bases cannot stand, stopping at the first one. The others only block: their own standing
/// is not asked, which is what a search for a free spot needs at every point it tries.
pub(crate) fn cannot_stand(bases: &[JudgedBase], new: usize, block: &[i64], board: &Terrain) -> bool {
    !impossible_rest_on(bases, block, board, board.walls_world_tiered_m(), new, 1).is_empty()
}

fn impossible_rest_on(bases: &[JudgedBase], block: &[i64], board: &Terrain, walls: &[WallSeg], judged: usize, most: usize)
    -> Vec<(usize, Impossible)> {
    let half = board.board_in().map(|d| (if d > 0.0 { d } else { 48.0 }) * crate::IN2M * 0.5 + SETTLE_EDGE_TOL_M);
    let judge = |i: usize, b: &JudgedBase| {
        let (ex, ez) = b.edge_extent_m();
        if b.pos.0.abs() + ex > half[0] || b.pos.1.abs() + ez > half[1] {
            return Some(Impossible::OffTable);
        }
        if b.square {
            let rect = b.rect();
            let grown = crate::terrain::Obb { he: [rect.he[0] + 0.002, rect.he[1] + 0.002], ..rect.clone() };
            if walls.iter().any(|&[a, c]| crate::regiment_terrain::crosses_rect(
                &grown, [a[0] as f64, a[1] as f64], [c[0] as f64, c[1] as f64]))
                || crate::regiment_terrain::any_point(&rect, |p| board.type_at([p[0] as f32, 0.0, p[1] as f32]) == CONTAINER)
            {
                return Some(Impossible::Ground);
            }
        } else if b.inner_circles().iter().any(|&(p, r)| world_forbidden(board, walls, p, r)) {
            return Some(Impossible::Ground);
        }
        let inner = b.inset(SETTLE_EDGE_TOL_M);
        let on = bases.iter().enumerate().position(|(j, o)| {
            j != i && (block[i] < 0 || block[j] != block[i]) && inner.gap_in(o, crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE) <= 0.0
        });
        on.map(|on| Impossible::Stacked { on })
    };
    bases.iter().enumerate().take(judged).filter_map(|(i, b)| judge(i, b).map(|why| (i, why))).take(most).collect()
}

/// Where a hand-placed unit must stand: within 12" of its own table edge (`neg_z`: the edge at -z), a catalogue style's
/// zones, or a player-drawn zone the rules do not check.
pub enum DeployArea {
    Edge { board_d_in: f64, neg_z: bool },
    EdgeX { board_w_in: f64, neg_x: bool },
    Style(Vec<Zone>),
    Custom,
}

/// Why a hand-placed unit breaks deployment (`deploy_break`).
#[derive(Debug, Clone, PartialEq)]
pub enum DeployBreak {
    /// A Scout stands `gap_in` from model `enemy` of the given enemy list, inside the Scout gap.
    ScoutGap { gap_in: f64, enemy: usize, limit_in: f64 },
    /// A base is not fully inside the style's zones.
    OutsideZone,
    /// The farthest base edge stands `far_in` from the own table edge, past 12" (plus the Scout band for a Scout).
    PastEdge { far_in: f64, limit_in: f64 },
    /// A regiment's block stands `gap_in` from base `other` of another unit, closer than 1" (`block_too_close`).
    TooClose { gap_in: f64, other: usize },
}

/// Warn and allow (AoF: Regiments Advanced Rules v3.6.1, General Movement: never within 1" of models from other units;
/// spec RG-13): the nearest base of `others`, every other unit's on the table, to a block placed by hand, when it stands
/// closer than 1". A base without a place (not finite) is not on the table. The door asks from
/// `PENDING_EPOCH_AOFR_BLOCK_DEPLOY`.
pub fn block_too_close(block: &[JudgedBase], others: &[JudgedBase]) -> Option<DeployBreak> {
    const KEEP_OFF_IN: f64 = 1.0;
    // a joined Hero's loose base is measured as it stands too, like the block's own bases
    let gaps = others.iter().enumerate().flat_map(|(other, o)| block.iter().map(move |m| (m.gap_in(o, crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE), other)));
    gaps.filter(|g| g.0.is_finite()).min_by(|a, b| a.0.total_cmp(&b.0)).filter(|g| g.0 < KEEP_OFF_IN - 1e-6).map(|(gap_in, other)| DeployBreak::TooClose { gap_in, other })
}

/// Warn and allow (rules 3.6 p.6, "fully within 12 in of the own table edge"; Scouts "fully within" the band past it and
/// over 9" from enemy units that are not Scouts): why `unit`, placed by a player, breaks deployment, or `None`.
/// `enemies` are the placed enemy bases that are not Scouts. A Scout is not held to a style's zones, as on the table.
pub fn deploy_break(unit: &[JudgedBase], scout: bool, enemies: &[JudgedBase], area: &DeployArea, rules_epoch: u32) -> Option<DeployBreak> {
    if scout && rule_on(rules_epoch, EPOCH_73_V36) {
        let limit_in = scout_gap_in(rules_epoch);
        let mut best: Option<(f64, usize)> = None;
        for m in unit {
            for (k, e) in enemies.iter().enumerate() {
                let gap = m.gap_in(e, rules_epoch);
                if best.is_none_or(|(g, _)| gap < g) {
                    best = Some((gap, k));
                }
            }
        }
        if let Some((gap_in, enemy)) = best.filter(|(g, _)| *g <= limit_in) {
            return Some(DeployBreak::ScoutGap { gap_in, enemy, limit_in });
        }
    }
    let unit: Vec<JudgedBase> = unit.iter().flat_map(JudgedBase::outline).collect();
    match area {
        DeployArea::Custom => None,
        DeployArea::Style(zones) => {
            let out = !scout && unit.iter().any(|m| !zone_admits_base(zones, m.pos, m.radius, rules_epoch));
            out.then_some(DeployBreak::OutsideZone)
        }
        DeployArea::Edge { board_d_in, neg_z } => {
            let edge_in = board_d_in / 2.0 * if *neg_z { -1.0 } else { 1.0 };
            let far_in = unit.iter().map(|m| {
                let offset = m.pos.1 / crate::IN2M - edge_in;
                let far = offset.abs() + m.radius / crate::IN2M;
                // At a flush rim, converting centre and radius separately can add one ulp.
                // Restore a whole inch only if it reproduces the exact centre in metres.
                let whole = far.round();
                let centre = (edge_in + offset.signum() * whole) * crate::IN2M - offset.signum() * m.radius;
                if centre == m.pos.1 { whole } else { far }
            }).fold(0.0, f64::max);
            let limit_in = 12.0 + if scout { scout_band_in(rules_epoch) } else { 0.0 };
            (far_in > limit_in).then_some(DeployBreak::PastEdge { far_in, limit_in })
        }
        DeployArea::EdgeX { board_w_in, neg_x } => {
            let edge_in = board_w_in / 2.0 * if *neg_x { -1.0 } else { 1.0 };
            let far_in = unit.iter().map(|m| {
                let offset = m.pos.0 / crate::IN2M - edge_in;
                let far = offset.abs() + m.radius / crate::IN2M;
                let whole = far.round();
                let centre = (edge_in + offset.signum() * whole) * crate::IN2M - offset.signum() * m.radius;
                if centre == m.pos.0 { whole } else { far }
            }).fold(0.0, f64::max);
            let limit_in = 12.0 + if scout { scout_band_in(rules_epoch) } else { 0.0 };
            (far_in > limit_in).then_some(DeployBreak::PastEdge { far_in, limit_in })
        }
    }
}

/// Why a player's Vanguard placement breaks its rule (`vanguard_place_break`), in inches.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum VanguardBreak {
    /// A base reaches `far_in` from where its model was deployed, past the rule's `limit_in`.
    TooFar { far_in: f64, limit_in: f64 },
    /// A base stands `gap_in` from base `enemy`; the rule asks for more than `limit_in`.
    EnemyGap { gap_in: f64, enemy: usize, limit_in: f64 },
    /// Model `model` has no such rule and stands off the spot it was deployed on.
    Fixed { model: usize },
}

/// `vanguard_place_break` for a joined unit whose members answer for themselves (GF / AoF Core Rules v3.6.1 p. 2, Hero):
/// `may_move` holds one answer per model of `unit` (a missing one = yes). A model without the rule does not move from the
/// spot it was deployed on; the reach and the enemy gap are asked of the models that may move. Below the epoch the answers
/// say nothing.
pub fn vanguard_place_break_by(unit: &[JudgedBase], from: &[(f64, f64)], may_move: &[bool], enemies: &[JudgedBase], reach_in: f64, rules_epoch: u32) -> Option<VanguardBreak> {
    let joined = rule_on(rules_epoch, crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES);
    let may = |i: usize| !joined || may_move.get(i).copied().unwrap_or(true);
    if let Some(model) = (0..unit.len().min(from.len())).find(|&i| !may(i) && v2_dist(unit[i].pos, from[i]) > 0.0) {
        return Some(VanguardBreak::Fixed { model });
    }
    // bases and spots are sifted each on its own, so a missing spot drops no base from the enemy gap
    let moved: Vec<JudgedBase> = unit.iter().enumerate().filter(|(i, _)| may(*i)).map(|(_, m)| *m).collect();
    let spots: Vec<(f64, f64)> = from.iter().enumerate().filter(|(i, _)| may(*i)).map(|(_, f)| *f).collect();
    vanguard_place_break(&moved, &spots, enemies, reach_in, rules_epoch)
}

/// GF / AoF army books v3.6.1, Vanguard (Union Assault, Fanatic, Drakesworn read the same): a deployed unit may be placed
/// anywhere fully within `reach_in` of its position, over 9" from enemy units without the rule. `from` is where each model of
/// `unit` was deployed, so several drags are one displacement; `enemies` are the bases that count (`scout_gap_foes`). Neither
/// the zone nor a mission's gates bind it, as in the opponent's own `vanguard_free_place`.
pub fn vanguard_place_break(unit: &[JudgedBase], from: &[(f64, f64)], enemies: &[JudgedBase], reach_in: f64, rules_epoch: u32) -> Option<VanguardBreak> {
    let far_in = unit.iter().zip(from)
        .flat_map(|(m, f)| m.outline().into_iter().map(|b| (v2_dist(b.pos, *f) + b.radius) / crate::IN2M))
        .fold(0.0, f64::max);
    if far_in > reach_in + 1e-6 {
        return Some(VanguardBreak::TooFar { far_in, limit_in: reach_in });
    }
    let gaps = enemies.iter().enumerate().flat_map(|(enemy, e)| unit.iter().map(move |m| (m.gap_in(e, rules_epoch), enemy)));
    gaps.min_by(|a, b| a.0.total_cmp(&b.0)).filter(|g| g.0 <= VANGUARD_GAP_IN)
        .map(|(gap_in, enemy)| VanguardBreak::EnemyGap { gap_in, enemy, limit_in: VANGUARD_GAP_IN })
}

/// Why a hand-placed unit breaks the deployment ORDER (`deploy_order_break`, warn and allow).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OrderBreak {
    /// A Scout placed while `waiting` non-Scout units of either side are still to deploy.
    ScoutEarly { waiting: u32 },
    /// The side has `mine` units down to the other side's `theirs`, more than the alternation allows.
    OutOfTurn { mine: u32, theirs: u32 },
}

/// Warn and allow: why placing one more unit of `slot` breaks the deployment order, or `None`. The roll-off
/// winner and the opponent alternate one unit each (GF / AoF Advanced Rulebook 3.6.0 p.6); a Scout comes
/// after all other units (3.6.1 army book). `mine` / `theirs` count the non-Scout units of `slot` / the other side on the
/// table with this one; `first_slot` deployed first and may stand one unit ahead, the other side never, while the other
/// side `other_waiting`; `waiting_non_scouts` counts the non-Scout units of both sides still to deploy.
pub fn deploy_order_break(scout: bool, waiting_non_scouts: u32, slot: u8, first_slot: u8, mine: u32, theirs: u32, other_waiting: bool) -> Option<OrderBreak> {
    if scout {
        return (waiting_non_scouts > 0).then_some(OrderBreak::ScoutEarly { waiting: waiting_non_scouts });
    }
    let ahead = u32::from(slot == first_slot);
    (mine > theirs + ahead && other_waiting).then_some(OrderBreak::OutOfTurn { mine, theirs })
}

/// GF 3.6.1 p. 1, Deployment. The table distinguishes a tray from a
/// placed formation by its live centre. Rect2 includes only the low edges.
/// Without a spawned living model there is no evidence to hold the start.
pub fn formation_off_table(pts: &[[f32; 2]], origin: [f32; 2], size: [f32; 2]) -> bool {
    if pts.is_empty() { return false; }
    let centre = anchor_of(pts);
    !(0..2).all(|i| centre[i] >= origin[i] && centre[i] < origin[i] + size[i])
}

/// One unit as the start gate sees it (`deploy_start_refusal`).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct GateUnit {
    pub alive: bool,
    /// A Hero joined to a unit: it stands with its host.
    pub attached: bool,
    /// Set aside as a mission reserve.
    pub reserve: bool,
    /// Has Ambush: set aside before deployment (Ambush).
    pub ambush: bool,
    /// Inside a transport: deploys with its transport (Transport).
    pub embarked: bool,
    /// Its models are still off the table (on the tray).
    pub off_table: bool,
}

/// The start gate (GF / AoF Advanced Rulebook 3.6.0 p.6): the indices of `units` that still have to be placed
/// before play may start. A unit set aside (Ambush, 3.6.1 army book; a mission reserve), riding a transport
/// (Transport), joined to a host, or dead does not hold the start. Scouts are not exempt: their placement
/// is part of deployment.
pub fn deploy_start_refusal(units: &[GateUnit]) -> Vec<usize> {
    units.iter().enumerate()
        .filter(|(_, u)| u.alive && u.off_table && !u.attached && !u.reserve && !u.ambush && !u.embarked)
        .map(|(i, _)| i)
        .collect()
}

/// Base overlap below this is noise, not a fault: `SoloController.OVERLAP_EPS_M` (0.5 mm) in inches.
pub const SETTLE_OVERLAP_TOL_IN: f64 = 0.0005 / crate::IN2M;
/// Containment slack in metres (the same 0.5 mm): a base touching its zone or the table edge is inside.
const SETTLE_EDGE_TOL_M: f64 = 0.0005;

/// One unit's end state after the deployment finish, judged by the core's own helpers (D5 F3). Counts are models;
/// `min_enemy_gap_in` is the closest base edge to an enemy base (infinity without enemies).
#[derive(Debug, Clone, PartialEq)]
pub struct SettleVerdict {
    /// Bases not fully within the unit's zone (book p.6 "fully within"; ovals judged by their bounding circle).
    pub out_of_zone: usize,
    pub off_table: usize,
    /// Bases resting on a container or inside a wall's clearance (`world_forbidden`).
    pub forbidden_rest: usize,
    pub coherent: bool,
    pub overlap_own: usize,
    pub overlap_other: usize,
    pub overlap_tray: usize,
    pub min_enemy_gap_in: f64,
}

impl SettleVerdict {
    /// Why the end state is illegal, in a fixed order; empty = legal. The texts go verbatim into the table's log.
    pub fn reasons(&self) -> Vec<&'static str> {
        [
            (self.out_of_zone > 0, "out of zone"),
            (self.off_table > 0, "off the table"),
            (self.forbidden_rest > 0, "forbidden rest"),
            (!self.coherent, "not coherent"),
            (self.overlap_own > 0, "overlaps own model"),
            (self.overlap_other > 0, "overlaps another unit"),
            (self.overlap_tray > 0, "overlaps a tray model"),
            (self.min_enemy_gap_in < 1.0, "within 1 in of an enemy"),
        ]
        .into_iter()
        .filter_map(|(bad, why)| bad.then_some(why))
        .collect()
    }

    pub fn legal(&self) -> bool {
        self.reasons().is_empty()
    }
}

/// D7 (M3) — whether a unit is set aside as an Ambush reserve, and the alias that put it there.
#[derive(Debug, Clone, Default, PartialEq, serde::Serialize)]
pub struct ReserveClaim {
    /// GF v3.6 Ambush sets a unit aside before deployment — Ambush, Infiltrate, Rapid Ambush, or an alias whose
    /// rules-map entry claims the family.
    pub reserve: bool,
    /// The first carried NON-literal alias that claims the family ("" = none), for the arrival's rules-must-log line.
    pub alias: String,
    /// The family word that alias claims: its `counts_as`, else its `grants`.
    pub counts_as: String,
    /// A claiming alias rides the Infiltrate primitive (Surprise Attack): the arrival ring and label are Infiltrate's.
    pub infiltrate_alias: bool,
    /// Rapid Ambush on the unit, own or item-granted, by its exact name (army books 3.6: "may be deployed at the start
    /// of any round, including the first"): the held unit's arrival window opens in round 1 (`HeldReserve.rapid`).
    pub rapid: bool,
}

/// The three names that are the reserve family by their own name (Rapid Ambush: "Counts as having Ambush").
const RESERVE_LITERALS: [&str; 3] = ["Ambush", "Infiltrate", "Rapid Ambush"];

/// D7 (M3) — the ONE reserve claim (`reserve_claim`, GF Core Rules v3.6.1, p. 2, Ambush,
/// GF Alien Hives v3.6.1, Surprise Attack). Own and item-granted rules count. An alias
/// claims only by an explicit `counts_as` or a `grants` of Ambush / Infiltrate (Surprise Attack: "Counts as having
/// Infiltrate"); a rule that merely rides the Ambush primitive (Ambush Beacon, Ambush Re-Deployment) deploys normally.
/// `rules_epoch` picks the map's folder aliases, as every registry read does.
pub fn reserve_claim(reg: &mut crate::rules::Registries, p: &crate::state::Profile, rules_epoch: u32) -> ReserveClaim {
    reg.set_rules_epoch(rules_epoch);
    let mut names: Vec<String> = Vec::new();
    for raw in p.special_rules.iter().chain(p.item_grants.iter()) {
        let n = crate::rules::base_rule_name(raw);
        if !n.is_empty() && !names.contains(&n) {
            names.push(n);
        }
    }
    let mut c = ReserveClaim {
        reserve: names.iter().any(|n| RESERVE_LITERALS.contains(&n.as_str())),
        rapid: names.iter().any(|n| n == "Rapid Ambush"),
        ..Default::default()
    };
    let map = reg.rules_for(&p.game_system);
    for primitive in ["Ambush", "Infiltrate"] {
        for n in names.iter().filter(|n| *n != "Ambush" && *n != "Infiltrate") {
            let Some(e) = map.lookup(&p.faction_folder, n).filter(|e| e.primitive.as_deref() == Some(primitive)) else {
                continue;
            };
            let (counts_as, grants) = (e.param_s("counts_as"), e.param_s("grants"));
            if counts_as.is_empty() && grants != "Ambush" && grants != "Infiltrate" {
                continue;
            }
            c.reserve = true;
            c.infiltrate_alias |= primitive == "Infiltrate";
            if c.alias.is_empty() {
                c.alias = n.clone();
                c.counts_as = if counts_as.is_empty() { grants } else { counts_as }.to_string();
            }
        }
    }
    c
}

/// D7 (M6) — whether a unit may use Ambush Re-Deployment now. Army books 3.6: once per game, when a unit whose models
/// all carry this rule ends its activation, its owner may immediately remove it from the table. The rule must be on the
/// unit (own or item-granted) and on every living joined hero (`attached_hero_rules`); an attached hero has no
/// activation of its own; a unit already off the table or with the use spent cannot.
pub fn may_ambush_redeploy(p: &crate::state::Profile, alive: bool, used: bool, in_reserve: bool, attached: bool) -> bool {
    const RULE: &str = "Ambush Re-Deployment";
    let carries = |rules: &[String]| rules.iter().any(|r| crate::rules::base_rule_name(r) == RULE);
    alive && !used && !in_reserve && !attached
        && (carries(&p.special_rules) || carries(&p.item_grants))
        && p.attached_hero_rules.iter().all(|h| carries(h.as_slice()))
}

/// D7 (D4) — the round an Ambush Re-Deployment withdrawal returns in, or 0 when the unit may not use the rule now
/// (`may_ambush_redeploy`). Army books 3.6: once per game, when a unit whose models all carry this rule ends its
/// activation, its owner may immediately remove it from the table and deploy it as if it had Ambush at the next round's
/// start: `round + 1`. The withdrawal itself spends the once-per-game use.
pub fn ambush_redeploy_return_round(
    p: &crate::state::Profile, alive: bool, used: bool, in_reserve: bool, attached: bool, round: i64,
) -> i64 {
    if may_ambush_redeploy(p, alive, used, in_reserve, attached) { round + 1 } else { 0 }
}

/// D7 — the exact rule name the Reinforcement family compares against ("Reinforcement Aura" is not the rule).
pub const REINFORCEMENT_RULE: &str = "Reinforcement";

/// D7 (D4) — the special-rule lines a returning Reinforcement copy DROPS: "this rule doesn't apply to the new copy of the
/// unit" (army books 3.6, Reinforcement), so exactly the rule itself leaves the card and every other line stays. The answer
/// is the INDICES into `rules`, so the caller drops those entries and keeps its own lines intact (a rating, an aura, a
/// Dictionary entry). The name must match exactly, the same predicate the refusal judge uses.
pub fn reinforcement_copy_drop(rules: &[String]) -> Vec<usize> {
    rules.iter().enumerate().filter(|(_, r)| r.trim() == REINFORCEMENT_RULE).map(|(i, _)| i).collect()
}

/// D7 (D4) — why a unit may not use Reinforcement now (the table words each reason, `SoloController.reinforcement_refusal`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize)]
pub enum ReinforcementRefusal {
    /// The unit has no "Reinforcement" rule line.
    NoRule,
    /// The joined hero at this index (into the heroes handed in) lacks it: "a unit where all models have this rule".
    HeroLacks(usize),
    /// The unit already left the table: its copy is due.
    OnTheWay,
    /// The unit already used the rule.
    Spent,
    /// "is Shaken or fully destroyed" is not met.
    NotShakenNorDestroyed,
}

/// D7 (D4) — the Reinforcement judge for a unit whose owner asks to use it. Army books 3.6, Reinforcement: when every
/// model in a unit carries this rule and the unit is Shaken or fully destroyed, the owner may remove it as destroyed
/// and place a new copy; this rule doesn't apply to the new copy. `own` = the unit's rule lines, `heroes` =
/// each joined hero's rule lines (a joined hero is one of the unit's models); the name must match exactly ("Reinforcement
/// Aura" is not the rule). `due` = its copy is already on the way, `spent` = the use is gone. The first failing check
/// is the reason; `None` = the rule may fire.
pub fn reinforcement_refusal(
    own: &[String], heroes: &[Vec<String>], due: bool, spent: bool, shaken: bool, destroyed: bool,
) -> Option<ReinforcementRefusal> {
    let carries = |rules: &[String]| rules.iter().any(|r| r.trim() == REINFORCEMENT_RULE);
    if !carries(own) {
        Some(ReinforcementRefusal::NoRule)
    } else if let Some(h) = heroes.iter().position(|h| !carries(h)) {
        Some(ReinforcementRefusal::HeroLacks(h))
    } else if due {
        Some(ReinforcementRefusal::OnTheWay)
    } else if spent {
        Some(ReinforcementRefusal::Spent)
    } else if !shaken && !destroyed {
        Some(ReinforcementRefusal::NotShakenNorDestroyed)
    } else {
        None
    }
}

/// D7-R12/R10 — where and when a Reinforcement copy may land, in metres (the table's unit).
#[derive(Debug, Clone, Copy, Default, PartialEq, serde::Serialize)]
pub struct ReinforcementZone {
    /// The band the copy stands FULLY within, measured from any table edge: the registry's `within_in`
    /// (`UnitStatic.reinforcement`); 0 = not a carrier.
    pub edge_m: f64,
    /// The ring the copy keeps from every enemy base: 0 below `EPOCH_73_V36` (3.5 named none), the Ambush 9" from it.
    pub ring_m: f64,
    /// The round the copy arrives in (`withdraw_as_destroyed` writes the same date).
    pub arrival_round: i64,
}

/// D7-R12/R10 — the Reinforcement landing zone of the unit `stat` removed in `round`. Army books 3.6.1: at the next
/// round's start, after Ambushers deploy, the owner may place a new copy wholly within 9" of a table edge and more than
/// 9" from enemy units. The round-start arrival (`rollout::reinforcement_arrivals`) reads the same answer.
pub fn reinforcement_zone(stat: &crate::unit::UnitStatic, round: i64, rules_epoch: u32) -> ReinforcementZone {
    ReinforcementZone {
        edge_m: stat.reinforcement.within_in * crate::IN2M,
        ring_m: if rule_on(rules_epoch, EPOCH_73_V36) { AMBUSH_MIN_ENEMY_DIST_M } else { 0.0 },
        arrival_round: round + 1,
    }
}

/// D7-R12 — one standing model as the Reinforcement blocker list reads it (the table's `_reinforcement_blockers`,
/// main.gd): the facts `rollout::reinforcement_arrivals` already reads off its own state for the same question —
/// `live_bases`' friendly discs and the enemy discs it feeds `arrive_one`.
#[derive(Debug, Clone, Copy, PartialEq, serde::Deserialize)]
pub struct ReinforcementBlocker {
    /// The model's unit's player: the side it stands for.
    pub player: i64,
    /// The model's world XZ position, metres.
    pub pos: (f64, f64),
    /// The model's base bounding radius, metres.
    pub base_radius_m: f64,
    /// Its unit is in reserve: it stands nowhere, it projects nothing.
    pub reserve: bool,
    /// The model rides in a transport: it projects nothing.
    pub embarked: bool,
}

/// D7-R12 — the circles a returning Reinforcement copy may not overlap, one per blocking model, in metres. Every
/// live, non-reserve, non-embarked model blocks with its own base radius; an ENEMY model (a player other than
/// `own_player`) blocks with its base radius plus the reinforcement enemy ring — `reinforcement_zone`'s `ring_m`,
/// the Ambush 9" from `EPOCH_73_V36` (Reinforcement 3.6). `own_player < 0` (no original unit — another caller)
/// keeps plain bases. The same two lists the round-start arrival search builds for `arrive_one`
/// (`rollout::reinforcement_arrivals`: `live_bases`' friendly discs, the enemy discs at
/// `own_ring_m.max(min_dist_m) + pad_m`), so the table's blocker list and the core's own arrival search answer
/// one question.
pub fn reinforcement_blockers(models: &[ReinforcementBlocker], own_player: i64, enemy_ring_m: f64) -> Vec<Occupied> {
    models.iter()
        .filter(|m| !m.reserve && !m.embarked)
        .map(|m| Occupied {
            pos: m.pos,
            radius: m.base_radius_m
                + if own_player >= 0 && m.player != own_player { enemy_ring_m } else { 0.0 },
        })
        .collect()
}

/// Whether a Reinforcement copy for which `placed` of its `size` models found a spot arrives or is lost.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReinforcementPlace {
    Arrive,
    Lost,
}

/// D7-R8 (RULING 08.12.b) — "a new copy of it" is the WHOLE unit at the one moment the rule names: any placement short of
/// every model (declined, no room, or only part of the unit) loses the return; never a short copy, never a later date.
pub fn reinforcement_place_outcome(placed: usize, size: usize) -> ReinforcementPlace {
    if placed < size { ReinforcementPlace::Lost } else { ReinforcementPlace::Arrive }
}

/// D7 (M4) — the three arrival rings of one unit, in metres (the table's unit).
#[derive(Debug, Clone, Copy, Default, PartialEq, serde::Serialize)]
pub struct ArrivalRings {
    /// The ring this unit keeps from every enemy model when it arrives: GF v3.6 Ambush "over 9" away from enemy units",
    /// Infiltrate "over 3" away" (the registry's `min_enemy_dist_in`).
    pub ring_m: f64,
    /// The ring this unit projects onto ENEMY arrivals: Repel Ambushers "Enemy units using Ambush must be set up over
    /// 12" away from this model's unit"; 0 without the rule.
    pub repel_m: f64,
    /// The waiver circle each of this unit's models projects for FRIENDLY arrivals: Ambush Beacon "Friendly units using
    /// Ambush may ignore distance restrictions from enemies if they are deployed within 6" of this model"; 0 without.
    pub beacon_m: f64,
    /// The band from any table edge the unit must arrive within, in metres; 0 = anywhere. AoF: Regiments 3.6.1
    /// Infiltrate "within 6" of any table edge" (`PENDING_EPOCH_AOFR_INFILTRATE_EDGE`, the row's `edge_band_in`).
    pub edge_band_m: f64,
}

/// D7 (M4) — the arrival rings of the unit `p` at `rules_epoch`, read off the rules registry the way the table reads
/// them (ONE source: the Infiltrate alias set is the registry's, never a name list). Own and item-granted rules count.
/// - Own ring: Infiltrate's when the unit carries Infiltrate itself or an alias that claims the family on the Infiltrate
///   primitive (`reserve_claim`; Surprise Attack reads as Infiltrate), then the LARGEST `min_enemy_dist_in`
///   over its rules riding that primitive (3" when none carries one, Regiments' Surprise Attack its own 1"); else 9".
///   From `EPOCH_132_INFILTRATE_AURA_RING` the unit's Aura Channel grants count as carried (GF Dwarf Guilds Infiltrate
///   Aura grants Infiltrate to the model and its unit).
/// - Repel Ambushers: where the book fields it, its `min_dist_in` (12" when the entry carries none).
/// - Ambush Beacon: its `beacon_in` (6" when the book does not field it).
pub fn arrival_rings(reg: &mut crate::rules::Registries, p: &crate::state::Profile, rules_epoch: u32) -> ArrivalRings {
    use crate::rules::{base_rule_name, has_special_rule};
    use crate::unit::{INFILTRATE_MIN_ENEMY_DIST_IN, REPEL_AMBUSHERS_DIST_IN};
    reg.set_rules_epoch(rules_epoch);
    // The own ring's reading: from 132 the Aura Channel grants join the unit's rules (the import's aura pass, in the core).
    let mut own = std::borrow::Cow::Borrowed(p);
    if rule_on(rules_epoch, EPOCH_132_INFILTRATE_AURA_RING) {
        for (_, base) in crate::unit::aura_channel_hits(reg, p) {
            if !has_special_rule(&own.special_rules, &base) {
                own.to_mut().special_rules.push(base);
            }
        }
    }
    let claim = reserve_claim(reg, &own, rules_epoch);
    let infiltrator = has_special_rule(&own.special_rules, "Infiltrate") || claim.infiltrate_alias;
    let names_of = |q: &crate::state::Profile| {
        let mut names: Vec<String> = Vec::new();
        for raw in q.special_rules.iter().chain(q.item_grants.iter()) {
            let n = base_rule_name(raw);
            if !n.is_empty() && !names.contains(&n) {
                names.push(n);
            }
        }
        names
    };
    let (names, own_names) = (names_of(p), names_of(&own));
    let map = reg.rules_for(&p.game_system);
    let entry = |n: &str| map.lookup(&p.faction_folder, n);
    let ring_m = if infiltrator {
        let best = own_names.iter()
            .filter_map(|n| entry(n).filter(|e| e.primitive.as_deref() == Some("Infiltrate")))
            .filter_map(|e| e.params.get("min_enemy_dist_in").and_then(serde_json::Value::as_f64))
            .fold(None, |b: Option<f64>, v| Some(b.map_or(v, |b| b.max(v))));
        best.unwrap_or(INFILTRATE_MIN_ENEMY_DIST_IN) * crate::IN2M
    } else {
        AMBUSH_MIN_ENEMY_DIST_M
    };
    // AoF: Regiments 3.6.1 Infiltrate "within 6\" of any table edge": the widest `edge_band_in` its Infiltrate rows read.
    // AoF: Regiments 3.6.1 Ambush "within 1\" of any table edge": the book's band for a non-Infiltrate reserve claim.
    let edge_band_m = if infiltrator {
        if rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_INFILTRATE_EDGE) {
            own_names.iter()
                .filter_map(|n| entry(n).filter(|e| e.primitive.as_deref() == Some("Infiltrate")))
                .map(|e| e.param_f("edge_band_in", 0.0))
                .fold(0.0, f64::max) * crate::IN2M
        } else {
            0.0
        }
    } else if claim.reserve {
        crate::rules::book(&p.game_system).ambush_edge_band_at(rules_epoch).unwrap_or(0.0) * crate::IN2M
    } else {
        0.0
    };
    let repel = has_special_rule(&p.special_rules, "Repel Ambushers") && (map.empty || map.has_primitive(&p.faction_folder, "Repel Ambushers"));
    let param = |n: &str, key: &str, fallback: f64| entry(n).map_or(fallback, |e| e.param_f(key, fallback));
    ArrivalRings {
        ring_m,
        repel_m: if repel { param("Repel Ambushers", "min_dist_in", REPEL_AMBUSHERS_DIST_IN) * crate::IN2M } else { 0.0 },
        beacon_m: if names.iter().any(|n| n == "Ambush Beacon") {
            param("Ambush Beacon", "beacon_in", AMBUSH_BEACON_RADIUS_IN) * crate::IN2M
        } else {
            0.0
        },
        edge_band_m,
    }
}

/// The rings of a unit on the table, read with the unit it has joined or that has joined it. GF / AoF army books 3.6.1,
/// Repel Ambushers, runs from the bearer's whole unit: from `EPOCH_199_MARK_GRANTS` one living bearer, the host or a
/// joined Hero (`attached_hero_rules` holds living ones only), gives it to every base. `host`: the living unit `p` joined.
pub fn arrival_rings_joined(reg: &mut crate::rules::Registries, p: &crate::state::Profile,
    host: Option<&crate::state::Profile>, rules_epoch: u32) -> ArrivalRings {
    let mut rings = arrival_rings(reg, p, rules_epoch);
    if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        let mut unit = host.unwrap_or(p).clone();
        unit.special_rules.extend(unit.attached_hero_rules.concat());
        rings.repel_m = rings.repel_m.max(arrival_rings(reg, &unit, rules_epoch).repel_m);
    }
    rings
}

/// How the deployment doors treat one unit (`deploy_unit_kind`), read off its rules and its book.
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize)]
pub struct DeployUnitKind {
    /// Strider or Flying: the placement and the finish let it stand in difficult / dangerous terrain.
    pub ignores_terrain: bool,
    /// Vanguard, by name where the book fields it or through any rule riding the Vanguard primitive (Drakesworn, Fanatic,
    /// Union Assault), own or item-granted.
    pub vanguard: bool,
    /// The registry's Vanguard `place_in` in inches (9" when the book does not field it).
    pub place_in_in: f64,
    /// The unit's book keeps a coherency chain of 6" or less (the skirmish systems).
    pub skirmish: bool,
}

/// The deployment facts of the unit `p` at `rules_epoch`, the one reading the AI placement (`deploy_place`) and the
/// finish (`deploy_settle`) are fed: Strider / Flying (direct rules), Vanguard as `RulesRegistry.unit_rule_active` or any
/// effective rule on the Vanguard primitive, the Vanguard entry's `place_in` (default 9"), and the book chain
/// (`rules::book(system).chain_in_at`) at or under 6". The rule is the core's; the table only packs the profile.
pub fn deploy_unit_kind(reg: &mut crate::rules::Registries, p: &crate::state::Profile, rules_epoch: u32) -> DeployUnitKind {
    use crate::rules::has_special_rule;
    use crate::unit::{carries_primitive, unit_param_f, unit_rule_active};
    reg.set_rules_epoch(rules_epoch);
    DeployUnitKind {
        ignores_terrain: has_special_rule(&p.special_rules, "Strider") || has_special_rule(&p.special_rules, "Flying"),
        vanguard: unit_rule_active(reg, p, "Vanguard") || carries_primitive(reg, p, "Vanguard"),
        place_in_in: unit_param_f(reg, p, "Vanguard", "place_in", 9.0),
        skirmish: crate::rules::book(&p.game_system).chain_in_at(rules_epoch) <= 6.0,
    }
}

/// Whether the unit `p` is a Scout for its deployment ("May be set aside before deployment. After all other units are
/// deployed ..."), read the way the table read it (`SoloController.unit_has_scout`): the base rule name over the unit's
/// own rules or its item grants. This is the flag `SideUnit.scout` carries into `deploy_order` / `scouts_set_aside`; the
/// core owns the read, the table only packs the profile. Joined heroes do not vote: a joined hero is its own
/// `SideUnit` (`attached`), and the table never read a hero's Scout as its host's.
pub fn deploy_scout(p: &crate::state::Profile) -> bool {
    crate::unit::has_exact_rule(&p.special_rules, "Scout") || crate::unit::has_exact_rule(&p.item_grants, "Scout")
}

/// D7 (M5) — the worst ring breach of a human Ambush arrival, as the table names it (`_solo_warn_ambush_proximity`).
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize)]
pub struct ArrivalBreach {
    /// The breached gap, base edge to base edge, inches.
    pub gap_in: f64,
    /// The ring it breaches: the arriver's own, or the enemy's wider Repel Ambushers.
    pub ring_in: f64,
    /// The ring is the enemy's Repel Ambushers.
    pub repel: bool,
}

/// D7 (M5) — which ring a human Ambush arrival breaches worst. `own_in` is the arriver's ring (GF/AoF Core Rules 3.6.1 p.2
/// Ambush "over 9" away from enemy units", Infiltrate "over 3""), `enemies` one `(gap_in, repel_in)` per enemy unit on the
/// table: its nearest base-to-base gap (infinite = no pair) and its Repel Ambushers ring ("Enemy units using Ambush
/// must be set up over 12" away from this model's unit"; 0 = none). Each enemy needs the wider of the two rings; the
/// breach that falls shortest of its ring wins, the first on a tie. `None` = no ring breached. A human breach is
/// warned and allowed (maintainer ruling 29.11.): this judges, it never refuses.
pub fn arrival_breach(own_in: f64, enemies: &[(f64, f64)]) -> Option<ArrivalBreach> {
    let mut worst: Option<ArrivalBreach> = None;
    for &(gap_in, repel_in) in enemies {
        let ring = own_in.max(repel_in);
        // The table converts metres back to inches. Restore a whole-inch ring only on an exact
        // round trip (e.g. 12 becomes 11.999999999999998). Never round the measured gap.
        let whole = ring.round();
        let need = if whole * crate::IN2M / crate::IN2M == ring { whole } else { ring };
        let deeper = worst.is_none_or(|w| need - gap_in > w.ring_in - w.gap_in);
        if gap_in <= need && deeper {
            worst = Some(ArrivalBreach { gap_in, ring_in: need, repel: repel_in > own_in });
        }
    }
    worst
}

/// D7 (M7) — the edge band breach of a human Ambush arrival, inches: `bases` are the judged bases of the unit and its
/// joined Heroes, `board_w_in` / `board_d_in` the table (centred on the origin), `band_in` the rule's allowed band. The
/// closest base edge is measured from the true base shape (round, oval or yawed square), not its circumscribing radius.
/// AoF: Regiments Advanced Rules 3.6.1 Ambush "may be deployed within 1\" of any table edge".
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize)]
pub struct ArrivalEdgeBreach {
    pub gap_in: f64,
    pub band_in: f64,
}

/// Whether a human arrival's closest base edge stands outside its edge band; `None` = no band, a non-finite base, or
/// within the band. Warned and allowed (maintainer ruling 29.11.): this judges, it never refuses.
pub fn arrival_edge_breach(bases: &[JudgedBase], board_w_in: f64, board_d_in: f64, band_in: f64) -> Option<ArrivalEdgeBreach> {
    if !band_in.is_finite() || band_in <= 0.0 || !board_w_in.is_finite() || !board_d_in.is_finite()
        || board_w_in <= 0.0 || board_d_in <= 0.0 {
        return None;
    }
    let (half_w, half_d) = (board_w_in / 2.0 * crate::IN2M, board_d_in / 2.0 * crate::IN2M);
    let gap_in = bases.iter().filter(|b| b.pos.0.is_finite() && b.pos.1.is_finite()).map(|b| {
        let (ex, ez) = b.edge_extent_m();
        (half_w - b.pos.0.abs() - ex).min(half_d - b.pos.1.abs() - ez) / crate::IN2M
    }).fold(f64::INFINITY, f64::min);
    (gap_in.is_finite() && (gap_in < -1e-6 || gap_in > band_in + 1e-6)).then_some(ArrivalEdgeBreach { gap_in, band_in })
}

/// D7 (M5) — one model's nearest friendly beacon (`SoloController.beacon_cover`).
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize)]
pub struct BeaconRead {
    /// Index into the beacons handed in.
    pub beacon: usize,
    pub dist_in: f64,
    pub radius_in: f64,
    /// Ambush Beacon: "within 6" of this model", with the 0.5 mm ruler slack (`BEACON_EPS_M`).
    pub covered: bool,
    /// Not covered, but within `AMBUSH_BEACON_NOTICE_IN`: the beacon that did not reach is named (every applied or
    /// unapplied rule logs).
    pub notice: bool,
}

/// D7 (M5) — the Ambush Beacon reads of an arriving unit: per model (`models`, world XZ metres) its nearest beacon of
/// `beacons` (the first on a tie). Returns the first covered read (the waiver: "Friendly units using Ambush may ignore
/// distance restrictions from enemies if they are deployed within 6" of this model"; any model inside puts the unit
/// within) and the nearest read overall (named when it did not reach). Both `None` without beacons.
pub fn beacon_reads(models: &[(f64, f64)], beacons: &[ArrivalBeacon]) -> (Option<BeaconRead>, Option<BeaconRead>) {
    let (mut cover, mut nearest): (Option<BeaconRead>, Option<BeaconRead>) = (None, None);
    for &m in models {
        let mut best: Option<(f64, usize)> = None;
        for (i, b) in beacons.iter().enumerate() {
            let d = v2_dist(m, b.pos);
            if best.is_none_or(|(bd, _)| d < bd) {
                best = Some((d, i));
            }
        }
        let Some((d, i)) = best else { continue };
        let r = beacons[i].radius_m;
        let (dist_in, covered) = (d / crate::IN2M, d <= r + BEACON_EPS_M);
        let notice = !covered && dist_in <= AMBUSH_BEACON_NOTICE_IN;
        let read = BeaconRead { beacon: i, dist_in, radius_in: r / crate::IN2M, covered, notice };
        if read.covered && cover.is_none() {
            cover = Some(read);
        }
        if nearest.is_none_or(|n| read.dist_in < n.dist_in) {
            nearest = Some(read);
        }
    }
    (cover, nearest)
}

/// D7 (M5) — the warning a human Ambush arrival gets: its worst ring breach (`arrival_breach`) and whether a friendly
/// Ambush Beacon waives it. Ambush Beacon: "Friendly units using Ambush may ignore distance restrictions from enemies
/// if they are deployed within 6" of this model" — `covered` is `beacon_reads`' cover (any model of the unit inside).
/// `None` = no ring breached (no line at all, waiver or not). A human breach is warned and allowed (ruling 29.11.).
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize)]
pub struct ArrivalWarning {
    pub breach: ArrivalBreach,
    /// The breach stands inside a friendly beacon's circle: named as waived, never warned.
    pub waived: bool,
}

pub fn arrival_warning(own_in: f64, enemies: &[(f64, f64)], covered: bool) -> Option<ArrivalWarning> {
    arrival_breach(own_in, enemies).map(|breach| ArrivalWarning { breach, waived: covered })
}

/// D7 (M4) — one unit of a side as the arrival field reads it: the table packs its state, the core decides what it
/// projects onto an Ambush arrival. `models` are its alive models, `(pos XZ metres, base radius metres)`; `repel_m` and
/// `beacon_m` its `arrival_rings`.
#[derive(Debug, Clone, Default, PartialEq, serde::Deserialize)]
pub struct FieldUnit {
    pub alive: bool,
    /// Held in Ambush reserve (off the table).
    pub reserve: bool,
    /// Inside a transport (its models park on the owner's tray).
    pub embarked: bool,
    pub repel_m: f64,
    pub beacon_m: f64,
    pub models: Vec<((f64, f64), f64, bool)>, // centre and pad in metres, projects the beacon
}

/// D7 (M4) — what one side's units project onto an Ambush arrival.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ArrivalProjection {
    /// The enemy rings an arrival of the OTHER side keeps, one per model (`arrive_one`'s `enemies`).
    pub enemies: Vec<ArrivalEnemy>,
    /// The units that cast those rings (indices into the units handed in), for the human arrival warning.
    pub enemy_units: Vec<usize>,
    /// The waiver circles a friendly arrival may use, one per beacon bearer, with its unit index.
    pub beacons: Vec<(ArrivalBeacon, usize)>,
}

/// D7 (M4) — the arrival field of one side. GF v3.6 p.13 Ambush: "deployed anywhere over 9" away from enemy units";
/// the rule measures from units standing on the table, so a destroyed unit, one still held in Ambush reserve and one
/// inside a transport cast nothing (an embarked unit is in its transport, not on the table: its transport's own
/// models ring for it; its models park on the owner's tray; ruling 10.12.). Every other alive unit rings each of
/// its models: pad = the model's base radius (closest point to closest point), min distance = its unit's Repel
/// Ambushers distance (0 if absent). Only beacon bearers project a friendly arrival circle.
pub fn arrival_projection(units: &[FieldUnit]) -> ArrivalProjection {
    let mut out = ArrivalProjection::default();
    for (i, u) in units.iter().enumerate() {
        if !u.alive || u.reserve || u.embarked {
            continue;
        }
        out.enemy_units.push(i);
        out.enemies.extend(u.models.iter().map(|&(pos, pad_m, _)| ArrivalEnemy { pos, min_dist_m: u.repel_m, pad_m }));
        if u.beacon_m > 0.0 {
            out.beacons.extend(u.models.iter().filter(|m| m.2).map(|&(pos, _, _)| (ArrivalBeacon { pos, radius_m: u.beacon_m }, i)));
        }
    }
    out
}

/// D5 F3: the legality of every unit's end state after a deployment finish, one verdict per unit in `units` order.
/// `sides[i]` is unit i's player (enemy = another side), `chain_in[i]` its coherency chain (9", or 6" for a
/// skirmish unit). `tray` = the bases still on a side tray, as `deploy_finish_all` reads them. The table extent is
/// `board.board_in()` (4x4 ft when absent, as the repair's edge gate). Read-only: judges, never moves.
pub fn settle_verdicts(
    units: &[SettleUnit],
    sides: &[i64],
    chain_in: &[f64],
    board: &Terrain,
    walls: &[WallSeg],
    tray: &[([f32; 2], f64)],
    rules_epoch: u32,
) -> Vec<SettleVerdict> {
    assert!(sides.len() == units.len() && chain_in.len() == units.len(), "one side and one chain per unit");
    let [bw_in, bd_in] = board.board_in();
    let half = (
        (if bw_in > 0.0 { bw_in } else { 48.0 }) * crate::IN2M * 0.5,
        (if bd_in > 0.0 { bd_in } else { 48.0 }) * crate::IN2M * 0.5,
    );
    let t = SETTLE_EDGE_TOL_M;
    let shapes: Vec<Vec<SettleShape>> = units.iter().map(|u| u.coherency_shapes(board, rules_epoch)).collect();
    let offsets: Vec<usize> = shapes.iter().scan(0usize, |n, s| { let at = *n; *n += s.len(); Some(at) }).collect();
    let mut bases: Vec<JudgedBase> = Vec::new();
    let mut owners: Vec<(usize, usize)> = Vec::new();
    let mut blocks: Vec<i64> = Vec::new();
    for (ui, u) in units.iter().enumerate() {
        for (mi, s) in shapes[ui].iter().enumerate() {
            bases.push(s.as_judged());
            owners.push((ui, mi));
            blocks.push(u.blocks.get(mi).copied().unwrap_or(-1));
        }
    }
    let stacked = impossible_rest_on(&bases, &blocks, board, walls, bases.len(), usize::MAX);
    let mut out = Vec::with_capacity(units.len());
    for (ui, u) in units.iter().enumerate() {
        let mut v = SettleVerdict {
            out_of_zone: 0,
            off_table: 0,
            forbidden_rest: 0,
            coherent: config_coherent(&shapes[ui], chain_in[ui]),
            overlap_own: 0,
            overlap_other: 0,
            overlap_tray: 0,
            min_enemy_gap_in: f64::INFINITY,
        };
        let ((zx, zy), (ex, ey)) = (u.zone.pos, u.zone.end());
        for (i, s) in shapes[ui].iter().enumerate() {
            let (p, r) = ((s.center[0] as f64, s.center[1] as f64), s.bounding_radius());
            let loose = blocks[offsets[ui] + i] < 0;
            let outside_zone = if s.square {
                // a block under the block deployment is asked of the drawn zones as its placement asked it
                let block = !loose && rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_DEPLOY);
                let o = s.as_judged().rect();
                s.as_judged().outline().iter().any(|c| {
                    c.pos.0 < zx - t || c.pos.0 > ex + t || c.pos.1 < zy - t || c.pos.1 > ey + t
                        || (!block && !u.shapes.is_empty() && !zones_contain(&u.shapes, c.pos))
                }) || (block && !u.shapes.is_empty() && !base_in_zones(&u.shapes, p, (o.he[0], o.he[1]), o.yaw))
            } else {
                p.0 - r < zx - t || p.0 + r > ex + t || p.1 - r < zy - t || p.1 + r > ey + t
                    || (!u.shapes.is_empty() && !zones_contain_base(&u.shapes, p, (r - t).max(0.0)))
            };
            v.out_of_zone += usize::from(outside_zone);
            if loose {
                // A loose base keeps the pre-block finish lines (bounding circle and the old edge distance):
                // below 240 the geoms carry the turned-oval sign the other way round, and inner_circles reads it.
                v.off_table += usize::from(p.0.abs() + r > half.0 + t || p.1.abs() + r > half.1 + t);
                v.forbidden_rest += usize::from(world_forbidden(board, walls, p, r));
                v.overlap_own += shapes[ui][i + 1..]
                    .iter()
                    .enumerate()
                    .filter(|&(j, o)| blocks[offsets[ui] + i + 1 + j] < 0 && edge_distance_in(s, o) < -SETTLE_OVERLAP_TOL_IN)
                    .count();
            }
            for (uj, other) in shapes.iter().enumerate().filter(|&(uj, _)| uj != ui) {
                for (k, o) in other.iter().enumerate() {
                    let g = edge_distance_in(s, o);
                    if loose && blocks[offsets[uj] + k] < 0 {
                        v.overlap_other += usize::from(g < -SETTLE_OVERLAP_TOL_IN);
                    }
                    if sides[uj] != sides[ui] {
                        v.min_enemy_gap_in = v.min_enemy_gap_in.min(g);
                    }
                }
            }
            for (tp, tr) in tray {
                let (dx, dy) = ((s.center[0] - tp[0]) as f64, (s.center[1] - tp[1]) as f64);
                v.overlap_tray += usize::from((if s.square { crate::regiment::obb_signed_disc_gap_m(&s.as_judged().rect(), [tp[0] as f64, tp[1] as f64], *tr) / crate::IN2M } else { ((dx * dx + dy * dy).sqrt() - r - tr) / crate::IN2M }) < -SETTLE_OVERLAP_TOL_IN);
            }
        }
        out.push(v);
    }
    for (i, why) in stacked {
        let (ui, _) = owners[i];
        let block_base = blocks[i] >= 0;
        match why {
            Impossible::OffTable if block_base => out[ui].off_table += 1,
            Impossible::Ground if block_base => out[ui].forbidden_rest += 1,
            Impossible::Stacked { on } if block_base || blocks[on] >= 0 => {
                let (uj, _) = owners[on];
                if uj == ui {
                    if i < on {
                        out[ui].overlap_own += 1;
                    }
                } else {
                    out[ui].overlap_other += 1;
                }
            }
            _ => {}
        }
    }
    out
}
/// D7 — one unit held in reserve at a round start: Ambush and its aliases, an Ambush Re-Deployment return, a
/// mission reserve. The caller lists only alive units still off the table.
#[derive(Debug, Clone, Default, serde::Deserialize)]
#[serde(default)]
pub struct HeldReserve {
    pub key: String,
    /// Rapid Ambush (army books 3.6): "may be deployed at the start of any round, including the first".
    pub rapid: bool,
    /// Ambush Re-Deployment's return date, 0 = none: "deploy it as if it had Ambush at the beginning of the next
    /// round" — that round only, not later.
    pub return_round: i64,
    /// A mission reserve arrives only in the round its arrival roll succeeded (`Some(0)` = not rolled in).
    pub mission_round: Option<i64>,
}

/// D7 (M2) — whether `u` may arrive at the start of `round`. GF v3.6 p.13 Ambush: "at the start of any round after
/// the first"; Rapid Ambush from round 1; a Re-Deployment return in its round only; a mission reserve in the round
/// its roll succeeded (the table's `SoloController.may_arrive_this_round`).
pub fn may_arrive(u: &HeldReserve, round: i64) -> bool {
    if let Some(r) = u.mission_round {
        return r == round;
    }
    if u.return_round > 0 {
        return round == u.return_round;
    }
    round >= if u.rapid { 1 } else { 2 }
}

/// D7 (M2) — the round `u`'s arrival window opens, the snapshot's `earliest_arrival_round`: a mission reserve's rolled
/// round (`-1` = no winning roll yet, it waits on its die), a Re-Deployment's return date, else 1 with Rapid Ambush and
/// 2 for plain Ambush. The same three arms as `may_arrive`, which answers for one round.
pub fn arrival_round(u: &HeldReserve) -> i64 {
    match u.mission_round {
        Some(r) => if r > 0 { r } else { -1 },
        None if u.return_round > 0 => u.return_round,
        None => if u.rapid { 1 } else { 2 },
    }
}

/// Solo alternates until both sides are dry. Two human players do the same from epoch 143.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ArrivalMode {
    #[default]
    Solo,
    Hotseat,
    Online,
}

/// D7 — the round-start arrival hand-over the table asks about: `held` per side ([slot 1, slot 2]), `opener` = the
/// side that activates next, `last` = the side last offered a turn (none at the start), `passed` = a side that said
/// "none this round" or has no legal spot left (dry for the rest of this round). `last_activator` = the side that took
/// the last activation of the previous round (round 1: the roll-off loser); when given, the core names the opener from
/// it (`arrival_opener`) and `opener` is not read.
#[derive(Debug, Clone, Default, serde::Deserialize)]
#[serde(default)]
pub struct ArrivalTurn {
    pub mode: ArrivalMode,
    /// Two-human callers without a recorded epoch keep one opportunity per side.
    pub rules_epoch: u32,
    pub round: i64,
    pub opener: u8,
    pub last_activator: Option<u8>,
    /// Only the solo driver hands a human placement to the computer's spot search.
    pub solo_epoch: Option<u32>,
    pub last: Option<u8>,
    pub held: [Vec<HeldReserve>; 2],
    pub passed: [bool; 2],
}

impl ArrivalTurn {
    /// After a successful human placement, rebuild both occupancy and enemy distance rings.
    /// A beacon can waive the distance but cannot waive physical overlap.
    pub fn refresh_solo_blockers(&self) -> bool {
        self.solo_epoch.is_some_and(|epoch| rule_on(epoch, crate::acts::EPOCH_142_SOLO_ARRIVAL_BLOCKERS))
    }
}

/// Whose arrival it is: `slot` (`None` = the round's arrivals are over), the keys that side may land now, and
/// whether the other side is dry.
#[derive(Debug, Clone, Default, PartialEq, serde::Serialize)]
pub struct ArrivalStep {
    pub slot: Option<u8>,
    pub ready: Vec<String>,
    pub alone: bool,
}

/// D7 — "the player that activates next" at a round start, from the side that took the last activation of the previous
/// round. GF v3.6 p.7: "On each new round the player that finished activating first on the last round gets the first
/// turn"; with two players the side that did not take the last activation finished first. Round 1: the table hands the
/// roll-off loser, so the roll-off winner ("gets the first turn", p.7) opens.
pub fn arrival_opener(last_activator: u8) -> u8 {
    if last_activator == 1 { 2 } else { 1 }
}

/// D7 (M1) — the ONE source of the round-start arrival order. GF v3.6 p.13: "Players alternate in placing Ambush
/// units, starting with the player that activates next." A side with nothing that may arrive, or that passed, is
/// skipped; both dry = done.
pub fn arrival_next(t: &ArrivalTurn) -> ArrivalStep {
    let opener = match t.last_activator {
        Some(a) => arrival_opener(a),
        None if t.opener == 2 => 2,
        None => 1,
    };
    let mut passed = t.passed;
    if matches!(t.mode, ArrivalMode::Hotseat | ArrivalMode::Online)
        && !rule_on(t.rules_epoch, crate::acts::EPOCH_143_AMBUSH_ALTERNATION)
    {
        // Once the second side has been asked, even a newly held unit cannot reopen the first turn.
        // A missing peer, a timeout and an explicit pass consume the same opportunity as a placement.
        if t.last == Some(3 - opener) {
            return ArrivalStep::default();
        }
        if t.last == Some(opener) {
            passed[usize::from(opener - 1)] = true;
        }
    }
    let ready = |k: usize| -> Vec<String> {
        if passed[k] {
            return Vec::new();
        }
        t.held[k].iter().filter(|u| may_arrive(u, t.round)).map(|u| u.key.clone()).collect()
    };
    let r = [ready(0), ready(1)];
    match alternate(opener, t.last, [r[0].len(), r[1].len()]) {
        None => ArrivalStep::default(),
        Some((slot, _, alone)) => ArrivalStep { slot: Some(slot), ready: r[usize::from(slot - 1)].clone(), alone },
    }
}

#[cfg(test)]
#[path = "tests/deployment/mod.rs"]
mod family_tests;
