#!/usr/bin/env python
"""Build the Windows integration test matrix.

The combos and ansible-core versions are defined in
.github/windows-integration-matrix.yml and the groups are read from the
shippable/windows/groupN aliases of the integration targets.

By default, ansible-test change detection selects the integration targets
affected by a pull request, which are run on the pull request combos. Jobs
are only emitted for groups that have targets to run. Affected action plugin
targets also run on each older ansible-core version. The GitHub Actions CI
provider in ansible-test does not support change detection, so the changed
files are computed here with git and passed to ansible-test with
--changed-from.

With --full, every group runs on every combo and the weekly targets run on
each older ansible-core version.
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import os
import pathlib
import re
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
    '.azure-pipelines/',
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


def load_config() -> dict[str, t.Any]:
    """Return the matrix config."""
    with open(MATRIX_CONFIG, encoding='utf-8') as fd:
        return yaml.safe_load(fd)


def get_groups() -> list[int]:
    """Return the shippable/windows groups used by the integration targets."""
    groups = set()

    for aliases in pathlib.Path(TARGETS_DIR).glob('*/aliases'):
        for line in aliases.read_text(encoding='utf-8').splitlines():
            if match := re.fullmatch(r'shippable/windows/group(\d+)', line.strip()):
                groups.add(int(match.group(1)))

    return sorted(groups)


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


def list_targets(group: int, changed_from: str | None) -> list[str]:
    """Return the targets ansible-test selects for the group."""
    cmd = ['ansible-test', 'windows-integration', '--list-targets', f'shippable/windows/group{group}/']

    if changed_from is not None:
        cmd.extend(['--changed-from', changed_from, '--allow-unstable-changed'])

    # Warnings, such as "All targets skipped", go to stderr. Only targets
    # are written to stdout.
    output = subprocess.run(cmd, check=True, stdout=subprocess.PIPE, text=True).stdout

    return [target for target in output.splitlines() if target]


@dataclasses.dataclass(frozen=True)
class Plan:
    """The targets to run for each group, and on the older ansible-core versions."""

    description: str
    targets_by_group: dict[int, list[str]]
    ansible_core_targets: list[str]


def write_changed_file(paths: list[str]) -> str:
    """Write the paths to a file for ansible-test --changed-from and return its path."""
    with tempfile.NamedTemporaryFile('w', prefix='changed-', suffix='.txt', delete=False) as fd:
        fd.write(''.join(f'{path}\n' for path in paths))

    return fd.name


def detect_changes(args: argparse.Namespace, action_targets: set[str]) -> tuple[str | None, str]:
    """Return the --changed-from file, or None to run all targets, and a description of the changes."""
    if args.complete:
        return None, 'Change detection disabled, running all targets.'

    changed = get_changed_paths(args.base, args.head)

    if run_all := sorted(set(changed).intersection(RUN_ALL_PATHS)):
        return None, f'CI definition changed ({", ".join(run_all)}), running all targets.'

    mapped = sorted({mapped for path in changed for mapped in map_path(path, action_targets)})

    return write_changed_file(mapped), f'Detected changes in {len(changed)} file(s), mapped to {len(mapped)} path(s).'


def plan_pull_request(args: argparse.Namespace, groups: list[int]) -> Plan:
    """Return the plan for the targets affected by a pull request."""
    action_targets = get_action_targets()
    changed_from, description = detect_changes(args, action_targets)

    try:
        targets_by_group = {group: list_targets(group, changed_from) for group in groups}
    finally:
        if changed_from:
            os.unlink(changed_from)

    affected = {target for targets in targets_by_group.values() for target in targets}

    return Plan(description, targets_by_group, sorted(affected & action_targets))


def plan_full(groups: list[int], ansible_core: dict[str, t.Any]) -> Plan:
    """Return the plan for the full suite."""
    return Plan(
        'Running every group on every combo.',
        {group: [f'shippable/windows/group{group}/'] for group in groups},
        [ansible_core['weekly_targets']],
    )


def build_job(name: str, host: dict[str, t.Any], controller: dict[str, t.Any], targets: list[str]) -> dict[str, t.Any]:
    """Return a matrix entry for run-integration.sh."""
    ansible = controller['ansible']

    return {
        'name': name,
        'windows': host['windows'],
        'connection': host['connection'],
        'powershell': host.get('powershell', ''),
        'ansible_ref': ansible if ansible == 'devel' else f'stable-{ansible}',
        'python': controller['python'],
        'legacy': controller.get('legacy', False),
        'targets': ' '.join(targets),
    }


def build_group_jobs(plan: Plan, combos: list[dict[str, t.Any]], controller: dict[str, t.Any]) -> list[dict[str, t.Any]]:
    """Return a job for each combo and group with targets to run."""
    return [
        build_job(f'{combo["name"]} - group {group}', combo, controller, targets)
        for group, targets in plan.targets_by_group.items() if targets
        for combo in combos
    ]


def build_ansible_core_jobs(plan: Plan, ansible_core: dict[str, t.Any]) -> list[dict[str, t.Any]]:
    """Return a job for each older ansible-core version, if there are targets to run."""
    if not plan.ansible_core_targets:
        return []

    return [
        build_job(f'{ansible_core["name"]} - ansible-core {version["ansible"]}', ansible_core, version, plan.ansible_core_targets)
        for version in ansible_core['versions']
    ]


def summarize(plan: Plan, ansible_core: dict[str, t.Any]) -> list[str]:
    """Return the job summary lines for the plan."""
    lines = ['## Windows integration plan', '', plan.description, '']
    lines.extend(f'- group {group}: {", ".join(targets)}' for group, targets in plan.targets_by_group.items() if targets)

    if plan.ansible_core_targets:
        versions = [version['ansible'] for version in ansible_core['versions']]
        lines.append(f'- ansible-core {", ".join(versions)}: {", ".join(plan.ansible_core_targets)}')

    if not any(plan.targets_by_group.values()):
        lines.append('No integration targets affected by these changes.')

    return lines


def write_github_output(name: str, value: str) -> None:
    """Write a step output, or print it when not running in GitHub Actions."""
    if output_file := os.environ.get('GITHUB_OUTPUT'):
        with open(output_file, 'a', encoding='utf-8') as fd:
            fd.write(f'{name}={value}\n')
    else:
        print(f'{name}={value}')


def write_summary(lines: list[str]) -> None:
    """Write the job summary, or print it when not running in GitHub Actions."""
    text = '\n'.join(lines) + '\n'

    if summary_file := os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(summary_file, 'a', encoding='utf-8') as fd:
            fd.write(text)
    else:
        print(text, file=sys.stderr)


def parse_args() -> argparse.Namespace:
    """Return the parsed command line arguments."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--base', help='base commit to detect changes from')
    parser.add_argument('--head', default='HEAD', help='head commit to detect changes to')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--complete', action='store_true', help='disable change detection and run all targets on the pull request combos')
    mode.add_argument('--full', action='store_true', help='run every group on every combo')
    args = parser.parse_args()

    if not (args.complete or args.full or args.base):
        parser.error('--base is required unless --complete or --full is set')

    return args


def main() -> None:
    args = parse_args()
    config = load_config()
    groups = get_groups()

    if args.full:
        plan = plan_full(groups, config['ansible_core'])
    else:
        plan = plan_pull_request(args, groups)

    combos = [combo for combo in config['combos'] if args.full or combo['pull_request']]
    jobs = build_group_jobs(plan, combos, config['controller']) + build_ansible_core_jobs(plan, config['ansible_core'])

    write_summary(summarize(plan, config['ansible_core']))
    write_github_output('matrix', json.dumps({'include': jobs}))
    write_github_output('has-tests', json.dumps(bool(jobs)))


if __name__ == '__main__':
    main()
