//! `impossible_rest`: the bases that cannot physically stand where they are during deployment (past the table edge, on
//! impassable ground, on another base), judged by their true shapes. The drop and the Start gate read this one list.

use super::empty_board;
use crate::deployment::{impossible_rest, Impossible, JudgedBase};
use crate::terrain::{PlainTerrain, Terrain};

const HALF_X: f64 = 0.9144; // the 6x4 ft board
const HALF_Z: f64 = 0.6096;
const R: f64 = 0.016; // a 32 mm round base

fn round(x: f64, z: f64) -> JudgedBase {
    JudgedBase { pos: (x, z), radius: R, oval: false, semi_x: 0.0, semi_z: 0.0, yaw: 0.0, square: false }
}

/// A 60x35 mm oval, its long axis along the table's x at `yaw` 0.
fn oval(x: f64, z: f64, yaw: f32) -> JudgedBase {
    JudgedBase { oval: true, radius: 0.0, semi_x: 0.030, semi_z: 0.0175, yaw, ..round(x, z) }
}

/// A 25x50 mm cavalry base of a regiment.
fn square(x: f64, z: f64) -> JudgedBase {
    JudgedBase { square: true, radius: 0.025, semi_x: 0.0125, semi_z: 0.025, ..round(x, z) }
}

fn walled(walls: serde_json::Value) -> Terrain {
    let plain: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [], "walls": walls,
        "cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0,
                        "grid_size_inches": 6.0, "inches_to_meters": crate::IN2M},
    }))
    .expect("plain terrain");
    Terrain::build(&plain)
}

/// Loose bases on the bare board.
fn judge(bases: &[JudgedBase]) -> Vec<(usize, Impossible)> {
    impossible_rest(bases, &vec![-1; bases.len()], &empty_board())
}

#[test]
fn a_base_past_the_table_edge_cannot_stand_and_one_flush_with_it_can() {
    assert_eq!(judge(&[round(0.0, HALF_Z - R)]), vec![], "flush with the edge");
    assert_eq!(judge(&[round(0.0, HALF_Z - R + 0.002)]), vec![(0, Impossible::OffTable)]);
    assert_eq!(judge(&[round(-HALF_X - 0.1, 0.0)]), vec![(0, Impossible::OffTable)], "wholly past it too");
}

/// An oval is measured by its own outline: its flat side may lie along the edge, turned by 90 degrees it hangs over.
#[test]
fn an_oval_lies_along_the_table_edge() {
    let z = HALF_Z - 0.0175 - 0.001;
    assert_eq!(judge(&[oval(0.0, z, 0.0)]), vec![]);
    assert_eq!(judge(&[oval(0.0, z, std::f32::consts::FRAC_PI_2)]), vec![(0, Impossible::OffTable)]);
}

/// Both bases of an overlap are named, each with the one it stands on; contact (0.3 mm, below 0.5 mm) is none, and neither
/// is a rule break: a model far from its unit, or half an inch from an enemy, stands where it is.
#[test]
fn only_a_real_overlap_is_stacked() {
    let far = round(0.5, 0.0);
    let stacked = vec![(1, Impossible::Stacked { on: 2 }), (2, Impossible::Stacked { on: 1 })];
    assert_eq!(judge(&[far, round(0.0, 0.0), round(0.027, 0.0)]), stacked);
    assert_eq!(judge(&[far, round(0.0, 0.0), round(0.0317, 0.0)]), vec![], "0.3 mm is contact");
    assert_eq!(judge(&[far, round(0.0, 0.0), round(0.0447, 0.0)]), vec![], "half an inch apart");
}

/// AoF: Regiments: a cavalry block's 25x50 bases stand flush, side by side and rank behind rank. The tray ranks them, so
/// they are never measured among themselves; another unit's block pushed 5 mm into them is stacked, one flush with them is not.
#[test]
fn a_regiment_block_stands_and_is_measured_against_others_only() {
    let block = |x: f64, z: f64| (0..6).map(|i| square(x + f64::from(i % 3) * 0.025, z + f64::from(i / 3) * 0.05)).collect::<Vec<_>>();
    let own = block(0.0, 0.0);
    assert_eq!(impossible_rest(&own, &[0; 6], &empty_board()), vec![]);
    assert_eq!(judge(&own), vec![], "flush square bases touch, they do not overlap");
    let both = |dx: f64| [own.clone(), block(0.075 + dx, 0.0)].concat();
    let blocks: Vec<i64> = [[0; 6], [1; 6]].concat();
    assert_eq!(impossible_rest(&both(0.0), &blocks, &empty_board()), vec![], "flush with the other block");
    let hit: Vec<usize> = impossible_rest(&both(-0.005), &blocks, &empty_board()).iter().map(|r| r.0).collect();
    assert_eq!(hit, vec![2, 5, 6, 9], "the files that meet");
    let hero_inside = [own.clone(), vec![round(0.02, 0.01)]].concat();
    assert_eq!(impossible_rest(&hero_inside, &[0; 7], &empty_board()), vec![], "a joined hero seated in the block");
}

/// A wall 5 mm off an oval's flat side leaves it standing (its bounding circle reaches across); a wall through its tip, or
/// through a square base's corner, does not.
#[test]
fn a_wall_is_measured_against_the_true_base() {
    let beside = walled(serde_json::json!([[[-0.2, 0.0225], [0.2, 0.0225]]]));
    let tip = walled(serde_json::json!([[[0.026, -0.2], [0.026, 0.2]]]));
    let one = |b: JudgedBase, t: &Terrain| impossible_rest(&[b], &[-1], t);
    assert_eq!(one(oval(0.0, 0.0, 0.0), &beside), vec![]);
    assert_eq!(one(oval(0.0, 0.0, std::f32::consts::FRAC_PI_2), &beside), vec![(0, Impossible::Ground)]);
    assert_eq!(one(oval(0.0, 0.0, 0.0), &tip), vec![(0, Impossible::Ground)]);
    let corner = walled(serde_json::json!([[[0.0115, 0.024], [0.2, 0.024]]]));
    assert_eq!(one(square(0.0, 0.0), &corner), vec![(0, Impossible::Ground)]);
    assert_eq!(one(round(0.0, 0.0), &beside), vec![], "6.5 mm clear of a round base");
    assert_eq!(one(round(0.0, 0.01), &beside), vec![(0, Impossible::Ground)]);
}

/// A wall across the corner of a 40 mm square base is found by its rectangle, not only by its centre circle and corners.
#[test]
fn a_wall_across_a_square_bases_corner_is_forbidden() {
    let diagonal = walled(serde_json::json!([[[0.0, 0.036], [0.036, 0.0]]]));
    let forty = JudgedBase { square: true, radius: 0.020, semi_x: 0.020, semi_z: 0.020, ..round(0.0, 0.0) };
    assert_eq!(impossible_rest(&[forty], &[-1], &diagonal), vec![(0, Impossible::Ground)]);
}
