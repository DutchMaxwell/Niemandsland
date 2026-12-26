use super::*;

impl Tray {
    /// An Advance may include a normal shot at this same defender. Keep its pick separate.
    pub(crate) fn offer_crossing_defense(&mut self, unit: usize, key: &str) {
        let id = format!("versatile_defense:{key}:crossing_strike");
        if let Some(c) = self.feed.as_mut().and_then(|f| f.free_choices.iter_mut().find(|c| c.id == id)) {
            c.defense_unit = Some(unit);
        } else {
            self.offer_free_for(id, None, Some(unit));
        }
    }
}

impl Ctx {
    /// GF and AoF army books 3.6.1, Versatile Defense. The Guarded family already checks the majority.
    pub(crate) fn picks_defense(&self) -> bool {
        self.guarded && self.guarded_name == "Versatile Defense" && self.unmoved_this_round()
            && rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
    }
}

/// Compare expected wounds using the actual groups and remaining attacks, including joined models.
/// The EV fold takes enemy hit modifiers in the attacker's sum. The dice fold reads vs_hit_mod directly.
fn wounds(groups: &[Shooter<'_>], def: &Ctx, gap_in: f64, charging: bool, impacts: &[(i64, i64)]) -> f64 {
    let mut total = 0.0;
    for group in groups {
        let att = Ctx { hit_mod: group.att.hit_mod + def.vs_hit_mod, hit_minus: group.att.hit_minus + def.vs_hit_minus, ..*group.att };
        for (&i, &n) in group.keep.iter().zip(group.attacks) {
            let mut p = group.profiles[i].clone();
            p.unstoppable_ev = p.unstoppable || att.unstoppable_mark || (p.range > 0 && att.unstoppable_aura);
            total += crate::combat::profile_ev_with_regen(&p, n, &att, def, gap_in, charging, def.regeneration);
        }
    }
    let armor = shielded_defense(def.defense, def.shielded_bonus(), def.def_floor());
    let defense = guarded_defense(armor, def.guarded, def.def_floor());
    let keep = if def.regeneration { 1.0 - crate::combat::success_chance(def.regen_target) } else { 1.0 };
    total + impacts.iter().map(|&(n, ap)| n as f64 * crate::combat::success_chance(IMPACT_HIT_TARGET)
        * (1.0 - crate::combat::block_chance(defense, ap, false)) * keep).sum::<f64>()
}

/// One pick before the first die of this attack. Keep the roster context intact for the next attack.
#[allow(clippy::too_many_arguments)]
pub(crate) fn pick(groups: &[Shooter<'_>], def: &Ctx, name: &str, gap_in: f64, charging: bool,
    impacts: &[(i64, i64)], impact_save: Option<bool>, tray: &mut Tray, out: &mut ShootResult) -> Option<Ctx> {
    if impact_save.is_none() && (!def.picks_defense() || (impacts.is_empty() && !groups.iter().any(|g| g.attacks.iter().any(|&n| n > 0)))) {
        return None;
    }
    let save = Ctx { guarded_charge_over_in: crate::combat::charge_gate_in(def.rules_epoch), ..*def };
    let evade = Ctx { guarded: false, vs_hit_mod: def.vs_hit_mod - 1, vs_hit_minus: def.vs_hit_minus - 1, ..*def };
    if let Some(guarded) = impact_save { return Some(if guarded { save } else { evade }); }
    let expected = |d: &Ctx| wounds(groups, d, gap_in, charging, impacts);
    // The hits a Blast spreads have hit already: only the Defense bonus still helps against them, so nothing is asked.
    let landed = impacts.is_empty() && groups.iter().all(|g| g.keep.iter().all(|&i| g.profiles[i].fixed_hits.is_some()));
    let mut hit = !landed && expected(&save) - expected(&evade) > 1e-9;
    let crossing = groups.iter().any(|g| g.att.strafe_volley);
    let offer = tray.feed().filter(|_| !landed).and_then(|f| f.free_choices.iter()
        .find(|c| c.defense_unit.is_some() && c.defense_unit == def.unit && c.reached.is_none()
            && c.id.ends_with(":crossing_strike") == crossing));
    if let Some(id) = offer.map(|c| c.id.clone()) {
        let key = id.split_once(':')?.1;
        let owner = if crossing { key.strip_suffix(":crossing_strike")? } else { key };
        let options = if hit { ["hit", "def"] } else { ["def", "hit"] };
        if let Some(answer) = tray.reach_free_hinted(&id, owner, options.map(String::from).to_vec()) {
            if !options.contains(&answer.as_str()) {
                tray.refuse_free(&id, format!("{answer} is not an option of {id} (options: def, hit)"));
            }
            hit = answer == "hit";
        }
    }
    let effect = if hit { "enemy gets -1 to hit" } else { "+1 Defense" };
    let line = format!("{name} (Versatile Defense): {effect}");
    say_rule(tray, "versatile_defense", def.side, || line.clone());
    out.log.push(line);
    Some(if hit { evade } else { save })
}
