#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: (c) 2015, Phil Schwartz <schwartzmx@gmail.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r'''
---
module: win_unzip
short_description: Unzips compressed files and archives on a Windows host
description:
  - Extracts compressed files and archives on a Windows host.
  - Extracts C(.zip) archives by using the .NET C(System.IO.Compression) classes.
  - Extracts tar-based archives by using the copy of C(tar.exe) that ships with
    Windows Server 2019 and later.
  - Supports other formats, recursive extraction, and password-protected archives
    by using the PowerShell Community Extensions (PSCX) module.
  - For non-Windows hosts, use M(ansible.builtin.unarchive) instead.
version_added: "3.11.0"
requirements:
  - PSCX for formats other than C(.zip) and tar-based archives.
  - PSCX when O(recurse) or O(password) is used.
options:
  src:
    description:
      - The archive to extract.
      - The path must be absolute and must refer to an existing file.
    type: path
    required: true
  dest:
    description:
      - The absolute path of the directory in which to extract the archive.
      - If the directory does not exist, the module creates it.
    type: path
    required: true
  delete_archive:
    description:
      - Remove the source archive after extraction.
      - When O(recurse) is true, also remove nested archives that were extracted from O(src).
    type: bool
    default: false
  recurse:
    description:
      - Recursively extract supported archives that are contained in the source archive.
      - This option requires PSCX.
    type: bool
    default: false
  creates:
    description:
      - If this file or directory exists, the module does not extract O(src).
    type: path
  password:
    description:
      - The password for an encrypted archive.
      - This option requires PSCX.
    type: str
notes:
  - The module is not idempotent. Unless O(creates) prevents the task, it extracts
    the archive on every run and reports a change.
  - ZIP and tar-based archives reject entries whose resolved path is outside O(dest).
  - PSCX-delegated formats rely on the PSCX provider for archive-specific safety.
  - Tar-based archives may contain only regular files and directories. The module rejects links and other special entries.
  - When O(delete_archive) and O(recurse) are both true, nested archives extracted from O(src) are removed; pre-existing archives in O(dest) are not removed.
  - Check mode does not extract, create, or remove any files. In check mode,
    C(removed) is always C(false), even when O(delete_archive) is C(true).
seealso:
  - module: ansible.builtin.unarchive
author:
  - Phil Schwartz (@schwartzmx)
'''

EXAMPLES = r'''
- name: Extract a ZIP archive
  ansible.windows.win_unzip:
    src: C:\Downloads\Library.zip
    dest: C:\Library

- name: Extract a ZIP archive and remove the archive
  ansible.windows.win_unzip:
    src: C:\Downloads\Library.zip
    dest: C:\Library
    delete_archive: true

- name: Extract an archive only when the expected file is absent
  ansible.windows.win_unzip:
    src: C:\Downloads\Library.zip
    dest: C:\Library
    creates: C:\Library\library.dll

- name: Extract a tar.gz archive
  ansible.windows.win_unzip:
    src: C:\Downloads\package.tar.gz
    dest: C:\Extracted\package

- name: Recursively extract nested archives by using PSCX
  ansible.windows.win_unzip:
    src: C:\Downloads\ApplicationLogs.zip
    dest: C:\Application\Logs
    recurse: true

- name: Recursively extract and remove nested archives
  ansible.windows.win_unzip:
    src: C:\Downloads\ApplicationLogs.zip
    dest: C:\Application\Logs
    recurse: true
    delete_archive: true

- name: Extract a password-protected archive by using PSCX
  ansible.windows.win_unzip:
    src: C:\Downloads\ApplicationLogs.7z
    dest: C:\Application\Logs
    password: '{{ encrypted_archive_password }}'
'''

RETURN = r'''
dest:
  description:
    - The destination directory that was supplied to the module.
  returned: always
  type: str
  sample: C:\ExtractedLogs\application-error-logs
removed:
  description:
    - Whether the module removed the source archive or a recursively extracted nested archive during the run.
    - This is always false in check mode.
  returned: always
  type: bool
  sample: true
src:
  description:
    - The source archive that was supplied to the module.
  returned: always
  type: str
  sample: C:\Logs\application-error-logs.zip
'''
