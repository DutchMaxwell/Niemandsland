//! `rolloutbench [acts.jsonl] [rounds]` — what one opener-leaf rollout costs.
//!
//! It replays exactly the work `AiPlanner.plan_with_rollout` pays per pool
//! candidate (ai_planner.gd:200-202): `rollout_boundaries` from the act's own
//! state (the opener and its Coordinate hand-off, one post-opener leaf), then
//! `blend_score` over that leaf. Every recorded pool candidate of the corpus is
//! timed individually, so the report can give a MEDIAN as well as a mean — an
//! opener that fires a Coordinate hand-off costs more than one that does not,
//! and a mean alone would hide that. `rounds` is the number of timed passes.

use std::time::Instant;

use nml_core::menu::Candidate;
use nml_core::plan::{seams_of, tuning_of};
use nml_core::playout::Policy;
use nml_core::rollout::Rollout;
use nml_core::sim::Scratch;
use nml_core::{build_act_statics, load_acts, Act};

const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

/// `plan_with_rollout`'s prefilter build order — see `tests/rollout.rs`.
fn flat_build_order(act: &Act) -> Vec<&Candidate> {
    let st = &act.state;
    let mut out = Vec::new();
    for i in 0..st.units() {
        // The recorded acts of this bench are all `hero_attach="off"` corpora,
        // where the seam changes nothing; `false` is the recorded reading.
        if !st.can_activate(i, act.player, false, nml_core::CURRENT_RULES_EPOCH) {
            continue;
        }
        for c in &act.menus[st.key(i)] {
            out.push(c);
        }
    }
    out
}

fn pct(sorted: &[f64], p: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let i = ((sorted.len() as f64 - 1.0) * p).round() as usize;
    sorted[i]
}

fn main() {
    let mut args = std::env::args().skip(1);
    let path = args.next().unwrap_or_else(|| {
        concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/acts_25.jsonl").to_string()
    });
    let rounds: usize = args.next().and_then(|s| s.parse().ok()).unwrap_or(20);
    let c = load_acts(&path).unwrap_or_else(|e| panic!("{e}"));
    let statics = build_act_statics(&c, REPO);
    // The header knobs are the ONLY source of the resolve/menu seams — a
    // hand-built subset predates W1 (`moved_shoot`) and the epoch gate
    // (`rules_epoch`), and an epoch-62 corpus declines every ADVANCE+shoot
    // rollout with `Unsupported::MovedShootLos`. `seams_of`/`tuning_of` are
    // the canonical knobs→seams/tuning mappings `plan_with_rollout` uses.
    let mut seams = seams_of(&c.knobs);
    // `NML_BENCH_EPOCH=<n>` forces the resolve epoch and `NML_BENCH_SIGHTING=1` the per-model sighting
    // seam (the fixtures predate it), so a 94 vs 95 pair isolates what cover from sight blockers adds to a rollout.
    if let Some(e) = std::env::var("NML_BENCH_EPOCH").ok().and_then(|v| v.parse().ok()) {
        seams.rules_epoch = e;
    }
    seams.sighting |= std::env::var("NML_BENCH_SIGHTING").is_ok_and(|v| v == "1");
    let mut pol = Policy::new(&statics, &c.terrain, seams);
    pol.tuning = tuning_of(&c.knobs);
    let roll = Rollout::new(pol, c.knobs);
    let mut sc = Scratch::default();

    let mut boundaries_ns: Vec<f64> = Vec::new();
    let mut full_ns: Vec<f64> = Vec::new();
    let mut sink = 0.0f64;
    let mut leaves = 0usize;
    for _ in 0..rounds {
        for act in &c.acts {
            let flat = flat_build_order(act);
            for rv in &act.rs {
                let cand = flat[rv.idx as usize];
                let t0 = Instant::now();
                let ends = roll
                    .rollout_boundaries(&act.state, cand, act.player, &mut sc)
                    .expect("the corpus resolves");
                let t1 = Instant::now();
                sink += roll.blend_score(&ends, act.player);
                let t2 = Instant::now();
                boundaries_ns.push(t1.duration_since(t0).as_nanos() as f64);
                full_ns.push(t2.duration_since(t0).as_nanos() as f64);
                leaves += ends.len();
            }
        }
    }
    let n = boundaries_ns.len() as f64;
    let mean_b = boundaries_ns.iter().sum::<f64>() / n;
    let mean_f = full_ns.iter().sum::<f64>() / n;
    boundaries_ns.sort_by(|a, b| a.partial_cmp(b).unwrap());
    full_ns.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!(
        "{} rollouts ({} acts x {rounds} rounds), {:.2} boundaries per rollout",
        boundaries_ns.len(),
        c.acts.len(),
        leaves as f64 / n
    );
    println!(
        "rollout_boundaries : mean {:.0} ns  median {:.0} ns  p10 {:.0}  p90 {:.0}",
        mean_b,
        pct(&boundaries_ns, 0.5),
        pct(&boundaries_ns, 0.10),
        pct(&boundaries_ns, 0.90)
    );
    println!(
        "  + blend_score    : mean {:.0} ns  median {:.0} ns  p10 {:.0}  p90 {:.0}",
        mean_f,
        pct(&full_ns, 0.5),
        pct(&full_ns, 0.10),
        pct(&full_ns, 0.90)
    );
    println!("(checksum {sink:.6})");
}
