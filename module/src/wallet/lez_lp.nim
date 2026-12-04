## LpLezCore — the REAL LezCore: calls the `lez_core` module (0.8.0, LEZ v0.4.1,
## logos-blockchain/logos-execution-zone-module) over the `lp_*` C ABI, so the
## LezAdapter sends assets on the live zone. Slots behind the same seam as FakeLezCore;
## nothing else in the wallet changes. Grounded in the working demo
## (demo/muster-ui/src/{Zone.h,ChatBackendAssets.cpp}) and the labbook
## (docs/labbook/lez-core-error-conventions.md). Design: docs/design/lez-adapter.md.
##
## NOTE: this links `lp_*`, which resolves only at plugin link time — it compiles into
## muster_module but does not `nim r` standalone, and its end-to-end behaviour is
## validated against the running zone, not headlessly (like DeliveryTransport).
##
## Nothing here holds the module thread for long: a proving transfer runs in the
## background (lp_invoke_async, the 900s proving budget) and pollTransfer drains its
## result; a scan walks toward the tip in bounded steps (sync, walkSync). Reads use the
## 15s budget.

import std/[json, strutils, os, times]
import logos_sdk/ffi              # lp_* C-ABI (resolves at plugin link time, like delivery)
import ../transport/inbound_queue # foreign-thread-safe result hand-off (as delivery uses)
import ./types
import ./lez_core
import ./lez_encoding
import ../security/private_files   # the wallet folder: 0700, ours (exo-3b3.16)

const
  kReadMs  = cint(15_000)         ## Zone.h: a read that doesn't prove
  kProveMs = cint(LezProveBudgetMs) ## Zone.h: the proving budget (measured 6m41s + headroom)
  kSyncChunk = 250                ## blocks per sync_to_block: ~3.7s on testnet with accounts to
                                  ## try (lez_core stores after every block, ~15ms each), less early on
  kSyncBudgetS = 3.0              ## one scan step's wall budget on the module thread

type
  LpLezCore* = ref object of LezCore
    client: ptr LpClient
    origin: string
    q: InboundQueue          ## a proving transfer's result lands here from lez_core's thread
    inflight: bool           ## single-in-flight: one proving transfer at a time
    lastResult: LezResult    ## the resolved result once drained (module thread)

proc rawCall(c: LpLezCore, meth, argsJson: string, timeoutMs: cint): string =
  ## One lp_invoke → the method's result as a bare string ("" on failure/empty, the
  ## older sentinel convention). A JSON-string result is unwrapped; an object/number is
  ## returned as its JSON text (for the envelope + int methods to parse).
  var res, err: cstring
  let rc = lp_invoke(c.client, meth.cstring, argsJson.cstring, timeoutMs, addr res, addr err)
  defer:
    if res != nil: lp_string_free(res)
    if err != nil: lp_string_free(err)
  if rc != LP_OK or res == nil:
    stderr.writeLine("MUSTER-LEZ " & meth & " FAILED rc=" & $rc &
                     " err=" & (if err != nil: $err else: "<none>"))
    return ""
  let s = $res
  try:
    let j = parseJson(s)
    if j.kind == JString: return j.getStr()
    return s
  except CatchableError:
    return s

proc args(parts: varargs[JsonNode]): string =
  var a = newJArray()
  for p in parts: a.add p
  $a

proc pointConfigAt(cfg, sequencer: string): bool =
  ## Point the wallet config lez_core wrote at this instance's zone; true if it changed.
  if sequencer.len == 0 or not fileExists(cfg): return false
  let (changed, json) = pointWalletConfig(readFile(cfg), sequencer)
  if changed: writeFile(cfg, json)
  changed

var openedPath {.threadvar.}: string
var openedCore {.threadvar.}: LpLezCore
  ## The wallet this process opened. lez_core holds ONE wallet open per module process and
  ## 0.8.0 refuses a second open or create_new ("wallet is already open"; 0.5 re-opened),
  ## so a wallet rebuilt later in the process (the module rebuilds its Wallet when a chain
  ## fails to come up) reuses the core that opened it rather than falling back to the fake.

