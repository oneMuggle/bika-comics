#!/usr/bin/env python3
"""Batch 65/66 -- endpoint parity audit: desktop req.py vs mobile ApiEndpoints.

Extract the URL literal the desktop builds for every request class, then check
whether the mobile has a matching endpoint.  Report mobile-missing endpoints.

This is a MANIFEST-style diff but on ENDPOINTS (not files) -- the batch-61
manifest blind spot was about image URLs, so this audit deliberately compares
the API surface itself.
"""
import os
import re
import sys

DESKTOP_REQ = "/home/ubuntu/project/picacg-qt-temp/src/server/req.py"
MOBILE_CONST = "/home/ubuntu/project/bika-comics/lib/shared/constants/api_constants.dart"
MOBILE_REPO_DIR = "/home/ubuntu/project/bika-comics/lib"

desktop = open(DESKTOP_REQ, encoding="utf-8").read()
mobile_const = open(MOBILE_CONST, encoding="utf-8").read()

# --- desktop: per class, the url it builds ---------------------------------
classes = re.split(r"\nclass ", desktop)
desktop_urls = {}  # class name -> url literal(s)
for chunk in classes[1:]:
    name = chunk.split("(")[0].strip()
    if not name:
        continue
    urls = []
    # url = config.Url + "xxx"  /  url = config.Url + "xxx/{}.format(...)"
    for m in re.finditer(r'url\s*=\s*config\.Url\s*\+\s*"([^"]+)"', chunk):
        urls.append(m.group(1))
    for m in re.finditer(r'url\s*=\s*config\.Url\s*\+\s*\'([^\']+)\'', chunk):
        urls.append(m.group(1))
    # e.g. url = config.Url + "/comics/{}/eps".format(...)
    for m in re.finditer(r'url\s*=\s*config\.Url\s*\+\s*([^,\n]+?)\.format\([^)]*\)', chunk):
        lit = re.search(r'"([^"]*)"', m.group(1))
        if lit:
            urls.append(lit.group(1))
    if urls:
        desktop_urls[name] = urls

# --- normalise a desktop url into a comparable path shape -------------------
def norm(u):
    s = u.strip()
    s = s.split("?")[0]
    s = re.sub(r"\{\}", "{id}", s)
    if not s.startswith("/"):
        s = "/" + s
    return s.rstrip("/")


def path_of(u):
    """'comics/{id}/eps' -> 'comics'"""
    p = norm(u).lstrip("/")
    parts = [x for x in p.split("/") if x]
    # drop leading generic segments
    if parts and parts[0] in ("comics", "users", "comments", "games", "chat",
                               "collections", "pica-apps", "keywords", "speed"):
        return parts[0]
    return parts[0] if parts else ""


# --- mobile: endpoints present ---------------------------------------------
mobile_paths = set()
for m in re.finditer(r"static\s+(?:const\s+)?String\s+\w+\s*=\s*'([^']+)'", mobile_const):
    mobile_paths.add(path_of(m.group(1)))
for m in re.finditer(r"static\s+(?:const\s+)?String\s+\w+\s*=\s*\"([^\"]+)\"", mobile_const):
    mobile_paths.add(path_of(m.group(1)))

# also scan the whole mobile lib for endpoint usage (all features)
mobile_used = set()
for root, _dirs, files in os.walk(MOBILE_REPO_DIR):
    for fn in files:
        if not fn.endswith(".dart"):
            continue
        txt = open(os.path.join(root, fn), encoding="utf-8").read()
        for m in re.finditer(r"['\"]/((?:comics|users|comments|games|chat|collections|pica-apps|keywords|speed|auth|user|my|categories|tags|collections)[^'\"]*)['\"]", txt):
            mobile_used.add(path_of(m.group(0).strip("'\"")))

known = mobile_paths | mobile_used

print("=" * 100)
print("DESKTOP req.py classes: %d (with url)" % len(desktop_urls))
print("MOBILE endpoint roots known: %d" % len(known))
print("=" * 100)

missing = []
for name, urls in sorted(desktop_urls.items()):
    for u in urls:
        p = path_of(u)
        if not p:
            continue
        if p not in known:
            missing.append((name, norm(u), p))

if missing:
    print("\nDESKTOP ENDPOINTS WITH NO MOBILE MATCH:")
    for name, u, p in missing:
        print("  %-28s %-34s (root=%s)" % (name, u, p))
else:
    print("\nALL desktop endpoint roots have a mobile counterpart.")

print("\n" + "=" * 100)
print("MOBILE endpoint roots never used by desktop (mobile-only extras):")
for p in sorted(known):
    if p and not any(p == path_of(u) for us in desktop_urls.values() for u in us):
        print("  %s" % p)
print("=" * 100)

# hard-fail on zero samples (pitfall #35)
if not desktop_urls:
    print("ERROR: parsed 0 desktop request classes -- vacuous audit")
    sys.exit(2)
if not known:
    print("ERROR: parsed 0 mobile endpoints -- vacuous audit")
    sys.exit(2)

print("\nSAMPLES: desktop_classes=%d mobile_roots=%d missing=%d"
      % (len(desktop_urls), len(known), len(missing)))
