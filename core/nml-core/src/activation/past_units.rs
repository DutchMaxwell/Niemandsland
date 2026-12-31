//! A player's move past the other units (GF and AoF Core Rules v3.6.1, General Movement: nobody comes within 1" of another unit unless
//! charging; Flying and, in the army books, Traversal pass them). A model whose way comes too close goes the shortest way round
//! (`mv::way_round`), and the move is checked and paid over that way like over a drawn one. A way that cannot keep the inch stands and is
//! named, as an end within 1" is; one that crosses a base with no way round it is refused. The computer's landed moves and Regiments
//! blocks are not asked: their own planners keep to it.
use super::{check_models, throws_of, walked_path, Category, Drop, LogLine, Seams, State, Terrain, UnitStatic, Walk, CHARGE, PLAYER_DROP_SLACK_IN};
use crate::mv::close_route::{pseg, Disc};
use crate::mv::past_bases::{circles, met, round};
use crate::mv::way_round::{length, with_room};
use crate::regiment_move::passage::passes_units;
use crate::sim::UNIT_SPACING_IN;
use crate::IN2M;
use std::collections::BTreeMap;

type P = [f64; 2];

/// Closer than the inch by less than this is the inch (`mv::legal`).
const NEAR_IN: f64 = 0.01;
/// A base this much higher or lower than both ends of the way (inches) stands on another floor.
const FLOOR_IN: f64 = 1.5;
/// The room a way round keeps, inches: the whole of it, else as much as there is, down to the bases alone. A Charge comes as close as it likes.
const ROOMS: [f64; 5] = [UNIT_SPACING_IN, 0.75, 0.5, 0.25, 0.0];

/// The drop over the ways its models take, whether one of them is not the drawn one, and the lines for the log.
pub(crate) struct Past { pub drop: Drop, pub detour: bool, pub lines: Vec<LogLine> }

/// What the other units make of `drop`, a player's move of unit `si` that is allowed as it was drawn, measured on `moved`. `None`: not
/// asked. `Err`: the unit in the way. Without `enforce` no way is changed or refused, only named. `allowed` judges the drop with the ways
/// found so far: a way it refuses (too long for this model, Difficult ground, a climb) is none. So is a way that asks for a throw the drawn
/// one does not ask for (`throws_of`): a ruin costs one only on a way of more than 6", a gap where a skirmish model jumps. Then the ground
/// that costs it is shut, and only when that leaves no way either the next closer one is tried. One model is looked at after the other,
/// while the later ones walk as drawn: one of them in Difficult ground holds all to 6". Where that leaves no way, all are looked for once
/// more, each while the later ones have not moved and round the ground that costs first, and the whole drop is judged at the end.
#[allow(clippy::too_many_arguments)]
pub(crate) fn ask(statics: &[UnitStatic], state: &State, moved: &State, si: usize, seams: Seams, t: &Terrain, drop: &Drop, enforce: bool, allowed: impl Fn(&Drop) -> bool) -> Option<Result<Past, usize>> {
    let look = |apart| look(statics, state, moved, si, seams, t, drop, enforce, &allowed, apart);
    match look(false) {
        // Who is in the way even then is named; where only the whole drop does not hold, the unit of the first look.
        Some(Err(v)) if drop.placed.len() > 1 => Some(look(true)?.and_then(|past| if allowed(&past.drop) { Ok(past) } else { Err(v) })),
        told => told,
    }
}

