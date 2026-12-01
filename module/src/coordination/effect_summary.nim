## What an intent's effect does, in plain words (exo-59c) — ONE reading of the effect
## JSON, which the card and the room history both use, so they cannot tell two stories.
##
## It reads the shapes the drivers propose: a Safe transaction (a payment, a contract
## call, a DELEGATECALL), a room statement, a policy grant, a module action, a Bitcoin
## spend, a LEZ call and a LEZ multisig proposal. A LEZ transfer is recognized from the
## instruction's shape (the token program's Transfer: variant 0, a u128 amount, two
## accounts) — the same inference the card always drew, now in one place. Anything else
## is named for what it is, never dressed up as a payment.

import std/[json, strutils, sequtils]
import stint
import ../bitcoin/[bech32, network, tx]
import ../lez/msig as msigbytes   # a lez-msig proposal, decoded from the bytes approvals sign (exo-0d3)

type
  EffectSummary* = object
    kind*: string   ## payment | contract-call | delegatecall | statement | policy | action |
                    ## btc-spend | lez-transfer | lez-call | lez-proposal | split | unknown
    amount*: string ## the decimal amount it moves, in `unit`; "" when it names none
    unit*: string   ## wei | sat | token units | ""
    to*: string     ## the payee or target, in full; "" when none
    text*: string   ## one plain line: what the room is asked to do
    args*: seq[string] ## a module action's arguments, each as its JSON text, in order (exo-3b3.18)

proc short(s: string): string =
  if s.len > 12: s[0 ..< 6] & "…" & s[^4 .. ^1] else: s

proc inDecimals*(raw: string, decimals: int): string =
  ## Base units as a decimal in the asset's own decimals, by string (never a float):
  ## "600000000000000000", 18 -> "0.6"; "100", 9 -> "0.0000001".
  var r = raw.strip()
  if r.len == 0 or not r.allCharsInSet({'0' .. '9'}): return raw
  while r.len <= decimals: r = "0" & r
  var whole = r[0 ..< r.len - decimals]
  var frac = r[r.len - decimals .. ^1]
  while frac.len > 0 and frac[^1] == '0': frac.setLen(frac.len - 1)
  while whole.len > 1 and whole[0] == '0': whole = whole[1 .. ^1]
  if frac.len > 0: whole & "." & frac else: whole

proc numText(n: JsonNode): string =
  ## A JSON number or numeric string, as decimal text.
  if n.isNil: return "0"
  case n.kind
  of JString: n.getStr()
  of JInt: $n.getBiggestInt()
  else: $n

proc u128Words(words: JsonNode, first: int): string =
  ## A little-endian u128 from four u32 instruction words starting at `first`.
  var a = 0.u256
  for i in countdown(first + 3, first):
    a = (a shl 32) + words[i].getBiggestInt().uint64.u256
  $a

proc isTokenTransfer(ins, accts: JsonNode): bool =
  not ins.isNil and ins.kind == JArray and ins.len == 5 and ins[0].getBiggestInt() == 0 and
    not accts.isNil and accts.kind == JArray and accts.len == 2

proc nativeTransferV03(shards: JsonNode, data: string): tuple[ok: bool, amount, to: string] =
  ## A LEZ v0.3 native transfer (exo-eb6.4.4): two rows on the native token program's shard
  ## (program account 0) and borsh Transfer { amount: u128 } — variant 0, then 16 bytes LE.
  const zero = "0000000000000000000000000000000000000000000000000000000000000000"
  var h = data.strip().toLowerAscii()
  if h.startsWith("0x"): h = h[2 .. ^1]
  if shards.isNil or shards.kind != JArray or shards.len != 2 or h.len != 34 or h[0 .. 1] != "00": return
  for x in shards.getElems():
    if x{"program"}.getStr().toLowerAscii() != zero: return
  var a = 0.u256
  for i in countdown(15, 0):
    try: a = (a shl 8) + parseHexInt(h[2 + 2*i .. 3 + 2*i]).uint64.u256
    except ValueError: return
  (true, $a, shards[1]{"account"}.getStr())

