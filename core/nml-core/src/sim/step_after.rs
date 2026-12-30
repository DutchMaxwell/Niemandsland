//! The step after an attack in a unit with a joined Hero (army books v3.6.1: Hit & Run, Guerrilla, Harassing, Hit & Run Shooter, Hit & Run
//! Fighter; GF / AoF Core Rules v3.6.1 p. 2, Hero): from `PENDING_EPOCH_JOINED_EXTRA_MOVES` each surviving bearer has his own, once per
//! round for all five names, after he fired himself or was in the melee. Below it, and in every other game, the unit steps as one.
use super::*;

/// A member that is set down no more than these inches away has not moved: the tolerance of every drag's allowance.
pub(super) const STILL_IN: f64 = 0.01;

/// A member who may step, the name of his rule and its inches.
pub(super) type Stepper = (usize, String, f32);

/// The squad and its Heroes, the fallen too, where each has a step of his own: nobody below 249, in another game or without a Hero.
pub(super) fn own_steps(state: &State, u: usize, epoch: u32) -> Vec<usize> {
    let host = state.attached_to[u].unwrap_or(u);
    if state.attached[host].is_empty() || !crate::start_rolls::each_for_himself(state, u, epoch) { return Vec::new(); }
    std::iter::once(host).chain(state.attached[host].iter().copied()).collect()
}

/// These members rolled attacks in a volley or a strike, a miss counts. It stays theirs when others fall. The `first` ones of an activation
/// wipe out who fired in an earlier one; where nobody fires, as at an End after a lost connection, the note of the shot that was made stays.
pub(super) fn note_shots(state: &mut State, who: &[usize], first: bool, epoch: u32) {
    for u in who.first().filter(|_| first).map_or_else(Vec::new, |&u| own_steps(state, u, epoch)) { state.fired_round[u] = -1; }
    for &u in who { if own_steps(state, u, epoch).contains(&u) { state.fired_round[u] = state.round; } }
}

/// Has a unit of this profile a rule for the step after a volley (`after_shoot`) or a melee?
pub(super) fn carries(us: &UnitStatic, after_shoot: bool) -> bool {
    us.hit_and_run_active || if after_shoot { us.hit_and_run_shooter_active } else { us.hit_and_run_fighter_active }
}

/// Does the Enhanced form `name` of `u` count? Only while most models of the whole unit have the rule it enhances.
pub(super) fn enhanced(state: &State, u: usize, name: &str) -> bool {
    living_majority(state, u, name.strip_prefix("Enhanced ").unwrap_or(name)) == Some(true)
}

/// The members of `si`'s unit that may step now, each with the name of his rule and its inches. `None`: the unit steps as one.
pub(super) fn steppers(statics: &[UnitStatic], state: &State, si: usize, after_shoot: bool, epoch: u32) -> Option<Vec<Stepper>> {
    let all = own_steps(state, si, epoch);
    if all.is_empty() { return None; }
    let may = |&u: &usize| state.alive[u] > 0 && carries(&statics[state.roster.profile[u]], after_shoot) && (!after_shoot || state.fired_round[u] == state.round) && !step_taken(state, u, epoch);
    Some(all.into_iter().filter(may).map(|u| {
        let us = &statics[state.roster.profile[u]];
        if !us.hit_and_run_rule.is_empty() && enhanced(state, u, &us.hit_and_run_rule) { return (u, us.hit_and_run_rule.clone(), us.hit_and_run_move_in); }
        let half = if after_shoot { "Hit & Run Shooter" } else { "Hit & Run Fighter" };
        (u, hit_and_run_name(state, u, if us.hit_and_run_active { "Hit & Run" } else { half }, epoch).to_string(), HIT_AND_RUN_MOVE_IN)
    }).collect())
}

/// The least gap between the bases of two units in inches, a joined Hero's among them where each member has a step of his own. From
/// `PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE` a block and its enemy measure from every real base, a joined Hero's too.
pub(super) fn gap_in(state: &State, si: usize, e: usize) -> f64 {
    let real = rule_on(state.command_epoch, crate::acts::PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE);
    if let Some(gap) = real.then(|| crate::regiment_move::units_gap_in(state, si, e)).flatten() { return gap; }
    let of = |u: usize| Some(own_steps(state, u, state.command_epoch)).filter(|all| !all.is_empty()).unwrap_or(vec![u]);
    let theirs = of(e);
    of(si).into_iter().flat_map(|a| theirs.iter().map(move |&b| range_gap_in(state, &state.positions[a], a, b))).fold(f64::INFINITY, f64::min)
}

/// The rule names of `who`, each once.
pub(super) fn names(who: &[Stepper]) -> String {
    let mut all: Vec<&str> = Vec::new();
    for (_, rule, _) in who { if !all.contains(&rule.as_str()) { all.push(rule); } }
    all.join(" / ")
}

