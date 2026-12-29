//! Pending (all systems): the defending owner's Parry choice (`PENDING_EPOCH_PARRY_PICK`, AoF, AoFS and AoFR
//! core rules, Parry). Groups remaining hits by strike row and unmuted-six flag, asks only for a partial
//! cancellation when the event has more than one group before the cancellation, validates counts by rule and
//! keeps the ranked expected-loss hits as the recommendation.
use crate::unit::{Ctx, ShootProfile};

/// The Parry event phase in the question id.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase { Strike, Followup }
impl Phase {
    pub fn as_str(self) -> &'static str {
        match self { Phase::Strike => "strike", Phase::Followup => "followup" }
    }
}
/// The out-of-battle question id for one Parry event; `ordinal` is 1-based within its pair and phase.
pub fn question_id(attacker: &str, defender: &str, phase: Phase, ordinal: usize) -> String {
    format!("parry_pick:{attacker}:{defender}:melee:{}#{ordinal}", phase.as_str())
}

/// One remaining hit candidate in the strike's candidate order: its row (attacker context and printed
/// profile), whether it is an unmuted six and its expected-loss value for the recommendation.
#[derive(Clone, Debug)]
pub struct Hit<'a> {
    pub striker: &'a Ctx, pub profile: &'a ShootProfile, pub six: bool, pub value: f64,
}

/// A strike row's identity for grouping: attacker context and printed profile without the weapon name, plus
/// the six flag when a six does more there.
#[derive(Clone, Debug, PartialEq)]
struct RowKey { striker: Ctx, profile: ShootProfile, six: bool }

fn six_matters(att: &Ctx, p: &ShootProfile) -> bool {
    p.on6_ap > 0 || p.rending || p.destructive || att.rending_grant
}
fn without_name(p: &ShootProfile) -> ShootProfile {
    let mut q = p.clone();
    q.name.clear();
    q
}

/// One displayed hit group: the row's display facts, its weapon names, remaining count and original hit indices.
#[derive(Clone, Debug, PartialEq)]
pub struct Group {
    pub sources: Vec<String>, pub ap: i64, pub deadly: i64, pub on6: bool, pub count: i64, pub hits: Vec<usize>,
}
/// One Parry event: groups in first-seen order, blocked-hit total and the per-group recommendation. No answer list.
#[derive(Clone, Debug, PartialEq)]
pub struct Event {
    pub groups: Vec<Group>, pub blocked: i64, pub total: i64, pub recommendation: Vec<i64>, pub ask: bool,
    ranked: Vec<usize>, keys: Vec<RowKey>,
}

/// The step/table facts of an open Parry question: groups, blocked total, suggestion, Parry roll faces and
/// the checksum mark an answer carries back.
#[derive(Clone, Debug, PartialEq)]
pub struct Question { pub groups: Vec<Group>, pub blocked: i64, pub recommendation: Vec<i64>, pub faces: Vec<u8>, pub mark: String }

impl Event {
    /// The question payload for the step bindings.
    pub fn question(&self, faces: &[u8]) -> Question {
        Question { groups: self.groups.clone(), blocked: self.blocked, recommendation: self.recommendation.clone(), faces: faces.to_vec(), mark: self.mark(faces) }
    }

    /// A short checksum of this roll's faces and its ordered rows: attacker, printed profile and six flag.
    fn mark(&self, faces: &[u8]) -> String {
        let mut input = format!("{faces:?}");
        for (key, group) in self.keys.iter().zip(&self.groups) {
            input.push_str(&format!(";{}:{key:?}", group.count));
        }
        format!("{:016x}", crate::boardgen::plain::fnv1a64(input.as_bytes()))
    }
    /// The battle-log line for a pick that differs from the recommendation: rule, unit, every group's count and facts.
    pub fn cancel_line(&self, owner: &str, counts: &[i64]) -> String {
        let parts: Vec<String> = self.groups.iter().zip(counts).map(|(g, &n)| {
            let mut facts = format!("AP {}", g.ap);
            if g.deadly > 0 { facts.push_str(&format!(", Deadly {}", g.deadly)); }
            if g.on6 { facts.push_str(", on a 6"); }
            format!("{n} hit{} from {} with {facts}", if n == 1 { "" } else { "s" }, g.sources.join("/"))
        }).collect();
        format!("Parry: {owner} cancels {}", parts.join(" and "))
    }

