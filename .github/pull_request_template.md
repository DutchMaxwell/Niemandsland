## What

<!-- Summarise the change in glossary terms (see docs/glossary.md). Link any related issue or OpenSpec change/task. -->

## Evidence

<!-- List the checks and tests run (Rust / gdUnit4 / relay / hygiene). For a new check or fix, note the red-first proof. Attach a log excerpt or still when relevant. -->

## Merge risk

<!-- Choose one and state the blast radius (small / medium / large):
- Two-way door (easily reversed)
- One-way door (data loss, migration, effect outside the repo, or hard to reverse)
-->

- Door: two-way / one-way
- Blast radius: small / medium / large

## Checklist

- [ ] One concern per PR; no generated, cached, or private files staged
- [ ] Public-repo hygiene checked (no personal data, secrets, or OnePageRules content)
- [ ] Relevant builds, tests, and gates ran green (new checks proven red first)
- [ ] Rulebook source cited and battle-log lines updated (if rules behaviour changed)