proc newLpLezCore*(instancePath: string, origin = "muster_module", sequencer = ""): LpLezCore =
  ## Create the lp client for lez_core and open (or create) the wallet under the
  ## host-provided instance path. Per the labbook: DON'T author the wallet config — pass
  ## a config path that does not exist and let the wallet write its own default (pointed
  ## at https://testnet.lez.logos.co). `sequencer` (the wallet's LEZ zone, the
  ## lez-wallet-rpc setting) sets only its sequencer, when it differs (a local zone),
  ## always before lez_core reads it. Raises if lez_core can't be reached.
  ##
  ## lez_core 0.8.0 (LEZ v0.4.1, exo-7a3.11) cannot open a wallet lez_core 0.5 (LEZ v0.3)
  ## made: its config and storage differ, and its accounts were on the v0.3 chain. Such a
  ## wallet is moved aside to lez-v03/, never deleted, and a new one is made.
  # The wallet's keys live in this folder (lez_core writes them with its own modes, and an
  # empty password): only this user may enter it, and a folder someone else made or linked
  # here is refused rather than used, before any client is made (exo-3b3.16, audit P4-03).
  if instancePath.len == 0:
    raise newException(WalletError, "lez_core: no instance folder for the wallet")
  if openedCore != nil:
    if openedPath == instancePath: return openedCore
    raise newException(WalletError, "lez_core: this process already opened the wallet in " &
                       openedPath & "; it holds one wallet at a time")
  try: ensureOwnPrivateDir(instancePath / "lez")
  except PrivateFileError as e:
    raise newException(WalletError, "lez_core wallet folder: " & e.msg)
  let client = lp_client_create("lez_core", origin.cstring, nil, nil)
  if client == nil:
    raise newException(WalletError, "lez_core: lp_client_create returned null (module not loaded?)")
  result = LpLezCore(client: client, origin: origin)
  initInboundQueue(result.q)
  # The async transfer callback holds `addr result.q` as C user_data; keep the object
  # alive for its (bounded, ≤900s) lifetime, exactly as delivery GC_refs its transport.
  GC_ref(result)
  let cfg = instancePath / "lez" / "config.json"      # absent → wallet writes the default
  let sto = instancePath / "lez" / "storage.json"
  if fileExists(cfg) and isV03WalletConfig(readFile(cfg)):
    let aside = instancePath / "lez-v03"
    if not dirExists(aside):
      try:
        moveDir(instancePath / "lez", aside)
        ensureOwnPrivateDir(instancePath / "lez")
        stderr.writeLine("MUSTER-LEZ: a LEZ v0.3 wallet was set aside in " & aside &
                         "; lez_core 0.8.0 (LEZ v0.4.1) makes a new one")
      except CatchableError as e:
        raise newException(WalletError, "lez_core: a LEZ v0.3 wallet is in " & instancePath / "lez" &
                           " and could not be set aside: " & e.msg)
    else:
      raise newException(WalletError, "lez_core: a LEZ v0.3 wallet is in " & instancePath / "lez" &
                         " and " & aside & " is taken: move one of them away")
  # The zone is set before lez_core reads the config: it opens a wallet once and has no
  # close, so an edit after that never reaches the wallet in memory. An existing wallet's
  # config is pointed in place; a new wallet on another zone starts from lez_core's own
  # default, pointed there.
  if fileExists(cfg): discard pointConfigAt(cfg, sequencer)
  else:
    let fresh = newWalletConfig(sequencer)
    if fresh.len > 0:
      writeFile(cfg, fresh)
  # open() returns int 0 on success; if it fails (no wallet yet), create_new(). lez_core
  # 0.8.0 takes the storage password ("" as before: the folder's own modes protect it) and
  # force_rpc: true reaches the zone over RPC, never a sequencer lez_core runs itself.
  # create_new answers the new wallet's recovery phrase; it is not kept or logged here.
  let opened = result.rawCall("open", args(%cfg, %sto, %"", %true), kReadMs)
  var openOk = false
  try: openOk = parseJson(opened).getInt(1) == 0
  except CatchableError: openOk = false
  if not openOk:
    if result.rawCall("create_new", args(%cfg, %sto, %"", %true), kReadMs).len == 0:
      raise newException(WalletError, "lez_core: could not open or create the wallet in " & instancePath / "lez")
  openedPath = instancePath
  openedCore = result

proc save(c: LpLezCore) =
  ## Persist the wallet (its keys, accounts and scan position) — lez_core holds them in
  ## memory until told to. Without this a new account, funded or not, dies with the
  ## process: its keys were never written (found on the testnet run, exo-14d; the demo
  ## saved after every change). Best effort: a failed save is logged by rawCall.
  discard c.rawCall("save", "[]", kReadMs)

# ── the seam ───────────────────────────────────────────────────────────────────

