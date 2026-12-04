## The LEZ multisig, live (exo-3c9): the chain seam of lez/multisig_chain.nim over a REAL
## LEZ v0.2.4 sequencer. The sequencer is the user's own, reached over JSON-RPC and
## untrusted (invariant 8). The member's own key, held in the keystore, signs the
## member's own transactions.
##
## Why muster signs here rather than the LEZ wallet module: at muster's pin, lez_core
## 0.4.0 (LEZ v0.2.2) cannot carry a generic program call. Its
## send_generic_public_transaction takes the instruction as std::vector<uint32_t>, which
## the module's generated IPC glue drops (fixed upstream in 51eadfb). The fix ships only
## in lez_core 0.4.1+, which targets LEZ v0.2.5 release candidates, not the v0.2.4
## testnet. So the member's key lives where the in-app EVM and Bitcoin keys do: in the
## keystore, per-membership (Keystore.lezMemberKey), never exported. When lez_core can
## send to the program on the chain the testnet runs, a wallet-backed chain slots in behind
## the same LezMultisigChain seam. See docs/labbook/lez-multisig-versions.md.
##
## What the chain says is final. A transaction the program refuses is dropped at block
## production and never included, so submit waits for inclusion and reports a refusal
## when the transaction does not land. The sequencer's log holds the program's reason;
## the JSON-RPC does not expose it. LEZ v0.2.4 charges no fees, so `payer` is unused.
##
## A hosted call must not wait on a block (a UI call times out at 20s; a testnet block is
## ~40s), so `waitForInclusion = false` sends and returns at once: `finality` then reads
## a transaction it sent as pending until it lands, and as failed once 4 blocks pass
## without it. The callers complete on later ticks (coordination/vote.nim).
##
## On LEZ v0.3.0 (layout v0.3, exo-eb6.4.4) the program is the v0.3 port, and three things
## differ: every op, a create included, is its sender's own transaction (a LezMessage3 whose
## rows each select the program's shard, with a borsh instruction), and the sender pays its
## own fee; an account's data is its shards, so readAccount returns the program's own shard;
## and a refused transaction is INCLUDED and pays — so inclusion says nothing about the
## outcome, and every caller judges a step by the state it reads back.
##
## Transport: nim-json-rpc over chronos (TLS by bearssl), like wallet/evm_rpc.nim; a
## call runs to completion with waitFor, within its budget (wallet/rpc_budget.nim, exo-14f):
## a hung sequencer costs one budget, never the module thread, and then cools down for a
## while (exo-14f.1): a read raises at once, a send is always sent.

import std/[json, tables, strutils, base64, times, os, sequtils, options]
import chronos
import stint
import json_rpc/clients/httpclient
import ../crypto/keystore
import ../lez/multisig
import ../lez/multisig_chain
import ../lez/tx as leztx
import ../lez/account_view
import ./types
import ./rpc_budget
export account_view

# ── the sequencer ─────────────────────────────────────────────────────────────
type LezRpc* = ref object
  url*: string
  client: RpcHttpClient

proc newLezRpc*(url: string): LezRpc = LezRpc(url: url)

proc call(r: LezRpc, meth: string, params: JsonNode, budget = readBudget(), send = false): JsonNode =
  ## One JSON-RPC call → its `result` (JNull when the sequencer answered null), within
  ## `budget`, under the sequencer's cooldown (`send`: always sent). Any failure raises
  ## WalletError, no answer in time and a cooldown included, and the client is dropped so
  ## the next call reconnects. The url is never in the message: it may carry credentials.
  try:
    onEndpoint(r.url, meth, send):
      if r.client == nil:
        r.client = newRpcHttpClient()
        bounded(r.client.connect(r.url), budget)
      parseJson(string(bounded(r.client.call(meth, params), budget)))
  except CatchableError as e:
    closeQuietly(r.client)
    r.client = nil
    raise newException(WalletError, "LEZ " & meth & ": " & e.msg)

proc wordsToBytes(n: JsonNode): seq[byte] =
  ## A ProgramId as the chain sends it ([u32; 8]) → its little-endian bytes.
  for w in n.getElems():
    let x = uint32(w.getBiggestInt())
    for i in 0 ..< 4: result.add byte((x shr (8*i)) and 0xff)

proc lastBlockId*(r: LezRpc): uint64 =
  ## The chain's height. A null or non-number answer raises: it is never height 0.
  let j = r.call("getLastBlockId", newJArray())
  if j.kind != JInt or j.getBiggestInt() < 0:
    raise newException(WalletError, "LEZ getLastBlockId returned no height (" & $j & ")")
  uint64(j.getBiggestInt())

