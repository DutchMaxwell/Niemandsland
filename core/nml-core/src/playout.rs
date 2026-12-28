//! The ROLLOUT POLICY — `Policy::policy_candidates`
//! and `Policy::policy_step`, the greedy brain that plays every
//! imagined activation after the opener.
//!
//! It is deliberately a SMALLER menu than `menu::candidates`: hold (with the
//! best-EV shoot), the rush to the nearest objective, the
//! counter-charge, the patient advance. No retreat point, no second wave — the
//! search pays for depth here, not for breadth.
//!
//! Every helper is the one `menu.rs` already ports (`best_shoot`, `best_charge`,
//! `safe_advance`): the GDScript calls the SAME four statics from both menus, so
//! a second copy here would be a second thing to keep in step.
//!
//! Three parity rules run through the whole file and are load-bearing:
//!   * iteration is CAPTURE order, never hash order (the GDScript walks a
//!     Dictionary whose insertion order is roster order);
//!   * every argmax keeps the FIRST winner (`>`, never `>=`);
//!   * the build order of the candidate list is part of the contract, because
//!     `Policy::policy_step`'s tie-break is "first seen wins".

use crate::acts::{rule_on, EPOCH_80_ROLLOUT_CUMBERSOME, EPOCH_8_PLANNER_MENU};
use crate::gate;
use crate::io::{Action, Seams};
use crate::menu::{best_charge, best_shoot, safe_advance_at, Candidate, Tuning};
use crate::fitted::Fitted;
use crate::score::{score_with, NO_INCOMING};
use crate::mv::reach::ReachIndex;
use crate::sim::{
    reply_threat_opts, resolve_on_board_reach, trace_rule, Scratch, Unsupported, ADVANCE, CHARGE, HOLD,
    RUSH,
};
use crate::state::State;
use crate::terrain::{self, Terrain};
use crate::unit::UnitStatic;
use crate::{geom, IN2M, Objective};

/// The table half's own log line (#813, solo_controller.gd:2251) — the core's
/// demotion trace rides the same words, so both layers log the same rule.
const RUSH_DEMOTION_RULE: &str = "GF v3.5.1 p.7: a rush capped to the advance distance forfeits the shot for nothing — chose advances (demoted)";

/// Everything an imagined activation needs that does not change during a
/// rollout: the per-unit static closure, the board and the two A/B seams the
/// recording ran with.
#[derive(Clone, Copy)]
pub struct Policy<'a> {
    pub statics: &'a [UnitStatic],
    pub terrain: &'a Terrain,
    pub seams: Seams,
    /// NML-1073 M4-7 — the round's tier-2 obstacle index, built once from the
    /// planner's ROOT state (`plan::plan_with_rollout`) and shared by every
    /// imagined activation. `None` whenever `seams.path` is off, and also when
    /// the header carried no board.
    pub reach: Option<&'a ReachIndex>,
    /// The menu tuning — `Tuning::default()` everywhere except in a red proof.
    pub tuning: Tuning,
    /// TEST SEAM, `None` in every shipping call: forces every imagined
    /// activation onto the rich (`Some(true)`) or the cheap (`Some(false)`)
    /// leaf, instead of R9's `turn == me` split. It exists so a parity gate can
    /// PROVE that split is load-bearing rather than assert green against a
    /// rollout that might be scoring both sides the same way by accident.
    pub force_leaf: Option<bool>,
    /// NML-1142 — the trained eval, or `None` for the hand eval. It is the
    /// CALLER's job to leave this `None` unless the activation's recorded
    /// `AiMissionEval.fit_mode` was on; `Search::admissible` declines a
    /// `fit_mode` act that reaches it without one rather than quietly playing
    /// the other brain.
    pub fit: Option<&'a Fitted>,
    /// NML-1158b step 5 — the ORDER-mode policy net, or `None` for the hand
    /// order alone. Same contract as `fit`: the CALLER leaves this `None`
    /// unless `ActStatics.policy_mode == Order`; `Search::admissible`
    /// declines an `Order` act that reaches it without one.
    pub policy_net: Option<&'a crate::policy::Policy>,
    /// `Knobs::route_root` — the seams of the ROOT move (`resolve_root`), or
    /// `None`: the root resolves like every playout move (today's search).
    pub root_seams: Option<Seams>,
}

