# Pending rules epochs

Any pending epoch number may live in its own `.rs` file here (doc comment + `pub const PENDING_EPOCH_<NAME>: u32 = <N>;`).
`core/nml-core/build.rs` concatenates `*.rs` in file-name order into `OUT_DIR`, included once by
`core/nml-core/src/acts.rs`. Validated by `tools/epoch_gate_check.py`; see `docs/adr/0002-rules-epochs.md`.
