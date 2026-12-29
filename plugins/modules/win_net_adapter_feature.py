#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: (c) 2020, ライトウェルの人 <jiro.higuchi@shi-g.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r'''
---
module: win_net_adapter_feature
version_added: "3.11.0"
short_description: Enable or disable network adapter bindings
description:
- Enables or disables one or more network adapter bindings.
- Each requested component ID must be present on every selected network adapter.
requirements:
- Windows 8, Windows Server 2012, or newer; the required NetAdapter module is included on these versions
notes:
- The exact value C(*) selects every visible network adapter and must be the only entry in O(interface).
- Enabling some adapter bindings can automatically disable other adapter bindings. Only the requested bindings are verified.
- Only visible network adapters and bindings are managed. Hidden adapters and bindings are not selected.
- Changing a binding restarts the adapter and may cause loss of network connectivity depending on the binding.
- Some bindings are mandatory and cannot be disabled.
- In check mode, the cmdlets run with C(-WhatIf) and the returned I(enabled_after) values remain the current values.
author:
- ライトウェルの人 (@jirolin)
options:
  interface:
    description:
    - The name of one or more network adapter interfaces, for example C(Ethernet0).
    - The exact value C(*) selects all visible network adapters.
    - The C(*) value must be the only list entry.
    - The list cannot be empty.
    required: true
    type: list
    elements: str
  state:
    description:
    - Whether the selected bindings should be enabled or disabled.
    choices:
    - enabled
    - disabled
    default: enabled
    type: str
  component_id:
    description:
    - The component ID of each binding to manage.
    - Every selected network adapter must expose each requested component ID.
    - The list cannot be empty.
    - Common component IDs include C(ms_implat) for the Microsoft Network Adapter Multiplexor Protocol,
      C(ms_lltdio) for the Link-Layer Topology Discovery Mapper I/O Driver, C(ms_tcpip6) for Internet Protocol
      Version 6 (TCP/IPv6), C(ms_tcpip) for Internet Protocol Version 4 (TCP/IPv4), C(ms_lldp) for the Microsoft
      LLDP Protocol Driver, C(ms_rspndr) for the Link-Layer Topology Discovery Responder, C(ms_msclient) for Client
      for Microsoft Networks, and C(ms_pacer) for the QoS Packet Scheduler.
    - To find the component ID of a custom binding, inspect the I(ComponentID) property returned by the
      C(Get-NetAdapterBinding) cmdlet.
    required: true
    type: list
    elements: str
'''

EXAMPLES = r'''
- name: Enable IPv6 on multiple adapters
  ansible.windows.win_net_adapter_feature:
    interface:
      - Ethernet0
      - Ethernet1
    state: enabled
    component_id: ms_tcpip6

- name: Disable IPv4 and IPv6 on all visible adapters
  ansible.windows.win_net_adapter_feature:
    interface: '*'
    state: disabled
    component_id:
      - ms_tcpip
      - ms_tcpip6

- name: Check whether IPv6 would be enabled on an adapter
  ansible.windows.win_net_adapter_feature:
    interface: Ethernet0
    state: enabled
    component_id: ms_tcpip6
  check_mode: true
  register: binding_check

- name: Show the predicted binding state
  ansible.builtin.debug:
    var: binding_check.bindings
'''

RETURN = r'''
bindings:
  description: The requested bindings, their desired state, and whether each one changed.
  returned: success
  type: list
  elements: dict
  contains:
    interface:
      description: Network adapter interface name for the binding.
      returned: always
      type: str
      sample: Ethernet0
    component_id:
      description: Component ID of the network adapter binding.
      returned: always
      type: str
      sample: ms_tcpip6
    state:
      description: Requested state of the binding.
      returned: always
      type: str
      sample: enabled
    changed:
      description: Whether the binding differs from its state before the task.
      returned: always
      type: bool
      sample: true
    enabled_before:
      description: Whether the binding was enabled before the task ran.
      returned: always
      type: bool
      sample: false
    enabled_after:
      description: Whether the binding is enabled after the task. This is unchanged in check mode.
      returned: always
      type: bool
      sample: true
'''
