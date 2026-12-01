## Removing a member from a PRIVATE lez-msig rotates it (D19, exo-3dc; docs/design/lez-msig.md §7
## "D19 in detail" and §8). The group secret cannot be revoked, so a member who leaves would keep
## reading the multisig and could stall it. On a LEZ v0.4 program that can rotate, the approval
## that removes them also retires the vault and hands its configuration, and its whole balance, to
## a successor at a new private PDA under a new group secret, in one transaction. What the room
## does around that transaction:
##   * proposing (`proposeRotation`): the proposer's client draws the successor's create key ck'
##     and group secret GMS', seals GMS' to the members who stay and to no one else (never to the
##     member who leaves, never to the program), derives the successor A' from (program, ck', GMS')
##     through the prover, records it (`lmsig/<ck>/rotate/<ck'>`, msig_room), then proposes the
##     Rotate. Proposing is the proposer's own approval;
##   * approving (`successorRefusal`, the driver's `successorCheck`): every approver's client who
##     stays re-derives A' from the GMS' sealed to it, and refuses to sign unless it is the one the
##     proposal names, the record agrees, and the secret was sealed to exactly the members who stay
##     (invariant 1: re-derive, refuse on mismatch). The member who leaves holds no copy, so their
##     client checks the record and the seals only, and may approve their own removal. The program cannot check this: an A' only its
##     proposer could derive would hand the vault to an account no one else could operate;
##   * after it lands (`publishRetired`, `successorAccount`): the retired note and the swept fee
##     note go to the members who stay, the successor's first notes too (its own seam), and the
##     successor is disclosed as the room's account, carrying the old create key in its lineage
##     (its members' approval keys were made under it). The room's change fold applies the
##     rotation's changes like a config change's, so the member who left is re-keyed out of the
##     room (msig_members.msigRemovalsDue, F-16), and the old account stays, read-only, retired;
##   * late deposits (`sweepSteward`): what reaches the retired vault later is swept forward by one
##     client of the members who stay.
## Pure functions of the room's authentic events, except the publishes (invariant 4).

import std/[json, strutils, tables, sequtils, options, sysrand, algorithm]
import ../log/log
import ../crypto/keystore
import ../crypto/binding
import ../lez/msig
import ../drivers/lez_msig
import ./session
import ./authorship
import ./accounts
import ./msig_room
import ./msig_members
import ./intent_events

type
  SuccessorDerive* = proc(gms, createKey: seq[byte]): seq[byte] {.closure.}
    ## the account a group secret and create key derive at the multisig's program (the prover's
    ## derive): only a holder of the secret can compute it

proc unhx(s: string): seq[byte] =
  var h = s.strip().toLowerAscii()
  if h.startsWith("0x"): h = h[2 .. ^1]
  for i in 0 ..< h.len div 2: result.add byte(parseHexInt(h[2*i .. 2*i+1]))

