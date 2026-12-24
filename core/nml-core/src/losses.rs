//! What is left to a joined unit when a bearer falls within an activation, from `EPOCH_199_MARK_GRANTS` (GF / AoF army books 3.6.1,
//! "<X> Aura", and the rules the item of one model gives). `joined_auras::joined_aura_rules` decides: it is asked once per possible
//! loss when the activation begins, and an answer that takes something from a member is one more entry of the profile table, beside
//! those a spell lends (`Profiles::lend`). `mods::sync_lent` moves a unit to the entry for the bearers that still stand.

use crate::acts::{rule_on, EPOCH_199_MARK_GRANTS};
use crate::joined_auras::{joined_aura_rules, AuraItem, Member};
use crate::rules::{base_rule_name, normalize_system, Registries};
use crate::state::{Profiles, State, LENT};

/// First letters of the `Profiles::index` keys that name a bearer; alone, the table has entries for a loss.
const LOSS: &str = "\u{1}-";

/// One member of a joined unit, the unit itself first: its key, how many of its models live, its rules as its list names them, those
/// among them that came from an aura, and per item its rules and per model that carried it whether it lives.
pub type Row = (String, i64, Vec<String>, Vec<String>, Vec<(Vec<String>, Vec<bool>)>);

/// The bearers of one unit that are followed. No unit of the army books reaches more than five: three rules of single models, itself and a
/// Hero. One with more would keep the rules of the others until its next activation.
const FOLLOWED: usize = 6;

/// `row` without what no answer depends on, so the fall of a model that bears nothing leaves the table of the activation as it is:
/// an item was carried by nobody by name ([]), by fallen models only, by every living one ([true]) or by some.
pub fn settled(mut row: Row) -> Row {
    for (_, carriers) in row.4.iter_mut().filter(|i| !i.1.is_empty()) {
        let living = carriers.iter().filter(|c| **c).count() as i64;
        *carriers = if living == 0 { vec![false] } else if living >= row.1 { vec![true] } else { vec![true, false] };
    }
    row.1 = row.1.min(1);
    row
}

/// The rows of a recorded game: the table wrote them as it saw them, so they are settled here as a live capture's are.
pub fn recorded<'de, D: serde::Deserializer<'de>>(from: D) -> Result<Vec<Row>, D::Error> {
    <Vec<Row> as serde::Deserialize>::deserialize(from).map(|rows| rows.into_iter().map(settled).collect())
}

/// Whose fall can take a rule from somebody in the unit: (member, "") for a member that bears an aura and for the unit itself,
/// (member, rule) for the models that carry `rule`, under the name `State::bearers` has. `books`: per member the system and the army book.
fn bearers(books: &[(String, String)], reg: &mut Registries, rules_epoch: u32, rows: &[Row]) -> Vec<(usize, String)> {
    let mut found = std::collections::BTreeSet::new();
    for (m, (_, _, rules, lent, items)) in rows.iter().enumerate().filter(|(_, r)| r.1 > 0) {
        if rows.len() > 1 && (rules.iter().any(|r| r.ends_with(" Aura")) || m == 0 && !(lent.is_empty() && items.is_empty())) {
            found.insert((m, String::new()));
        }
        let some = items.iter().filter(|i| i.1.len() > 1).flat_map(|i| i.0.clone());
        let (auras, others): (Vec<String>, Vec<String>) = some.partition(|r| r.ends_with(" Aura"));
        let heroes: Vec<String> = rows[1..].iter().filter(|h| m == 0 && h.1 > 0).flat_map(|h| h.2.clone()).collect();
        let auras = crate::unit::lent_auras(reg, &books[m].0, &books[m].1, &auras, lent, &heroes, rules_epoch);
        found.extend(auras.into_iter().chain(others.iter().map(|r| base_rule_name(r))).map(|r| (m, r)));
    }
    found.into_iter().take(FOLLOWED).collect()
}

