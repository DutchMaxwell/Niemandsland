//! `EPOCH_119_RULE_SIGHT`: the rule gates that name line of sight ask `rule_sight` - with the live board the core's
//! per-model sight at the current positions (`sight::unit_sees`), without one the door's `los` rows. Below the epoch
//! they read the `los_pairs` matrix alone, which no door capture sends, so a wall never closed them in the game.
//!
//! Fixture: `buff_line` - "a" (player 0) at x 0, its hero slot "ah" at x 2, the enemy "b" (player 1) at x 12", all on
//! z 0. `wood_board` puts a FOREST band at x 6..9" over z -12..12", so every line from "a" to "b" crosses it.
use super::*;
use crate::acts::{EPOCH_117_DEFENDER_STEP, EPOCH_119_RULE_SIGHT};
use crate::unit::SurpriseAttackSpec;

/// A 6x4 board, 3" cells (school cell 15 = world cell 0), FOREST in school column 17 (x 6..9") on rows 11..=18
/// (z -12..12"). `wood = false`: the same board with no cell, a valid board that blocks nothing.
fn board(wood: bool) -> crate::terrain::Terrain {
    use crate::terrain::{CellParams, PlainTerrain, FOREST};
    crate::terrain::Terrain::build(&PlainTerrain {
        cells: if wood { (11..=18).map(|r| [17.0, r as f64, FOREST as f64]).collect() } else { vec![] },
        sandbox: vec![],
        pieces: vec![],
        containers: Vec::new(),
        walls: vec![],
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_size_inches: 3.0, grid_rotation_degrees: 0.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, ..Seams::default() }
}

/// The door's `los` row of "a": `sees` = what it says about "b".
fn with_row(st: &mut State, sees: bool) {
    st.los[0] = Some(Rc::new(HashMap::from([("b".to_string(), sees)])));
    st.rebuild_sees();
}

#[test]
fn rule_sight_asks_the_board_then_the_rows_and_below_the_epoch_the_matrix() {
    let (wood, open) = (board(true), board(false));
    assert!(wood.is_valid() && open.is_valid(), "both boards are live boards");
    let (mut st, _) = buff_line();
    assert!(!rule_sight(&st, Some(&wood), 0, 2, seams(EPOCH_119_RULE_SIGHT)), "the wood hides b from a");
    assert!(rule_sight(&st, Some(&open), 0, 2, seams(EPOCH_119_RULE_SIGHT)), "open board: a sees b");
    assert!(rule_sight(&st, Some(&wood), 0, 2, seams(EPOCH_117_DEFENDER_STEP)), "below 119: no matrix, clear");
    assert!(rule_sight(&st, None, 0, 2, seams(EPOCH_119_RULE_SIGHT)), "no board, no row: clear, as before");
    with_row(&mut st, false);
    assert!(!rule_sight(&st, None, 0, 2, seams(EPOCH_119_RULE_SIGHT)), "no board: the row decides");
    assert!(rule_sight(&st, None, 0, 2, seams(EPOCH_117_DEFENDER_STEP)), "below 119 the row is not read");
    assert!(rule_sight(&st, Some(&open), 0, 2, seams(EPOCH_119_RULE_SIGHT)), "with a board the board decides, not the stale row");
}

/// Gate sim.rs `tray_vs_marks` (vs-target Marks): "pick one enemy unit within 18\" in line of sight".
#[test]
fn a_vs_target_mark_needs_sight_on_the_board_from_119() {
    let (wood, open) = (board(true), board(false));
    let (st0, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        vs_target: true, needs_los: true, range_in: 18.0, once: true, grants_rule: "Furious".into(),
        beneficiary: "attackers".into(), ..ub("Furious Mark")
    }];
    let mark = |b: &crate::terrain::Terrain, epoch: u32| {
        let mut st = st0.clone();
        st.round = 1;
        let (mut tray, mut shot) = (Tray::seeded(1), ShootResult::default());
        tray_vs_marks(&statics, &mut st, 0, 2, 12.0, seams(epoch), &mut tray, &mut shot, board_of(Cover::Board(b)));
        st.vs_mark_round[0] == 1
    };
    assert!(!mark(&wood, EPOCH_119_RULE_SIGHT), "behind the wood: no Mark");
    assert!(mark(&open, EPOCH_119_RULE_SIGHT), "in the open: the Mark lands");
    assert!(mark(&wood, EPOCH_117_DEFENDER_STEP), "below 119 the gate stays open (old records replay)");
}

