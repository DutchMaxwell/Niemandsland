//! The way one model walks round the other units in its line (GF and AoF Core Rules v3.6.1, General Movement: a unit comes within
//! 1" of another one only when it charges). All inches, f64, over the legs and the ground of `close_route`. Its `Router` serves many
//! ends from one start over eight points round each base; this search has one start and one end and follows the taut string between
//! them: straight lines that touch the circles a base has to keep off, and the arcs between. It knows ways round bases and walls, not
//! round a piece of ground. The corners of an arc stand off its circle, so a lane beside the table edge or another base has to be wider
//! than the mover by up to about 0.02" for the largest bases (0.0005" + 0.0021 of the radius it turns on), also when the arc could be
//! split another way. Pure: nothing here moves a model.

use super::close_route::{dist, pseg, Disc, Ground, Seg, WALL_CLEAR_IN};
use crate::sim::UNIT_SPACING_IN;
use std::cmp::Reverse;
use std::collections::BinaryHeap;
use std::f64::consts::{PI, TAU};

type P = [f64; 2];

/// An arc is walked over corners just outside its circle, at most this far apart: 0.15 % longer than the arc, 0.01" half round a 32 mm base.
const TURN: f64 = PI / 24.0;
/// The string keeps this much more off a circle (inches), so that rounding closes no leg along it.
const OFF_IN: f64 = 0.0005;
/// A start or an end may stand this much inside a circle it touches (inches): `close_route`'s tolerance and `OFF_IN`.
const TOUCH_IN: f64 = 0.002;
/// Lengths are compared in thousandths of an inch: of two equal ways every computer takes the one round the circle that comes first by place.
const SAME: f64 = 1e3;

/// `o` with the room a way from `p` to `c` leaves it: 1", or less where the model stands closer at its start or its end already.
/// So a model that starts too close may leave and comes no closer; how near it may END is for the end of the move to judge. Bases
/// that overlap already keep the distance they have.
pub fn with_room(o: Disc, p: P, c: P, r: f64) -> Disc {
    let gap = |q: P| dist(q, o.c) - o.r - r;
    Disc { r: o.r + UNIT_SPACING_IN.min(gap(p)).min(gap(c)), ..o }
}

/// The length of a way, inches.
pub fn length(way: &[P]) -> f64 {
    way.windows(2).map(|leg| dist(leg[0], leg[1])).sum()
}

/// Where the string stands: at `at` on the circle `o` of radius `r`, which is negative where the circle lies on its right hand and 0 for the
/// start and the end; `len` inches from the start, `before` = the place it came from.
struct Place { o: P, r: f64, at: P, len: f64, before: usize }

impl Place {
    /// The straight line from this circle to the next one, by the points where it touches them; `None` when one circle holds the other.
    fn line_to(&self, o: P, r: f64) -> Option<(P, P)> {
        let far = dist(self.o, o);
        if far <= 0.0 || (r - self.r).abs() > far + TOUCH_IN { return None; }
        let m = ((r - self.r) / far).clamp(-1.0, 1.0);
        let (k, d) = ((1.0 - m * m).sqrt(), [(o[0] - self.o[0]) / far, (o[1] - self.o[1]) / far]);
        let n = [m * d[0] - k * d[1], m * d[1] + k * d[0]];
        Some(([self.o[0] - self.r * n[0], self.o[1] - self.r * n[1]], [o[0] - r * n[0], o[1] - r * n[1]]))
    }

    /// The arc on this circle from here to `to`: how many corners it takes and half the angle between two of them.
    fn arc(&self, to: P) -> (f64, f64) {
        if self.r == 0.0 { return (0.0, 0.0); }
        let sweep = ((self.angle(to) - self.angle(self.at)) * self.r.signum()).rem_euclid(TAU);
        let n = if sweep > TAU - 1e-6 { 0.0 } else { (sweep / TURN).ceil() };
        (n, sweep / (2.0 * n.max(1.0)))
    }

    fn angle(&self, q: P) -> f64 {
        (q[1] - self.o[1]).atan2(q[0] - self.o[0])
    }

    fn arc_in(&self, to: P) -> f64 {
        let (n, half) = self.arc(to);
        if n > 0.0 { 2.0 * n * self.r.abs() * half.tan() } else { 0.0 }
    }