proc feeCeilings*(r: LezRpc): tuple[exec, stor: uint64] =
  ## v0.4's getFeeState: the highest base fees the next block can charge, for execution and for
  ## storage. An answer without both ceilings raises: a fee is never sized from a guess.
  let j = r.call("getFeeState", newJArray())
  let e = j{"next_base_fee_exec_ceiling"}
  let st = j{"next_base_fee_stor_ceiling"}
  if e.isNil or st.isNil or e.kind != JInt or st.kind != JInt or e.getBiggestInt() <= 0 or st.getBiggestInt() < 0:
    raise newException(WalletError, "LEZ getFeeState returned no fee ceilings (" & $j & ")")
  (uint64(e.getBiggestInt()), uint64(st.getBiggestInt()))

proc feeCeiling*(r: LezRpc): uint64 =
  ## The highest base fee the next block can charge, execution or storage (getFeeState).
  let c = r.feeCeilings()
  max(c.exec, c.stor)

proc getAccount*(r: LezRpc, id: seq[byte]): LezAccountState =
  ## Either line's account (lez/account_view.nim): v0.2.4's owner + data, v0.3.0's shards.
  let j = r.call("getAccount", %*[accountIdToBase58(id)])
  try: accountStateOf(j)
  except ValueError as e: raise newException(WalletError, "LEZ getAccount: " & e.msg)

proc getAccount04*(r: LezRpc, id: seq[byte]): LezAccountState =
  ## A v0.4 zone's account: there `null` means no one has used it yet, a fresh account. Only for
  ## a zone known to run v0.4 (MsigLive.zoneLine); from any other a null is a failed read.
  let j = r.call("getAccount", %*[accountIdToBase58(id)])
  if j.kind == JNull: return LezAccountState(v4: true)
  try: accountStateOf(j)
  except ValueError as e: raise newException(WalletError, "LEZ getAccount: " & e.msg)

proc isMethodNotFound*(msg: string): bool =
  ## Whether a failed call's message is the sequencer's JSON-RPC answer "method not found"
  ## (code -32601): nim-json-rpc raises with the error object's JSON as its message. Nothing else
  ## (a timeout, a reset, a cooldown, another error) reads as one.
  let at = msg.find('{')
  if at < 0: return false
  try:
    let j = parseJson(msg[at .. ^1])
    j.kind == JObject and j{"code"} != nil and j{"code"}.kind == JInt and j{"code"}.getInt() == -32601
  except CatchableError: false

proc getZoneId*(r: LezRpc): seq[byte] =
  ## LEZ v0.4.1's getZoneId: the zone every signature is bound to (32 bytes, answered as hex). A
  ## zone that does not know the method (v0.4.0-rc3 and older) raises.
  let j = r.call("getZoneId", newJArray())
  let s = (if j.kind == JString: j.getStr() else: "")
  if s.len != 64: raise newException(WalletError, "LEZ getZoneId returned no zone id (" & $j & ")")
  for i in 0 ..< 32: result.add byte(parseHexInt(s[2*i .. 2*i+1]))

proc getZoneIdOpt*(r: LezRpc): Option[seq[byte]] =
  ## getZoneId, or none when the zone answers that it has no such method (a zone older than LEZ
  ## v0.4.1). Every other failure raises.
  try:
    some(r.getZoneId())
  except WalletError as e:
    if isMethodNotFound(e.msg): none(seq[byte]) else: raise

proc sendTransaction*(r: LezRpc, leeTx: seq[byte]): string =
  ## → the transaction hash (hex) the sequencer accepted into its mempool; not yet landed.
  ## Raises when it answers no hash: an empty hash would read as sent.
  let j = r.call("sendTransaction", %*[encode(leeTx)], sendBudget(), send = true)
  if j.kind != JString or j.getStr().len == 0:
    raise newException(WalletError, "LEZ sendTransaction returned no hash (" & $j & ")")
  j.getStr()

proc programId*(r: LezRpc, name: string): seq[byte] =
  ## A built-in program's id by name (getProgramIds, e.g. "token"), as its LE bytes.
  let j = r.call("getProgramIds", newJArray())
  if j.kind != JObject:
    raise newException(WalletError, "LEZ getProgramIds returned no programs (" & $j & ")")
  if not j.hasKey(name): raise newException(WalletError, "the sequencer names no program " & name)
  wordsToBytes(j[name])

