//! `EPOCH_125_SHROUD_SIGHT_LIVE`: Ranged Shrouding (army books 3.6.1) holds only "as long as they haven't activated and
//! moved during their activation this round". The shooters' reach (`sighted_profiles_of`, `cut_out_of_reach`) read the
//! static stamp, so a moved shrouded target still cut a 24" rifle to 20". RED: `sight_def` returning the static Ctx -> the
//! moved target at 125 still sights 0 models.
use super::*;
use crate::acts::{EPOCH_124_SHRED_STACKS, EPOCH_125_SHROUD_SIGHT_LIVE};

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
    assert_eq!(rifle_attacks(true, EPOCH_124_SHRED_STACKS), 0, "at 124 the static stamp cuts it, byte-exact");
}

/// Row W1.4b, the most-models leg: b's own profile carries Ranged Shrouding and its one model is joined by a living hero
/// "bh" without it (1 of 2 is no strict majority), b unmoved. RED: `sight_def` porting only the moved gate -> the reach
/// stays cut at 125 while `ctx_live` clears the volley's save stamp.
fn shrouded_with_plain_hero() -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = shrouded_line(false);
    let mut lst = st.profiles.list.clone();
    lst[2].special_rules = vec!["Ranged Shrouding".into()];
    lst[3].special_rules = vec![];
    st.profiles = Rc::new(Profiles { list: lst, index: HashMap::new() });
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    st.positions[3] = vec![[25.0 * IN2M, 0.0, 0.0]];
    (st, statics)
}

#[test]
fn a_shrouded_host_whose_live_majority_lacks_the_rule_no_longer_cuts_the_reach_from_125() {
    for (epoch, attacks) in [(EPOCH_125_SHROUD_SIGHT_LIVE, 2), (EPOCH_124_SHRED_STACKS, 0)] {
        let (st, statics) = shrouded_with_plain_hero();
        let mut sc = Scratch { rules_epoch: epoch, ..Default::default() };
        sighted_profiles_of(&statics[0], &st, &statics, 0, 2, &[], 22.0, true, &mut sc);
        assert_eq!(sc.attacks.first().copied(), Some(attacks), "epoch {epoch}");
        let seams = Seams { rules_epoch: epoch, sighting: true, ..Seams::default() };
        assert_eq!(cut_out_of_reach(&statics, &st, 0, 2, seams, |_| 22.0), attacks == 0, "cut, epoch {epoch}");
        let live = ctx_live(statics[2].ctx, &statics, &st, 2, false, epoch);
        assert!(!live.ranged_shrouding, "the volley's save Ctx already clears it (epoch {epoch})");
    }
}

#[test]
fn the_volley_cut_follows_the_same_gate() {
    for (moved, epoch, cut) in [(true, EPOCH_125_SHROUD_SIGHT_LIVE, false), (false, EPOCH_125_SHROUD_SIGHT_LIVE, true),
        (true, EPOCH_124_SHRED_STACKS, true)] {
        let (st, statics) = shrouded_line(moved);
        let seams = Seams { rules_epoch: epoch, sighting: true, ..Seams::default() };
        assert_eq!(cut_out_of_reach(&statics, &st, 0, 2, seams, |_| 22.0), cut, "moved {moved} epoch {epoch}");
    }
}

/// DOOR-R: `shoot_reach` answers the reach the volley's own gate measures - the same `sight_def` live gates (moved this
/// round, epoch 124 byte-exact), the Aircraft cut before the shrouding, and the shooter's Royal Legion bonus from 73.
#[test]
fn the_reach_door_reads_the_volley_gate() {
    for (moved, epoch, reach, shroud) in [(true, EPOCH_125_SHROUD_SIGHT_LIVE, 24.0, ""),
        (false, EPOCH_125_SHROUD_SIGHT_LIVE, 20.0, "Ranged Shrouding"), (true, EPOCH_124_SHRED_STACKS, 20.0, "Ranged Shrouding")] {
        let (st, statics) = shrouded_line(moved);
        let r = shoot_reach(&statics, &st, Some(0), Some(2), 24.0, false, epoch);
        assert_eq!((r.reach_in, r.shroud, r.aircraft_cut_in, r.bonus_in), (reach, shroud, 0.0, 0.0), "moved {moved} epoch {epoch}");
    }
    let (mut st, mut statics) = shrouded_line(false);
    st.aircraft[2] = true;
    statics[0].royal_legion_range_in = 4.0;
    let r = shoot_reach(&statics, &st, Some(0), Some(2), 28.0, false, EPOCH_125_SHROUD_SIGHT_LIVE);
    assert_eq!((r.reach_in, r.aircraft_cut_in, r.bonus_in), (12.0, 12.0, 4.0), "28 - 12 = 16, shrouded -4 = 12");
    assert_eq!(shoot_reach(&statics, &st, Some(0), Some(2), 17.0, true, EPOCH_125_SHROUD_SIGHT_LIVE).reach_in, 6.0, "17 + 4 - 12 = 9, -4 floored at 6");
    let r = shoot_reach(&statics, &st, Some(0), None, 13.5, true, crate::acts::EPOCH_73_V36 - 1);
    assert_eq!((r.reach_in, r.bonus_in, r.shroud), (13.5, 0.0, ""), "no target: the range as given; below 73 no bonus");
}

