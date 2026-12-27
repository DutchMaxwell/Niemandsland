use super::melee_landing_gaps::two_unit_melee;
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as E;

/// `unit`'s first `carriers` of `models` have `rule` from an item, as the table's state entry says it.
fn carried(st: &mut State, unit: usize, models: usize, carriers: usize, rule: &str) {
    st.kits = vec![Rc::default(), Rc::default()];
    st.kits[unit] = Rc::new(vec![crate::state::Kit { weapons: vec![], equipment: 0, wounds_max: 1 }; models]);
    st.bearers = vec![Rc::default(), Rc::default()];
    st.bearers[unit] = Rc::new((0..carriers).map(|slot| (slot, rule.to_string())).collect());
    st.carried_rules = vec![Rc::default(), Rc::default()];
    st.carried_rules[unit] = Rc::new([(rule.to_string(), carriers as i64)].into_iter().collect());
}

/// The Impact and Heavy Impact lines of one charge by three models; `fallen` of them gone before it.
fn charge(carriers: Option<usize>, fallen: usize, epoch: u32) -> Vec<String> {
    let (mut statics, mut st) = two_unit_melee(3, 9, 1);
    statics[0].ctx.impact = 3;
    statics[0].ctx.heavy_impact = 1;
    statics[0].ctx.rules_epoch = epoch;
    if let Some(n) = carriers {
        carried(&mut st, 0, 3, n, "Impact");
        st.bearers[0] = Rc::new((0..n).flat_map(|s| [(s, "Impact".to_string()), (s, "Heavy Impact".to_string())]).collect());
        st.carried_rules[0] = Rc::new([("Impact".to_string(), n as i64), ("Heavy Impact".to_string(), n as i64)].into_iter().collect());
    }
    for _ in 0..fallen {
        st.kit_remove(0, 0);
        st.alive[0] -= 1;
    }
    let mut tray = Tray::supplied(Vec::new()); // no groups: every die a 1, and the lines are kept
    let mut shot = ShootResult::default();
    impact_phase(&statics, &mut st, 0, 1, &mut tray, &mut shot, 7.0, &ChargeClosest::default(), Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    tray.all_lines().into_iter().map(|l| l.text).filter(|l| l.contains("Impact(")).map(|l| l.split(" →").next().unwrap_or_default().to_string()).collect()
}

/// Impact(X) of one model's item rolls X dice per LIVING model that has it, not per model of the unit.
#[test]
fn impact_from_an_item_rolls_for_its_living_carriers_only() {
    assert_eq!(charge(Some(1), 0, E), ["Att: Impact(3) rolls 3 dice", "Att: Heavy Impact(1) rolls 1 die"]);
    assert_eq!(charge(Some(2), 1, E), ["Att: Impact(3) rolls 3 dice", "Att: Heavy Impact(1) rolls 1 die"]);
    assert!(charge(Some(1), 1, E).is_empty(), "the carrier has fallen");
    assert_eq!(charge(None, 1, E), ["Att: Impact(3) rolls 6 dice", "Att: Heavy Impact(1) rolls 2 dice"], "the unit's own rule");
    assert_eq!(charge(Some(1), 0, E - 1), ["Att: Impact(3) rolls 9 dice", "Att: Heavy Impact(1) rolls 3 dice"]);
}

/// The estimate counts the same models as the dice.
#[test]
fn the_impact_estimate_counts_the_carriers() {
    let (mut statics, mut st) = two_unit_melee(3, 9, 1);
    statics[0].ctx.impact = 3;
    statics[0].ctx.rules_epoch = E;
    let ev = |st: &State| crate::combat::impact_ev(&ctx_of(&statics[0], st, 0), &ctx_of(&statics[1], st, 1));
    let all = ev(&st);
    carried(&mut st, 0, 3, 1, "Impact");
    assert!((ev(&st) - all / 3.0).abs() < 1e-9, "{} of {all}", ev(&st));
}

/// Vengeance from an item: one marker per model that had it when the game began, fallen ones too.
#[test]
fn vengeance_from_an_item_marks_once_per_starting_carrier() {
    let markers = |carriers: Option<usize>, fallen: bool, epoch: u32| {
        let (mut statics, mut st) = two_unit_melee(3, 3, 1);
        statics[1].vengeance_active = true;
        statics[1].ctx.rules_epoch = epoch;
        if let Some(n) = carriers {
            carried(&mut st, 1, 3, n, "Vengeance");
        }
        if fallen {
            st.kit_remove(1, 0);
        }
        vengeance_on_kill(&statics, &mut st, 1, 0, &mut ShootResult::default(), &mut Tray::supplied(Vec::new()));
        st.vengeance_markers[0]
    };
    assert_eq!(markers(Some(1), false, E), 1);
    assert_eq!(markers(Some(1), true, E), 1, "the carrier fell first");
    assert_eq!(markers(None, false, E), 3, "the unit's own rule");
    assert_eq!(markers(Some(1), false, E - 1), 3);
}
