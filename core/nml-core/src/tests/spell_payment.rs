//! U49a — GF 3.6.1 pp. 1–2 Caster(X): the ordered cast payment from the spell's actual cost
//! and the selected boost/interference contributions.

use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_160_CAST_UNDERPAID};
use crate::spell::{cast_payment, CastPaymentError};
fn s(rows: &[(&str, i64)]) -> Vec<(String, i64)> {
    rows.iter().map(|(k, n)| ((*k).to_string(), *n)).collect()
}
#[test]
fn payment_debits_threshold_then_boost_then_interference_and_repeats_a_payer_in_order() {
    let boost = s(&[("helper", 2), ("own", 1)]);
    let inter = s(&[("witch", 1)]);
    let bal = |k: &str| match k { "mage" => Some(4), "helper" => Some(3), "own" => Some(1), "witch" => Some(2), _ => None };
    assert_eq!(cast_payment(2, "mage", 2, &[], 3, &boost, 1, &inter, CURRENT_RULES_EPOCH, bal).unwrap(),
        s(&[("mage", 2), ("helper", 2), ("own", 1), ("witch", 1)]));
    let own = s(&[("mage", 1)]);
    assert_eq!(cast_payment(2, "mage", 2, &[], 1, &own, 0, &[], CURRENT_RULES_EPOCH, |k| (k == "mage").then_some(3)).unwrap(),
        s(&[("mage", 2), ("mage", 1)]));
}

#[test]
fn underpaid_cast_keeps_the_planned_spend_until_the_cost_floor_applies() {
    let pay = |epoch| cast_payment(3, "mage", 1, &[], 0, &[], 0, &[], epoch, |_| Some(3));
    assert_eq!(pay(EPOCH_160_CAST_UNDERPAID - 1), Ok(s(&[("mage", 1)])));
    assert_eq!(pay(EPOCH_160_CAST_UNDERPAID), Err(CastPaymentError::Underpaid { cost: 3, asked: 1 }));
    assert_eq!(pay(CURRENT_RULES_EPOCH), Err(CastPaymentError::Underpaid { cost: 3, asked: 1 }),
        "live epoch ({CURRENT_RULES_EPOCH}) must reject underpaid casts");
}

#[test]
fn payment_refuses_a_free_attempt_over_budget_unknown_and_mismatched_payers() {
    let free = cast_payment(2, "mage", 0, &[], 0, &[], 0, &[], EPOCH_160_CAST_UNDERPAID, |_| Some(2)).unwrap_err();
    assert_eq!(free, CastPaymentError::Underpaid { cost: 2, asked: 0 });
    assert_eq!(free.message("High Tempest", str::to_string), "High Tempest costs 2 token(s) but the plan asks 0");
    assert_eq!(cast_payment(1, "mage", 2, &[], 0, &[], 0, &[], EPOCH_160_CAST_UNDERPAID, |_| Some(2)).unwrap(), s(&[("mage", 2)]), "archived overpay keeps its spend");
    let short = cast_payment(2, "mage", 2, &[], 0, &[], 2, &s(&[("witch", 2)]), CURRENT_RULES_EPOCH, |k| (k == "mage").then_some(2).or((k == "witch").then_some(1))).unwrap_err();
    assert_eq!(short, CastPaymentError::Short { key: "witch".into(), held: 1, asked: 2 });
    let unknown = cast_payment(2, "mage", 2, &[], 0, &[], 1, &s(&[("ghost", 1)]), CURRENT_RULES_EPOCH, |k| (k == "mage").then_some(2)).unwrap_err();
    assert_eq!(unknown, CastPaymentError::UnknownPayer { key: "ghost".into() });
    assert_eq!(cast_payment(2, "mage", 2, &[], 2, &s(&[("helper", 1)]), 0, &[], CURRENT_RULES_EPOCH, |_| Some(5)).unwrap_err(),
        CastPaymentError::Sum { what: "boost", want: 2, got: Some(1) });
    assert_eq!(cast_payment(1, "mage", -1, &[], 0, &[], 0, &[], CURRENT_RULES_EPOCH, |_| Some(3)).unwrap_err(),
        CastPaymentError::Short { key: "mage".into(), held: 3, asked: -1 });
}