/// DOOR-I: `indirect_sight_waiver` reads the profile flags the volley's sight seam reads - Indirect, the entry's
/// `ignores_los`, the 3.6 needs-Hold stamp - over the shooter alone or its joined heroes too (the members given).
#[test]
fn the_indirect_door_reads_the_volley_waiver() {
    let (_, mut statics) = shrouded_line(false);
    let w = |s: &[UnitStatic], held: bool, chain: bool| indirect_sight_waiver(if chain { &s[..2] } else { &s[..1] }, held);
    assert!(!w(&statics, true, true), "a plain rifle never waives the sight test");
    statics[0].shoot[0].indirect = true;
    assert!(w(&statics, true, false) && w(&statics, false, false), "Indirect, no needs-Hold stamp: held or not");
    statics[0].shoot[0].indirect_los_needs_hold = true;
    assert!(w(&statics, true, false) && !w(&statics, false, false), "3.6 needs-Hold: only a held shooter");
    statics[0].shoot[0].indirect_ignores_los = Some(false);
    assert!(!w(&statics, true, false), "the entry's ignores_los false keeps the sight test");
    statics[0].shoot[0] = ShootProfile { name: "rifle".into(), attacks: 2, count: 1, range: 24, ..Default::default() };
    statics[1].shoot = vec![ShootProfile { name: "mortar".into(), attacks: 1, count: 1, range: 30, indirect: true, ..Default::default() }];
    assert!(w(&statics, false, true) && !w(&statics, false, false), "a joined hero's mortar counts only with the chain");
}

fn darkborn_reaches(epoch: u32, carriers: i64, hero: i64, moved: bool, enhanced: bool, active: bool) -> f64 {
    let mut reg = crate::rules::Registries::new(&repo_root());
    let (mut st, mut statics) = shrouded_with_plain_hero();
    let mut list = st.profiles.list.clone();
    let p = &mut list[2];
    p.game_system = "gf".into();
    p.faction_folder = "dark_brothers".into();
    p.special_rules = vec!["Darkborn".into()];
    if enhanced { p.special_rules.push("Enhanced Darkborn".into()); }
    // Start tied for the hero-loss case so the live check must restore the penalty.
    p.model_count = if hero == 0 { 1 } else { 2 };
    let initial = epoch >= 153 && p.model_count == 2;
    p.attached_hero_rules = vec![vec!["Hero".into()]];
    statics[2] = UnitStatic::build_for(&mut reg, p, epoch);
    st.shroud[2] = crate::unit::capture_reads_for_epoch(&mut reg, p, epoch).shroud;
    assert_eq!(statics[2].ctx.ranged_shrouding, initial, "profile shot at {epoch}");
    assert_eq!(st.shroud[2].is_some(), initial, "profile charge at {epoch}");
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st.alive[2], st.alive[3]) = (carriers, hero);
    if moved { st.act_moved_round[2] = st.round; }
    let shot = shoot_reach(&statics, &st, Some(0), Some(2), 12.0, false, epoch);
    let charge = crate::activation::charge_vs(&statics, &st, 0, 2, 12.0, epoch);
    assert_eq!(shot.shroud, if active { "Darkborn" } else { "" });
    assert_eq!((shot.reach_in, charge.charge_band), if active { (8.0, 10.0) } else { (12.0, 12.0) },
        "epoch {epoch}, carriers {carriers}, hero {hero}, moved {moved}, enhanced {enhanced}");
    assert_eq!(ctx_live(statics[2].ctx, &statics, &st, 2, false, epoch).ranged_shrouding, active);
    assert_eq!(crate::gate::melee_shroud_charge_in(7.0, &st, &statics, 2), if active { 6.0 } else { 7.0 });
    shot.reach_in
}

#[test]
fn darkborn_majority_with_plain_hero() {
    darkborn_reaches(153, 2, 1, false, false, true);
}

#[test]
fn darkborn_carrier_loss_leaves_a_tie() {
    darkborn_reaches(153, 1, 1, false, false, false);
}

#[test]
fn darkborn_hero_loss_restores_both_penalties() {
    darkborn_reaches(153, 1, 0, false, false, true);
}

#[test]
fn darkborn_movement_ends_both_penalties() {
    darkborn_reaches(153, 2, 1, true, false, false);
}

#[test]
fn darkborn_enhancement_waives_movement_only() {
    darkborn_reaches(153, 2, 1, true, true, true);
    darkborn_reaches(153, 1, 1, true, true, false);
}

/// Release pin: a Darkborn unit with a plain joined hero (most models carry the rule) keeps both reach penalties
/// at 153 and at the live epoch; 152 keeps the all-models gate.
#[test]
fn darkborn_majority_is_live_from_epoch_153_and_all_models_at_152() {
    use crate::acts::EPOCH_153_DARKBORN_MAJORITY;
    assert_eq!(darkborn_reaches(EPOCH_153_DARKBORN_MAJORITY - 1, 2, 1, false, false, false), 12.0, "152 keeps the all-models gate");
    assert_eq!(darkborn_reaches(EPOCH_153_DARKBORN_MAJORITY, 2, 1, false, false, true), 8.0, "153 shrouds the shooting reach by 4 inches");
    assert_eq!(darkborn_reaches(crate::acts::CURRENT_RULES_EPOCH, 2, 1, false, false, true), 8.0, "the live epoch ships it");
}

#[test]
fn darkborn_earlier_recordings_keep_the_all_models_gate() {
    for epoch in [143, 152] {
        darkborn_reaches(epoch, 2, 1, false, false, false);
    }
}
