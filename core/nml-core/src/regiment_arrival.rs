//! AoF: Regiments Advanced Rules v3.6.1, Ambush and General Movement: a unit arrives from reserve as the ranked block it
//! is, so one spot and one facing place all of its bases. The book leaves the facing to the unit's player.

use crate::deployment::{beacon_box, best_spot, edge_band_zone, rect_intersection, resolve_arrival_policy, spot_blocked, straddles_tiers, zones_contain};
use crate::deployment::{ArrivalBeacon, ArrivalEnemy, ArrivalFacts, ArrivalPlan, ArrivalPolicy, ArrivalZone, Occupied, Rect};
use crate::deployment::{BEACON_EPS_M, BLOCK_KEEP_OFF_M, DEPLOY_SPOT_STEP_M, TERRAIN_SAMPLE_STEP_M};
use crate::regiment::{hero_block_slots, obb_disc_gap_m};
use crate::terrain::{obb_edges_m, Obb, Terrain, NONE};
use std::f64::consts::{FRAC_PI_2, PI, SQRT_2};

/// A base in its tray's frame (+z the front), in metres: its centre, half its width and half its depth.
pub type Base = ([f64; 2], [f64; 2]);

/// The bases that models stand on, of `hosts` models on `host` bases (width, depth) with their joined `heroes`' bases, `frontage` files
/// wide: the host's first. An empty file of a short last rank takes no room.
pub fn arriving_block(host: [f64; 2], hosts: usize, heroes: &[[f64; 2]], frontage: usize) -> Vec<Base> {
    let half = |b: [f64; 2]| b.map(|v| v / 2.0);
    let sizes = std::iter::repeat_n(host, hosts).chain(heroes.iter().copied()).map(half);
    hero_block_slots(host, hosts, heroes, frontage).into_iter().zip(sizes).collect()
}

/// What an arrival is judged against, as `deployment::arrive_one_plan_for_facts` gets it.
pub struct BlockArrival<'a> {
    pub zone: &'a ArrivalZone,
    pub shape: Option<&'a [crate::objectives::Zone]>,
    pub objectives: &'a [(f64, f64)],
    pub occupied: &'a [Occupied],
    pub enemies: &'a [ArrivalEnemy],
    pub beacons: &'a [ArrivalBeacon],
    pub facts: &'a ArrivalFacts<'a>,
    pub board: &'a Terrain,
}

fn turned(yaw: f64, [x, z]: [f64; 2]) -> (f64, f64) {
    let (s, c) = yaw.sin_cos();
    (x * c + z * s, z * c - x * s)
}

