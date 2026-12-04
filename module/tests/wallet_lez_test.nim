## The LEZ ChainAdapter over a deterministic fake LezCore (P-L1/P-L2). Exercises the
## LEZ's real shape — public + shielded accounts, receive-by-scan, delayed finality,
## and the three failure conventions each translated into a WalletError raise — without
## any infra. The real lp_* LezCore (P-L3) slots behind the same seam. Link flags: the
## adapter imports the Keystore seam, so the crypto closure (secp + stint + libsodium)
## is on the path — the SECP..SODIUM set in module/tests/README.md.

import std/[strutils, json]
import ../src/wallet/types
import ../src/wallet/adapter
import ../src/wallet/lez_core
import ../src/intents/disclosure   # action-manifest rows
import ../src/wallet/lez_adapter
import ../src/crypto/keystore   # for the Keystore type only
# The LEZ wallet signs internally (lez_core holds the key), so the adapter never
# touches muster's keystore — the seam still takes one, so pass a nil placeholder.
let ks: Keystore = nil

# ── 1. describe: not EVM — two forms, delayed finality ─────────────────────────
block:
  let a = newLezAdapter(newFakeLezCore())
  let d = a.describe()
  doAssert d.chain == "lez:testnet"
  doAssert afPublic in d.accountForms and afShielded in d.accountForms
  doAssert d.finality == finDelayed, "a shielded transfer proves — settlement is delayed"
  doAssert d.nativeAsset.symbol == "LEZ"
  echo "1. describe — public + shielded forms, delayed finality OK"

# ── 2. accounts are created once + cached (the wallet persists them) ────────────
block:
  let a = newLezAdapter(newFakeLezCore())
  let accs = a.accounts(ks)
  doAssert accs.len == 2
  doAssert accs[0].form == afPublic and accs[1].form == afShielded
  doAssert a.accounts(ks)[0].id == accs[0].id, "cached — not re-minted per call"
  echo "2. accounts — one public + one shielded, cached OK"

# ── 3. fund + a PUBLIC transfer settles at once ────────────────────────────────
block:
  let core = newFakeLezCore()
  let a = newLezAdapter(core)
  let accs = a.accounts(ks)
  let pub = accs[0]
  core.fund(pub.id, "1000000000")   # genesis funds it (LEZ v0.3 has no faucet)
  doAssert a.balance(pub, a.assets()[0]).raw == "1000000000", "genesis funded the public account"

  # a second public account to receive
  let other = core.createAccount(lakPublic)
  let tx = a.submit(a.prepareTransfer(pub, other.id, amount(a.assets()[0], "250000000")), ks)
  doAssert a.balance(pub, a.assets()[0]).raw == "750000000", "sender debited"
  doAssert core.getBalanceRaw(other.id, true) == "250000000", "recipient credited"
  doAssert a.finality(tx).status == fsFinal, "a public transfer is final immediately"
  echo "3. public transfer — funded, debited, credited, final OK"

