//! An AoF: Regiments block's facing and its four arcs.
//!
//! AoF: Regiments Advanced Rules v3.6.1, Unit Facing (and the p.5 diagram): every unit has a clear front, flank and
//! rear; "each of their front, flank and rear arcs extend at a 45° angle, forming four 90° quadrants". The diagram draws
//! the 45° lines from the block's CORNERS, not from its centre: the front arc is bounded by the front edge and the two
//! rays leaving the front corners at 45°, the rear arc likewise from the rear corners, and the flanks lie between.
//!
//! Conventions (one place, so the table and the core cannot mirror each other):
//! - Positions are the board's world coordinates in METRES, `[x, y, z]` like `State::positions`; `y` is ignored.
//! - `facing_rad` is Godot's `rotation.y` of the tray: the front is the tray's local +Z, so a block at yaw 0 faces
//!   world +Z, and its own RIGHT is local -X (world -X at yaw 0).
//! - A point exactly on a corner ray belongs to the FRONT when it is a front ray and to the FLANK when it is a rear ray
//!   (front, then flank, then rear).
//!
//! Nothing reads this module yet: the state fields and the callers come with the plan's later steps.

/// One of the four 90° quadrants around a block, named from the block's own point of view.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Arc {
    Front,
    FlankLeft,
    FlankRight,
    Rear,
}

/// A regiment block on the table: the tray's centre and yaw, its models per rank, and its half width (along its own
/// left-right axis) and half depth (along its own front-back axis), all in metres.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Block {
    pub centre: [f64; 3],
    pub facing_rad: f64,
    pub frontage: u8,
    pub half_extents: [f64; 2],
}

/// Floating-point slack (metres) for "exactly on a corner ray".
const ON_RAY_EPS_M: f64 = 1e-9;

impl Block {
    /// `p` in the block's own frame: `[x, z]` with +z its front and +x its LEFT (local +X), metres from the centre.
    pub fn to_local(&self, p: [f64; 3]) -> [f64; 2] {
        let (dx, dz) = (p[0] - self.centre[0], p[2] - self.centre[2]);
        let (s, c) = self.facing_rad.sin_cos();
        // Godot's rotation about +Y: local +X = (cos, -sin), local +Z = (sin, cos) in world (x, z).
        [dx * c - dz * s, dx * s + dz * c]
    }
}

