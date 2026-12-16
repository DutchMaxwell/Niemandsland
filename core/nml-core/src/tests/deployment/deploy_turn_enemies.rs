//! The live `NmlCore.deploy_place` door filters enemy Scout bases inside the core (`deploy_turn_enemy_bases` /
//! `deploy_turn_for_enemies`): `SoloController.deploy_spot` and `bases_of_slot` pass unfiltered enemy bases tagged with
//! their core-derived `deploy_scout` flag instead of filtering enemies in GDScript.
use super::empty_board;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_143_AMBUSH_ALTERNATION, EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER};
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

fn vanguard(key: &str) -> UnitSpec {
    UnitSpec { vanguard: true, ..single(key, false) }
}

/// Below epoch 144 the door keeps the live table's pre-door Scout filter: a Scout ignores enemy Scout bases while
/// keeping non-Scout enemy bases, even under mission gates; a non-Scout unit, a Vanguard unit too, sees every enemy base.
#[test]
fn deploy_turn_enemy_bases_keeps_the_scout_only_filter_at_epoch_143() {
    let old = EPOCH_143_AMBUSH_ALTERNATION;
    let enemy_scout = DeployEnemyBase { base: Occupied { pos: (0.0, 0.0), radius: 0.016 }, scout: true, vanguard: false };
    let enemy_line = DeployEnemyBase { base: Occupied { pos: (0.5, 0.0), radius: 0.016 }, scout: false, vanguard: false };
    let enemy_vg = DeployEnemyBase { base: Occupied { pos: (1.0, 0.0), radius: 0.016 }, scout: false, vanguard: true };
    let all = [enemy_scout, enemy_line, enemy_vg];

    for gated in [false, true] {
        let scout_sees = deploy_turn_enemy_bases(&single("Scouts", true), gated, &all, old);
        assert_eq!(scout_sees.len(), 2, "a Scout ignores enemy Scouts (gated {gated}): {scout_sees:?}");
        assert!(scout_sees.iter().all(|b| b.pos != enemy_scout.base.pos));
        let line_sees = deploy_turn_enemy_bases(&single("Line", false), gated, &all, old);
        assert_eq!(line_sees.len(), 3, "a non-Scout keeps every enemy base (gated {gated}): {line_sees:?}");
        let vg_sees = deploy_turn_enemy_bases(&vanguard("Vanguard"), gated, &all, old);
        assert_eq!(vg_sees.len(), 3, "a Vanguard unit keeps every enemy base (gated {gated}): {vg_sees:?}");
    }
}

/// From epoch 144 the door filters as `place_turn` does (GF / AoF Advanced v3.6.0 p.14, p.25; v3.6.1 Vanguard):
/// mission gates count every enemy base; else a Scout ignores enemy Scouts, a Vanguard unit enemy Vanguards, and an
/// ordinary unit needs no enemy-gap list.
#[test]
fn deploy_turn_enemy_bases_matches_place_turn_from_epoch_144() {
    let new = EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER;
    let enemy_scout = DeployEnemyBase { base: Occupied { pos: (0.0, 0.0), radius: 0.016 }, scout: true, vanguard: false };
    let enemy_line = DeployEnemyBase { base: Occupied { pos: (0.5, 0.0), radius: 0.016 }, scout: false, vanguard: false };
    let enemy_vg = DeployEnemyBase { base: Occupied { pos: (1.0, 0.0), radius: 0.016 }, scout: false, vanguard: true };
    let all = [enemy_scout, enemy_line, enemy_vg];
    let pos = |v: &[Occupied]| v.iter().map(|b| b.pos).collect::<Vec<_>>();

    for spec in [single("Scouts", true), single("Line", false), vanguard("Vanguard")] {
        assert_eq!(deploy_turn_enemy_bases(&spec, true, &all, new).len(), 3, "gated {} keeps all enemies", spec.key);
    }
    assert_eq!(pos(&deploy_turn_enemy_bases(&single("Scouts", true), false, &all, new)),
        vec![enemy_line.base.pos, enemy_vg.base.pos], "an ungated Scout ignores enemy Scouts only");
    assert_eq!(pos(&deploy_turn_enemy_bases(&vanguard("Vanguard"), false, &all, new)),
        vec![enemy_scout.base.pos, enemy_line.base.pos], "an ungated Vanguard unit ignores enemy Vanguards only");
    assert!(deploy_turn_enemy_bases(&single("Line", false), false, &all, new).is_empty(),
        "an ordinary ungated unit has no enemy gap to keep");
}

