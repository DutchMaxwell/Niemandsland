//! `NmlSight`: the core's line of sight for the live table. One object per query batch holds the board's sight zones
//! (`sight::zones_of_with_at` over the same terrain line the game header carries, free shelf pieces included, as the
//! table's step path reads it) and the other models as blocker cylinders, so a per-model-pair Callable does not re-marshal
//! the board. Every model shape (radius, height) comes off the core's own height table; the caller hands in positions,
//! circumscribing radii and base axes only.
//!
//! Cylinder rows are `[x, y, z, r, h]` in metres (`y` = where it stands, `h` = its height); blocker rows are
//! `[x, y, z, r, base_w_mm, base_d_mm]` per model (axes 0 = a round base). Unit keys are the game's instance ids.
use std::rc::Rc;

use crate::plain;
use godot::prelude::*;
use nml_core::geom::BaseShape;
use nml_core::sight::{self, Blocker, Cyl, Zone};
use nml_core::terrain::Terrain;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct NmlSight {
    terrain: Rc<Terrain>,
    zones: Rc<Vec<Zone>>,
    epoch: u32,
    blockers: Vec<Blocker>,
    /// `blockers[i].unit` indexes this list of unit keys.
    keys: Vec<i64>,
}

fn shape_of(w_mm: f64, d_mm: f64) -> BaseShape {
    if w_mm > 0.0 && d_mm > 0.0 && w_mm != d_mm {
        BaseShape::Oval { w_mm, d_mm, yaw: 0.0 }
    } else {
        BaseShape::Round
    }
}

fn cyl_of(row: &PackedFloat64Array) -> Option<Cyl> {
    cyl_of_slice(row.as_slice())
}

fn cyl_of_slice(v: &[f64]) -> Option<Cyl> {
    (v.len() >= 5).then(|| Cyl { c: [v[0], v[2]], r: v[3], y0: v[1], y1: v[1] + v[4] })
}

impl NmlSight {
    pub fn over(terrain: Terrain, rules_epoch: u32) -> Gd<NmlSight> {
        let zones = Rc::new(sight::zones_of_with_at(&terrain, true, rules_epoch));
        Gd::from_object(NmlSight { terrain: Rc::new(terrain), zones, epoch: rules_epoch, blockers: Vec::new(), keys: Vec::new() })
    }

    fn excluded(&self, exclude: &PackedInt64Array) -> Vec<usize> {
        exclude.as_slice().iter().filter_map(|k| self.keys.iter().position(|x| x == k)).collect()
    }

    fn shaped_height(&self, radius_m: f64, w_mm: f64, d_mm: f64) -> f64 {
        sight::model_height_shaped_m(shape_of(w_mm, d_mm), radius_m, self.epoch)
    }
}

