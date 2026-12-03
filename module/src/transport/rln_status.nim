## The node's RLN membership, as one connectivity row (exo-eb6.3 R1). Pure: it reads
## the replies muster_module gathers from delivery and the two RLN modules, and says
## what stands and what to do next. Never a false green: an unread reply is "unknown".
##
## Only the logos.test preset runs RLN (delivery v0.3.0). There a node runs without a
## membership, but it sends nothing until one is active: delivery holds each message
## and retries. The RLN modules provision the node's own wallet on the registry's
## zone and register by themselves once its payer holds the price plus a fee reserve,
## so the one step left to a person is funding that payer. Design:
## docs/design/rln-membership.md §6.

import std/[json, strutils]

const
  RlnPreset* = "logos.test"
    ## the one built-in delivery preset with RLN on
  LogosTestRegistry* = "logos:testnet:e72240617cdefc92c4f7ec302bbc0127e74ea426ec5680fcea4ba3058071c834"
    ## that preset's relay registry: the registration program's config account, CAIP-10.
    ## Since delivery 0.4.0 (acfe102, src/rln_presets.cpp) it is on the LEZ v0.4 testnet,
    ## beside a second registry for Mix; a membership in an earlier registry
    ## (logos:testnet:fd322d32…b971, delivery v0.3.3) does not carry over
  RlnIdentifierHex* = "5e269b6a19fce081f5808b13442dcbc3522197638dd38df5a28bc4e55236b977"
    ## sha256("rln/logos-delivery/v0.0.1"), delivery's application scope
  RegistryZone* = "testnet.lez.logos.co"
    ## the registry's LEZ zone (LEZ v0.4 since delivery 0.4.0; before v0.3.3, a zone of its
    ## own at 209.38.241.182:3240)
  FundingNative* = "200000000"
    ## what delivery's guide asks a payer to hold: the price plus a fee reserve
    ## (about 1.8e8 at base fee 8, most of it refunded)
  Held = "; this node's messages wait until it is active"
    ## delivery v0.3.0 runs the node without a membership and holds every send,
    ## retrying (rlnState reads "Ready" all the while), so a room that looks fine
    ## locally sends nothing: the row says so

type
  RlnInputs* = object
    preset*: string        ## the delivery config's preset ("" for a hand-written config)
    node*: string          ## delivery rlnState: Disabled | Initializing | Ready | Failed; "" = no node
    nodeMessage*: string   ## the reason, when Failed
    wallet*: JsonNode      ## rln_lez_module.wallet_status; nil = unread
    balance*: JsonNode     ## rln_lez_module.get_native_balance(payer); nil = unread
    membership*: JsonNode  ## rln_module.get_membership_state; nil = unread
    mixMembership*: JsonNode
      ## the same for the Mix registry delivery 0.4.0 names beside the relay one; nil = none
      ## asked (delivery named no Mix registry) or unread
  RlnScopes* = object
    registry*, identifier*: string        ## the relay membership's scope
    mixRegistry*, mixIdentifier*: string  ## the Mix membership's; "" when delivery names none

proc presetOf*(cfgJson: string): string =
  ## The preset a delivery config names, "" when it names none or is not JSON.
  try:
    let j = parseJson(cfgJson)
    if j.kind == JObject: return j{"preset"}.getStr()
  except CatchableError: discard
  ""

proc parseRlnState*(raw: string): tuple[state, message: string] =
  ## Delivery's rlnState() reply, however it arrives: the state alone ("Ready"), a JSON
  ## object {state, message}, or either inside the lp result envelope {success, value}.
  ## ("", "") when it carries no state (no node yet, an error, nothing).
  var j: JsonNode
  try: j = parseJson(raw)
  except CatchableError:
    return (if raw.len > 0 and raw.allCharsInSet(Letters): (raw, "") else: ("", ""))
  for _ in 0 .. 3:                       # unwrap the envelope and any JSON-in-a-string
    case j.kind
    of JString:
      let s = j.getStr()
      try: j = parseJson(s)
      except CatchableError: return (s, "")
    of JObject:
      if j.hasKey("state"): return (j{"state"}.getStr(), j{"message"}.getStr())
      if j.hasKey("value") and j{"success"}.getBool(true): j = j["value"]
      else: return ("", "")
    else: return ("", "")
  ("", "")

