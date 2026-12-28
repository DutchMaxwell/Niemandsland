//! Only the seats are set. No table probes tell the step which unit will be crossed or struck.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;

const HUMAN: u32 = 1 << 2;
const PRIMARY: &str = "wound_alloc:a:b:crossing_strike";
const SPILL: &str = "wound_alloc:a:b2:blast:0:crossing_strike";
const SPLIT: &str = "blast_split:a:b:crossing_strike";
const DEFEND: &str = "versatile_defense:b:crossing_strike";

fn pick(id: &str, option: &str) -> Input {
    Choice { id: id.into(), option: option.into() }
}

fn asked(step: ActStep, expected: &str, key: &str) -> Vec<String> {
    let ActStep::NeedChoice { id, owner, options, .. } = step else {
        panic!("expected {expected}, got {step:?}")
    };
    assert_eq!((id.as_str(), owner.as_str()), (expected, key));
    options
}

fn survivors(st: &State, target: usize) -> Vec<u16> {
    st.kits[target].iter().map(|kit| kit.weapons[0]).collect()
}

fn done(step: ActStep) -> State {
    let ActStep::Done { state, .. } = step else { panic!("expected Done, got {step:?}") };
    state
}

// One Flying model rushes over b. Its range-zero weapon is not in the normal shooting list.
// Three hits split over two mixed units. The second group is 2" away edge to edge, off the flight path.
fn crossing(system: &str, epoch: u32, seats: u32, defense: bool, picks: Vec<Input>) -> ActStep {
    flight(system, epoch, seats, defense.then_some(false), picks, RUSH, |_, _| {})
}

