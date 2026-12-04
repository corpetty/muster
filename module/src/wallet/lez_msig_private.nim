## A private lez-msig's chain seam (exo-efa, docs/design/lez-msig.md §6). The multisig is a
## group-owned private PDA: its state is a note only its members read, and each transaction is
## a privacy-preserving one that LEZ's own prover makes (`MsigProver`, the lez_msig_module).
##
## `MsigPrivate` is the public seam with three differences, so the settlement's rules (the
## approvals, the epoch, the nonce, the time lock) are the same code for both postures:
##   * `readMsig` reads the latest note, which the room carries sealed (msig_room.latestNote);
##   * `sendOp` hands the program's instruction to the prover, which proves it over that note
##     and sends it; the answer is a job ("job:<id>"), because a proof takes minutes;
##   * `included` follows the job, then the transaction. Once the chain includes it, the new
##     note becomes the state and `onNote` hands it to the host, which seals it into the room.
## A deposit (`fund`) is a native transfer from this member's public LEZ account into the
## vault: the prover proves it, the keystore signs its hash, and the prover sends it. No key
## leaves the keystore, and the group secret goes only to the prover, for the job.
##
## On LEZ v0.4 (exo-05f) every transaction pays its fee inside its proof from the group's fee
## account (D17), whose note travels beside the multisig's: each request carries `feeNote`, each
## answer the new one (`feePost`), and `onFeeNote` hands it to the host to seal into the room.
## `topUp` funds the fee account from this member's public account, signed like a deposit. On
## v0.3 the prover answers no `feePost`, and none of this applies.
##
## D19 (exo-3dc), on a v0.4 program that can rotate: `sendRotate` proves an approved Rotate with the
## prover's `rotate` mode, which first sweeps the old fee account into the successor's; once the
## chain includes it, the successor's first notes go to its own seam (`next`, whose `onNote` and
## `onFeeNote` seal them to the members who stay) and the old account's retired note to `onRetired`.
## `sweepTo` forwards whatever reached the retired vault since. `rotates` asks the prover whether
## the program can.

import std/[json, options, sequtils, strutils, tables]
import stint
import ../lez/msig
import ../lez/msig_gas        # the fee account's status against the next reserve (exo-8ef)
import ../lez/tx as leztx     # LezShard
import ../crypto/keystore
import ./types
import ./lez_multisig_live        # LezRpc
import ./lez_msig_chain
import ./msig_prover

type
  PrivJob = object
    n: int                        ## the note this transaction makes
    feeN: int                     ## the fee account's note it makes (v0.4)
    fund: bool                    ## a deposit or a top-up: signed here, then sent by the prover
    payerNonce: UInt128           ## …at this nonce of the payer's (LEZ v0.4.1 signs with its key at it)
    topUp: bool                   ## a top-up makes no multisig note
    scan: bool                    ## a read of the newest note from the chain, sending nothing
    txHash, failed: string
    post, feePost: seq[byte]
    cursor: string                ## inboundNext: where the next collection starts (v0.4)
    applied: bool
    rotate: bool                  ## D19: a rotation (the fee sweep, then the Rotate)
    sweep: bool                   ## D19: a sweep of the retired vault into its successor
    next: MsigPrivate             ## …the successor's seam, which learns its notes
    succPost, oldFeePost: seq[byte]
    feeSwept: bool                ## a rotation whose fee sweep landed though the Rotate failed: sealed once

  MsigPrivate* = ref object of MsigLive
    prover*: MsigProver
    rpcUrl*: string
    gms*, createKey*: seq[byte]
    note*: seq[byte]              ## the latest note (lee_core Account, borsh); empty before Create
    noteN*: int                   ## its number; -1 before Create
    onNote*: proc(n: int, note: seq[byte], hash: string) {.closure.}
    feeNote*: seq[byte]           ## the group fee account's latest note (v0.4); empty before a top-up
    feeNoteN*: int                ## its number; -1 before the first top-up
    inboundCursor*: string        ## v0.4: where the next deposits from outside are collected from
    onFeeNote*: proc(n: int, note: seq[byte], hash: string) {.closure.}
    successorFor*: proc(createKey: seq[byte]): MsigPrivate {.closure.}
      ## D19: the seam of the successor a Rotate names, for THIS member (its group secret sealed
      ## to them); the host sets it, and raises when they hold none
    onRetired*: proc(n: int, note: seq[byte], feeN: int, feeNote: seq[byte], hash: string) {.closure.}
      ## D19: once a rotation lands, this account's retired note and its swept fee account's note;
      ## the host seals them to the members who stay, never to the one who left
    derived: JsonNode             ## the prover's derive answer, read once
    jobs: Table[string, PrivJob]

