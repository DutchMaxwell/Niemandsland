//! GF Core Rules v3.6.1 p. 2, Transport: a unit leaves by any move action and stays fully within 6" of the transport.
//! An AoF: Regiments unit leaves as the ranked block it is, so one spot and one facing place all of its bases.

use crate::deployment::{cannot_stand, JudgedBase};
use crate::regiment::obb_disc_gap_m;
use crate::terrain::{Obb, Terrain};

/// Transport (same page): every model stays fully within this of the transport's edge, in inches.
pub const EXIT_IN: f64 = 6.0;
/// The search's steps: away from the transport in metres, around it in degrees, and the fine grid's mesh.
const STEP_M: f64 = 0.25 * crate::IN2M;
const TURN_DEG: i32 = 15;
const GRID_M: f64 = 0.1 * crate::IN2M;

/// What a leaving block is judged against: the transport's base as it stands (centre, half extents and yaw, world XZ
/// metres), the block's seats in the tray's own frame (+z its front, +x its local +X) with each base's half width and
/// depth, and every other base on the table, the transport among them.
pub struct Exit<'a> {
    pub from: (f64, f64),
    pub from_half: [f64; 2],
    pub from_yaw: f64,
    pub slots: &'a [[f64; 2]],
    pub half: &'a [[f64; 2]],
    pub others: &'a [JudgedBase],
}

