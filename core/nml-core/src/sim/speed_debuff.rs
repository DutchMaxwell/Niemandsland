//! The same live list supplies the owner's options and validates the answer on replay.
use super::*;

pub(super) fn by_model(rule: &str, epoch: u32) -> bool {
    rule == mods::SPEED_DEBUFF && rule_on(epoch, crate::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL)
}

pub(super) fn pick(
    statics: &[UnitStatic], state: &mut State, bearer: usize, b: &UtilityBuff,
    seams: Seams, board: Option<&Terrain>, mut tray: Option<&mut Tray>,
) {
    // Test sight below, with the specific carrier and target base both known.
    let all = UtilityBuff { max_targets: state.units() as i64, range_in: 18.0, needs_los: false, ..b.clone() };
    let mut keys = Vec::new();
    let mut picks = Vec::new();
    let source = rule_origin(state, bearer, &b.name, seams.rules_epoch);
    for u in utility_targets(statics, state, bearer, &all, seams, board) {
        // A single carrier must both see this base and reach it. Keep every other unit as a sight blocker.
        let mut pair = source.as_ref().clone();
        // Unit sight includes joined Heroes. They are separate candidates here.
        for &hero in &state.attached[u] { carrier_origin::narrow(state, &mut pair, hero, &[]); }
        for slot in 0..state.positions[u].len() {
            if state.wounds[u].get(slot).is_none_or(|&w| w <= 0) { continue; }
            carrier_origin::narrow(state, &mut pair, u, &[slot]);
            if (0..source.positions[bearer].len()).any(|s| {
                carrier_origin::narrow(&source, &mut pair, bearer, &[s]);
                utility_reach_in(&pair, bearer, u, seams.rules_epoch) <= all.range_in
                    && rule_sight(&pair, board, bearer, u, seams)
            }) {
                let number = state.speed_model_number(u, slot);
                keys.push(format!("{}#{slot}#{number}", state.roster.keys[u]));
                picks.push((u, mods::SpeedDebuff(slot, number)));
            }
        }
    }
    let (choice, how) = tray.as_deref_mut().map_or((None, ""), |t|
        before_attacking::one_of(t, state, seams, bearer, &b.name, &keys));
    let member = &statics[state.roster.profile[bearer]].name;
    let text = if let Some(&(u, pick)) = picks.get(choice.unwrap_or(0)) {
        state.mark_speed_debuff(u, pick);
        let target = &statics[state.roster.profile[u]].name;
        let model = crate::caster_group::model_label(state, u, pick.0);
        format!("Speed Debuff: {member} picks {target}, {model}, for its next move{how}")
    } else {
        format!("Speed Debuff: {member} finds no visible enemy model within 18\"")
    };
    if let Some(t) = tray {
        t.say(|| LogLine { rule: "utility_buff", category: Category::Combat, side: state.player[bearer], text, detail: None });
    }
}

/// Spend the pending adjustments of this activation together, even if a model stayed where it was.
pub(super) fn spend(statics: &[UnitStatic], state: &mut State, si: usize, mut tray: Option<&mut Tray>) {
    let host = state.attached_to[si].unwrap_or(si);
    for u in std::iter::once(host).chain(state.attached[host].iter().copied()) {
        let Some(picks) = state.speed_debuff.get_mut(u) else { continue };
        for mods::SpeedDebuff(slot, _) in std::mem::take(picks) {
            if let Some(t) = tray.as_deref_mut() {
                let target = &statics[state.roster.profile[u]].name;
                let model = crate::caster_group::model_label(state, u, slot);
                say_rule(t, "speed_debuff", state.player[u], || format!("Speed Debuff: {target}, {model}, spent on this move"));
            }
        }
    }
}
