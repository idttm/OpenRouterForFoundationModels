#!/usr/bin/env python3
"""Reject private operational files and credential patterns in a public Git tree."""
import argparse
from pathlib import PurePosixPath
import re
import subprocess
import sys

PRIVATE_NAMES = {
    'agents.md', 'claude.md', 'gemini.md', 'copilot-instructions.md',
    '.env', '.netrc', 'credentials.json',
}
PRIVATE_DIRS = {
    '.grok', '.codex', '.agents', '.claude', '.build', 'deriveddata',
    'xcuserdata', 'secrets', 'harness',
}
PRIVATE_PATHS = {
    'scripts/check-compatibility.sh', 'docs/harness.md',
    'docs/os27compatibility.md', 'docs/apicompatibility.md',
    'docs/multiagentreview.md', 'docs/public_release_checklist.md',
}
PATTERNS = {
    'credential': re.compile(rb'sk-or-v1-[a-f0-9]{32,}|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|BEGIN (?:RSA |OPENSSH |EC )?PRIVATE KEY'),
    'personal home path': re.compile(rb'/Users/[A-Za-z0-9._-]+/'),
}


def git(*args):
    return subprocess.check_output(['git', *args])


def entries(ref, staged):
    command = ('ls-files', '--stage', '-z') if staged else ('ls-tree', '-rz', '--full-tree', ref)
    for record in git(*command).split(b'\0'):
        if not record:
            continue
        metadata, path = record.split(b'\t', 1)
        fields = metadata.split()
        if staged:
            if fields[2] != b'0':
                raise ValueError('Resolve unmerged entries before publication.')
            oid = fields[1]
        else:
            if fields[1] != b'blob':
                raise ValueError('Submodule contents require a separate publication review.')
            oid = fields[2]
        yield path.decode(), oid.decode()


def blocked(path):
    value = PurePosixPath(path.lower())
    return (str(value) in PRIVATE_PATHS or value.name in PRIVATE_NAMES
            or any(part in PRIVATE_DIRS for part in value.parts)
            or value.name.endswith(('.pem', '.xcuserstate'))
            or (value.name.startswith('.env.') and value.name != '.env.example'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--staged', action='store_true')
    parser.add_argument('--ref', action='append')
    parser.add_argument('--history', action='store_true')
    args = parser.parse_args()
    if args.staged and (args.ref or args.history):
        parser.error('--staged cannot be combined with --ref or --history')
    refs = args.ref or ['HEAD']
    if args.history:
        refs = git('rev-list', *refs).decode().splitlines()
    checked = set()
    violations = set()
    for ref in refs:
        for path, oid in entries(ref, args.staged):
            if (path, oid) in checked:
                continue
            checked.add((path, oid))
            if blocked(path):
                violations.add((path, 'private file'))
                continue
            data = git('cat-file', 'blob', oid)
            for label, pattern in PATTERNS.items():
                if pattern.search(data):
                    violations.add((path, label))
            if PurePosixPath(path).name == '.env.example' and re.search(rb'^OPENROUTER_API_KEY=.+', data, re.M):
                violations.add((path, 'nonempty credential template'))
    if violations:
        for path, label in sorted(violations):
            # Report filenames only; never echo matched credential values.
            print(f'Publication blocked: {path} ({label})', file=sys.stderr)
        return 1
    print(f'Publication check passed ({len(checked)} file revisions).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
