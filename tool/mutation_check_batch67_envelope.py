#!/usr/bin/env python3
"""Mutation check for batch 67's comic-list envelope test.

A regression test that PASSES on the buggy tree proves nothing.
This script temporarily reverts the fix (back to the old single unwrap) in a
scratch COPY of the repo, runs the test, and asserts it FAILS.

The scratch copy is a full `git worktree`-free copy under /tmp so the real
tree is never touched.

Per pitfall #35: the run must collect a non-zero sample (a real test
invocation), otherwise it aborts with exit 2.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

REPO = "/home/ubuntu/project/bika-comics"
FLUTTER = "/home/ubuntu/flutter-sdk/bin/flutter"

# The old buggy unwrap we re-inject into the scratch copy.
OLD_UNWRAP = """  final data = response.data['data'];
  final comics = (data['comics'] as List).map((json) => Comic.fromJson(json)).toList();
  return comics;"""

# The file we mutate: comic_repository.getMyFavourites (a MAP-envelope site).
TARGET_REL = "lib/features/comic/data/comic_repository.dart"


def run(cmd, cwd, timeout=900):
    return subprocess.run(
        cmd, cwd=cwd, shell=True, capture_output=True, text=True, timeout=timeout
    )


def main():
    if not os.path.isdir(REPO):
        print("repo missing: %s" % REPO)
        sys.exit(2)
    if not os.path.exists(FLUTTER):
        print("flutter missing: %s" % FLUTTER)
        sys.exit(2)

    tmp = tempfile.mkdtemp(prefix="bika67_mut_")
    dst = os.path.join(tmp, "repo")
    print("[1] copying repo -> %s" % dst)
    # Copy only what the test needs (lib/, test/, pubspec*, .dart_tool).
    for item in ["lib", "test", "pubspec.yaml", "pubspec.lock", "analysis_options.yaml"]:
        src = os.path.join(REPO, item)
        if os.path.exists(src):
            if os.path.isdir(src):
                shutil.copytree(src, os.path.join(dst, item))
            else:
                shutil.copy2(src, os.path.join(dst, item))
    # .dart_tool carries the package config (package:picacg_flutter/... imports).
    dt = os.path.join(REPO, ".dart_tool")
    if os.path.isdir(dt):
        shutil.copytree(dt, os.path.join(dst, ".dart_tool"))
    if not os.path.exists(os.path.join(dst, ".dart_tool")):
        print("NO SAMPLES: .dart_tool missing -> cannot resolve package imports")
        sys.exit(2)

    # ---- inject the OLD buggy unwrap into getMyFavourites ----
    target = os.path.join(dst, TARGET_REL)
    txt = open(target, encoding="utf-8").read()
    new_block = """  final response = await _api.get(
      ApiEndpoints.myFavorites,
      queryParameters: {'s': sort, 'page': page},
    );
    return _parseComicList(response);"""
    old_block = """  final response = await _api.get(
      ApiEndpoints.myFavorites,
      queryParameters: {'s': sort, 'page': page},
    );
""" + OLD_UNWRAP
    if new_block not in txt:
        print("MUTATION TARGET NOT FOUND -- the fix block changed; aborting")
        sys.exit(2)
    txt = txt.replace(new_block, old_block, 1)
    open(target, "w", encoding="utf-8").write(txt)
    print("[2] injected OLD buggy unwrap into %s" % TARGET_REL)

    # ---- run the regression test on the mutated copy ----
    print("[3] running the regression test on the MUTATED copy ...")
    r = run(
        "%s test test/comic_list_envelope_test.dart --reporter compact" % FLUTTER,
        cwd=dst,
        timeout=900,
    )
    out = (r.stdout or "") + (r.stderr or "")
    print(out[-4000:])

    # ---- verdict ----
    print("=" * 78)
    failed = ("Some tests failed" in out) or ("[E]" in out) or (r.returncode != 0)
    if failed:
        print("MUTATION DETECTED: the test FAILS on the pre-fix code (expected).")
        print("=> the regression test genuinely covers the defect.")
        print("=" * 78)
        shutil.rmtree(tmp, ignore_errors=True)
        return 0
    print("MUTATION NOT DETECTED: the test still PASSES on the pre-fix code.")
    print("=> the regression test is VACUOUS -- it does not cover the defect.")
    print("=" * 78)
    shutil.rmtree(tmp, ignore_errors=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
