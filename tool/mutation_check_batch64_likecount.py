#!/usr/bin/env python3
"""Mutation check for test/comic_like_count_test.dart.

Proves the new regression test actually CATCHES the bug it is meant to
catch (skill pitfall: a test that passes on the buggy code is worthless).

Procedure:
  1. Snapshot the production file.
  2. MUTATE the production code back to the OLD buggy behaviour.
  3. Run the test -> it MUST FAIL.
  4. Restore the production file.
  5. Run the test -> it MUST PASS.
  6. Hard-fail if any step does not behave as expected.

Never leaves the tree mutated: the original content is restored in a
finally block and the final state is asserted.
"""
import os
import shutil
import subprocess
import sys

ROOT = "/home/ubuntu/project/bika-comics"
TARGET = os.path.join(ROOT, "lib/features/comic/domain/comic_model.dart")
TEST = "test/comic_like_count_test.dart"
BACKUP = "/tmp/bk64_comic_model_backup.dart"
FLUTTER = "/home/ubuntu/flutter-sdk/bin/flutter"

GOOD = "likeCount: json['totalLikes'] ??"
BAD = "likeCount: json['likeCount'] ??"


def run_test():
    env = dict(os.environ)
    env["PATH"] = "/home/ubuntu/flutter-sdk/bin:" + env.get("PATH", "")
    p = subprocess.run(
        [FLUTTER, "test", TEST],
        cwd=ROOT, env=env, capture_output=True, text=True, timeout=600)
    return p.returncode, (p.stdout + p.stderr)


def main():
    src = open(TARGET, encoding="utf-8").read()
    if GOOD not in src:
        print("FATAL: production code does not contain the expected FIXED form")
        print("       expected substring: %s" % GOOD)
        return 2
    shutil.copyfile(TARGET, BACKUP)
    results = []
    try:
        # ---------------- MUTATION 1: revert to the OLD buggy field order
        print("=" * 74)
        print("MUTATION-1: revert likeCount to the OLD buggy read (likeCount first)")
        print("=" * 74)
        mutated = src.replace(
            "likeCount: json['totalLikes'] ??\n"
            "          json['likesCount'] ??\n"
            "          json['likeCount'] ??\n"
            "          json['likes_count'] ??\n"
            "          0,",
            "likeCount: json['likeCount'] ??\n"
            "          json['likes_count'] ??\n"
            "          json['likesCount'] ??\n"
            "          json['totalLikes'] ??\n"
            "          0,")
        if mutated == src:
            print("FATAL: could not build MUTATION-1 (pattern not found)")
            return 2
        open(TARGET, "w", encoding="utf-8").write(mutated)
        rc, out = run_test()
        caught = rc != 0
        print("  exit code = %d" % rc)
        print("  test output tail:")
        for line in out.splitlines()[-14:]:
            print("    " + line)
        print("\n  MUTATION-1 %s" % ("CAUGHT (test correctly failed)" if caught
                                    else "NOT CAUGHT <-- TEST IS VACUOUS"))
        results.append(("MUTATION-1", caught))

        # ---------------- MUTATION 2: drop totalLikes entirely
        print("\n" + "=" * 74)
        print("MUTATION-2: remove 'totalLikes' from the read chain")
        print("=" * 74)
        mutated2 = src.replace(
            "likeCount: json['totalLikes'] ??\n"
            "          json['likesCount'] ??\n", "likeCount: json['likesCount'] ??\n")
        if mutated2 == src:
            print("FATAL: could not build MUTATION-2 (pattern not found)")
            return 2
        open(TARGET, "w", encoding="utf-8").write(mutated2)
        rc2, out2 = run_test()
        caught2 = rc2 != 0
        print("  exit code = %d" % rc2)
        print("  test output tail:")
        for line in out2.splitlines()[-14:]:
            print("    " + line)
        print("\n  MUTATION-2 %s" % ("CAUGHT (test correctly failed)" if caught2
                                    else "NOT CAUGHT <-- TEST IS VACUOUS"))
        results.append(("MUTATION-2", caught2))

    finally:
        # ---------------- RESTORE
        shutil.copyfile(BACKUP, TARGET)
        print("\n" + "=" * 74)
        print("RESTORE: production file restored from backup")
        print("=" * 74)

    # ---------------- FINAL: unmutated must pass
    rc3, out3 = run_test()
    print("FINAL (unmutated) exit code = %d" % rc3)
    for line in out3.splitlines()[-6:]:
        print("  " + line)

    restored = open(TARGET, encoding="utf-8").read()
    restore_ok = GOOD in restored and restored == src
    print("\nRESTORE VERIFIED: %s" % ("yes" if restore_ok else "NO"))

    ok = all(c for _n, c in results) and rc3 == 0 and restore_ok
    print("=" * 74)
    for n, c in results:
        print("  %-12s %s" % (n, "caught" if c else "NOT CAUGHT"))
    print("  FINAL       %s" % ("pass" if rc3 == 0 else "FAIL"))
    print("  RESTORE     %s" % ("ok" if restore_ok else "BROKEN"))
    print("=" * 74)
    print("RESULT: %s" % ("MUTATION CHECK PASSED - the test has discriminating power"
                          if ok else "MUTATION CHECK FAILED"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    sys.exit(main())
