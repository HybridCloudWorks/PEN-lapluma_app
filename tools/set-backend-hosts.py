#!/usr/bin/env python3
"""Set the app's backend addresses and its domain, everywhere they are written, in one go.

    python tools/set-backend-hosts.py --staging https://fc-gateway-staging-1a2b3c4d.uc.gateway.dev
    python tools/set-backend-hosts.py --domain foliocliq.com
    python tools/set-backend-hosts.py --check
    python tools/set-backend-hosts.py --print staging

`BackendHosts.swift` holds the values. The Xcode project, the entitlements, the release manifest and
the App Store texts need copies, because they can't read Swift. This writes all of them, and `--check`
fails if any copy differs, so CI catches one edited by hand.

A host that ends in `.invalid` stands for an environment that hasn't been built yet.
`--require-built staging` fails on one, which keeps such a build out of TestFlight.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = "apps/packages/ApertureKit/Sources/ApertureDomain/BackendHosts.swift"
KEYS = ("development", "staging", "domain")

# (file, pattern whose one group is the value, key, how many times it appears)
COPIES = (
    ("apps/ios/ApertureApp.xcodeproj/project.pbxproj", r'APERTURE_(?:WORKFLOW_)?API_BASE_URL = "https://([^"]+)";(?=(?:(?!name = ).)*?name = Debug)', "development", 2),
    ("apps/ios/ApertureApp.xcodeproj/project.pbxproj", r'APERTURE_(?:WORKFLOW_)?API_BASE_URL = "https://([^"]+)";(?=(?:(?!name = ).)*?name = Release)', "staging", 2),
    ("apps/ios/ApertureApp/ApertureApp.entitlements", r"<string>webcredentials:([^<?]+)\?mode=developer</string>", "development", 1),
    ("apps/ios/ApertureApp/ApertureApp.entitlements", r"<string>webcredentials:([^<?]+)</string>", "domain", 1),
    ("apps/ios/AppStore/review/submission-manifest.staging.json", r'"apiGatewayEndpoint": "https://([^"]+)"', "staging", 1),
    ("apps/ios/AppStore/review/review-account.md", r"\(`https://([^`/]+)`\)", "staging", 1),
    ("apps/ios/AppStore/review/review-account.md", r"\*\*Developer Support\*\*: `https://([^`/]+)`", "domain", 1),
    ("apps/ios/AppStore/review/age-rating.md", r"official `https://([^`/]+)`", "domain", 1),
    ("apps/ios/AppStore/review/app-privacy-answers.md", r"Privacy Policy URL\*\*: `https://([^`/]+)/privacy`", "domain", 1),
    ("apps/ios/AppStore/APP_STORE_SUBMISSION_V1.md", r"(?:Support|Marketing|Privacy Policy) URL\*\*: `https://([^`/]+)", "domain", 3),
)
HOST = re.compile(r"^(?=.{4,253}$)[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$")


class HostError(Exception):
    pass


def slots() -> list[tuple[str, str, str, int]]:
    return [(SOURCE, rf'public static let {key} = "([^"]+)"', key, 1) for key in KEYS] + list(COPIES)


def find(root: Path, path: str, pattern: str, count: int) -> tuple[str, list[re.Match[str]]]:
    text = (root / path).read_bytes().decode("utf-8")
    matches = list(re.finditer(pattern, text, re.S))
    if len(matches) != count:
        raise HostError(f"{path}: expected {count} place(s) for {pattern[:50]}…, found {len(matches)}")
    return text, matches


def current(root: Path = ROOT) -> dict[str, str]:
    return {key: find(root, SOURCE, pattern, 1)[1][0].group(1) for _, pattern, key, _ in slots()[: len(KEYS)]}


def problems(root: Path = ROOT) -> list[str]:
    values = current(root)
    found = []
    for path, pattern, key, count in slots():
        for match in find(root, path, pattern, count)[1]:
            if match.group(1) != values[key]:
                found.append(f"{path}: {key} is {match.group(1)}, but {Path(SOURCE).name} says {values[key]}")
    return found


def clean(value: str) -> str:
    """Accepts a host or a full https address, as Terraform's gateway_url output prints it."""
    host = value.strip().removeprefix("https://").rstrip("/").lower()
    if not HOST.match(host):
        raise HostError(f"{value!r} is not a host name or an https address without a path")
    return host


def write(changes: dict[str, str], root: Path = ROOT) -> list[str]:
    # Every slot is found before anything is written, so a failure leaves no file half done.
    edits: dict[str, list[tuple[int, int, str]]] = {}
    texts: dict[str, str] = {}
    for path, pattern, key, count in slots():
        text, matches = find(root, path, pattern, count)
        texts[path] = text
        if key in changes:
            edits.setdefault(path, []).extend((*match.span(1), changes[key]) for match in matches)
    for path, spans in edits.items():
        text = texts[path]
        for start, end, value in sorted(spans, reverse=True):
            text = text[:start] + value + text[end:]
        (root / path).write_bytes(text.encode("utf-8"))
    return sorted(edits)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dev", metavar="HOST", help="development gateway")
    parser.add_argument("--staging", metavar="HOST", help="staging gateway")
    parser.add_argument("--domain", metavar="DOMAIN", help="the product's own domain")
    parser.add_argument("--check", action="store_true", help="fail if any copy differs")
    parser.add_argument("--require-built", choices=("development", "staging"), help="fail if that host is still a .invalid stand-in")
    parser.add_argument("--print", dest="show", choices=KEYS, help="print one value")
    args = parser.parse_args(argv)
    changes = {key: value for key, value in (("development", args.dev), ("staging", args.staging), ("domain", args.domain)) if value}
    try:
        if changes:
            for path in write({key: clean(value) for key, value in changes.items()}):
                print(f"Updated {path}")
        if args.show:
            print(current()[args.show])
            return 0
        if not (changes or args.check or args.require_built):
            parser.error("nothing to do; pass --staging, --dev, --domain, --check or --print")
        found = problems()
        if args.require_built and current()[args.require_built].endswith(".invalid"):
            found.append(f"{args.require_built} has no backend yet. Set its address with --{args.require_built.replace('development', 'dev')} first.")
    except HostError as error:
        found = [str(error)]
    for line in found:
        print(f"ERROR: {line}", file=sys.stderr)
    if not found:
        print("Backend hosts match everywhere.")
    return 1 if found else 0


if __name__ == "__main__":
    raise SystemExit(main())