# ── 4. a SHIELDED transfer: receive-by-scan + DELAYED finality ─────────────────
block:
  let core = newFakeLezCore()
  let a = newLezAdapter(core)
  let pub = a.accounts(ks)[0]
  core.fund(pub.id, "1000000000")   # genesis funds it (LEZ v0.3 has no faucet)

  # the recipient publishes a key node (npk/vpk); the sender addresses THAT, not an id.
  let recipient = core.createAccount(lakPrivate)
  let dest = "priv:" & recipient.npk & ":" & recipient.vpk
  let amt = amount(a.assets()[0], "100000000")
  # LEZ v0.4 (exo-7a3.11): every rail pays a fee, priced by the wallet's dry run. A
  # privacy-preserving transaction pays it from inside the proof, out of a reserve; a
  # public one declares a max_fee. The surplus is refunded either way.
  let sf = a.estimateFee(pub, dest, amt)
  doAssert sf.fee.raw == "2968" and "inside the proof" in sf.note and "134400000" in sf.note and
           "refunded" in sf.note, sf.note
  let pf = a.estimateFee(pub, core.createAccount(lakPublic).id, amt)
  doAssert pf.fee.raw == "2968" and "at most" in pf.note and "proof" notin pf.note, pf.note
  # a transfer the wallet cannot price raises, never a zero fee
  core.quote = LezFeeQuote(ok: false, error: "it would revert: insufficient funds")
  doAssertRaises(WalletError): discard a.estimateFee(pub, dest, amt)
  doAssertRaises(WalletError): discard a.prepareTransfer(pub, dest, amt)
  core.quote = LezFeeQuote()

  let tx = a.submit(a.prepareTransfer(pub, dest, amt), ks)
  doAssert a.balance(pub, a.assets()[0]).raw == "900000000", "sender debited immediately"

  # DELAYED: the note isn't final on the first poll — it's still settling/being scanned.
  doAssert a.finality(tx).status == fsPending, "read right after is stale — still settling"
  doAssert a.finality(tx).status == fsFinal, "the next poll, after the scan, is final"

  # RECEIVE-BY-SCAN: the credited note lands at an account the recipient didn't name;
  # syncPrivate discovers it. (The original published account is NOT the credited one.)
  let discovered = a.syncPrivate()
  var credited = ""
  for acc in discovered:
    if core.getBalanceRaw(acc.id, false) == "100000000": credited = acc.id
  doAssert credited.len > 0 and credited != recipient.id,
           "the note is discovered at a fresh account, not the published id"
  echo "4. shielded transfer — proof cost, delayed finality, receive-by-scan OK"

# ── 5. every failure convention becomes a raise (never a false zero/receipt) ───
block:
  let core = newFakeLezCore()
  let a = newLezAdapter(core)
  let pub = a.accounts(ks)[0]
  core.fund(pub.id, "1000000000")   # genesis funds it (LEZ v0.3 has no faucet)

  # unanswerable balance read ("" sentinel) → raise, not a zero
  var raised = false
  try: discard a.balance(Account(chain: "lez:testnet", form: afPublic, id: "nope"), a.assets()[0])
  except WalletError: raised = true
  doAssert raised, "an unknown account's balance raises, never reads as 0"

  # a success:false envelope → raise, never a false receipt (labbook §4)
  core.failNextTransfer = true
  raised = false
  let other = core.createAccount(lakPublic)
  try: discard a.submit(a.prepareTransfer(pub, other.id, amount(a.assets()[0], "1")), ks)
  except WalletError: raised = true
  doAssert raised, "a success:false transfer raises"

  # the envelope parser: empty + unparseable + explicit false all fail
  doAssert not parseEnvelope("").success
  doAssert not parseEnvelope("not json").success
  doAssert not parseEnvelope("""{"success":false,"error":"x"}""").success
  doAssert parseEnvelope("""{"success":true,"tx_hash":"0xabc"}""").success
  # lez_core 0.8.0's dry run prices a transfer (exo-7a3.11): fee at the head, what it holds
  let pub04 = parseFeeQuote("""{"success":false,"tx_hash":"","is_dry_run":true,"dry_run":{"fee_at_head":"3104","reserve_at_head":"0","revert_reason":null},"fee":{"kind":"public","max_fee":"150000000","gas_limit":"120000","tip":"0","payer":"x"},"error":""}""")
  doAssert pub04.ok and pub04.fee == "3104" and pub04.held == "150000000", $pub04
  let prv04 = parseFeeQuote("""{"success":false,"tx_hash":"","is_dry_run":true,"dry_run":{"fee_at_head":"9000","reserve_at_head":"45000","revert_reason":null},"fee":{"kind":"private","reserve":"45000","tip":"0","payer":"x","refund_to":null},"error":""}""")
  doAssert prv04.ok and prv04.fee == "9000" and prv04.held == "45000", $prv04
  doAssert not parseFeeQuote("""{"is_dry_run":true,"dry_run":{"fee_at_head":"1","revert_reason":"no funds"},"error":""}""").ok
  doAssert not parseFeeQuote("""{"success":false,"is_dry_run":false,"dry_run":null,"error":"transfer_public: wallet FFI error 4"}""").ok
  doAssert not parseFeeQuote("""{"success":true,"tx_hash":"0xabc","is_dry_run":false,"dry_run":null,"error":""}""").ok, "a real send is no quote"
  doAssert not parseFeeQuote("").ok and not parseFeeQuote("nope").ok

  # insufficient funds → raise
  raised = false
  try: discard a.submit(a.prepareTransfer(pub, other.id, amount(a.assets()[0], "999999999999")), ks)
  except WalletError: raised = true
  doAssert raised, "overspend raises"
  echo "5. failure conventions — empty / success:false / overspend all raise OK"

