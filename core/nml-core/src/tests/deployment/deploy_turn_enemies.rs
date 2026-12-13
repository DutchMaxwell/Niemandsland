//! The live `NmlCore.deploy_place` door filters enemy Scout bases inside the core (`deploy_turn_enemy_bases` /
//! `deploy_turn_for_enemies`): `SoloController.deploy_spot` and `bases_of_slot` pass unfiltered enemy bases tagged with
//! their core-derived `deploy_scout` flag instead of filtering enemies in GDScript.
use super::empty_board;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::deployment::{
    deploy_base_radius_of, deploy_footprint_offsets, deploy_turn_enemy_bases, deploy_turn_for_enemies, DeployEnemyBase,
    Gates, ModelShape, Occupied, Rect, UnitSpec,
};
use crate::IN2M;

fn single(key: &str, scout: bool) -> UnitSpec {
    let mut s = UnitSpec {
        key: key.into(),
        model_count: 1,
        scout,
        model_shapes: vec![ModelShape { is_oval: false, w_mm: 32, d_mm: 32, tough: 1, n: 1 }],
        ..UnitSpec::default()
    };
    s.base_r_m = deploy_base_radius_of(&s);
    s.footprint = deploy_footprint_offsets(1, s.base_r_m, false);
    s
}

/// Rules-neutral filter parity with the live table's pre-door Scout filter: a Scout ignores enemy Scout bases while
/// keeping non-Scout enemy bases; a non-Scout unit sees every enemy base (including enemy Scouts).
#[test]
fn deploy_turn_enemy_bases_filters_enemy_scouts_only_for_a_scout_placer() {
    let enemy_scout = DeployEnemyBase { base: Occupied { pos: (0.0, 0.0), radius: 0.016 }, scout: true };
    let enemy_line = DeployEnemyBase { base: Occupied { pos: (0.5, 0.0), radius: 0.016 }, scout: false };
    let all = [enemy_scout, enemy_line];

    let scout_sees = deploy_turn_enemy_bases(&single("Scouts", true), &all);
    assert_eq!(scout_sees.len(), 1, "a Scout ignores enemy Scouts: {scout_sees:?}");
    assert_eq!(scout_sees[0].pos, enemy_line.base.pos);

    let line_sees = deploy_turn_enemy_bases(&single("Line", false), &all);
    assert_eq!(line_sees.len(), 2, "a non-Scout keeps every enemy base: {line_sees:?}");
}

/// Live `deploy_turn_for_enemies` placement proof: an AI Scout deploys inside 9" of an enemy Scout (ignoring it) when
/// aiming at an objective right beside that enemy Scout, while keeping >9" away from a non-Scout enemy at the same spot.
#[test]
fn deploy_turn_for_enemies_ignores_enemy_scout_and_respects_non_scout() {
    let board = empty_board();
    // Side 2 zone in the north half (z in [-24", -12"]), objective at the edge of the Scout band (z = -6", x = 0).
    let zone = Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let objective = (0.0, -6.0 * IN2M);
    let blocker_pos = (0.0, -5.0 * IN2M);
    let scout = single("AI Scouts", true);

    let mut occ_s = Vec::new();
    let (near_scout, _) = deploy_turn_for_enemies(
        &scout, 1, &zone, None, None, &mut occ_s, &[],
        &[DeployEnemyBase { base: Occupied { pos: blocker_pos, radius: 0.016 }, scout: true }],
        &[objective], &board, CURRENT_RULES_EPOCH,
    );
    let dist_to_enemy_scout_in =
        ((near_scout.spot.0 - blocker_pos.0).hypot(near_scout.spot.1 - blocker_pos.1) - 0.032) / IN2M;
    assert!(
        dist_to_enemy_scout_in < 9.0,
        "an AI Scout must ignore an enemy Scout base and land near the objective (gap {dist_to_enemy_scout_in:.2}\")"
    );

    let mut occ_n = Vec::new();
    let (near_line, _) = deploy_turn_for_enemies(
        &scout, 1, &zone, None, None, &mut occ_n, &[],
        &[DeployEnemyBase { base: Occupied { pos: blocker_pos, radius: 0.016 }, scout: false }],
        &[objective], &board, CURRENT_RULES_EPOCH,
    );
    let dist_to_enemy_line_in =
        ((near_line.spot.0 - blocker_pos.0).hypot(near_line.spot.1 - blocker_pos.1) - 0.032) / IN2M;
    assert!(
        dist_to_enemy_line_in >= 9.0 - 0.05,
        "an AI Scout must stay >9\" from a non-Scout enemy base (gap {dist_to_enemy_line_in:.2}\")"
    );

    // Non-Scout unit with a mission gate (min_from_enemy_in = 12") keeps enemy Scout bases in its enemy list.
    let line = single("AI Line", false);
    let gates = Gates { min_from_enemy_m: 12.0 * IN2M, max_from_friend_m: 0.0, min_from_marker_m: 0.0 };
    let mut occ_g = Vec::new();
    let (gated, _) = deploy_turn_for_enemies(
        &line, 1, &zone, None, Some(&gates), &mut occ_g, &[],
        &[DeployEnemyBase { base: Occupied { pos: (0.0, -10.0 * IN2M), radius: 0.016 }, scout: true }],
        &[(0.0, -12.0 * IN2M)], &board, CURRENT_RULES_EPOCH,
    );
    let gap_in = ((gated.spot.0).hypot(gated.spot.1 + 10.0 * IN2M) - 0.032) / IN2M;
    assert!(
        gap_in >= 12.0 - 0.05,
        "a non-Scout under a mission gate must respect enemy Scout bases too (gap {gap_in:.2}\")"
    );
}
