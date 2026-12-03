## The pure LEZ wire encodings (P-L3): amount → 16-byte LE hex and the key-node JSON.
## No infra — `nim r` alone. (The pinata PoW went with the faucet: LEZ v0.3 has none,
## exo-eb6.4.)

import std/[strutils, json]
import ../src/wallet/lez_encoding

# ── amountLe16Hex: 16-byte little-endian, the zone's amount encoding ───────────
block:
  doAssert amountLe16Hex("0") == "00000000000000000000000000000000"
  doAssert amountLe16Hex("1") == "01000000000000000000000000000000", "LE: 1 is the first byte"
  doAssert amountLe16Hex("256") == "00010000000000000000000000000000", "256 = byte[1]"
  doAssert amountLe16Hex("255") == "ff000000000000000000000000000000"
  # 2^64 sits at byte 8
  doAssert amountLe16Hex("18446744073709551616") == "00000000000000000100000000000000"
  doAssertRaises(ValueError): discard amountLe16Hex("nope")
  echo "1. amountLe16Hex — 16-byte little-endian OK"

# ── key node JSON — the to_keys_json shape lez_core v0.3.0 uses ────────────────
block:
  let j = keyNodeJson("aa", "bb")
  doAssert parseJson(j)["nullifier_public_key"].getStr() == "aa"
  doAssert parseJson(j)["viewing_public_key"].getStr() == "bb"
  let kn = parseKeyNode("""{"nullifier_public_key":"cc","viewing_public_key":"dd"}""")
  doAssert kn.npk == "cc" and kn.vpk == "dd"
  doAssert parseKeyNode("garbage").npk == "", "a malformed key node reads empty, not a crash"
  echo "2. key node JSON round-trips OK"

# ── the wallet's sequencer: this instance's LEZ zone, not lez_core's default ───────
block:
  # lez_core 0.8.0 (LEZ v0.4.1) writes its own default config with ONE sequencer, at the
  # public testnet; a wallet on another zone points it there, keeping the rest
  const dflt = """{"sequencer":{"sequencer_addr":"https://testnet.lez.logos.co/","basic_auth":{"username":"u"}},"seq_poll_timeout":"30s"}"""
  let (changed, j) = pointWalletConfig(dflt, "http://127.0.0.1:3040")
  doAssert changed
  let c = parseJson(j)
  doAssert c["sequencer"]["sequencer_addr"].getStr() == "http://127.0.0.1:3040", j
  doAssert c["sequencer"]["basic_auth"]["username"].getStr() == "u", "the connection's other fields are kept"
  doAssert c["seq_poll_timeout"].getStr() == "30s", "the rest of the config is kept"
  doAssert not c.hasKey("sequencers"), "never the v0.3 list"
  # the same zone, a trailing slash apart, is no change: nothing rewritten, nothing reopened
  doAssert not pointWalletConfig(dflt, "https://testnet.lez.logos.co").changed
  doAssert not pointWalletConfig(dflt, "").changed, "no zone named: lez_core's own default stands"
  doAssert not pointWalletConfig("not json", "http://x").changed, "an unreadable config is left alone"
  echo "3. the wallet config points at this instance's zone, and only when it differs OK"

# ── a NEW wallet on another zone: its config is in place before lez_core reads it ──
block:
  # lez_core opens a wallet once and has no close, so a config edited after create_new
  # never reaches the wallet in memory (seen on the local v0.3 zone: the balance read the
  # testnet). A new wallet on another zone gets lez_core's own default, pointed, first.
  doAssert newWalletConfig("") == "", "no zone named: lez_core writes its own default"
  doAssert newWalletConfig("https://testnet.lez.logos.co/") == "", "the default zone: likewise"
  let c = parseJson(newWalletConfig("http://127.0.0.1:3040"))
  doAssert c["sequencer"]["sequencer_addr"].getStr() == "http://127.0.0.1:3040"
  for k in ["seq_poll_timeout", "seq_tx_poll_max_blocks", "seq_poll_max_retries",
            "seq_block_poll_max_amount", "gas_limit", "public_gas_margin_percent", "fee_headroom_blocks"]:
    doAssert c.hasKey(k), "lez_core 0.8.0's default keeps " & k
  doAssert c["gas_limit"].getInt() == 10_000_000
  echo "4. a new wallet on another zone starts from lez_core's default, pointed there OK"

# ── a wallet lez_core 0.5 (LEZ v0.3) made is recognised, so it is set aside, not opened ──
block:
  doAssert isV03WalletConfig("""{"sequencers":[{"sequencer_addr":"https://testnet.lez.logos.co/"}],"gas_limit":2000000}""")
  doAssert not isV03WalletConfig(LezDefaultWalletConfig)
  doAssert not isV03WalletConfig("not json") and not isV03WalletConfig("")
  echo "5. a LEZ v0.3 wallet's config is told apart from a v0.4.1 one OK"

# ── a public account's initial key, as LEZ v0.4.1's CLI takes it ──────────────────────
block:
  # lez_core 0.8.0 answers the 32-byte key commitment; the CLI's --to-initial-key and
  # `wallet account show` take borsh(SigningKeyState): the key type (Schnorr = 0) first
  const c = "d47295ccd794c399520896600f9499809f62fccfb3b69df84b919c22b1bd09c9"
  doAssert lezInitialKeyHex(c) == "00" & c
  doAssert lezInitialKeyHex("00" & c) == "00" & c, "an answer already 33 bytes long is kept"
  doAssert lezInitialKeyHex("") == "" and lezInitialKeyHex("zz") == "" and lezInitialKeyHex("abcd") == ""
  echo "6. the initial key is the commitment with its key type in front OK"

echo "wallet_lez_encoding_test: all OK"