/// Gate sim.rs `surprise_strike`: "pick one enemy unit within 6\" in line of sight" (range widened to reach b).
#[test]
fn a_surprise_attack_needs_sight_on_the_board_from_119() {
    let (wood, open) = (board(true), board(false));
    let (st0, mut statics) = buff_line();
    statics[0].surprise_attack = Some(SurpriseAttackSpec { dice: 2, range_in: 18.0, trigger: 2, ap: 1, needs_los: true });
    let fires = |b: &crate::terrain::Terrain, epoch: u32| {
        let mut next = st0.clone();
        let (mut tray, mut shot) = (Tray::seeded(1), ShootResult::default());
        tray_surprise_attack(&statics, &st0, &mut next, 0, seams(epoch), &mut tray, &mut shot, board_of(Cover::Board(b)));
        !shot.rolls.is_empty()
    };
    assert!(!fires(&wood, EPOCH_119_RULE_SIGHT), "behind the wood: no target, no burst");
    assert!(fires(&open, EPOCH_119_RULE_SIGHT), "in the open: the burst rolls");
    assert!(fires(&wood, EPOCH_117_DEFENDER_STEP), "below 119 the gate stays open");
}

/// Gate sim.rs `utility_targets` (Utility Buff picks), an enemy pick and a FRIENDLY pick - the door's rows list enemies
/// only, so only the board can answer the friendly one.
#[test]
fn a_utility_buff_pick_needs_sight_on_the_board_from_119() {
    let (wood, open) = (board(true), board(false));
    let (mut st, statics) = buff_line();
    let enemy = UtilityBuff { needs_los: true, range_in: 18.0, target: "enemy".into(), ..ub("Probe Debuff") };
    let pick = |st: &State, b: &UtilityBuff, t: &crate::terrain::Terrain, epoch: u32| {
        utility_targets(&statics, st, 0, b, seams(epoch), board_of(Cover::Board(t)))
    };
    assert!(pick(&st, &enemy, &wood, EPOCH_119_RULE_SIGHT).is_empty(), "enemy behind the wood: no pick");
    assert_eq!(pick(&st, &enemy, &open, EPOCH_119_RULE_SIGHT), vec![2], "enemy in the open: picked");
    assert_eq!(pick(&st, &enemy, &wood, EPOCH_117_DEFENDER_STEP), vec![2], "below 119 the gate stays open");
    // The friendly slot "ah" moved to x 12", z 3": behind the same wood.
    st.positions[1] = vec![[12.0 * IN2M, 0.0, 3.0 * IN2M]];
    let friendly = UtilityBuff { needs_los: true, range_in: 18.0, target: "friendly".into(), max_targets: 4, ..ub("Probe Buff") };
    assert!(!pick(&st, &friendly, &wood, EPOCH_119_RULE_SIGHT).contains(&1), "friend behind the wood: no pick");
    assert!(pick(&st, &friendly, &open, EPOCH_119_RULE_SIGHT).contains(&1), "friend in the open: picked");
}

/// Gate sim.rs `nearest_precision_target` (Precision Spotter): "within 30\" and in line of sight of this model".
#[test]
fn a_precision_spotter_pick_needs_sight_on_the_board_from_119() {
    let (wood, open) = (board(true), board(false));
    let (st, _) = buff_line();
    let spot = UtilityBuff { needs_los: true, range_in: 30.0, target: "enemy".into(), ..ub("Precision Spotter") };
    let pick = |t: &crate::terrain::Terrain, epoch: u32| nearest_precision_target(&st, 0, &spot, seams(epoch), board_of(Cover::Board(t)));
    assert_eq!(pick(&wood, EPOCH_119_RULE_SIGHT), None, "behind the wood: no pick");
    assert_eq!(pick(&open, EPOCH_119_RULE_SIGHT), Some(2), "in the open: picked");
    assert_eq!(pick(&wood, EPOCH_117_DEFENDER_STEP), Some(2), "below 119 the gate stays open");
}

