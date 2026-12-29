#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: (c) 2017, Jordan Borean <jborean93@gmail.com>
# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r'''
---
module: win_security_policy
short_description: Manage local security policy settings
description:
- Change local security policy settings that are managed by SecEdit.
- The module exports the current SecEdit configuration, compares the requested
  value with the current value, and configures the policy only when they differ.
version_added: 3.11.0
options:
  section:
    description:
    - The INI section that contains the key to manage.
    - The value cannot contain carriage return, line feed, or null
      characters.
    - The module fails if the section does not exist in the SecEdit export.
    - Common exported sections include C(System Access), C(Event Audit),
      C(Registry Values), C(Privilege Rights), and C(Kerberos Policy).
    - Use M(ansible.windows.win_user_right) to manage keys in the
      C(Privilege Rights) section.
    type: str
    required: true
  key:
    description:
    - The INI key or policy name to manage in I(section).
    - The module verifies the effective value after configuring the policy and
      fails if the key is not valid for the section.
    - The value cannot contain carriage return, line feed, null, C(=), C([), or
      C(]) characters.
    type: str
    required: true
  value:
    description:
    - The value to set for I(key).
    - Use an empty string to clear a key. SecEdit omits most empty keys from
      its next export, but C(Privilege Rights) keys are written as blank
      assignments so an existing right is actually removed.
    - Boolean SecEdit values commonly use C(0) for false and C(1) for true.
    - The value cannot contain carriage return, line feed, or null
      characters.
    type: str
    required: true
notes:
- This module uses C(secedit.exe /export) and C(secedit.exe /configure).
- Both SecEdit operations require an elevated context. A non-administrator run can
  fail during export with a message that does not identify the missing privilege.
- In a domain, Group Policy can override local policy values.
- You can run C(secedit.exe /export /cfg C:\temp\secedit.ini) to inspect the
  sections, keys, and values that are available on a host.
- The requested section, key, and value are written to a SecEdit INI file.
  Invalid INI control characters are rejected before the policy is exported or
  configured.
seealso:
- module: ansible.windows.win_user_right
author:
- Jordan Borean (@jborean93)
'''

EXAMPLES = r'''
- name: Set the maximum password age
  ansible.windows.win_security_policy:
    section: System Access
    key: MaximumPasswordAge
    value: 15

- name: Do not store passwords using reversible encryption
  ansible.windows.win_security_policy:
    section: System Access
    key: ClearTextPassword
    value: 0

- name: Enable system event auditing
  ansible.windows.win_security_policy:
    section: Event Audit
    key: AuditSystemEvents
    value: 1

- name: Preview a password policy change without applying it
  ansible.windows.win_security_policy:
    section: System Access
    key: MinimumPasswordLength
    value: 14
    check_mode: true
'''

RETURN = r'''
section:
  description: The section that was requested.
  returned: success
  type: str
  sample: System Access
key:
  description: The key that was requested.
  returned: success
  type: str
  sample: MaximumPasswordAge
value:
  description: The requested value.
  returned: success
  type: str
  sample: 15
current_value:
  description: The value found in the SecEdit export before any change is applied.
  returned: success
  type: raw
  sample: 0
import_log:
  description: The log from the SecEdit configure operation. This is useful when
    diagnosing a failed policy configuration.
  returned: when SecEdit is configured
  type: str
  sample: Completed 6 percent (0/15)\tProcess Privilege Rights area.
export_log:
  description: The log from a failed SecEdit export operation. This is useful
    when diagnosing an intermittent export failure.
  returned: failure when SecEdit export fails
  type: str
  sample: Completed 0 percent (0/1)\tProcess Security Policy area.
rc:
  description: The exit code from a failed SecEdit operation.
  returned: failure
  type: int
  sample: -1
stdout:
  description: The standard output from a failed SecEdit operation.
  returned: failure
  type: str
  sample: check log for error details
stderr:
  description: The standard error from a failed SecEdit operation.
  returned: failure
  type: str
  sample: failed to import security policy
'''
