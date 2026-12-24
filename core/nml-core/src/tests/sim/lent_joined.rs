//! A joined Hero and its unit share a lent rule (`mods::sync_lent`), so its step uses it up whichever of them carries the record,
//! and every copy of it. GF/AoF 3.6.1, army books: the rule counts once.
use super::lent_moves::{joined_board, step};
use super::lent_rules::table;
use super::v361_buff_grants::grant;
use super::*;
use crate::mods::place;

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
/// Who carries the record: the unit (0), its Hero (1), both.
const CARRIERS: [&[usize]; 3] = [&[0], &[1], &[0, 1]];

/// The records left on the unit and on its Hero.
fn left(st: &State) -> [usize; 2] {
    [0, 1].map(|u| st.buffs[u].len())
}

#[test]
fn a_step_uses_the_rule_up_on_the_unit_and_its_hero() {
    let mut wrong = Vec::new();
    for (book, rule, used_by, kept_by) in [
        (("aof", "wood_elves"), "Rapid Advance", "Advance", "Rush"),
        (("aof", "dragon_empire"), "Rapid Rush", "Rush", "Advance"),
        (("gf", "eternal_dynasty"), "Flying", "Advance", "Hold"),
        (("gf", "soul_snatcher_cults"), "Teleport", "Teleport", "Advance"),
        (("aofs", "vampiric_undead"), "Teleport", "Teleport", "Hold"),
        (("gf", "machine_cults"), "Hit & Run Shooter", "volley", "Hold"),
        (("gf", "alien_hives"), "Shred", "volley", "Advance"),
        (("aof", "high_elves"), "Stealth", "enemy volley", "Advance"),
    ] {
        for on in CARRIERS {
            let (statics, st) = table(book, &[], &["Hero"], NEW);
            let mut st = joined_board(&st);
            on.iter().for_each(|&u| place(&mut st, u, grant(rule)));
            let (used, kept) = (left(&step(&statics, &st, used_by, NEW)), left(&step(&statics, &st, kept_by, NEW)));
            if (used, kept) != ([0, 0], left(&st)) {
                wrong.push(format!("{rule} on {on:?}: after {used_by} {used:?}, after {kept_by} {kept:?}"));
            }
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
}