proc argList(args: JsonNode): (seq[string], bool) =
  ## A module action's arguments, each as its JSON text, and whether they decoded: an array,
  ## or an array carried as its JSON text (the propose path's shape). Anything else is shown
  ## as it is, never dropped.
  if args.isNil: return (@[], true)
  var a = args
  if args.kind == JString:
    try: a = parseJson(args.getStr())
    except CatchableError: return (@[args.getStr()], false)
  if a.kind == JArray:
    var xs: seq[string]
    for x in a: xs.add $x
    return (xs, true)
  (@[$args], false)

proc btcSummary(j: JsonNode): EffectSummary =
  ## The payment is every output that does not pay back to the account being spent
  ## from (the inputs' scriptPubKey); the rest is change.
  result = EffectSummary(kind: "btc-spend", unit: "sat")
  var accountSpk = ""
  if j.hasKey("inputs") and j["inputs"].len > 0:
    accountSpk = j["inputs"][0]{"scriptPubKey"}.getStr().toLowerAscii()
  var total: uint64
  var payees: seq[string]
  for o in j{"outputs"}.getElems():
    let a = o{"address"}.getStr()
    var spk = ""
    try: spk = toHex(scriptPubKeyOfAddress(hrpOfAddress(a), a)).toLowerAscii()
    except CatchableError: discard
    if spk.len > 0 and spk == accountSpk: continue          # change back to the account
    total += uint64(o{"value"}.getBiggestInt())
    payees.add a
  let fee = (if j.hasKey("fee"): "  ·  fee " & numText(j["fee"]) & " sat" else: "")
  if payees.len == 0:
    result.text = "a Bitcoin spend back to the account" & fee
    return
  result.amount = $total
  result.to = payees[0]
  result.text = "a Bitcoin payment: " & $total & " sat → " & short(payees[0]) &
                (if payees.len > 1: " and " & $(payees.len - 1) & " more" else: "") & fee

