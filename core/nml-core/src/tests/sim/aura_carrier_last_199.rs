use super::*;
use crate::casualty::{attacker_pick, attacker_pick_models, casualty_order_models, chain_casualty_order, CasualtyModel};
use crate::rules::Registries;
use crate::unit::lent_auras;

const E: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
const COURAGE: &str = "Courage Aura";

/// Models of 32 mm bases with 1 inch gaps in a line; each `(weapons, equipment, wounds left, wounds_max, aura it lends)`.
fn line(models: &[(&[u16], u16, i64, i64, &str)]) -> State {
    let mut st = four_unit_line();
    let n = models.len();
    st.positions[0] = (0..n).map(|i| [0.0574 * i as f64, 0.0, 0.0]).collect();
    st.wounds[0] = models.iter().map(|m| m.2).collect();
    Rc::make_mut(&mut st.radii)[0] = vec![0.016; n];
    st.alive[0] = n as i64;
    let kits = models.iter().map(|m| crate::state::Kit { weapons: m.0.to_vec(), equipment: m.1, wounds_max: m.3 }).collect();
    st.kits = vec![Rc::new(kits)];
    st.aura_bearers = vec![Rc::new(models.iter().enumerate().filter(|m| !m.1.4.is_empty()).map(|(i, m)| (i, m.4.to_string())).collect())];
    (st.positions[1], Rc::make_mut(&mut st.radii)[1], st.wounds[1], st.alive[1]) = (vec![], vec![], vec![], 0);
    st
}

fn order(st: &State) -> Vec<usize> {
    chain_casualty_order(st, 0, None, E).unwrap()
}

/// The banner stands at the end of the line, a special weapon at the other end: every other model goes first, one at a time and
/// all at once, and the 1 inch chain holds. Without the mark the banner falls before the plain ones in the middle.
#[test]
fn the_last_carrier_goes_behind_plain_and_special_models() {
    let plain: (&[u16], u16, i64, i64, &str) = (&[0], 0, 1, 1, "");
    let squad = |aura| line(&[(&[0], 1, 1, 1, aura), plain, plain, plain, (&[1], 0, 1, 1, "")]);
    assert_eq!(order(&squad("")), vec![0, 1, 2, 3, 4], "an older record: no mark, the order as it was");
    assert_eq!(order(&squad(COURAGE)), vec![4, 3, 2, 1, 0]);
    let mut st = squad(COURAGE);
    for left in (1..5).rev() {
        crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
        assert_eq!((st.alive[0], st.aura_bearers[0].to_vec()), (left, vec![(0, COURAGE.to_string())]), "the banner stands");
    }
    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!((st.alive[0], st.aura_bearers[0].len()), (0, 0));
}

/// Of two carriers of one aura the first is an ordinary model; two auras keep a carrier each.
#[test]
fn only_the_last_carrier_of_each_aura_is_kept() {
    let plain: (&[u16], u16, i64, i64, &str) = (&[0], 0, 1, 1, "");
    let special: (&[u16], u16, i64, i64, &str) = (&[1], 0, 1, 1, "");
    let mut two = line(&[(&[0], 1, 1, 1, COURAGE), (&[0], 1, 1, 1, COURAGE), plain, plain, special]);
    two.positions[0].iter_mut().enumerate().for_each(|(i, p)| *p = [0.015 * i as f64, 0.0, 0.0]); // close: every order keeps the chain
    let o = order(&two);
    assert_eq!((o[..2].to_vec(), o[3], o.len()), (vec![3, 2], 4, 5), "{o:?}: plain, one carrier, the special weapon, the other carrier");
    let mut both = line(&[(&[0], 1, 1, 1, COURAGE), (&[0], 1, 1, 1, "Fast Aura"), plain, special]);
    both.positions[0].iter_mut().enumerate().for_each(|(i, p)| *p = [0.015 * i as f64, 0.0, 0.0]);
    let o = order(&both);
    assert_eq!(o[..2], [2, 3], "{o:?}");
}

/// The mark moves up with its model when a slot before it is removed, and goes with it.
#[test]
fn the_mark_follows_its_model() {
    let mut st = line(&[(&[0], 0, 1, 1, ""), (&[0], 0, 1, 1, ""), (&[0], 1, 1, 1, COURAGE)]);
    st.kit_remove(0, 0);
    assert_eq!(*st.aura_bearers[0], vec![(1, COURAGE.to_string())]);
    st.kit_remove(0, 1);
    assert!(st.aura_bearers[0].is_empty());
}

/// Core Rules p.2: the wounds of a wounded Tough model are finished first, carrier or not. A sniper still takes the most
/// valuable model, and the owner's default says nothing about that pick.
#[test]
fn a_wounded_carrier_and_an_enemys_pick_stay_as_they_were() {
    let hurt = line(&[(&[0], 1, 2, 3, COURAGE), (&[0], 0, 3, 3, ""), (&[1], 0, 3, 3, "")]);
    assert_eq!(order(&hurt)[0], 0);
    for aura in ["", COURAGE] {
        let st = line(&[(&[0], 1, 1, 1, aura), (&[0], 0, 1, 1, ""), (&[0], 0, 1, 1, ""), (&[1], 0, 1, 1, "")]);
        assert_eq!(attacker_pick(&st, 0), Some(3), "'{aura}'");
        let row = |index: usize, weapon: &str, equipment, aura: &str| CasualtyModel {
            index, weapons: vec![weapon.into()], equipment, wounds_max: 1, wounds_current: 1, pos: Some([0.0574 * index as f64, 0.0, 0.0]),
            auras: Some(aura.to_string()).filter(|a| !a.is_empty()).into_iter().collect(),
        };
        let rows = [row(0, "Rifle", 1, aura), row(1, "Rifle", 0, ""), row(2, "Rifle", 0, ""), row(3, "Flamer", 0, "")];
        assert_eq!(attacker_pick_models(&rows, E), Some(3), "'{aura}'");
        assert_eq!(casualty_order_models(&rows, E).last(), Some(if aura.is_empty() { &3 } else { &0 }), "'{aura}'");
    }
}

/// Who is marked: only a carrier whose aura gives the living rest a rule it would lose.
#[test]
fn an_aura_that_lends_nothing_marks_nobody() {
    let names = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let mut lent = |system: &str, faction: &str, aura: &str, granted: &[&str], heroes: &[&str], epoch: u32| {
        lent_auras(&mut reg, system, faction, &names(&[aura]), &names(granted), &names(heroes), epoch).len()
    };
    let rapid = ["Rapid Charge"];
    for (system, faction, epoch, want) in [("gf", "alien_hives", E, 1), ("gf", "eternal_dynasty", E, 1), ("aof", "dark_elves", E, 1),
        ("gf", "alien_hives", E - 1, 0), ("aofr", "dark_elves", E, 0), ("gff", "alien_hives", E, 0)]
    {
        assert_eq!(lent(system, faction, "Rapid Charge Aura", &rapid, &["Hero"], epoch), want, "{system} {faction} {epoch}");
    }
    assert_eq!(lent("gf", "alien_hives", "Rapid Charge Aura", &[], &[], E), 0, "the unit prints the rule itself");
    assert_eq!(lent("gf", "alien_hives", "Rapid Charge Aura", &rapid, &["Hero", "Rapid Charge Aura"], E), 0, "its Hero gives it too");
    assert_eq!(lent("aof", "beastmen", "Ambush Aura", &["Ambush"], &[], E), 0, "it only places the unit");
}
