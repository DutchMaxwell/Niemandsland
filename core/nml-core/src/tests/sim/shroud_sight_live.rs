//! `EPOCH_125_SHROUD_SIGHT_LIVE`: Ranged Shrouding (army books 3.6.1) holds only "as long as they haven't activated and
//! moved during their activation this round". The shooters' reach (`sighted_profiles_of`, `cut_out_of_reach`) read the
//! static stamp, so a moved shrouded target still cut a 24" rifle to 20". RED: `sight_def` returning the static Ctx -> the
//! moved target at 125 still sights 0 models.
use super::*;
use crate::acts::{EPOCH_123_PLACE_NO_STACK, EPOCH_125_SHROUD_SIGHT_LIVE};

/// "a" (one model, a 24" rifle) and "b" (one model, Ranged Shrouding -4" min 6", unmoved-gated) 24" apart centre to centre
/// (22" between the 1"-radius bases); no joined heroes. `moved`: b activated and moved this round.
fn shrouded_line(moved: bool) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let r = &*st.roster;
    let index = r.keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys: r.keys.clone(), index, profile: vec![0, 1, 2, 3] });
    let one = st.profiles.list[0].clone();
    st.profiles = Rc::new(Profiles { list: vec![one; 4], index: HashMap::new() });
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.positions[1] = vec![[0.0, 0.0, 20.0 * IN2M]];
    st.positions[3] = vec![[24.0 * IN2M, 0.0, 20.0 * IN2M]];
    st.positions[2] = vec![[24.0 * IN2M, 0.0, 0.0]];
    st.round = 2;
    st.act_moved_round[2] = if moved { 2 } else { 1 };
    let mut a = UnitStatic { name: "a".into(), model_count: 1, ..Default::default() };
    a.shoot = vec![ShootProfile { name: "rifle".into(), attacks: 2, count: 1, range: 24, ..Default::default() }];
    let mut b = UnitStatic { name: "b".into(), model_count: 1, ..Default::default() };
    (b.ctx.ranged_shrouding, b.ctx.ranged_shroud_unmoved) = (true, true);
    (b.ctx.ranged_shroud_penalty_in, b.ctx.ranged_shroud_floor_in) = (4.0, 6.0);
    let plain = |n: &str| UnitStatic { name: n.into(), model_count: 1, ..Default::default() };
    (st, vec![a, plain("ah"), b, plain("bh")])
}

fn rifle_attacks(moved: bool, epoch: u32) -> i64 {
    let (st, statics) = shrouded_line(moved);
    let mut sc = Scratch { rules_epoch: epoch, ..Default::default() };
    sighted_profiles_of(&statics[0], &st, &statics, 0, 2, &[], 22.0, true, &mut sc);
    assert_eq!(sc.keep, vec![0], "the rifle is in range on its printed 24\"");
    sc.attacks[0]
}

#[test]
fn a_moved_shrouded_target_no_longer_cuts_the_reach_from_125() {
    assert_eq!(rifle_attacks(true, EPOCH_125_SHROUD_SIGHT_LIVE), 2, "moved: no shrouding, the rifle reaches 22\"");
    assert_eq!(rifle_attacks(false, EPOCH_125_SHROUD_SIGHT_LIVE), 0, "unmoved: shrouded to 20\", out of reach");
    assert_eq!(rifle_attacks(true, EPOCH_123_PLACE_NO_STACK), 0, "below 125 the static stamp cuts it, byte-exact");
}

#[test]
fn the_volley_cut_follows_the_same_gate() {
    for (moved, epoch, cut) in [(true, EPOCH_125_SHROUD_SIGHT_LIVE, false), (false, EPOCH_125_SHROUD_SIGHT_LIVE, true),
        (true, EPOCH_123_PLACE_NO_STACK, true)] {
        let (st, statics) = shrouded_line(moved);
        let seams = Seams { rules_epoch: epoch, sighting: true, ..Seams::default() };
        assert_eq!(cut_out_of_reach(&statics, &st, 0, 2, seams, |_| 22.0), cut, "moved {moved} epoch {epoch}");
    }
}
