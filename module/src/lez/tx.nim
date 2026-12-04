## LEZ public transactions, as bytes: v0.2.4 (exo-3c9: the live binding) and, below,
## v0.3.0 (exo-eb6.4 L3), the line the testnet runs since 2026-09-30. The v0.2.4 encoder
## stays for the local v0.2.4 line until the LEZ multisig and FROST move.
##
## What a member's multisig transaction IS on the chain the testnet runs, pinned to
## logos-execution-zone v0.2.4 (lee/state_machine/src/{public_transaction,signature,
## encoding}, lee_core program::InstructionData) and to lez-multisig's multisig_core
## Instruction (feat/lee-v0.2.4, logos-co/lez-multisig#45). The vectors come from those
## crates themselves (tests/vectors/lez-tx-v024).
##
##   instruction  risc0 serde words: an enum is its variant index, a byte one word, a u64
##                two (low, high), a Vec its length then its items, [u8; 32] 32 words
##   Message      borsh { program_id: [u32; 8], account_ids: Vec<[u8; 32]>,
##                        nonces: Vec<u128>, instruction_data: Vec<u32> }
##   hash         SHA-256("/LEE/v0.3/Message/Public/" padded to 32 ‖ borsh(Message))
##   witness      Vec<(BIP-340 signature [u8; 64], x-only public key [u8; 32])>
##   transaction  borsh { message, witness_set }; its hash is SHA-256 of that borsh
##   on the wire  LeeTransaction::Public = 0x00 ‖ borsh(tx), base64 (sendTransaction)
##
## Encoding only: nothing here signs or touches the network. The signing chain is
## wallet/lez_multisig_live.nim, with the member's key in the keystore.

import std/[strutils, options]
import stint
import ../hashing/sha256
import ./multisig
import ./multisig_chain

const
  AccountIdPrefix = "/LEE/v0.3/AccountId/Public/"   ## zero-padded to 32 bytes
  MessagePrefix = "/LEE/v0.3/Message/Public/"       ## zero-padded to 32 bytes

type
  LezMessage* = object
    program*: seq[byte]           ## the [u32; 8] program id as its little-endian bytes (32)
    accounts*: seq[seq[byte]]     ## 32-byte account ids, in the order the program reads them
    nonces*: seq[UInt128]         ## one per signer, in witness order
    words*: seq[uint32]           ## the instruction, as risc0 serde words

  LezWitness* = object
    signature*: seq[byte]         ## BIP-340, 64 bytes
    xonly*: seq[byte]             ## the signer's x-only public key, 32 bytes

proc padded(s: string): seq[byte] =
  doAssert s.len <= 32
  result = newSeq[byte](32)
  for i, c in s: result[i] = byte(c)

proc need32(b: seq[byte], what: string) =
  if b.len != 32: raise newException(ValueError, what & " must be 32 bytes, got " & $b.len)

proc publicAccountId*(xonly: seq[byte]): seq[byte] =
  ## A public account's id from its BIP-340 x-only key (lee: From<&PublicKey> for AccountId).
  need32(xonly, "an x-only key")
  @(sha256(padded(AccountIdPrefix) & xonly))

# ── account ids on the wire: base58 (the JSON-RPC form) ───────────────────────
const B58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"

proc accountIdToBase58*(id: seq[byte]): string =
  need32(id, "an account id")
  var digits: seq[int]                              # base 58, least significant first
  for b in id:
    var carry = int(b)
    for j in 0 ..< digits.len:
      carry += digits[j] * 256
      digits[j] = carry mod 58
      carry = carry div 58
    while carry > 0:
      digits.add carry mod 58
      carry = carry div 58
  for b in id:
    if b != 0: break
    result.add '1'
  for i in countdown(digits.high, 0): result.add B58[digits[i]]

proc accountIdFromBase58*(s: string): seq[byte] =
  ## Raises ValueError unless `s` is base58 for exactly 32 bytes.
  if s.len == 0: raise newException(ValueError, "an empty account id")
  var bytes: seq[int]                               # base 256, least significant first
  for c in s:
    let d = B58.find(c)
    if d < 0: raise newException(ValueError, "not base58: " & s)
    var carry = d
    for j in 0 ..< bytes.len:
      carry += bytes[j] * 58
      bytes[j] = carry and 0xff
      carry = carry shr 8
    while carry > 0:
      bytes.add carry and 0xff
      carry = carry shr 8
  for c in s:
    if c != '1': break
    result.add 0
  for i in countdown(bytes.high, 0): result.add byte(bytes[i])
  if result.len != 32: raise newException(ValueError, "not a 32-byte account id: " & s)