    /// The corners of that arc.
    fn corners(&self, to: P) -> impl Iterator<Item = P> + '_ {
        let ((n, half), start) = (self.arc(to), self.angle(self.at));
        (0..n as usize).map(move |k| {
            let (a, far) = (start + self.r.signum() * half * (2 * k + 1) as f64, self.r.abs() / half.cos());
            [self.o[0] + far * a.cos(), self.o[1] + far * a.sin()]
        })
    }
}

/// The shortest way of a base of radius `r` from `p` to `c`, at most `budget` long, that crosses none of `discs` and no wall and stays on
/// the ground `g` opens: its corners, `p` first and `c` last. The straight line when that is clear; `None` when no way fits.
#[allow(clippy::too_many_arguments)]
pub fn way_round(g: &Ground, p: P, c: P, r: f64, budget: f64, discs: &[Disc], walls: &[Seg], half: P) -> Option<Vec<P>> {
    if dist(p, c) > budget { return None; }
    if g.leg_clear(p, c, 0.0, r, discs, walls) { return Some(vec![p, c]); }
    // What a way of this length can touch at all: a point is on one only when its distances to both ends fit in it.
    let discs: Vec<Disc> = discs.iter().filter(|o| dist(p, o.c) + dist(o.c, c) - 2.0 * (o.r + r) <= budget).copied().collect();
    let near = 2.0 * (r + WALL_CLEAR_IN);
    let walls: Vec<Seg> = walls.iter().filter(|w| pseg(p, w[0], w[1]) + pseg(c, w[0], w[1]) - near <= budget).copied().collect();
    // Every circle twice, once for each hand, in an order of their own; the end is a circle of radius 0.
    let mut rings: Vec<(P, f64)> = discs.iter().map(|o| (o.c, o.r + r + OFF_IN))
        .chain(walls.iter().flat_map(|w| w.map(|e| (e, r + WALL_CLEAR_IN + OFF_IN)))).flat_map(|(o, r)| [(o, r), (o, -r)]).chain([(c, 0.0)]).collect();
    rings.sort_by(|a, b| a.0[0].total_cmp(&b.0[0]).then(a.0[1].total_cmp(&b.0[1])).then(a.1.total_cmp(&b.1)));
    rings.dedup();
    // Is the way clear from a place along its circle and over the straight line to `to`?
    let clear = |s: &Place, leave: P, to: P| {
        let way: Vec<P> = [s.at].into_iter().chain(s.corners(leave)).chain([to]).collect();
        let mut gone = s.len + length(&way);
        way[1..].iter().all(|q| *q == c || q[0].abs() <= half[0] - r && q[1].abs() <= half[1] - r)
            && way.windows(2).rev().all(|leg| { gone -= dist(leg[0], leg[1]); g.leg_clear(leg[0], leg[1], gone.max(0.0), r, &discs, &walls) })
    };
    let mut places = vec![Place { o: p, r: 0.0, at: p, len: 0.0, before: 0 }];
    // The next stretches, the shortest whole way first: (whole length, number), and for each number (from place, ring, leaves at, comes to, length).
    let (mut open, mut stretches) = (BinaryHeap::new(), Vec::new());
    let mut from = 0;
    loop {
        for &(o, r) in &rings {
            let Some((leave, to)) = places[from].line_to(o, r) else { continue };
            let len = places[from].len + places[from].arc_in(leave) + dist(leave, to);
            if len + dist(to, c) <= budget {
                open.push(Reverse((((len + dist(to, c)) * SAME).round() as u64, stretches.len())));
                stretches.push((from, o, r, leave, to, len));
            }
        }
        from = loop {
            let Reverse((_, next)) = open.pop()?;
            let (before, o, r, leave, to, len) = stretches[next];
            // Whoever was on this circle and this hand before, and can walk on to here, is never later.
            let known = |s: &Place| s.o == o && s.r == r && s.len + s.arc_in(to) <= len + 1e-6 && clear(s, to, to);
            if !clear(&places[before], leave, to) || r != 0.0 && places.iter().any(known) { continue; }
            places.push(Place { o, r, at: to, len, before });
            break places.len() - 1;
        };
        if places[from].r == 0.0 { break; }
    }
    // Back from the end, with the points where a line touches: every leg handed on is one that was looked at above.
    let mut way = vec![c];
    while from != 0 {
        let Place { o, r, before, .. } = places[from];
        let (leave, _) = places[before].line_to(o, r)?;
        way.extend(places[before].corners(leave).collect::<Vec<P>>().into_iter().rev().chain([places[before].at]));
        from = before;
    }
    way.reverse();
    way.dedup();
    Some(way)
}
