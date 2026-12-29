#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: (c) 2019, Thomas Moore (@tmmruk)
# SPDX-License-Identifier: GPL-3.0-only
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r'''
---
module: win_netbios
short_description: Manage NetBIOS over TCP/IP settings on Windows network adapters
description:
  - Enables, disables, or restores the default NetBIOS over TCP/IP setting on Windows network adapters.
  - The module can protect a system against NBT-NS poisoning and avoid NBNS broadcast storms.
  - Settings can be applied to selected adapters or to every adapter with IP enabled.
version_added: "3.11.0"
options:
  state:
    description:
      - The desired NetBIOS over TCP/IP state.
      - When V(default), Windows uses the setting supplied by DHCP when DHCP is enabled.
      - Changing a statically configured adapter to V(default) fails unless its current setting is already V(default).
    type: str
    choices:
      - enabled
      - disabled
      - default
    required: true
  adapter_names:
    description:
      - The connection names of the network adapters to manage.
      - The names are the same as the C(Name) property returned by C(Get-NetAdapter), for example C(Ethernet 2).
      - Names are matched literally and are not wildcard patterns.
      - If this option is omitted, every adapter whose configuration has IP enabled is managed.
    type: list
    elements: str
notes:
  - Adapter names are matched without regard to case, and duplicate names are rejected.
  - When O(adapter_names) is provided, it must contain at least one name and each adapter must be IP-enabled.
  - The module validates every selected adapter before changing any of them.
    If a later adapter fails after earlier adapters have already changed, the earlier changes are not rolled back.
  - Windows reports DHCP-not-enabled when changing an adapter without DHCP to O(state=default).
    The module fails for that adapter rather than reporting an unsuccessful setting as changed.
  - The module uses Windows PowerShell 3.0 or later CIM cmdlets.
  - A return code of 1 from Windows sets the returned reboot_required value to true, although changes usually take effect without a reboot.
author:
  - Thomas Moore (@tmmruk)
'''

EXAMPLES = r'''
- name: Disable NetBIOS system wide
  ansible.windows.win_netbios:
    state: disabled

- name: Disable NetBIOS on one adapter
  ansible.windows.win_netbios:
    state: disabled
    adapter_names:
      - Ethernet 2

- name: Enable NetBIOS on public and backup adapters
  ansible.windows.win_netbios:
    state: enabled
    adapter_names:
      - Public
      - Backup

- name: Restore the default NetBIOS setting on all IP-enabled adapters
  ansible.windows.win_netbios:
    state: default
'''

RETURN = r'''
reboot_required:
  description:
    - Whether Windows reported that a reboot is required to complete the configuration.
  returned: always
  type: bool
  sample: false
'''
