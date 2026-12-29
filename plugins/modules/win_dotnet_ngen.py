#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: (c) 2015, Peter Mounce <public@neverrunwithscissors.com>
# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r'''
---
module: win_dotnet_ngen
short_description: Update and process .NET Framework native images
version_added: "3.11.0"
description:
  - Runs the 32-bit and 64-bit .NET Framework Native Image Generator
    (NGen.exe) commands to update invalidated native images and process queued
    work.
  - The I(update) action regenerates native images that have become invalid.
  - The C(executeQueuedItems) action then processes all queued compilation jobs
    immediately.
  - On a 32-bit host only the 32-bit NGen executable is present.
  - On a 64-bit host both the 32-bit and 64-bit executables are used.
options: {}
notes:
  - Requires administrative privileges.
  - The I(update) command runs synchronously and does not depend on the NGen
    scheduled task being enabled.
  - The module fails if no supported .NET Framework 4 NGen executable is present.
  - This module always reports a change when at least one NGen executable is
    present because NGen does not expose a reliable way to determine whether
    all native images are already up to date.
  - In check mode, the module reports the commands that would run, uses a
    synthetic exit code of 0, and does not invoke NGen.
  - This module does not force a rebuild of every native image. It updates
    native images that have become invalid and processes queued work.
  - Processing queued work can take a significant amount of time and may
    produce large amounts of output.
seealso:
  - name: NGen.exe (Native Image Generator)
    description: Microsoft .NET Framework NGen command reference.
    link: https://learn.microsoft.com/en-us/dotnet/framework/tools/ngen-exe-native-image-generator
author:
  - Peter Mounce (@petemounce)
'''

EXAMPLES = r'''
- name: Update and process queued .NET Framework native images
  ansible.windows.win_dotnet_ngen:
'''

RETURN = r'''
dotnet_ngen_update_exit_code:
  description: Exit code of the 32-bit NGen C(update) command.
  returned: when the 32-bit NGen executable exists
  type: int
  sample: 0
dotnet_ngen_update_stdout:
  description: Standard output of the 32-bit NGen C(update) command.
  returned: when the 32-bit NGen executable exists
  type: str
  sample: ''
dotnet_ngen_update_stderr:
  description: Standard error of the 32-bit NGen C(update) command.
  returned: when the 32-bit NGen executable exists
  type: str
  sample: ''
dotnet_ngen_eqi_exit_code:
  description: Exit code of the 32-bit NGen C(executeQueuedItems) command.
  returned: when the 32-bit NGen executable exists
  type: int
  sample: 0
dotnet_ngen_eqi_stdout:
  description: Standard output of the 32-bit NGen C(executeQueuedItems) command.
  returned: when the 32-bit NGen executable exists
  type: str
  sample: ''
dotnet_ngen_eqi_stderr:
  description: Standard error of the 32-bit NGen C(executeQueuedItems) command.
  returned: when the 32-bit NGen executable exists
  type: str
  sample: ''
dotnet_ngen64_update_exit_code:
  description: Exit code of the 64-bit NGen C(update) command.
  returned: when the 64-bit NGen executable exists
  type: int
  sample: 0
dotnet_ngen64_update_stdout:
  description: Standard output of the 64-bit NGen C(update) command.
  returned: when the 64-bit NGen executable exists
  type: str
  sample: ''
dotnet_ngen64_update_stderr:
  description: Standard error of the 64-bit NGen C(update) command.
  returned: when the 64-bit NGen executable exists
  type: str
  sample: ''
dotnet_ngen64_eqi_exit_code:
  description: Exit code of the 64-bit NGen C(executeQueuedItems) command.
  returned: when the 64-bit NGen executable exists
  type: int
  sample: 0
dotnet_ngen64_eqi_stdout:
  description: Standard output of the 64-bit NGen C(executeQueuedItems) command.
  returned: when the 64-bit NGen executable exists
  type: str
  sample: ''
dotnet_ngen64_eqi_stderr:
  description: Standard error of the 64-bit NGen C(executeQueuedItems) command.
  returned: when the 64-bit NGen executable exists
  type: str
  sample: ''
'''
