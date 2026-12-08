## A LEZ funding code and the payment it asks for (exo-dc66). No chain:
##   1. a code round-trips, and names the account its key names (LEZ's own vectors, v04.json);
##   2. a code cut short, altered in its key or its account, or of another kind is refused;
##   3. the payment names the payee's key only while no one has used it, and pays from the signer;
##   4. an amount of zero, a bad code and an unreachable zone send nothing.
## lez_pay_e2e runs it on a zone. Needs the secp closure.

import std/[json, options, os, strutils]
import stint
import ../src/crypto/keystore
import ../src/lez/[funding_code, keys04]
import ../src/lez/tx as leztx
import ../src/wallet/[lez_multisig_live, lez_pay]

var fails = 0
template check(cond: bool, what: string) =
  if cond: echo "  ok   ", what
  else:
    echo "  FAIL ", what
    inc fails
proc unhex(s: string): seq[byte] = (for i in 0 ..< s.len div 2: result.add byte(parseHexInt(s[2*i .. 2*i+1])))
proc refused(code: string): string =
  try: discard parseFundingCode(code)
  except FundingCodeError as e: return e.msg

let v = parseJson(readFile(currentSourcePath.parentDir / "vectors/lez-msig/v04.json"))
let key = unhex(v["create"]["keyState"].getStr())
let id = unhex(v["create"]["payer"].getStr())
let code = fundingCode(key)

echo "1. a code"
check(code == FundingPrefix & accountIdToBase58(id) & "/" & v["create"]["keyState"].getStr(), "names LEZ's own account for the key: " & code)
check(parseFundingCode(code) == (id, key), "round-trips")
check(parseFundingCode("  " & code & "\n") == (id, key), "with the space a paste brings")

check(parseFundingCode("My LEZ funding code: " & code) == (id, key), "inside the message that posted it")
echo "2. refused"
for cut in [1, 2, 20, 66]: check("incomplete" in refused(code[0 ..< code.len - cut]), "cut short by " & $cut)
var flipped = code
flipped[^1] = (if code[^1] == '0': '1' else: '0')
check("altered" in refused(flipped), "its key altered")
let other = unhex(v["pay"]["keyState"].getStr())
check("altered" in refused(FundingPrefix & accountIdToBase58(id) & "/" & v["pay"]["keyState"].getStr()), "another account's key")
check(refused(FundingPrefix & accountIdToBase58(accountIdOfKeyState04(other)) & "/" & v["pay"]["keyState"].getStr()) == "", "that key with its own account is a code")
for s in ["", accountIdToBase58(id), v["create"]["keyState"].getStr(), "muster:contact/aa/bb", FundingPrefix, FundingPrefix & "/" & v["create"]["keyState"].getStr()]:
  check(refused(s).len > 0, "not a code: " & s[0 ..< min(s.len, 40)])

check("two funding codes" in refused(code & " " & fundingCode(other)), "two different codes")
echo "3. the payment"
block:
  let payer = accountIdOfKeyState04(other)
  let fresh = payMessage(payer, 3.u128, id, key, true, 500.u128, 9.u128)
  let used = payMessage(payer, 3.u128, id, key, false, 500.u128, 9.u128)
  check(fresh.evidence.len == 1 and fresh.evidence[0].kind == ekKey and fresh.evidence[0].key == key, "a fresh payee is admitted by its key")
  check(used.evidence.len == 0, "one already in use needs none")
  for m in [fresh, used]:
    check(m.root.account == payer and m.root.signer and m.message == nativeTransfer04(id, 500.u128), "from the signer, exactly the amount to the payee")
    check(m.fee.get.payer == payer and m.actors.len == 2 and not m.actors[1].signer, "the payer pays the fee; the payee signs nothing")

echo "4. nothing sent"
block:
  var a, b: array[32, byte]
  for i in 0 ..< 32: (a[i] = 0x31; b[i] = 0x32)
  let ks = newInMemoryKeystore(a, b)
  let rpc = newLezRpc("http://127.0.0.1:1")
  check(not payFundingCode(rpc, ks, "lez-member/0", code, 0.u128).ok, "zero")
  check("altered" in payFundingCode(rpc, ks, "lez-member/0", flipped, 5.u128).error, "an altered code, before any read")
  let p = payFundingCode(rpc, ks, "lez-member/0", code, 5.u128)
  check(not p.ok and p.hash == "", "an unreachable zone: " & p.error)

if fails > 0:
  echo fails, " failed"
  quit 1
echo "lez_funding_code_test: all passed"