proc newMsigPrivate*(rpc: LezRpc, rpcUrl: string, ks: Keystore, chain: string, program: seq[byte],
                     payerLabel: string, prover: MsigProver, gms, createKey: seq[byte]): MsigPrivate =
  MsigPrivate(rpc: rpc, rpcUrl: rpcUrl, ks: ks, chain: chain, program: program, payerLabel: payerLabel,
              prover: prover, gms: gms, createKey: createKey, noteN: -1, feeNoteN: -1)

proc learn*(c: MsigPrivate, n: int, note: seq[byte], cursor = "") =
  ## A note the room carries; the newest one is the state. `cursor` is the deposits' cursor sealed
  ## beside it (v0.4): the next transaction collects deposits from outside the group from there.
  if n > c.noteN and note.len > 0:
    c.note = note
    c.noteN = n
    if cursor.len > 0: c.inboundCursor = cursor

proc learnFee*(c: MsigPrivate, n: int, note: seq[byte]) =
  ## The fee account's note the room carries (v0.4); the newest one pays the next fee.
  if n > c.feeNoteN and note.len > 0:
    c.feeNote = note
    c.feeNoteN = n

proc feeStatus*(c: MsigPrivate): FeeAccountStatus =
  ## The group's fee account (v0.4, D17, exo-8ef): its balance from the newest note of it the room
  ## carries for this member, against what the next private transaction reserves at the zone's
  ## fee state (getFeeState). Raises when the zone's fee state cannot be read.
  let f = c.rpc.feeCeilings()
  feeAccountStatus(c.feeNote, privateReserve(f.exec, f.stor))

proc unz(h: string): seq[byte] =
  for i in 0 ..< h.len div 2: result.add byte(parseHexInt(h[2*i .. 2*i+1]))

proc request(c: MsigPrivate, mode: string): JsonNode =
  %*{"mode": mode, "rpc": c.rpcUrl, "program": hexOf(c.program), "gms": hexOf(c.gms),
     "createKey": hexOf(c.createKey), "pre": (if c.note.len > 0: %hexOf(c.note) else: newJNull()),
     "feeNote": (if c.feeNote.len > 0: %hexOf(c.feeNote) else: newJNull())}

proc deriveAnswer(c: MsigPrivate): JsonNode =
  if c.derived == nil:
    let a = c.prover.derive(c.request("derive"))
    if a.hasKey("error"): raise newException(WalletError, "the prover could not derive it: " & a{"detail"}.getStr())
    c.derived = a
  c.derived

proc derive*(c: MsigPrivate): seq[byte] =
  ## The multisig's private PDA, which only a holder of the group secret can derive.
  unz(c.deriveAnswer()["account"].getStr())

proc rotates*(c: MsigPrivate): bool =
  ## D19: whether the multisig's program can rotate, as the prover reads its image from the zone.
  ## The deployed v0.4 program predates rotation, and v0.3 has none: its members move by D11.
  c.deriveAnswer(){"rotates"}.getBool(false)

proc deriveWith*(c: MsigPrivate, gms, createKey: seq[byte]): seq[byte] =
  ## The account another group secret and create key derive at this multisig's program: a
  ## rotation's successor, as an approver re-derives it (D19, invariant 1).
  var r = c.request("derive")
  r["gms"] = %hexOf(gms)
  r["createKey"] = %hexOf(createKey)
  let a = c.prover.derive(r)
  if a.hasKey("error"): raise newException(WalletError, "the prover could not derive it: " & a{"detail"}.getStr())
  unz(a["account"].getStr())