    /// Group `hits` by strike row and six flag, rank by expected loss (stable for ties) and decide silence.
    pub fn new(hits: &[Hit<'_>], blocked: i64) -> Event {
        let mut groups: Vec<Group> = Vec::new();
        let mut keys: Vec<RowKey> = Vec::new();
        let mut group_of: Vec<usize> = Vec::with_capacity(hits.len());
        for (i, h) in hits.iter().enumerate() {
            let six = six_matters(h.striker, h.profile) && h.six;
            let key = RowKey { striker: *h.striker, profile: without_name(h.profile), six };
            let gi = match keys.iter().position(|k| *k == key) {
                Some(gi) => gi,
                None => {
                    keys.push(key);
                    groups.push(Group { sources: Vec::new(), ap: h.profile.ap, deadly: h.profile.deadly, on6: six, count: 0, hits: Vec::new() });
                    groups.len() - 1
                }
            };
            let g = &mut groups[gi];
            if !g.sources.contains(&h.profile.name) { g.sources.push(h.profile.name.clone()); }
            g.count += 1;
            g.hits.push(i);
            group_of.push(gi);
        }
        let total = hits.len() as i64;
        let blocked = blocked.clamp(0, total);
        let mut order: Vec<usize> = (0..hits.len()).collect();
        order.sort_by(|&a, &b| hits[b].value.partial_cmp(&hits[a].value).unwrap_or(std::cmp::Ordering::Equal).then(a.cmp(&b)));
        let ranked: Vec<usize> = order.into_iter().take(blocked as usize).collect();
        let mut recommendation = vec![0i64; groups.len()];
        for &i in &ranked { recommendation[group_of[i]] += 1; }
        let ask = blocked > 0 && blocked < total && groups.len() > 1;
        Event { groups, blocked, total, recommendation, ask, ranked, keys }
    }

    /// Empty or `auto` keeps the recommendation; a marked answer must match this roll; otherwise parse one
    /// count per group and check range and total.
    pub fn validate(&self, answer: &str, faces: &[u8]) -> Result<Vec<i64>, String> {
        if answer.is_empty() || answer == "auto" { return Ok(self.recommendation.clone()); }
        let (counts, mark) = answer.split_once('@').map_or((answer, None), |(counts, mark)| (counts, Some(mark)));
        if mark.is_some_and(|mark| mark != self.mark(faces)) {
            return Err("this answer belongs to another Parry roll".into());
        }
        let parts: Vec<&str> = counts.split(',').collect();
        if parts.len() != self.groups.len() {
            return Err(format!("expected {} group counts for parry_pick, got {}", self.groups.len(), parts.len()));
        }
        let mut counts = Vec::with_capacity(parts.len());
        for (g, part) in self.groups.iter().zip(parts) {
            let n: i64 = part.trim().parse().map_err(|_| format!("bad group count '{part}'"))?;
            if n < 0 || n > g.count { return Err(format!("count {n} outside 0..={} for group {:?}", g.count, g.sources)); }
            counts.push(n);
        }
        let sum: i64 = counts.iter().sum();
        if sum != self.blocked { return Err(format!("group counts sum to {sum}, expected {}", self.blocked)); }
        Ok(counts)
    }

    /// Cancel the ranked hits for the suggested counts; any other answer cancels the first hits of each group.
    pub fn mask(&self, counts: &[i64]) -> Vec<bool> {
        let mut mask = vec![false; self.total as usize];
        if counts == self.recommendation.as_slice() {
            for &i in &self.ranked { mask[i] = true; }
        } else {
            for (g, &n) in self.groups.iter().zip(counts) {
                for &i in g.hits.iter().take(n.max(0) as usize) { mask[i] = true; }
            }
        }
        mask
    }
}
#[cfg(test)]
#[path = "tests/parry_choice.rs"]
mod tests;