/// `ask`, once. `apart`: a way is judged while the later models have not moved, and of those with as much room the one that shuts most is
/// tried first.
#[allow(clippy::too_many_arguments)]
fn look(statics: &[UnitStatic], state: &State, moved: &State, si: usize, seams: Seams, t: &Terrain, drop: &Drop, enforce: bool, allowed: &impl Fn(&Drop) -> bool, apart: bool) -> Option<Result<Past, usize>> {
    if !crate::acts::rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_WAY_PAST_UNITS) || drop.pose.is_some() || crate::regiment::block(state, si).is_some() {
        return None;
    }
    let movers = crate::mv::step::movers_of(state, si);
    // The inches of the drop, and those of the unit where it stands: no Difficult ground the drawn way enters cuts these.
    let still = Drop { placed: movers.iter().map(|m| state.positions[m.unit][m.model]).collect(), trails: Vec::new(), ..drop.clone() };
    let [walk, free] = [drop, &still].map(|d| {
        let mut walk = Walk::default();
        check_models(statics, state, moved, si, seams, t, d, false, PLAYER_DROP_SLACK_IN, &mut walk);
        walk
    });
    let flown = |v: usize| super::aircraft_passage(state.aircraft[v], seams.rules_epoch);
    let passed = |v: usize| crate::mv::legal::on_table(state, v) && movers.iter().all(|m| m.unit != v) && !flown(v);
    let bases: Vec<(usize, f64, Disc)> = (0..state.units()).filter(|&v| passed(v)).flat_map(|v| (0..state.positions[v].len()).map(move |k| (v, k)))
        .flat_map(|(v, k)| circles(state, v, k).into_iter().map(move |o| (v, state.positions[v][k][1], o))).collect();
    let mut past = Past { drop: drop.clone(), detour: false, lines: Vec::new() };
    past.drop.trails.resize(drop.placed.len(), Vec::new());
    let (mut around, mut near) = (Vec::new(), BTreeMap::<usize, f64>::new());
    // The longest way round of this drag, and the way that was drawn for it.
    let mut inches = [0.0; 2];
    for (i, (m, b)) in movers.iter().zip(&drop.placed).enumerate() {
        let (a, trail) = (state.positions[m.unit][m.model], drop.trails.get(i).filter(|t| t.len() >= 2));
        // A hop is no way, and without a trail it is not known where it began.
        if trail.is_none() && (state.teleport_used[m.unit] || state.teleport_used[si]) { continue; }
        // Whoever reads the ways reads an empty one as no way at all, so beside a detour the straight line of a mate is told too.
        past.drop.trails[i] = walked_path([a[0], a[2]], [b[0], b[2]], trail);
        if passes_units(state, m.unit) || flown(m.unit) { continue; }
        let mut way: Vec<P> = past.drop.trails[i].iter().map(|q| q.map(|v| v / IN2M)).collect();
        // What earlier drags walked stays: this one is asked from where it picked the model up.
        let gone: Vec<P> = way.drain(..trail.and(drop.gone.get(i)).map_or(0, |&n| n.min(way.len()).saturating_sub(1))).collect();
        // A figure turns the way it goes, so an oval base passes with its short side.
        let (Some(&p), Some(&c), r) = (way.first(), way.last(), circles(state, m.unit, m.model).iter().map(|o| o.r).fold(0.0, f64::max)) else { continue };
        let floors = a[1].min(b[1]) - FLOOR_IN * IN2M..=a[1].max(b[1]) + FLOOR_IN * IN2M;
        let room = |by: f64| -> Vec<(usize, Disc)> { bases.iter().filter(|o| floors.contains(&o.1)).map(|&(v, _, o)| (v, Disc { r: with_room(o, p, c, r).r.min(o.r + by), ..o })).collect() };
        let rooms = if drop.mode == CHARGE { &ROOMS[4..] } else { &ROOMS[..] };
        let (kept, bare) = (room(rooms[0]), room(0.0));
        let (close, crossed) = (met(&way, r, &kept), met(&way, r, &bare));
        if enforce && !close.is_empty() {
            // Only the search ends here: what this model may go, `allowed` says.
            let most = walk.bands.mover(*m).max(free.bands.mover(*m)) + PLAYER_DROP_SLACK_IN;
            let drawn = past.drop.trails[i].clone();
            let asked = throws_of(state, si, seams, t, &past.drop, i);
            let judged = |way: &Drop| {
                let mut way = way.clone();
                for j in (i + 1..way.placed.len()).filter(|_| apart) {
                    way.placed[j] = still.placed[j];
                    way.trails[j].clear();
                }
                allowed(&way)
            };
            // Where only the inch is missed, no way that misses it too takes the place of the drawn one.
            let found = if crossed.is_empty() { &rooms[..1] } else { rooms }.iter().find_map(|&by| {
                let ways = |shut| round(t, &way, r, state.radii[m.unit][m.model] / IN2M, most, &room(by), shut);
                let fits = |found: &Vec<P>| {
                    past.drop.trails[i] = gone.iter().chain(found).map(|q| q.map(|v| v * IN2M)).collect();
                    judged(&past.drop) && throws_of(state, si, seams, t, &past.drop, i).iter().all(|n| asked.iter().any(|a| n.0 == a.0 && n.1 <= a.1))
                };
                if apart { (0..4).rev().filter_map(ways).find(fits) } else { (0..4).map_while(ways).find(fits) }
            });
            match (found, crossed.first()) {
                (Some(found), _) => {
                    for v in close {
                        if !around.contains(&v) { around.push(v); }
                    }
                    let went = [length(&found), length(&way)];
                    if went[0] > inches[0] { inches = went; }
                    way = found;
                }
                (None, Some(&v)) => return Some(Err(v)),
                (None, None) => past.drop.trails[i] = drawn,
            }
        }
        for ((v, o), k) in bare.iter().zip(&kept) {
            let gap = way.windows(2).map(|l| pseg(o.c, l[0], l[1])).fold(f64::INFINITY, f64::min) - o.r - r;
            if gap < k.1.r - o.r - NEAR_IN { near.entry(*v).and_modify(|g| *g = g.min(gap)).or_insert(gap); }
        }
    }
    let line = |text: String| LogLine { rule: "unit-spacing", category: Category::Movement, side: state.player[si], detail: None, text };
    let name = |u: usize| &statics[state.roster.profile[u]].name;
    if !around.is_empty() {
        past.detour = true;
        let around: Vec<&str> = around.into_iter().map(|v| name(v).as_str()).collect();
        past.lines.push(line(format!("{} goes round {}: {:.1}\" walked instead of {:.1}\" ({{cite}})", name(si), around.join(", "), inches[0], inches[1])));
    }
    // Cut, not rounded: 0.96" is not the inch.
    past.lines.extend(near.iter().map(|(&v, gap)| line(format!("{} passes {:.1}\" from {} without charging ({{cite}}); the move stands", name(si), ((gap.max(0.0) + NEAR_IN) * 10.0).floor() / 10.0, name(v)))));
    Some(Ok(past))
}
