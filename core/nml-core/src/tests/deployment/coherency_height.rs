use super::*;

    // EPOCH_128_DEPLOY_COHERENCY_HEIGHT: the deployment finish stands each model at its surface. GF v3.6.0 p.12 CLIMBABLE
    // TERRAIN: "a coherency of 3" is allowed to models at different elevations"; terrain up to 1" tall is ignored.
    // Board: 16 x 4 cells of 3 in (x, z from -24 to 24 / -6 to 6 in); the columns at x >= 0 stand `top` inches high.
    use crate::acts::{EPOCH_127_ROTATED_GRID_CELLS, EPOCH_128_DEPLOY_COHERENCY_HEIGHT};
    use crate::deployment::{repair_deploy_coherency, settle_verdicts, SettleShapeGeom, SettleUnit};

    const R: f64 = 0.016; // a 32 mm round base

    fn floor_board(top: f64) -> Terrain {
        crate::terrain::tier_board_for_test(16, 4, (0..64).map(|i| if i % 16 >= 8 { top } else { 0.0 }).collect(), Vec::new())
    }

    /// One model per x (inches, z = -1.5 in), the whole board as its zone.
    fn pair(xs: &[f64]) -> SettleUnit {
        let geom = SettleShapeGeom { oval: false, square: false, radius: R, semi_x: 0.0, semi_z: 0.0, yaw: 0.0 };
        SettleUnit {
            models: xs.iter().map(|x| [(x * crate::IN2M) as f32, (-1.5 * crate::IN2M) as f32]).collect(),
            geoms: vec![geom; xs.len()],
            zone: Rect::new(-24.0 * crate::IN2M, -6.0 * crate::IN2M, 48.0 * crate::IN2M, 12.0 * crate::IN2M),
            flying: false,
            footprint: vec![],
            chain_in: 9.0,
            shapes: Vec::new(),
            blocks: Vec::new(),
        }
    }

    fn coherent(board: &Terrain, xs: &[f64], epoch: u32) -> bool {
        settle_verdicts(&[pair(xs)], &[1], &[9.0], board, &[], &[], epoch)[0].coherent
    }

    /// Ground model at x = -2 in, floor model at x = 1.5 in: centres 3.5 in apart, 2.24 in edge to edge.
    const SPLIT: [f64; 2] = [-2.0, 1.5];

    #[test]
    fn a_floor_model_and_a_ground_model_link_at_three_inches_from_128() {
        let b = floor_board(3.0);
        assert!(coherent(&b, &SPLIT, EPOCH_128_DEPLOY_COHERENCY_HEIGHT), "3 in apart in height: the 3 in link holds 2.24 in");
        assert!(!coherent(&b, &SPLIT, EPOCH_127_ROTATED_GRID_CELLS), "the old leg (127) links at 1 in on the flat plane");
    }

    #[test]
    fn the_elevated_link_needs_a_height_step_over_one_inch_and_stays_inside_three() {
        let new = EPOCH_128_DEPLOY_COHERENCY_HEIGHT;
        assert!(!coherent(&floor_board(0.0), &SPLIT, new), "both on the ground: 2.24 in is past the 1 in link");
        assert!(!coherent(&floor_board(1.0), &SPLIT, new), "a 1 in step is short terrain: still the 1 in link");
        assert!(coherent(&floor_board(1.5), &SPLIT, new), "a 1.5 in step is a different elevation");
        // centres 4.5 in apart: 3.24 in edge to edge, past the 3 in link even across the height
        assert!(!coherent(&floor_board(3.0), &[-2.0, 2.5], new), "3.24 in is past the elevated link");
        // two models on the same floor 2.24 in apart: one elevation, the 1 in link
        assert!(!coherent(&floor_board(3.0), &[3.0, 6.5], new), "the same floor is the same elevation");
    }

    #[test]
    fn the_repair_leaves_a_linked_floor_pair_where_it_stands_from_128() {
        let b = floor_board(3.0);
        let run = |epoch: u32| {
            let mut units = [pair(&SPLIT)];
            repair_deploy_coherency(&mut units, &b, &[], &[], epoch);
            units[0].models.clone()
        };
        assert_eq!(run(EPOCH_128_DEPLOY_COHERENCY_HEIGHT), pair(&SPLIT).models, "a coherent pair is never moved");
        assert_ne!(run(EPOCH_127_ROTATED_GRID_CELLS), pair(&SPLIT).models, "the old leg (127) pulls the straggler in");
    }
