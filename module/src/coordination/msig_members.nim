## A lez-msig's members, as the room follows them across config changes (exo-0d3.13,
## docs/design/lez-msig.md §8 step 5; RFP-005 F.5, R.2, Coordination Architecture).
##
## The program holds the member set; the room holds its own (who reads it) and its own copy of
## the config (what the driver counts approvals against). Both must follow every config change
## the program executes:
##   * lezMsigNow — the account's config after the config changes the room saw execute: the
##     disclosed config, then each final config proposal for the multisig, applied as the
##     program applies it (applyChanges), one epoch each. So an added member's approval counts
##     in the room and a removed member's no longer does, without anyone re-disclosing;
##   * reconcileLezMsig — every lez-msig account in the room, rewritten to its config now;
##   * keyOwner — the room member an approval key belongs to: the one whose ceremony join
##     proved it, or who shared it as an account of their own (exo-1f9);
##   * msigRemovalsDue — the room-side removals THIS member's client owes: a member the
##     program no longer holds in any lez-msig of the room, who still holds the room's key.
##     One client does it, so the room re-keys once (CoordinationSession.expel): the removal's
##     proposer, or, when they removed themselves, the lowest remaining member;
##   * memberIdsNow — the room identities a private multisig's notes and group secret go to;
##   * rotationOf — D19: the rotation that retired a private multisig, its changes applied here
##     like a config change's (so its removed member is re-keyed out of the room the same way);
##   * msigContext / msigContextDue / shareMsigContext — exo-5a52: a member added who joined the
##     room after the multisig was made holds none of the epochs its record was sealed in (F-16).
##     The add's proposer's client re-sends that record under the room's current key, once: each
##     event the room already holds, unchanged and still signed by its own author. A deliberate
##     disclosure by a member, to a member the multisig itself just admitted (invariant 7 holds:
##     the joiner still reads no epoch before its own, only what a member chose to send again).
##
## A change is applied when its proposal names the epoch the fold has reached, or an earlier
## one no older than the disclosure (a queued change executes after its epoch: the R.2
## cutoff is the queue). The room's view is advisory: settlement re-reads the chain, and the
## program's check is the only one that counts. A change made outside this room leaves the
## room's copy behind until someone discloses the account again.
## Pure functions of the event set (invariant 4).

import std/[json, strutils, sequtils, tables, options, algorithm]
import ../log/log
import ../crypto/keystore
import ../crypto/curve25519
import ./session
import ./authorship
import ../drivers/lez_msig
import ../lez/msig
import ./accounts
import ./msig_room
import ./member_accounts
import ./intent_events

type
  AppliedChange* = object
    intent*: string
    proposer*: string             ## room identity (hex), "" when unattributed
    changes*: seq[MsigChange]

proc finalConfigChanges(events: seq[Event], multisig: seq[byte]): seq[tuple[intent, proposer: string, p: MsigProposal]] =
  ## The final config proposals for this multisig, in canonical order of their final events.
  var proposal = initTable[string, MsigProposal]()
  var proposer = initTable[string, string]()
  for e in events:
    let k = e.key.split('/')
    if k.len == 3 and k[0] == "intent" and k[2] == "propose":
      try:
        let eff = effectFromJson(e.value)
        if eff.schemaId != LezMsigSchema: continue
        let p = proposalOf(eff)
        # a rotation applies its changes as a config change does, then retires the multisig (D19)
        if p.multisig == multisig and p.action.kind in {akConfig, akRotate}: proposal[k[1]] = p
      except CatchableError: discard
    elif k.len == 4 and k[0] == "intent" and k[2] == "proposer" and k[1] notin proposer:
      proposer[k[1]] = k[3].toLowerAscii()
  var seen: seq[string]
  for e in canonicalOrder(events):
    let k = e.key.split('/')
    if k.len == 3 and k[0] == "intent" and k[2] == "final" and k[1] in proposal and k[1] notin seen:
      seen.add k[1]
      result.add (k[1], proposer.getOrDefault(k[1], ""), proposal[k[1]])

proc lezMsigNow*(events: seq[Event], a: LezMsigAccount): tuple[account: LezMsigAccount, applied: seq[AppliedChange]] =
  ## The account with every config change the room saw execute applied, and those changes.
  result.account = a
  var pending = finalConfigChanges(events, a.address)
  while true:
    var hit = -1
    for i, x in pending:
      if x.p.epoch > result.account.epoch or x.p.epoch < a.epoch: continue
      try:
        result.account.config = applyChanges(result.account.config, x.p.action.changes)
        hit = i
        break
      except ValueError: discard
    if hit < 0: break
    let x = pending[hit]
    inc result.account.epoch
    result.applied.add AppliedChange(intent: x.intent, proposer: x.proposer, changes: x.p.action.changes)
    pending.delete(hit)

proc rotationOf*(events: seq[Event], room: string, a: LezMsigAccount): Option[tuple[intent: string, rot: MsigRotation]] =
  ## D19 (exo-3dc): the rotation that retired this multisig, once the room saw it reach final, with
  ## the successor its proposer recorded. None while it is active.
  for x in finalConfigChanges(events, a.address):
    if x.p.action.kind != akRotate: continue
    for r in rotationRecords(events):
      if r.parent == hexOf(a.createKey) and r.createKey == hexOf(x.p.action.successorKey) and
         r.successor == hexOf(x.p.action.successor):
        return some((x.intent, r))

