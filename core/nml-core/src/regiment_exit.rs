//! GF Core Rules v3.6.1 p. 2, Transport: a unit leaves by any move action and stays fully within 6" of the transport.
//! An AoF: Regiments unit leaves as the ranked block it is, so one spot and one facing place all of its bases.

use crate::deployment::{impossible_rest, JudgedBase};
use crate::terrain::Terrain;

/// Transport (same page): every model stays fully within this of the transport's edge, in inches.
pub const EXIT_IN: f64 = 6.0;
/// The search's steps: away from the transport in metres, around it in degrees.
const STEP_M: f64 = 0.25 * crate::IN2M;
const TURN_DEG: i32 = 15;

/// What a leaving block is judged against: the transport's centre (world XZ, metres) and base radius, the block's seats
/// in the tray's frame (x right, z front) with each base's half width and depth, and every other base on the table.
pub struct Exit<'a> {
    pub from: (f64, f64),
    pub from_r: f64,
    pub slots: &'a [[f64; 2]],
    pub half: &'a [[f64; 2]],
    pub others: &'a [JudgedBase],
}

impl Exit<'_> {
    /// Whether the block may stand with its tray at `at`, turned by `yaw` (the table's tray yaw, radians): every corner
    /// within 6" of the transport's edge, and no base off the table, on a wall or container, or on another base.
    pub fn fits(&self, at: (f64, f64), yaw: f64, board: &Terrain) -> bool {
        let (s, c) = yaw.sin_cos();
        let turned = |x: f64, z: f64| (x * c + z * s, -x * s + z * c);
        let limit = self.from_r + EXIT_IN * crate::IN2M + 1e-6;
        let mut bases = Vec::with_capacity(self.slots.len() + self.others.len());
        for (slot, &[hx, hz]) in self.slots.iter().zip(self.half) {
            let off = turned(slot[0], slot[1]);
            let pos = (at.0 + off.0, at.1 + off.1);
            let far = [(hx, hz), (hx, -hz), (-hx, hz), (-hx, -hz)].iter().any(|&(x, z)| {
                let k = turned(x, z);
                (pos.0 + k.0 - self.from.0).hypot(pos.1 + k.1 - self.from.1) > limit
            });
            if far {
                return false;
            }
            bases.push(JudgedBase { pos, radius: hx.max(hz), oval: false, semi_x: hx, semi_z: hz, yaw: yaw as f32, square: true });
        }
        let n = bases.len();
        if n == 0 || n != self.slots.len() {
            return false;
        }
        bases.extend_from_slice(self.others);
        let block: Vec<i64> = (0..bases.len()).map(|i| if i < n { 0 } else { -1 }).collect();
        impossible_rest(&bases, &block, board).iter().all(|&(i, _)| i >= n)
    }

    /// The first tray spot the block fits with its front at `yaw`: the nearest ring around the transport that has one,
    /// searched from the facing outwards to both sides.
    pub fn first_spot(&self, yaw: f64, board: &Terrain) -> Option<(f64, f64)> {
        let far = self.from_r + EXIT_IN * crate::IN2M;
        let mut dist = self.from_r;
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
        None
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

    fn exit<'a>(slots: &'a [[f64; 2]], half: &'a [[f64; 2]], others: &'a [JudgedBase]) -> Exit<'a> {
        Exit { from: (0.0, 0.0), from_r: 0.04, slots, half, others }
    }

    #[test]
    fn a_block_leaves_whole_within_six_inches() {
        let (slots, half) = block();
        let (exit, board) = (exit(&slots, &half, &[]), Terrain::absent());
        let at = exit.first_spot(0.0, &board).unwrap();
        assert!(at.0.abs() < 1e-9 && at.1 > 0.0, "the first spot lies toward the facing: {at:?}");
        // The far corners sit 0.0625 m to the side and 0.025 m ahead of the tray's centre.
        let edge = 0.04 + EXIT_IN * IN2M;
        let last = (edge * edge - 0.0625_f64.powi(2)).sqrt() - 0.025;
        assert!(exit.fits((0.0, last - 0.001), 0.0, &board), "every corner inside");
        assert!(!exit.fits((0.0, last + 0.001), 0.0, &board), "one corner past 6 inches");
    }

    #[test]
    fn another_base_and_walls_refuse_a_spot() {
        let (slots, half) = block();
        let open = Terrain::absent();
        let first = exit(&slots, &half, &[]).first_spot(0.0, &open).unwrap();
        let stone = [JudgedBase { pos: first, radius: 0.016, oval: false, semi_x: 0.016, semi_z: 0.016, yaw: 0.0, square: false }];
        let crowded = exit(&slots, &half, &stone);
        assert!(!crowded.fits(first, 0.0, &open));
        let other = crowded.first_spot(0.0, &open).unwrap();
        assert!(crowded.fits(other, 0.0, &open) && other != first);
        let mut walled = Terrain::absent();
        let walls: Vec<[[f64; 2]; 2]> = (-8..=8).flat_map(|k| {
            let c = f64::from(k) * IN2M;
            [[[c, -0.3], [c, 0.3]], [[-0.3, c], [0.3, c]]]
        }).collect();
        walled.set_walls_world_m(&walls);
        assert_eq!(exit(&slots, &half, &[]).first_spot(0.0, &walled), None);
    }
}