#[godot_api]
impl NmlSight {
    /// The sight of the board in `terrain` (`AiActRecorder._terrain_line`, the header's `"terrain"` section) as the game
    /// at `rules_epoch` reads it.
    #[func]
    fn from_terrain(terrain: VarDictionary, rules_epoch: i64) -> Gd<NmlSight> {
        NmlSight::over(Terrain::build(&plain::terrain_of(&terrain)), u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// `from_terrain` on an instance (GDScript reaches the class through `ClassDB.instantiate`, not its statics):
    /// this object now reads the board in `terrain` at `rules_epoch`, with no blockers.
    #[func]
    fn load_terrain(&mut self, terrain: VarDictionary, rules_epoch: i64) {
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        let t = Terrain::build(&plain::terrain_of(&terrain));
        self.zones = Rc::new(sight::zones_of_with_at(&t, true, epoch));
        self.terrain = Rc::new(t);
        self.epoch = epoch;
        self.blockers.clear();
        self.keys.clear();
    }

    /// A new view of the SAME board (shared, not rebuilt) with these blockers (`set_blockers`), so one query batch's
    /// blockers never leak into another's. null when the lists disagree in length.
    #[func]
    fn with_blockers(&self, rows: PackedFloat64Array, keys: PackedInt64Array, aircraft: PackedByteArray) -> Option<Gd<NmlSight>> {
        let mut out = NmlSight {
            terrain: Rc::clone(&self.terrain),
            zones: Rc::clone(&self.zones),
            epoch: self.epoch,
            blockers: Vec::new(),
            keys: Vec::new(),
        };
        out.set_blockers(rows, keys, aircraft).then(|| Gd::from_object(out))
    }

    /// The model height at `rules_epoch` whatever board this object reads: for heights where no board matters (effects,
    /// a model's eye).
    #[func]
    fn shaped_height_m(&self, radius_m: f64, base_w_mm: f64, base_d_mm: f64, rules_epoch: i64) -> f64 {
        sight::model_height_shaped_m(shape_of(base_w_mm, base_d_mm), radius_m, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// One model's height in metres off its circumscribing radius and base axes (`sight::model_height_shaped_m`).
    #[func]
    fn model_height_m(&self, radius_m: f64, base_w_mm: f64, base_d_mm: f64) -> f64 {
        self.shaped_height(radius_m, base_w_mm, base_d_mm)
    }

    /// A unit's sight cylinder size `[r, h]` from its models' blocker rows: the LARGEST radius and the TALLEST height,
    /// floored at a 32 mm infantry model (`sight::unit_radius_m` / `unit_height_m`).
    #[func]
    fn unit_shape(&self, rows: PackedFloat64Array) -> PackedFloat64Array {
        let (mut r, mut h) = (0.0f64, sight::model_height_m(0.016));
        for m in rows.as_slice().as_chunks::<6>().0 {
            r = r.max(m[3]);
            h = h.max(self.shaped_height(m[3], m[4], m[5]));
        }
        PackedFloat64Array::from(&[r, h][..])
    }

    /// The other models on the table as blockers: one 6-number row per model, its unit key and its Aircraft flag (an
    /// Aircraft base is transparent). false (and no blockers) when the three lists disagree in length.
    #[func]
    fn set_blockers(&mut self, rows: PackedFloat64Array, keys: PackedInt64Array, aircraft: PackedByteArray) -> bool {
        self.blockers.clear();
        self.keys.clear();
        let n = rows.len() / 6;
        if !rows.len().is_multiple_of(6) || keys.len() != n || aircraft.len() != n {
            return false;
        }
        for (i, m) in rows.as_slice().as_chunks::<6>().0.iter().enumerate() {
            let key = keys.as_slice()[i];
            let unit = match self.keys.iter().position(|k| *k == key) {
                Some(u) => u,
                None => {
                    self.keys.push(key);
                    self.keys.len() - 1
                }
            };
            let cyl = Cyl { c: [m[0], m[2]], r: m[3], y0: m[1], y1: m[1] + self.shaped_height(m[3], m[4], m[5]) };
            self.blockers.push(Blocker { cyl, unit, aircraft: aircraft.as_slice()[i] != 0 });
        }
        true
    }

    /// Can `from` see `to` (`sight::has_los`): terrain zones and every blocker except the `exclude` units. A malformed
    /// cylinder row answers false.
    #[func]
    fn has_los(&self, from: PackedFloat64Array, to: PackedFloat64Array, to_aircraft: bool, exclude: PackedInt64Array) -> bool {
        let (Some(a), Some(b)) = (cyl_of(&from), cyl_of(&to)) else { return false };
        let skip = self.excluded(&exclude);
        sight::has_los_skipping(&a, &b, to_aircraft, &self.zones, &self.blockers, |u| skip.contains(&u))
    }

    /// Can `from` see `to` over the terrain alone, no model blocking.
    #[func]
    fn terrain_los(&self, from: PackedFloat64Array, to: PackedFloat64Array, to_aircraft: bool) -> bool {
        let (Some(a), Some(b)) = (cyl_of(&from), cyl_of(&to)) else { return false };
        sight::has_los(&a, &b, to_aircraft, &self.zones, &[])
    }

    /// The unit key of the first model standing in the eye-to-eye line (`sight::first_blocking_unit`), 0 when clear.
    #[func]
    fn first_blocker(&self, from: PackedFloat64Array, to: PackedFloat64Array, exclude: PackedInt64Array) -> i64 {
        let (Some(a), Some(b)) = (cyl_of(&from), cyl_of(&to)) else { return 0 };
        let skip = self.excluded(&exclude);
        sight::first_blocking_unit(a.eye(), b.eye(), &self.blockers, |u| skip.contains(&u)).map_or(0, |u| self.keys[u])
    }

    /// The height (metres) a model standing at the flat world point `p` stands at (`sight::surface_y_m`).
    #[func]
    fn surface_y(&self, p: Vector2) -> f64 {
        sight::surface_y_m(&self.terrain, [f64::from(p.x), f64::from(p.y)], self.epoch)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The binding's two own pieces: an oval only when both axes are given and differ, and a short row is no cylinder.
    #[test]
    fn shapes_and_rows_marshal_as_the_core_reads_them() {
        assert!(matches!(shape_of(0.0, 0.0), BaseShape::Round));
        assert!(matches!(shape_of(32.0, 32.0), BaseShape::Round));
        assert!(matches!(shape_of(75.0, 42.0), BaseShape::Oval { .. }));
        let c = cyl_of_slice(&[1.0, 0.5, 2.0, 0.016, 0.03]).unwrap();
        assert_eq!((c.c, c.r, c.y0, c.y1), ([1.0, 2.0], 0.016, 0.5, 0.53));
        assert!(cyl_of_slice(&[1.0, 2.0]).is_none());
    }
}
