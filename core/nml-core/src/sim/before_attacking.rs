//! The owner's picks (`tag_target:..`): the ids an activation may ask and the card the table prints for each.

use super::*;

/// The card a human owner answers: the table prints these words and works none of them out. `{unit}` stands for the bearer's
/// name as the table shows it.
pub struct PickCard {
    pub title: String,
    pub text: String,
    pub ok: &'static str,
    pub cancel: &'static str,
    /// The short name the other table's waiting line uses.
    pub name: String,
    pub max: usize,
}

/// The tag rule of `bearer` that is still open, in the order its beats ask (Piercing Tag first).
fn open_tag(statics: &[UnitStatic], state: &State, bearer: usize) -> Option<&'static str> {
    let s = &statics[state.roster.profile[bearer]];
    let tag = s.piercing_tags.iter().any(|t| t.name == "Piercing Tag");
    if tag && !state.piercing_tag_used[bearer] {
        return Some("Piercing Tag");
    }
    ["Precision Target", "Precision Tag"].into_iter().find(|name| {
        s.utility_buffs.iter().any(|b| b.name == *name) && !state.precision_used[bearer].iter().any(|u| u == name)
    })
}

/// The `tag_target:` ids the activation of `si` may ask its owner: the table offers them, the core asks where there is a choice.
pub fn open_pick_ids(statics: &[UnitStatic], state: &State, si: usize, seams: Seams) -> Vec<String> {
    let mut bearers = vec![si];
    if seams.hero_attach {
        bearers.extend(state.attached[si].iter().copied());
    }
    bearers
        .into_iter()
        .filter(|&u| state.alive[u] > 0 && open_tag(statics, state, u).is_some())
        .map(|u| format!("tag_target:{}", state.roster.keys[u]))
        .collect()
}

/// The card of the choice `id`, `max` = how many the core's options allow; `None` for a choice the core writes no card for.
pub fn pick_card(statics: &[UnitStatic], state: &State, id: &str, max: usize) -> Option<PickCard> {
    let mut parts = id.split(':');
    let (kind, key, third) = (parts.next()?, parts.next()?, parts.next());
    let card = |title: &str, text: String, ok, cancel| {
        Some(PickCard { title: title.to_string(), text, ok, cancel, name: format!("{title} target"), max })
    };
    if kind == "post_melee" && id.ends_with(":target") {
        return card("Retreating Strike", "{unit}'s Retreating Strike: check 1 enemy:".into(), "Strike", "Nearest");
    }
    if kind != "tag_target" || third.is_some() {
        return None;
    }
    let rule = open_tag(statics, state, *state.roster.index.get(key)?).unwrap_or("Precision Tag");
    let text = match (rule, max > 1) {
        ("Precision Target", true) => format!("{{unit}}'s {rule}: check up to {max} enemies (1 token each):"),
        ("Precision Target", false) => format!("{{unit}}'s {rule}: check 1 enemy (1 token):"),
        (_, true) => format!("{{unit}}'s {rule}: check 1 enemy to stack {max}, or up to {max} for 1 each:"),
        (_, false) => format!("{{unit}}'s {rule}: check 1 enemy:"),
    };
    card(rule, text, "Tag", "Automatic")
}
