//! One charge can land wounds twice on a unit for the same reason: Impact and Heavy Impact, or Retaliate and Deathstrike after the
//! Counter strikes and after the strike back. Each landing is its own question, and each question names the wounds to place.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;

const BOTH: u32 = 1 << 1 | 1 << 2;
const IMPACT: &str = "wound_alloc:a:b:melee:impact";
const RETALIATE: &str = "wound_alloc:a:b:melee:retaliate";
const DEATHSTRIKE: &str = "wound_alloc:a:b:melee:deathstrike";

fn pick(id: &str, option: &str) -> Input {
    Choice { id: id.into(), option: option.into() }
}

fn killed(st: &State, u: usize, n: u16) -> Vec<u16> {
    (1..=n).filter(|w| !st.kits[u].iter().any(|k| k.weapons[0] == *w)).collect()
}

/// Eight models of `b`, all different, get two wounds twice from the charge of `a`; `answers` follow the charge.
fn twice(id: &str, epoch: u32, seats: u32, answers: &[(&str, &str)]) -> ActStep {
    twice_on(id, epoch, seats, answers, |_| {})
}

fn twice_on(id: &str, epoch: u32, seats: u32, answers: &[(&str, &str)], configure: impl Fn(&mut State)) -> ActStep {
    let mut counter = blade(2, 1);
    counter.counter = true;
    counter.counter_strikes_first = Some(true);
    let reaction = id != IMPACT;
    let (mut st, mut units) = melee_line(6.0, if reaction { 6 } else { 2 }, 1, vec![], 8, 1, if reaction { vec![counter, blade(2, 1)] } else { vec![] });
    for u in &mut units { u.ctx.rules_epoch = epoch; }
    match id {
        IMPACT => (units[0].ctx.impact, units[0].ctx.heavy_impact) = (1, 1),
        RETALIATE => units[0].ctx.retaliate_hits_per_wound = 1,
        _ => units[0].ctx.death_hits_per_kill = 1,
    }
    configure(&mut st);
    let mut t = vec![Begin, charge_intent("b")];
    t.extend(answers.iter().map(|(n, option)| pick(&format!("{id}{n}"), option)));
    drive_charge_at(Seams { human_seats: seats, rules_epoch: epoch, ..melee_seams() }, &units, &st, &flat_board(), t, hit_fail_pass)
}

#[test]
fn each_landing_of_one_charge_is_its_own_question_from_199() {
    for id in [IMPACT, RETALIATE, DEATHSTRIKE] {
        // The table offers the plain id only. A question the player leaves to the game is not offered again: no entry at all.
        for first in [Some("slot:1,slot:2"), None] {
            let mut answers: Vec<(&str, &str)> = first.map(|o| ("", o)).into_iter().collect();
            let step = twice(id, NEW, BOTH, &answers);
            let ActStep::NeedChoice { id: asked, owner, options, wounds, .. } = step else { panic!("{id}, first {first:?}: {step:?}") };
            assert_eq!((asked, owner.as_str(), wounds), (format!("{id}:1"), "b", 2), "{id}, first {first:?}");
            let mut fallen: Vec<u16> = (0..8).filter(|s| !options.contains(&format!("slot:{s}"))).map(|s| s + 1).collect();
            assert_eq!(fallen.len(), 2, "{id}, first {first:?}: only living models are offered, {options:?}");
            assert!(first.is_none() || fallen == [2, 3], "{id}: {fallen:?}");

            answers.push((":1", "slot:3,slot:4"));
            let step = twice(id, NEW, BOTH, &answers);
            let ActStep::Done { state, .. } = step else { panic!("{id}, first {first:?}: {step:?}") };
            fallen.extend([4, 5]);
            fallen.sort();
            assert_eq!(killed(&state, 2, 8), fallen, "{id}, first {first:?}");
        }
    }
}

