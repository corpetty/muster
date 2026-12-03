## Which of this node's sends to try again, and when (exo-7a3.5). Pure: the transport
## (delivery.nim) feeds it each send's outcome and asks it what is due.
##
## Since delivery_module 0.4.0 (logos-delivery v0.40) a send the node refuses (not connected
## yet, rate-limited, its queue full) comes back as an error and is neither queued nor
## retried; delivery v0.3.x held such a message and retried it. A frame that never left is
## in no store, so no peer's catch-up can find it: muster tries it again itself, with
## backoff, a bounded number of times. A send that delivery accepted is done: whether peers
## receive it is the store's and the relay's business, not this one's. Resending is safe,
## since every receiver dedups a frame by its content address.

import std/[tables, algorithm]

const
  MaxAttempts* = 8          ## the first send and seven more
  FirstBackoffS* = 1.0      ## then doubled each time
  MaxBackoffS* = 30.0
  MaxAgeS* = 600.0          ## a frame still refused after ten minutes is given up

type
  PendingSend = object
    args: string            ## delivery's `send` arguments, as sent
    attempts: int           ## sends made so far
    firstAt: float
    dueAt: float            ## when to send again; 0 while one is in flight
  SendRetry* = object
    pending: Table[int, PendingSend]
    nextId: int
    givenUp*: int           ## frames dropped after MaxAttempts or MaxAgeS, for the debug log

proc backoffS*(attempts: int): float =
  ## The wait after the `attempts`-th refused send.
  min(MaxBackoffS, FirstBackoffS * float(1 shl max(0, min(attempts - 1, 16))))

proc sent*(r: var SendRetry, args: string, now: float): int =
  ## A first send is going out: its id, which its outcome names.
  inc r.nextId
  r.pending[r.nextId] = PendingSend(args: args, attempts: 1, firstAt: now)
  r.nextId

proc outcome*(r: var SendRetry, id: int, accepted: bool, now: float) =
  ## delivery answered a send: accepted ends it; refused schedules another, unless it has had
  ## its attempts or its time.
  if id notin r.pending: return
  if accepted:
    r.pending.del id
    return
  let p = r.pending[id]
  if p.attempts >= MaxAttempts or now - p.firstAt >= MaxAgeS:
    r.pending.del id
    inc r.givenUp
    return
  r.pending[id].dueAt = now + backoffS(p.attempts)

proc due*(r: var SendRetry, now: float): seq[(int, string)] =
  ## The sends to make again now, oldest first: each is marked in flight until its outcome.
  var ids: seq[int]
  for id, p in r.pending:
    if p.dueAt > 0 and now >= p.dueAt: ids.add id
  ids.sort()
  for id in ids:
    r.pending[id].dueAt = 0
    inc r.pending[id].attempts
    result.add (id, r.pending[id].args)

proc inFlight*(r: SendRetry): int = r.pending.len
