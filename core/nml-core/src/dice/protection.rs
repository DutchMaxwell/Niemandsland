use super::{say_rule, Feat, FreeChoice, Tray};
use crate::state::State;

#[derive(Debug, Clone, Default)]
pub(crate) struct ProtectionTests {
    seen: Vec<SeenTest>,
}

#[derive(Debug, Clone)]
struct SeenTest {
    attack: String,
    owner: String,
    n: u32,
    id: String,
}

impl ProtectionTests {
    fn owner_of(&self, id: &str) -> Option<&str> {
        self.seen.iter().rev().find(|t| t.id == id).map(|t| t.owner.as_str())
    }

    fn begin(&mut self, attack: &str, owner: &str, fresh: bool) -> (String, bool) {
        if !fresh {
            if let Some(t) = self.seen.iter().rev().find(|t| t.attack == attack && t.owner == owner) {
                return (t.id.clone(), true);
            }
        }
        let n = self.seen.iter().filter(|t| t.attack == attack && t.owner == owner)
            .map(|t| t.n).max().unwrap_or(0) + 1;
        let id = if n == 1 { Feat::Protection.id(attack, owner) } else { Feat::Protection.id(&format!("{attack}#{n}"), owner) };
        self.seen.push(SeenTest { attack: attack.to_string(), owner: owner.to_string(), n, id: id.clone() });
        (id, false)
    }
}

/// Attacks whose every reached protection call is a fresh test within the same tray.
pub(crate) fn fresh_attack(attack: &str) -> bool {
    matches!(attack, "dangerous" | "melee" | "retaliate" | "deathstrike" | "retreating_strike"
        | "crossing_strike" | "crossing_attack" | "breath" | "storm" | "surprise" | "self_destruct" | "effect")
}

/// Allocate or reuse this activation test's stable choice id. Later occurrences are added to the
/// supplied transcript with no answer, so the table's step loop can ask its owner.
pub(crate) fn occurrence(tray: &mut Tray, state: &State, host: usize, attack: &str, fresh: bool, spent: bool) -> (String, bool) {
    let owner = state.key(host).to_string();
    let base = Feat::Protection.id(attack, &owner);
    let Some(feed) = tray.feed.as_mut() else { return (base, false) };
    let (id, reused) = feed.protection_tests.begin(attack, &owner, fresh);
    if !reused && id != base && !spent {
        let exists = feed.free_choices.iter().any(|c| c.id == id);
        let had_prior = feed.free_choices.iter().any(|c| {
            let Some(rest) = c.id.strip_prefix("feat:protection:") else { return false };
            let Some((attack_part, owner_part)) = rest.split_once(':') else { return false };
            attack_part.split('#').next() == Some(attack) && owner_part == owner
        });
        if !exists && had_prior {
            feed.free_choices.push(FreeChoice {
                defense_unit: None, parry: None, id: id.clone(), hints: Vec::new(), answer: None, reached: None,
                bad: None, lines: Vec::new(), line_casters: Vec::new(), landings: Vec::new(), order: 0,
            });
        }
    }
    (id, reused)
}

fn owner_of_id_below_243(id: &str) -> Option<&str> {
    let rest = id.strip_prefix("feat:protection:")?;
    let (_, owner) = rest.split_once(':')?;
    Some(owner)
}

/// Reach the exact Protection Feat choice at `index` (the old or a suffixed occurrence id) and log the answer once.
pub(crate) fn feat_choice_at(tray: &mut Tray, index: usize, name: &str, side: i64) -> Option<bool> {
    let (id, answer, reached, seen_owner) = {
        let feed = tray.feed()?;
        let c = feed.free_choices.get(index)?;
        (c.id.clone(), c.answer.clone(), c.reached.is_some(), feed.protection_tests.owner_of(&c.id).map(str::to_owned))
    };
    if reached {
        return Some(answer.as_deref() == Some("use"));
    }
    let owner = seen_owner.as_deref().or_else(|| owner_of_id_below_243(&id))?;
    let Some(answer) = tray.reach_free_hinted(&id, owner, vec!["use".into(), "keep".into()]) else {
        return Some(false);
    };
    let use_now = match answer.as_str() {
        "use" => true,
        "keep" => false,
        other => {
            tray.refuse_free(&id, format!("{other} is not an option of {id} (options: use, keep)"));
            return Some(false);
        }
    };
    say_rule(tray, "feat", side, || format!("{name} {} {}", if use_now { "uses" } else { "keeps" }, Feat::Protection.name()));
    Some(use_now)
}