fn flight(system: &str, epoch: u32, seats: u32, guard_moved: Option<bool>, picks: Vec<Input>, kind: i64, configure: impl Fn(&mut [UnitStatic], &mut State)) -> ActStep {
    let shoot = kind == crate::sim::ADVANCE;
    let gap = if shoot { 3.0 } else { 5.0 };
    let (mut st, mut units) = melee_line(gap, 1, 1, vec![], 3, 1, vec![]);
    let mut list = st.profiles.list.clone();
    for p in &mut list { p.game_system = system.into(); }
    list[0].special_rules.push("Flying".into());
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    for u in &mut units { u.ctx.rules_epoch = epoch; }
    units[0].strafe_shoot = vec![ShootProfile {
        name: "Drop Bombs".into(), strafing: true, rules: vec!["Crossing Strike".into()],
        attacks: 1, count: 1, blast: 3, ..Default::default()
    }];
    if shoot {
        units[0].shoot = vec![ShootProfile { name: "Rifle".into(), range: 24, attacks: 1, count: 1, ..Default::default() }];
    }
    units[3] = units[2].clone();
    units[3].name = "Neighbours".into();
    st.alive[3] = 3;
    st.wounds[3] = vec![1; 3];
    st.kits[3] = st.kits[2].clone();
    Rc::make_mut(&mut st.radii)[3] = vec![0.5 * IN2M; 3];
    st.positions[3] = (0..3).map(|k| [(gap + 3.0) * IN2M, 0.0, (k as f64 + 1.0) * 1.5 * IN2M]).collect();
    if let Some(moved) = guard_moved {
        if moved { st.act_moved_round[2] = st.round; }
        units[2].ctx.guarded = true;
        units[2].ctx.guarded_name = "Versatile Defense";
    }
    configure(&mut units, &mut st);
    let mut input = vec![Begin, Placed { at: vec![[2.0 * gap * IN2M, 0.0, 0.0]], trails: vec![], pose: None, free: false },
        Intent { kind, shoot: shoot.then(|| "b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    input.extend(picks);
    drive_charge_at(Seams { moved_shoot: true, rules_epoch: epoch, human_seats: seats, ..melee_seams() },
        &units, &st, &flat_board(), input, hit_fail_pass)
}

#[test]
fn crossing_blast_lands_on_the_neighbour_for_the_computer_from_199() {
    for sys in ["gff", "aofs"] {
        let old = done(crossing(sys, NEW - 1, HUMAN, false, vec![]));
        assert_eq!((old.alive[2], old.alive[3]), (0, 3));
        let state = done(crossing(sys, NEW, 0, false, vec![]));
        assert_eq!((state.alive[2], state.alive[3]), (1, 2));
    }
}

#[test]
fn crossing_blast_ignores_unopened_picks_and_replays_recorded_answers_from_199() {
    for sys in ["gff", "aofs"] {
        for (epoch, seats, automatic) in [(NEW - 1, HUMAN, (0, 3)), (NEW - 1, 0, (0, 3)), (NEW, 1 << 1, (1, 2)), (NEW, 0, (1, 2))] {
            for option in ["", "b2"] {
                let state = done(crossing(sys, epoch, seats, false, vec![pick(SPLIT, option)]));
                let replay = seats == 0 && epoch == NEW && !option.is_empty();
                assert_eq!((state.alive[2], state.alive[3]), if replay { (2, 1) } else { automatic }, "{sys}: seats {seats}, epoch {epoch}, {option:?}");
            }
        }
    }
}

#[test]
fn crossing_blast_asks_the_owner_for_the_odd_hit_and_the_neighbours_casualties() {
    for sys in ["gff", "aofs"] {
        let run = |p| crossing(sys, NEW, HUMAN, false, p);
        assert_eq!(asked(run(vec![]), SPLIT, "b"), ["b", "b2"]);
        let picks = vec![pick(SPLIT, "b2"), pick(PRIMARY, "slot:2")];
        assert_eq!(asked(run(picks.clone()), SPILL, "b2"), ["slot:0", "slot:1", "slot:2"]);
        let state = done(run([picks, vec![pick(SPILL, "slot:1,slot:2")]].concat()));
        assert_eq!(survivors(&state, 3), [1]);
        assert_eq!(state.alive[2], 2);
    }
}

#[test]
fn crossing_asks_the_crossed_units_owner_for_mixed_casualties() {
    for sys in ["gff", "aofs"] {
        let run = |p| crossing(sys, NEW, HUMAN, false, p);
        assert_eq!(asked(run(vec![pick(SPLIT, "b")]), PRIMARY, "b"), ["slot:0", "slot:1", "slot:2"]);
        let state = done(run(vec![pick(SPLIT, "b"), pick(PRIMARY, "slot:1,slot:2"), pick(SPILL, "slot:1")]));
        assert_eq!(survivors(&state, 2), [1]);
    }
}

#[test]
fn crossing_asks_for_versatile_defense_before_the_roll() {
    for sys in ["gff", "aofs"] {
        asked(flight(sys, NEW, HUMAN, Some(true), vec![], RUSH, |_, _| {}), SPLIT, "b");
        let options = asked(crossing(sys, NEW, HUMAN, true, vec![]), DEFEND, "b");
        for (choice, effect) in [("hit", "-1 to hit"), ("def", "+1 Defense")] {
            assert!(options.iter().any(|o| o == choice));
            let ActStep::NeedChoice { id, lines, .. } = crossing(sys, NEW, HUMAN, true, vec![pick(DEFEND, choice)])
                else { panic!("missing split") };
            assert_eq!(id, SPLIT);
            assert!(lines.iter().any(|l| l.text.contains(effect)));
        }
        let ActStep::Done { lines, .. } = crossing(sys, NEW, 0, true, vec![]) else { panic!("computer") };
        assert_eq!(lines.iter().filter(|l| l.text.contains("Versatile Defense")).count(), 1);
    }
}

#[test]
fn retreating_strike_asks_the_skirmish_targets_owner_after_separation() {
    let (mut st, mut units) = melee_line(6.0, 1, 9, vec![blade(1, 1)], 3, 1, vec![]);
    let mut list = st.profiles.list.clone();
    for p in &mut list { p.game_system = "aofs".into(); }
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    units[0].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
        name: "Retreating Strike".into(), rating: 1, trigger: "post_melee_move".into(),
    }];
    let run = |epoch, seats, answer: Vec<Input>| {
        let mut input = vec![Begin, charge_intent("b")];
        input.extend(answer);
        drive_charge_at(Seams { rules_epoch: epoch, human_seats: seats, ..melee_seams() },
            &units, &st, &flat_board(), input, |_, n| vec![6; n])
    };
    let id = "wound_alloc:a:b:retreating_strike";
    for (epoch, seats) in [(NEW - 1, HUMAN), (NEW, 0)] {
        assert_eq!(survivors(&done(run(epoch, seats, vec![])), 2), [2, 3]);
    }
    assert_eq!(asked(run(NEW, HUMAN, vec![]), id, "b"), ["slot:0", "slot:1", "slot:2"]);
    assert_eq!(survivors(&done(run(NEW, HUMAN, vec![pick(id, "slot:2")])), 2), [1, 2]);
}

#[test]
fn crossing_preserves_the_next_shots_defense_choice_on_the_same_advance() {
    let target = "b";
    let normal = format!("versatile_defense:{target}");
    let run = |mut p: Vec<Input>| {
        p.push(pick(&normal, ""));
        flight("gff", NEW, HUMAN, Some(false), p, crate::sim::ADVANCE, |_, _| {})
    };
    asked(run(vec![]), DEFEND, "b");
    let automatic = [DEFEND, SPLIT, PRIMARY, SPILL].map(|id| pick(id, "auto"));
    asked(run(automatic.to_vec()), &normal, target);
    asked(run(vec![pick(DEFEND, "def"), pick(SPLIT, "b2"), pick(PRIMARY, "slot:0"),
        pick(SPILL, "slot:1,slot:2")]), &normal, target);
}

#[test]
fn crossing_auto_allocate_or_timeout_leaves_the_computers_picks_in_place() {
    let auto = [DEFEND, SPLIT, PRIMARY, SPILL].map(|id| pick(id, "auto"));
    let state = done(crossing("gff", NEW, HUMAN, true, auto.to_vec()));
    let computer = done(crossing("gff", NEW, 0, true, vec![]));
    for unit in [2, 3] {
        assert_eq!(survivors(&state, unit), survivors(&computer, unit));
    }
}

#[test]
fn crossing_reports_the_deadly_landing_to_the_owner_from_199() {
    for epoch in [NEW - 1, NEW] {
        let ActStep::Done { lines, state, .. } = flight("gff", epoch, 0, None, vec![], RUSH, |u, _| u[0].strafe_shoot[0].deadly = 3) else { panic!("landing") };
        assert!(state.alive[2] < 3);
        assert_eq!(lines.iter().filter(|l| l.text.starts_with("Deadly(3):")).count(), usize::from(epoch == NEW));
    }
}

#[test]
fn crossing_spill_uses_the_neighbours_shooting_protection_before_allocating_casualties() {
    for sys in ["gff", "aofs"] {
        let feat = "feat:protection:shoot:b2";
        let run = |answer: &str, extra: Vec<Input>| {
            let mut input = vec![pick(SPLIT, "b2"), pick(PRIMARY, "slot:2"), pick(feat, answer)];
            input.extend(extra);
            flight(sys, NEW, HUMAN, None, input, RUSH, |u, _| u[3].ctx.regen_feat = 5)
        };
        asked(run("", vec![]), feat, "b2");
        let protected = done(run("use", vec![]));
        assert_eq!((protected.alive[3], protected.feats_used[3].len()), (3, 1));
        asked(run("keep", vec![]), SPILL, "b2");
        let exposed = done(run("keep", vec![pick(SPILL, "slot:1,slot:2")]));
        assert_eq!(survivors(&exposed, 3), [1]);
        assert!(exposed.feats_used[3].is_empty());
    }
}

#[test]
fn crossing_spends_each_lent_defense_only_if_the_unit_receives_hits() {
    for sys in ["gff", "aofs"] {
        let run = |epoch, blast, kind| done(flight(sys, epoch, 0, None, vec![], kind, |units, st| {
            if kind == RUSH {
                units[0].strafe_shoot[0].blast = blast;
            } else {
                units[0].strafe_shoot.clear();
                units[0].shoot[0].blast = blast;
            }
            for i in [2, 3] {
                st.buffs[i].push(crate::mods::LiveMod {
                    defense_mod: 1, def_mod: 0, hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, move_mod: 0, range_in: 0,
                    grants_rule: "".into(), scope: "".into(), model: false, attackers: false, once: true, game: false, name: "Shield".into(),
                });
            }
        }));
        let left = |st: State| (st.buffs[2].len(), st.buffs[3].len());
        assert_eq!(left(run(NEW - 1, 3, RUSH)), (1, 1));
        assert_eq!(left(run(NEW, 1, RUSH)), (0, 1), "no spill");
        assert_eq!(left(run(NEW, 3, crate::sim::ADVANCE)), (0, 0), "ordinary shot");
        assert_eq!(left(run(NEW, 3, RUSH)), (0, 0), "both receive hits");
    }
}
