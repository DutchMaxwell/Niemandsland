use super::*;
use crate::casualty::chain_casualty_order;

const E: u32 = crate::acts::EPOCH_199_MARK_GRANTS;

/// Four plain models in a line on 32 mm bases; `lent` = (slot, rule) as `bearers` holds them.
fn line(lent: &[(usize, &str)]) -> State {
    let mut st = four_unit_line();
    st.positions[0] = (0..4).map(|i| [0.0574 * i as f64, 0.0, 0.0]).collect();
    st.wounds[0] = vec![1; 4];
    Rc::make_mut(&mut st.radii)[0] = vec![0.016; 4];
    st.alive[0] = 4;
    st.kits = vec![Rc::new(vec![crate::state::Kit { weapons: vec![0], equipment: 0, wounds_max: 1 }; 4])];
    st.bearers = vec![Rc::new(lent.iter().map(|&(slot, rule)| (slot, rule.to_string())).collect())];
    st
}

fn slots(st: &State, rule: &str) -> Vec<usize> {
    st.carrier_slots(0, rule).collect()
}

#[test]
fn living_carriers_are_counted_by_exact_rule_and_follow_their_models() {
    let mut st = line(&[(1, "Impact"), (3, "Impact"), (3, "Vengeance"), (0, "Impact Aura")]);
    assert_eq!((st.carrier_count(0, "Impact"), slots(&st, "Impact")), (2, vec![1, 3]));
    assert_eq!((st.carrier_count(0, "Heavy Impact"), st.carrier_count(9, "Impact")), (0, 0));
    st.kit_remove(0, 1);
    assert_eq!((slots(&st, "Impact"), slots(&st, "Vengeance")), (vec![2], vec![2]));
}

/// The casualty order keeps the last carrier of an aura only: a carried rule alone moves no model.
#[test]
fn a_carried_rule_changes_no_casualty_order() {
    let plain = chain_casualty_order(&line(&[]), 0, None, E).unwrap();
    assert_eq!(chain_casualty_order(&line(&[(3, "Impact")]), 0, None, E).unwrap(), plain);
    assert_ne!(chain_casualty_order(&line(&[(3, "Impact Aura")]), 0, None, E).unwrap(), plain);
}

/// The unit's `kits` entry: `auras` and `carries` come in as one list and go out apart. The number at the start is what
/// the entry says, else the carries of the kits; an aura is not counted.
#[test]
fn carries_and_the_number_at_the_start() {
    let lent = vec![(1, "Courage Aura".to_string()), (1, "Impact".to_string()), (2, "Impact".to_string())];
    let mut st = line(&[]);
    st.bearers = vec![Rc::new(lent.clone())];
    assert_eq!(crate::io::auras_at(&st, 0, 1), ["Courage Aura"]);
    assert_eq!(crate::io::carries_at(&st, 0, 1), ["Impact"]);
    assert!(crate::io::carries_at(&st, 0, 0).is_empty());
    st.carried_rules = vec![crate::io::carried_of(Default::default(), &lent)];
    assert_eq!((st.carried_at_start(0, "Impact"), st.carried_at_start(0, "Courage Aura"), st.carried_at_start(9, "Impact")), (2, 0, 0));
    st.kit_remove(0, 1);
    assert_eq!((st.carrier_count(0, "Impact"), st.carried_at_start(0, "Impact")), (1, 2));
    let said = [("Vengeance".to_string(), 3)].into_iter().collect();
    assert_eq!(crate::io::carried_of(said, &lent).get("Vengeance"), Some(&3));
}
