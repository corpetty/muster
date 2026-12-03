## The node's RLN membership as a connectivity row (exo-eb6.3 R1). Held: off logos.test
## it says RLN is not needed; on logos.test the membership decides when it is known; a
## payer short of the funding threshold reads "awaiting funding", names the payer and
## the registry's zone, and says what to send; nothing unread ever reads as ok; and the
## constants are the preset's own (the identifier is sha256 of delivery's scope).
## Since delivery 0.4.0 / rln_module 0.20.0 (exo-7a3.12): the scopes are read from delivery's
## rlnState (relay and Mix), the provisioning step the RLN module reports leads the row (on
## awaiting_funding, its own payer and amount), a failed membership names its reason and
## whether a retry helps, and the Mix membership is reported beside the relay one.

import std/[json, strutils]
import ../src/hashing/sha256
import ../src/transport/rln_status

const Payer = "36390df30b719ab5415dff7bd2c538ae20001ecc0f49fc6e52367af602f5fc38"
let readyWallet = %*{"state": "ready", "ready": true, "payer": Payer, "network": "testnet", "detail": ""}

block constants:
  var scope: seq[byte]
  for ch in "rln/logos-delivery/v0.0.1": scope.add byte(ch)
  let d = sha256(scope)
  var hex = ""
  for b in d: hex.add toHex(b).toLowerAscii()
  doAssert hex == RlnIdentifierHex, hex
  doAssert presetOf("""{"mode":"Core","preset":"logos.test"}""") == "logos.test"
  doAssert presetOf("""{"clusterId":42}""") == "" and presetOf("nope") == ""
  echo "1. the identifier is sha256 of delivery's scope; a config's preset is read OK"

block notNeeded:
  for p in ["logos.dev", ""]:
    let r = rlnRow(RlnInputs(preset: p, node: "Disabled"))
    doAssert r["level"].getStr() == "ok" and "not needed" in r["detail"].getStr(), $r
  echo "2. off logos.test: not needed OK"

block awaitingFunding:
  let r = rlnRow(RlnInputs(preset: "logos.test", node: "Ready", wallet: readyWallet,
                           balance: %*{"account": Payer, "balance": "0"},
                           membership: %*{"registry_id": LogosTestRegistry, "state": "unknown"}))
  doAssert r["level"].getStr() == "warn" and "awaiting funding" in r["detail"].getStr(), $r
  doAssert r["payer"].getStr() == Payer and r["balance"].getStr() == "0"
  doAssert Payer in r["remedy"].getStr() and RegistryZone in r["remedy"].getStr() and
           FundingNative in r["remedy"].getStr(), $r
  # delivery v0.3.0 runs the node without a membership and holds every send, retrying
  # (seen live 2026-10-01: rlnState "Ready", "Failed to attach RLN proof"), so the row
  # says the messages wait: a room that looks fine locally is sending nothing
  doAssert "messages wait" in r["detail"].getStr(), $r
  # one short of the threshold is still short; at it, registration is under way
  let short = rlnRow(RlnInputs(preset: "logos.test", node: "Ready", wallet: readyWallet,
                               balance: %*{"balance": "199999999"}))
  doAssert "awaiting funding" in short["detail"].getStr()
  let funded = rlnRow(RlnInputs(preset: "logos.test", node: "Ready", wallet: readyWallet,
                                balance: %*{"balance": "1000000000"}))
  doAssert funded["level"].getStr() == "warn" and "under way" in funded["detail"].getStr(), $funded
  doAssert "messages wait" in funded["detail"].getStr(), $funded
  echo "3. a payer short of the threshold: awaiting funding, with the payer, the zone and the amount; messages wait OK"

block membership:
  let active = rlnRow(RlnInputs(preset: "logos.test", node: "Ready", wallet: readyWallet,
                                membership: %*{"registry_id": LogosTestRegistry, "state": "active"}))
  doAssert active["level"].getStr() == "ok" and active["payer"].getStr() == Payer, $active
  let pending = rlnRow(RlnInputs(preset: "logos.test", node: "Ready", membership: %*{"state": "pending"}))
  doAssert pending["level"].getStr() == "warn" and "registering" in pending["detail"].getStr()
  doAssert "messages wait" in pending["detail"].getStr(), $pending
  doAssert "messages wait" notin active["detail"].getStr(), $active
  for st in ["expired", "erased", "slashed", "failed"]:
    doAssert rlnRow(RlnInputs(preset: "logos.test", membership: %*{"state": st}))["level"].getStr() == "down", st
  echo "4. the membership decides when known: active ok, pending and grace warn, gone down OK"

block neverFalseGreen:
  let cases = @[
    RlnInputs(preset: "logos.test"),                                   # no node yet
    RlnInputs(preset: "logos.test", node: "Initializing"),             # wallet unread
    RlnInputs(preset: "logos.test", node: "Ready", wallet: %*{"state": "pending", "payer": ""}),
    RlnInputs(preset: "logos.test", node: "Ready", wallet: readyWallet),  # balance unread
  ]
  for c in cases:
    doAssert rlnRow(c)["level"].getStr() == "unknown", $rlnRow(c)
  doAssert rlnRow(RlnInputs(preset: "logos.test", node: "Failed", nodeMessage: "x"))["level"].getStr() == "down"
  doAssert rlnRow(RlnInputs(preset: "logos.test", node: "Ready",
                            wallet: %*{"state": "failed", "detail": "bad"}))["level"].getStr() == "down"
  echo "5. nothing unread reads as ok: no node, no wallet, no balance are unknown; failures are down OK"