proc rlnObject(raw: string): JsonNode =
  ## rlnState's object, unwrapped from the lp envelope and any JSON-in-a-string; nil if none.
  var j: JsonNode
  try: j = parseJson(raw)
  except CatchableError: return nil
  for _ in 0 .. 3:
    case j.kind
    of JString:
      try: j = parseJson(j.getStr())
      except CatchableError: return nil
    of JObject:
      if j.hasKey("state"): return j
      if j.hasKey("value") and j{"success"}.getBool(true): j = j["value"]
      else: return nil
    else: return nil
  nil

proc parseRlnScopes*(raw: string): RlnScopes =
  ## The registries and identifiers delivery's rlnState names (delivery 0.4.0 names the
  ## relay scope and, with Mix, a second one), so the membership asked about is the one
  ## the node runs under. An older delivery or no node: the preset's relay scope, no Mix.
  result = RlnScopes(registry: LogosTestRegistry, identifier: RlnIdentifierHex)
  let j = rlnObject(raw)
  if j == nil: return
  if j{"registryId"}.getStr().len > 0: result.registry = j["registryId"].getStr()
  if j{"rlnIdentifier"}.getStr().len > 0: result.identifier = j["rlnIdentifier"].getStr()
  result.mixRegistry = j{"mixRegistryId"}.getStr()
  result.mixIdentifier = j{"mixRlnIdentifier"}.getStr()
  if result.mixRegistry.len > 0 and result.mixIdentifier.len == 0:
    result.mixIdentifier = result.identifier

proc decLess(a, b: string): bool =
  ## a < b for canonical decimal strings (u128 balances exceed JSON numbers)
  let x = a.strip(chars = {'0'}, trailing = false)
  let y = b.strip(chars = {'0'}, trailing = false)
  if x.len != y.len: return x.len < y.len
  x < y

proc row(level, detail: string, remedy = ""): JsonNode =
  result = %*{"key": "rln", "name": "RLN membership", "level": level, "detail": detail,
              "source": "room", "introducedBy": []}
  if remedy.len > 0: result["remedy"] = %remedy