#[test]
fn both_landings_left_to_the_game_fall_as_the_computers() {
    for id in [IMPACT, RETALIATE, DEATHSTRIKE] {
        let left = twice(id, NEW, BOTH, &[(":1", "auto")]);
        let computer = twice(id, NEW, 0, &[]);
        let (ActStep::Done { state: left, .. }, ActStep::Done { state: computer, .. }) = (left, computer) else { panic!("{id}: a question is open") };
        assert_eq!(killed(&left, 2, 8).len(), 4, "{id}");
        assert_eq!(left.kits[2], computer.kits[2], "{id}");
    }
}

/// AoF: Regiments Advanced Rules v3.6.1 p. 9: the casualties come from the back row, nobody picks them.
#[test]
fn the_core_opens_no_question_for_a_regiment() {
    let block = |st: &mut State| {
        let mut list = st.profiles.list.clone();
        for p in &mut list { p.game_system = "aofr".into(); }
        st.profiles = Rc::new(Profiles { list, index: Default::default() });
        st.regiment = vec![None; 4];
        st.regiment[2] = Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: st.positions[2][0], frontage: 8, start_models: 8 });
        assert!(crate::regiment::block(st, 2).is_some());
    };
    for id in [IMPACT, RETALIATE, DEATHSTRIKE] {
        let step = twice_on(id, NEW, BOTH, &[], block);
        let ActStep::Done { state, .. } = step else { panic!("{id}: {step:?}") };
        assert_eq!(killed(&state, 2, 8).len(), 4, "{id}");
    }
}

#[test]
fn below_199_the_second_landing_reads_the_first_answer() {
    for id in [IMPACT, RETALIATE, DEATHSTRIKE] {
        let step = twice(id, NEW - 1, BOTH, &[("", "slot:1,slot:2")]);
        let ActStep::Refused { reason, .. } = step else { panic!("{id}: {step:?}") };
        assert_eq!(reason, format!("slot:1 is not an option of {id}"));
        assert!(matches!(twice(id, NEW - 1, BOTH, &[]), ActStep::Done { .. }), "{id}");
    }
}

#[test]
fn a_wound_question_counts_what_is_left_after_the_ignore_rolls() {
    let id = "wound_alloc:a:b:melee:strike";
    // Attacks of a plain and of a Deadly(3) weapon; each roll against wounds ignores one.
    for (plain, deadly, regenerates, want) in [(4, 0, false, 4), (4, 0, true, 3), (0, 4, false, 4), (0, 4, true, 4), (3, 2, false, 5), (3, 2, true, 4)] {
        let weapons = [(plain, 0), (deadly, 3)].into_iter().filter(|w| w.0 > 0).map(|(n, x)| ShootProfile { deadly: x, ..blade(n, 1) }).collect();
        let (st, mut units) = melee_line(6.0, 1, 1, weapons, 5, 3, vec![]);
        // Every Deadly wound is placed before its ignore rolls, so all four of them are (GF and AoF Core Rules v3.6.1 p. 1-2).
        units[2].ctx.playtest_rules = true;
        if regenerates { (units[2].ctx.regeneration, units[2].ctx.regen_target) = (true, 5); }
        let dice = |kind: &str, n: usize| match kind {
            "defense" => vec![1; n],
            "regeneration" => (0..n).map(|k| if k == 0 { 6 } else { 1 }).collect(),
            _ => vec![6; n],
        };
        let step = drive_charge(&units, &st, &flat_board(), vec![Begin, charge_intent("b"), pick(id, "")], dice);
        let ActStep::NeedChoice { id: asked, wounds, deadly: lots, .. } = step else { panic!("{plain} plain, {deadly} Deadly: {step:?}") };
        assert_eq!((asked.as_str(), wounds), (id, want), "{plain} plain, {deadly} Deadly, Regeneration {regenerates}");
        // The question names the damage of each Deadly wound; the ignored one is missing in its own wound only.
        let less = (regenerates && deadly > 0 && plain == 0) as i64;
        assert_eq!((lots.len() as i64, lots.iter().sum::<i64>()), (deadly, deadly * 3 - less), "{plain} plain, {deadly} Deadly, Regeneration {regenerates}");
    }
}
