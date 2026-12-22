//! Per-task Regiments 3.6.1 pins, wired once from `tests/sim/mod.rs` so each
//! task file is a plain child module here.
use super::*;

// Each other `*.rs` file in this folder is a test module: build.rs writes its `mod` line into `regiment_test_mods.rs`,
// so a new test file needs no line here.
include!(concat!(env!("OUT_DIR"), "/regiment_test_mods.rs"));