# ── 6. the four rails + their disclosure (the education square) ────────────────
block:
  # the disclosure model, verbatim from the demo's rails: the amount is public unless
  # BOTH ends are shielded; the payer is named iff the source is public; the payee iff
  # the destination is public.
  doAssert disclosureOf(tfPublic)   == Disclosure(amount: true,  payer: true,  payee: true)
  doAssert disclosureOf(tfShield)   == Disclosure(amount: true,  payer: true,  payee: false)
  doAssert disclosureOf(tfDeshield) == Disclosure(amount: true,  payer: false, payee: true)
  doAssert disclosureOf(tfPrivate)  == Disclosure(amount: false, payer: false, payee: false)

  let core = newFakeLezCore()
  let a = newLezAdapter(core)
  let accs = a.accounts(ks)
  let pub = accs[0]; let shielded = accs[1]

  # prepareTransfer picks the rail from (source form, destination kind) and carries
  # the disclosure so a review can show the honesty before committing.
  let pubTx = a.prepareTransfer(pub, core.createAccount(lakPublic).id, amount(a.assets()[0], "1"))
  doAssert parseJson(pubTx.payload)["form"].getStr() == "public"
  doAssert parseJson(pubTx.payload)["discloses"]["payee"].getBool() == true

  let recip = core.createAccount(lakPrivate)
  let shieldTx = a.prepareTransfer(pub, "priv:" & recip.npk & ":" & recip.vpk, amount(a.assets()[0], "1"))
  doAssert parseJson(shieldTx.payload)["form"].getStr() == "shield", "public→private is a shield"
  doAssert parseJson(shieldTx.payload)["discloses"]["payee"].getBool() == false, "the payee is hidden"

  # fund the shielded account, then DESHIELD (private→public) and PRIVATE (private→private).
  core.fund(shielded.id, "1000000000")   # genesis funds it (LEZ v0.3 has no faucet)
  let deTx = a.submit(a.prepareTransfer(shielded, core.createAccount(lakPublic).id,
                                        amount(a.assets()[0], "100000000")), ks)
  doAssert a.finality(deTx).status == fsFinal, "deshield lands public — final at once"

  let pTx = a.submit(a.prepareTransfer(shielded, "priv:" & recip.npk & ":" & recip.vpk,
                                       amount(a.assets()[0], "100000000")), ks)
  doAssert a.finality(pTx).status == fsPending, "private→private lands shielded — delayed"
  echo "6. four rails — public / shield / deshield / private + disclosure OK"

