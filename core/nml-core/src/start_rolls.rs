//! The inches rolled at the start of an activation (army books v3.6.1: Bounding, Nimble, Rapid Blink, Wave-Step, Wolfborn and their
//! Enhanced forms). They lengthen every move of this activation. In a unit whose members move by their own rules, from
//! `PENDING_EPOCH_JOINED_EXTRA_MOVES`, each rule name is rolled once, all its bearers share that roll, and nobody else goes further.
use crate::acts::{rule_on, PENDING_EPOCH_JOINED_EXTRA_MOVES};
use crate::model_allowance::{by_member, members};
use crate::rng::GodotRng;
use crate::state::State;
use crate::unit::{bounding_roll, PlaceSpec, UnitStatic};

/// The rolled inches of a unit: one number, or each bearer's own under his unit key.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct StartInches {
    pub unit: f64,
    pub own: Vec<(String, f64)>,
}

impl From<f64> for StartInches {
    fn from(inches: f64) -> Self { StartInches { unit: inches, own: Vec::new() } }
}

impl StartInches {
    /// The inches of the member `u` of the unit `si`. One number is the roll of `si` itself: where the members roll for themselves nobody
    /// else has a part in it.
    pub fn of(&self, state: &State, si: usize, u: usize, rules_epoch: u32) -> f64 {
        let own = |(k, inches): &(String, f64)| (k == state.key(u)).then_some(*inches);
        let none = !self.own.is_empty() || (u != si && asks_each(state, si, rules_epoch));
        self.own.iter().find_map(own).unwrap_or(if none { 0.0 } else { self.unit }).max(0.0)
    }

    /// The same inches as the rolls of a recorded act.
    pub(crate) fn traced(&self) -> Vec<crate::io::TracedRoll> {
        let roll = |unit: Option<String>, inches: f64| crate::io::TracedRoll { tag: "bounding_d3".into(), faces: Vec::new(), plus: inches as i64, unit };
        let unit = (self.unit > 0.0).then(|| roll(None, self.unit));
        unit.into_iter().chain(self.own.iter().map(|(k, inches)| roll(Some(k.clone()), *inches))).collect()
    }

    pub fn is_none(&self) -> bool { self.unit == 0.0 && self.own.is_empty() }

    /// The largest roll of them.
    pub(crate) fn most(&self) -> f64 { self.own.iter().map(|(_, inches)| *inches).fold(self.unit, f64::max) }
}

/// Does each member of `si`'s unit roll for himself?
pub(crate) fn asks_each(state: &State, si: usize, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_JOINED_EXTRA_MOVES) && by_member(state, si, rules_epoch)
}

/// The rule a name of the family is rolled for: an Enhanced form lengthens the roll of the rule it enhances.
fn rolled_as(spec: &PlaceSpec) -> &str {
    spec.name.strip_prefix("Enhanced ").unwrap_or(&spec.name)
}

/// One roll for each rule name of the living members, the squad's first. Where one bearer has the Enhanced form it takes two dice: he
/// adds both, the others the first. The lines name each bearer, his own rule and his inches.
pub(crate) fn roll_each(statics: &[UnitStatic], state: &State, si: usize, rules_epoch: u32, rng: &mut GodotRng) -> (StartInches, Vec<String>) {
    let stat = |u: usize| &statics[state.roster.profile[u]];
    let bearers: Vec<(usize, &PlaceSpec)> = members(state, si, rules_epoch).into_iter().filter_map(|u| Some((u, stat(u).bounding_place.as_ref()?))).collect();
    let (mut rolled, mut out, mut lines): (Vec<(&str, Vec<i64>)>, _, _) = (Vec::new(), StartInches::default(), Vec::new());
    for &(u, spec) in &bearers {
        let name = rolled_as(spec);
        if !rolled.iter().any(|(n, _)| *n == name) {
            let most = bearers.iter().map(|b| b.1).filter(|s| rolled_as(s) == name).max_by_key(|s| s.dice).unwrap_or(spec);
            rolled.push((name, bounding_roll(most, rng)));
        }
        let faces = rolled.iter().find(|(n, _)| *n == name).map_or(&[][..], |(_, faces)| faces);
        let inches = faces.iter().take(spec.dice.max(1) as usize).sum::<i64>() as f64 + spec.plus;
        out.own.push((state.key(u).to_string(), inches));
        lines.push(format!("{}: {} +{inches:.0}\" on every move band this activation", spec.name, stat(u).name));
    }
    (out, lines)
}