impl<'a> Policy<'a> {
    pub fn new(statics: &'a [UnitStatic], terrain: &'a Terrain, seams: Seams) -> Policy<'a> {
        Policy {
            statics,
            terrain,
            seams,
            reach: None,
            tuning: Tuning::default(),
            force_leaf: None,
            fit: None,
            policy_net: None,
            root_seams: None,
        }
    }

    /// `Policy::policy_candidates` — the restricted
    /// rollout menu, in build order:
    ///   1. HOLD, carrying the best-EV shoot when one exists;
    ///   2. RUSH to the nearest objective (stable on ties by `state.objectives`);
    ///   3. CHARGE on `menu::best_charge`;
    ///   4. the patient `menu::safe_advance`.
    ///      A SHAKEN unit gets its recovery hold and nothing else — the same rule
    ///      `plan()` applies (:132-133).
    pub fn policy_candidates(
        &self,
        state: &State,
        unit: usize,
        sc: &mut Scratch,
    ) -> Vec<Candidate> {
        let key = state.key(unit);
        if state.shaken[unit] {
            return vec![Candidate::hold(key)];
        }
        let shoot =
            best_shoot(state, self.statics, unit, sc, self.tuning, self.seams.rules_epoch, None);
        // G4-C7 (`EPOCH_73_V36`): a unit that starts out of coherency may only gather — the same one pick as the hand menu.
        if crate::menu::starts_incoherent(state, self.terrain, unit, self.seams.rules_epoch) {
            return crate::menu::regroup_menu(state, unit, shoot.filter(|_| self.seams.moved_shoot));
        }
        let mut hold = Candidate::hold(key);
        if let Some(e) = shoot {
            hold.shoot = Some(state.key(e).to_string());
        }
        let mut out = vec![hold];
        // The NEAREST objective, measured from the unit centre in the engine's
        // own f32 — `((o["pos"] as Vector3) - _centre(su)).length()` — sorted by
        // distance, stable on ties by their order in `state.objectives`.
        let centre = geom::centre(&state.positions[unit]);
        let mut sorted: Vec<(f64, Objective)> = state
            .objectives
            .iter()
            .map(|o| (geom::length(geom::sub(geom::to_f32(o.pos), centre)) as f64, *o))
            .collect();
        sorted.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
        // Rules 3.6 (SHO-16, `EPOCH_80_ROLLOUT_CUMBERSOME`, `Policy::policy_candidates`): a Cumbersome unit may only
        // Hold or Advance and fires no volley after moving: the hold row plus one plain Advance to the nearest objective.
        if rule_on(self.seams.rules_epoch, EPOCH_80_ROLLOUT_CUMBERSOME) && crate::menu::cumbersome_at(state, self.statics, unit) {
            for (_, o) in sorted.into_iter().take(1) {
                let mut c = Candidate::new(key, ADVANCE);
                c.dest = Some(o.pos);
                out.push(c);
            }
            return out;
        }
        for (_, o) in sorted.into_iter().take(1) {
            // #812 core half — GF v3.5.1 p.7: Rush forbids shooting, so a rush
            // whose EXECUTABLE distance (p.11 difficult cap, mv/step.rs:598)
            // cannot beat the advance band is dominated by advance + shoot.
            // Table parity (#813 table half, solo_controller.gd:2239-2244):
            // a Quick Shot carrier keeps the rush ("may shoot after using Rush
            // actions" — the volley is not forfeited), and the demotion needs
            // a legal target in range + LOS after the capped move — a capped
            // rush with NO shot forfeits nothing and stays RUSH.
            // Epoch-gated like the rule ports (acts::rule_on), so every record
            // below EPOCH_8_PLANNER_MENU replays its candidate menu byte-exact
            // (#821 is a NEW frozen gate: the epoch-7 fixtures were recorded
            // before the demotion existed and must keep their 109-wide menus).
            // A Rush that silences part of the unit is still dominated by the capped Advance.
            let quick_shot = crate::sim::rush_shooters(self.statics, state, unit, self.seams.rules_epoch).1.is_empty()
                || crate::sim::any_enemy_quick_shot_marked(state, unit, self.seams.rules_epoch);
            if rule_on(self.seams.rules_epoch, EPOCH_8_PLANNER_MENU)
                && !quick_shot
                && rush_dominated(state, self.statics, self.terrain, unit, o.pos, self.seams.rules_epoch)
            {
                let shot = self
                    .seams
                    .moved_shoot
                    .then(|| {
                        best_shoot(
                            state,
                            self.statics,
                            unit,
                            sc,
                            self.tuning,
                            self.seams.rules_epoch,
                            None,
                        )
                    })
                    .flatten();
                if shot.is_some()
                    && out.iter().any(|c| c.kind == ADVANCE && c.dest == Some(o.pos))
                {
                    trace_rule(
                        "rollout",
                        RUSH_DEMOTION_RULE,
                        &format!("{key}: rush to objective dropped — advance to the same goal exists"),
                    );
                } else if let Some(e) = shot {
                    let mut c = Candidate::new(key, ADVANCE);
                    c.dest = Some(o.pos);
                    c.shoot = Some(state.key(e).to_string());
                    // evmove — the demotion's own band read is the LIVE one,
                    // the same `rush_dominated` fold priced the decision with.
                    let (advance_in, _) = crate::sim::live_bands_of(self.statics, state, unit);
                    trace_rule(
                        "rollout",
                        RUSH_DEMOTION_RULE,
                        &format!(
                            "{key}: rush demoted to advance — capped to {advance_in:.1}\" — shot available ({})",
                            state.key(e)
                        ),
                    );
                    out.push(c);
                } else {
                    // The table's own shape (solo_controller.gd:2243-2244):
                    // no target in range + LOS after the capped move, no
                    // demotion — the RUSH candidate stays on the menu.
                    let mut c = Candidate::new(key, RUSH);
                    c.dest = Some(o.pos);
                    out.push(c);
                }
            } else {
                let mut c = Candidate::new(key, RUSH);
                c.dest = Some(o.pos);
                out.push(c);
            }
        }
        // Counter-charges exist in the mental game too (diagnosis 07.08.):
        // without this a committed unit could never be punished in a rollout,
        // so early commitment looked free.
        if let Some(e) = best_charge(
            state, self.terrain, self.statics, unit, sc, self.tuning, self.seams.rules_epoch, None,
        ) {
            let mut c = Candidate::new(key, CHARGE);
            c.dest = Some(geom::to_f64(geom::centre(&state.positions[e])));
            c.charge = Some(state.key(e).to_string());
            out.push(c);
        }
        if let Some(c) = safe_advance_at(state, self.terrain, unit, self.tuning, self.seams.rules_epoch) {
            out.push(c);
        }
        out
    }

    /// `Policy::policy_step` — the best restricted move
    /// of `player`'s un-activated units, or `None` when the side is dry.
    ///
    /// `rich` prices the leaf with the reply threat (our own side, R9: the
    /// danger-blind cheap leaf marched the imagined own army into the same
    /// overextension on every line); the imagined OPPONENT is stepped cheap,
    /// which is the conservative enemy model.
    ///
    /// The `playout_net` branch (:603-604) is NOT ported: a net-guided playout
    /// runs `AiClone.menu_tuples` + a trained network, which is not rules code.
    /// A corpus recorded with one is declined by the caller, never approximated.
    pub fn policy_step(
        &self,
        state: &State,
        player: i64,
        rich: bool,
        sc: &mut Scratch,
    ) -> Result<Option<Candidate>, Unsupported> {
        crate::playout_memo::run(self, state, player, rich, sc, |sc| self.policy_step_fresh(state, player, rich, sc))
    }

    fn policy_step_fresh(
        &self,
        state: &State,
        player: i64,
        rich: bool,
        sc: &mut Scratch,
    ) -> Result<Option<Candidate>, Unsupported> {
        let rich = self.force_leaf.unwrap_or(rich);
        let mut best: Option<Candidate> = None;
        let mut best_s = f64::NEG_INFINITY;
        for i in 0..state.units() {
            if !state.can_activate(i, player, self.seams.hero_attach, self.seams.rules_epoch) {
                continue;
            }
            for action in self.policy_candidates(state, i, sc) {
                let next = self.resolve(state, &action)?;
                let s = if rich {
                    let incoming = reply_threat_opts(self.statics, &next, player, self.seams.reply_opts(Some(self.terrain)));
                    score_with(&next, self.statics, player, &incoming, self.fit)
                } else {
                    score_with(&next, self.statics, player, NO_INCOMING, self.fit)
                };
                // The original node recorder sits here and is INERT without
                // NML_NODE_DUMP; the rollout it belongs to is byte-identical
                // with or without it, so this port has no counterpart.
                if s > best_s {
                    best_s = s;
                    best = Some(action);
                }
            }
        }
        Ok(best)
    }

    /// `BattleSim.resolve` against the live board — the one entry point every
    /// imagined activation goes through.
    /// The ROOT move — the menu's own resolve and a rollout's opening move — on
    /// `root_seams` when `route_root` set them, else exactly `resolve`.
    pub fn resolve_root(&self, state: &State, c: &Candidate) -> Result<State, Unsupported> {
        match self.root_seams {
            None => self.resolve(state, c),
            Some(seams) => {
                resolve_on_board_reach(self.statics, state, &c.action(), self.terrain, seams, self.reach)
            }
        }
    }

    /// `resolve_root` for the root MENU: a candidate whose landing the move door would refuse answers
    /// `Unsupported::IllegalLanding` (`Seams::legal_landing`), so the search never picks a move the table cannot land.
    pub fn resolve_root_legal(&self, state: &State, c: &Candidate) -> Result<State, Unsupported> {
        let seams = Seams { legal_landing: true, ..self.root_seams.unwrap_or(self.seams) };
        resolve_on_board_reach(self.statics, state, &c.action(), self.terrain, seams, self.reach)
    }

    pub fn resolve(&self, state: &State, c: &Candidate) -> Result<State, Unsupported> {
        let a: Action = c.action();
        resolve_on_board_reach(self.statics, state, &a, self.terrain, self.seams, self.reach)
    }
}