proc effectSummary*(effectJson: string, label: proc (who: string): string = nil,
                    token: proc (asset: string): tuple[symbol: string, decimals: int] = nil): EffectSummary =
  ## `label` names a person the effect carries (a split's creditor) the way the card
  ## does — "you", an alias (exo-221); without one, a short id. `token` says what an ERC-20
  ## asset calls itself and its decimals (display only, exo-5ab); without it, base units.
  if effectJson.len == 0: return EffectSummary(kind: "unknown", text: "a proposal")
  var j: JsonNode
  try: j = parseJson(effectJson)
  except CatchableError: return EffectSummary(kind: "unknown", text: "a proposal")
  if j.kind != JObject: return EffectSummary(kind: "unknown", text: "a proposal")
  let kind = j{"effect"}.getStr()
  case kind
  of "statement":
    return EffectSummary(kind: "statement", text: "a statement: “" & j{"text"}.getStr() & "”")
  of "add-driver":
    return EffectSummary(kind: "policy", text: "a new policy: " & j{"kind"}.getStr("?"))
  of "lez-multisig-config":
    # a multisig's members or threshold (exo-267.6)
    let idx = numText(j{"index"})
    let who = j{"member"}.getStr()
    let named = (if label != nil: label(who) else: short(who))
    return EffectSummary(kind: "lez-config", to: who, text: "on-chain proposal #" & idx & ": " &
      (case j{"change"}.getStr()
       of "add": "add " & named & " to the multisig"
       of "remove": "remove " & named & " from the multisig"
       of "threshold": "change the multisig's threshold to " & numText(j{"threshold"})
       else: "change the multisig"))
  of "charter":
    let name = j{"body"}{"name"}.getStr("?")
    return EffectSummary(kind: "charter", text: (if j{"prev"}.getStr().len == 0: "found the charter: “"
                                                else: "amend the charter: “") & name & "”")
  of "invoke":
    # the exact call the room endorses, every argument shown (exo-3b3.18, audit P4-06): the
    # arguments are in the signed bytes, so the card names them too
    let call = j{"module"}.getStr() & "." & j{"method"}.getStr()
    let (args, decoded) = argList(j{"args"})
    return EffectSummary(kind: "action", to: call, args: args,
                         text: "an action: " & call &
                               (if decoded: "(" & args.join(", ") & ")"
                                else: " with arguments that do not decode: " & args.join(", ")))
  of "lez-msig-spend":
    # a spend under a lez-msig's spending limit (exo-0d3.12): read from its exact bytes
    var sp: msigbytes.MsigSpend
    try: sp = msigbytes.decodeSpend(hexToBytes(j{"spend"}.getStr()))
    except CatchableError: return EffectSummary(kind: "unknown", text: "a LEZ multisig spend that does not decode")
    let to = msigbytes.hexOf(sp.to)
    return EffectSummary(kind: "payment", amount: inDecimals($sp.amount, 9), unit: "LEZ", to: to,
      text: "a LEZ multisig spend under limit " & $sp.limit & ", no quorum: " & inDecimals($sp.amount, 9) &
            " LEZ → " & short(to) & "  ·  #" & $sp.nonce)
  of "lez-msig":
    # a lez-msig proposal (exo-0d3): read from its exact bytes, the ones every approval signs
    # (RFP U.6), never from a description someone attached
    var p: msigbytes.MsigProposal
    try: p = msigbytes.decodeProposal(hexToBytes(j{"proposal"}.getStr()))
    except CatchableError: return EffectSummary(kind: "unknown", text: "a LEZ multisig proposal that does not decode")
    let tail = "  ·  proposal #" & $p.nonce
    case p.action.kind
    of msigbytes.akTransfer:
      let to = msigbytes.hexOf(p.action.to)
      # a private payee (LEZ v0.4, exo-ea3): the effect carries its recipient; the driver checks it
      # derives `to` before anyone may approve
      let priv = j{"payee"}.getStr().len > 0
      return EffectSummary(kind: "payment", amount: inDecimals($p.action.amount, 9), unit: "LEZ", to: to,
        text: "a LEZ multisig payment: " & inDecimals($p.action.amount, 9) & " LEZ → " &
              (if priv: "a private payee " & short(to) & " (sealed to it; it claims it, paying the private fee)"
               else: short(to)) & tail)
    of msigbytes.akCall:
      let prog = msigbytes.hexOf(p.action.program)
      return EffectSummary(kind: "contract-call", to: prog,
        text: "a LEZ multisig call: program " & short(prog) & ", " & $p.action.rows.len & " accounts, a " &
              $p.action.data.len & "-byte instruction" & tail)
    of msigbytes.akConfig:
      var parts: seq[string]
      for c in p.action.changes:
        let cj = msigbytes.changeJson(c)
        parts.add cj{"change"}.getStr()
      return EffectSummary(kind: "policy", text: "a LEZ multisig configuration change: " & parts.join(", ") & tail)
    of msigbytes.akCancel:
      return EffectSummary(kind: "policy", text: "cancel LEZ multisig proposals at nonce " &
        p.action.nonces.mapIt($it).join(", ") & tail)
    of msigbytes.akRotate:
      # D19 (exo-3dc): the changes, then the vault moves to a successor under a new group secret
      var leaving, parts: seq[string]
      for c in p.action.changes:
        if c.kind == msigbytes.ccRemoveMember: leaving.add short(msigbytes.hexOf(c.removed))
        else: parts.add msigbytes.changeJson(c){"change"}.getStr()
      return EffectSummary(kind: "policy", text: "rotate the LEZ multisig" &
        (if leaving.len > 0: ": " & leaving.join(", ") & " leaves" else: "") &
        (if parts.len > 0: "; also " & parts.join(", ") else: "") &
        "; its queue is cancelled, and the vault moves to a new account " & short(msigbytes.hexOf(p.action.successor)) &
        " under a new group secret" & tail)
  of "btc-spend":
    return btcSummary(j)
  of "monero-multisig-spend":
    # a spend from the room's Monero multisig (ADR-020): what leaves, to whom, the fee cap
    var total = 0'u64
    var payees: seq[string]
    for r in j{"recipients"}.getElems():
      let (payee, amt) =
        if r.kind == JArray and r.len >= 2: (r[0].getStr(), r[1].getStr())
        else: (r{"address"}.getStr(), r{"amount"}.getStr())
      payees.add payee
      try: total += parseBiggestUInt(amt).uint64
      except ValueError: discard
    let memo = j{"memo"}.getStr()
    let cap = j{"feeCap"}.getStr()
    return EffectSummary(kind: "payment", amount: $total, unit: "atomic",
      to: (if payees.len > 0: payees[0] else: ""),
      text: "a Monero multisig payment" & (if memo.len > 0: " — " & memo else: "") & ": " &
            inDecimals($total, 12) & " XMR → " & (if payees.len > 0: short(payees[0]) else: "nobody") &
            (if payees.len > 1: " and " & $(payees.len - 1) & " more" else: "") &
            (if cap.len > 0: "  ·  fee at most " & inDecimals(cap, 12) & " XMR" else: ""))
  of "settle-up":
    # several splits netted (exo-3c6): how many payments settle how many shares, and from
    # how many splits — never dressed up as one payment
    let n = j{"transfers"}.getElems().len
    let m = j{"covers"}.getElems().len
    var splits: seq[string]
    for c in j{"covers"}.getElems():
      if c{"intent"}.getStr() notin splits: splits.add c{"intent"}.getStr()
    let memo = j{"memo"}.getStr()
    return EffectSummary(kind: "settle-up", unit: j{"asset"}.getStr(),
      text: "a settle-up" & (if memo.len > 0: " — " & memo else: "") & ": " &
            (if n == 0: "no payment settles " elif n == 1: "1 payment settles " else: $n & " payments settle ") &
            $m & (if m == 1: " share from " else: " shares from ") & $splits.len &
            (if splits.len == 1: " split" else: " splits"))
  of "split":
    # who owes the creditor what (exo-a90.3) — never dressed up as one payment
    let n = j{"shares"}.getElems().len
    let asset = j{"asset"}.getStr()
    let unit = (if asset == "ETH": "wei" elif asset == "BTC": "sat" elif asset == "XMR": "atomic" else: asset)
    let total = numText(j{"total"})
    let memo = j{"memo"}.getStr()
    # the words read in the asset's own decimals (ETH 18, LEZ 9, BTC 8); .amount/.unit stay raw
    let tokenAddr = (if asset.startsWith("erc20:"): asset[6 .. ^1] else: "")
    let t = (if tokenAddr.len > 0 and token != nil: token(asset) else: ("", -1))
    let shown =
      if tokenAddr.len == 0:
        inDecimals(total, (if asset == "LEZ": 9 elif asset == "BTC": 8 elif asset == "XMR": 12 else: 18)) & " " & asset
      elif t[1] >= 0: inDecimals(total, t[1]) & " " & (if t[0].len > 0: t[0] else: "units")
      else: total & " base units of token " & short(tokenAddr)
    # a bill in fiat (exo-3a4): the bill in its currency, then what it comes to in the asset
    let q = j{"quote"}
    let billed =
      if q != nil and q.kind == JObject and q{"currency"}.getStr().len > 0:
        var fd = 2
        try: fd = parseInt(q{"fiatDecimals"}.getStr("2"))
        except ValueError: discard
        var r = q{"fiatTotal"}.getStr()
        while r.len <= fd: r = "0" & r
        let fiat = (if fd == 0: r else: r[0 ..< r.len - fd] & "." & r[r.len - fd .. ^1])
        fiat & " " & q{"currency"}.getStr() & " (" & shown & ")"
      else: shown
    let creditor = j{"creditor"}.getStr()
    return EffectSummary(kind: "split", amount: total, unit: unit, to: j{"payTo"}.getStr(),
      text: "a split" & (if memo.len > 0: " — " & memo else: "") & ": " & billed & ", " &
            $n & (if n == 1: " person owes " else: " people owe ") &
            (if label != nil: label(creditor) else: short(creditor)))
  else: discard
  if j{"lez"}.getStr() == "v0.3":                              # the LEZ v0.3 line (exo-eb6.4.4)
    if j.hasKey("index") and j.hasKey("target"):               # a multisig proposal (v2)
      let idx = numText(j["index"])
      let t = nativeTransferV03(j{"shards"}, j{"data"}.getStr())
      if t.ok:
        return EffectSummary(kind: "lez-proposal", amount: t.amount, unit: "LEZ base units", to: t.to,
          text: "on-chain proposal #" & idx & ": transfer " & inDecimals(t.amount, 9) & " LEZ from the vault to " & short(t.to))
      return EffectSummary(kind: "lez-proposal", to: j["target"].getStr(),
        text: "on-chain proposal #" & idx & ": call " & short(j["target"].getStr()))
    if j.hasKey("programAccount"):                              # a FROST group's call (lez-call v2)
      let t = nativeTransferV03(j{"shards"}, j{"instruction"}.getStr())
      if t.ok:
        return EffectSummary(kind: "lez-transfer", amount: t.amount, unit: "LEZ base units", to: t.to,
                             text: "a LEZ transfer: " & inDecimals(t.amount, 9) & " LEZ → " & short(t.to))
      return EffectSummary(kind: "lez-call", to: j["programAccount"].getStr(),
                           text: "a LEZ call to " & short(j["programAccount"].getStr()))
  if j.hasKey("program") and j.hasKey("instruction"):         # a LEZ call
    if isTokenTransfer(j["instruction"], j{"accounts"}):
      let amt = u128Words(j["instruction"], 1)
      let to = j["accounts"][1].getStr()
      return EffectSummary(kind: "lez-transfer", amount: amt, unit: "token units", to: to,
                           text: "a LEZ transfer: " & amt & " token units → " & short(to))
    return EffectSummary(kind: "lez-call", to: j["program"].getStr(),
                         text: "a LEZ call to " & short(j["program"].getStr()))
  if j.hasKey("index") and j.hasKey("target"):                 # a LEZ multisig proposal
    let idx = numText(j["index"])
    let ins = j{"instruction"}
    let accts = j{"accounts"}
    if isTokenTransfer(ins, accts):
      let amt = u128Words(ins, 1)
      let to = accts[1].getStr()
      return EffectSummary(kind: "lez-proposal", amount: amt, unit: "token units", to: to,
        text: "on-chain proposal #" & idx & ": transfer " & amt & " token units from the vault to " & short(to))
    if not ins.isNil and ins.kind == JArray and ins.len == 1 and ins[0].getBiggestInt() == 3 and
       not accts.isNil and accts.len == 2:
      return EffectSummary(kind: "lez-proposal",
        text: "on-chain proposal #" & idx & ": set up the vault to hold token " & short(accts[0].getStr()))
    return EffectSummary(kind: "lez-proposal", to: j["target"].getStr(),
      text: "on-chain proposal #" & idx & ": call " & short(j["target"].getStr()))
  if j.hasKey("to"):                                           # a Safe transaction
    let to = j["to"].getStr()
    let value = numText(j{"value"})
    let data = j{"data"}.getStr()
    let hasData = data.len > 0 and data != "0x"
    if j{"operation"}.getBiggestInt(0) == 1:
      return EffectSummary(kind: "delegatecall", to: to,
        text: "a DELEGATECALL to " & short(to) & " — it runs that code as the Safe itself")
    if hasData:
      return EffectSummary(kind: "contract-call", to: to,
        amount: (if value != "0": value else: ""), unit: (if value != "0": "wei" else: ""),
        text: "a contract call to " & short(to) & (if value != "0": ", sending " & inDecimals(value, 18) & " ETH" else: ""))
    # the words read in ETH; .amount/.unit stay the exact wei (the card's details show them)
    return EffectSummary(kind: "payment", amount: value, unit: "wei", to: to,
                         text: "a payment: " & inDecimals(value, 18) & " ETH → " & short(to))
  EffectSummary(kind: "unknown", text: "a proposal" & (if kind.len > 0: " (" & kind & ")" else: ""))

proc settlePurpose*(effectJson, account: string): string =
  ## What the person approving a settle transaction in the platform's signer reads as its
  ## purpose (exo-d4d.5, exo-132): the effect's memo when it has one, else what it moves, and
  ## the account it moves from (a CAIP-10 `account`, its address shortened).
  var memo = ""
  try: memo = parseJson(effectJson){"memo"}.getStr("")
  except CatchableError: discard
  var what = "'" & memo & "'"
  if memo.len == 0:
    what = effectSummary(effectJson).text
    let parts = account.split(':')
    if parts.len >= 3 and parts[^1].startsWith("0x"): what.add ", from the Safe " & short(parts[^1])
  "Settle " & what & ", agreed in a Muster room"
