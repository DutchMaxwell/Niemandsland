//! GF and AoF army books 3.6.1 (Ferocious, Devout, Lucky, Destroyer, Warbound,
//! Infected and Havocbound). Measure before moving any charger.
use super::*;
use crate::regiment::Arc;

#[derive(Default)]
pub(super) struct ChargeClosest {
    host: bool,
    measured: bool,
    // Solo and unanimous charges need no allocation.
    exceptions: Vec<usize>,
    /// The side of the target's block this charge hit, for every rule of the melee that asks for it; `None` counts as the front.
    pub(super) side: Option<Arc>,
}

impl ChargeClosest {
    pub(super) fn uniform(host: bool) -> Self {
        Self { host, ..Self::default() }
    }

    pub(super) fn measure(statics: &[UnitStatic], state: &State, si: usize, ti: usize, seams: Seams, cover: Cover) -> Self {
        let scoped = rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
        let board = scoped.then(|| board_of(cover)).flatten();
        // The unit declares the charge. Each fighter measures to the same legal enemies.
        let closest = |from| {
            rule_on(seams.rules_epoch, crate::acts::EPOCH_110_EDITION_361)
                && closest_valid_target(state, from, ti, seams.rules_epoch, |e| {
                    valid_charge_target_on(state, board, statics, si, e, seams)
                })
        };
        let mut result = Self::uniform(closest(si));
        result.measured = scoped && matches!(statics[state.roster.profile[si]].system, "gf" | "aof");
        if result.measured {
            for &mi in &state.attached[si] {
                if state.alive[mi] > 0 && closest(mi) != result.host {
                    result.exceptions.push(mi);
                }
            }
        }
        result
    }

    /// The same charge, into `side` of the target's block.
    pub(super) fn into_side(self, side: Option<Arc>) -> Self {
        Self { side, ..self }
    }

    pub(super) fn hits_front(&self) -> bool {
        matches!(self.side, None | Some(Arc::Front))
    }

    /// May the charged unit `def` roll its Parry dice against this charge?
    pub(super) fn is_parried(&self, def: &Ctx) -> bool {
        !def.parry_front_only || self.hits_front()
    }

    /// Does the Brace of the charged unit cut the Impact dice of this charge?
    pub(super) fn is_braced(&self, rules_epoch: u32) -> bool {
        self.hits_front() || !rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BRACE_FRONT)
    }

    pub(super) fn for_member(&self, mi: usize) -> bool {
        self.host != self.exceptions.contains(&mi)
    }

    /// Keep the folded estimate unless the fighters disagree. Impact and Ravage
    /// are already counted for the unit, even when pricing its weapons separately.
    #[allow(clippy::too_many_arguments)]
    pub(super) fn estimate(
        &self, statics: &[UnitStatic], next: &State, si: usize, ti: usize, seams: Seams, gap_in: f64, sc: &mut Scratch,
    ) -> (f64, f64) {
        let mut att = ctx_of_melee(&statics[next.roster.profile[si]], next, si, seams.rules_epoch);
        att.resolution_cond_ap = seams.cond_ap_dice || rule_on(seams.rules_epoch, 1);
        att.measured_charge = self.measured;
        let mut def = with_cond_ap_state(ctx_of(&statics[next.roster.profile[ti]], next, ti), statics, next, ti, seams);
        if !self.is_parried(&def) {
            def.parry_dice = 0;
        }
        // As on the tray: a Fatigued block braces nobody. Loose units keep the price they had.
        let tired = next.fatigued[ti] && rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BRACE_FRONT)
            && crate::regiment::striking_rows_count(next, ti).is_some();
        if tired || !self.is_braced(seams.rules_epoch) {
            def.brace_models = 0;
        }
        let split = !self.exceptions.is_empty() && seams.hero_attach && !seams.no_engage_fold;
        let mut price = |mi: usize| {
            let mut ctx = Ctx { target_closest: self.for_member(mi), ..att };
            if mi != si {
                ctx.impact = 0;
                ctx.heavy_impact = 0;
                ctx.ravage = 0;
            }
            member_profiles_of(statics, next, mi, true, 0.0, Seams { hero_attach: seams.hero_attach && !split, ..seams }, sc);
            let profiles = folded_slice(&statics[next.roster.profile[mi]].melee, sc);
            let ev = melee_ev(profiles, &sc.attacks, &ctx, &def, true, gap_in);
            let phantom = scourge_phantom_ev(profiles, None, &sc.attacks, &ctx, &def, gap_in, true, seams.rules_epoch);
            (ev, phantom)
        };
        let (mut ev, mut phantom) = price(si);
        if split {
            for &mi in &next.attached[si] {
                if next.alive[mi] > 0 {
                    let (v, p) = price(mi);
                    ev += v;
                    phantom += p;
                }
            }
        }
        (ev, phantom)
    }
}
