//! A Shred that a spell lends beside a unit rule of the same effect under another name (Warbound, Violent, ...): two rules, so
//! both count, as with a Shred printed on the weapon (`EPOCH_124_SHRED_STACKS`). From 199.
use super::lent_rules::{registries, table};
use super::*;
use crate::activation::{step_activation, ActStep, CastInput, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;
use crate::terrain::{CellParams, PlainTerrain};

const FAR: f64 = 14.0;
const NEAR: f64 = 8.0;

fn flat_board() -> Terrain {
    Terrain::build(&PlainTerrain {
        cell_params: CellParams {
            table_size_feet: [4.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

/// The unit's own army book and rule, the caster's book and its spell, `true` = the attack is a charge.
type Case = ((&'static str, &'static str), &'static str, &'static str, &'static str, bool);
const CASES: [Case; 9] = [
    (("gf", "war_disciples"), "Warbound", "battle_brothers", "Blessed Ammo", false),
    (("gf", "war_disciples"), "Warbound", "havoc_brothers", "Dark Assault", true),
    (("gf", "infected_colonies"), "Infected", "custodian_brothers", "The Founder's Curse", false),
    (("gff", "badland_nomads"), "Badlands Hunter", "prime_brothers", "Blessed Ammo", false),
    (("gff", "war_disciples"), "Violent", "havoc_brothers", "Dark Assault", true),
    (("aof", "ogres"), "Destroyer", "mummified_undead", "Cursed Arrows", false),
    (("aof", "war_disciples"), "Warbound", "saurians", "Poison Mist", true),
    (("aofs", "ogres"), "Violent", "mummified_undead", "Cursed Arrows", false),
    (("aofs", "war_disciples"), "Warbound", "saurians", "Poison Mist", false),
];

/// `caster` casts the book's own spell, then `a` attacks `b`: the wounds of `b`, and the log lines that name Shred.
fn attack(case: Case, epoch: u32, cast: bool, own: bool, printed: bool) -> (i64, Vec<String>) {
    let (book, rule, caster, spell, charge) = case;
    let (mut statics, mut st) = table(book, &[rule][..usize::from(own)], &[], epoch);
    statics[2].model_count = 1;
    statics[2].wounds_max = vec![99];
    if printed {
        let a = &mut statics[0];
        a.shoot.iter_mut().chain(&mut a.melee).for_each(|w| (w.shred, w.shred_stacks) = (true, own));
    }
    let spells = registries().spells_for(book.0, caster).to_vec();
    let cost = spells.iter().find(|s| s.name == spell).unwrap_or_else(|| panic!("{caster} has no {spell}"));
    let spent = cost.beneficiary != "attackers";
    let target = if cost.beneficiary == "attackers" { "b" } else { "a" };
    let c = CastInput { caster: "ah".into(), spell: spell.into(), targets: vec![target.into()], base: 4, threshold: cost.threshold, once: true, ..Default::default() };
    statics[1].spells = spells;
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    let at = |x: f64, z: f64| vec![[x * IN2M, 0.0, z * IN2M]];
    (st.positions[1], st.positions[2], st.positions[3]) = (at(0.0, 6.0), at(if charge { NEAR } else { FAR }, 0.0), at(60.0, 0.0));
    st.bands = vec![crate::state::Bands { advance: 6.0, rush: 12.0, charge: None }; 4];
    (st.wounds[0], st.wounds[2], st.casts[1]) = (vec![99], vec![99], 6); // nobody dies, so every wound counts
    let seams = Seams { rules_epoch: epoch, tray_exact: true, movement: true, ..Seams::default() };
    let terrain = flat_board();
    let play = |st: &State, unit: &str, mut inputs: Vec<Input>| loop {
        match step_activation(&statics, st, unit, &terrain, seams, &inputs, true) {
            ActStep::NeedRoll { faces, kind, .. } => {
                inputs.push(Input::Faces((0..faces).map(|k| if kind == "cast" { 6 } else { k as u8 % 6 + 1 }).collect()));
            }
            ActStep::Done { state, lines, .. } => return (state, lines),
            other => panic!("{case:?}: {other:?}"),
        }
    };
    if cast {
        st = play(&st, "ah", vec![Input::Begin, Input::Casts, Input::Cast(c), Input::Faces(vec![6])]).0;
        assert_eq!(st.buffs.iter().map(Vec::len).sum::<usize>(), 1, "{case:?}: the spell landed");
    }
    let on = |yes: bool| yes.then(|| "b".to_string());
    let go = Input::Intent { kind: if charge { CHARGE } else { HOLD }, shoot: on(!charge), split: None, charge: on(charge),
        no_step: true, no_defender_step: true, teleport: None };
    let (after, lines) = play(&st, "a", vec![Input::Begin, go]);
    assert!(!cast || !spent || after.buffs.iter().all(Vec::is_empty), "{case:?}: the attack used the spell up: buffs={:?}", after.buffs.iter().map(Vec::len).collect::<Vec<_>>());
    let left = after.wounds[2].first().copied().unwrap_or(0);
    assert!(after.alive[2] > 0, "{case:?}: target died (left={left}), lines={:?}", lines.iter().map(|l| l.text.clone()).collect::<Vec<_>>());
    (99 - left, lines.into_iter().map(|l| l.text).filter(|l| l.contains("Shred")).collect())
}

#[test]
fn a_lent_shred_counts_beside_a_unit_rule_of_another_name() {
    for case in CASES {
        let wounds = |epoch: u32, cast: bool, own: bool, printed: bool| attack(case, epoch, cast, own, printed).0;
        let (bare, unit) = (wounds(NEW, false, false, false), wounds(NEW, false, true, false));
        let one = unit - bare;
        assert!(one > 0, "{case:?}: the unit's rule pays: bare={bare}, unit={unit}, lines={:?}", attack(case, NEW, false, true, false).1);
        assert_eq!(wounds(NEW, true, false, false), bare + one, "{case:?}: the spell alone pays the same");
        assert_eq!(wounds(NEW, false, true, true), unit + one, "{case:?}: printed on the weapon, both count");
        assert_eq!(wounds(NEW, true, true, false), unit + one, "{case:?}: lent by the spell, both count");
        assert_eq!(wounds(NEW, true, true, true), unit + one, "{case:?}: Shred twice is still one Shred");
        assert_eq!(wounds(NEW - 1, true, true, false), wounds(NEW - 1, false, true, false), "{case:?}: older games");
    }
}