/// Gate sim.rs `has_shoot_target` (Re-Position Artillery asks whether its gun has a target; an AI-layer choice).
#[test]
fn re_position_artillery_sees_no_target_behind_the_wood_from_119() {
    let (wood, open) = (board(true), board(false));
    let (st, statics) = buff_line();
    let has = |t: &crate::terrain::Terrain, epoch: u32| has_shoot_target(&statics, &st, 0, seams(epoch), board_of(Cover::Board(t)));
    assert!(!has(&wood, EPOCH_119_RULE_SIGHT), "behind the wood: no shoot target");
    assert!(has(&open, EPOCH_119_RULE_SIGHT), "in the open: a shoot target");
    assert!(has(&wood, EPOCH_117_DEFENDER_STEP), "below 119 the gate stays open");
}

/// "Models can't see through solid obstacles, including the perimeter of other units (friendly or enemy), but they can
/// always see through friendly models from their own unit" (3.6.0, Line of Sight). One bearer model at x 0, a wide model
/// at x 6" on the line to "b": as the bearer's own joined hero it never blocks; as another friendly unit it does.
#[test]
fn own_unit_models_never_block_a_rule_pick_other_units_do() {
    let open = board(false);
    let (mut st, _) = buff_line();
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.radii = Rc::new(vec![vec![IN2M], vec![2.0 * IN2M], vec![IN2M; 3], vec![]]);
    st.alive[0] = 1;
    st.positions[1] = vec![[6.0 * IN2M, 0.0, 0.0]];
    let s119 = seams(EPOCH_119_RULE_SIGHT);
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    assert!(rule_sight(&st, Some(&open), 0, 2, s119), "the bearer's own joined hero does not block its sight");
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, None]);
    assert!(!rule_sight(&st, Some(&open), 0, 2, s119), "another friendly unit on the line blocks it");
}

/// Gate sim.rs `tray_breath_attack` (3.5.x Breath Attack, AoF Regiments): "On a 2+ one enemy unit within 6\" in line of
/// sight takes 1 hit with Blast(3) and AP(1)". The breather at x 4.5", its target at x 10" - the wood (x 6..9") between.
#[test]
fn a_breath_attack_needs_sight_on_the_board_from_119() {
    let (wood, open) = (board(true), board(false));
    let (mut st0, statics) = breath_line();
    st0.profiles = Rc::new(Profiles { list: vec![st0.profiles.list[0].clone(); 4], index: HashMap::new() });
    st0.positions[0] = vec![[4.5 * IN2M, 0.0, 0.0]];
    st0.positions[2] = vec![[10.0 * IN2M, 0.0, 0.0], [10.02 * IN2M, 0.0, 0.0], [10.04 * IN2M, 0.0, 0.0]];
    let breathes = |b: &crate::terrain::Terrain, epoch: u32| {
        let mut next = st0.clone();
        let mut tray = Tray::supplied(vec![vec![6], vec![1, 1, 1]]);
        tray_breath_attack(&statics, &mut next, 0, seams(epoch), &mut tray, &mut ShootResult::default(), board_of(Cover::Board(b)));
        tray.all_lines().iter().any(|l| l.text.starts_with("Breath Attack: a breathes on b"))
    };
    assert!(!breathes(&wood, EPOCH_119_RULE_SIGHT), "behind the wood: no target, no breath");
    assert!(breathes(&open, EPOCH_119_RULE_SIGHT), "in the open: the breath lands");
    assert!(breathes(&wood, EPOCH_117_DEFENDER_STEP), "below 119 the gate stays open");
}

