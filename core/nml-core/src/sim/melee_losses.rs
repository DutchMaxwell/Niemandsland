//! Melee reactions count losses on the bearer. Pool its hits with the unit's for one
//! save and casualty choice per reaction (AoF Deep-Sea Elves and GF Goblin Reclaimers, 3.6.1).
use super::{rule_on, say_melee, wounds_left, Ctx, Seams, ShootResult, State, Tray, UnitStatic};
use crate::acts::EPOCH_199_MARK_GRANTS;

pub(super) struct Bearer<'a> {
    index: usize,
    unit: &'a UnitStatic,
    ctx: &'a Ctx,
    alive: i64,
    wounds: i64,
}

/// Keep the original members even if the host or a singled-out Hero dies in the exchange.
pub(super) fn snapshot<'a>(
    statics: &'a [UnitStatic], state: &State, ti: usize, def: &'a Ctx, seams: Seams,
) -> Vec<Bearer<'a>> {
    let joined = seams.hero_attach && rule_on(seams.rules_epoch, EPOCH_199_MARK_GRANTS)
        && matches!(statics[state.roster.profile[ti]].system, "gf" | "aof");
    let heroes = state.attached[ti].iter().copied().filter(|&i| joined && state.alive[i] > 0);
    std::iter::once(ti).chain(heroes).filter_map(|index| {
        let unit = &statics[state.roster.profile[index]];
        let ctx = if index == ti { def } else { &unit.ctx };
        (ctx.retaliate_hits_per_wound > 0 || ctx.death_hits_per_kill > 0)
            .then(|| Bearer { index, unit, ctx, alive: state.alive[index], wounds: 0 })
    }).collect()
}

impl Bearer<'_> {
    /// Deathstrike counts earlier direct kills too. Retaliate starts at the weapon landing.
    pub(super) fn before_weapons(&mut self, state: &State) {
        self.wounds = wounds_left(state, self.index);
    }

    pub(super) fn retaliate(&self, state: &State, tray: &mut Tray, shot: &mut ShootResult) -> i64 {
        let taken = self.wounds - wounds_left(state, self.index);
        let rating = self.ctx.retaliate_hits_per_wound;
        if taken <= 0 || rating <= 0 { return 0; }
        let hits = rating * taken;
        let name = &self.unit.name;
        shot.log.push(format!("Retaliate: {name} lashes back — {hits} hits"));
        say_melee(tray, state.player[self.index], format!(
            "Retaliate: {name} lashes back — {hits} hit{} ({name}: {taken} wound{} × {rating})",
            if hits == 1 { "" } else { "s" }, if taken == 1 { "" } else { "s" },
        ));
        hits
    }

    pub(super) fn deathstrike(&self, state: &State, striker: &str, tray: &mut Tray, shot: &mut ShootResult) -> i64 {
        let killed = self.alive - state.alive[self.index];
        if killed <= 0 || self.ctx.death_hits_per_kill <= 0 { return 0; }
        let hits = self.ctx.death_hits_per_kill * killed;
        let rule = if self.unit.ctx.self_destruct_rating > 0 { "Self-Destruct" } else { "Deathstrike" };
        let name = &self.unit.name;
        shot.log.push(format!("Deathstrike/Self-Destruct: {name}'s dying models lash out — {striker} takes {hits} hits"));
        say_melee(tray, state.player[self.index], format!(
            "{rule}: {name}'s dying models lash out — {striker} takes {hits} hit{}",
            if hits == 1 { "" } else { "s" },
        ));
        hits
    }
}