method readMsig*(c: MsigPrivate, account: seq[byte]): MsigRead =
  result.height = c.rpc.lastBlockId()
  if c.note.len == 0: return
  let n = decodeNote(c.note)
  let st = noteState(n, c.program)
  if st.isSome:
    result.found = true
    result.state = st.get
  let rt = noteRetired(n, c.program)
  if rt.isSome:
    # D19: retired; the note names the successor, and holds what reached it since (a sweep's)
    (result.retired, result.successor, result.retiredEpoch) = (true, rt.get.successor, rt.get.epoch)
  result.balance = noteBalance(n)

proc submitted(c: MsigPrivate, a: JsonNode, fund: bool, topUp = false, payerNonce = 0.u128): MsigSent =
  if a.hasKey("error"): return MsigSent(ok: false, error: a{"error"}.getStr() & ": " & a{"detail"}.getStr())
  let id = "job:" & a{"job"}.getStr()
  c.jobs[id] = PrivJob(n: c.noteN + 1, feeN: c.feeNoteN + 1, fund: fund, topUp: topUp, payerNonce: payerNonce)
  MsigSent(ok: true, hash: id)

proc payerFields(c: MsigPrivate, r: JsonNode): UInt128 =
  ## The payer's part of a fund or top-up request, at its nonce now (returned). LEZ v0.4.1
  ## (exo-0d3): the payer's account, and the key state its key rotates to, which the message it
  ## signs is bound to. v0.3: its x-only key. Raises when the nonce cannot be read.
  let line = c.zoneLine()
  refuseRc3(line)
  result = c.account(c.payer()).nonce
  r["payerNonce"] = % $result
  if line == LineV04:
    r["payer"] = %hexOf(c.payer())
    r["payerNext"] = %hexOf(c.ks.lezMemberKeyState04(c.payerLabel, result + 1.u128))
  else:
    r["payerKey"] = %hexOf(c.ks.lezMemberKey(c.payerLabel))

proc sendOp*(c: MsigPrivate, op: seq[byte], recipients: seq[seq[byte]] = @[]): MsigSent =
  ## The program's instruction (msig_core::Instruction, borsh), proved over the latest note.
  ## `recipients` are private payees (lee_core::Recipient borsh, LEZ v0.4, exo-ea3): a payment to
  ## one of their addresses is sealed to it rather than paid in the clear. On v0.4 the same proof
  ## collects deposits paid to the vault from outside the group, from the room's cursor.
  var r = c.request("exec")
  r["op"] = %hexOf(op)
  r["collectFrom"] = %(if c.inboundCursor.len > 0: c.inboundCursor else: "0")
  if recipients.len > 0:
    r["recipients"] = %recipients.mapIt(hexOf(it))
  c.submitted(c.prover.submit(r), fund = false)

proc nextJson(next: MsigPrivate, withPre: bool): JsonNode =
  result = %*{"gms": hexOf(next.gms), "createKey": hexOf(next.createKey),
              "feeNote": (if next.feeNote.len > 0: %hexOf(next.feeNote) else: newJNull())}
  if withPre: result["pre"] = (if next.note.len > 0: %hexOf(next.note) else: newJNull())

proc sendRotate*(c: MsigPrivate, op: seq[byte], next: MsigPrivate = nil): MsigSent =
  ## D19: an approved Rotate (an Execute or ExecuteQueued, borsh), proved with the prover's
  ## `rotate` mode: unless the successor's fee account already holds the old one's balance (a
  ## retry), the old fee account is swept into it first, in a transaction of its own. `next` is
  ## the successor's seam; by default `successorFor` the create key the Rotate names.
  if c.note.len == 0: return MsigSent(ok: false, error: "the multisig is not created yet")
  var nx = next
  if nx == nil:
    try:
      let ins = decodeInstruction(op)
      if ins.kind notin {ikExecute, ikExecuteQueued} or ins.proposal.action.kind != akRotate:
        return MsigSent(ok: false, error: "not an execution of a rotation")
      if c.successorFor == nil: return MsigSent(ok: false, error: "this client holds no successor for the rotation")
      nx = c.successorFor(ins.proposal.action.successorKey)
    except CatchableError as e: return MsigSent(ok: false, error: e.msg)
  var r = c.request("rotate")
  r["op"] = %hexOf(op)
  r["next"] = nextJson(nx, withPre = false)
  let a = c.prover.submit(r)
  if a.hasKey("error"): return MsigSent(ok: false, error: a{"error"}.getStr() & ": " & a{"detail"}.getStr())
  let id = "job:" & a{"job"}.getStr()
  c.jobs[id] = PrivJob(n: c.noteN + 1, feeN: c.feeNoteN + 1, rotate: true, next: nx)
  MsigSent(ok: true, hash: id)