proc getTransaction*(r: LezRpc, hash: string): tuple[known: bool, height: uint64] =
  let j = r.call("getTransaction", %*[hash])
  if j.kind != JArray or j.len < 2: return (false, 0'u64)
  (true, uint64(j[1].getBiggestInt()))

# ── the chain seam, live ──────────────────────────────────────────────────────
type LezMultisigLive* = ref object of LezMultisigChain
  rpc*: LezRpc
  ks*: Keystore
  labels: Table[string, string]   ## member account id (hex) → the keystore label that signs it
  blockMs*: int                   ## the chain's block time; submit waits up to 4 blocks
  pollMs*: int
  waitForInclusion*: bool         ## false: send and return; completion is the caller's
  sent: Table[string, float]      ## hash → when this chain sent it (for finality)

proc hx(b: openArray[byte]): string =
  for x in b: result.add toLowerAscii(toHex(x, 2))

proc newLezMultisigLive*(rpc: LezRpc, ks: Keystore, chain: string, scheme: PdaScheme, program: seq[byte],
                         layout: ProposalLayout, blockMs = 15_000, pollMs = 2_000): LezMultisigLive =
  LezMultisigLive(rpc: rpc, ks: ks, chain: chain, scheme: scheme, program: program, layout: layout,
                  blockMs: blockMs, pollMs: pollMs, waitForInclusion: true)

proc addMember*(c: LezMultisigLive, label: string): seq[byte] =
  ## The LEZ account this keystore signs for under `label` (fresh until first used): its
  ## id, which is what a member discloses and what the program claims at create.
  result = publicAccountId(c.ks.lezMemberKey(label))
  c.labels[hx(result)] = label

proc signs*(c: LezMultisigLive, account: seq[byte]): bool = hx(account) in c.labels

method height*(c: LezMultisigLive): uint64 = c.rpc.lastBlockId()

method readAccount*(c: LezMultisigLive, id: seq[byte]): LezRead =
  ## On v0.3 an account is its program shards: what the multisig reads is ITS shard of the
  ## account (state, proposal), present once the program wrote it (exo-eb6.4.4).
  let h = c.rpc.lastBlockId()
  let a = c.rpc.getAccount(id)
  if a.v3:
    for (prog, data) in a.shards:
      if prog == c.program and data.len > 0:
        return LezRead(found: true, data: data, owner: c.program, height: h, nonce: a.nonce, balance: a.balance)
    return LezRead(found: false, height: h, nonce: a.nonce, balance: a.balance)
  LezRead(found: a.owner.len > 0 or a.data.len > 0, data: a.data, owner: a.owner, height: h, nonce: a.nonce,
          balance: a.balance)

method readShard*(c: LezMultisigLive, id, program: seq[byte]): LezRead =
  ## `program`'s shard of an account, on v0.3 (a quest record, exo-267.8).
  let h = c.rpc.lastBlockId()
  let a = c.rpc.getAccount(id)
  for (prog, data) in a.shards:
    if prog == program and data.len > 0:
      return LezRead(found: true, data: data, owner: program, height: h, nonce: a.nonce, balance: a.balance)
  LezRead(found: false, height: h, nonce: a.nonce, balance: a.balance)

method readTx*(c: LezMultisigLive, hash: string): TxRead =
  ## The public transaction `hash` names, from the sequencer (getTransaction: its borsh,
  ## base64, and its block), decoded and held to the hash it was asked for — a sequencer
  ## answering with another transaction is read as none. The signer is the first witness's
  ## account. Included is not effect on v0.3: a refused call is included too.
  let j = c.rpc.call("getTransaction", %*[hash])
  if j.kind != JArray or j.len < 2 or j[0].kind != JString: return (false, 0'u64, newSeq[byte](), LezAction())
  var want = hash.toLowerAscii().strip()
  if want.startsWith("0x"): want = want[2 .. ^1]
  var raw: seq[byte]
  try:
    for ch in base64.decode(j[0].getStr()): raw.add byte(ch)
    let (m, ws) = decodeLeeTxPublic(raw)
    if ws.len == 0 or publicTxHash(m, ws) != want:
      return (false, 0'u64, newSeq[byte](), LezAction())
    (true, uint64(j[1].getBiggestInt()), publicAccountId(ws[0].xonly),
     lezCallV03(m.programAccount, m.shards.mapIt((it.account, it.program)), m.instruction, @[]))
  except CatchableError:
    (false, 0'u64, newSeq[byte](), LezAction())

method txIncluded*(c: LezMultisigLive, hash: string): tuple[known: bool, height: uint64] =
  c.rpc.getTransaction(hash)

method finality*(c: LezMultisigLive, txRef: TxRef): Finality =
  ## Final once included. A transaction this chain sent and the chain does not know yet
  ## is pending for 4 blocks, then failed: dropped, which is how the chain refuses.
  let (known, h) = c.txIncluded(txRef.id)
  if known: return Finality(status: fsFinal, detail: "included at height " & $h)
  let at = c.sent.getOrDefault(txRef.id, 0.0)
  if at > 0 and epochTime() < at + float(4 * c.blockMs) / 1000.0:
    return Finality(status: fsPending, detail: "sent; waiting for the chain to include it")
  Finality(status: fsFailed, detail: "the chain does not know this transaction (dropped: refused)")

proc awaitInclusion(c: LezMultisigLive, hash: string): LezTx =
  let deadline = epochTime() + float(4 * c.blockMs) / 1000.0
  while true:
    let (known, h) = c.rpc.getTransaction(hash)
    if known: return LezTx(ok: true, hash: hash, height: h)
    if epochTime() > deadline:
      return LezTx(ok: false, hash: hash,
                   error: "not included within 4 blocks: the sequencer dropped it, which is how the chain " &
                          "refuses a transaction (the program's reason is in the sequencer's log)")
    sleep(c.pollMs)

proc sendWith*(c: LezMultisigLive, program: seq[byte], accounts: seq[seq[byte]], signers: seq[seq[byte]],
               words: seq[uint32], witness: proc(h: array[32, byte]): seq[LezWitness]): LezTx =
  ## A public transaction to any program whose witnesses `witness` produces over the
  ## message hash: one per signer, in `signers` order, each the account's own key. A
  ## keystore label signs for a member account (sendSigned); a FROST signing round signs
  ## for an account an aggregate key owns (Phase D, exo-a50.4.6). The nonces are read
  ## from the chain; the transaction is sent and, unless waitForInclusion is off, awaited.
  var nonces: seq[UInt128]
  for s in signers: nonces.add c.rpc.getAccount(s).nonce
  let m = LezMessage(program: program, accounts: accounts, nonces: nonces, words: words)
  let ws = witness(messageHash(m))
  if ws.len != signers.len: return LezTx(ok: false, error: "one witness per signer")
  for i, w in ws:
    if publicAccountId(w.xonly) != signers[i]:
      return LezTx(ok: false, error: "witness " & $i & " is not by account " & hx(signers[i]))
  var sent: string
  try: sent = c.rpc.sendTransaction(leeTxPublic(m, ws))
  except WalletError as e:
    # the sequencer answered with a JSON-RPC error (a bad signature, a malformed
    # transaction): it refused the transaction outright; anything else is unreachability
    if "\"code\"" in e.msg: return LezTx(ok: false, error: "the sequencer refused it: " & e.msg)
    raise e
  let want = publicTxHash(m, ws)
  if sent.toLowerAscii() != want:
    return LezTx(ok: false, error: "the sequencer answered hash " & sent & " for transaction " & want)
  c.sent[want] = epochTime()
  if not c.waitForInclusion: return LezTx(ok: true, hash: want)     # sent, not yet landed
  c.awaitInclusion(want)

method sendWitnessed*(c: LezMultisigLive, program: seq[byte], accounts, signers: seq[seq[byte]],
                      words: seq[uint32], witnesses: seq[(seq[byte], seq[byte])]): LezTx =
  ## The given witnesses, as they are: a nonce the chain moved past makes them invalid,
  ## and the sequencer refuses the transaction.
  let ws = witnesses.mapIt(LezWitness(signature: it[0], xonly: it[1]))
  c.sendWith(program, accounts, signers, words, proc(h: array[32, byte]): seq[LezWitness] = ws)

method sendBuilt*(c: LezMultisigLive, leeTx: seq[byte], hash: string): LezTx =
  ## Send prepared bytes (the v0.3.0 line) and await them, as sendWith does.
  var sent: string
  try: sent = c.rpc.sendTransaction(leeTx)
  except WalletError as e:
    if "\"code\"" in e.msg: return LezTx(ok: false, error: "the sequencer refused it: " & e.msg)
    raise e
  if sent.toLowerAscii() != hash.toLowerAscii():
    return LezTx(ok: false, error: "the sequencer answered hash " & sent & " for transaction " & hash)
  c.sent[hash.toLowerAscii()] = epochTime()
  if not c.waitForInclusion: return LezTx(ok: true, hash: hash.toLowerAscii())
  c.awaitInclusion(hash.toLowerAscii())

proc sendSigned*(c: LezMultisigLive, program: seq[byte], accounts: seq[seq[byte]], signers: seq[seq[byte]],
                 words: seq[uint32]): LezTx =
  ## A public transaction to any program, signed by the keystore's member keys for
  ## `signers` (each one this chain `signs`). A signer this keystore does not hold
  ## refuses before anything is sent.
  for s in signers:
    if not c.signs(s): return LezTx(ok: false, error: "this keystore holds no key for account " & hx(s))
  let (ks, labels) = (c.ks, c.labels)
  c.sendWith(program, accounts, signers, words, proc(h: array[32, byte]): seq[LezWitness] =
    for s in signers:
      let label = labels[hx(s)]
      result.add LezWitness(signature: ks.lezMemberSign(label, h), xonly: ks.lezMemberKey(label)))

proc submitV03(c: LezMultisigLive, signer: seq[byte], op: MultisigOp): LezTx =
  ## The v0.3 port (exo-eb6.4.4): every op, a create included, is the sender's own
  ## transaction — its rows each select the program's shard, its instruction is borsh, and
  ## the sender pays its own fee (the LEZ wallet's default declaration). A refusal is
  ## INCLUDED on v0.3 and pays: inclusion says nothing of the outcome, so callers read the
  ## state back (vote.nim; the settlement's watch).
  if not c.signs(signer): return LezTx(ok: false, error: "this keystore holds no key for account " & hx(signer))
  let label = c.labels[hx(signer)]
  var m: LezMessage3
  try:
    m = LezMessage3(programAccount: c.program, shards: opShards(c.scheme, c.program, op, signer),
                    nonces: @[c.rpc.getAccount(signer).nonce], instruction: instructionBorsh(op),
                    fee: some defaultFee(signer))
  except ValueError as e: return LezTx(ok: false, error: "not a v0.3 multisig op: " & e.msg)
  let ws = @[LezWitness(signature: c.ks.lezMemberSign(label, messageHash(m)), xonly: c.ks.lezMemberKey(label))]
  c.sendBuilt(leeTxPublic(m, ws), publicTxHash(m, ws))

method submitCall*(c: LezMultisigLive, signer: seq[byte], call: LezAction): LezTx =
  ## A member's own v0.3 transaction to any program (a quest's Accept or Confirm,
  ## exo-267.8), signed by the keystore's key for `signer`, which pays its own fee. A refusal
  ## is included and pays: callers read the state back.
  if not c.signs(signer): return LezTx(ok: false, error: "this keystore holds no key for account " & hx(signer))
  let label = c.labels[hx(signer)]
  var m: LezMessage3
  try:
    m = LezMessage3(programAccount: call.target,
                    shards: call.shards.mapIt(LezShard(account: it.account, program: it.program)),
                    nonces: @[c.rpc.getAccount(signer).nonce], instruction: call.data, fee: some defaultFee(signer))
  except ValueError as e: return LezTx(ok: false, error: "not a v0.3 call: " & e.msg)
  let ws = @[LezWitness(signature: c.ks.lezMemberSign(label, messageHash(m)), xonly: c.ks.lezMemberKey(label))]
  c.sendBuilt(leeTxPublic(m, ws), publicTxHash(m, ws))

method submit*(c: LezMultisigLive, signer: seq[byte], op: MultisigOp, payer: seq[byte] = @[]): LezTx =
  ## The member's own multisig transaction. A create is signed by nobody (it claims fresh
  ## member accounts); every other op by `signer`, whose key this keystore must hold. On
  ## the v0.3 layout every op is signed, by its sender, who pays (submitV03).
  if c.layout == plV03: return c.submitV03(signer, op)
  let accounts = opAccounts(c.scheme, c.program, op, signer)
  let words = instructionWords(op, c.layout)
  c.sendSigned(c.program, accounts, (if opSigned(op): @[signer] else: @[]), words)

proc deploy*(c: LezMultisigLive, bytecode: seq[byte]): LezTx =
  ## Deploy a program (unsigned; the ELF's image id becomes its program id). A second
  ## deployment of the same bytes is refused by the chain (ProgramAlreadyExists).
  let sent = c.rpc.sendTransaction(leeTxDeploy(bytecode))
  let want = deployTxHash(bytecode)
  if sent.toLowerAscii() != want:
    return LezTx(ok: false, error: "the sequencer answered hash " & sent & " for deployment " & want)
  c.sent[want] = epochTime()
  if not c.waitForInclusion: return LezTx(ok: true, hash: want)
  c.awaitInclusion(want)

method balance*(c: LezMultisigLive, account: Account, asset: AssetId): Amount =
  Amount(asset: c.describe().nativeAsset, raw: $c.rpc.getAccount(relayerParts(account.id).signer).balance)
