#!/usr/bin/env python
"""Build the Windows integration test matrix.

The combos and ansible-core versions are defined in
.github/windows-integration-matrix.yml.

By default, ansible-test change detection selects the integration targets
affected by a pull request, which are run on the pull request combos.
Affected targets matching the ansible-core targets alias also run on each
older ansible-core version. The GitHub Actions CI provider in ansible-test
does not support change detection, so the changed files are computed here
with git and passed to ansible-test with --changed-from.

With --complete, every target runs on the pull request combos. With --full,
every target runs on every combo.
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import math
import os
import pathlib
import subprocess
import sys
import tempfile
import typing as t

import yaml

MATRIX_CONFIG = '.github/windows-integration-matrix.yml'

TARGETS_DIR = 'tests/integration/targets'

ACTION_DIR = 'plugins/action'

# Changes to the CI definition itself run the full suite, as ansible-test
# does for .azure-pipelines/.
RUN_ALL_PATHS = (
    '.github/scripts/plan-integration.py',
    '.github/scripts/run-integration.sh',
    '.github/windows-integration-matrix.yml',
    '.github/workflows/windows-integration.yml',
)

# Paths ignored for change detection. ansible-test does not recognize these
# and would otherwise run every target.
IGNORED_PREFIXES = (
    '.ansible-lint',
    '.git-blame-ignore-revs',
    '.vscode/',
    'codecov.yml',
    'sonar-project.properties',
)

# ansible-test does not classify plugin_utils, so these map them to the
# targets of the plugins that import them.
PLUGIN_UTILS_TARGETS = {
    'plugins/plugin_utils/_quote.py': ['win_template'],
    'plugins/plugin_utils/_reboot.py': ['win_reboot', 'win_updates'],
}


@dataclasses.dataclass(frozen=True)
class Changes:
    """The changed paths, and the paths passed to ansible-test, or None to run all targets."""

    description: str
    changed: list[str] = dataclasses.field(default_factory=list)
    mapped: list[str] | None = None


@dataclasses.dataclass(frozen=True)
class Plan:
    """The targets to run on the combos, and on the older ansible-core versions."""

    changes: Changes
    targets: list[str]
    ansible_core_targets: list[str]


def load_config() -> dict[str, t.Any]:
    """Return the matrix config."""
    with open(MATRIX_CONFIG, encoding='utf-8') as fd:
        return yaml.safe_load(fd)


def get_action_targets() -> set[str]:
    """Return the integration targets named after an action plugin."""
    return {
        path.stem for path in pathlib.Path(ACTION_DIR).glob('*.py')
        if os.path.isdir(os.path.join(TARGETS_DIR, path.stem))
    }


def get_changed_paths(base: str, head: str) -> list[str]:
    """Return the paths changed on head since it forked from base."""
    cmd = ['git', 'diff', '--name-only', '--no-renames', f'{base}...{head}']
    output = subprocess.run(cmd, check=True, capture_output=True, text=True).stdout

    return [path for path in output.splitlines() if path]


def map_path(path: str, action_targets: set[str]) -> list[str]:
    """Rewrite paths ansible-test cannot classify into paths it can."""
    if path.startswith(IGNORED_PREFIXES):
        return []

    if path in PLUGIN_UTILS_TARGETS:
        return [f'{TARGETS_DIR}/{target}/' for target in PLUGIN_UTILS_TARGETS[path]]

    # ansible-test runs every target when an action plugin changes. Map
    # them to the target with the same name.
    plugin = pathlib.PurePosixPath(path)
    if str(plugin.parent) == ACTION_DIR and plugin.stem in action_targets:
        return [f'{TARGETS_DIR}/{plugin.stem}/']

    return [path]


def list_targets(include: list[str], changed_from: str | None = None) -> list[str]:
    """Return the targets ansible-test selects."""
    cmd = ['ansible-test', 'windows-integration', '--list-targets', *include]

    if changed_from is not None:
        cmd.extend(['--changed-from', changed_from, '--allow-unstable-changed'])

    # Warnings, such as "No tests found for detected changes", go to stderr.
    # Only targets are written to stdout.
    output = subprocess.run(cmd, check=True, stdout=subprocess.PIPE, text=True).stdout

    return [target for target in output.splitlines() if target]


def write_changed_file(paths: list[str]) -> str:
    """Write the paths to a file for ansible-test --changed-from and return its path."""
    with tempfile.NamedTemporaryFile('w', prefix='changed-', suffix='.txt', delete=False) as fd:
        fd.write(''.join(f'{path}\n' for path in paths))

    return fd.name


def detect_changes(args: argparse.Namespace) -> Changes:
    """Return the changes to select targets from."""
    if args.full:
        return Changes('Running all targets on every combo.')

    if args.complete:
        return Changes('Change detection disabled, running all targets.')

    changed = get_changed_paths(args.base, args.head)

    if run_all := sorted(set(changed).intersection(RUN_ALL_PATHS)):
        return Changes(f'CI definition changed ({", ".join(run_all)}), running all targets.', changed)

    action_targets = get_action_targets()
    mapped = sorted({mapped for path in changed for mapped in map_path(path, action_targets)})

    return Changes(f'Detected changes in {len(changed)} file(s), mapped to {len(mapped)} path(s).', changed, mapped)


def build_plan(args: argparse.Namespace, ansible_core: dict[str, t.Any]) -> Plan:
    """Return the targets to run."""
    changes = detect_changes(args)
    changed_from = write_changed_file(changes.mapped) if changes.mapped is not None else None

    try:
        targets = list_targets([], changed_from)
    finally:
        if changed_from:
            os.unlink(changed_from)

    if not targets:
        return Plan(changes, [], [])

    ansible_core_targets = set(list_targets([ansible_core['targets']]))

    return Plan(changes, targets, [target for target in targets if target in ansible_core_targets])


def split_targets(targets: list[str], max_targets: int) -> list[list[str]]:
    """Split the targets into the fewest even chunks of at most max_targets."""
    if not targets:
        return []

    count = math.ceil(len(targets) / max_targets)

    # Deal the targets out round-robin so neighbouring targets, which tend to
    # be similar, are spread across the chunks.
    return [targets[index::count] for index in range(count)]


def build_jobs(
    name: str,
    host: dict[str, t.Any],
    controller: dict[str, t.Any],
    targets: list[str],
    max_targets: int,
) -> list[dict[str, t.Any]]:
    """Return the matrix entries for run-integration.sh to run the targets."""
    ansible = controller['ansible']
    chunks = split_targets(targets, max_targets)

    return [
        {
            'name': f'{name} - part {index}/{len(chunks)}' if len(chunks) > 1 else name,
            'windows': host['windows'],
            'connection': host['connection'],
            'powershell': host.get('powershell', ''),
            'ansible_ref': ansible if ansible == 'devel' else f'stable-{ansible}',
            'python': controller['python'],
            'legacy': controller.get('legacy', False),
            'targets': ' '.join(chunk),
        }
        for index, chunk in enumerate(chunks, start=1)
    ]


def build_matrix(plan: Plan, config: dict[str, t.Any], full: bool) -> list[dict[str, t.Any]]:
    """Return the matrix entries for the plan."""
    max_targets = config['max_targets_per_job']
    ansible_core = config['ansible_core']
    jobs = []

    for combo in config['combos']:
        if full or combo['pull_request']:
            jobs.extend(build_jobs(combo['name'], combo, config['controller'], plan.targets, max_targets))

    for version in ansible_core['versions']:
        name = f'{ansible_core["name"]} - ansible-core {version["ansible"]}'
        jobs.extend(build_jobs(name, ansible_core, version, plan.ansible_core_targets, max_targets))

    return jobs


def details(title: str, lines: list[str]) -> list[str]:
    """Return the lines in a collapsed markdown section."""
    return ['<details>', f'<summary>{title}</summary>', '', '```', *lines, '```', '', '</details>', '']


def summarize(plan: Plan, ansible_core: dict[str, t.Any], jobs: list[dict[str, t.Any]]) -> list[str]:
    """Return the job summary lines for the plan."""
    lines = ['## Windows integration plan', '', plan.changes.description, '']

    if not plan.targets:
        lines.extend(['No integration targets affected by these changes.', ''])
    else:
        lines.append(f'- combos: {", ".join(plan.targets)}')

        if plan.ansible_core_targets:
            versions = [version['ansible'] for version in ansible_core['versions']]
            lines.append(f'- ansible-core {", ".join(versions)}: {", ".join(plan.ansible_core_targets)}')

        lines.append('')

    if plan.changes.changed:
        lines.extend(details(f'Changed files ({len(plan.changes.changed)})', plan.changes.changed))

    if plan.changes.mapped is not None:
        lines.extend(details(f'Paths passed to ansible-test ({len(plan.changes.mapped)})', plan.changes.mapped))

    if jobs:
        lines.extend(details(f'Jobs ({len(jobs)})', [f'{job["name"]}: {job["targets"]}' for job in jobs]))

    return lines


def write_github_output(name: str, value: str) -> None:
    """Write a step output, or print it when not running in GitHub Actions."""
    if output_file := os.environ.get('GITHUB_OUTPUT'):
        with open(output_file, 'a', encoding='utf-8') as fd:
            fd.write(f'{name}={value}\n')
    else:
        print(f'{name}={value}')


def write_summary(lines: list[str]) -> None:
    """Write the plan to the step log, and to the job summary when running in GitHub Actions."""
    text = '\n'.join(lines) + '\n'

    print(text, file=sys.stderr)

    if summary_file := os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(summary_file, 'a', encoding='utf-8') as fd:
            fd.write(text)


def parse_args() -> argparse.Namespace:
    """Return the parsed command line arguments."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--base', help='base commit to detect changes from')
    parser.add_argument('--head', default='HEAD', help='head commit to detect changes to')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--complete', action='store_true', help='disable change detection and run all targets on the pull request combos')
    mode.add_argument('--full', action='store_true', help='run all targets on every combo')
    args = parser.parse_args()

    if not (args.complete or args.full or args.base):
        parser.error('--base is required unless --complete or --full is set')

    return args


def main() -> None:
    args = parse_args()
    config = load_config()
    plan = build_plan(args, config['ansible_core'])
    jobs = build_matrix(plan, config, args.full)

    write_summary(summarize(plan, config['ansible_core'], jobs))
    write_github_output('matrix', json.dumps({'include': jobs}))
    write_github_output('has-tests', json.dumps(bool(jobs)))


if __name__ == '__main__':
    main()
