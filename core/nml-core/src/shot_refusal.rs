//! Shot refusal rows written by the real volley where it drops a gun (`volley_shots_detail`).

/// One gun that did not fire, with the reason from the volley's own drop place.
#[derive(Debug, Clone, PartialEq)]
pub struct RefusalGun {
    pub target: String,
    pub member: String, pub weapon: String, pub index: usize, pub why: String,
    pub range_in: Option<f64>, pub distance_in: Option<f64>, pub shortfall_in: Option<f64>,
    pub cut: String, pub hold_lost: bool,
}

/// The volley's refusal detail: one list of guns across its target groups (each row names its target).
#[derive(Debug, Clone, PartialEq)]
pub struct ShotRefusal {
    pub guns: Vec<RefusalGun>,
}

#[cfg(test)] #[path = "tests/shot_refusal.rs"] mod tests;
