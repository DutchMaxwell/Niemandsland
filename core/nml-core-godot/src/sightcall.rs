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
use nml_core::mv::step::{table_range_radii, table_trim_path, table_world_ledges};
use nml_core::sight::{self, Blocker, Cyl, SightAsk, SnapModel, Zone};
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

impl NmlSight {
    /// The board under the sight zones, for a question about the ground.
    pub(crate) fn terrain(&self) -> &Terrain {
        &self.terrain
    }
}

fn shape_of(w_mm: f64, d_mm: f64) -> BaseShape {
    if w_mm > 0.0 && d_mm > 0.0 && w_mm != d_mm {
        BaseShape::Oval { w_mm, d_mm, yaw: 0.0 }
    } else {
        BaseShape::Round
    }
}

/// A position snapshot's 8-number model rows `[x, y, z, r, base_w_mm, base_d_mm, yaw, member]` (a short tail is dropped).
fn snap_of(rows: &[f64]) -> Vec<SnapModel> {
    rows.as_chunks::<8>().0.iter().map(|m| SnapModel {
        p: [m[0], m[1], m[2]],
        r: m[3],
        w_mm: m[4],
        d_mm: m[5],
        yaw: m[6] as f32,
        member: m[7].max(0.0) as usize,
    }).collect()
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

    /// Who Can Shoot over a POSITION SNAPSHOT (`sight::sighted_in_snapshot`, `main._solo_sighted_count`'s rule): how many
    /// of the shooter's own models have both range and sight to the target chain, on this board with these blockers
    /// minus the `exclude` units. `shooter` / `target` are the two chains' models as 8-number rows `[x, y, z, r,
    /// base_w_mm, base_d_mm, yaw, member]` (member 0 = the unit, k = its k-th joined hero); `reach_in` is the weapon's
    /// reach before the base-edge slack. Answers `[count, sx, sy, sz, tx, ty, tz, ...]`: the count, then every counted
    /// model's sight pair (a tracer's segment).
    #[allow(clippy::too_many_arguments)]
    #[func]
    fn sighted(&self, shooter: PackedFloat64Array, target: PackedFloat64Array, reach_in: f64, waive_los: bool,
            own_models_only: bool, first_hit: bool, to_aircraft: bool, exclude: PackedInt64Array,
            rules_epoch: i64) -> PackedFloat64Array {
        let ask = SightAsk { reach_in, waive_los, own_models_only, first_hit, to_aircraft,
            rules_epoch: u32::try_from(rules_epoch).unwrap_or(0) };
        let skip = self.excluded(&exclude);
        let mut pairs = Vec::new();
        let n = sight::sighted_in_snapshot(&snap_of(shooter.as_slice()), &snap_of(target.as_slice()), &ask, &self.zones,
            &self.blockers, |u| skip.contains(&u), Some(&mut pairs));
        let mut out = vec![n as f64];
        out.extend(pairs.iter().flat_map(|[s, t]| s.iter().chain(t).copied()));
        PackedFloat64Array::from(&out[..])
    }

    /// One reachable pair, or infinity. Unlike a tracer this asks every supplied source member.
    #[func]
    fn range_pair_in(&self, from: PackedFloat64Array, to: PackedFloat64Array, reach_in: f64,
        needs_sight: bool, to_aircraft: bool, epoch: i64) -> f64 {
        let ask = SightAsk { reach_in, waive_los: !needs_sight, to_aircraft,
            rules_epoch: u32::try_from(epoch).unwrap_or(0), ..Default::default() };
        sight::range_pair_in(&snap_of(from.as_slice()), &snap_of(to.as_slice()), &ask, &self.zones, &self.blockers)
    }

    /// Terrain sight between unit centres, with the living counts of both chains.
    #[func]
    fn unit_terrain_los(&self, from: PackedFloat64Array, to: PackedFloat64Array, from_alive: i64,
        to_alive: i64, to_aircraft: bool) -> bool {
        let (Some(a), Some(b)) = (cyl_of(&from), cyl_of(&to)) else { return false };
        sight::unit_terrain_los(&a, &b, from_alive, to_alive, to_aircraft, &self.zones)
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

    #[func]
    fn world_ledges(&self, flying: bool) -> VarArray {
        table_world_ledges(&self.terrain, flying, self.epoch).into_iter().map(|l| {
            let mut d = VarDictionary::new();
            d.set("a", Vector2::new(l.a[0], l.a[1])); d.set("b", Vector2::new(l.b[0], l.b[1])); d.set("dy_in", l.dy_in);
            d.to_variant()
        }).collect()
    }

    #[func]
    fn path_climb_cost(&self, points: PackedVector2Array, flying: bool, skirmish: bool) -> VarDictionary {
        self.trim_path_priced(points, f64::INFINITY, flying, skirmish, false)
    }

    #[func]
    fn trim_path_priced(&self, points: PackedVector2Array, max_len_m: f64, flying: bool, skirmish: bool, strict: bool) -> VarDictionary {
        let pts: Vec<[f32; 2]> = points.as_slice().iter().map(|p| [p.x, p.y]).collect();
        let t = table_trim_path(&self.terrain, &pts, max_len_m, flying, skirmish, strict, self.epoch);
        let out: Vec<Vector2> = t.points.iter().map(|p| Vector2::new(p[0], p[1])).collect();
        let mut d = VarDictionary::new();
        d.set("points", &PackedVector2Array::from(out.as_slice())); d.set("capped", t.capped);
        d.set("flat_in", t.walk.flat_in); d.set("climb_in", t.walk.climb_in); d.set("total_in", t.walk.total_in); d.set("max_step_in", t.walk.max_step_in); d.set("blocked_reason", t.walk.blocked_reason.as_str());
        d
    }

    #[func]
    fn range_radii(&self, origin: Vector2, max_len_m: f64, segments: i64, flying: bool, skirmish: bool) -> PackedFloat64Array {
        PackedFloat64Array::from(table_range_radii(&self.terrain, [origin.x, origin.y], max_len_m, usize::try_from(segments).unwrap_or(0), flying, skirmish, self.epoch).as_slice())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exact_regiment_limit_reaches_both_ways() {
        let row = |z| snap_of(&[0., 0., z, 0.0125, -25., 25., 0., 0.]);
        let a = row(-1.6307831529616124e-8);
        let b = row(0.6345999836921692);
        let ask = SightAsk { reach_in: 24., waive_los: true, rules_epoch: 273, ..Default::default() };
        let mut both = row(0.7);
        both.extend(row(0.1));
        let sorted = SightAsk { reach_in: f64::INFINITY, ..ask };
        assert!(sight::range_pair_in(&a, &both, &sorted, &[], &[]) < 3.0);
        for (from, to) in [(&a, &b), (&b, &a)] {
            assert_eq!(sight::sighted_in_snapshot(from, to, &ask, &[], &[], |_| false, None), 1);
            assert_eq!(sight::range_pair_in(from, to, &ask, &[], &[]), 24.0);
            let short = SightAsk { reach_in: 23.999, ..ask };
            assert!(sight::range_pair_in(from, to, &short, &[], &[]).is_infinite());
        }
    }

    #[test]
    fn regiment_row_sight_keeps_the_reachable_pair() {
        let row = |x| [x, 0., 0., 0.0125, -25., 25., std::f64::consts::FRAC_PI_4, 0.];
        let x = 23.999 * nml_core::IN2M + 0.025 * 2f64.sqrt();
        let shooter = snap_of(&row(0.));
        let target = snap_of(&[row(x + 0.001), row(x)].concat());
        for rules_epoch in [272, 273] {
            let ask = sight::SightAsk { reach_in: 24., waive_los: true, rules_epoch, ..Default::default() };
            let mut pairs = Vec::new();
            let n = sight::sighted_in_snapshot(&shooter, &target, &ask, &[], &[], |_| false, Some(&mut pairs));
            assert_eq!(n, i64::from(rules_epoch == 273));
            if n == 1 { assert_eq!(pairs, [[shooter[0].p, target[1].p]]); }
        }
    }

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

    /// A snapshot row is one model of a chain: its eighth number says which unit of the chain; a short tail is no model.
    #[test]
    fn snapshot_rows_marshal_one_model_per_eight_numbers() {
        let rows = [1.0, 0.5, 2.0, 0.016, 0.0, 0.0, 0.25, 0.0, 3.0, 0.0, 4.0, 0.07, 92.0, 120.0, 0.0, 2.0, 9.0];
        let m = snap_of(&rows);
        assert_eq!(m.len(), 2);
        assert_eq!((m[0].p, m[0].r, m[0].yaw, m[0].member), ([1.0, 0.5, 2.0], 0.016, 0.25, 0));
        assert_eq!((m[1].w_mm, m[1].d_mm, m[1].member), (92.0, 120.0, 2));
    }
}