impl BlockArrival<'_> {
    /// The spot nearest to an objective where the whole block may stand with its front to the enemy nearest to that spot;
    /// with room nowhere, the same with a quarter turn right or left, then with its back to them. An Ambush Beacon's
    /// circle comes first, as for a loose unit. `None`: it stays in reserve.
    pub fn plan(&self, block: &[Base]) -> Option<ArrivalPlan> {
        let policy = resolve_arrival_policy(self.facts, self.shape, self.beacons);
        let zone = edge_band_zone(self.zone, policy.edge_band_m);
        let table = zone.search_rect();
        [0.0, FRAC_PI_2, -FRAC_PI_2, PI].into_iter().find_map(|turn| {
            let front = |p: (f64, f64)| self.front(p, &table) + turn;
            let covered = policy.beacons.iter().enumerate().find_map(|(i, b)| {
                let near = |p: (f64, f64)| (p.0 - b.pos.0).hypot(p.1 - b.pos.1) <= b.radius_m + BEACON_EPS_M;
                let circle = rect_intersection(&beacon_box(b), &table);
                self.search(&circle, |p| near(p) && self.fits(block, p, front(p), &zone, &policy, false)).map(|p| (p, Some(i)))
            });
            let (spot, beacon_index) = covered.or_else(|| self.search(&table, |p| self.fits(block, p, front(p), &zone, &policy, true)).map(|p| (p, None)))?;
            let yaw = front(spot);
            let positions = block.iter().map(|&(c, _)| turned(yaw, c)).map(|o| (spot.0 + o.0, spot.1 + o.1)).collect();
            Some(ArrivalPlan { spot, positions, radius: 0.0, beacon_index, yaw: Some(yaw) })
        })
    }

    /// The tray yaw that looks from `p` at the nearest enemy, at the middle of the table when there is none.
    fn front(&self, p: (f64, f64), table: &Rect) -> f64 {
        let far = |e: &ArrivalEnemy| (e.pos.0 - p.0).hypot(e.pos.1 - p.1);
        let to = self.enemies.iter().min_by(|a, b| far(a).total_cmp(&far(b))).map_or_else(|| table.centre(), |e| e.pos);
        (to.0 - p.0).atan2(to.1 - p.1)
    }

    fn search(&self, rect: &Rect, fits: impl Fn((f64, f64)) -> bool) -> Option<(f64, f64)> {
        let at = best_spot(rect, self.objectives, &[], 0.0, &|p| !fits(p), DEPLOY_SPOT_STEP_M, &[], 0.0, f64::INFINITY);
        at.0.is_finite().then_some(at)
    }

    /// Whether every base of the block may stand with its tray at `p`, turned by `yaw`: on the table and in the zone, on open
    /// ground, an inch from every other base, and with `ringed` farther from every enemy than its distance.
    fn fits(&self, block: &[Base], p: (f64, f64), yaw: f64, zone: &ArrivalZone, policy: &ArrivalPolicy, ringed: bool) -> bool {
        let rect = |&(c, he): &Base| Obb { c: [p.0 + turned(yaw, c).0, p.1 + turned(yaw, c).1], he, yaw, kind: NONE, slabs: Vec::new() };
        let rects: Vec<Obb> = block.iter().map(rect).collect();
        let corners: Vec<(f64, f64)> = rects.iter().flat_map(|r| obb_edges_m(r.c, r.he, r.yaw)).map(|(k, _)| (k[0], k[1])).collect();
        let table = zone.search_rect();
        let stands = |&k: &(f64, f64)| table.has_point(k) && policy.shape.is_none_or(|s| zones_contain(s, k));
        if !corners.iter().all(stands) || !zone.admits((0.0, 0.0), 0.0, &corners, 0.0) { return false; }
        // How much farther than `of` the closest base is from `c`; from what the whole block cannot reach only that it is farther.
        let span = corners.iter().map(|k| (k.0 - p.0).hypot(k.1 - p.1)).fold(0.0, f64::max);
        let beyond = |c: (f64, f64), of: f64| {
            let least = (c.0 - p.0).hypot(c.1 - p.1) - span - of;
            if least > 0.0 { least } else { rects.iter().map(|r| obb_disc_gap_m(r, [c.0, c.1], 0.0)).fold(f64::INFINITY, f64::min) - of }
        };
        // A square base comes as its half width: its corners reach farther, as in the deployment.
        self.occupied.iter().all(|o| beyond(o.pos, o.radius * SQRT_2 + BLOCK_KEEP_OFF_M) >= 0.0)
            && (policy.min_from_marker_m <= 0.0 || self.objectives.iter().all(|&m| beyond(m, policy.min_from_marker_m) >= 0.0))
            && (!ringed || self.enemies.iter().all(|e| beyond(e.pos, policy.own_ring_m.max(e.min_dist_m) + e.pad_m * SQRT_2) > 0.0))
            && !rects.iter().any(|r| self.closed(r, policy.flying))
    }

    /// Whether the ground is closed to this base: read at its corners and between them, as close as everywhere in the deployment.
    fn closed(&self, base: &Obb, flying: bool) -> bool {
        let along = |h: f64| {
            let n = (h / TERRAIN_SAMPLE_STEP_M).ceil().max(1.0);
            (-n as i32..=n as i32).map(move |i| h * f64::from(i) / n)
        };
        let points: Vec<(f64, f64)> = along(base.he[0]).flat_map(|x| along(base.he[1]).map(move |z| turned(base.yaw, [x, z]))).collect();
        let ring: Vec<[f32; 2]> = points.iter().map(|o| [o.0 as f32, o.1 as f32]).collect();
        let at = (base.c[0], base.c[1]);
        spot_blocked(self.board, at, flying, 0.0, &points, 0.0) || straddles_tiers(self.board, at, &ring)
    }
}