proc sweepTo*(c: MsigPrivate, next: MsigPrivate): MsigSent =
  ## D19: whatever reached this RETIRED multisig since its rotation (a deposit proved into its
  ## note, or a payment to its address from outside, collected from the room's cursor) forwarded
  ## to its successor `next`, the fee from the successor's fee account. With nothing there the
  ## prover proves nothing, and the job fails "nothing-to-sweep".
  if c.note.len == 0 or next.note.len == 0 or next.feeNote.len == 0:
    return MsigSent(ok: false, error: "the room carries no note of the retired vault or of its successor yet")
  var r = c.request("sweep")
  r["feeNote"] = newJNull()
  r["collectFrom"] = %(if c.inboundCursor.len > 0: c.inboundCursor else: "0")
  r["next"] = nextJson(next, withPre = true)
  let a = c.prover.submit(r)
  if a.hasKey("error"): return MsigSent(ok: false, error: a{"error"}.getStr() & ": " & a{"detail"}.getStr())
  let id = "job:" & a{"job"}.getStr()
  c.jobs[id] = PrivJob(n: c.noteN + 1, feeN: c.feeNoteN, sweep: true, next: next)
  MsigSent(ok: true, hash: id)

proc recover*(c: MsigPrivate, fromBlock = 1'u64): MsigSent =
  ## Read the newest note from the chain, for when the member whose transaction landed went
  ## away before sealing its note into the room (exo-abc): the prover decrypts every private
  ## action from `fromBlock` on with the group's viewing key. Followed like any job; once done
  ## its note becomes the state and `onNote` hands it to the room. Sends nothing.
  var r = c.request("scan")
  r["from"] = % $fromBlock
  let a = c.prover.submit(r)
  if a.hasKey("error"): return MsigSent(ok: false, error: a{"error"}.getStr() & ": " & a{"detail"}.getStr())
  let id = "job:" & a{"job"}.getStr()
  c.jobs[id] = PrivJob(n: c.noteN + 1, feeN: c.feeNoteN + 1, scan: true)
  MsigSent(ok: true, hash: id)

proc payerCovers(c: MsigPrivate, amount: UInt128): string =
  ## "" when this member's public account holds `amount`; else why not. Checked before proving:
  ## a proof over funds that are not there fails minutes later, once the job runs.
  try:
    let bal = c.account(c.payer()).balance
    if bal < amount: return "your LEZ account holds " & $bal & ", less than " & $amount
  except CatchableError as e: return "could not read your LEZ account: " & e.msg
  ""

proc fund*(c: MsigPrivate, amount: UInt128): MsigSent =
  ## A deposit into the vault from this member's own public LEZ account.
  if c.note.len == 0: return MsigSent(ok: false, error: "the multisig is not created yet")
  let short = c.payerCovers(amount)
  if short.len > 0: return MsigSent(ok: false, error: short)
  var r = c.request("fund")
  var nonce: UInt128
  try: nonce = c.payerFields(r)
  except CatchableError as e: return MsigSent(ok: false, error: "could not read the payer's nonce: " & e.msg)
  r["amount"] = % $amount
  c.submitted(c.prover.submit(r), fund = true, payerNonce = nonce)

proc topUp*(c: MsigPrivate, amount: UInt128): MsigSent =
  ## A top-up of the group's fee account (v0.4, D17) from this member's own public LEZ account:
  ## proved by the prover, signed in the keystore, sent by the prover. The fee account receives all
  ## of `amount`; on LEZ v0.4.1 this member pays the transaction's fee publicly, beside it.
  # LEZ v0.4.1: the depositor also pays this transaction's fee publicly (a fee account with no
  # note cannot pay it in the proof), at most topUpFeeBound: the declared cap never exceeds it
  var need = amount
  try:
    let line = c.zoneLine()
    refuseRc3(line)
    if line == LineV04:
      let f = c.rpc.feeCeilings()
      need = amount + topUpFeeBound(f.exec, f.stor)
  except CatchableError as e: return MsigSent(ok: false, error: "could not read the zone: " & e.msg)
  let short = c.payerCovers(need)
  if short.len > 0: return MsigSent(ok: false, error: short)
  var r = c.request("topup")
  var nonce: UInt128
  try: nonce = c.payerFields(r)
  except CatchableError as e: return MsigSent(ok: false, error: "could not read the payer's nonce: " & e.msg)
  r["amount"] = % $amount
  c.submitted(c.prover.submit(r), fund = true, topUp = true, payerNonce = nonce)

method sendMsig*(c: MsigPrivate, shards: seq[LezShard], instruction: seq[byte]): MsigSent =
  MsigSent(ok: false, error: "a private multisig sends through its prover (sendOp)")

proc failure*(c: MsigPrivate, hash: string): string =
  ## Why a job failed ("" while it has not): the program's refusal at proving time, or the
  ## sequencer's.
  c.jobs.getOrDefault(hash).failed

proc txHashOf*(c: MsigPrivate, hash: string): string = c.jobs.getOrDefault(hash).txHash

method included*(c: MsigPrivate, hash: string): bool =
  ## A job counts as included once its transaction is, or once it failed (the caller asks
  ## `failure`, and judges the rest by the state it reads, as for a public transaction).
  if not hash.startsWith("job:"): return procCall MsigLive(c).included(hash)
  if hash notin c.jobs: return false
  var j = c.jobs[hash]
  if j.failed.len > 0 or (j.scan and j.applied): return true
  if j.txHash.len == 0:
    let id = hash[4 .. ^1]
    let a = c.prover.job(id)
    case a{"state"}.getStr()
    of "proving": return false
    of "done":
      j.post = unz(a{"post"}.getStr())
      j.feePost = unz(a{"feePost"}.getStr())
      j.cursor = a{"inboundNext"}.getStr()
      j.succPost = unz(a{"successorPost"}.getStr())
      j.oldFeePost = unz(a{"feeSweep"}{"oldFeePost"}.getStr())
      if j.scan:
        # nothing was sent: the note the chain holds, or none newer than the room's
        c.prover.forget(id)
        j.applied = true
        c.jobs[hash] = j
        # the deposits' cursor, read from the chain with the notes (v0.4)
        if j.cursor.len > 0: c.inboundCursor = j.cursor
        if a{"found"}.getBool() and j.post.len > 0 and j.post != c.note:
          c.learn(max(j.n, c.noteN + 1), j.post, j.cursor)
          if c.onNote != nil: c.onNote(c.noteN, j.post, a{"hash"}.getStr())
        if a{"feeFound"}.getBool() and j.feePost.len > 0 and j.feePost != c.feeNote:
          c.learnFee(max(j.feeN, c.feeNoteN + 1), j.feePost)
          if c.onFeeNote != nil: c.onFeeNote(c.feeNoteN, j.feePost, a{"hash"}.getStr())
        return true
      if j.fund:
        var h: array[32, byte]
        let sign = unz(a{"sign"}.getStr())
        if sign.len != 32:
          j.failed = "the prover gave no message to sign"
        else:
          for i in 0 ..< 32: h[i] = sign[i]
          # LEZ v0.4.1: the payer's witness entry at the nonce the request named; v0.3: (signature, key)
          let w =
            if c.zoneLine() == LineV04:
              %*{"authData": hexOf(c.ks.lezMemberAuth04(c.payerLabel, j.payerNonce, h)),
                 "next": hexOf(c.ks.lezMemberKeyState04(c.payerLabel, j.payerNonce + 1.u128))}
            else:
              %*{"signature": hexOf(c.ks.lezMemberSign(c.payerLabel, h)), "publicKey": hexOf(c.ks.lezMemberKey(c.payerLabel))}
          let sent = c.prover.send(%*{"rpc": c.rpcUrl, "message": a["message"], "proof": a["proof"], "witnesses": [w]})
          if sent.hasKey("error"): j.failed = sent{"error"}.getStr() & ": " & sent{"detail"}.getStr()
          else: j.txHash = sent{"hash"}.getStr()
      else:
        j.txHash = a{"hash"}.getStr()
      c.prover.forget(id)
    else:
      j.failed = a{"error"}.getStr("failed") & ": " & a{"detail"}.getStr()
      if j.sweep and a{"inboundNext"}.getStr().len > 0:
        # nothing to sweep: the deposits' stream was read up to here
        c.inboundCursor = a{"inboundNext"}.getStr()
      if j.rotate and a{"feeSweep"} != nil and a{"feeSweep"}.kind == JObject and a{"feeSweep"}{"included"}.getBool(false) and
         not j.feeSwept:
        # D19: the fee sweep landed (the zone included it; one only sent may never land, and its
        # notes are not learned) and the Rotate did not: the successor's fee account holds the
        # old one's balance, so its note goes to the members who stay (a retry pays from it), and
        # the old fee account's to the multisig's members now (it is still active)
        j.feeSwept = true
        let sw = a["feeSweep"]
        let (old, succ) = (unz(sw{"oldFeePost"}.getStr()), unz(sw{"feePost"}.getStr()))
        if succ.len > 0 and j.next != nil:
          j.next.learnFee(j.next.feeNoteN + 1, succ)
          if j.next.onFeeNote != nil: j.next.onFeeNote(j.next.feeNoteN, succ, sw{"hash"}.getStr())
        if old.len > 0:
          c.learnFee(j.feeN, old)
          if c.onFeeNote != nil: c.onFeeNote(c.feeNoteN, old, sw{"hash"}.getStr())
      c.prover.forget(id)
    c.jobs[hash] = j
    if j.failed.len > 0: return true
  var known = false
  try: known = c.rpc.getTransaction(j.txHash).known
  except CatchableError: return false
  if not known: return false
  if not j.applied:
    j.applied = true
    c.jobs[hash] = j
    if j.rotate:
      # D19: the successor's first notes to its own seam (sealed to the members who stay), this
      # account's retired note and swept fee note to onRetired, never to the member who left
      let nx = j.next
      nx.learn(nx.noteN + 1, j.succPost)
      if nx.onNote != nil: nx.onNote(nx.noteN, j.succPost, j.txHash)
      nx.learnFee(nx.feeNoteN + 1, j.feePost)
      if nx.onFeeNote != nil: nx.onFeeNote(nx.feeNoteN, j.feePost, j.txHash)
      c.learn(j.n, j.post, j.cursor)
      if j.oldFeePost.len > 0: c.learnFee(j.feeN, j.oldFeePost)
      if c.onRetired != nil: c.onRetired(j.n, j.post, (if j.oldFeePost.len > 0: j.feeN else: -1), j.oldFeePost, j.txHash)
      return true
    if j.sweep:
      # D19: the retired vault's new note to its members now (those who stayed), the successor's
      # new notes to its own seam
      let nx = j.next
      c.learn(j.n, j.post, j.cursor)
      if c.onNote != nil: c.onNote(j.n, j.post, j.txHash)
      nx.learn(nx.noteN + 1, j.succPost)
      if nx.onNote != nil: nx.onNote(nx.noteN, j.succPost, j.txHash)
      nx.learnFee(nx.feeNoteN + 1, j.feePost)
      if nx.onFeeNote != nil: nx.onFeeNote(nx.feeNoteN, j.feePost, j.txHash)
      return true
    if not j.topUp:
      c.learn(j.n, j.post, j.cursor)
      if c.onNote != nil: c.onNote(j.n, j.post, j.txHash)
    if j.feePost.len > 0:
      c.learnFee(j.feeN, j.feePost)
      if c.onFeeNote != nil: c.onFeeNote(j.feeN, j.feePost, j.txHash)
  true