proc rlnRow*(i: RlnInputs): JsonNode =
  ## The row, with the payer and balance beside it when known (for a copy button).
  if i.preset != RlnPreset:
    let fleet = (if i.preset.len > 0: i.preset else: "this network")
    return row("ok", "not needed: " & fleet & " runs no RLN")
  # the membership decides when it is known: it is what sending needs
  let m = (if i.membership != nil and i.membership.kind == JObject: i.membership else: newJObject())
  let state = m{"state"}.getStr()
  let payerKnown = (if i.wallet != nil and i.wallet.kind == JObject: i.wallet{"payer"}.getStr() else: "")
  case state
  of "active":
    result = row("ok", "active: this node's messages carry RLN proofs")
  of "grace_period":
    result = row("warn", "in its grace period: it expires soon",
                 "Register again before it expires (the RLN module does this once its payer is funded).")
  of "pending":
    result = row("warn", "registering: usually 1–3 minutes once the funds land" & Held)
  of "failed":
    # rln_module 0.20.0 says why, and whether a retry can succeed
    let why = m{"failed_reason"}.getStr()
    let retry = m{"retryable"}.getBool(true)
    result = row("down", "membership failed" & (if why.len > 0: ": " & why else: "") &
                 "; this node cannot send on " & RlnPreset,
                 (if retry: "The RLN module tries again by itself; funding the payer again may be needed."
                  else: "Trying again will not help: " & (if why.len > 0: why else: "the registry refused it") & "."))
  of "expired", "erased", "slashed":
    result = row("down", "membership " & state & ": this node cannot send on " & RlnPreset,
                 "Fund the payer again; the RLN module registers a new membership by itself.")
  else:
    # no membership yet: rln_module 0.20.0 reports how far provisioning has got
    let prov = m{"provisioning"}
    if prov != nil and prov.kind == JObject:
      let detail = prov{"detail"}.getStr()
      let tail = (if detail.len > 0: " (" & detail & ")" else: "")
      case prov{"step"}.getStr()
      of "delegating":
        result = row("warn", "asking the allocator for a membership" & tail & Held)
      of "waiting_for_wallet":
        result = row("unknown", "waiting for this node's RLN wallet" & tail & Held)
      of "awaiting_funding":
        let payer = (if prov{"payer"}.getStr().len > 0: prov["payer"].getStr() else: payerKnown)
        let need = (if prov{"required"}.getStr().len > 0: prov["required"].getStr() else: FundingNative)
        let bal = prov{"balance"}.getStr()
        result = row("warn", "awaiting funding" & (if bal.len > 0: ": the payer holds " & bal & " native LEZ" else: "") & Held,
                     "Send at least " & need & " native LEZ to " & payer & " on the RLN registry's zone (" &
                     RegistryZone & "). Registration then runs by itself.")
        result["payer"] = %payer
        result["required"] = %need
        if bal.len > 0: result["balance"] = %bal
      of "registering":
        result = row("warn", "registering: usually 1–3 minutes" & tail & Held)
      of "done":
        result = row("warn", "registered: waiting for the registry to show it active" & Held)
      of "refused":
        let why = (if detail.len > 0: detail else: prov{"fallback_reason"}.getStr())
        result = row("down", "provisioning refused" & (if why.len > 0: ": " & why else: "") &
                     "; this node cannot send on " & RlnPreset)
      else: discard
  if result != nil:
    if not result.hasKey("payer") and payerKnown.len > 0: result["payer"] = %payerKnown
    if i.mixMembership != nil and i.mixMembership.kind == JObject:
      let ms = i.mixMembership{"state"}.getStr()
      let shown = (if ms.len > 0: ms else: "unknown")
      result["mix"] = %shown
      result["detail"] = %(result["detail"].getStr() & "; Mix membership " & shown)
    return
  if i.node == "Failed":
    return row("down", "RLN failed to start" & (if i.nodeMessage.len > 0: ": " & i.nodeMessage else: ""))
  if i.node.len == 0 or i.node == "Disabled":
    return row("unknown", "starts when you join a room on " & RlnPreset)
  if i.wallet == nil or i.wallet.kind != JObject:
    return row("unknown", "the RLN wallet has not answered yet")
  let ws = i.wallet{"state"}.getStr()
  if ws == "failed":
    return row("down", "the RLN wallet failed: " & i.wallet{"detail"}.getStr())
  let payer = i.wallet{"payer"}.getStr()
  if ws != "ready" or payer.len == 0:
    return row("unknown", "setting up this node's RLN wallet on the registry's zone")
  let bal = (if i.balance != nil and i.balance.kind == JObject: i.balance{"balance"}.getStr() else: "")
  if bal.len == 0:
    result = row("unknown", "checking what the payer holds")
  elif decLess(bal, FundingNative):
    result = row("warn", "awaiting funding: the payer holds " & bal & " native LEZ" & Held,
                 "Send at least " & FundingNative & " native LEZ to " & payer & " on the RLN registry's zone (" &
                 RegistryZone & "). Registration then runs by itself.")
  else:
    result = row("warn", "funded (" & bal & " native LEZ): registration is under way" & Held)
  result["payer"] = %payer
  if bal.len > 0: result["balance"] = %bal