/// #812 core half — is the RUSH to `dest` dominated by an advance? Two arms,
/// both in INCHES (world positions are metres — `menu.rs:667` is the precedent):
///   * the goal already lies inside the advance band, so both actions reach it
///     and advance keeps the shot;
///   * the route cannot avoid difficult ground (the unit stands in it, or the
///     straight line crosses it), so `plain_move`'s p.11 cap (mv/step.rs:598)
///     shortens the rush to `DIFFICULT_MOVE_CAP_IN` — an executable rush at or
///     under the advance band. Strider/Flying are exempt via the recorded
///     p.13 read (`state.charge_no_difficult`), the same exemption the move
///     engine's `ignores_difficult` honours.
pub(crate) fn rush_dominated(
    state: &State, statics: &[UnitStatic], terrain: &Terrain, unit: usize, dest: [f64; 3], rules_epoch: u32,
) -> bool {
    let centre = geom::centre(&state.positions[unit]);
    let dist_in = geom::length(geom::sub(geom::to_f32(dest), centre)) as f64 / IN2M;
    // evmove — the LIVE advance band: the static band plus the granted solo
    // family's delta (`sim::live_bands_of`), the band the real move spends.
    let (advance_in, _) = crate::sim::live_bands_of(statics, state, unit);
    if dist_in <= advance_in + 1e-6 {
        return true;
    }
    if !terrain.is_valid() {
        return false;
    }
    let probe_r = state.charge_probe_r[unit];
    let capped = crate::model_allowance::held_ways(state, unit, centre, geom::to_f32(dest), rules_epoch).into_iter().any(|[from, to]| {
        terrain::base_in_terrain(from, terrain::standing_radius(probe_r, rules_epoch), terrain, terrain::is_difficult)
            || gate::crosses_difficult(from, to, probe_r, terrain, rules_epoch)
    });
    capped && dist_in.min(gate::DIFFICULT_MOVE_CAP_IN) <= advance_in + 1e-6
}

/// `other_player` — the first unit of the other
/// side in CAPTURE order; `player` itself when the state has no such unit.
/// Note it does NOT skip the dead: a wiped-out side still answers as "the other
/// player", so a caller that alternates seats sees a dry side instead of
/// spinning.
pub fn other_player(state: &State, player: i64) -> i64 {
    for i in 0..state.units() {
        if state.player[i] != player {
            return state.player[i];
        }
    }
    player
}

impl Candidate {
    /// The plain `{"unit","kind",...}` action dict `BattleSim.resolve` reads.
    pub fn action(&self) -> Action {
        Action {
            kind: self.kind,
            unit: self.unit.clone(),
            dest: self.dest,
            shoot: self.shoot.clone(),
            charge: self.charge.clone(),
            patient: self.patient,
            split: None,
            traced: None, teleport: None, }
    }

    /// `{"unit": key, "kind": AiDecision.Action.HOLD}` — the bare hold.
    pub fn hold(unit: &str) -> Candidate {
        Candidate::new(unit, HOLD)
    }
}