/// Unit "a" as an AoF: Regiments block of its models on 25 mm bases facing -x: the enemy "b" stands wholly behind it.
fn facing_away(mut st: State) -> State {
    let mut list = st.profiles.list.clone();
    list[0].game_system = "aofr".into();
    (list[0].base_w_mm, list[0].base_d_mm) = (25.0, 25.0);
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    let files = st.positions[0].len() as u8;
    let anchor = [st.positions[0][0][0] - 0.0125, 0.0, 0.0];
    st.regiment = vec![None; st.units()];
    st.regiment[0] = Some(crate::state::RegimentPose {
        facing_rad: -std::f64::consts::FRAC_PI_2, anchor, frontage: files, start_models: files.into(),
    });
    assert!(crate::regiment::block(&st, 0).is_some(), "a is a block");
    st
}

/// The front arc limits SHOOTING alone (AoF: Regiments Advanced Rules v3.6.1, Who Can Shoot): from its epoch a block
/// still picks an enemy wholly behind it for every rule that asks line of sight only - a spell, a Utility Buff, a Mark,
/// Precision Spotter, Breath Attack and Surprise Attack.
#[test]
fn a_block_still_picks_a_target_behind_it_for_rules_that_ask_sight_alone() {
    const ARC: u32 = crate::acts::PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING;
    let (open, s) = (board(false), seams(ARC));
    let live = || board_of(Cover::Board(&open));
    let (st, mut statics) = buff_line();
    let mut st = facing_away(st);
    assert_eq!(crate::regiment::front_arc_count(&st, 0, 2, ARC), Some((0, 2)), "b is in no model's front arc");
    let mut refused: Vec<&str> = Vec::new();

    let debuff = UtilityBuff { needs_los: true, range_in: 18.0, target: "enemy".into(), ..ub("Probe Debuff") };
    if utility_targets(&statics, &st, 0, &debuff, s, live()) != [2] { refused.push("Utility Buff"); }
    let spot = UtilityBuff { range_in: 30.0, ..debuff.clone() };
    if nearest_precision_target(&st, 0, &spot, s, live()) != Some(2) { refused.push("Precision Spotter"); }

    statics[0].utility_buffs = vec![UtilityBuff {
        name: "Furious Mark".into(), vs_target: true, once: true, grants_rule: "Furious".into(),
        beneficiary: "attackers".into(), ..debuff
    }];
    let mut next = st.clone();
    next.round = 1;
    before_attacking::tray_picks_before_attacking(
        &statics, &mut next, 0, &[], s, Cover::Board(&open), &mut Tray::seeded(1), &mut ShootResult::default(),
    );
    if !next.buffs[2].iter().any(|r| &*r.name == "Furious Mark" && r.attackers) { refused.push("Mark"); }

    statics[0].surprise_attack = Some(SurpriseAttackSpec { dice: 2, range_in: 18.0, trigger: 2, ap: 1, needs_los: true });
    let (mut next, mut shot) = (st.clone(), ShootResult::default());
    tray_surprise_attack(&statics, &st, &mut next, 0, s, &mut Tray::seeded(1), &mut shot, live());
    if shot.rolls.is_empty() { refused.push("Surprise Attack"); }

    let (mut breath, breathers) = breath_line();
    breath.profiles = Rc::new(Profiles { list: vec![breath.profiles.list[0].clone(); 4], index: HashMap::new() });
    let (mut next, mut tray) = (facing_away(breath), Tray::supplied(vec![vec![6], vec![1, 1, 1]]));
    tray_breath_attack(&breathers, &mut next, 0, s, &mut tray, &mut ShootResult::default(), live());
    if !tray.all_lines().iter().any(|l| l.text.starts_with("Breath Attack: a breathes on b")) { refused.push("Breath Attack"); }

    // The spell pick reads the recorded rows, which the sight matrix fills: the matrix is sight alone as well.
    let sees = crate::sight::sight_matrix_at(&st, &open, ARC)[2];
    with_row(&mut st, sees);
    let spell = crate::rules::Spell { name: "Probe Bolt".into(), range_in: 18.0, needs_los: true, ..Default::default() };
    if best_spell_target(&statics, &st, 0, &spell, &[true; 4], &[(0, 0)], (Seams { rules_epoch: ARC, ..Seams::default() }, None)) != Some((2, 0)) { refused.push("spell"); }
    assert!(refused.is_empty(), "refused behind the block: {refused:?}");
}
