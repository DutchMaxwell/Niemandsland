//! How far a charge may go, in inches. One distance for the whole unit, or, where a joined Hero and his squad move each by their own
//! rules (`crate::model_allowance`), one for every member. Specification: `openspec/changes/joined-model-movement`.

use super::step::movers_of;
use crate::state::State;

/// The distance of one charge. A plain number holds for every model (`From<f64>`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ChargeBand {
    /// The furthest any model of the unit may go.
    pub far_in: f64,
    /// What each member may go, as (unit index, inches). Empty where one distance holds for all.
    pub own: Vec<(usize, f64)>,
}

impl From<f64> for ChargeBand {
    fn from(far_in: f64) -> Self { ChargeBand { far_in, own: Vec::new() } }
}

impl From<&ChargeBand> for ChargeBand {
    fn from(band: &ChargeBand) -> Self { band.clone() }
}

impl ChargeBand {
    /// The members' own distances. One number where they are all the same.
    pub fn of_members(own: Vec<(usize, f64)>) -> Self {
        let far_in = own.iter().map(|o| o.1).fold(0.0, f64::max);
        if own.iter().all(|o| o.1 == far_in) { far_in.into() } else { ChargeBand { far_in, own } }
    }

    /// What a model of `unit` may go.
    pub fn of(&self, unit: usize) -> f64 { self.own.iter().find(|o| o.0 == unit).map_or(self.far_in, |o| o.1.min(self.far_in)) }

    /// What each model of unit `u` may go: its own models first, then each joined Hero's.
    pub(crate) fn each(&self, state: &State, u: usize) -> Vec<f64> { movers_of(state, u).iter().map(|m| self.of(m.unit)).collect() }

    /// What the whole unit may go in one piece.
    pub fn slowest_in(&self) -> f64 { self.own.iter().map(|o| o.1).fold(self.far_in, f64::min) }

    /// The same under a limit for everybody, such as the 6" of Difficult Terrain.
    pub fn within(&self, cap_in: f64) -> Self { ChargeBand { far_in: self.far_in.min(cap_in), own: self.own.clone() } }
}