/// The live placement: an AI Vanguard unit aiming at an objective 4" from an enemy Vanguard unit is held over 9"
/// away at epoch 143 and repositions past it from epoch 144, but still keeps 9" from a non-Vanguard enemy there.
#[test]
fn deploy_turn_for_enemies_vanguard_passes_enemy_vanguard_from_epoch_144() {
    let board = empty_board();
    let zone = Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let objective = (0.0, -6.0 * IN2M);
    let blocker = (0.0, -2.0 * IN2M);
    let gap = |epoch: u32, enemy_vanguard: bool| {
        let mut occ = Vec::new();
        let (p, _) = deploy_turn_for_enemies(
            &vanguard("AI Vanguard"), 1, &zone, None, None, &mut occ, &[],
            &[DeployEnemyBase { base: Occupied { pos: blocker, radius: 0.016 }, scout: false, vanguard: enemy_vanguard }],
            &[objective], &board, epoch,
        );
        ((p.spot.0 - blocker.0).hypot(p.spot.1 - blocker.1) - 0.032) / IN2M
    };
    let old = gap(EPOCH_143_AMBUSH_ALTERNATION, true);
    assert!(old >= 9.0 - 0.05, "epoch 143: the enemy Vanguard still blocks the free placement (gap {old:.2}\")");
    let new = gap(EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER, true);
    assert!(new < 9.0, "epoch 144: an enemy Vanguard does not block a Vanguard placement (gap {new:.2}\")");
    let line = gap(EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER, false);
    assert!(line >= 9.0 - 0.05, "epoch 144: a non-Vanguard enemy still keeps 9\" (gap {line:.2}\")");
}

/// The live placement under a mission gate: an AI Scout with an enemy Scout beside its objective ignores it at epoch
/// 143 (the Scout-only filter) and keeps over 9" from it from epoch 144, as whole-side deployment does.
#[test]
fn deploy_turn_for_enemies_gated_scout_keeps_enemy_scouts_from_epoch_144() {
    let board = empty_board();
    let zone = Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let objective = (0.0, -6.0 * IN2M);
    let blocker = (0.0, -5.0 * IN2M);
    let gates = Gates { min_from_enemy_m: 12.0 * IN2M, max_from_friend_m: 0.0, min_from_marker_m: 0.0 };
    let gap = |epoch: u32| {
        let mut occ = Vec::new();
        let (p, _) = deploy_turn_for_enemies(
            &single("AI Scouts", true), 1, &zone, None, Some(&gates), &mut occ, &[],
            &[DeployEnemyBase { base: Occupied { pos: blocker, radius: 0.016 }, scout: true, vanguard: false }],
            &[objective], &board, epoch,
        );
        ((p.spot.0 - blocker.0).hypot(p.spot.1 - blocker.1) - 0.032) / IN2M
    };
    let old = gap(EPOCH_143_AMBUSH_ALTERNATION);
    assert!(old < 9.0, "epoch 143: the gated Scout strips the enemy Scout (gap {old:.2}\")");
    let new = gap(EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER);
    assert!(new >= 9.0 - 0.05, "epoch 144: the gated Scout measures the enemy Scout too (gap {new:.2}\")");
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
        &[DeployEnemyBase { base: Occupied { pos: blocker_pos, radius: 0.016 }, scout: true, vanguard: false }],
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
        &[DeployEnemyBase { base: Occupied { pos: blocker_pos, radius: 0.016 }, scout: false, vanguard: false }],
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
        &[DeployEnemyBase { base: Occupied { pos: (0.0, -10.0 * IN2M), radius: 0.016 }, scout: true, vanguard: false }],
        &[(0.0, -12.0 * IN2M)], &board, CURRENT_RULES_EPOCH,
    );
    let gap_in = ((gated.spot.0).hypot(gated.spot.1 + 10.0 * IN2M) - 0.032) / IN2M;
    assert!(
        gap_in >= 12.0 - 0.05,
        "a non-Scout under a mission gate must respect enemy Scout bases too (gap {gap_in:.2}\")"
    );
}
