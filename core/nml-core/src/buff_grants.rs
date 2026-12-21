//! The live reads of three 3.6.1 "<X> Buff" grants (`acts::PENDING_EPOCH_V361_BUFF_GRANTS`). The Utility Buff stamp
//! records each grant on the picked unit's ledger (`state.buffs`, spent once by the exchange that uses it); these are the
//! readers that ask for the granted names. Army books 3.6.1 (GF / GFF Voidspace Stalkers, GF / GFF Human Defense Force;
//! no page). Every answer is false below the epoch, so every recorded game replays unchanged.
use crate::acts::{rule_on, PENDING_EPOCH_V361_BUFF_GRANTS};
use crate::mods;
use crate::state::State;
use crate::unit::UnitStatic;

/// The granted rule name of Counter in Melee Buff: the unit gets Counter on its melee weapons.
pub const COUNTER_IN_MELEE: &str = "Counter in Melee";
/// The granted rule name of Bane in Melee Buff: the unit gets Bane on its melee weapons, once.
pub const BANE_IN_MELEE: &str = "Bane in Melee";
/// The granted rule name of Enhanced Shadowborn Buff: a Shadowborn unit's range cut holds always, once.
pub const ENHANCED_SHADOWBORN: &str = "Enhanced Shadowborn";

/// Does unit `i` carry a live "Counter in Melee" grant (its melee weapons count as Counter weapons)?
pub fn counter_in_melee(state: &State, i: usize, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_V361_BUFF_GRANTS) && mods::granted(state, i, COUNTER_IN_MELEE)
}

/// Does unit `i` carry a live "Bane in Melee" grant (its melee weapons strike with Bane)?
pub fn bane_in_melee(state: &State, i: usize, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_V361_BUFF_GRANTS) && mods::granted(state, i, BANE_IN_MELEE)
}

/// Does unit `i` read its Shadowborn cut as Enhanced Shadowborn (no not-moved gate) through a live grant? Only a unit
/// whose own range cut is Shadowborn: the Enhanced form of a rule the unit does not have cuts nothing.
pub fn enhanced_shadowborn(statics: &[UnitStatic], state: &State, i: usize, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_V361_BUFF_GRANTS)
        && statics.get(state.roster.profile[i]).is_some_and(|u| u.ctx.ranged_shroud_name == "Shadowborn")
        && mods::granted(state, i, ENHANCED_SHADOWBORN)
}