method createAccount*(c: LpLezCore, kind: LezAccountKind): LezAccount =
  if kind == lakPublic:
    let id = c.rawCall("create_account_public", "[]", kReadMs)
    if id.len == 0: raise newException(WalletError, "lez_core create_account_public failed")
    # No registration: on LEZ v0.3 a fresh public account is claimed by its first funded
    # transfer (lez_core 0.5.0 dropped register_public_account, exo-eb6.4).
    c.save()
    LezAccount(id: id, kind: lakPublic)
  else:
    let id = c.rawCall("create_account_private", "[]", kReadMs)
    if id.len == 0: raise newException(WalletError, "lez_core create_account_private failed")
    # Read the key node to publish (npk/vpk). Do NOT register a private RECEIVE
    # account — initializing it makes it permanently uncreditable by foreign senders.
    let kn = parseKeyNode(c.rawCall("get_private_account_keys", args(%id), kReadMs))
    c.save()
    LezAccount(id: id, kind: lakPrivate, npk: kn.npk, vpk: kn.vpk)

method listAccounts*(c: LpLezCore): seq[LezAccount] =
  let raw = c.rawCall("list_accounts", "[]", kReadMs)
  if raw.len == 0: return
  try:
    for e in parseJson(raw):
      let isPub = e{"is_public"}.getBool(false)
      var a = LezAccount(id: e{"account_id"}.getStr(""),
                         kind: (if isPub: lakPublic else: lakPrivate))
      if not isPub:
        let kn = parseKeyNode(c.rawCall("get_private_account_keys", args(%a.id), kReadMs))
        a.npk = kn.npk; a.vpk = kn.vpk
      if a.id.len > 0: result.add a
  except CatchableError: discard

method proving*(c: LpLezCore): bool = c.inflight

method labelled*(c: LpLezCore, label: string): string =
  ## resolve_label answers "Public/<hex>" or "Private/<hex>", "" when the label is unknown.
  let r = c.rawCall("resolve_label", args(%label), kReadMs)
  for prefix in ["Public/", "Private/"]:
    if r.startsWith(prefix): return r[prefix.len .. ^1]
  ""

method labelAccount*(c: LpLezCore, label: string, account: LezAccount): bool =
  ## add_label answers success even when the wallet refused it (lez_core 0.4.0), so the
  ## label counts only once it resolves to this account; saved, so it outlasts the process.
  discard c.rawCall("add_label", args(%label, %account.id, %(account.kind == lakPrivate)), kReadMs)
  c.save()
  c.labelled(label) == account.id

method initialKey*(c: LpLezCore, accountId: string): string =
  ## The account's initial key as LEZ v0.4.1 writes it (the CLI's --to-initial-key, `wallet
  ## account show`): borsh(SigningKeyState), its key type byte and then its 32-byte key
  ## commitment, 33 bytes. lez_core 0.8.0's get_public_account_initial_key answers the
  ## commitment alone, so the type byte is put back: Schnorr, 0, v0.4.1's only key type
  ## (lee/state_machine/core/src/signing_key.rs). "" when the wallet holds none.
  lezInitialKeyHex(c.rawCall("get_public_account_initial_key", args(%accountId), kReadMs))

method getBalanceRaw*(c: LpLezCore, accountId: string, isPublic: bool): string =
  ## get_balance(id, is_public) → a DECIMAL string; "" on an unanswerable read.
  c.rawCall("get_balance", args(%accountId, %isPublic), kReadMs)

proc onTransferResult(ok: cint, json: cstring, userData: pointer) {.cdecl, gcsafe.} =
  ## Runs on lez_core's thread when a proving transfer settles. Copies the result into
  ## the queue (malloc/copy, no Nim GC) and returns; pollTransfer parses it later on the
  ## module thread. An empty enqueue marks a transport-level failure (ok == 0 / no json).
  if userData == nil: return
  let q = cast[ptr InboundQueue](userData)
  if json != nil: q[].enqueue(json)
  else: q[].enqueue("")

proc transferMethodArgs(form: TransferForm, frm, to, amt: string, dryRun = false): (string, string) =
  ## The lez_core method + positional args for a rail; amount already LE-hex. lez_core
  ## 0.8.0 takes two more: fee params ("" = the wallet's defaults) and dry_run.
  case form
  of tfPublic:   ("transfer_public",     args(%frm, %to, %amt, %"", %dryRun))
  of tfDeshield: ("transfer_deshielded", args(%frm, %to, %amt, %"", %dryRun))
  of tfShield, tfPrivate:
    let parts = to.split(':')
    let keys = keyNodeJson((if parts.len > 0: parts[0] else: to),
                           (if parts.len > 1: parts[1] else: ""))
    ((if form == tfShield: "transfer_shielded" else: "transfer_private"),
     args(%frm, %keys, %amt, %"", %dryRun))

