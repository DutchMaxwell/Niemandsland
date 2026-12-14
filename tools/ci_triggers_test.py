"""A pull request gets its CI run whatever its base branch is: a PR stacked on its parent's branch is
already proven when the parent merges. Re-adding `branches:` to a pull_request
trigger turns this red."""
import os
import re

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _pull_request_block(name):
    wf = open(os.path.join(ROOT, ".github", "workflows", name), encoding="utf-8").read()
    m = re.search(r"^  pull_request:\n((?:    .*\n)*)", wf, re.M)
    assert m, f"{name}: no pull_request trigger"
    return m.group(1)


@pytest.mark.parametrize("name", ["build.yml", "mp-two-instance.yml"])
def test_pull_request_trigger_has_no_branch_filter(name):
    block = _pull_request_block(name)
    assert "types:" in block  # the block parsed is the real trigger, not an empty match
    bad = [l for l in block.splitlines() if re.match(r"\s*branches(-ignore)?\s*:", l)]
    assert not bad, f"{name}: pull_request must not filter on the base branch (stacked PRs need their run): {bad}"


def test_group_matrix_covers_the_declared_slices_once(tmp_path):
    import json
    import subprocess
    import textwrap

    wf = open(os.path.join(ROOT, ".github", "workflows", "build.yml"), encoding="utf-8").read()
    step = re.search(r"^        id: shards\n        run: \|\n((?:          .*\n)+)", wf, re.M)
    assert step
    output = tmp_path / "outputs"
    subprocess.run(["bash", "-eu", "-c", textwrap.dedent(step[1])],
                   env={**os.environ, "GITHUB_OUTPUT": str(output)}, check=True)
    values = {k: json.loads(v) for k, v in (line.split("=", 1) for line in output.read_text().splitlines())}
    procs = values["procs"]
    assert procs == 3
    # Keep a rollback to the previous group count a one-line change.
    assigned = [group * procs + offset for group in values["jobs"] for offset in range(procs)]
    assert sorted(assigned) == values["shards"] == list(range(values["shard_count"]))
    assert assigned

    runner = wf.split("\n  test:\n", 1)[1].split("\n  shards-coverage:", 1)[0]
    coverage = wf.split("\n  shards-coverage:", 1)[1].split("\n  relay-tests:", 1)[0]
    assert "group: ${{ fromJSON(needs.changes.outputs.jobs) }}" in runner
    count = "${{ needs.changes.outputs.shard_count }}"
    width = "${{ needs.changes.outputs.procs }}"
    assert "run_shard_group.sh --shards " + count in runner
    assert "--first $(( ${{ matrix.group }} * " + width + " )) --procs " + width in runner
    assert "P=" + width + "; FIRST=$(( ${{ matrix.group }} * P ))" in runner
    assert "shard_assign.py --shards " + count + " --index" in runner
    assert "shard_assign.py --shards " + count + " --check" in coverage
