//! Shaken recovery for AoF: Regiments (Advanced Rules v3.6.1 p.12).

use super::{rule_on, Category, LogLine, Seams, State, Tray, UnitStatic};
use crate::acts::PENDING_EPOCH_AOFR_SHAKEN_PIVOT;
use crate::dice::ShootResult;
use crate::regiment::{block, Block};
use crate::regiment_move::MOVE_TURN_RAD;
use crate::rules::has_special_rule;
use crate::sim::post_melee_block::turned;
use crate::terrain::Terrain;

pub(super) fn block_at(state: &State, u: usize, epoch: u32) -> Option<Block> {
    if !rule_on(epoch, PENDING_EPOCH_AOFR_SHAKEN_PIVOT) {
        return None;
    }
    block(state, u)
}

/// Owner answer `pivot:<signed degrees>`. Zero keeps the current facing.
pub(super) fn pivot_id(unit: &str) -> String {
    format!("shaken_pivot:{unit}")
}

/// AI layer. Turn in whole degrees toward the nearest living enemy.
fn ai_turn_deg(state: &State, u: usize, from: &Block) -> f64 {
    let Some(e) = crate::menu::nearest_enemy(state, u) else { return 0.0 };
    let target = block(state, e).map_or_else(|| crate::geom::centre(&state.positions[e]).map(f64::from), |b| b.centre);
    let [x, z] = from.to_local(target);
    x.atan2(z).clamp(-MOVE_TURN_RAD, MOVE_TURN_RAD).to_degrees().round()
}

/// Resolve once, immediately before the idle activation clears Shaken.
pub(crate) fn recover(
    state: &mut State,
    u: usize,
    profile: &UnitStatic,
    ground: Option<&Terrain>,
    seams: Seams,
    mut dice: Option<(&mut Tray, &mut ShootResult)>,
) {
    let Some(from) = block_at(state, u, seams.rules_epoch) else { return };
    let owner = &state.roster.keys[u];
    let id = pivot_id(owner);
    let answer = dice.as_mut().and_then(|(tray, _)| tray.reach_free(&id, owner));
    let answered = answer.is_some();
    // Immobile (p.16) may restrict the unit to Hold without flagging forced movement.
    let printed = state.profile(u);
    if profile.unmovable
        || has_special_rule(&printed.special_rules, "Immobile")
        || has_special_rule(&printed.item_grants, "Immobile")
    {
        if let Some((tray, _)) = dice {
            tray.refuse_free(&id, "Immobile prevents a Shaken pivot.".into());
        }
        return;
    }
    let deg = if let Some(value) = answer {
        let limit = MOVE_TURN_RAD.to_degrees();
        let turn = value.strip_prefix("pivot:").and_then(|s| s.parse::<f64>().ok());
        let Some(deg) = turn.filter(|d| d.abs() <= limit) else {
            if let Some((tray, _)) = dice {
                tray.refuse_free(&id, format!("Shaken requires pivot:<degrees> between -{limit} and {limit}."));
            }
            return;
        };
        deg
    } else {
        ai_turn_deg(state, u, &from)
    };
    if deg == 0.0 {
        return;
    }
    // The turn must end on a legal place and never leave the table: the owner hears why not, the computer stays.
    let next = match turned(state, u, &profile.name, from.facing_rad + deg.to_radians(), seams, ground.unwrap_or(&Terrain::default())) {
        Ok(next) => next,
        Err(why) => {
            if let Some((tray, _)) = dice.filter(|_| answered) {
                tray.refuse_free(&id, why);
            }
            return;
        }
    };
    state.regiment[u] = next.regiment[u];
    for member in std::iter::once(u).chain(state.attached[u].clone().into_iter().filter(|_| seams.hero_attach)) {
        state.positions[member] = next.positions[member].clone();
    }
    if let Some((tray, shot)) = dice {
        let text = format!("Shaken: {} turns {deg} degrees and stays idle", profile.name);
        tray.say(|| LogLine {
            rule: "shaken",
            category: Category::Movement,
            side: state.player[u],
            text: text.clone(),
            detail: None,
        });
        shot.log.push(text);
    }
}
