//! The gear of a model that stands up again (Reanimation; army books v3.6.1 Robot Legions, Vampiric Undead).
//! The table never asks: there a return is a step of its own, and the action reads the gear of every living model anew.
use crate::acts::{rule_on, PENDING_EPOCH_RETURNED_MODEL_GEAR};
use crate::state::{Kit, State};
use std::rc::Rc;

/// What one model carries: its kit, the rules its items give (`State::bearers`), and the Banner or the Musician's instrument.
#[derive(Debug, Clone, PartialEq)]
struct Gear {
    kit: Kit,
    rules: Vec<String>,
    banner: bool,
    musician: bool,
}

/// A unit that stood whole when the board was read: the gear of each of its models, by the place it had then, and for each slot of
/// today the place its model had. Empty for a unit that had already lost a model or carries no kits.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Outfit {
    gear: Rc<Vec<Gear>>,
    standing: Vec<usize>,
}

impl Outfit {
    /// The place of casualty `k`, in the order of the table's list of the fallen (`dead:<unit>:<k>`).
    pub fn fallen(&self, k: usize) -> Option<usize> {
        (0..self.gear.len()).filter(|place| !self.standing.contains(place)).nth(k)
    }
}

/// `State::outfits` of a board that is read at `rules_epoch`.
pub fn at_start(state: &State, rules_epoch: u32) -> Rc<Vec<Outfit>> {
    if !rule_on(rules_epoch, PENDING_EPOCH_RETURNED_MODEL_GEAR) {
        return Rc::default();
    }
    let at = |bearer: Option<Option<usize>>, slot: usize| bearer.flatten() == Some(slot);
    Rc::new((0..state.units()).map(|u| {
        let Some(kits) = state.kits.get(u).filter(|k| k.len() == state.profile(u).wounds_max.len()) else { return Outfit::default() };
        let gear = kits.iter().enumerate().map(|(slot, kit)| Gear {
            kit: kit.clone(),
            rules: state.bearers.get(u).map_or_else(Vec::new, |b| b.iter().filter(|b| b.0 == slot).map(|b| b.1.clone()).collect()),
            banner: at(state.cmd_bearer.get(u).copied(), slot),
            musician: at(state.musician_bearer(u), slot),
        }).collect();
        Outfit { gear: Rc::new(gear), standing: (0..kits.len()).collect() }
    }).collect())
}

/// The model in `slot` of `u` fell.
pub fn falls(state: &mut State, u: usize, slot: usize) {
    if state.outfits.get(u).is_some_and(|o| slot < o.standing.len()) {
        Rc::make_mut(&mut state.outfits)[u].standing.remove(slot);
    }
}

/// Nobody can tell any more who carries what in `u`.
pub fn forget(state: &mut State, u: usize) {
    if state.outfits.get(u).is_some_and(|o| !o.gear.is_empty()) {
        Rc::make_mut(&mut state.outfits)[u] = Outfit::default();
    }
}

/// A casualty of `u` stands up again at slot 0, the model that had `place` (`Outfit::fallen`): what the others carry moves one slot back
/// with them, and it has its own gear. Where the place is not known its kit stays unknown, and with it the unit's kits.
pub fn stand_up(state: &mut State, u: usize, place: Option<usize>) {
    let back = place.and_then(|p| state.outfits.get(u)?.gear.get(p).cloned());
    for bearer in [state.cmd_bearer.get_mut(u), state.cmd_musician.get_mut(u)].into_iter().flatten() {
        *bearer = bearer.map(|slot| slot + 1);
    }
    let mut rules: Vec<(usize, String)> = back.iter().flat_map(|g| g.rules.iter().map(|r| (0, r.clone()))).collect();
    if let Some(b) = state.bearers.get_mut(u) {
        rules.extend(b.iter().map(|(slot, rule)| (slot + 1, rule.clone())));
        *b = Rc::new(rules);
    }
    let (Some(gear), Some(place)) = (back, place) else {
        state.kits[u] = Rc::default();
        return forget(state, u);
    };
    Rc::make_mut(&mut state.outfits)[u].standing.insert(0, place);
    Rc::make_mut(&mut state.kits[u]).insert(0, gear.kit);
    for (bearer, carried) in [(state.cmd_bearer.get_mut(u), gear.banner), (state.cmd_musician.get_mut(u), gear.musician)] {
        if let Some(bearer) = bearer.filter(|_| carried) {
            *bearer = Some(0);
        }
    }
}

/// The models in the first slots of `u` change places (`perm`: new slot -> old slot): each takes its gear along.
pub fn reorder(state: &mut State, u: usize, perm: &[usize]) {
    if state.outfits.get(u).is_none_or(|o| o.standing.len() < perm.len()) {
        return;
    }
    let to = |old: usize| perm.iter().position(|&p| p == old).unwrap_or(old);
    let (kits, standing) = (state.kits[u].clone(), state.outfits[u].standing.clone());
    for (new, &old) in perm.iter().enumerate() {
        Rc::make_mut(&mut state.kits[u])[new] = kits[old].clone();
        Rc::make_mut(&mut state.outfits)[u].standing[new] = standing[old];
    }
    if let Some(b) = state.bearers.get_mut(u) {
        let b = Rc::make_mut(b);
        b.iter_mut().for_each(|b| b.0 = to(b.0));
        b.sort_by_key(|b| b.0);
    }
    for bearer in [state.cmd_bearer.get_mut(u), state.cmd_musician.get_mut(u)].into_iter().flatten() {
        *bearer = bearer.map(to);
    }
}
