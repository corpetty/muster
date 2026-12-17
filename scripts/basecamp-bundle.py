#!/usr/bin/env python3
"""The Logos Official packages a Basecamp release needs beside Muster, as the bundle files
scripts/release-appimage.sh and scripts/basecamp-profile.sh read (exo-7a3.6).

    scripts/basecamp-bundle.py --tag 0.4.2 [--index URL_OR_FILE]

writes infra/basecamp/bundle-<tag>.tsv and catalog-<tag>.tsv from the Logos Official index:

  bundle   muster_module's and muster_ui's dependencies (module/metadata.json and
           ui/metadata.json), each at the newest version its range admits, closed over
           their own dependencies: what Basecamp's Package Manager installs for Muster.
  catalog  the apps that answer the intents muster_ui raises (APPS below) and what they
           need that the bundle does not already carry: what a person adds to use Muster
           on Ethereum and Monero.

Packages the Basecamp release ships itself (BUILTIN) are left out of both. Optional
dependencies are left out too, except the ones named in OPTIONAL. Each line is
name<TAB>url<TAB>sha256; the sha256 is the index's own, checked again on download.
"""
import argparse, json, os, re, sys, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDEX = "https://github.com/logos-co/logos-modules-release/releases/download/index/index.json"
# what Basecamp 0.4.2 ships in usr/modules and usr/plugins (as 0.4.0 did)
BUILTIN = {"capability_module", "intents_module", "modules_state", "package_downloader",
           "package_manager", "storage_module", "app_manager_ui", "main_ui", "package_manager_ui"}
# Muster's own packages: from its catalogue, never Logos Official
OURS = {"muster_module", "muster_ui", "lez_msig_module", "lez_msig_v04_module"}
# the apps that answer muster_ui's intents (ui/metadata.json `uses`)
APPS = ["evm_keystore_ui", "evm_signer_ui", "eth_rpc_ui"]
# optional dependencies worth carrying: eth_rpc_module proves balances through it
OPTIONAL = {"verified_proxy_module"}


def parse(v):
    m = re.match(r"^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$", v.strip())
    if not m:
        raise ValueError(f"not a version: {v}")
    return (int(m[1]), int(m[2]), int(m[3]), m[4] or "")


def key(v):
    a, b, c, pre = parse(v)
    return (a, b, c, pre == "", pre)          # a release sorts after its pre-releases


def satisfies(v, rng):
    """npm-style: `||` of space-separated comparators (~ ^ >= <= > < = or a bare version)."""
    if not rng or rng.strip() in ("*", "latest"):
        return parse(v)[3] == ""
    for alt in rng.split("||"):
        ok = True
        for c in alt.split():
            m = re.match(r"^(~|\^|>=|<=|>|<|=)?(.+)$", c)
            op, want = m[1] or "=", m[2]
            a, b, cc, _ = parse(want)
            kv, kw = key(v), key(want)
            if op == "~":
                ok &= kv >= kw and parse(v)[:2] == (a, b)
            elif op == "^":
                ok &= kv >= kw and (parse(v)[0] == a if a else parse(v)[:2] == (a, b))
            elif op == ">=": ok &= kv >= kw
            elif op == "<=": ok &= kv <= kw
            elif op == ">": ok &= kv > kw
            elif op == "<": ok &= kv < kw
            else: ok &= kv == kw
        if ok and parse(v)[3] == "":
            return True
    return False


def deps(entries):
    for e in entries or []:
        yield (e, "") if isinstance(e, str) else (e["name"], e.get("version", ""))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--tag", required=True)
    ap.add_argument("--index", default=INDEX)
    a = ap.parse_args()
    src = a.index
    raw = urllib.request.urlopen(src).read() if re.match(r"https?://", src) else open(src, "rb").read()
    idx = json.loads(raw)
    pk = idx["packages"]
    packages = {p["name"]: p for p in (pk.values() if isinstance(pk, dict) else pk)}

    def pick(name, rng):
        if name not in packages:
            sys.exit(f"{name} is not in the Logos Official index")
        vs = [v for v in packages[name]["versions"] if satisfies(v["manifest"]["version"], rng)]
        if not vs:
            have = ", ".join(v["manifest"]["version"] for v in packages[name]["versions"])
            sys.exit(f"no {name} satisfies {rng!r} (the index has {have})")
        return max(vs, key=lambda v: key(v["manifest"]["version"]))

    def close(roots, chosen):
        queue = list(roots)
        while queue:
            name, rng = queue.pop(0)
            if name in BUILTIN or name in OURS:
                continue
            if name in chosen:
                if not satisfies(chosen[name]["manifest"]["version"], rng):
                    sys.exit(f"{name} {chosen[name]['manifest']['version']} does not satisfy {rng!r} as well")
                continue
            v = pick(name, rng)
            chosen[name] = v
            m = v["manifest"]
            queue += list(deps(m.get("dependencies")))
            queue += [d for d in deps(m.get("optional_dependencies")) if d[0] in OPTIONAL]
        return chosen

    meta = [json.load(open(os.path.join(ROOT, p))) for p in ("module/metadata.json", "ui/metadata.json")]
    roots = [d for m in meta for d in deps(m.get("dependencies"))]
    roots += [d for m in meta for d in deps(m.get("optional_dependencies")) if d[0] in OPTIONAL]
    bundle = close(roots, {})
    catalog = close([(n, "") for n in APPS], dict(bundle))
    for k in bundle:
        catalog.pop(k)

    def write(path, chosen, head):
        with open(path, "w") as f:
            f.write(head)
            f.write("# name<TAB>url<TAB>sha256, generated by scripts/basecamp-bundle.py --tag " + a.tag + "\n")
            for name in sorted(chosen):
                v = chosen[name]
                f.write(f"{name}\t{v['url']}\t{v['sha256']}\n")
        print(f"{os.path.relpath(path, ROOT)}: " +
              ", ".join(f"{n} {chosen[n]['manifest']['version']}" for n in sorted(chosen)))

    base = os.path.join(ROOT, "infra", "basecamp")
    write(os.path.join(base, f"bundle-{a.tag}.tsv"), bundle,
          f"# The Logos Official packages Muster needs on Basecamp {a.tag}, baked into the release\n"
          "# AppImage beside it (scripts/release-appimage.sh): muster_module's and muster_ui's\n"
          "# dependencies, each at the newest version its range admits, closed over their own.\n")
    write(os.path.join(base, f"catalog-{a.tag}.tsv"), catalog,
          f"# What a person adds from Basecamp {a.tag}'s default catalog to use Muster on Ethereum: the\n"
          "# apps that answer the intents muster_ui raises and what they need beyond the bundle.\n"
          "# scripts/basecamp-profile.sh installs both files.\n")


if __name__ == "__main__":
    main()