# ── risc0 serde words ─────────────────────────────────────────────────────────
proc wU8(w: var seq[uint32], x: int) =
  if x < 0 or x > 255: raise newException(ValueError, "not a u8: " & $x)
  w.add uint32(x)
proc wU64(w: var seq[uint32], x: uint64) =
  w.add uint32(x and 0xffff_ffff'u64)
  w.add uint32(x shr 32)
proc wBytes32(w: var seq[uint32], b: seq[byte]) =
  need32(b, "a 32-byte field")
  for x in b: w.add uint32(x)
proc wVecBytes32(w: var seq[uint32], xs: seq[seq[byte]]) =
  w.add uint32(xs.len)
  for x in xs: w.wBytes32(x)
proc wVecU32(w: var seq[uint32], xs: seq[uint32]) =
  w.add uint32(xs.len)
  for x in xs: w.add x
proc wVecU8(w: var seq[uint32], xs: seq[uint8]) =
  w.add uint32(xs.len)
  for x in xs: w.add uint32(x)
proc wProgram(w: var seq[uint32], program: seq[byte]) =
  ## A ProgramId ([u32; 8]) from its little-endian bytes.
  need32(program, "a program id")
  for i in 0 ..< 8:
    w.add uint32(program[4*i]) or (uint32(program[4*i+1]) shl 8) or
          (uint32(program[4*i+2]) shl 16) or (uint32(program[4*i+3]) shl 24)

proc instructionWords*(op: MultisigOp, layout: ProposalLayout): seq[uint32] =
  ## multisig_core::Instruction for `op`, as the program reads it. The layout is the
  ## program build's: count-only (c45100b) has no target_account_ids in Propose.
  var w: seq[uint32]
  case op.kind
  of moCreate:
    w.add 0
    w.wBytes32(op.createKey)
    w.wU8(op.threshold)
    w.wVecBytes32(op.members)
  of moPropose:
    let a = op.action
    w.add 1
    w.wProgram(a.target)
    w.wVecU32(a.instruction)
    w.wU8(a.targetAccountCount)
    if layout == plAccountIds: w.wVecBytes32(a.accounts)
    w.wVecBytes32(a.pdaSeeds)
    w.wVecU8(a.authorized)
    w.wBytes32(op.createKey)
    w.wU64(op.index)
  of moApprove, moReject, moExecute:
    w.add(case op.kind
          of moApprove: 2'u32
          of moReject: 3'u32
          else: 4'u32)
    w.wU64(op.index)
    w.wBytes32(op.createKey)
  of moExecuteConfig:
    raise newException(ValueError, "v0.2.4 executes a config proposal with Execute; ExecuteConfig is v0.3's")
  of moProposeConfig:
    case op.config.kind
    of caAddMember:
      w.add 5
      w.wBytes32(op.config.member)
    of caRemoveMember:
      w.add 6
      w.wBytes32(op.config.member)
    of caChangeThreshold:
      w.add 7
      w.wU8(op.config.threshold)
    w.wBytes32(op.createKey)
    w.wU64(op.index)
  w

proc opSigned*(op: MultisigOp): bool =
  ## Whether the instruction needs a member's signature. A create claims fresh member
  ## accounts and is signed by nobody.
  op.kind != moCreate

proc opAccounts*(scheme: PdaScheme, program: seq[byte], op: MultisigOp, signer: seq[byte]): seq[seq[byte]] =
  ## The accounts the program reads, in its #[account] order (multisig_program/src/lib.rs).
  let state = statePda(scheme, program, op.createKey)
  case op.kind
  of moCreate: @[state] & op.members
  of moExecute: @[state, signer, proposalPda(scheme, program, op.createKey, op.index)] & op.accounts
  else: @[state, signer, proposalPda(scheme, program, op.createKey, op.index)]

# ── borsh ─────────────────────────────────────────────────────────────────────
proc bU32(b: var seq[byte], x: uint32) =
  for i in 0 ..< 4: b.add byte((x shr (8*i)) and 0xff)

proc messageBorsh*(m: LezMessage): seq[byte] =
  need32(m.program, "a program id")
  result.add m.program                         # [u32; 8], each little-endian = its LE bytes
  result.bU32(uint32(m.accounts.len))
  for a in m.accounts:
    need32(a, "an account id")
    result.add a
  result.bU32(uint32(m.nonces.len))
  for n in m.nonces: result.add @(n.toBytesLE())
  result.bU32(uint32(m.words.len))
  for x in m.words: result.bU32(x)

proc messageHash*(m: LezMessage): array[32, byte] =
  ## What each signer signs.
  sha256(padded(MessagePrefix) & messageBorsh(m))

proc publicTxBorsh*(m: LezMessage, witnesses: seq[LezWitness]): seq[byte] =
  result = messageBorsh(m)
  result.bU32(uint32(witnesses.len))
  for w in witnesses:
    if w.signature.len != 64: raise newException(ValueError, "a signature must be 64 bytes")
    need32(w.xonly, "an x-only key")
    result.add w.signature
    result.add w.xonly

proc hexOf(b: openArray[byte]): string =
  for x in b: result.add toLowerAscii(toHex(x, 2))

proc publicTxHash*(m: LezMessage, witnesses: seq[LezWitness]): string =
  ## The transaction's hash as the chain reports it (lowercase hex).
  hexOf(sha256(publicTxBorsh(m, witnesses)))

proc leeTxPublic*(m: LezMessage, witnesses: seq[LezWitness]): seq[byte] =
  ## LeeTransaction::Public: what sendTransaction carries (base64 of these bytes).
  @[0'u8] & publicTxBorsh(m, witnesses)

proc deployBorsh(bytecode: seq[byte]): seq[byte] =
  result.bU32(uint32(bytecode.len))
  result.add bytecode

proc leeTxDeploy*(bytecode: seq[byte]): seq[byte] =
  ## LeeTransaction::ProgramDeployment: unsigned, only the bytecode.
  @[2'u8] & deployBorsh(bytecode)

proc deployTxHash*(bytecode: seq[byte]): string =
  hexOf(sha256(deployBorsh(bytecode)))

# ── LEZ v0.3.0 (exo-eb6.4 L3) ─────────────────────────────────────────────────
# Pinned to logos-execution-zone v0.3.0 (lee/state_machine/src/public_transaction,
# fees.rs; lee_core account::ProgramShardSelector, native_token) and held to
# tests/vectors/lez-tx-v030, from those crates themselves.
#
#   Message      borsh { program_account_id: [u8; 32],
#                        shard_selectors: Vec<{ account_id: [u8; 32], program_account_id: [u8; 32] }>,
#                        nonces: Vec<u128>, instruction_data: Vec<u8> (borsh of the instruction),
#                        fee: Option<{ payer: [u8; 32], gas_limit: u64, tip: u64, max_fee: u128 }> }
#   hash         SHA-256("/LEE/v0.3/Message/Public/" padded ‖ borsh(Message)), as in v0.2.4
#   witness      Vec<(BIP-340 [u8; 64], x-only key [u8; 32])>: every signer, the fee payer
#                included (a co-signing payer's nonce follows the others)
#   transaction  borsh { message, witness_set }; hash SHA-256 of it; LeeTransaction::Public
#                = 0x00 ‖ that, base64 on the wire

const
  NativeTokenProgram* = newSeq[byte](32)
    ## the reserved native token program's account: all zero (lee_core NATIVE_TOKEN_PROGRAM_ID)
  DefaultGasLimit* = 2_000_000'u64
    ## the LEZ wallet's DEFAULT_GAS_LIMIT (lez/wallet/src/lib.rs @ v0.3.0)
  AssumedDataBytes = 100_000'u64
  AssumedBaseFee = 64'u64
    ## the LEZ wallet sizes max_fee as (gas_limit + 100_000) × 64: 8× the genesis minimum
    ## base fee, so a declaration survives early congestion. Unused fee is refunded.

type
  LezShard* = object
    account*: seq[byte]           ## 32-byte account id
    program*: seq[byte]           ## the program whose shard of that account the call sees

  LezFee* = object
    payer*: seq[byte]             ## the account debited; it signs, as every signer does
    gasLimit*: uint64
    tip*: uint64
    maxFee*: UInt128              ## the cap on the fee reservation; the payer must cover it

  LezMessage3* = object
    programAccount*: seq[byte]    ## the program called, by account id (32)
    shards*: seq[LezShard]        ## the rows it reads, in its order
    nonces*: seq[UInt128]         ## one per signer, in witness order (a co-signing payer last)
    instruction*: seq[byte]       ## the instruction, borsh
    fee*: Option[LezFee]          ## none only for system transactions

proc nativeShard*(account: seq[byte]): LezShard =
  ## An account's native-balance shard (ProgramShardSelector::native_balance).
  need32(account, "an account id")
  LezShard(account: account, program: NativeTokenProgram)

proc nativeTransfer*(amount: UInt128): seq[byte] =
  ## The native token program's instruction: borsh Transfer { amount: u128 } (variant 0).
  @[0'u8] & @(amount.toBytesLE())

proc nativeTransfer04*(to: seq[byte], amount: UInt128): seq[byte] =
  ## LEZ v0.4's native token message: borsh Transfer { to: AccountId, amount: u128 } (variant 0;
  ## lee_core::native_token::Message at v0.4.0-rc3 and v0.4.1). Sent to the payer's native balance; a payee
  ## the transaction leaves undeclared is credited by an async message (a bound private address's
  ## published in the clear, exo-05f).
  need32(to, "a payee")
  @[0'u8] & to & @(amount.toBytesLE())

proc defaultFee*(payer: seq[byte]): LezFee =
  ## The LEZ wallet's own default declaration: gas 2_000_000, tip 0,
  ## max_fee (gas + 100_000) × 64 = 134_400_000.
  need32(payer, "a fee payer")
  LezFee(payer: payer, gasLimit: DefaultGasLimit, tip: 0,
         maxFee: ((DefaultGasLimit + AssumedDataBytes) * AssumedBaseFee).stuint(128))

# ── the multisig's instructions and rows on v0.3.0 (exo-eb6.4.4) ─────────────────
proc instructionBorsh*(op: MultisigOp): seq[byte] =
  ## v0.3: multisig_core::Instruction for `op`, borsh (the port's lib.rs; held to its
  ## vectors). Variants: CreateMultisig 0, Propose 1, ProposeConfig 2, Approve 3, Reject 4,
  ## Execute 5, ExecuteConfig 6.
  proc u64le(x: uint64): seq[byte] =
    for i in 0 ..< 8: result.add byte((x shr uint64(8*i)) and 0xff)
  proc vec32(xs: seq[seq[byte]]): seq[byte] =
    let n = uint32(xs.len)
    for i in 0 ..< 4: result.add byte((n shr uint32(8*i)) and 0xff)
    for x in xs:
      need32(x, "a 32-byte field")
      result.add x
  need32(op.createKey, "a create key")
  case op.kind
  of moCreate:
    if op.threshold < 0 or op.threshold > 255: raise newException(ValueError, "not a u8: " & $op.threshold)
    @[0'u8] & op.createKey & @[byte(op.threshold)] & vec32(op.members)
  of moPropose: @[1'u8] & op.createKey & u64le(op.index) & encodeTargetCall(op.action)
  of moProposeConfig: @[2'u8] & op.createKey & u64le(op.index) & encodeConfigAction(op.config)
  of moApprove: @[3'u8] & op.createKey & u64le(op.index)
  of moReject: @[4'u8] & op.createKey & u64le(op.index)
  of moExecute: @[5'u8] & op.createKey & u64le(op.index) & vec32(op.approvers) & encodeTargetCall(op.action)
  of moExecuteConfig: @[6'u8] & op.createKey & u64le(op.index) & vec32(op.approvers) & encodeConfigAction(op.config)

proc opShards*(scheme: PdaScheme, program: seq[byte], op: MultisigOp, signer: seq[byte]): seq[LezShard] =
  ## v0.3: the rows, each selecting the program's own shard — the state; then the
  ## proposal; then the proposer or voter (authorized by the transaction's witness), or for
  ## Execute the call's own rows in its order (a chained call selects only the
  ## transaction's rows).
  let state = LezShard(account: statePda(scheme, program, op.createKey), program: program)
  if op.kind == moCreate: return @[state]
  let prop = LezShard(account: proposalPda(scheme, program, op.createKey, op.index), program: program)
  case op.kind
  of moExecute:
    result = @[state, prop]
    for (a, p) in op.action.shards: result.add LezShard(account: a, program: p)
  of moExecuteConfig: result = @[state, prop]
  else: result = @[state, prop, LezShard(account: signer, program: program)]

proc bU64(b: var seq[byte], x: uint64) =
  for i in 0 ..< 8: b.add byte((x shr (8*i)) and 0xff)

proc messageBorsh*(m: LezMessage3): seq[byte] =
  need32(m.programAccount, "a program account id")
  result.add m.programAccount
  result.bU32(uint32(m.shards.len))
  for s in m.shards:
    need32(s.account, "an account id")
    need32(s.program, "a program account id")
    result.add s.account
    result.add s.program
  result.bU32(uint32(m.nonces.len))
  for n in m.nonces: result.add @(n.toBytesLE())
  result.bU32(uint32(m.instruction.len))
  result.add m.instruction
  if m.fee.isNone: result.add 0'u8
  else:
    let f = m.fee.get
    need32(f.payer, "a fee payer")
    result.add 1'u8
    result.add f.payer
    result.bU64(f.gasLimit)
    result.bU64(f.tip)
    result.add @(f.maxFee.toBytesLE())

proc messageHash*(m: LezMessage3): array[32, byte] =
  ## What each signer signs, the fee payer included.
  sha256(padded(MessagePrefix) & messageBorsh(m))

proc publicTxBorsh*(m: LezMessage3, witnesses: seq[LezWitness]): seq[byte] =
  result = messageBorsh(m)
  result.bU32(uint32(witnesses.len))
  for w in witnesses:
    if w.signature.len != 64: raise newException(ValueError, "a signature must be 64 bytes")
    need32(w.xonly, "an x-only key")
    result.add w.signature
    result.add w.xonly

proc publicTxHash*(m: LezMessage3, witnesses: seq[LezWitness]): string =
  ## The transaction's hash as the chain reports it (lowercase hex).
  hexOf(sha256(publicTxBorsh(m, witnesses)))

proc leeTxPublic*(m: LezMessage3, witnesses: seq[LezWitness]): seq[byte] =
  ## LeeTransaction::Public: what sendTransaction carries (base64 of these bytes).
  @[0'u8] & publicTxBorsh(m, witnesses)

# ── reading a transaction back (getTransaction, exo-267.3) ─────────────────────
type LeeTxDecodeError* = object of ValueError

proc decodeLeeTxPublic*(b: seq[byte]): tuple[m: LezMessage3, witnesses: seq[LezWitness]] =
  ## LeeTransaction::Public from its borsh — what getTransaction returns, base64 — the exact
  ## inverse of leeTxPublic for a v0.3 public transaction. Anything else, partial or padded,
  ## raises: a transaction is never read best-effort.
  var p = 0
  proc need(n: int) =
    if p + n > b.len: raise newException(LeeTxDecodeError, "the transaction ends early")
  proc take(n: int): seq[byte] =
    need(n)
    result = @(b[p ..< p + n])
    p += n
  proc u32(): int =
    let x = take(4)
    int(uint32(x[0]) or (uint32(x[1]) shl 8) or (uint32(x[2]) shl 16) or (uint32(x[3]) shl 24))
  proc u64(): uint64 =
    let x = take(8)
    for i in 0 ..< 8: result = result or (uint64(x[i]) shl uint64(8*i))
  if take(1) != @[0'u8]: raise newException(LeeTxDecodeError, "not a public transaction")
  var m: LezMessage3
  m.programAccount = take(32)
  let ns = u32()
  if ns > 64: raise newException(LeeTxDecodeError, "too many rows")
  for _ in 0 ..< ns: m.shards.add LezShard(account: take(32), program: take(32))
  let nn = u32()
  if nn > 64: raise newException(LeeTxDecodeError, "too many nonces")
  for _ in 0 ..< nn: m.nonces.add UInt128.fromBytesLE(take(16))
  let il = u32()
  m.instruction = take(il)
  case take(1)[0]
  of 0: m.fee = none(LezFee)
  of 1:
    var f = LezFee(payer: take(32))
    f.gasLimit = u64()
    f.tip = u64()
    f.maxFee = UInt128.fromBytesLE(take(16))
    m.fee = some(f)
  else: raise newException(LeeTxDecodeError, "a fee is absent or present")
  let nw = u32()
  if nw > 64: raise newException(LeeTxDecodeError, "too many witnesses")
  var ws: seq[LezWitness]
  for _ in 0 ..< nw: ws.add LezWitness(signature: take(64), xonly: take(32))
  if p != b.len: raise newException(LeeTxDecodeError, "trailing bytes after the transaction")
  (m, ws)

# ── LEZ v0.4.1: transactional actors (roadmap M3, exo-0d3.9) ─────────────────────
# Read from lee/state_machine/src/transaction_message.rs, public_transaction/{message,
# witness_set,transaction}.rs and lee_core's execution_state.rs at v0.4.1, and held to
# tests/vectors/lez-msig/v04.json, which LEZ's own crates generated
# (programs/lez-msig/lez04/host/src/bin/msig_vectors04.rs).
#   message      TransactionMessage<PublicExecution> {
#                  public_context { actors: BTreeMap<Actor, Authority>, authorized_accounts:
#                                   BTreeSet<AccountId> (the nonces' accounts: the signers),
#                                   promotions: BTreeSet<u64>, private_signers: BTreeSet<Actor> },
#                  execution { root { to: Actor, message: Vec<u8> } },
#                  nonces: BTreeMap<AccountId, u128>, fee: Option<FeeDeclaration>,
#                  admission_evidence: Vec<Evidence> }
#                Actor = (account, program); Authority: None = 0, Signer = 1 (a signature authorizes
#                the actor); sets and maps encode sorted by their bytes.
#                Evidence: Key(33-byte key state) = 0, Pda { program, seed } = 1.
#   hash         SHA-256("/LEE/v0.3/Message/Public/" padded ‖ borsh(message)), as on rc3
#   signed       SHA-256("/LEE/v0.4/KeyedMessage/Public/" padded ‖ zone ‖ hash ‖ every signer's next
#                key state, in account order): what each signer signs (zone: getZoneId)
#   witness      Vec<WitnessEntry { auth_data: Vec<u8>, next: 33-byte key state }>, one per signer in
#                account order (lez/keys04.nim)
#   transaction  borsh { message, witness_set }; LeeTransaction::Public = 0x00 ‖ it
# What changed from v0.4.0-rc3: each actor names its Authority, the context carries private_signers,
# the fee left the execution for after the nonces, Key evidence is a key state, the signed value is
# bound to the zone and the next keys, and a witness is an entry, not (signature, x-only key).

import std/algorithm

type
  LezActor* = object
    account*: seq[byte]
    program*: seq[byte]
    signer*: bool                  ## v0.4.1 Authority::Signer: a signature of its account authorizes it

  EvidenceKind* = enum ekKey, ekPda
  LezEvidence* = object
    case kind*: EvidenceKind
    of ekKey: key*: seq[byte]      ## the account's 33-byte initial key state
    of ekPda:
      pdaProgram*: seq[byte]
      seed*: seq[byte]

  LezMessage4* = object
    root*: LezActor                ## the actor the transaction's root call goes to
    message*: seq[byte]            ## that call's message, borsh
    actors*: seq[LezActor]         ## every public actor the transaction touches (a map to its authority)
    nonces*: seq[tuple[account: seq[byte], nonce: UInt128]]   ## the signers' nonces (a map)
    fee*: Option[LezFee]
    evidence*: seq[LezEvidence]    ## admits public accounts no one has used yet

  LezWitness4* = object
    authData*: seq[byte]           ## BIP-340 signature ‖ x-only key, after the initial key state at nonce 0
    next*: seq[byte]               ## the 33-byte key state the signer rotates to

const KeyedPublicPrefix = "/LEE/v0.4/KeyedMessage/Public/"

proc nativeActor*(account: seq[byte], signer = false): LezActor =
  ## An account's native balance (Actor::native_balance).
  need32(account, "an account id")
  LezActor(account: account, program: NativeTokenProgram, signer: signer)

proc cmpBytes(a, b: seq[byte]): int =
  for i in 0 ..< min(a.len, b.len):
    if a[i] != b[i]: return cmp(a[i], b[i])
  cmp(a.len, b.len)

proc bActor(b: var seq[byte], a: LezActor) =
  need32(a.account, "an actor's account")
  need32(a.program, "an actor's program")
  b.add a.account
  b.add a.program

proc need33(b: seq[byte], what: string) =
  if b.len != 33 or b[0] != 0: raise newException(ValueError, what & " must be a 33-byte Schnorr key state")

proc messageBorsh*(m: LezMessage4): seq[byte] =
  var actors = m.actors
  actors.sort(proc(x, y: LezActor): int =
    let c = cmpBytes(x.account, y.account)
    if c != 0: c else: cmpBytes(x.program, y.program))
  var dedup: seq[LezActor]
  for a in actors:
    if dedup.len > 0 and dedup[^1].account == a.account and dedup[^1].program == a.program:
      if dedup[^1].signer != a.signer:
        raise newException(ValueError, "an actor is declared twice with two authorities")
      continue
    dedup.add a
  var nonces = m.nonces
  nonces.sort(proc(x, y: tuple[account: seq[byte], nonce: UInt128]): int = cmpBytes(x.account, y.account))
  # public_context
  result.bU32(uint32(dedup.len))
  for a in dedup:
    result.bActor(a)
    result.add (if a.signer: 1'u8 else: 0'u8)
  result.bU32(uint32(nonces.len))
  for n in nonces:
    need32(n.account, "a signer's account")
    result.add n.account
  result.bU32(0)                                  # promotions: a public transaction selects none
  result.bU32(0)                                  # private_signers: a public transaction declares none
  # execution
  result.bActor(m.root)
  result.bU32(uint32(m.message.len))
  result.add m.message
  # nonces
  result.bU32(uint32(nonces.len))
  for n in nonces:
    result.add n.account
    result.add @(n.nonce.toBytesLE())
  # fee
  if m.fee.isNone: result.add 0'u8
  else:
    let f = m.fee.get
    need32(f.payer, "a fee payer")
    result.add 1'u8
    result.add f.payer
    result.bU64(f.gasLimit)
    result.bU64(f.tip)
    result.add @(f.maxFee.toBytesLE())
  # admission evidence
  result.bU32(uint32(m.evidence.len))
  for e in m.evidence:
    case e.kind
    of ekKey:
      need33(e.key, "an initial key")
      result.add 0'u8
      result.add e.key
    of ekPda:
      need32(e.pdaProgram, "a program account id")
      need32(e.seed, "a PDA seed")
      result.add 1'u8
      result.add e.pdaProgram
      result.add e.seed

proc messageHash*(m: LezMessage4): array[32, byte] =
  ## The message's hash, which every signed value starts from.
  sha256(padded(MessagePrefix) & messageBorsh(m))

proc messageWithKeys*(m: LezMessage4, zone: seq[byte], next: seq[seq[byte]]): array[32, byte] =
  ## What each signer signs on LEZ v0.4.1: the message's hash bound to the zone (getZoneId) and to
  ## every signer's next key state, in account order.
  need32(zone, "a zone id")
  var b = padded(KeyedPublicPrefix) & zone & @(messageHash(m))
  for k in next:
    need33(k, "a next key")
    b.add k
  sha256(b)

proc publicTxBorsh*(m: LezMessage4, witnesses: seq[LezWitness4]): seq[byte] =
  result = messageBorsh(m)
  result.bU32(uint32(witnesses.len))
  for w in witnesses:
    if w.authData.len notin [96, 129]: raise newException(ValueError, "authentication data is 96 or 129 bytes")
    need33(w.next, "a next key")
    result.bU32(uint32(w.authData.len))
    result.add w.authData
    result.add w.next

proc publicTxHash*(m: LezMessage4, witnesses: seq[LezWitness4]): string =
  hexOf(sha256(publicTxBorsh(m, witnesses)))

proc leeTxPublic*(m: LezMessage4, witnesses: seq[LezWitness4]): seq[byte] =
  ## LeeTransaction::Public on v0.4: what sendTransaction carries (base64 of these bytes).
  @[0'u8] & publicTxBorsh(m, witnesses)
