//! How far a charge may go, in inches. One distance for the whole unit, or, where a joined Hero and his squad move each by their own
//! rules (`crate::model_allowance`), one for every member. Specification: `openspec/changes/joined-model-movement`.

use super::step::{movers_of, Mover};
use crate::activation::start_step;
use crate::state::State;

/// The distance of one charge. A plain number holds for every model (`From<f64>`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ChargeBand {
    /// The furthest any model of the unit may go.
    pub far_in: f64,
    /// What each member may go, as (unit index, inches). Empty where one distance holds for all.
    pub own: Vec<(usize, f64)>,
    /// Individual limits fixed at take-off. A later snap can happen after the adjustment was spent.
    pub models: Vec<(Mover, f64)>,
}

impl From<f64> for ChargeBand {
    fn from(far_in: f64) -> Self { ChargeBand { far_in, ..Default::default() } }
}

impl From<&ChargeBand> for ChargeBand {
    fn from(band: &ChargeBand) -> Self { band.clone() }
}

impl ChargeBand {
    /// The members' own distances. One number where they are all the same.
    pub fn of_members(own: Vec<(usize, f64)>) -> Self {
        let far_in = own.iter().map(|o| o.1).fold(0.0, f64::max);
        if own.iter().all(|o| o.1 == far_in) { far_in.into() } else { ChargeBand { far_in, own, ..Default::default() } }
    }

    /// The table returns the declaration in mover order, or the survivors in their new order.
    pub fn from_models(state: &State, si: usize, limits: &[f64]) -> Option<Self> {
        let movers = movers_of(state, si);
        if movers.is_empty() || movers.len() != limits.len() || limits.iter().any(|b| !b.is_finite() || *b < 0.0) { return None; }
        let mut own: Vec<(usize, f64)> = Vec::new();
        for (m, &b) in movers.iter().zip(limits) {
            if let Some(last) = own.last_mut().filter(|v| v.0 == m.unit) { last.1 = last.1.max(b); }
            else { own.push((m.unit, b)); }
        }
        Some(Self { far_in: limits.iter().copied().fold(0.0, f64::max), own,
            models: movers.into_iter().zip(limits.iter().copied()).collect() })
    }

    /// Whether any limit was worked out for this walk yet.
    pub(crate) fn has_limits(&self) -> bool { self.far_in > 0.0 || !self.own.is_empty() || !self.models.is_empty() }

    /// What a model of `unit` may go.
    pub fn of(&self, unit: usize) -> f64 { self.own.iter().find(|o| o.0 == unit).map_or(self.far_in, |o| o.1.min(self.far_in)) }

    pub(crate) fn mover(&self, m: Mover) -> f64 {
        self.models.iter().find(|(who, _)| *who == m).map_or_else(|| self.of(m.unit), |(_, inches)| inches.min(self.far_in))
    }

    /// Losses renumber models after the adjustment was spent. Match each survivor to its recorded landing.
    pub(crate) fn survivors(&mut self, now: &State, si: usize, ends: impl Iterator<Item = (Mover, [f64; 3])> + Clone) {
        if self.models.is_empty() { return; }
        let left = movers_of(now, si);
        if left.len() == self.models.len() { return; }
        self.models = left.into_iter().map(|m| {
            let was = ends.clone().find(|(o, e)| o.unit == m.unit && *e == now.positions[m.unit][m.model])
                .and_then(|(old, _)| self.models.iter().find(|(o, _)| *o == old));
            (m, was.map_or_else(|| self.models.iter().filter(|(o, _)| o.unit == m.unit)
                .map(|p| p.1).fold(self.far_in, f64::min), |(_, inches)| *inches))
        }).collect();
    }

    /// What each model of unit `u` may go: its own models first, then each joined Hero's.
    pub(crate) fn each(&self, state: &State, u: usize) -> Vec<f64> { movers_of(state, u).iter().map(|m| self.mover(*m)).collect() }

    /// What the whole unit may go in one piece.
    pub fn slowest_in(&self) -> f64 { self.own.iter().map(|o| o.1).chain(self.models.iter().map(|o| o.1)).fold(self.far_in, f64::min) }

    /// The same under a limit for everybody.
    pub fn within(&self, cap_in: f64) -> Self { ChargeBand { far_in: self.far_in.min(cap_in), ..self.clone() } }

    /// The same where Difficult Terrain holds the unit `si`: 6" and the inches each member rolled (`start_step`).
    pub(crate) fn held(&self, state: &State, si: usize, rules_epoch: u32) -> Self {
        let caps = start_step::caps(state, si, rules_epoch);
        if caps.iter().all(|c| c.1 == caps[0].1) { return self.within(caps[0].1); }
        let own = caps.iter().map(|&(u, cap)| (u, self.of(u).min(cap))).collect();
        let cap = |m: &Mover| caps.iter().find(|c| c.0 == m.unit).map_or(self.far_in, |c| c.1);
        ChargeBand { models: self.models.iter().map(|(m, inches)| (*m, inches.min(cap(m)))).collect(), ..ChargeBand::of_members(own) }
    }

    /// Does nobody go further than that anyway?
    pub(crate) fn is_held(&self, state: &State, si: usize, rules_epoch: u32) -> bool {
        let held = self.held(state, si, rules_epoch);
        self.far_in <= held.far_in + 1e-6 && held.own.iter().all(|&(u, cap)| self.of(u) <= cap + 1e-6)
    }
}
