## Pure LEZ wire encodings — the parts of talking to lez_core that are just bytes, so
## they unit-test without the module loaded. Ported from the working demo (Zone.h's
## amountLe16Hex). Design: docs/design/lez-adapter.md.

import std/[strutils, json]

proc decToLe16*(dec: string): array[16, byte] =
  ## A non-negative decimal amount → 16 little-endian bytes (the zone takes every
  ## amount as a u128 in this form). Repeated /256 by hand,
  ## so it needs no bignum dep and handles the full u128 range.
  var digits = dec.strip()
  if digits.len == 0: digits = "0"
  for c in digits:
    if c notin {'0'..'9'}: raise newException(ValueError, "non-decimal amount: " & dec)
  var i = 0
  while digits.len > 0 and digits != "0" and i < 16:
    # divide the decimal string by 256, remainder is the next LE byte
    var rem = 0
    var q = ""
    for c in digits:
      let cur = rem * 10 + (ord(c) - ord('0'))
      q.add chr(ord('0') + (cur div 256))
      rem = cur mod 256
    result[i] = byte(rem)
    # strip leading zeros of the quotient
    var k = 0
    while k < q.len - 1 and q[k] == '0': inc k
    digits = q[k .. ^1]
    inc i
  if digits.len > 0 and digits != "0":
    raise newException(ValueError, "amount exceeds u128: " & dec)

proc toHex(b: openArray[byte]): string =
  const d = "0123456789abcdef"
  for x in b: (result.add d[int(x shr 4)]; result.add d[int(x and 0x0F)])

proc amountLe16Hex*(raw: string): string =
  ## The 16-byte little-endian hex the zone takes for every amount (Zone.h).
  toHex(decToLe16(raw))

proc u128Le16Hex*(v: uint64): string =
  ## A u64 as the same 16-byte LE hex — for a PoW solution counter.
  var b: array[16, byte]
  var x = v
  for i in 0 ..< 8: (b[i] = byte(x and 0xFF); x = x shr 8)
  toHex(b)

proc fromHex(s: string): seq[byte] =
  var h = s
  if h.len >= 2 and h[0] == '0' and (h[1] == 'x' or h[1] == 'X'): h = h[2 .. ^1]
  for i in 0 ..< h.len div 2: result.add byte(parseHexInt(h[2*i .. 2*i+1]))

proc keyNodeJson*(npk, vpk: string): string =
  ## The `to_keys_json` a shielded/private transfer takes — exactly get_private_account_keys'
  ## output shape (lez_core v0.3.0): {nullifier_public_key, viewing_public_key}.
  $(%*{"nullifier_public_key": npk, "viewing_public_key": vpk})

proc parseKeyNode*(json: string): tuple[npk, vpk: string] =
  ## Read npk/vpk out of get_private_account_keys' JSON (or "" on a malformed read —
  ## the adapter turns an empty key node into a raise, never a silent bad address).
  try:
    let j = parseJson(json)
    (npk: j{"nullifier_public_key"}.getStr(""), vpk: j{"viewing_public_key"}.getStr(""))
  except CatchableError:
    (npk: "", vpk: "")

proc isV03WalletConfig*(configJson: string): bool =
  ## A wallet config lez_core 0.5 (LEZ v0.3) wrote: a `sequencers` list. lez_core 0.8.0
  ## (LEZ v0.4.1) reads one `sequencer` and cannot open that wallet (exo-7a3.11).
  try:
    let c = parseJson(configJson)
    c.kind == JObject and c.hasKey("sequencers") and not c.hasKey("sequencer")
  except CatchableError: false

proc pointWalletConfig*(configJson, sequencer: string): tuple[changed: bool, json: string] =
  ## lez_core writes its own default wallet config, pointed at the public testnet. An
  ## instance whose wallet is on another zone (MUSTER_LEZ_WALLET_RPC / the lez-wallet-rpc
  ## setting: a local zone) points that config at it, keeping everything else. LEZ v0.4.1's
  ## config names one `sequencer: {sequencer_addr}`. `changed` is false when it already
  ## names that zone (a trailing slash apart), when no zone is named, or when the config
  ## cannot be read: then it is left as lez_core wrote it.
  result = (false, configJson)
  if sequencer.len == 0: return
  var c: JsonNode
  try: c = parseJson(configJson)
  except CatchableError: return
  if c.kind != JObject: return
  let want = sequencer.strip(chars = {'/'}, leading = false)
  let cur = c{"sequencer"}
  if cur != nil and cur.kind == JObject and
     cur{"sequencer_addr"}.getStr().strip(chars = {'/'}, leading = false) == want:
    return
  var conn = (if cur != nil and cur.kind == JObject: cur.copy() else: newJObject())
  conn["sequencer_addr"] = %sequencer
  c["sequencer"] = conn
  if c.hasKey("sequencers"): c.delete("sequencers")
  result = (true, $c)

const LezDefaultWalletConfig* = """{"sequencer":{"sequencer_addr":"https://testnet.lez.logos.co/"},"seq_poll_timeout":"12s","seq_tx_poll_max_blocks":5,"seq_poll_max_retries":5,"seq_block_poll_max_amount":100,"gas_limit":10000000,"public_gas_margin_percent":25,"fee_headroom_blocks":5}"""
  ## The wallet config lez_core 0.8.0 (LEZ v0.4.1) writes when none exists: WalletConfig's
  ## Default (lez/wallet/src/config.rs @ v0.4.1; gas_limit = MAX_GAS_EXEC = 2 × 5_000_000).

proc newWalletConfig*(sequencer: string): string =
  ## The config a NEW wallet starts from on `sequencer`'s zone, written before lez_core
  ## first reads it: lez_core opens a wallet once and has no close, so a config edited
  ## after create_new never reaches the wallet in memory. "" when no zone is named or it
  ## is the default zone: then lez_core writes its own default.
  let (changed, json) = pointWalletConfig(LezDefaultWalletConfig, sequencer)
  if changed: json else: ""

proc lezInitialKeyHex*(answer: string): string =
  ## lez_core 0.8.0's get_public_account_initial_key answer (the 32-byte key commitment, hex)
  ## as LEZ v0.4.1's 33-byte initial key: KeyType::Schnorr (0) first, the only key type at
  ## v0.4.1 (exo-7a3.11). An answer already 33 bytes long is kept; anything else is "".
  let h = answer.strip().toLowerAscii()
  if not h.allCharsInSet(HexDigits): return ""
  if h.len == 66: return h
  if h.len == 64: return "00" & h
  ""
