//! Limited weapons: the once-per-game spend.
//!
//! GF / AoF 3.6.1 core rules p. 2, Special Rules: "Limited: May only be used once per game."
//!
//! A unit's ledger is the list of its Limited weapon names already fired, in spend order
//! (`State::limited_used`, read from the table's `unit_properties["limited_used"]`). A weapon is
//! spent once its dice rolled; a shot that never rolled spends nothing. The resolver, the AI's
//! profile filter and the table all read the spend through these two functions.

/// Whether a weapon profile is spent: a Limited profile whose name the unit's ledger already holds.
/// A profile without Limited is never spent, whatever the ledger says.
pub fn is_spent(limited: bool, ledger: &[String], name: &str) -> bool {
    limited && ledger.iter().any(|n| n == name)
}

/// The ledger after the weapon `name` fired: the name appended once, in spend order. A weapon
/// already in the ledger leaves it unchanged (`None`): it stays spent, a second entry says nothing.
pub fn spend(ledger: &[String], name: &str) -> Option<Vec<String>> {
    if ledger.iter().any(|n| n == name) {
        return None;
    }
    let mut after = ledger.to_vec();
    after.push(name.to_string());
    Some(after)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ledger(names: &[&str]) -> Vec<String> {
        names.iter().map(|n| n.to_string()).collect()
    }

    /// RED: drop the `limited &&` guard -> a plain rifle sharing a spent name reads as spent.
    #[test]
    fn only_a_limited_profile_in_the_ledger_is_spent() {
        let used = ledger(&["Rocket"]);
        assert!(is_spent(true, &used, "Rocket"));
        assert!(!is_spent(false, &used, "Rocket"), "a weapon without Limited is never spent");
        assert!(!is_spent(true, &used, "Torpedo"), "another weapon of the same unit is still unspent");
        assert!(!is_spent(true, &[], "Rocket"), "an empty ledger spends nothing");
    }

    /// RED: push without the presence check -> ["Rocket", "Rocket"].
    #[test]
    fn a_spend_appends_once_in_spend_order() {
        let first = spend(&[], "Rocket").expect("a fresh weapon is spent");
        assert_eq!(first, ledger(&["Rocket"]));
        assert_eq!(spend(&first, "Rocket"), None, "a spent weapon stays spent, the ledger is unchanged");
        assert_eq!(spend(&first, "Torpedo"), Some(ledger(&["Rocket", "Torpedo"])));
    }
}
