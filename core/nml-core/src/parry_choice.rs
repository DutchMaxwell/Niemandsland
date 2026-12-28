//! Pending (all systems): the defending owner's Parry choice (`PENDING_EPOCH_PARRY_PICK`, GF / AoF Core Rules
//! v3.6.1, Parry). Groups remaining hits by strike row and unmuted-six flag, asks only for a partial
//! cancellation with more than one group, validates counts by rule and keeps the ranked expected-loss hits
//! as the recommendation.
use crate::unit::{Ctx, ShootProfile};

/// The Parry event phase in the question id.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase { Strike, Followup, Impact }
impl Phase {
    pub fn as_str(self) -> &'static str {
        match self { Phase::Strike => "strike", Phase::Followup => "followup", Phase::Impact => "impact" }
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
    ranked: Vec<usize>,
}

impl Event {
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
        Event { groups, blocked, total, recommendation, ask, ranked }
    }

    /// Impact: the heavy and plain pools are groups in heavy-first order; heavy is always suggested first.
    pub fn impact(heavy: i64, plain: i64, heavy_ap: i64, blocked: i64) -> Event {
        let (heavy, plain) = (heavy.max(0), plain.max(0));
        let total = heavy + plain;
        let blocked = blocked.clamp(0, total);
        let mut groups: Vec<Group> = Vec::new();
        let mut recommendation: Vec<i64> = Vec::new();
        let mut ranked: Vec<usize> = Vec::new();
        let mut left = blocked;
        for (sources, ap, count) in [("Heavy Impact", heavy_ap, heavy), ("Impact", 0, plain)] {
            if count <= 0 { continue; }
            let base = groups.iter().map(|g| g.count as usize).sum::<usize>();
            let take = left.min(count);
            left -= take;
            ranked.extend(base..base + take as usize);
            recommendation.push(take);
            groups.push(Group {
                sources: vec![sources.into()], ap, deadly: 0, on6: false, count,
                hits: (base..base + count as usize).collect(),
            });
        }
        let ask = blocked > 0 && blocked < total && groups.len() > 1;
        Event { groups, blocked, total, recommendation, ask, ranked }
    }

    /// Empty or `auto` keeps the recommendation; otherwise parse one count per group and check range and total.
    pub fn validate(&self, answer: &str) -> Result<Vec<i64>, String> {
        if answer.is_empty() || answer == "auto" { return Ok(self.recommendation.clone()); }
        let parts: Vec<&str> = answer.split(',').collect();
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