/// The arc of `block` that the point `p` lies in, by the corner rays. `p` is a world position in metres.
pub fn arc_of(block: &Block, p: [f64; 3]) -> Arc {
    let [lx, lz] = block.to_local(p);
    let [hx, hz] = block.half_extents;
    let side = lx.abs() - hx; // how far past the block's side edge, sideways
    if lz - hz >= side - ON_RAY_EPS_M {
        return Arc::Front;
    }
    if -lz - hz > side + ON_RAY_EPS_M {
        return Arc::Rear;
    }
    if lx > 0.0 {
        Arc::FlankLeft
    } else {
        Arc::FlankRight
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::IN2M;

    const BASE_M: f64 = 0.025; // a 25 mm square base

    /// A `files` x `ranks` block of 25 mm bases centred on `centre` (metres) at yaw `facing_rad`.
    fn block(files: u8, ranks: u8, centre: [f64; 3], facing_rad: f64) -> Block {
        Block { centre, facing_rad, frontage: files,
            half_extents: [f64::from(files) * BASE_M / 2.0, f64::from(ranks) * BASE_M / 2.0] }
    }

    /// The point `(lx, lz)` metres in the block's own frame (+x its left, +z its front), in world coordinates.
    fn at(b: &Block, lx: f64, lz: f64) -> [f64; 3] {
        let (s, c) = b.facing_rad.sin_cos();
        [b.centre[0] + lx * c + lz * s, 0.0, b.centre[2] - lx * s + lz * c]
    }

    /// The centre-apex reading both planners had (45° rays out of the block's CENTRE), kept to show the corner rays
    /// are not it.
    fn centre_apex_arc(b: &Block, p: [f64; 3]) -> Arc {
        let [lx, lz] = b.to_local(p);
        if lz >= lx.abs() {
            Arc::Front
        } else if -lz > lx.abs() {
            Arc::Rear
        } else if lx > 0.0 {
            Arc::FlankLeft
        } else {
            Arc::FlankRight
        }
    }

    /// The twelve boundary points on a 5x2 and a 1x1 block (yaw 0, front = world +Z, own right = world -X), and the
    /// same 5x2 block turned to face world +X, where its own right is world +Z.
    fn cases() -> Vec<(&'static str, Block, [f64; 3], Arc)> {
        let wide = block(5, 2, [0.3, 0.0, 0.4], 0.0);
        let one = block(1, 1, [-0.2, 0.0, 0.1], 0.0);
        let turned = block(5, 2, [0.0, 0.0, 0.0], std::f64::consts::FRAC_PI_2);
        let [hx, hz] = wide.half_extents;
        let [ox, oz] = one.half_extents;
        let inch = IN2M;
        let eps = 1e-4; // 0.1 mm past a ray
        vec![
            ("straight ahead of an end file", wide, at(&wide, 2.0 * BASE_M, hz + 0.25 * inch), Arc::Front),
            ("on the front-left corner ray", wide, at(&wide, hx + inch, hz + inch), Arc::Front),
            ("just past the front-left ray", wide, at(&wide, hx + inch + eps, hz + inch), Arc::FlankLeft),
            ("on the front-right corner ray", wide, at(&wide, -(hx + inch), hz + inch), Arc::Front),
            ("just past the front-right ray", wide, at(&wide, -(hx + inch + eps), hz + inch), Arc::FlankRight),
            ("abeam on the left", wide, at(&wide, hx + 3.0 * inch, 0.0), Arc::FlankLeft),
            ("on the rear-left corner ray", wide, at(&wide, hx + inch, -(hz + inch)), Arc::FlankLeft),
            ("just inside the rear-left ray", wide, at(&wide, hx + inch - eps, -(hz + inch)), Arc::Rear),
            ("behind an end file", wide, at(&wide, -2.0 * BASE_M, -(hz + 0.25 * inch)), Arc::Rear),
            ("on the 1x1 front-right ray", one, at(&one, -(ox + inch), oz + inch), Arc::Front),
            ("on the 1x1 rear-right ray", one, at(&one, -(ox + inch), -(oz + inch)), Arc::FlankRight),
            ("world +Z of a block facing world +X is its right", turned, [0.0, 0.0, 3.0 * inch], Arc::FlankRight),
        ]
    }

    #[test]
    fn the_twelve_boundary_points_fall_in_their_corner_ray_arcs() {
        for (name, b, p, want) in cases() {
            assert_eq!(arc_of(&b, p), want, "{name}: local {:?}", b.to_local(p));
        }
    }

    /// The reason for the corner rays: from the centre, the point straight ahead of a 5x2 block's end file lies at
    /// about 58°, past the 45° line, so a centre apex calls it a flank. The book's diagram calls it the front.
    #[test]
    fn a_centre_apex_would_call_the_end_files_front_a_flank() {
        let (name, b, p, want) = cases()[0];
        assert_eq!(want, Arc::Front, "{name}");
        assert_eq!(centre_apex_arc(&b, p), Arc::FlankLeft, "{name}");
    }

    #[test]
    fn to_local_turns_with_godots_rotation_y() {
        let b = block(5, 2, [0.0, 0.0, 0.0], std::f64::consts::FRAC_PI_2);
        let [lx, lz] = b.to_local([1.0, 0.0, 0.0]);
        assert!(lx.abs() < 1e-12 && (lz - 1.0).abs() < 1e-12, "world +X is the front of a block at yaw 90°: {lx} {lz}");
        let [lx, lz] = b.to_local(at(&b, 0.3, -0.2));
        assert!((lx - 0.3).abs() < 1e-12 && (lz + 0.2).abs() < 1e-12);
    }
}
