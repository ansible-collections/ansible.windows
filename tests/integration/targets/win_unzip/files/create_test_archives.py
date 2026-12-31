#!/usr/bin/env python
# -*- coding: utf-8 -*-

# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

from __future__ import absolute_import, division, print_function
__metaclass__ = type

import io
import os
import sys
import zipfile


def main():
    output_dir = sys.argv[1]
    os.makedirs(output_dir, exist_ok=True)

    # An archive with no entries is used to verify that the module still reports
    # a change when it creates the destination directory.
    with zipfile.ZipFile(os.path.join(output_dir, 'empty.zip'), 'w'):
        pass

    # A pre-existing archive is placed in the destination before recursive
    # extraction. It must not be expanded or deleted.
    with zipfile.ZipFile(os.path.join(output_dir, 'preexisting.zip'), 'w') as zf:
        zf.writestr('preexisting.txt', 'pre-existing archive\n')

    # The nested source archive contains another ZIP archive. Recursive
    # extraction must expand inner.zip, but must not touch preexisting.zip.
    inner_buffer = io.BytesIO()
    with zipfile.ZipFile(inner_buffer, 'w') as inner:
        inner.writestr('inner.txt', 'nested archive\n')

    with zipfile.ZipFile(os.path.join(output_dir, 'nested.zip'), 'w') as outer:
        outer.writestr('inner.zip', inner_buffer.getvalue())


if __name__ == '__main__':
    main()