proc rotationChanges*(removed: seq[seq[byte]], threshold = 0'u32): seq[MsigChange] =
  ## "Remove these members", and optionally a new threshold, as the rotation's changes.
  for k in removed: result.add MsigChange(kind: ccRemoveMember, removed: k)
  if threshold > 0: result.add MsigChange(kind: ccSetThreshold, threshold: threshold)

proc rotationThreshold*(config: MsigConfig, removed: seq[seq[byte]], asked = 0'u32): tuple[threshold: uint32, lowered: bool] =
  ## The threshold a rotation that removes `removed` sets: `asked` when the person chose one; else
  ## 0 (kept as it is) while the approvers who stay still weigh enough, and otherwise their whole
  ## weight, the most that fits (`lowered`): a 2-of-2 removing one becomes a 1-of-1, never a
  ## rotation the program refuses.
  if asked > 0: return (asked, false)
  let stay = config.members.filterIt(it.key notin removed)
  let w = approvalWeight(config, stay.mapIt(it.key))
  if config.threshold > w: (w, true) else: (0'u32, false)

proc recordFor*(events: seq[Event], room: string, a: LezMsigAccount, newConfig: MsigConfig,
                author, createKey, successor: string): MsigRotation =
  ## The successor's record: who stays (each by the room identity their approval key is bound to,
  ## with that key), who leaves. Raises when a member who stays is bound to no one in the room:
  ## the new group secret could not reach them.
  result = MsigRotation(parent: hexOf(a.createKey), createKey: createKey, author: author, successor: successor)
  for m in newConfig.members:
    let who = keyOwner(events, room, m.key)
    if who.len == 0:
      raise newException(ValueError, "member key " & hexOf(m.key)[0 ..< 8] &
                         "… is bound to no one in this room: the new group secret could not reach them")
    if who notin result.members:
      result.members.add who
      result.keys[who] = hexOf(m.key)
  for m in a.config.members:
    if newConfig.memberOf(m.key).isNone:
      let who = keyOwner(events, room, m.key)
      if who.len > 0 and who notin result.members and who notin result.removed: result.removed.add who

proc proposeRotation*(s: CoordinationSession, ks: Keystore, driverFor: DriverFor, policy: string,
                      d: LezMsigDriver, st: MsigState, changes: seq[MsigChange], expiresMs: uint64,
                      nowSec: int64, msgSeq: uint64, bindingCtx: LinkContext, derive: SuccessorDerive):
                      tuple[intentId, approval, createKey, successor: string] =
  ## Propose a rotation of the room's private multisig `d` (D19): fresh ck' and GMS', GMS' sealed to
  ## the members who stay and to them only, A' derived from it, the successor recorded, then the
  ## Rotate proposed (and so approved by its proposer, whose own client runs the same check every
  ## approver runs). Raises on a public multisig, on changes the program would refuse, and when
  ## the proposer would leave: whoever proposes draws the new secret, so they must be staying.
  if not d.account.private:
    raise newException(ValueError, "a rotation is for a private multisig: a public one removes a member with a config change")
  let newConfig = applyChanges(st.config, changes)
  let me = memberId(ks)
  let mine = ks.lezMemberKey(myMsigLabel(ks, d.account))
  if newConfig.memberOf(mine).isNone:
    raise newException(ValueError, "you would leave the multisig: another member proposes your removal, so that the " &
                                   "new group secret is drawn by someone who stays")
  var ck2 = newSeq[byte](32)
  var gms2 = newSeq[byte](32)
  if not urandom(ck2) or not urandom(gms2): raise newException(OSError, "no randomness for a successor")
  let successor = derive(gms2, ck2)
  if successor.len != 32: raise newException(ValueError, "the prover derived no successor")
  let events = s.roomEvents()
  let rec = recordFor(events, s.topic, LezMsigAccount(createKey: d.account.createKey, config: st.config,
                                                      address: d.account.address),
                      newConfig, me, hexOf(ck2), hexOf(successor))
  if me notin rec.members: raise newException(ValueError, "your approval key is not bound to you in this room")
  s.publishAuthored(ks, rotationEvent(rec))
  # GMS' to the members who stay, each sealed to their room identity; nobody else gets a copy
  for who in rec.members:
    s.sealGroupSecretTo(ks, rec.createKey, gms2, who)
  let p = newMsigProposal(s.roomEvents(), ks, d, st,
                          MsigAction(kind: akRotate, successorKey: ck2, successor: successor, changes: changes), expiresMs)
  let (id, approval) = liveMsigPropose(s, ks, driverFor, policy, d, p, nowSec, msgSeq, bindingCtx)
  # the proposer's own client checks the successor as every approver's does: a refusal proposes nothing
  if id.startsWith("refused") or id in ["unsupported-driver", "expired-duplicate"]: raise newException(ValueError, id)
  (id, approval, rec.createKey, rec.successor)

proc successorRefusal*(events: seq[Event], ks: Keystore, room: string, a: LezMsigAccount, p: MsigProposal,
                       derive: SuccessorDerive): string =
  ## Before THIS member signs a Rotate (D19): "" when the successor it names is the one this
  ## member's client derives from the new group secret sealed to it, the proposer's record names
  ## that successor and exactly the members the rotation leaves, and that secret was sealed to
  ## exactly them; else why not. Invariant 1: the client re-derives, and refuses on mismatch.
  if p.action.kind != akRotate: return ""
  if not a.private: return "a rotation is for a private multisig"
  let ck = hexOf(a.createKey)
  let ck2 = hexOf(p.action.successorKey)
  var rec: Option[MsigRotation]
  for r in rotationRecords(events):
    if r.parent == ck and r.createKey == ck2: rec = some(r)
  if rec.isNone: return "the room holds no record of this rotation's successor (" & ck2[0 ..< 8] & "…)"
  let r = rec.get
  if r.successor != hexOf(p.action.successor):
    return "the room's record names another successor than the proposal"
  var newConfig: MsigConfig
  try: newConfig = applyChanges(a.config, p.action.changes)
  except ValueError as e: return "the rotation's changes leave no valid configuration: " & e.msg
  # the record names exactly the members who stay, each by the key the new configuration holds
  var keys: seq[string]
  for m in newConfig.members: keys.add hexOf(m.key)
  var recKeys: seq[string]
  for who in r.members:
    let k = r.keys.getOrDefault(who, "")
    if keyOwner(events, room, unhx(k)) != who:
      return "the record binds a key to " & who[0 ..< 8] & "… that the room does not"
    recKeys.add k
  if sorted(keys) != sorted(recKeys): return "the record's members are not the ones the rotation leaves"
  if keyOwner(events, room, p.proposer) != r.author: return "the record was not written by the rotation's proposer"
  # the new secret went to exactly the members who stay: no copy to anyone else. Only the
  # proposer's seals count, as only theirs open (groupSecretOf): a seal anyone else publishes
  # under the successor's key carries a secret of their own, and blocks nothing
  var sealedTo: seq[string]
  for e in events:
    let k = e.key.split('/')
    if k.len == 4 and k[0] == "lmsig" and k[1] == ck2 and k[2] == "gms":
      var author = ""
      try: author = parseJson(e.value){"author"}.getStr().toLowerAscii()
      except CatchableError: discard
      if author == r.author: sealedTo.add k[3].toLowerAscii()
  for who in sealedTo:
    if who notin r.members: return "the successor's group secret was sealed to someone who does not stay (" & who[0 ..< 8] & "…)"
  for who in r.members:
    if who notin sealedTo: return "the successor's group secret was not sealed to " & who[0 ..< 8] & "…, who stays"
  # a member the rotation removes holds no copy of the new secret, so cannot derive the successor;
  # the members who stay can, and each checks before signing (the proposer first, by proposing),
  # so the one who leaves may approve their own removal: a 2-of-2 can then remove one
  let mine = ks.lezMemberKey(myMsigLabel(ks, a))
  if p.action.changes.anyIt(it.kind == ccRemoveMember and it.removed == mine): return ""
  let gms2 = groupSecretOf(events, ks, room, ck2)
  if gms2.isNone: return "you hold no copy of the successor's group secret: only the members who stay can check it"
  var derived: seq[byte]
  try: derived = derive(gms2.get, p.action.successorKey)
  except CatchableError as e: return "could not derive the successor: " & e.msg
  if derived != p.action.successor:
    return "the successor does not derive from the group secret sealed to you: refusing to sign (invariant 1)"
  ""

proc successorAccount*(rot: MsigRotation, old: LezMsigAccount, st: MsigState): LezMsigAccount =
  ## The successor as the room discloses it once the rotation lands: its own create key, the state
  ## the handover wrote, and the old create key in its lineage (its members' keys were made there).
  LezMsigAccount(chain: old.chain, program: old.program, createKey: unhx(rot.createKey), zone: old.zone,
                 address: unhx(rot.successor), accountId: old.chain & ":" & rot.successor, epoch: st.epoch,
                 config: st.config, private: true, lineage: @[old.createKey] & old.lineage)

proc successorDisclosure*(a: LezMsigAccount, label = ""): RoomAccount =
  RoomAccount(family: LezMsigFamily, chain: a.chain, address: hexOf(a.address),
              label: (if label.len > 0: label else: "private lez-msig " & hexOf(a.createKey)[0 ..< 8]),
              signers: a.config.members.mapIt(hexOf(it.key)), threshold: int(a.config.threshold),
              config: configJsonOf(a))

proc publishRetired*(s: CoordinationSession, ks: Keystore, rot: MsigRotation, n: int, retired: seq[byte],
                     feeN: int, feeNote: seq[byte], hash: string, cursor = "") =
  ## Once the rotation lands: the old account's retired note, and its swept fee account's note,
  ## sealed to the members who stay. The member who left gets neither: they may keep what they
  ## already read, read-only, and nothing after. `cursor` is the retired vault's deposits' cursor
  ## (v0.4): a sweep of late deposits collects from there, whichever member who stayed sends it.
  for who in rot.members:
    s.sealNoteTo(ks, rot.parent, n, retired, hash, who, cursor = cursor)
    if feeN >= 0 and feeNote.len > 0: s.sealNoteTo(ks, rot.parent, feeN, feeNote, hash, who, kind = "feenote")

proc retiredAccounts*(events: seq[Event], room: string): seq[tuple[account: LezMsigAccount, rot: MsigRotation]] =
  ## Every disclosed private lez-msig the room saw rotate, with its successor's record.
  for ra in reduceAccounts(events):
    if ra.family notin [LezMsigFamily, LezMsigPrivateFamily]: continue
    let (ok, a, _) = lezMsigAccountOf(ra.chain, ra.address, ra.config)
    if not ok or not a.private: continue
    let r = rotationOf(events, room, a)
    if r.isSome: result.add (a, r.get.rot)

proc successorDisclosuresDue*(events: seq[Event], ks: Keystore, room: string): seq[RoomAccount] =
  ## D19: the successors THIS member's client discloses now. For each disclosed private lez-msig a
  ## rotation retired (the room saw it final, or the newest note of it this member reads is the
  ## retired record naming that successor), whose successor is not disclosed yet, when this
  ## member stayed and reads the successor's first note. Any member who stayed may do it, on every
  ## tick, so neither a note that arrives late nor a client that restarted loses it; a disclosure
  ## already in the room makes it nothing (two that race fold as one account disclosed by both).
  let me = memberId(ks)
  let accts = reduceAccounts(events)
  let disclosed = accts.mapIt(it.address.toLowerAscii())
  let recs = rotationRecords(events)
  for ra in accts:
    if ra.family notin [LezMsigFamily, LezMsigPrivateFamily]: continue
    let (ok, a, _) = lezMsigAccountOf(ra.chain, ra.address, ra.config)
    if not ok or not a.private: continue
    let ck = hexOf(a.createKey)
    for rec in recs:
      if rec.parent != ck or me notin rec.members or rec.successor in disclosed: continue
      var rotated = false
      let fin = rotationOf(events, room, a)
      if fin.isSome: rotated = fin.get.rot.createKey == rec.createKey
      else:
        let ln = latestNote(events, ks, room, ck, rec.members)
        if ln.found:
          try:
            let rt = noteRetired(decodeNote(ln.note), a.program)
            rotated = rt.isSome and hexOf(rt.get.successor) == rec.successor
          except CatchableError: discard
      if not rotated: continue
      let sn = latestNote(events, ks, room, rec.createKey)
      if not sn.found: continue
      var st: Option[MsigState]
      try: st = noteState(decodeNote(sn.note), a.program)
      except CatchableError: continue
      if st.isNone: continue
      result.add successorDisclosure(successorAccount(rec, a, st.get), ra.label)

proc sweepSteward*(rot: MsigRotation): string =
  ## The client that watches a retired vault for late deposits and sweeps them: the lowest room
  ## identity of the members who stay (any of them may sweep by hand; only one can land).
  if rot.members.len > 0: sorted(rot.members)[0] else: ""

proc retiredJson*(a: LezMsigAccount, rot: MsigRotation, events: seq[Event]): JsonNode =
  ## What the room shows of a retired multisig: read-only, and where it went.
  var succ = ""
  for ra in reduceAccounts(events):
    if ra.address.toLowerAscii() == rot.successor: succ = ra.id
  %*{"retired": true, "successor": rot.successor, "successorAccount": succ, "successorCreateKey": rot.createKey,
     "removed": rot.removed, "stayed": rot.members}
