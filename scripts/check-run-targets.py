#!/usr/bin/env python3
"""Keep the "how to run it" instructions from rotting past what actually builds.

The failure this guards: the README (or someone's memory) says `make run` /
`nix run` launches the standalone app, while the Makefile target or the flake
output it leans on has been renamed or removed — so the one command a newcomer
tries fails, and nothing warned. Same house pattern as check-readme-rot.py and
check-claims-registry.py: resolution FAILs, text-only so it is pre-commit cheap
(it deliberately does NOT `nix eval`, which would be slow and needs the network).

  FAIL  the root Makefile is missing a target the docs/help promise
  FAIL  ui/flake.nix does not expose the standalone runner (mkLogosQmlModule +
        a `runner` package) that `make run` / `make build` resolve to
  FAIL  the README's run section stops naming `make run`
  FAIL  the Basecamp release the runner hosts the app in (ui/flake.nix `basecampRelease`)
        or the lgpm it installs with differs from infra/basecamp/release-<version>.env's

What it can prove is that the pieces line up; it cannot prove the app renders —
that is the ui/tests harness (basecamp) and the standalone driver. This is the
cheap gate that stops the docs and the build config from drifting apart.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
MAKEFILE = REPO_ROOT / "Makefile"
UI_FLAKE = REPO_ROOT / "ui" / "flake.nix"
README = REPO_ROOT / "README.md"
BASECAMP_ENVS = REPO_ROOT / "infra" / "basecamp"

# Targets the root Makefile must carry — the ones `help` advertises and the docs
# tell people to run.
REQUIRED_TARGETS = {"run", "build", "build-lgx", "appimage", "clean", "help"}
RELEASING = REPO_ROOT / "RELEASING.md"

TARGET_RE = re.compile(r"^([a-zA-Z][a-zA-Z0-9_-]*):", re.MULTILINE)


def release_pin_failures(flake: str, env_dir: Path) -> list[str]:
    """The runner's Basecamp release, and the lgpm that installs its packages, are the ones
    infra/basecamp/release-<version>.env pins: the AppImage's URL and SHA256SUMS hash, and
    LGPM_FLAKE's revision. The flake cannot read that file (it is evaluated as `path:ui`), so
    the two copies are held equal here."""
    m = re.search(r"basecampRelease\s*=\s*\{(.*?)\};", flake, re.DOTALL)
    if not m:
        return ["ui/flake.nix declares no `basecampRelease` — the runner names no Basecamp release"]
    fields = dict(re.findall(r'(\w+)\s*=\s*"([^"]*)"', m.group(1)))
    version = fields.get("version", "")
    env_file = env_dir / f"release-{version}.env"
    if not env_file.exists():
        return [f"ui/flake.nix's basecampRelease is {version!r}, but there is no {env_file.relative_to(REPO_ROOT)}"]
    env = dict(re.findall(r"^([A-Z_0-9]+)=(\S*)", env_file.read_text(encoding="utf-8"), re.MULTILINE))
    failures = []
    for key, field in (("BASECAMP_URL", "url"), ("BASECAMP_SHA256", "sha256")):
        if env.get(key) != fields.get(field):
            failures.append(
                f"ui/flake.nix basecampRelease.{field} is {fields.get(field)!r}; "
                f"{env_file.name} has {key}={env.get(key)!r}")
    lgpm_env = re.search(r"logos-package-manager/([0-9a-f]{40})", env.get("LGPM_FLAKE", ""))
    lgpm_flake = re.search(r'logos-package-manager\.url\s*=\s*"[^"]*logos-package-manager/([0-9a-f]{40})"', flake)
    if not (lgpm_env and lgpm_flake and lgpm_env.group(1) == lgpm_flake.group(1)):
        failures.append(
            f"ui/flake.nix's logos-package-manager is "
            f"{lgpm_flake.group(1) if lgpm_flake else 'unpinned'}; {env_file.name}'s LGPM_FLAKE "
            f"is {lgpm_env.group(1) if lgpm_env else 'unpinned'}")
    return failures


def check() -> list[str]:
    failures: list[str] = []

    if not MAKEFILE.exists():
        return [f"no root Makefile at {MAKEFILE.name} — `make run` cannot work"]
    make_text = MAKEFILE.read_text(encoding="utf-8")
    targets = set(TARGET_RE.findall(make_text))
    for t in sorted(REQUIRED_TARGETS - targets):
        failures.append(f"Makefile: no `{t}` target — the docs/help promise `make {t}`")

    # `make run` resolves apps.default (the standalone runner from
    # mkLogosQmlModule); `make build` resolves the `.#runner` package.
    if not UI_FLAKE.exists():
        failures.append("ui/flake.nix is missing — the run targets have nothing to build")
    else:
        flake = UI_FLAKE.read_text(encoding="utf-8")
        if "mkLogosQmlModule" not in flake:
            failures.append(
                "ui/flake.nix no longer uses mkLogosQmlModule — that is what provides "
                "apps.default (the standalone runner `make run`/`nix run` launch)"
            )
        failures += release_pin_failures(flake, BASECAMP_ENVS)
        if not re.search(r"\brunner\b\s*=", flake):
            failures.append(
                "ui/flake.nix declares no `runner` package — `make build` "
                "(nix build .#runner) will not resolve"
            )

    if README.exists() and "make run" not in README.read_text(encoding="utf-8"):
        failures.append(
            "README.md no longer tells people to `make run` — the run instructions "
            "have drifted from the Makefile"
        )

    # The release path: `make appimage` must be documented in RELEASING.md.
    if not RELEASING.exists():
        failures.append("RELEASING.md is missing — the `make appimage` release path is undocumented")
    elif "make appimage" not in RELEASING.read_text(encoding="utf-8"):
        failures.append("RELEASING.md no longer documents `make appimage`")

    return failures


def main() -> int:
    failures = check()
    for f in failures:
        print(f"FAIL  {f}")
    if failures:
        print(f"\n{len(failures)} failure(s).")
        return 1
    print("run targets OK — Makefile targets, the ui runner output, and the README agree.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
