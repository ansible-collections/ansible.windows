#!/usr/bin/env python
# -*- coding: utf-8 -*-

# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

from __future__ import absolute_import, division, print_function

__metaclass__ = type

import io
import sys
import tarfile


def main():
    content = b"tar escape!\n"
    info = tarfile.TarInfo(name="../win_unzip_tar_escape.txt")
    info.size = len(content)

    with tarfile.open(sys.argv[1], "w:gz") as tar:
        tar.addfile(info, io.BytesIO(content))


if __name__ == "__main__":
    main()