impl Exit<'_> {
    /// Whether the block may stand with its tray at `at`, turned by `yaw` (the table's tray yaw, radians): every corner
    /// within 6" of the transport's edge, and no base off the table, on a wall, in a building or container, or on
    /// another base.
    pub fn fits(&self, at: (f64, f64), yaw: f64, board: &Terrain) -> bool {
        let (s, c) = yaw.sin_cos();
        let turned = |x: f64, z: f64| (x * c + z * s, -x * s + z * c);
        let limit = EXIT_IN * crate::IN2M + 1e-6;
        let rect = |c: [f64; 2], he: [f64; 2], yaw: f64| Obb { c, he, yaw, kind: crate::terrain::NONE, slabs: Vec::new() };
        let carrier = rect([self.from.0, self.from.1], self.from_half, self.from_yaw);
        let mut rects = Vec::with_capacity(self.slots.len());
        let mut bases = Vec::with_capacity(self.slots.len() + self.others.len());
        for (slot, &[hx, hz]) in self.slots.iter().zip(self.half) {
            let off = turned(slot[0], slot[1]);
            let pos = (at.0 + off.0, at.1 + off.1);
            let far = [(hx, hz), (hx, -hz), (-hx, hz), (-hx, -hz)].iter().any(|&(x, z)| {
                let k = turned(x, z);
                obb_disc_gap_m(&carrier, [pos.0 + k.0, pos.1 + k.1], 0.0) > limit
            });
            if far {
                return false;
            }
            rects.push(rect([pos.0, pos.1], [hx, hz], yaw));
            bases.push(JudgedBase { pos, radius: hx.max(hz), oval: false, semi_x: hx, semi_z: hz, yaw: yaw as f32, square: true });
        }
        let n = bases.len();
        if n == 0 || n != self.slots.len() {
            return false;
        }
        // Only a base the block can reach can stand in its way.
        let span = self.slots.iter().zip(self.half).map(|(s, h)| s[0].hypot(s[1]) + h[0].hypot(h[1])).fold(0.0, f64::max);
        bases.extend(self.others.iter().filter(|o| {
            (o.pos.0 - at.0).hypot(o.pos.1 - at.1) <= span + o.radius.max(o.semi_x.hypot(o.semi_z))
        }).copied());
        let block: Vec<i64> = (0..bases.len()).map(|i| if i < n { 0 } else { -1 }).collect();
        // The block's ordinary ground check reads a building's inside too, which `impossible_rest` does not.
        !cannot_stand(&bases, n, &block, board)
            && crate::regiment_terrain::may_sweep(board, &rects, false, false, crate::acts::CURRENT_RULES_EPOCH)
    }

    /// The first tray spot the block fits with its front at `yaw`: the nearest ring around the transport that has one,
    /// searched from the facing outwards to both sides. When no ring point does, every point of a 0.1" grid over the
    /// square around the reach, nearest first, so `None` means there is none on that grid.
    pub fn first_spot(&self, yaw: f64, board: &Terrain) -> Option<(f64, f64)> {
        let far = self.from_half[0].hypot(self.from_half[1]) + EXIT_IN * crate::IN2M;
        let mut dist = self.from_half[0].min(self.from_half[1]);
        while dist <= far {
            for k in 0..=180 / TURN_DEG {
                for side in if k == 0 { &[1.0][..] } else { &[1.0, -1.0][..] } {
                    let angle = yaw + side * f64::from(k * TURN_DEG).to_radians();
                    let at = (self.from.0 + angle.sin() * dist, self.from.1 + angle.cos() * dist);
                    if self.fits(at, yaw, board) {
                        return Some(at);
                    }
                }
            }
            dist += STEP_M;
        }
        let n = (far / GRID_M).ceil() as i32;
        let mut grid: Vec<(i32, i32)> = (-n..=n).flat_map(|i| (-n..=n).map(move |j| (i, j))).collect();
        grid.sort_by_key(|&(i, j)| (i * i + j * j, i, j));
        grid.into_iter().map(|(i, j)| (self.from.0 + f64::from(i) * GRID_M, self.from.1 + f64::from(j) * GRID_M))
            .find(|&at| self.fits(at, yaw, board))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::IN2M;

    /// Ten models on 25 mm squares in two ranks of five.
    fn block() -> (Vec<[f64; 2]>, Vec<[f64; 2]>) {
        let slots = (0..10).map(|i| [f64::from(i % 5 - 2) * 0.025, if i < 5 { 0.0125 } else { -0.0125 }]).collect();
        (slots, vec![[0.0125, 0.0125]; 10])
    }

    /// A transport on an 80 mm square at the origin.
    fn exit<'a>(slots: &'a [[f64; 2]], half: &'a [[f64; 2]], others: &'a [JudgedBase]) -> Exit<'a> {
        Exit { from: (0.0, 0.0), from_half: [0.04, 0.04], from_yaw: 0.0, slots, half, others }
    }

    fn square(pos: (f64, f64), semi: f64) -> JudgedBase {
        JudgedBase { pos, radius: semi, oval: false, semi_x: semi, semi_z: semi, yaw: 0.0, square: true }
    }

    /// The transport's own base among the others, turned as it stands.
    fn carrier(half: [f64; 2], yaw: f64) -> JudgedBase {
        JudgedBase { pos: (0.0, 0.0), radius: half[0].max(half[1]), oval: false, semi_x: half[0], semi_z: half[1], yaw: yaw as f32, square: true }
    }

    #[test]
    fn a_block_leaves_whole_within_six_inches() {
        let (slots, half) = block();
        let carrier = [square((0.0, 0.0), 0.04)];
        let (exit, board) = (exit(&slots, &half, &carrier), Terrain::absent());
        let at = exit.first_spot(0.0, &board).unwrap();
        assert!(at.0.abs() < 1e-9 && at.1 > 0.0, "the first spot lies toward the facing: {at:?}");
        // The far corners sit 0.0625 m to the side and 0.025 m ahead of the tray's centre; the near side of the reach
        // is the carrier's own front edge at 0.04.
        let last = 0.04 + ((EXIT_IN * IN2M).powi(2) - (0.0625_f64 - 0.04).powi(2)).sqrt() - 0.025;
        assert!(exit.fits((0.0, last - 0.001), 0.0, &board), "every corner inside");
        assert!(!exit.fits((0.0, last + 0.001), 0.0, &board), "one corner past 6 inches");
    }

    #[test]
    fn the_six_inches_run_from_the_transports_own_sides() {
        let (slots, half) = block();
        let board = Terrain::absent();
        let turn = std::f64::consts::FRAC_PI_2;
        let (upright, turned) = ([carrier([0.025, 0.05], 0.0)], [carrier([0.025, 0.05], turn)]);
        let mut exit = exit(&slots, &half, &upright);
        exit.from_half = [0.025, 0.05];
        assert!(!exit.fits((0.1375, 0.0), 0.0, &board), "175 mm from the narrow side");
        (exit.from_yaw, exit.others) = (turn, &turned);
        assert!(exit.fits((0.1375, 0.0), 0.0, &board), "the same spot with the carrier turned: 150 mm");
    }

    #[test]
    fn another_base_and_walls_refuse_a_spot() {
        let (slots, half) = block();
        let open = Terrain::absent();
        let carrier = [square((0.0, 0.0), 0.04)];
        let first = exit(&slots, &half, &carrier).first_spot(0.0, &open).unwrap();
        let stone = [carrier[0], square(first, 0.016)];
        let crowded = exit(&slots, &half, &stone);
        assert!(!crowded.fits(first, 0.0, &open));
        let other = crowded.first_spot(0.0, &open).unwrap();
        assert!(crowded.fits(other, 0.0, &open) && other != first);
        let mut walled = Terrain::absent();
        let walls: Vec<[[f64; 2]; 2]> = (-10..=10).flat_map(|k| {
            let c = f64::from(k) * IN2M;
            [[[c, -0.3], [c, 0.3]], [[-0.3, c], [0.3, c]]]
        }).collect();
        walled.set_walls_world_m(&walls);
        assert_eq!(exit(&slots, &half, &carrier).first_spot(0.0, &walled), None);
    }

    /// Three walls leave one lane a few millimetres wide, which no ring point meets.
    #[test]
    fn a_narrow_lane_is_found_on_the_grid() {
        let (slots, half) = block();
        let carrier = [square((0.0, 0.0), 0.04)];
        let exit = exit(&slots, &half, &carrier);
        let mut walled = Terrain::absent();
        walled.set_walls_world_m(&[-0.154, -0.0615, 0.0695].map(|x| [[x, -0.3], [x, 0.3]]));
        assert!(exit.fits((0.004, 0.07), 0.0, &walled), "the lane is there");
        let at = exit.first_spot(0.0, &walled).expect("and the search finds it");
        assert!(exit.fits(at, 0.0, &walled) && (at.0 - 0.004).abs() < 0.002, "{at:?}");
    }

    /// A turned transport reaches farther off its tips than a whole number of grid steps.
    #[test]
    fn the_grid_covers_the_whole_reach() {
        let (slots, half) = (vec![[0.0125, 0.0]], vec![[0.0125, 0.0125]]);
        let turn = std::f64::consts::FRAC_PI_4;
        let carried = [carrier([0.025, 0.025], turn)];
        let mut exit = exit(&slots, &half, &carried);
        (exit.from_half, exit.from_yaw) = ([0.025, 0.025], turn);
        let tray = (-73.0 * GRID_M, GRID_M);
        // Walls 25 mm apart leave no room but two pockets: one a millimetre wider than the base at `tray`, one that
        // the transport fills.
        let pockets = [([tray.0 + 0.0125, tray.1], 0.0145), ([0.0, 0.0], 0.038)];
        let line = |axis: usize, c: f64, a: f64, b: f64| if axis == 0 { [[c, a], [c, b]] } else { [[a, c], [b, c]] };
        let mut walls = Vec::new();
        for axis in 0..2 {
            for c in (-9..=9).map(|k| f64::from(k) * 0.025) {
                let mut open: Vec<(f64, f64)> = pockets.iter().filter(|p| (c - p.0[axis]).abs() < p.1)
                    .map(|p| (p.0[1 - axis] - p.1, p.0[1 - axis] + p.1)).collect();
                open.sort_by(|a, b| a.0.total_cmp(&b.0));
                let mut from = -0.23;
                for (lo, hi) in open.into_iter().chain([(0.23, 0.23)]) {
                    if lo > from {
                        walls.push(line(axis, c, from, lo));
                    }
                    from = from.max(hi);
                }
            }
            for (p, h) in pockets {
                walls.extend([-h, h].map(|d| line(axis, p[axis] + d, p[1 - axis] - h, p[1 - axis] + h)));
            }
        }
        let mut walled = Terrain::absent();
        walled.set_walls_world_m(&walls);
        assert!(exit.fits(tray, 0.0, &walled), "the pocket holds the block");
        assert!(exit.first_spot(0.0, &walled).is_some(), "and the search finds it");
    }

    /// A turned oblong base reaches where its turn takes it: a wall that clips one corner refuses the spot.
    #[test]
    fn a_turned_oblong_base_is_judged_where_it_stands() {
        let (slots, half) = (vec![[0.02, 0.01]], vec![[0.025, 0.0125]]);
        let carried = [carrier([0.04, 0.04], 0.0)];
        let exit = exit(&slots, &half, &carried);
        let wall = |z: f64| {
            let mut t = Terrain::absent();
            t.set_walls_world_m(&[[[0.015, z], [0.05, z]]]);
            t
        };
        // Turned 90 degrees at (0, 0.12) the base covers x -2.5..22.5 and z 75..125 mm.
        let turn = std::f64::consts::FRAC_PI_2;
        assert!(!exit.fits((0.0, 0.12), turn, &wall(0.08)));
        assert!(exit.fits((0.0, 0.12), turn, &wall(0.06)));
    }

    /// An intact building has no wall inside: the ground under the base says it.
    #[test]
    fn a_building_refuses_the_block_inside_it() {
        use crate::terrain::{CellParams, PlainTerrain, TierGrid};
        let (slots, half) = block();
        let carrier = [square((0.0, 0.0), 0.04)];
        let exit = exit(&slots, &half, &carrier);
        // Solid 3" cells from x -6" to 6" and z 0" to 9": every edge of the house lies outside the block's footprint.
        let board = |solid: Vec<u16>| Terrain::build(&PlainTerrain {
            tiers: Some(TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in: vec![0.0; 384], ladders: vec![], stairs: vec![] }),
            solid_cells: solid,
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_size_inches: 3.0, inches_to_meters: crate::gate::INCHES_TO_METERS, grid_rotation_degrees: 0.0 },
            ..Default::default()
        });
        let house = (8..11).flat_map(|z| (10..14).map(move |x| z * 24 + x)).collect();
        assert!(exit.fits((0.0, 0.1), 0.0, &board(vec![])), "open ground");
        assert!(!exit.fits((0.0, 0.1), 0.0, &board(house)));
    }
}
