#!/usr/bin/env bash
# Runs ansible-test windows-integration for a job built by
# plan-integration.py. The job is read from the TARGETS, WINDOWS, CONNECTION,
# POWERSHELL and LEGACY environment variables.
#
# The targets are listed explicitly, so --allow-unstable is needed for
# unstable targets that change detection selected. ansible-test only lists
# unstable targets when they are affected by a pull request.

set -o pipefail -eux

read -ra test_targets <<< "${TARGETS}"

if [ "${LEGACY:-false}" == "true" ]; then
    ansible-test windows-integration --color -v --retry-on-error --allow-unstable "${test_targets[@]}" \
        --docker default --windows "${WINDOWS}" \
        --remote-terminate always
else
    windows_target="remote:windows/${WINDOWS},connection=${CONNECTION},provider=default"

    if [ -n "${POWERSHELL:-}" ]; then
        windows_target="${windows_target},powershell=${POWERSHELL}"
    fi

    ansible-test windows-integration --color -v --retry-on-error --allow-unstable "${test_targets[@]}" \
        --controller docker:default --target "${windows_target}" \
        --remote-terminate always
fi
