## A refused send is tried again (exo-7a3.5): since delivery_module 0.4.0 a send the node
## refuses is neither queued nor retried, so muster resends it, with backoff, a bounded
## number of times. Held: an accepted send is done at once; a refused one is due after its
## backoff, once, and in flight until its outcome; the backoff doubles up to its cap; a
## frame is given up after MaxAttempts sends or MaxAgeS; an unknown outcome changes nothing.

import ../src/transport/send_retry

block accepted:
  var r: SendRetry
  let id = r.sent("[a]", 0.0)
  r.outcome(id, accepted = true, now = 0.1)
  doAssert r.inFlight == 0 and r.due(100.0).len == 0
  echo "1. an accepted send is done OK"

block refusedThenAccepted:
  var r: SendRetry
  let id = r.sent("[a]", 0.0)
  r.outcome(id, accepted = false, now = 0.0)
  doAssert r.due(0.5).len == 0, "not before its backoff"
  let d = r.due(1.0)
  doAssert d == @[(id, "[a]")], $d
  doAssert r.due(5.0).len == 0, "in flight until its outcome"
  r.outcome(id, accepted = true, now = 1.2)
  doAssert r.inFlight == 0
  echo "2. a refused send is sent again after its backoff, once, then done when accepted OK"

block backoff:
  doAssert backoffS(1) == 1.0 and backoffS(2) == 2.0 and backoffS(3) == 4.0
  doAssert backoffS(6) == MaxBackoffS and backoffS(40) == MaxBackoffS
  echo "3. the backoff doubles up to its cap OK"

block givesUp:
  var r: SendRetry
  let id = r.sent("[a]", 0.0)
  var now = 0.0
  for i in 1 ..< MaxAttempts:
    r.outcome(id, accepted = false, now = now)
    now += MaxBackoffS
    doAssert r.due(now).len == 1
  r.outcome(id, accepted = false, now = now)
  doAssert r.inFlight == 0 and r.givenUp == 1 and r.due(now + 100).len == 0
  var r2: SendRetry
  let id2 = r2.sent("[b]", 0.0)
  r2.outcome(id2, accepted = false, now = MaxAgeS)
  doAssert r2.inFlight == 0 and r2.givenUp == 1
  echo "4. a frame is given up after its attempts or its time OK"

block orderAndStrays:
  var r: SendRetry
  let a = r.sent("[a]", 0.0)
  let b = r.sent("[b]", 0.0)
  r.outcome(b, accepted = false, now = 0.0)
  r.outcome(a, accepted = false, now = 0.0)
  doAssert r.due(1.0) == @[(a, "[a]"), (b, "[b]")], "oldest first"
  r.outcome(999, accepted = false, now = 2.0)
  doAssert r.inFlight == 2
  echo "5. due sends go oldest first; an outcome for no send changes nothing OK"

echo "send_retry_test: ok"
