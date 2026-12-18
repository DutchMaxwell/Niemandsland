//! Closest-base measuring for the utility picks (GF/AoF Advanced Rulebook v3.6.0 p.5 Measuring Distances): from
//! `PENDING_EPOCH_CLOSEST_BASE_MEASURING` a utility buff, the Precision Spotter and the artillery reposition pick reach
//! between the closest points of the two units' bases; older records keep the unit-centre distance. Every model here
//! stands on a 0.5" radius base, so a centre distance of R + 0.5" is a base gap of R - 0.5".
//! RED: the picks measured centre to centre on both sides of the gate.
use super::*;
use crate::acts::PENDING_EPOCH_CLOSEST_BASE_MEASURING as CLOSEST;

fn seams(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, ..Seams::default() }
}

fn half_inch_bases(st: &mut State) {
    st.radii = Rc::new(vec![vec![0.5 * IN2M]; st.units()]);
}

/// Whether the bearer "a" at 0" can pick its ally "ah" at `ally_in` (centre), the enemies far away; a 6" friendly buff
/// (no relay waiver, which opens only at the printed 12") with room for every pick, as the bearer is a pick of its own.
fn ally_picked(ally_in: f64, epoch: u32) -> bool {
    let mut st = four_unit_line();
    half_inch_bases(&mut st);
    st.positions = [0.0, ally_in, 40.0, 44.0].iter().map(|x| vec![[x * IN2M, 0.0, 0.0]]).collect();
    let b = UtilityBuff { range_in: 6.0, max_targets: 4, ..ub("Test Buff") };
    utility_targets(&[UnitStatic::default()], &st, 0, &b, seams(epoch), None).contains(&1)
}

/// Spec "Utility buff": an ally 6.5" away by centre and 5.5" by base is available for the 6" buff from the epoch; the
/// epoch below keeps the centre and leaves the ally out. At the epoch a gap of exactly 6" is in reach and 6.5" is not.
#[test]
fn an_ally_within_reach_by_base_is_available_for_the_buff_from_epoch_159() {
    assert!(ally_picked(6.5, CLOSEST), "5.5\" by base is inside the 6\" reach");
    assert!(!ally_picked(6.5, CLOSEST - 1), "older records keep the 6.5\" centre");
    assert!(ally_picked(7.0, CLOSEST), "a 6\" gap is exactly in reach");
    assert!(!ally_picked(7.5, CLOSEST), "a 6.5\" gap exceeds the reach");
}

/// Zero-inch self/unit auras (`range_in == 0.0`, e.g. Rending when Shooting Aura, Thrust in Melee Aura) must not pick
/// another friendly unit just because its base touches the bearer (`range_gap_in == 0.0`) at epoch 159.
#[test]
fn zero_range_aura_does_not_pick_touching_friendly_unit_at_epoch_159() {
    let mut st = four_unit_line();
    half_inch_bases(&mut st);
    // Unit 0 at 0", unit 1 at 1.0" -> 0.5" + 0.5" bases touch (edge gap 0.0", centre dist 1.0").
    st.positions = [0.0, 1.0, 40.0, 44.0].iter().map(|x| vec![[x * IN2M, 0.0, 0.0]]).collect();
    let zero_aura = UtilityBuff { range_in: 0.0, max_targets: 4, ..ub("Rending when Shooting Aura") };
    let statics = vec![UnitStatic::default()];
    assert_eq!(
        utility_targets(&statics, &st, 0, &zero_aura, seams(CLOSEST), None),
        vec![0],
        "touching friendly neighbor must not be picked by a 0\" aura at epoch 159"
    );
    // Joined hero 1 touching its host 0: hero is attached so only host 0 is a candidate; 0" aura must not pick host 0.
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    let s159 = Seams { hero_attach: true, rules_epoch: CLOSEST, ..Seams::default() };
    let s158 = Seams { hero_attach: true, rules_epoch: CLOSEST - 1, ..Seams::default() };
    assert_eq!(utility_targets(&statics, &st, 1, &zero_aura, s158, None), Vec::<usize>::new());
    assert_eq!(
        utility_targets(&statics, &st, 1, &zero_aura, s159, None),
        Vec::<usize>::new(),
        "joined hero 0\" aura must not pick its touching host via utility_targets at epoch 159"
    );
}

/// Spec "Precision Spotter": the table asks the core for the explicit picks where the chain stands before it moves
/// (`spot_targets`); an enemy 30.5" from the 30" spotter by centre and 29.5" by base is offered from the epoch and not
/// below it.
#[test]
fn an_enemy_within_reach_by_base_is_a_spotter_pick_from_epoch_159() {
    let mut st = four_unit_line();
    half_inch_bases(&mut st);
    st.positions = [0.0, 2.0, 30.5, 45.0].iter().map(|x| vec![[x * IN2M, 0.0, 0.0]]).collect();
    let mut statics = vec![UnitStatic::default()];
    statics[0].utility_buffs = vec![UtilityBuff {
        bonus: "per_removed_marker".into(),
        markers: 1,
        place_roll: 4,
        range_in: 30.0,
        target: "enemy".into(),
        ..ub("Precision Spotter")
    }];
    let picks = |epoch: u32| spot_targets(&statics, &st, 0, seams(epoch), None);
    assert_eq!(picks(CLOSEST), [(0, vec![2])], "29.5\" by base is inside the 30\" reach");
    assert_eq!(picks(CLOSEST - 1), [(0, vec![])], "older records keep the 30.5\" centre");
}

/// Spec "Artillery reposition pick": the only artillery stands 6.5" from the bearer by centre and 5.5" by base, so the
/// 6" pick selects it before it moves from the epoch; the epoch below keeps the centre and leaves it in place.
#[test]
fn artillery_within_reach_by_base_is_repositioned_from_epoch_159() {
    let terrain = crate::terrain::Terrain::default();
    let run = |epoch: u32| {
        let (mut st, statics) = reposition_line();
        half_inch_bases(&mut st);
        st.positions[1] = vec![[6.5 * IN2M, 0.0, 0.0]];
        let (mut tray, mut rng) = (Tray::seeded(7), crate::rng::GodotRng::new(0));
        let (next, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &reposition_action(), &terrain, seams(epoch), &mut rng, &mut tray,
        )
        .unwrap();
        next.positions[1][0][0] / IN2M
    };
    assert!(run(CLOSEST) > 6.5 + 1e-6, "5.5\" by base is inside the 6\" pick: g at {}", run(CLOSEST));
    assert!((run(CLOSEST - 1) - 6.5).abs() < 1e-9, "older records keep the 6.5\" centre: g at {}", run(CLOSEST - 1));
}
