# Tasks

## 1. Confirmed UI scale

- [x] 1.1 (done: #5107) The slider stops applying live: the Apply / Cancel question, Escape, and the 10 s "Keep this scale?" card with revert. Tests red on main first: moving the slider leaves `content_scale_factor` and the saved value unchanged; Apply sets and saves; Cancel, Escape and the countdown revert. Depends on nothing.
- [x] 1.2 (done: #5168, #5178) The ghost of the new layout over the live UI (fade in, follows the slider, fades out on Cancel and Apply), made without a visible flicker. Proof: a test that making the ghost leaves the live content scale unchanged, and real stills of the ghost at 0.8x and 2.0x. Depends on 1.1.