proc isLezMsig(a: RoomAccount): bool = a.family in [LezMsigFamily, LezMsigPrivateFamily]

proc reconcileLezMsig*(events: seq[Event], accounts: seq[RoomAccount]): seq[RoomAccount] =
  ## The room's accounts, each lez-msig one carrying its config now (signers, k, config).
  for ra in accounts:
    var r = ra
    if ra.isLezMsig:
      let (ok, acct, _) = lezMsigAccountOf(ra.chain, ra.address, ra.config)
      if ok:
        let now = lezMsigNow(events, acct).account
        if now.epoch != acct.epoch:
          r.config = configJsonOf(now)
          r.signers = now.config.members.mapIt(hexOf(it.key))
          r.threshold = int(now.config.threshold)
    result.add r

proc keyOwner*(events: seq[Event], room: string, key: seq[byte]): string =
  ## The room member this approval key belongs to, "" when none: proved at a ceremony join,
  ## or shared by them as an account of their own.
  let k = hexOf(key)
  for c in ceremonies(events, room):
    for id, ck in c.keys:
      if ck == k: return id
  for m in memberAccounts(events, room):
    if hexOf(m.key) == k: return m.member
  ""

proc memberIdsNow*(events: seq[Event], room: string, a: LezMsigAccount): seq[string] =
  ## The room identities of the multisig's members now, in config order; a member whose key
  ## no one in the room owns is left out.
  for m in lezMsigNow(events, a).account.config.members:
    let who = keyOwner(events, room, m.key)
    if who.len > 0 and who notin result: result.add who

proc lezMsigAccounts(events: seq[Event]): seq[LezMsigAccount] =
  for ra in reduceAccounts(events):
    if ra.isLezMsig:
      let (ok, acct, _) = lezMsigAccountOf(ra.chain, ra.address, ra.config)
      if ok: result.add acct

proc msigRemovalsDue*(events: seq[Event], room: string, holders: seq[string], me: string): seq[(string, string)] =
  ## (member, intent) for each member a config change removed from a lez-msig of this room,
  ## who is a member of no lez-msig here now and still among `holders` (the room's current
  ## key holders, identity hex), when THIS member's client is the one to re-key them out.
  ## One entry per member, naming the first removal that made them due.
  let mine = me.toLowerAscii()
  let held = holders.mapIt(it.toLowerAscii())
  let accts = lezMsigAccounts(events)
  var stillIn: seq[string]
  for a in accts: stillIn.add memberIdsNow(events, room, a)
  for a in accts:
    let current = sorted(memberIdsNow(events, room, a).filterIt(it in held))
    for x in lezMsigNow(events, a).applied:
      for ch in x.changes:
        if ch.kind != ccRemoveMember: continue
        let who = keyOwner(events, room, ch.removed)
        if who.len == 0 or who notin held or who in stillIn: continue
        let actor = (if x.proposer.len > 0 and x.proposer != who: x.proposer
                     elif current.len > 0: current[0]
                     else: "")
        if actor == mine and not result.anyIt(it[0] == who): result.add (who, x.intent)

proc addsOwed(events: seq[Event], room: string, a: LezMsigAccount, me: string,
               skip: seq[string]): seq[string] =
  ## The members added since the multisig was made, not in `skip`, whom THIS member's client
  ## owes a follow-up: the add's proposer's, or the lowest remaining member's when the proposer
  ## is gone or added themselves.
  let now = memberIdsNow(events, room, a)
  let mine = me.toLowerAscii()
  for x in lezMsigNow(events, a).applied:
    for ch in x.changes:
      if ch.kind != ccAddMember: continue
      let who = keyOwner(events, room, ch.member.key)
      if who.len == 0 or who in skip or who notin now or who in result: continue
      let others = sorted(now.filterIt(it != who))
      let actor = (if x.proposer in now and x.proposer != who: x.proposer
                   elif others.len > 0: others[0]
                   else: "")
      if actor == mine: result.add who

proc msigContextDue*(events: seq[Event], room: string, a: LezMsigAccount, me: string): seq[string] =
  ## The members added since the multisig was made whom THIS member's client owes its record
  ## (exo-5a52), the add's proposer's as for the group secret; once each: a member already
  ## sent it (`lmsig/<ck>/context/<who>`) is not owed it again.
  let ck = hexOf(a.createKey)
  var sent: seq[string]
  for e in events:
    let k = e.key.split('/')
    if k.len == 4 and k[0] == "lmsig" and k[1] == ck and k[2] == "context": sent.add k[3].toLowerAscii()
  addsOwed(events, room, a, me, sent)

