#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: (c) 2017, Andrew Saraceni <andrew.saraceni@gmail.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r'''
---
module: win_eventlog_entry
short_description: Write entries to Windows event logs
version_added: "3.11.0"
description:
  - Write an entry to an existing Windows classic event log from a registered event source.
options:
  log:
    description:
      - Name of the event log to write the entry to.
      - This must be the log name, not its display name.
      - The log must already exist. Use M(ansible.windows.win_eventlog) to manage event logs and sources.
    type: str
    required: true
  source:
    description:
      - Name of the registered source that indicates where the entry came from.
      - The source must already belong to the specified event log.
    type: str
    required: true
  event_id:
    description:
      - The numeric event identifier for the entry.
      - The value must be between 0 and 65535.
    type: int
    required: true
  msg:
    description:
      - The message body for the event entry.
    type: str
    required: true
  entry_type:
    description:
      - The event entry type to write.
    type: str
    choices: [ Error, FailureAudit, Information, SuccessAudit, Warning ]
    default: Information
  category:
    description:
      - The task category to associate with the entry.
      - The value must be between 0 and 32767, matching the range accepted by Windows PowerShell.
      - If this option is omitted, the written entry uses category C(0).
    type: int
  raw_data:
    description:
      - Binary data to associate with the event entry.
      - The value must be a comma-separated list of integers between 0 and 255.
      - For example, C(10,20) writes the bytes C(0x0a) and C(0x14).
      - Surrounding whitespace is ignored around each value.
    type: str
notes:
  - This module writes to classic Windows event logs using the .NET C(System.Diagnostics.EventLog) API.
  - Supports both Windows PowerShell 5.1 and PowerShell 7+ on Windows.
  - This module supersedes community.windows.win_eventlog_entry, where the event text option was named message.
  - The log and source must exist before this module runs and the source must belong to the specified log.
  - Some event logs require administrator rights to write entries.
  - O(log), O(source), and O(msg) must contain at least one non-whitespace character.
  - An empty O(raw_data) string is treated as omitted and writes no binary data.
  - This module always reports a change when the entry is accepted.
  - In check mode, the module reports a change but does not write the entry.
  - The event text is specified with I(msg) because C(message) is reserved by ansible-core and cannot be used as a module parameter.
seealso:
  - module: ansible.windows.win_eventlog
author:
  - Andrew Saraceni (@andrewsaraceni)
'''

EXAMPLES = r'''
- name: Write an entry to a Windows event log
  ansible.windows.win_eventlog_entry:
    log: MyNewLog
    source: NewLogSource1
    event_id: 1234
    msg: This is a test log entry.

- name: Write an error entry with a category and binary data
  ansible.windows.win_eventlog_entry:
    log: AnotherLog
    source: MyAppSource
    event_id: 5000
    msg: An error has occurred.
    entry_type: Error
    category: 5
    raw_data: 10,20
'''

RETURN = r'''
entry:
  description:
    - Details of the entry that was written, or the entry that would be written in check mode.
    - C(raw_data) is C(null) when I(raw_data) is not supplied or is an empty string.
  returned: success
  type: dict
  sample:
    log: MyNewLog
    source: NewLogSource1
    event_id: 1234
    entry_type: Information
    category: 5
    raw_data:
      - 10
      - 20
'''
