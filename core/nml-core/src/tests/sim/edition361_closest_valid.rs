//! Lead ruling R1 (army books 3.6.1 "the closest valid target"): the closest enemy among those that are VALID targets of THIS
//! attack - a shot: in line of sight and in range of the firing weapon; a charge: inside the charge band. A nearer enemy that
//! is out of sight or out of range does not take the "closest" away. RED: `closest_valid_target` ignoring `valid` (the old
//! Instinctive reading) -> the hidden / far-out nearer enemy makes the target "not closest".
use super::*;

/// Shooter "a" (unit 0) at 0", target "b" (unit 2) at 20", a second enemy "bh" (unit 3, made a unit of its own) at 10".
fn line() -> State {
    let mut st = four_unit_line();
    Rc::make_mut(&mut st.attached)[2].clear();
    Rc::make_mut(&mut st.attached_to)[3] = None;
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.positions[2] = vec![[20.0 * IN2M, 0.0, 0.0]];
    st.positions[3] = vec![[10.0 * IN2M, 0.0, 0.0]];
    st
}

fn closest(st: &State, range_in: f64) -> bool {
    closest_valid_target(st, 0, 2, Seams::default().rules_epoch, |e| valid_shot_target(st, 0, e, range_in, Seams::default().rules_epoch))
}

#[test]
fn a_nearer_valid_enemy_takes_the_closest_away() {
    assert!(!closest(&line(), 24.0), "the 10\" enemy is in sight and in range: the 20\" target is not the closest");
}

#[test]
fn a_nearer_enemy_out_of_sight_or_range_does_not() {
    let mut hidden = line();
    hidden.los[0] = Some(Rc::new(std::collections::HashMap::from([("bh".to_string(), false)])));
    hidden.rebuild_sees();
    assert!(closest(&hidden, 24.0), "out of sight: not a valid target");
    let mut far = line();
    far.positions[3] = vec![[10.0 * IN2M, 0.0, 0.0]];
    assert!(closest(&far, 8.0) || !valid_shot_target(&far, 0, 3, 8.0, Seams::default().rules_epoch), "8\" range: the 10\" enemy is out of range");
    assert!(!valid_shot_target(&far, 0, 3, 8.0, Seams::default().rules_epoch), "the 10\" enemy (1\" bases) is beyond an 8\" weapon");
    assert!(closest(&far, 8.0), "out of range: not a valid target, the target stays the closest valid one");
}
