//! GF / AoF army books 3.6.1, "<X> Aura": the bearer and its unit have X. The import hands the bare name to every member of a
//! joined unit. Two things are left for every reader: some books know the rule under the aura's name only ("Precision Shooter
//! Aura", "Rapid Charge Aura", "Increased Shooting Range Aura", "Thrust in Melee Aura"), and X ends with its last living bearer.
//! A rule the item of one model gives is that model's too, in every game: it ends with the last living carrier. AoF: Regiments
//! keeps its reading.

use crate::acts::{rule_on, EPOCH_199_MARK_GRANTS};
use crate::rules::{book, Registries};
use crate::unit::aura_gives;

/// Counted by the models that had it when the game began (GF / AoF / GFF / AoFS army books 3.6.1), so it outlives them.
const COUNTED_AT_THE_START: &str = "Vengeance";

/// Each brings tokens of its own, and the two pools of a unit are told apart by both names (GF / AoF army books 3.6.1: one unit
/// can buy each for another model). A unit with both keeps both until the second model has fallen, too.
const TOKEN_RULES: [&str; 2] = ["Caster", "Spell Accumulator"];

/// The rules an item gives its unit, and per model that carried it whether it lives.
#[derive(Clone, Default)]
pub struct AuraItem {
    pub rules: Vec<String>,
    pub carriers: Vec<bool>,
}

/// One member of a joined unit: the unit's own models, or a Hero.
#[derive(Clone, Default)]
pub struct Member {
    pub alive: bool,
    pub rules: Vec<String>,
    /// The names among `rules` that came from an aura: the member does not print them itself.
    pub lent: Vec<String>,
    pub items: Vec<AuraItem>,
}

impl Member {
    /// Items gave `rule` and every model that carried one has fallen. An item no model carries by name says nothing, so the rule stays.
    fn carrier_fell(&self, rule: &str) -> bool {
        let mut items = self.items.iter().filter(|i| i.rules.iter().any(|r| r.trim() == rule)).peekable();
        items.peek().is_some() && items.all(|i| !i.carriers.is_empty() && !i.carriers.contains(&true))
    }

    /// The other rule that brings tokens still stands beside `rule` (`TOKEN_RULES`).
    fn other_tokens_stand(&self, rule: &str) -> bool {
        let base = crate::rules::base_rule_name(rule);
        TOKEN_RULES.contains(&base.as_str()) && self.rules.iter().any(|r| {
            let other = crate::rules::base_rule_name(r);
            other != base && TOKEN_RULES.contains(&other.as_str()) && !self.carrier_fell(r.trim())
        })
    }

    fn bears(&self, aura: &str) -> bool {
        self.alive && self.rules.iter().any(|r| r.trim() == aura) && !self.carrier_fell(aura)
    }
}

/// The rules `own` of `members[me]` as every reader takes them from `EPOCH_199_MARK_GRANTS`, each under the name the readers
/// know; `None` = gone with its last bearer: a lent rule, or the aura of a fallen carrier. A lent name stays while a living member
/// bears an aura that gives it. One the book has no row for is read under the aura's name; the bearer reads the aura already, and
/// an Aura Channel row names what it gives.
pub fn joined_aura_rules(
    reg: &mut Registries, system: &str, faction: &str, own: &[String], me: usize, members: &[Member], rules_epoch: u32,
) -> Vec<Option<String>> {
    let on = rule_on(rules_epoch, EPOCH_199_MARK_GRANTS) && system != crate::regiment::REGIMENTS;
    let joins = on && book(system).hero_aura_at(rules_epoch).joins;
    let Some(reader) = members.get(me).filter(|m| on && (m.alive || me == 0 && members.iter().any(|h| h.alive))) else { return own.iter().cloned().map(Some).collect() };
    reg.set_rules_epoch(rules_epoch);
    let map = reg.rules_for(system);
    let borne: Vec<&str> = members.iter().flat_map(|m| m.rules.iter().map(|r| r.trim()).filter(|r| r.ends_with(" Aura") && m.bears(r))).collect();
    // The Hero that is left is the unit (GF / AoF Core Rules v3.6.1 p. 2), but the questions go to the squad (member 0): it has what the Hero prints.
    let left = members.iter().filter(|m| m.alive && !reader.alive).flat_map(|m| m.rules.iter().filter(|r| !m.lent.contains(r)).cloned());
    // Firefight and Skirmish: the unit loses what the aura of its own fallen carrier gave it.
    let fallen: Vec<String> = reader.rules.iter().filter(|r| reader.carrier_fell(r.trim())).filter_map(|r| aura_gives(map, faction, r.trim())).collect();
    let given: Vec<String> = borne.iter().filter_map(|aura| aura_gives(map, faction, aura)).chain(left).collect();
    own.iter().map(|r| {
        let (name, lent) = (r.trim(), reader.lent.contains(r));
        let ends = if lent || name.ends_with(" Aura") {
            lent && !given.contains(r) && (joins || fallen.contains(r))
                || name.ends_with(" Aura") && !borne.contains(&name) && (joins && !reader.alive || reader.carrier_fell(name))
        } else {
            reader.carrier_fell(name) && !given.contains(r) && crate::rules::base_rule_name(name) != COUNTED_AT_THE_START
                && !reader.other_tokens_stand(name)
        };
        if ends {
            crate::sim::trace_rule("joined-aura", r, "ends with its last bearer");
        }
        let aura = format!("{} Aura", r.trim());
        let under_aura = joins && !own.contains(&aura) && borne.contains(&aura.as_str()) && !map.has_primitive(faction, r.trim())
            && map.lookup(faction, &aura).is_some_and(|e| e.has_primitive() && e.primitive.as_deref() != Some("Aura Channel"));
        if under_aura {
            crate::sim::trace_rule("joined-aura", &aura, &format!("the unit reads '{r}' while its bearer lives"));
        }
        (!ends).then(|| if under_aura { aura } else { r.clone() })
    }).collect()
}
