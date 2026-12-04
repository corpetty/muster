## The contracts muster_module's build reads for optional dependencies that publish none
## (exo-7a3.14). Basecamp 0.4's builder generates a wrapper for every dependency, optional
## ones included, from its LIDL, and refuses one with none. metadata.json's
## dependency_overrides point the lez-msig provers at copies in src/api/deps/ (they are built
## in programs/lez-msig, not here) and chat_module at its released source. This holds each
## copy byte for byte to its source, so a change to a prover's contract cannot leave
## muster's copy behind.

import std/[os, json]

const Here = currentSourcePath().parentDir
let root = Here / ".." / ".."
let deps = Here / ".." / "src" / "api" / "deps"

block copies:
  for (copy, source) in [("lez_msig_module.lidl", "programs/lez-msig/lez_msig_module.lidl"),
                         ("lez_msig_v04_module.lidl", "programs/lez-msig/lez04/lez_msig_v04_module.lidl")]:
    doAssert fileExists(root / source), source & " is missing"
    doAssert readFile(deps / copy) == readFile(root / source),
      "src/api/deps/" & copy & " differs from " & source & ": copy it again"
  echo "1. the provers' contracts in src/api/deps are their sources' OK"

block overrides:
  let m = parseJson(readFile(Here / ".." / "metadata.json"))
  let ov = m["dependency_overrides"]
  for name in ["chat_module", "lez_msig_module", "lez_msig_v04_module"]:
    doAssert ov.hasKey(name), name & " has no dependency_overrides entry"
  for name in ["lez_msig_module", "lez_msig_v04_module"]:
    doAssert fileExists(Here / ".." / ov[name]["file"].getStr()), name & ": its file is missing"
  doAssert ov["chat_module"]["input"].getStr() == "logos-chat-module"
  echo "2. every optional dependency without a published contract is pointed at one OK"

echo "dependency_contracts_test: all OK"