/// How far they can go together.
pub(super) fn least_in(who: &[Stepper]) -> f32 {
    who.iter().map(|w| w.2).fold(f32::INFINITY, f32::min)
}

/// What `says` makes of each one's rule, name and inches.
pub(super) fn each_says(statics: &[UnitStatic], state: &State, who: &[Stepper], says: impl Fn(&str, &str, f32) -> String) -> String {
    who.iter().map(|w| says(&w.1, &statics[state.roster.profile[w.0]].name, w.2)).collect::<Vec<_>>().join("; ")
}

/// The computer's step where only `who` of the unit may go: straight away from the enemy nearest to the first of them, the others stand. The
/// planner of every walk finds the way and gives a model without a step no inches. They go as far as the unit still stands together.
/// The way, the board after it and who went.
pub(super) fn alone(statics: &[UnitStatic], state: &State, si: usize, who: &[Stepper], hero_attach: bool, t: &Terrain, epoch: u32)
    -> Option<(crate::mv::step::Landing, State, Vec<Stepper>)> {
    let foe = geom::centre(&state.positions[nearest_enemy_of(state, who.first()?.0)?]);
    let (me, unit) = (geom::centre(&state.positions[who[0].0]), crate::mv::step::unit_centre(state, si));
    let dest = [unit[0] + me[0] - foe[0], unit[1], unit[2] + me[2] - foe[2]];
    let rules = crate::mv::step::MoveRules { rules_epoch: epoch };
    let chain = crate::model_allowance::members(state, si, epoch);
    (1..=SHORTER).rev().find_map(|part| {
        let inches = f64::from(least_in(who) * part as f32 / SHORTER as f32);
        let limits: Vec<f64> = crate::mv::step::movers(state, si).map(|m| if who.iter().any(|w| w.0 == m.unit) { inches } else { 0.0 }).collect();
        let land = rules.plain_move_with_limits(state, t, si, dest, inches, hero_attach, true, crate::mv::FAST_PLANNER_GUARD, &limits)?;
        let mut next = state.clone();
        land.place(&mut next);
        // The planner counts in other units: who only came back rounded stands where he stood.
        for &u in &chain { if farthest_in(state, &next, u) <= STILL_IN { next.positions[u].clone_from(&state.positions[u]); } }
        let went = stepped(statics, (state, &next), &chain, who).ok().filter(|went| !went.is_empty() && rules.unit_coherent_now(&next, t, si, true))?;
        Some((land, next, who.iter().filter(|w| went.contains(&w.0)).cloned().collect()))
    })
}

/// So many lengths of such a step are tried, the whole one first.
const SHORTER: u32 = 6;

/// The line of a unit that keeps its place although a part of it may step.
pub(super) fn stays_put(statics: &[UnitStatic], state: &State, si: usize, name: &str, after_shoot: bool, epoch: u32) -> String {
    match steppers(statics, state, si, after_shoot, epoch) {
        Some(who) => format!("{}: {name} stays put - who may step finds no place with the unit", names(&who)),
        None => format!("Hit & Run: {name} stays put - not every model in the unit has the rule"),
    }
}

/// The line of a player who keeps the unit where it is: each one who could have gone, by his own name.
pub(super) fn stays(statics: &[UnitStatic], state: &State, each: Option<&[Stepper]>, rule: &str, name: &str) -> String {
    let says = |rule: &str, name: &str| format!("{rule}: {name} stays put");
    each.map_or_else(|| says(rule, name), |who| each_says(statics, state, who, |rule, name, _| says(rule, name)))
}

/// The inches of the model of `u` that went farthest between `from` and `to`.
fn farthest_in(from: &State, to: &State, u: usize) -> f64 {
    from.positions[u].iter().zip(&to.positions[u]).map(|(a, b)| (b[0] - a[0]).hypot(b[2] - a[2]) / IN2M).fold(0.0, f64::max)
}

/// Who moved between `from` and `to`, or why the step is refused: a member goes no further than his own rule lets him, the others stand.
pub(super) fn stepped(statics: &[UnitStatic], (from, to): (&State, &State), chain: &[usize], who: &[Stepper]) -> Result<Vec<usize>, String> {
    let mut moved = Vec::new();
    for &u in chain {
        let far = farthest_in(from, to, u);
        let may = who.iter().find(|w| w.0 == u).map_or(0.0, |w| f64::from(w.2));
        if far > may + STILL_IN { return Err(format!("{}: a model moved {far:.1}\" - it may step {may:.1}\"", statics[from.roster.profile[u]].name)); }
        if far > 0.0 { moved.push(u); }
    }
    Ok(moved)
}
