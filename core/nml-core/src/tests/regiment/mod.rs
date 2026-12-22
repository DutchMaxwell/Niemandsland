//! Per-task Regiments 3.6.1 pins, wired once from `tests/sim/mod.rs` so each
//! task file is a plain child module here.
use super::*;

mod block_move;
mod shared36_setup;
mod other_systems_identity;
mod c1_charge;
mod shared36_support;
mod shared36_melee;
mod shared36_shoot;
mod shared36_cast;
mod full_rows_melee;
