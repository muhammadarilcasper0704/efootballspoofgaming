#!/usr/bin/env python3
"""Check the exact Git tree represented by a Gitiles tarball, ignoring tar mtimes."""
import hashlib
import sys
import tarfile
from pathlib import PurePosixPath

def digest(kind, data):
    return hashlib.sha1(kind + b' ' + str(len(data)).encode() + b'\0' + data).digest()

def tree_hash(entries):
    records = []
    for key, value in entries.items():
        name = key.encode('utf-8', 'surrogateescape')
        if isinstance(value, dict):
            order = name + b'/'
            mode, raw = b'40000', tree_hash(value)
        else:
            order = name
            mode, raw = value
        records.append((order, mode + b' ' + name + b'\0' + raw))
    return digest(b'tree', b''.join(v for _, v in sorted(records)))

def read_archive(filename):
    tree = {}
    with tarfile.open(filename, 'r|gz', bufsize=256 * 1024) as arc:
        for part in arc:
            path = PurePosixPath(part.name)
            if path.is_absolute() or '..' in path.parts or not path.parts:
                raise ValueError('Invalid member path')
            if part.isdir():
                continue
            dest = tree
            for key in path.parts[:-1]:
                dest = dest.setdefault(key, {})
            if path.name in dest:
                raise ValueError('Duplicate member')
            if part.issym():
                mode, body = b'120000', part.linkname.encode()
            elif part.isfile():
                mode = b'100755' if part.mode & 0o100 else b'100644'
                body = arc.extractfile(part).read()
            else:
                raise ValueError('Unexpected member type')
            dest[path.name] = (mode, digest(b'blob', body))
    return tree_hash(tree).hex()

if __name__ == '__main__':
    trees = {
        'clang14.tar.gz': '0fa3cd27f61cc798aa9553b856ec89b36316efb6',
        'gcc64.tar.gz': '9959a53ab082bef137916638c48c9871c5d82cfd',
        'gcc32.tar.gz': '91c70ff36200356813e0992c39b8b0d47d85aa0b',
    }
    if len(sys.argv) != 2:
        sys.exit('Berikan lokasi folder cache.')
    for archive, expected in trees.items():
        result = read_archive(sys.argv[1] + '/' + archive)
        print(archive, result, flush=True)
        if result != expected:
            sys.exit('Arsip berbeda dari sumber AOSP. Berhenti.')
