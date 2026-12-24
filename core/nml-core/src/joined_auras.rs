//! GF / AoF army books 3.6.1, "<X> Aura": the bearer and its unit have X. The import hands the bare name to every member of a
//! joined unit, but some books know the rule under the aura's name only ("Precision Shooter Aura", "Rapid Charge Aura",
//! "Increased Shooting Range Aura", "Thrust in Melee Aura"): no reader knew the bare name there. AoF: Regiments keeps its reading.

use crate::acts::{rule_on, EPOCH_199_MARK_GRANTS};
use crate::rules::{book, Registries};

/// The rules `own` of one member of a joined unit as every reader takes them from `EPOCH_199_MARK_GRANTS`: a bare name the book
/// has no row for is read under the aura's name while a living one of `members` (alive, its rules) bears that aura, so it ends
/// with its last bearer. The bearer itself reads the aura already, and an Aura Channel row names what it gives.
pub fn joined_aura_rules(
    reg: &mut Registries, system: &str, faction: &str, own: &[String], members: &[(bool, Vec<String>)], rules_epoch: u32,
) -> Vec<String> {
    let mut read = own.to_vec();
    if !rule_on(rules_epoch, EPOCH_199_MARK_GRANTS) || system == crate::regiment::REGIMENTS || !book(system).hero_aura_at(rules_epoch).joins {
        return read;
    }
    reg.set_rules_epoch(rules_epoch);
    let map = reg.rules_for(system);
    for r in &mut read {
        let aura = format!("{} Aura", r.trim());
        if own.contains(&aura) || !members.iter().any(|(alive, rules)| *alive && rules.iter().any(|x| x.trim() == aura)) {
            continue;
        }
        let row = map.lookup(faction, &aura).is_some_and(|e| e.has_primitive() && e.primitive.as_deref() != Some("Aura Channel"));
        if row && !map.has_primitive(faction, r.trim()) {
            crate::sim::trace_rule("joined-aura", &aura, &format!("the unit reads '{r}' while its bearer lives"));
            *r = aura;
        }
    }
    read
}
