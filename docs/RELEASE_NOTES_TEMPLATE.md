# Release notes template

Copy the section below into `CHANGELOG.md` under `## [X.Y.Z.W-alpha] — YYYY-MM-DD` (matching `config/version` in `project.godot`). Pushing the tag `vX.Y.Z.W-alpha` runs `.github/workflows/build.yml`, which extracts that section automatically as the GitHub Release body.

Keep the release notes concise and player-facing: lead with a 5-line summary, a per-OS download table, requirements, highlights, and known issues; fold the full PR list into the collapsed `<details>` block so readers can scan the release without scrolling past dozens of PR numbers.

---

```markdown
## [X.Y.Z.W-alpha] — YYYY-MM-DD

<!-- 3–5 line plain-English summary of what changed for players in this release. -->

### Download

| OS | File | Notes |
|---|---|---|
| Windows (x64) | `Niemandsland-windows.zip` | Extract the full archive and run `Niemandsland.exe` (includes the Rust rules core) |
| Linux (x64) | `Niemandsland-linux.zip` | Extract the full archive and run `Niemandsland.x86_64` (glibc 2.35+, includes the Rust rules core) |
| macOS (Apple Silicon & Intel) | `Niemandsland-macos.zip` | Extract the archive and open `Niemandsland.app` (universal binary, includes the Rust rules core) |

### What you need

- A GPU supporting Vulkan (Godot 4.6 Forward+ renderer).
- No separate Godot install is needed.
- An internet connection is optional: required for Army Forge list import, on-demand miniature downloads, and online play via the relay.

### Highlights

- **Headline change.** Short player-facing sentence describing the impact.
- **Second headline change.** Keep this list focused on notable player-visible changes (rules, UI, boards, multiplayer, performance).

### Known issues

See [KNOWN_ISSUES.md](https://github.com/DutchMaxwell/Niemandsland/blob/main/docs/KNOWN_ISSUES.md) for current limitations and workarounds.

- *(Optional: call out any release-specific caveat or regression here.)*

<details>
<summary>Full list of changes (milestone X.Y.Z)</summary>

Full diff: <https://github.com/DutchMaxwell/Niemandsland/compare/vPREV...vX.Y.Z.W-alpha>

#### Added
- ... (#PR)

#### Changed
- ... (#PR)

#### Fixed
- ... (#PR)

</details>
```