method quoteFee*(c: LpLezCore, form: TransferForm, frm, to, amountRaw: string): LezFeeQuote =
  ## lez_core's dry run: the transfer built and measured, never proved or sent. Refused
  ## while a proof runs, since lez_core serializes the wallet and the call would wait behind it.
  if c.inflight:
    return LezFeeQuote(ok: false, error: "a LEZ transfer is proving: price the next one when it is done")
  let (meth, argsJson) = transferMethodArgs(form, frm, to, amountLe16Hex(amountRaw), dryRun = true)
  parseFeeQuote(c.rawCall(meth, argsJson, kReadMs))

method transfer*(c: LpLezCore, form: TransferForm, frm, to, amountRaw: string): LezResult =
  ## Fire the proving transfer in the BACKGROUND (lp_invoke_async), so the ~7-minute
  ## proof NEVER blocks the module's dispatch thread — chat and coordination keep
  ## running. Returns a "pending" marker at once; the adapter's finality() polls
  ## pollTransfer() for the real result. Single-in-flight (one proof at a time).
  if c.inflight:
    return LezResult(success: false, error: "a LEZ transfer is already proving — wait for it")
  let (meth, argsJson) = transferMethodArgs(form, frm, to, amountLe16Hex(amountRaw))
  c.inflight = true
  c.lastResult = LezResult()
  let rc = lp_invoke_async(c.client, meth.cstring, argsJson.cstring, kProveMs,
                           onTransferResult, addr c.q)
  if rc != LP_OK:
    c.inflight = false
    return LezResult(success: false, error: "lez_core " & meth & " lp_invoke_async rc=" & $rc)
  LezResult(success: true, txHash: "pending")     # accepted; proving in the background

proc toStr(b: seq[byte]): string =
  result = newString(b.len)
  if b.len > 0: copyMem(addr result[0], unsafeAddr b[0], b.len)

method pollTransfer*(c: LpLezCore): tuple[done: bool, result: LezResult] =
  ## Drain lez_core's async transfer result (on the module thread) and parse it. Until
  ## it arrives, (done: false) — the shielded proof genuinely takes minutes.
  if not c.inflight: return (true, c.lastResult)
  let drained = c.q.drain()
  if drained.len == 0: return (false, LezResult())   # still proving
  c.inflight = false
  let raw = toStr(drained[^1])                        # single in-flight → the one result
  if raw.len == 0:
    c.lastResult = LezResult(success: false, error: "transfer failed (no result)")
  else:
    # the async result may be the bare envelope, or a JSON-string-wrapped one
    var s = raw
    try:
      let j = parseJson(raw)
      if j.kind == JString: s = j.getStr()
    except CatchableError: discard
    c.lastResult = parseEnvelope(s)
  c.save()                                            # the spent note, the change, the nonce
  (true, c.lastResult)

method sync*(c: LpLezCore): int =
  ## Walk the scan toward the tip in bounded steps (walkSync), so received private notes
  ## become discoverable. A fresh wallet starts at block 0, and one sync_to_block to a tip
  ## tens of thousands of blocks away outlives the read budget — and a timed-out lez_core
  ## call keeps the wallet busy behind it (labbook §4). So each call does what fits
  ## kSyncBudgetS and returns LezSyncBehind until it arrives; the wallet is saved at the
  ## tip. sync_to_block is an int method (non-zero == failure).
  var tip = -1
  try: tip = parseJson(c.rawCall("get_current_block_height", "[]", kReadMs)).getInt(-1)
  except CatchableError: return LezSyncFailed
  if tip < 0: return LezSyncFailed
  var last = 0
  try: last = parseJson(c.rawCall("get_last_synced_block", "[]", kReadMs)).getInt(0)
  except CatchableError: last = 0
  let step = proc(b: int): bool =
    try: parseJson(c.rawCall("sync_to_block", args(%b), kReadMs)).getInt(1) == 0
    except CatchableError: false
  var (code, reached) = (LezSyncFailed, last)
  {.cast(gcsafe).}:                 # the step closure touches only this core, on the module thread
    (code, reached) = walkSync(last, tip, kSyncChunk, kSyncBudgetS, step, proc(): float = epochTime())
  (c.synced, c.tip) = (reached, tip)
  if code == LezSyncOk and reached > last: c.save()
  code
