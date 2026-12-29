//! The gear of a model that stands up again (Reanimation; army books v3.6.1 Robot Legions, Vampiric Undead).
//! The table never asks: there a return is a step of its own, and the action reads the gear of every living model anew.
use crate::acts::{rule_on, PENDING_EPOCH_RETURNED_MODEL_GEAR};
use crate::state::{Kit, State};
use std::rc::Rc;

/// What one model carries: its kit, the rules its items give (`State::bearers`), and the Banner or the Musician's instrument.
#[derive(Debug, Clone, PartialEq)]
pub struct Gear {
    kit: Kit,
    rules: Vec<String>,
    banner: bool,
    musician: bool,
}

/// The gear of the models of `u` that stand, by slot; empty where the unit carries no kits.
fn standing(state: &State, u: usize) -> Vec<Gear> {
    let at = |bearer: Option<Option<usize>>, slot: usize| bearer.flatten() == Some(slot);
    state.kits.get(u).map_or_else(Vec::new, |kits| kits.iter().enumerate().map(|(slot, kit)| Gear {
        kit: kit.clone(),
        rules: state.bearers.get(u).map_or_else(Vec::new, |b| b.iter().filter(|b| b.0 == slot).map(|b| b.1.clone()).collect()),
        banner: at(state.cmd_bearer.get(u).copied(), slot),
        musician: at(state.musician_bearer(u), slot),
    }).collect())
}

/// `State::gear_at_start`: the gear of every unit that stands whole in `state`; none for a unit that has already lost a model.
pub fn at_start(state: &State, rules_epoch: u32) -> Rc<Vec<Vec<Gear>>> {
    if !rule_on(rules_epoch, PENDING_EPOCH_RETURNED_MODEL_GEAR) {
        return Rc::default();
    }
    let whole = |u: usize| state.kits.get(u).is_some_and(|k| k.len() == state.profile(u).wounds_max.len());
    Rc::new((0..state.units()).map(|u| if whole(u) { standing(state, u) } else { Vec::new() }).collect())
}

/// A casualty of `u` stands up again at slot 0: what the others carry moves one slot back with them, and the model has its own gear, the
/// last of the fallen as the casualties stand up. Where the start is not known its kit stays unknown, and with it the unit's kits.
pub fn stand_up(state: &mut State, u: usize) {
    let mut fallen = state.gear_at_start.get(u).cloned().unwrap_or_default();
    for gear in standing(state, u) {
        if let Some(i) = fallen.iter().position(|f| *f == gear) {
            fallen.remove(i);
        }
    }
    let back = fallen.pop().filter(|_| state.kits[u].len() + 1 == state.positions[u].len());
    for bearer in [state.cmd_bearer.get_mut(u), state.cmd_musician.get_mut(u)].into_iter().flatten() {
        *bearer = bearer.map(|slot| slot + 1);
    }
    let mut rules: Vec<(usize, String)> = back.iter().flat_map(|g| g.rules.iter().map(|r| (0, r.clone()))).collect();
    if let Some(b) = state.bearers.get_mut(u) {
        rules.extend(b.iter().map(|(slot, rule)| (slot + 1, rule.clone())));
        *b = Rc::new(rules);
    }
    let Some(gear) = back else {
        state.kits[u] = Rc::default();
        return;
    };
    Rc::make_mut(&mut state.kits[u]).insert(0, gear.kit);
    for (bearer, carried) in [(state.cmd_bearer.get_mut(u), gear.banner), (state.cmd_musician.get_mut(u), gear.musician)] {
        if let Some(bearer) = bearer.filter(|_| carried) {
            *bearer = Some(0);
        }
    }
}
