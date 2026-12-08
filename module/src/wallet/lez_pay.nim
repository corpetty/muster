## Paying a funding code (exo-dc66): native LEZ from this member's own LEZ account to another
## member's, over the user's own sequencer, LEZ v0.4.1 only. A payee no one has used yet is
## admitted by its initial key, as LEZ's wallet does it (--to-initial-key). lez_core 0.8.0's
## transfer_public takes no key, so it cannot pay one. The keystore signs; its secret stays there.

import std/options
import stint
import ../crypto/keystore
import ../lez/tx as leztx
import ../lez/keys04
import ../lez/account_view
import ../lez/funding_code
import ../lez/msig_gas
import ./lez_multisig_live

const PayGasLimit* = 20_000'u64
  ## a native transfer meters far less; a refused v0.4 transaction burns its whole limit

type LezPayment* = object
  ok*: bool
  error*: string
  hash*: string
  payee*: seq[byte]
  amount*: UInt128
  payeeBefore*: UInt128          ## what the payee held before, so a landing is read from its balance

proc payMessage*(payer: seq[byte], nonce: UInt128, payee, payeeKey: seq[byte], payeeFresh: bool,
                 amount: UInt128, maxFee: UInt128): LezMessage4 =
  ## The transfer: the payer's native balance signs and pays, the payee's is credited, and its key
  ## is named only while no one has used it.
  result = LezMessage4(root: nativeActor(payer, signer = true), message: nativeTransfer04(payee, amount),
                       actors: @[nativeActor(payer, signer = true), nativeActor(payee)],
                       nonces: @[(account: payer, nonce: nonce)],
                       fee: some LezFee(payer: payer, gasLimit: PayGasLimit, tip: 0, maxFee: maxFee))
  if payeeFresh: result.evidence = @[LezEvidence(kind: ekKey, key: payeeKey)]

proc payFundingCode*(rpc: LezRpc, ks: Keystore, label, code: string, amount: UInt128): LezPayment =
  ## Pays `amount` base units to `code` from the account of `label`. Sent, not awaited. Two sends
  ## before a block share a nonce, so only one of them can land.
  if amount.isZero: return LezPayment(error: "an amount is more than zero")
  var to: tuple[id, key: seq[byte]]
  try: to = parseFundingCode(code)
  except FundingCodeError as e: return LezPayment(error: e.msg)
  var tx: seq[byte]
  var want: string
  result = LezPayment(payee: to.id, amount: amount)
  try:
    let zone = rpc.getZoneIdOpt()
    if zone.isNone: return LezPayment(error: "a funding code is for a LEZ v0.4.1 zone, and this one is older")
    let payer = accountIdOfKeyState04(ks.lezMemberKeyState04(label, 0.u128))
    if payer == to.id: return LezPayment(error: "this is your own funding code")
    let mine = rpc.getAccount04(payer)
    let theirs = rpc.getAccount04(to.id)
    result.payeeBefore = theirs.balance
    let next = ks.lezMemberKeyState04(label, mine.nonce + 1.u128)
    let authLen = (if mine.nonce.isZero: 129 else: 96)
    var m = payMessage(payer, mine.nonce, to.id, to.key, theirs.fresh(), amount, 0.u128)
    # the fee fields are fixed-size, so the length with a zero cap is the length with the real one
    let wire = leeTxPublic(m, @[LezWitness4(authData: newSeq[byte](authLen), next: next)]).len
    let cap = maxFeeFor(PayGasLimit, wire, rpc.feeCeiling()).stuint(128)
    if amount > high(UInt128) - cap or mine.balance < amount + cap:
      return LezPayment(error: "your LEZ account holds " & $mine.balance & " base units; this needs " &
                               $amount & " and up to " & $cap & " for the fee")
    m.fee.get.maxFee = cap
    let signed = messageWithKeys(m, zone.get, @[next])
    let ws = @[LezWitness4(authData: ks.lezMemberAuth04(label, mine.nonce, signed), next: next)]
    want = publicTxHash(m, ws)
    tx = leeTxPublic(m, ws)
  except CatchableError as e: return LezPayment(error: "could not prepare the payment: " & e.msg)
  try:
    let got = rpc.sendTransaction(tx)
    if got != want: return LezPayment(error: "the sequencer answered hash " & got & " for " & want)
  except CatchableError as e: return LezPayment(error: e.msg)
  result.ok = true
  result.hash = want

proc landed*(rpc: LezRpc, p: LezPayment): bool =
  ## Whether the payment took effect: included, and the payee holds it. On v0.4 a refused
  ## transaction is included too, so inclusion alone says nothing.
  rpc.getTransaction(p.hash).known and rpc.getAccount04(p.payee).balance >= p.payeeBefore + p.amount