# ── 7. receiveAddresses — the shareable half of request→share→send (Mode A) ────
block:
  let a = newLezAdapter(newFakeLezCore())
  let share = a.receiveAddresses(ks)
  doAssert share.len == 2
  var pub, shielded = ""
  for r in share:
    if r.form == "public": pub = r.address
    elif r.form == "shielded": shielded = r.address
  doAssert pub.len > 0 and not pub.startsWith("priv:"), "a public account shares its id"
  doAssert shielded.startsWith("priv:"), "a shielded account shares its key node priv:npk:vpk"
  # and what you share picks the rail: sharing the public id → payee named; sharing the
  # key node → payee hidden. (The receiver chooses their own disclosure.)
  let pubFrm = a.accounts(ks)[0]
  let toPub = parseJson(a.prepareTransfer(pubFrm, pub, amount(a.assets()[0], "1")).payload)
  let toShd = parseJson(a.prepareTransfer(pubFrm, shielded, amount(a.assets()[0], "1")).payload)
  doAssert toPub["discloses"]["payee"].getBool() == true, "paying a shared public id names the payee"
  doAssert toShd["discloses"]["payee"].getBool() == false, "paying a shared key node hides the payee"
  echo "7. receiveAddresses — public id vs shielded key node; the share sets the disclosure OK"

echo "wallet_lez_test: the LEZ adapter honours the zone's shape — all OK"

# ── the LEZ square as action-manifest disclosure rows (exo-002.1) ─────────────
block:
  doAssert disclosureOf(tfPrivate).toDisclosureRows().len == 0
  doAssert disclosureOf(tfPublic).toDisclosureRows().visibleTo(obChainObserver) == @["amount", "payer", "payee"]
  doAssert disclosureOf(tfShield).toDisclosureRows().visibleTo(obChainObserver) == @["amount", "payer"]
  doAssert disclosureOf(tfDeshield).toDisclosureRows().visibleTo(obChainObserver) == @["amount", "payee"]
  # every row a rail declares is outside the boundary; the baseline never lists the chain
  for f in [tfPublic, tfShield, tfDeshield, tfPrivate]:
    let rows = disclosureOf(f).toDisclosureRows()
    doAssert rows.outsideBoundary().len == rows.len
    doAssert baselineDisclosure().visibleTo(obChainObserver).len == 0
  echo "lez: the four rails map onto action-manifest disclosure rows OK"

# ── 8. a relaunch reuses the wallet's accounts (exo-884) ─────────────────────────
# The LEZ wallet persists (lez_core's storage); the adapter over it is new on every
# launch. It must find the accounts it made before — named in the wallet by a label —
# not mint (and, for a public one, register on chain) a fresh pair each start, which
# would move a creditor's payTo and grow the wallet by two accounts per launch.
block:
  let chain = newFakeLezChain()
  let core = newFakeLezCore(chain)
  let first = newLezAdapter(core)
  let accs = first.accounts(ks)
  let payTo = first.receiveAddresses(ks)
  doAssert core.labelled("muster-public") == accs[0].id and core.labelled("muster-shielded") == accs[1].id,
           "the wallet itself names muster's two accounts"
  chain.fund(accs[1].id, "700")
  let relaunched = newLezAdapter(core)          # same wallet, a new process
  let again = relaunched.accounts(ks)
  doAssert again.len == 2 and again[0] == accs[0] and again[1] == accs[1],
           "a relaunch finds the same two accounts: " & $again
  doAssert core.listAccounts().len == 2, "nothing new minted"
  doAssert relaunched.receiveAddresses(ks) == payTo, "the shielded key node — a creditor's payTo — does not move"
  doAssert relaunched.balance(again[1], relaunched.describe().nativeAsset).raw == "700"
  doAssert relaunched.receivedNotes(ks).len == 0, "the account muster made is never read as a received note"
  # a wallet that lost one of them (restored, or labelled elsewhere) gets that one anew
  let partial = newFakeLezCore()
  discard partial.createAccount(lakPublic)                  # an unlabelled stranger
  let fresh = newLezAdapter(partial).accounts(ks)
  doAssert fresh.len == 2 and partial.labelled("muster-public") == fresh[0].id and
           partial.listAccounts().len == 3, "an account muster did not label is not taken for its own"
  echo "8. a relaunch reuses the accounts the wallet labels as muster's; nothing new is minted OK"
