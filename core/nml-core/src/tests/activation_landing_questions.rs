//! One charge can land wounds twice on a unit for the same reason: Impact and Heavy Impact, or Retaliate and Deathstrike after the
//! Counter strikes and after the strike back. Each landing is its own question, and each question names the wounds to place.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;

const BOTH: u32 = 1 << 1 | 1 << 2;

fn pick(id: &str, option: &str) -> Input {
    Choice { id: id.into(), option: option.into() }
}

fn killed(st: &State, u: usize, n: u16) -> Vec<u16> {
    (1..=n).filter(|w| !st.kits[u].iter().any(|k| k.weapons[0] == *w)).collect()
}

/// Eight models of `b`, all different, get two wounds twice from the charge of `a`; `answers` follow the charge.
fn twice(what: &str, epoch: u32, seats: u32, answers: &[(&str, &str)]) -> (String, ActStep) {
    let mut counter = blade(2, 1);
    counter.counter = true;
    counter.counter_strikes_first = Some(true);
    let reaction = what != "impact";
    let (st, mut units) = melee_line(6.0, if reaction { 6 } else { 2 }, 1, vec![], 8, 1, if reaction { vec![counter, blade(2, 1)] } else { vec![] });
    for u in &mut units { u.ctx.rules_epoch = epoch; }
    match what {
        "impact" => (units[0].ctx.impact, units[0].ctx.heavy_impact) = (1, 1),
        "retaliate" => units[0].ctx.retaliate_hits_per_wound = 1,
        _ => units[0].ctx.death_hits_per_kill = 1,
    }
    let id = format!("wound_alloc:a:b:melee:{what}");
    let mut t = vec![Begin, charge_intent("b")];
    t.extend(answers.iter().map(|(n, option)| pick(&format!("{id}{n}"), option)));
    let step = drive_charge_at(Seams { human_seats: seats, rules_epoch: epoch, ..melee_seams() }, &units, &st, &flat_board(), t, hit_fail_pass);
    (id, step)
}

#[test]
fn each_landing_of_one_charge_is_its_own_question_from_199() {
    for what in ["impact", "retaliate", "deathstrike"] {
        // The table offers the plain id only. A question the player leaves to the game is not offered again: no entry at all.
        for first in [Some("slot:1,slot:2"), None] {
            let mut answers: Vec<(&str, &str)> = first.map(|o| ("", o)).into_iter().collect();
            let (id, step) = twice(what, NEW, BOTH, &answers);
            let ActStep::NeedChoice { id: asked, owner, options, wounds, .. } = step else { panic!("{what}, first {first:?}: {step:?}") };
            assert_eq!((asked, owner.as_str(), wounds), (format!("{id}:1"), "b", 2), "{what}, first {first:?}");
            let mut fallen: Vec<u16> = (0..8).filter(|s| !options.contains(&format!("slot:{s}"))).map(|s| s + 1).collect();
            assert_eq!(fallen.len(), 2, "{what}, first {first:?}: only living models are offered, {options:?}");
            assert!(first.is_none() || fallen == [2, 3], "{what}: {fallen:?}");

            answers.push((":1", "slot:3,slot:4"));
            let (_, step) = twice(what, NEW, BOTH, &answers);
            let ActStep::Done { state, .. } = step else { panic!("{what}, first {first:?}: {step:?}") };
            fallen.extend([4, 5]);
            fallen.sort();
            assert_eq!(killed(&state, 2, 8), fallen, "{what}, first {first:?}");
        }
    }
}

#[test]
fn both_landings_left_to_the_game_fall_as_the_computers() {
    for what in ["impact", "retaliate", "deathstrike"] {
        let (_, left) = twice(what, NEW, BOTH, &[(":1", "auto")]);
        let (_, computer) = twice(what, NEW, 0, &[]);
        let (ActStep::Done { state: left, .. }, ActStep::Done { state: computer, .. }) = (left, computer) else { panic!("{what}: a question is open") };
        assert_eq!(killed(&left, 2, 8).len(), 4, "{what}");
        assert_eq!(left.kits[2], computer.kits[2], "{what}");
    }
}

#[test]
fn below_199_the_second_landing_reads_the_first_answer() {
    for what in ["impact", "retaliate", "deathstrike"] {
        let (id, step) = twice(what, NEW - 1, BOTH, &[("", "slot:1,slot:2")]);
        let ActStep::Refused { reason, .. } = step else { panic!("{what}: {step:?}") };
        assert_eq!(reason, format!("slot:1 is not an option of {id}"));
        assert!(matches!(twice(what, NEW - 1, BOTH, &[]).1, ActStep::Done { .. }), "{what}");
    }
}

#[test]
fn a_wound_question_counts_what_is_left_after_the_ignore_rolls() {
    let id = "wound_alloc:a:b:melee:strike";
    for (deadly, regenerates, want) in [(0, false, 4), (0, true, 3), (3, false, 4), (3, true, 4)] {
        let (st, mut units) = melee_line(6.0, 1, 1, vec![ShootProfile { deadly, ..blade(4, 1) }], 5, 3, vec![]);
        // Every Deadly wound is placed before its ignore rolls, so all four of them are (GF and AoF Core Rules v3.6.1 p. 1-2).
        units[2].ctx.playtest_rules = true;
        if regenerates { (units[2].ctx.regeneration, units[2].ctx.regen_target) = (true, 5); }
        let dice = |kind: &str, n: usize| match kind {
            "defense" => vec![1; n],
            "regeneration" => (0..n).map(|k| if k == 0 { 6 } else { 1 }).collect(),
            _ => vec![6; n],
        };
        let step = drive_charge(&units, &st, &flat_board(), vec![Begin, charge_intent("b"), pick(id, "")], dice);
        let ActStep::NeedChoice { id: asked, wounds, .. } = step else { panic!("deadly {deadly}: {step:?}") };
        assert_eq!((asked.as_str(), wounds), (id, want), "Deadly({deadly}), Regeneration {regenerates}");
    }
}
