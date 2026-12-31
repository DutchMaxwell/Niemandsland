//! The other units' bases beside one model's way: as circles, which of them the way comes too close to, and the way round them on this
//! table (`way_round`). All inches, f64, on the plan of the table. Pure: nothing here moves a model or says a line.
use super::close_route::{dist, v2, Disc, Ground, Seg, Toll, WALL_CLEAR_IN};
use super::geom2::seg_seg_distance;
use super::way_round::way_round;
use crate::geom::BaseShape;
use crate::state::State;
use crate::terrain::{self, Terrain};
use crate::IN2M;
use std::collections::BTreeSet;
use std::f64::consts::{FRAC_PI_2, PI};

type P = [f64; 2];

/// A wall the drawn way goes further into than this (inches) does not stop it, nor the way round.
const AT_WALL_IN: f64 = 0.1;

/// The base of model `k` of unit `v` as circles inside it: whoever crosses one of them crosses the base. Between two of the thirteen of an
/// oval a bend can stand 0.03" over the rim of a base of 170 x 105 mm, 0.01" over one of 60 x 35 mm.
pub fn circles(state: &State, v: usize, k: usize) -> Vec<Disc> {
    let (at, shape) = (state.positions[v][k], state.shape_at(v, k));
    let (sx, sz) = shape.semis(state.radii[v][k] / IN2M);
    let BaseShape::Oval { yaw, .. } = shape else { return vec![Disc { c: [at[0] / IN2M, at[2] / IN2M], r: sx }] };
    let (long, short, turn) = if sx > sz { (sx, sz, f64::from(yaw)) } else { (sz, sx, f64::from(yaw) - FRAC_PI_2) };
    let tip = (long * long - short * short) / long;
    (-6..=6).map(|n| (f64::from(n) * PI / 12.0).sin()).map(|f| Disc { c: [at[0] / IN2M + f * tip * turn.cos(), at[2] / IN2M - f * tip * turn.sin()],
        r: short * (1.0 - f * f * tip / long).sqrt() }).collect()
}

/// The units a way of a base of radius `r` comes too close to, the one met first in front.
pub fn met(way: &[P], r: f64, discs: &[(usize, Disc)]) -> Vec<usize> {
    let open = Ground { t: &Terrain::default(), flying: true, difficult_in: 0.0, whole_base: true, toll: Toll::Dangerous, wide_in: 0.0 };
    // The leg it touches the circle on, and how far along that leg.
    let first = |o: &Disc| way.windows(2).enumerate().find(|(_, l)| !open.leg_clear(l[0], l[1], 0.0, r, &[*o], &[])).map(|(k, l)| {
        let along = ((o.c[0] - l[0][0]) * (l[1][0] - l[0][0]) + (o.c[1] - l[0][1]) * (l[1][1] - l[0][1])) / dist(l[0], l[1]);
        (k, along - ((o.r + r).powi(2) - dist(l[0], o.c).powi(2) + along * along).max(0.0).sqrt())
    });
    let mut hit: Vec<(usize, f64, usize)> = discs.iter().filter_map(|(v, o)| first(o).map(|(k, along)| (k, along, *v))).collect();
    hit.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)));
    let mut seen = BTreeSet::new();
    hit.into_iter().map(|h| h.2).filter(|&v| seen.insert(v)).collect()
}

/// The way round `discs` in the place of `drawn`, `most` inches at the longest: over no ground and through no wall that one leaves out.
/// The ground is read with the radius `counted`, with which a Dangerous test and the Difficult cap are counted: the circle round an oval
/// base. `shut` closes what the shortest way may not pay for: 0 nothing, 1 the ruins, 2 also the ledges the drawn way does
/// not cross, 3 also Difficult ground (last: Strider pays nothing for it, and may stand in it). `None`: there is none.
pub fn round(t: &Terrain, drawn: &[P], r: f64, counted: f64, most: f64, discs: &[(usize, Disc)], shut: usize) -> Option<Vec<P>> {
    let world = |q: P| [(q[0] * IN2M) as f32, 0.0, (q[1] * IN2M) as f32];
    let touches = |class: fn(i32) -> bool| drawn.windows(2).any(|l| t.way_crosses(world(l[0]), world(l[1]), counted * IN2M, class));
    let toll = if touches(terrain::is_dangerous) { Toll::Dangerous } else if shut == 0 && touches(terrain::is_unstable) { Toll::Unstable } else { Toll::Free };
    let walls = t.walls_world_m().iter().copied().chain(t.solid_walls_world_m()).map(|w| w.map(|q| q.map(|v| f64::from(v) / IN2M)))
        .chain(t.tier_edges().iter().filter(|_| shut >= 2).map(|e| [e.a, e.b]));
    let off = |w: &Seg| drawn.windows(2).map(|l| seg_seg_distance(v2(l[0]), v2(l[1]), v2(w[0]), v2(w[1]))).fold(f64::INFINITY, f64::min);
    let (off, walls): (Vec<f64>, Vec<Seg>) = walls.map(|w| (off(&w), w)).filter(|w| w.0 >= r - AT_WALL_IN).unzip();
    // Who stands at a wall is nearer to it than `WALL_CLEAR_IN`: a base that much smaller goes round circles that much larger.
    let less = (r + WALL_CLEAR_IN + 0.001 - off.into_iter().fold(f64::INFINITY, f64::min)).max(0.0);
    let difficult_in = if shut < 3 && touches(terrain::is_difficult) { f64::INFINITY } else { 0.0 };
    let ground = Ground { t, flying: false, difficult_in, whole_base: true, toll, wide_in: counted - r + less };
    let half = if t.is_valid() { t.board_in().map(|b| b * 0.5 - less) } else { [f64::INFINITY; 2] };
    let discs: Vec<Disc> = discs.iter().map(|&(_, o)| Disc { r: o.r + less, ..o }).collect();
    way_round(&ground, drawn[0], drawn[drawn.len() - 1], r - less, most, &discs, &walls, half)
}