/// Adds the entries of one joined unit to `table`.
pub fn enter(table: &mut Profiles, reg: &mut Registries, rules_epoch: u32, rows: &[Row]) {
    let on = rule_on(rules_epoch, EPOCH_199_MARK_GRANTS);
    let Some(units) = rows.iter().map(|r| table.index.get(&r.0).copied().filter(|_| on)).collect::<Option<Vec<usize>>>() else { return };
    let books: Vec<(String, String)> = units.iter().map(|&u| (normalize_system(&table.list[u].game_system), table.list[u].faction_folder.clone())).collect();
    let followed = bearers(&books, reg, rules_epoch, rows);
    for (b, (m, rule)) in followed.iter().enumerate() {
        let key = |rule: &str| format!("{LOSS}{} {rule}", rows[*m].0);
        table.index.extend([(LENT.to_string(), 0), (LOSS.to_string(), 0), (key(rule), 1 << b)]);
        *table.index.entry(key("*")).or_insert(0) |= if rule.is_empty() { 0 } else { 1 << b };
    }
    // Per member whether it lives, and its rules, while the bearers in `stand` do.
    let mut read = |stand: usize| -> Vec<(bool, Vec<Option<String>>)> {
        let stands = |m: usize, rule: &str| followed.iter().position(|f| f.0 == m && f.1 == rule).is_none_or(|b| stand & 1 << b != 0);
        let members: Vec<Member> = rows.iter().enumerate().map(|(m, r)| {
            let alive = r.1 > 0 && stands(m, "");
            let left = |rule: &String, c: &Vec<bool>| if c.is_empty() || alive && stands(m, rule) && stands(m, &base_rule_name(rule)) { c.clone() } else { vec![false] };
            let items = r.4.iter().flat_map(|(rules, c)| rules.iter().map(move |rule| (rule, c)));
            Member { alive, rules: r.2.clone(), lent: r.3.clone(), items: items.map(|(rule, c)| AuraItem { rules: vec![rule.clone()], carriers: left(rule, c) }).collect() }
        }).collect();
        books.iter().enumerate().map(|(m, (system, book))| (members[m].alive, joined_aura_rules(reg, system, book, &rows[m].2, m, &members, rules_epoch))).collect()
    };
    let (all, first) = ((1 << followed.len()) - 1, table.list.len());
    let whole = read(all);
    for stand in 0..all {
        let left = read(stand);
        for (m, &unit) in units.iter().enumerate().filter(|&(m, _)| whole[m].1 != left[m].1) {
            let mut p = table.list[unit].clone();
            for ((rule, was), now) in rows[m].2.iter().zip(&whole[m].1).zip(&left[m].1).filter(|((_, was), now)| was != now) {
                if let Some(at) = p.special_rules.iter().position(|r| Some(r) == was.as_ref()) {
                    p.special_rules.splice(at..=at, now.clone());
                }
                p.item_grants.retain(|r| r != rule || now.is_some());
            }
            if m == 0 {
                let kept = |(r, l): (&Row, &(bool, Vec<Option<String>>))| r.2.iter().zip(&l.1).filter(|(_, now)| now.is_some()).map(|(r, _)| r.clone()).collect();
                p.attached_hero_rules = rows.iter().zip(&left).skip(1).filter(|(_, l)| l.0).map(kept).collect();
            }
            let at = (first..table.list.len()).find(|&e| table.list[e] == p).unwrap_or(table.list.len());
            table.list.extend((at == table.list.len()).then_some(p));
            table.index.insert(format!("{LENT}{unit}/{stand}"), at);
        }
    }
}

/// The entry of unit `u` of the joined unit `chain` for the bearers that still stand, before what spells lend; its own while nobody fell.
pub fn entry(state: &State, u: usize, chain: &[usize]) -> Option<usize> {
    let index = &state.profiles.index;
    let own = state.profiles.index.get(state.key(u)).copied()?;
    if !index.contains_key(LOSS) { return Some(own); }
    let bits = |m: usize, rule: &str| index.get(&format!("{LOSS}{} {rule}", state.key(m))).copied().unwrap_or(0);
    // A unit without kits (a body came back) does not say who carries what: a rule of an item that ended is back until the next activation.
    let named = |m: usize| state.bearers.get(m).filter(|_| state.kits.get(m).is_some_and(|k| !k.is_empty()));
    let carried = |m: usize| named(m).map_or_else(|| bits(m, "*"), |b| b.iter().fold(0, |b, c| b | bits(m, &c.1)));
    // Read off the wounds: a passenger has no positions, and `alive` is written after the kit is gone.
    let stand = chain.iter().filter(|&&m| state.dormant[m] || !state.wounds[m].is_empty()).fold(0, |b, &m| b | bits(m, "") | carried(m));
    Some(index.get(&format!("{LENT}{own}/{stand}")).copied().unwrap_or(own))
}