proc msigContext*(events: seq[Event], room: string, a: LezMsigAccount): seq[Event] =
  ## What a member needs to read this multisig and act in it, as the room holds it (exo-5a52), in
  ## canonical order:
  ##   * its ceremony: the open, every proved approval key, and, for a successor (D19), the
  ##     rotation records and ceremonies it descends from;
  ##   * the account's disclosures;
  ##   * every account its members (invited or current) shared with the room, which may be
  ##     their approval key (exo-1f9), with any retraction;
  ##   * each config change or rotation of it, and each of its proposals not yet final, with
  ##     every event the room holds for that intent (so the new member sees what waits on them).
  ## Not its finished payments, and nothing sealed to another member (group secrets, notes).
  var cks = @[hexOf(a.createKey)]
  let rots = rotationRecords(events)
  var grew = true
  while grew:
    grew = false
    for r in rots:
      if r.createKey == cks[^1] and r.parent notin cks:
        cks.add r.parent
        grew = true
  var members = memberIdsNow(events, room, a)
  for ck in cks:
    let c = ceremonyOf(events, room, ck)
    if c.isSome:
      for m in c.get.members:
        if m notin members: members.add m
  let aid = accountId(a.chain, hexOf(a.address)).toLowerAscii()
  var proposals: seq[string]
  var isFinal: seq[string]
  for e in events:
    let k = e.key.split('/')
    if k.len == 3 and k[0] == "intent" and k[2] == "final": isFinal.add k[1]
  for e in events:
    let k = e.key.split('/')
    if k.len != 3 or k[0] != "intent" or k[2] != "propose": continue
    try:
      let eff = effectFromJson(e.value)
      if eff.schemaId != LezMsigSchema: continue
      let p = proposalOf(eff)
      if p.multisig == a.address and (p.action.kind in {akConfig, akRotate} or k[1] notin isFinal):
        proposals.add k[1]
    except CatchableError: discard
  for e in canonicalOrder(events):
    let k = e.key.split('/')
    if k.len < 3: continue
    let take =
      (k[0] == "lmsig" and k[1] in cks and k[2] in ["open", "key", "rotate"]) or
      (k[0] == "account" and k[1].toLowerAscii() == aid and k[2] == "disclose") or
      (k[0] == "member" and k[2] == "account" and k[1].toLowerAscii() in members) or
      (k[0] == "intent" and k[1] in proposals)
    if take: result.add e

proc shareMsigContext*(s: CoordinationSession, ks: Keystore, events: seq[Event], room: string,
                       a: LezMsigAccount, who: string): int =
  ## Send `who`, a member added since the multisig was made, its record (msigContext) under the
  ## room's current key: each event re-sealed as the room holds it, never re-signed. Then record
  ## that this member's client did, so it is sent once. The number of events sent.
  for e in msigContext(events, room, a):
    s.publish(e)
    inc result
  s.publishAuthored(ks, Event(key: "lmsig/" & hexOf(a.createKey) & "/context/" & who.toLowerAscii(),
    value: $(%*{"author": hexOf(ks.encIdentity().toBytes()), "events": result})))

proc gmsAddsDue*(events: seq[Event], room: string, a: LezMsigAccount, me: string): seq[string] =
  ## The members of a private multisig, added since it was created, who hold no sealed group
  ## secret yet and whom THIS member's client seals it to: the add's proposer, or the lowest
  ## remaining member when the proposer is gone.
  let c = ceremonyOf(events, room, hexOf(a.createKey))
  if c.isNone or not c.get.private: return
  var sealed: seq[string]
  for e in events:
    let k = e.key.split('/')
    if k.len == 4 and k[0] == "lmsig" and k[1] == c.get.createKey and k[2] == "gms": sealed.add k[3].toLowerAscii()
  addsOwed(events, room, a, me, sealed)

proc queuedProposers*(events: seq[Event], multisig: seq[byte]): Table[string, seq[byte]] =
  ## proposal id (hex) → the proposer's approval key, for every proposal in the room for this
  ## multisig. A queued action whose proposer the program no longer holds survives a removal
  ## (the R.2 cutoff is the queue); the room shows it so the current quorum can cancel it at
  ## once (cancels are never time-locked, design §5).
  for e in events:
    let k = e.key.split('/')
    if k.len != 3 or k[0] != "intent" or k[2] != "propose": continue
    try:
      let eff = effectFromJson(e.value)
      if eff.schemaId != LezMsigSchema: continue
      let p = proposalOf(eff)
      if p.multisig == multisig: result[hexOf(proposalId(p))] = p.proposer
    except CatchableError: discard

proc msigExecutedRemovals*(events: seq[Event], room: string): seq[string] =
  ## Every room member a lez-msig config change removed and no later one added back, who
  ## is a member of no lez-msig here now — whoever proposed it (exo-a16).
  var stillIn: seq[string]
  let accts = lezMsigAccounts(events)
  for a in accts: stillIn.add memberIdsNow(events, room, a)
  for a in accts:
    for x in lezMsigNow(events, a).applied:
      for ch in x.changes:
        if ch.kind == ccRemoveMember:
          let who = keyOwner(events, room, ch.removed)
          if who.len > 0 and who notin result: result.add who
        elif ch.kind == ccAddMember:
          let who = keyOwner(events, room, ch.member.key)
          result = result.filterIt(it != who)
  result = result.filterIt(it notin stillIn)