block nodeState:
  # delivery's rlnState() is a `result`: its value may arrive as the state alone, as a
  # JSON object {state, message}, or inside the lp envelope; anything else is no state
  doAssert parseRlnState("Ready") == ("Ready", "")
  doAssert parseRlnState("""{"state":"Failed","message":"no chain"}""") == ("Failed", "no chain")
  doAssert parseRlnState("""{"success":true,"value":"Initializing","error":null}""") == ("Initializing", "")
  doAssert parseRlnState("""{"success":true,"value":"{\"state\":\"Ready\",\"message\":\"\"}"}""") == ("Ready", "")
  doAssert parseRlnState("""{"success":true,"value":{"state":"Disabled"}}""") == ("Disabled", "")
  doAssert parseRlnState("") == ("", "") and parseRlnState("{}") == ("", "")
  doAssert parseRlnState("""{"success":false,"error":"no node","value":null}""") == ("", "")
  echo "6. delivery's rlnState, however wrapped: the state and its message OK"

block deliveryPreset:
  # delivery 0.4.0 (acfe102, src/rln_presets.cpp) runs logos.test's relay RLN on a registry of
  # the LEZ v0.4 testnet; a membership in an earlier registry does not carry over, so the row
  # must ask about and fund this one (exo-7a3.5)
  doAssert LogosTestRegistry == "logos:testnet:e72240617cdefc92c4f7ec302bbc0127e74ea426ec5680fcea4ba3058071c834", LogosTestRegistry
  doAssert RegistryZone == "testnet.lez.logos.co", RegistryZone
  doAssert FundingNative == "200000000"
  echo "7. the registry and its zone are delivery 0.4.0's logos.test preset OK"

block scopesFromDelivery:
  # delivery 0.4.0's rlnState (src/delivery_module_plugin.cpp at acfe102), inside lp's envelope
  let raw = $(%*{"success": true, "value": $(%*{"state": "Ready", "message": "", "mode": "core",
             "registryId": "logos:testnet:aa", "rlnIdentifier": "bb", "epochSizeSec": 600,
             "mixRegistryId": "logos:testnet:cc", "mixRlnIdentifier": "dd"})})
  let sc = parseRlnScopes(raw)
  doAssert sc.registry == "logos:testnet:aa" and sc.identifier == "bb", $sc
  doAssert sc.mixRegistry == "logos:testnet:cc" and sc.mixIdentifier == "dd", $sc
  # an older delivery (no ids in its reply) or no node: the preset's own relay scope, no Mix
  let old = parseRlnScopes("Ready")
  doAssert old.registry == LogosTestRegistry and old.identifier == RlnIdentifierHex and old.mixRegistry == ""
  doAssert parseRlnScopes("").registry == LogosTestRegistry
  echo "10. the scopes are delivery's own (relay and Mix), else the preset's relay scope OK"

block provisioning:
  let fund = %*{"registry_id": "logos:testnet:aa", "state": "unknown",
                "provisioning": {"step": "awaiting_funding", "payer": Payer, "required": "250000000",
                                 "price": "200000000", "fee_reserve": "50000000", "balance": "10"}}
  let r = rlnRow(RlnInputs(preset: "logos.test", node: "Ready", membership: fund))
  doAssert r["level"].getStr() == "warn" and "awaiting funding" in r["detail"].getStr(), $r
  doAssert Payer in r["remedy"].getStr() and "250000000" in r["remedy"].getStr(), $r
  doAssert FundingNative notin r["remedy"].getStr(), "the module's own amount, not the constant"
  doAssert r["payer"].getStr() == Payer and r["required"].getStr() == "250000000" and r["balance"].getStr() == "10", $r
  doAssert "messages wait" in r["detail"].getStr()
  for (step, level, word) in [("delegating", "warn", "allocator"), ("waiting_for_wallet", "unknown", "wallet"),
                              ("registering", "warn", "registering"), ("done", "warn", "registered")]:
    let x = rlnRow(RlnInputs(preset: "logos.test", node: "Ready",
                             membership: %*{"state": "unknown", "provisioning": {"step": step}}))
    doAssert x["level"].getStr() == level and word in x["detail"].getStr(), step & " → " & $x
  let refused = rlnRow(RlnInputs(preset: "logos.test", node: "Ready",
                       membership: %*{"state": "unknown", "provisioning": {"step": "refused", "detail": "the allocator said no"}}))
  doAssert refused["level"].getStr() == "down" and "the allocator said no" in refused["detail"].getStr(), $refused
  echo "11. the RLN module's provisioning step leads the row; awaiting_funding names its payer and amount OK"

block failedReason:
  let retry = rlnRow(RlnInputs(preset: "logos.test", node: "Ready",
                     membership: %*{"state": "failed", "failed_reason": "window elapsed", "retryable": true}))
  doAssert retry["level"].getStr() == "down" and "window elapsed" in retry["detail"].getStr(), $retry
  doAssert "again" in retry["remedy"].getStr()
  let final = rlnRow(RlnInputs(preset: "logos.test", node: "Ready",
                     membership: %*{"state": "failed", "failed_reason": "refused by provider", "retryable": false}))
  doAssert "refused by provider" in final["detail"].getStr() and "not help" in final["remedy"].getStr(), $final
  echo "12. a failed membership names its reason and whether trying again helps OK"

block mix:
  let both = rlnRow(RlnInputs(preset: "logos.test", node: "Ready",
                    membership: %*{"state": "active"}, mixMembership: %*{"state": "pending"}))
  doAssert both["level"].getStr() == "ok" and both["mix"].getStr() == "pending", $both
  doAssert "Mix" in both["detail"].getStr() and "pending" in both["detail"].getStr(), $both
  let none = rlnRow(RlnInputs(preset: "logos.test", node: "Ready", membership: %*{"state": "active"}))
  doAssert not none.hasKey("mix"), $none
  echo "13. the Mix membership is reported beside the relay one OK"


echo "rln_status_test: ok"
