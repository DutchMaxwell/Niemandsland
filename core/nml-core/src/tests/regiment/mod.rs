//! Per-task Regiments 3.6.1 pins, wired once from `tests/sim/mod.rs` so each
//! task file is a plain child module here.
use super::*;

/// Units `who` get a profile of their own with a square `base` (metres); the shared line of four has one profile for all.
pub(crate) fn own_base(st: &mut State, who: &[usize], base: f64) {
    let (mut list, r) = (st.profiles.list.clone(), &*st.roster);
    let (mut own, mut profile) = (list[r.profile[who[0]]].clone(), r.profile.clone());
    (own.base_w_mm, own.base_d_mm) = (base * 1000.0, base * 1000.0);
    who.iter().for_each(|&u| profile[u] = list.len());
    list.push(own);
    st.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index: r.index.clone(), profile });
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
}

// Each other `*.rs` file in this folder is a test module: build.rs writes its `mod` line into `regiment_test_mods.rs`,
// so a new test file needs no line here.
include!(concat!(env!("OUT_DIR"), "/regiment_test_mods.rs"));
