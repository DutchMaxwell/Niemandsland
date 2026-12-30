//! AoF: Regiments: a block set down by Ethereal or Teleport takes its front along, so what comes after is measured
//! from where it stands now (Advanced Rules v3.6.1, Unit Facing and Formation, pp.5-6).
use super::*;
use crate::io::Action;
use crate::sim::CHARGE;

const IN: f64 = INCHES_TO_METERS;
/// The block's front edge in `line`, world Z.
const FRONT: f64 = 0.1125;

/// `line` with Ethereal and the enemy "b" `foe_in` inches ahead of the block's front.
fn facing(foe_in: f64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = line();
    statics[0].teleport = Some(crate::unit::TeleportSpec { name: "Ethereal".into(), standalone_reposition: false });
    let z = FRONT + foe_in * IN + 0.0125;
    st.positions[2] = vec![[0.2875, 0.0, z], [0.3125, 0.0, z]];
    st.regiment[2] = Some(RegimentPose { facing_rad: std::f64::consts::PI, anchor: [0.3, 0.0, z - 0.0125], frontage: 2, start_models: 2 });
    (st, statics)
}

/// The block set down `north` inches by the placement before the attack.
fn set_down(st: &State, statics: &[UnitStatic], epoch: u32, north: f64) -> State {
    let mut next = st.clone();
    let from = crate::geom::centre(&next.positions[0]);
    let to = Some([f64::from(from[0]), f64::from(from[2]) + north * IN]);
    let act = Action { kind: ADVANCE, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false,
        split: None, traced: None, teleport: to };
    assert!(crate::sim::teleport_beat(statics, &mut next, 0, &act, seams(epoch), None, crate::sim::Cover::Board(&table())));
    next
}

#[test]
fn a_placed_block_takes_its_front_along() {
    for (epoch, front_in) in [(BLOCK, 6.0), (BLOCK - 1, 0.0)] {
        let (st, statics) = facing(20.0);
        let after = set_down(&st, &statics, epoch, 6.0);
        let (old, new) = (st.regiment[0].unwrap(), after.regiment[0].unwrap());
        assert!((new.anchor[2] - old.anchor[2] - front_in * IN).abs() < 1e-6, "{epoch}: {:?}", new.anchor);
        assert!((new.anchor[0] - old.anchor[0]).abs() < 1e-6 && new.facing_rad == old.facing_rad, "{epoch}");
        for u in [0, 1] {   // the models, the joined Hero among them, move at every epoch
            for (p, q) in st.positions[u].iter().zip(&after.positions[u]) {
                assert!((q[2] - p[2] - 6.0 * IN).abs() < 1e-6, "{epoch}: unit {u}");
            }
        }
    }
}

#[test]
fn a_walk_after_a_placement_starts_at_the_new_front() {
    let (st, statics) = facing(30.0);
    let after = set_down(&st, &statics, BLOCK, 6.0);
    let at: Vec<[f64; 3]> = after.positions[0].iter().chain(&after.positions[1]).map(|p| [p[0], p[1], p[2] + 5.0 * IN]).collect();
    let pose = BlockPose { anchor: [0.3, 0.0, FRONT + 11.0 * IN], facing_rad: 0.0, ranks: None, walk: None };
    let drop = Drop { mode: ADVANCE, placed: at, pose: Some(pose), ..Default::default() };
    let check = check_move(&statics, &after, 0, seams(BLOCK), &table(), &drop, true);
    assert!(matches!(check, Check::Ok { .. }), "{check:?}");
}

/// A charge after the placement: how many inches short of the enemy's front the block's front ends.
fn short_of(foe_in: f64, north: f64) -> (f64, Vec<String>) {
    let epoch = crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN;   // a computer's block charges in as a block from here
    let (st, statics) = facing(foe_in);
    let after = set_down(&st, &statics, epoch, north);
    let live = crate::plan::table_step_seams(seams(epoch));
    let charge = Input::Intent { kind: CHARGE, shoot: None, charge: Some("b".into()), split: None, teleport: None,
        no_step: true, no_defender_step: true };
    let mut inputs = vec![Input::Begin, charge];
    for _ in 0..48 {
        match step_activation(&statics, &after, "a", &table(), live, &inputs, true) {
            ActStep::NeedRoll { faces, .. } => inputs.push(Input::Faces(vec![1; faces])),
            other => {
                let (end, lines, _) = done(other);
                let gap = (FRONT + foe_in * IN - end.regiment[0].unwrap().anchor[2]) / IN;
                return (gap, lines.into_iter().map(|l| l.text).collect());
            }
        }
    }
    panic!("the charge did not settle: {inputs:?}")
}

#[test]
fn a_charge_after_a_placement_is_measured_from_the_new_front() {
    let (near, said) = short_of(16.0, 6.0);   // 16" from where it stood, 10" from where it was set down
    assert!(near < 1.0, "in reach only from the new place, ended {near:.1}\" short: {said:?}");
    let (far, said) = short_of(8.0, -6.0);    // 8" from where it stood, 14" from where it was set down
    assert!(far > 1.0, "in reach only from the old place, ended {far:.1}\" short: {said:?}");
}
