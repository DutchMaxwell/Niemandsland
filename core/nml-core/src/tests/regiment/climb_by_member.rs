//! The climb a move reports when only one of a squad and its joined Hero has Flying (GF / AoF Core Rules v3.6.1 p. 2, Hero and Flying; AoF:
//! Regiments Advanced Rules v3.6.1 p. 16, Flying): the log's line and the inches walked follow the one who goes over the container.
use super::super::joined_allowance;
use super::dangerous_by_member::joined;
use super::*;
use crate::acts::{PENDING_EPOCH_AOFR_CHARGE_ALIGN as BLOCK, PENDING_EPOCH_JOINED_MOVEMENT as LOOSE};
use crate::mv::step::placed_landing;
use crate::terrain::{CellParams, PlainTerrain, Terrain, CONTAINER};

/// A container on one cell of three inches, from (`x`, `z`) inches on.
fn container(x: f64, z: f64) -> Terrain {
    let at = |dx: f64, dz: f64| [(x + dx) * IN2M, (z + dz) * IN2M];
    let walls = vec![[at(0.0, 0.0), at(3.0, 0.0)], [at(3.0, 0.0), at(3.0, 3.0)], [at(3.0, 3.0), at(0.0, 3.0)], [at(0.0, 3.0), at(0.0, 0.0)]];
    let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    Terrain::build(&PlainTerrain { walls, cells: vec![[15.0 + x / 3.0, 15.0 + z / 3.0, f64::from(CONTAINER)]], cell_params, ..Default::default() })
}

/// The longest way and the largest climb when everybody of unit 0 goes nine inches straight along `dir`.
fn walked(st: &State, dir: [f64; 2], t: &Terrain, epoch: u32) -> [f64; 2] {
    let (mut next, step) = (st.clone(), dir.map(|d| d * 9.0 * IN2M));
    let trails: Vec<Vec<[f64; 2]>> = st.positions[..2].concat().iter().map(|p| vec![[p[0], p[2]], [p[0] + step[0], p[2] + step[1]]]).collect();
    next.positions[..2].iter_mut().flatten().for_each(|p| *p = [p[0] + step[0], p[1], p[2] + step[1]]);
    let land = placed_landing(&next, 0, t, &trails, 12.0, true, epoch);
    [land.arc_in, land.climb_in].map(|v| (v * 100.0).round() / 100.0)
}

#[test]
fn the_climb_is_told_for_the_one_who_climbs() {
    const FLYING: &[&str] = &["Flying"];
    let mut wrong = Vec::new();
    for (squad, hero) in [(FLYING, &[][..]), (&[], FLYING), (FLYING, FLYING), (&[], &[])] {
        for before_hero in [true, false] {
            let [below, now] = [squad, if before_hero { hero } else { squad }].map(|who| if who.is_empty() { [14.0, 5.0] } else { [9.0, 0.0] });
            // the block goes along z, the Hero beside its front row; the loose unit along x, the Hero above the line z = 0
            let (block, _) = joined(squad, hero);
            let (mut loose, _) = joined_allowance::joined("gf", "robot_legions", squad, hero, LOOSE);
            (loose.positions[0], loose.positions[1]) = (vec![[0.0, 0.0, -1.1 * IN2M], [0.0, 0.0, -2.2 * IN2M]], vec![[0.0, 0.0, 1.5 * IN2M]]);
            let boards = [container(if before_hero { 3.0 } else { 0.0 }, 3.0), container(3.0, if before_hero { 0.0 } else { -3.0 })];
            for (st, dir, t, epoch) in [(&block, [0.0, 1.0], &boards[0], BLOCK), (&loose, [1.0, 0.0], &boards[1], LOOSE)] {
                for (epoch, told) in [(epoch - 1, below), (epoch, now)] {
                    let got = walked(st, dir, t, epoch);
                    if got != told { wrong.push(format!("squad {squad:?}, Hero {hero:?}, before the Hero {before_hero}, epoch {epoch}: {got:?}, not {told:?}")); }
                }
            }
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}
