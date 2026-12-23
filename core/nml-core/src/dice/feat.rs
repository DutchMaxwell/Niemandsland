use super::{say_rule, Tray};

#[derive(Clone, Copy)]
pub enum Feat {
    Precision,
    Piercing,
    Protection,
}

impl Feat {
    pub fn name(self) -> &'static str {
        match self {
            Self::Precision => "Precision Feat",
            Self::Piercing => "Piercing Feat",
            Self::Protection => "Protection Feat",
        }
    }

    pub fn id(self, attack: &str, owner: &str) -> String {
        let kind = match self {
            Self::Precision => "precision",
            Self::Piercing => "piercing",
            Self::Protection => "protection",
        };
        format!("feat:{kind}:{attack}:{owner}")
    }
}

impl Tray {
    /// One answer for the host and its Heroes across all groups of this attack.
    /// No probe keeps automatic play. An unanswered probe stops the transcript before the roll.
    pub fn feat_choice(&mut self, feat: Feat, attack: &str, owner: &str, name: &str, side: i64) -> Option<bool> {
        let feed = self.feed()?;
        let id = feat.id(attack, owner);
        let choice = feed.free_choices.iter().find(|c| c.id == id)?;
        if choice.reached.is_some() {
            return Some(choice.answer.as_deref() == Some("use"));
        }
        let answer = self.reach_free_hinted(&id, owner, vec!["use".into(), "keep".into()]);
        let use_now = match answer.as_deref() {
            Some("use") => true,
            Some("keep") => false,
            Some(other) => {
                self.refuse_free(&id, format!("{other} is not an option of {id} (options: use, keep)"));
                return Some(false);
            }
            None => return Some(false),
        };
        say_rule(self, "feat", side, || format!("{name} {} {}", if use_now { "uses" } else { "keeps" }, feat.name()));
        Some(use_now)
    }
}
