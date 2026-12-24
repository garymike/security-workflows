#!/usr/bin/env python3
"""Pick the newest release of a pinned tool that has been out long enough.

Reads one upstream answer on stdin (GitHub's list of releases, or a project's page from
PyPI's Index API as JSON) and prints two tab-separated fields for check-tool-updates.sh:

  1. the newest stable version that counts today,
  2. a newer one that is still waiting, with its date, or nothing.

A version's age is that of its newest file, so a file that is added or replaced later
starts the wait again. Versions up to the pinned one do not wait: they are in the images
already, and a pin that was moved early by hand is not behind.

Usage: newest-release.py <pinned> <days> < answer.json
Exit:  0 = printed, 1 = no usable answer.
"""
import json
import re
import sys
from datetime import datetime, timedelta, timezone


def github(releases):
    """Yield (version, date) for each release and each of its files, without pre-releases."""
    for r in releases:
        if not r["prerelease"]:
            for date in [r["published_at"]] + [a["updated_at"] for a in r["assets"]]:
                yield r["tag_name"].lstrip("v"), date


def pypi(project):
    """Yield (version, date) for each file that was not yanked."""
    for f in project.get("files", []):
        name, version = f["filename"], ""
        if name.endswith(".whl"):  # name-1.2.3-py3-none-any.whl
            version = name.split("-")[1]
        elif name.endswith(".tar.gz"):  # name-1.2.3.tar.gz
            version = name[:-len(".tar.gz")].rpartition("-")[2]
        if not f["yanked"]:
            yield version, f["upload-time"]


def order(version):
    """Sort key: 1.10.0 is newer than 1.9.1."""
    return [int(n) for n in re.findall(r"\d+", version)]


def main():
    pinned, days = sys.argv[1], int(sys.argv[2])
    try:
        answer = json.load(sys.stdin)
    except ValueError:
        return 1

    found = {}
    for version, date in github(answer) if isinstance(answer, list) else pypi(answer):
        # Digits and dots only: a release candidate is not a release.
        if re.fullmatch(r"\d+(\.\d+)*", version):
            found[version] = max(date, found.get(version, ""))

    # Both sources give UTC in the same notation, so dates compare as text.
    limit = datetime.now(timezone.utc) - timedelta(days=days)
    limit = limit.strftime("%Y-%m-%dT%H:%M:%SZ")
    ready = [v for v in found if found[v] <= limit or order(v) <= order(pinned)]
    if not ready:
        return 1
    best, newest = max(ready, key=order), max(found, key=order)
    waiting = "" if newest == best else "%s (%s)" % (newest, found[newest][:10])
    print(best, waiting, sep="\t")
    return 0


if __name__ == "__main__":
    sys.exit(main())
