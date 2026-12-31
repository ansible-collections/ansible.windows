#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: (c) 2017, Liran Nisanov <lirannis@gmail.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r'''
---
module: win_pagefile
short_description: Query and manage Windows pagefile configuration
description:
  - Query the current pagefile configuration.
  - Enable or disable automatic pagefile management for the whole system.
  - Create, modify, or remove an explicit pagefile on a selected drive.
version_added: "3.11.0"
options:
  automatic:
    description:
      - Whether Windows automatically manages pagefiles for the whole system.
      - This is separate from a per-pagefile system-managed pagefile.
      - Omitting this option leaves automatic management unchanged unless I(state=present) is used.
      - Setting an explicit pagefile with I(state=present) disables automatic management so the requested settings can be applied.
      - I(automatic=true) cannot be combined with I(state=present) or I(state=absent) because
        Windows cannot automatically manage pagefiles while an explicit pagefile lifecycle is being applied.
    type: bool
  drive:
    description:
      - Drive letter of the pagefile to query, create, modify, or remove.
      - Must be a single drive letter, for example C.
    type: str
  initial_size:
    description:
      - Initial size of the pagefile in megabytes.
      - Required with I(state=present) unless I(system_managed=true).
      - Must be greater than zero and no larger than I(maximum_size).
    type: int
  maximum_size:
    description:
      - Maximum size of the pagefile in megabytes.
      - Required with I(state=present) unless I(system_managed=true).
      - Must be greater than or equal to I(initial_size).
    type: int
  override:
    description:
      - Whether to modify an existing pagefile on I(drive) when its settings differ.
      - When false, an existing pagefile is left unchanged.
    type: bool
    default: true
  remove_all:
    description:
      - Remove all explicit pagefile settings before applying the other settings.
      - This does not disable automatic pagefile management.
    type: bool
    default: false
  state:
    description:
      - Whether the pagefile on I(drive) is present, absent, or only queried.
      - I(drive) is required for I(state=present) and I(state=absent).
    type: str
    choices:
      - absent
      - present
      - query
    default: query
  system_managed:
    description:
      - Whether the pagefile on I(drive) is managed by Windows.
      - The pagefile is created with an initial and maximum size of zero.
      - Cannot be used with I(initial_size) or I(maximum_size).
    type: bool
    default: false
  test_path:
    description:
      - Whether to verify that I(drive) is accessible before creating a pagefile.
      - Set to false only when the drive is known to exist but is not currently accessible.
    type: bool
    default: true
notes:
  - Pagefile settings are applied when Windows starts. A reboot is required for changes to take effect.
  - C(InitialSize) and C(MaximumSize) values of zero mean that the individual pagefile is system managed.
  - Automatic pagefile management is configured once for the whole system, while I(system_managed) configures one explicit pagefile.
  - Creating a pagefile requires an elevated account with the C(SeCreatePagefilePrivilege) privilege.
  - A value out of range error can mean that the drive does not exist or that the requested pagefile size is too small.
author:
  - Liran Nisanov (@LiranNis)
'''

EXAMPLES = r'''
- name: Query all pagefile settings
  ansible.windows.win_pagefile:

- name: Query the C pagefile
  ansible.windows.win_pagefile:
    drive: C
    state: query

- name: Enable automatic pagefile management
  ansible.windows.win_pagefile:
    automatic: true

- name: Disable automatic pagefile management
  ansible.windows.win_pagefile:
    automatic: false

- name: Set a static C pagefile
  ansible.windows.win_pagefile:
    drive: C
    initial_size: 1024
    maximum_size: 2048
    state: present

- name: Set a system-managed C pagefile
  ansible.windows.win_pagefile:
    drive: C
    system_managed: true
    state: present

- name: Remove the C pagefile
  ansible.windows.win_pagefile:
    drive: C
    state: absent

- name: Remove all explicit pagefiles
  ansible.windows.win_pagefile:
    remove_all: true

- name: Remove all explicit pagefiles and enable automatic management
  ansible.windows.win_pagefile:
    remove_all: true
    automatic: true
'''

RETURN = r'''
automatic_managed_pagefiles:
  description:
    - Whether Windows automatically manages pagefiles for the whole system.
    - In check mode this reports the state that would exist after the requested changes.
  returned: always
  type: bool
  sample: false
pagefiles:
  description:
    - The explicit pagefile settings.
    - In check mode this reports the settings that would exist after the requested changes.
    - When I(state=query) and I(drive) are set, only the pagefile on I(drive) is returned.
  returned: always
  type: list
  elements: dict
  sample:
    - caption: "C:\\ 'pagefile.sys'"
      description: "'pagefile.sys' @ C:\\"
      initial_size: 1024
      maximum_size: 2048
      name: "C:\\pagefile.sys"
reboot_required:
  description:
    - Whether a reboot is required for the reported changes to take effect.
  returned: always
  type: bool
  sample: true
msg:
  description:
    - Human-readable summary of the requested pagefile configuration.
    - When an existing pagefile differs but I(override=false), reports that the configuration differs and was not changed.
  returned: always
  type: str
  sample: Pagefile configuration changed
'''
