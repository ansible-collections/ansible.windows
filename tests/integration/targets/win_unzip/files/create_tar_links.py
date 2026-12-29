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
    content = b"tar link target\n"
    regular = tarfile.TarInfo(name="regular.txt")
    regular.size = len(content)

    link = tarfile.TarInfo(name="link.txt")
    link.type = tarfile.SYMTYPE
    link.linkname = "../win_unzip_tar_link_target.txt"

    with tarfile.open(sys.argv[1], "w:gz") as tar:
        tar.addfile(regular, io.BytesIO(content))
        tar.addfile(link)


if __name__ == "__main__":
    main()
