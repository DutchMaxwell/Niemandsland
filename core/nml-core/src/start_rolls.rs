//! The inches rolled at the start of an activation (army books v3.6.1: Bounding, Nimble, Rapid Blink, Wave-Step, Wolfborn and their
//! Enhanced forms). They lengthen every move of this activation. In a unit whose members move by their own rules, from
//! `PENDING_EPOCH_JOINED_EXTRA_MOVES`, each rule name is rolled once, all its bearers share that roll, and nobody else goes further.
use crate::acts::{rule_on, PENDING_EPOCH_JOINED_EXTRA_MOVES};
use crate::model_allowance::{by_member, members};
use crate::rng::GodotRng;
use crate::state::State;
use crate::unit::{bounding_roll, PlaceSpec, UnitStatic};

/// The rolled inches of each member of a unit.
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct StartInches {
    /// What everybody has who is not in `own`.
    all: f64,
    own: Vec<(usize, f64)>,
}

impl StartInches {
    /// `inches` rolled by the unit `si` itself: its Hero has no part in them where he goes by his own rules.
    pub(crate) fn of_unit(state: &State, si: usize, inches: f64, rules_epoch: u32) -> Self {
        if asks_each(state, si, rules_epoch) { StartInches { all: 0.0, own: vec![(si, inches)] } } else { StartInches { all: inches, own: Vec::new() } }
    }

    /// The inches of the member `u`.
    pub(crate) fn of(&self, u: usize) -> f64 {
        self.own.iter().find(|(m, _)| *m == u).map_or(self.all, |(_, inches)| *inches)
    }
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
        out.own.push((u, inches));
        lines.push(format!("{}: {} +{inches:.0}\" on every move band this activation", spec.name, stat(u).name));
    }
    (out, lines)
}
