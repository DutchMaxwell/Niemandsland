# Tasks

- [ ] 1.1 After this proposal, epoch 142 and the core arrival handover have merged, ship epoch 143 in
  one pull request, serial with other epoch changes. First show two ready units each stop after two
  placements in real hotseat and online tests on main. Keep the old hotseat expectation below 143.
  Gate the core choice, advance the recorder and core together, update epoch pins and archive the change.
  Assert both epochs in Rust and at the table, including four placements, one side out, pass, no spot,
  missing peer, timeout, unconfirmed guest replies, round zero and mission rolls. Verify earlier replay
  identity and unchanged solo games in both systems.
