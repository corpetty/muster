//! msig_host04: the lez-msig client on LEZ v0.4 (roadmap M3, exo-0d3.9): the public posture, and
//! the private posture (exo-05f): a group-owned private PDA whose keys, and whose fee account's
//! (D17), come from the members' group secret.
//!
//! A `Msig` names one multisig: the program's account, its create key and its placement. It
//! builds the program's message and the transaction's public actors from the core instruction
//! alone, so the host and the guest agree by construction.
//!
//! What the transaction must declare in v0.4, where v0.3 listed rows:
//! - the multisig's own actor `(A, P)`, the root call's receiver;
//! - for a payment, the vault's native balance and the recipient's (its credit is an async
//!   message, run in the same transaction only when the recipient is a declared public actor);
//! - for a call, every row as an actor (the target is `rows[0]`);
//! - for a Create of a public A that does not exist yet, admission evidence that A is the PDA of
//!   (P, seed), since a fresh public account is otherwise refused.

pub mod exec;

use std::collections::{BTreeMap, HashMap};

use key_protocol::key_management::{group_key_holder::GroupKeyHolder, secret_holders::PrivateKeyHolder};
use lee::{
    fees::FeeDeclaration,
    privacy_preserving_transaction::{circuit::{ProgramCatalog, Proof}, message::Message as PpMessage, witness_set::WitnessSet as PpWitnessSet},
    program::Program,
    public_transaction::{self, WitnessEntry},
    signature::{PublicAccountSecret, Schnorr, SignatureScheme as _, Signer},
    Authority, PrivacyPreservingTransaction, ProgramId, ProvingInput, PublicAccountEvidence, PublicExecutionContext, PublicKey,
    PublicationMode, Recipient, RecipientEncryption, Signature, RootCall, SenderPresentation, Simulation, TransactionEntry,
};
use lee_core::{
    account::{Account, AccountId, Actor, ActorState, Nonce},
    native_token::{Message as NativeMessage, NATIVE_TOKEN_PROGRAM_ID},
    program::{MessageBody, ProgramHeader, Publication},
    signing_key::SigningKeyState,
    Commitment, Nullifier, DummyOutput, EncryptedNote, EncryptionScheme, EphemeralSecretKey, FeeTransfer, MessageWitness,
    PrivateAccountKind, MembershipProof, NullifierWitness, PrivateAction, PrivateWitness,
    RegularKey, SharedSecretKey, WitnessKind, DUMMY_COMMITMENT_HASH,
};
pub use msig_core;
use msig_core::{Instruction, Key, Outflow, State, Stored};
pub use msig_v04::{self, Placement, ProgramInstruction};
use msig_v04::{key_of, multisig_account, seed};
use sha2::{Digest, Sha256};

/// The derivation id of a private multisig's fee account (D17): a regular private account the
/// members derive from their group secret with LEE's `derive_regular_shared_account_keys(id)`,
/// and witness `FeeOnly`, since the multisig's PDA cannot pay a fee. One per multisig, so two
/// multisigs of one group never share a fee account.
pub fn fee_derivation_id(create_key: &Key) -> [u8; 32] {
    Sha256::new().chain_update(b"lez-msig/v1/fee-account").chain_update(create_key).finalize().into()
}

/// The guest program (`artifacts/msig.bin`, built from `methods/guest`): the current core and
/// adapter, D19's rotation included. Since LEZ v0.4.1 it is the only v0.4 guest (D20).
pub fn program() -> Program {
    Program::new(msig_methods04::MSIG_ELF.into()).expect("a valid program")
}

/// The embedded program's image id, hex (its words little-endian, as risc0 prints a digest).
pub fn image_id_hex() -> String {
    program().id().iter().flat_map(|w| w.to_le_bytes()).map(|b| format!("{b:02x}")).collect()
}

#[derive(Clone)]
pub struct Msig {
    pub program: AccountId,
    pub create_key: Key,
    pub placement: Placement,
    /// The private PDA's keys and its fee account's, from the group secret; None when public.
    keys: Option<GroupKeys>,
    /// D18: prove private executions without disclosing which program ran, against this
    /// immutable header and a membership proof of its mirror commitment.
    undisclosed: Option<(ProgramHeader, MembershipProof)>,
    /// The guest this client proves with: the embedded program unless `with_guest` says otherwise.
    guest: Program,
    /// LEZ v0.4.1 prices a private transaction by its size: with the next block's base-fee
    /// ceilings (exec, stor) set, `prove` measures the transaction first and pays that fee,
    /// whatever amount the caller passed (`with_fee_pricing`).
    pricing: Option<(u64, u64)>,
}

#[derive(Clone)]
struct GroupKeys {
    pda: PrivateKeyHolder,
    fee: PrivateKeyHolder,
}

/// The fee a private transaction pays inside its proof (D17): from the group's fee account,
/// whose current note and membership proof the caller read, to the zone's fee inbox.
pub struct PrivateFee {
    pub note: Account,
    pub proof: MembershipProof,
    pub amount: u128,
    pub inbox: AccountId,
}

/// A proven private transaction, not yet signed, and the new notes a member decrypts from it:
/// the multisig's and, when it paid, the fee account's. A public account spending in it (a
/// deposit, a top-up) signs `hash()` in its own keystore; nothing here needs its key.
pub struct Proven {
    pub message: PpMessage,
    pub proof: Proof,
    pub post: Option<Account>,
    pub fee_post: Option<Account>,
    /// Every private action, for notes besides these two (a rotation's successor, D19).
    pub actions: Vec<PrivateAction>,
    /// The fee the proof pays from the fee account, or for a top-up the cap its payer declared
    /// (0 when unpriced).
    pub fee: u128,
    /// What the fee was priced on, when priced (`with_fee_pricing`): the effect cycles and the
    /// charged bytes measured; each within its bound (`PRIVATE_EFFECT_CYCLES_BOUND`,
    /// `PRIVATE_TX_BYTES_BOUND`), or the proof was refused.
    pub cycles: u64,
    pub bytes: u64,
}

impl Proven {
    /// What each signer signs in zone `zone` (LEZ v0.4.1): the message's hash bound to the zone and
    /// to every signer's next key (`next`, in account order), since a public account's key rotates
    /// with every transaction it signs.
    pub fn hash(&self, zone: &[u8; 32], next: &[SigningKeyState]) -> [u8; 32] {
        self.message.message_with_keys(zone, next)
    }

    /// `m`'s new note in this transaction, if it wrote one: a rotation's successor (D19).
    pub fn note_of(&self, m: &Msig) -> Option<Account> {
        m.decrypt(&self.actions)
    }

    /// `m`'s fee account's new note in this transaction: the old fee account after a fee sweep.
    pub fn fee_note_of(&self, m: &Msig) -> Option<Account> {
        m.decrypt_fee(&self.actions)
    }

    /// The transaction, signed here by `signers` in zone `zone` (none for an execution: the
    /// multisig signs nothing).
    pub fn signed(&self, zone: &[u8; 32], signers: &[Signer]) -> PrivacyPreservingTransaction {
        PrivacyPreservingTransaction::new(self.message.clone(), PpWitnessSet::sign(&self.message, self.proof.clone(), zone, signers))
    }

    /// The transaction, signed here with the public accounts' secrets (LEZ v0.4.1's
    /// `PublicAccountSecret`), each at its nonce in the message; for a bench or a test, which hold
    /// their own keys. A member's keystore signs `hash` instead (`with_signatures`).
    pub fn signed_by(&self, zone: &[u8; 32], secrets: &[&PublicAccountSecret]) -> PrivacyPreservingTransaction {
        self.signed(zone, &signers_for(&self.message.nonces, secrets))
    }

    /// The transaction with witness entries made elsewhere (a member's keystore), one per signer
    /// in account order. Each entry's signature is checked here against the key it reveals and
    /// the message it must sign (`hash` over the entries' next keys); that the revealed key is the
    /// account's current one is the zone's check, against the key it stores.
    pub fn with_signatures(&self, zone: &[u8; 32], entries: Vec<WitnessEntry>) -> Result<PrivacyPreservingTransaction, String> {
        if entries.len() != self.message.nonces.len() {
            return Err(format!("bad-signature: {} witnesses for {} signers", entries.len(), self.message.nonces.len()));
        }
        let next: Vec<SigningKeyState> = entries.iter().map(|e| e.next).collect();
        let signed = self.hash(zone, &next);
        for e in &entries {
            if !signs(&e.auth_data, &signed) {
                return Err("bad-signature: a witness does not sign this message".into());
            }
        }
        Ok(PrivacyPreservingTransaction::new(self.message.clone(), PpWitnessSet::from_raw_parts(entries, self.proof.clone())))
    }
}

/// Where a private transaction's fee comes from: the fee account's current note, witnessed
/// `FeeOnly`; or a credit the same transaction promotes into it (a top-up), whose witness the
/// caller already holds.
enum Fee {
    Note(PrivateFee),
    Credit { amount: u128, inbox: AccountId },
    /// LEZ v0.4.1: paid outside the proof by a public signer, which declares it in the message
    /// (a FeeDeclaration it signs), as LEZ's wallet does when no private payer can pay.
    Declared { payer: AccountId },
}

/// The ciphertext padding every private transaction here asks for; a claim's filler note matches it.
const PAD: u32 = 1024;

/// What a private transaction carries besides its instruction: private payees to seal to
/// (exo-ea3), recovery bindings it registers on chain, and deposits it collects (claims).
#[derive(Default)]
pub struct Extras {
    pub seals: Vec<Recipient>,
    pub recoveries: Vec<RecipientEncryption>,
    pub claims: Vec<MessageWitness>,
}

/// The seal for a durable async message: the one recipient whose address it goes to, under a fresh
/// ephemeral key. A message to anyone else is refused, since only the recipients a caller names
/// are ever paid privately (a private payee, exo-05f).
fn seal_for(seals: &[Recipient], body: &MessageBody) -> Result<RecipientEncryption, lee::error::LeeError> {
    seals
        .iter()
        .find(|r| r.address() == body.to.account_id)
        .map(|r| RecipientEncryption { recipient: r.clone(), esk: EphemeralSecretKey(random32()) })
        .ok_or_else(|| lee::error::LeeError::InvalidInput(format!("no seal for an async message to {:?}", body.to)))
}

impl Msig {
    /// A multisig over a public PDA.
    pub fn public(program: AccountId, create_key: Key) -> Self {
        Self { program, create_key, placement: Placement::Public, keys: None, undisclosed: None, guest: crate::program(), pricing: None }
    }

    /// A multisig over a group-owned private PDA. Every member derives the same keys from the
    /// group secret: the PDA's from (the program's image, the seed), the fee account's from
    /// `fee_derivation_id` (D17).
    pub fn private(program: AccountId, image: &ProgramId, create_key: Key, group: &GroupKeyHolder) -> Self {
        let pda = group.derive_keys_for_pda(image, &seed(&create_key));
        let fee = group.derive_regular_shared_account_keys(&fee_derivation_id(&create_key));
        let placement = Placement::Private { npk: pda.generate_nullifier_public_key(), vpk: pda.generate_viewing_public_key() };
        Self { program, create_key, placement, keys: Some(GroupKeys { pda, fee }), undisclosed: None, guest: crate::program(), pricing: None }
    }

    /// Prove with `guest` instead of the embedded program. A private multisig's keys derive from
    /// the image id the caller passed to `private`, so pass this guest's.
    pub fn with_guest(mut self, guest: Program) -> Self {
        self.guest = guest;
        self
    }

    /// Price every private transaction's fee at these base fees (LEZ v0.4.1: the next block's
    /// ceilings, `getFeeState`): `prove` runs the transaction unproven, measures what the zone
    /// charges (its effect cycles and its bytes, the proof at LEZ's fixed size) and pays
    /// `private_reserve` of that. Without it, the fee is the amount the caller passed.
    pub fn with_fee_pricing(mut self, exec_ceiling: u64, stor_ceiling: u64) -> Self {
        self.pricing = Some((exec_ceiling, stor_ceiling));
        self
    }

    /// This multisig, its fees paid from `payer`'s fee account. After a rotation (D19) the old
    /// account's transactions (the rotation itself, a sweep, a late deposit) are paid from the
    /// successor's fee account: the old one is swept first and may be drained by a removed member.
    pub fn paying_fees_of(&self, payer: &Msig) -> Msig {
        let mut m = self.clone();
        if let (Some(k), Some(p)) = (m.keys.as_mut(), payer.keys.as_ref()) {
            k.fee = p.fee.clone();
        }
        m
    }

    /// D18: private executions claim only that SOME immutable program ran (its header's mirror
    /// commitment is in the set), never which. The program must be deployed immutable at
    /// `self.program`; `proof` is the mirror commitment's membership proof, read from the zone.
    pub fn with_undisclosed(mut self, header: ProgramHeader, proof: MembershipProof) -> Self {
        self.undisclosed = Some((header, proof));
        self
    }

    fn keys(&self) -> &GroupKeys {
        self.keys.as_ref().expect("a private multisig holds its group's keys")
    }

    /// The group's fee account (D17), for a private multisig.
    pub fn fee_account(&self) -> Option<AccountId> {
        self.keys.as_ref().map(|k| {
            AccountId::for_regular_private_account(&k.fee.generate_nullifier_public_key(), &k.fee.generate_viewing_public_key())
        })
    }

    pub fn account(&self) -> AccountId {
        multisig_account(&self.program, &self.create_key, &self.placement)
    }

    /// The multisig's id as proposals name it.
    pub fn key(&self) -> Key {
        key_of(&self.account())
    }

    /// The actor every instruction is delivered to.
    pub fn root(&self) -> Actor {
        Actor::new(self.account(), self.program)
    }

    pub fn envelope(&self, op: Instruction) -> ProgramInstruction {
        ProgramInstruction { create_key: self.create_key, placement: self.placement.clone(), op }
    }

    /// The public actors the transaction declares: the root, then what the outflow touches.
    pub fn public_actors(&self, op: &Instruction) -> Vec<Actor> {
        let a = self.account();
        let mut actors = vec![self.root()];
        match msig_core::claims(op).ok().and_then(|c| c.outflow) {
            None => {}
            Some(Outflow::Pay { to, .. }) => {
                actors.push(Actor::native_balance(a));
                actors.push(Actor::native_balance(AccountId::new(to)));
            }
            Some(Outflow::Invoke { rows, .. }) => {
                actors.extend(rows.iter().map(|r| Actor::new(AccountId::new(r.account), AccountId::new(r.program))));
            }
        }
        actors
    }

    /// A public A is admitted on Create by evidence that it is the PDA of (P, seed).
    pub fn admission(&self, op: &Instruction) -> Vec<PublicAccountEvidence> {
        match (op, &self.placement) {
            (Instruction::Create { .. }, Placement::Public) => {
                vec![PublicAccountEvidence::Pda { program: self.program, seed: seed(&self.create_key) }]
            }
            _ => vec![],
        }
    }

    /// The public message for `op`. `nonces` are the signers' (a fee payer's), `fee` its
    /// declaration (None only for a fee-exempt system transaction or LEE's own test state).
    pub fn public_message(
        &self,
        op: Instruction,
        nonces: BTreeMap<AccountId, Nonce>,
        fee: Option<FeeDeclaration>,
    ) -> public_transaction::Message {
        // v0.4.1: each declared actor names whether the signatures authorize it. None do here: the
        // multisig's authority is its members' approvals, which the program checks, and the fee
        // payer is authorized for its fee alone by signing.
        let actors = self.public_actors(&op).into_iter().map(|a| (a, Authority::None));
        let admission = self.admission(&op);
        let message = Program::serialize_message(self.envelope(op)).expect("borsh");
        public_transaction::Message::new(self.root(), message, actors, nonces, fee, admission)
    }

    /// The private PDA's witness: an Init before Create, else an Update over its current note.
    pub fn pda_witness(&self, pre: Option<(Account, MembershipProof)>) -> PrivateWitness {
        let k = &self.keys().pda;
        PrivateWitness {
            vpk: k.generate_viewing_public_key(),
            random_seed: random32(),
            kind: WitnessKind::Pda { nsk: k.nullifier_secret_key(), binding: (self.program, seed(&self.create_key)) },
            nullifier: match pre {
                None => NullifierWitness::Init { commitment_root: DUMMY_COMMITMENT_HASH },
                Some((account, membership_proof)) => NullifierWitness::Update { account, membership_proof },
            },
            address_openings: Default::default(),
            signer_programs: Default::default(),
        }
    }

    /// The fee account's witness: `FeeOnly`, so the proof authorizes it for the fee entry and
    /// nothing else (D17).
    pub fn fee_witness(&self, note: Account, proof: MembershipProof) -> PrivateWitness {
        let k = &self.keys().fee;
        PrivateWitness {
            vpk: k.generate_viewing_public_key(),
            random_seed: random32(),
            kind: WitnessKind::Regular(RegularKey::FeeOnly(k.authorization_secret_key)),
            nullifier: NullifierWitness::Update { account: note, membership_proof: proof },
            address_openings: Default::default(),
            signer_programs: Default::default(),
        }
    }

    /// The public actors a private execution declares: what `public_actors` lists, less the
    /// multisig's own account, which is private here.
    pub fn private_public_actors(&self, op: &Instruction) -> Vec<Actor> {
        let a = self.account();
        self.public_actors(op).into_iter().filter(|x| x.account_id != a).collect()
    }

    /// Proves `op` over the private PDA. `public_states` holds the current state of every public
    /// actor the transaction declares (the payee's balance, the fee inbox's), as the zone holds it.
    /// `RISC0_DEV_MODE` decides whether the proof is real.
    pub fn private_tx(
        &self,
        op: Instruction,
        pre: Option<(Account, MembershipProof)>,
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
    ) -> Result<Proven, lee::error::LeeError> {
        self.private_tx_sealed(op, pre, fee, public_states, &[])
    }

    /// `private_tx`, paying private payees: each credit to one of `seals`' addresses is not
    /// declared public but sealed to that recipient and published, for its owner alone to open and
    /// claim in a transaction of its own. Nothing in the proof names the payee.
    pub fn private_tx_sealed(
        &self,
        op: Instruction,
        pre: Option<(Account, MembershipProof)>,
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
        seals: &[Recipient],
    ) -> Result<Proven, lee::error::LeeError> {
        self.private_tx_with(op, pre, fee, public_states, Extras { seals: seals.to_vec(), ..Default::default() })
    }

    /// `private_tx` with everything a private transaction may also carry (`Extras`): payees sealed
    /// to, recovery bindings registered (the vault's at Create), deposits collected.
    pub fn private_tx_with(
        &self,
        op: Instruction,
        pre: Option<(Account, MembershipProof)>,
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
        extras: Extras,
    ) -> Result<Proven, lee::error::LeeError> {
        let private: Vec<AccountId> = extras.seals.iter().map(Recipient::address).collect();
        let mut actors: Vec<Actor> =
            self.private_public_actors(&op).into_iter().filter(|x| !private.contains(&x.account_id)).collect();
        let message = Program::serialize_message(self.envelope(op))?;
        let root = TransactionEntry::Sync(RootCall { to: self.root(), message });
        let fee = fee.map(Fee::Note);
        self.prove(root, &mut actors, vec![], vec![self.pda_witness(pre)], fee, public_states, BTreeMap::new(),
                   &[self.account()], &extras)
    }

    /// The vault as a recipient: its private PDA's keys. Bound on chain (`vault_binding` in Create's
    /// recoveries), it lets anyone pay the vault's address from a public account; the payment is
    /// published in the clear for the group to collect (`inbound`, `claim`).
    pub fn vault_recipient(&self) -> Recipient {
        let k = &self.keys().pda;
        Recipient {
            npk: k.generate_nullifier_public_key(),
            vpk: k.generate_viewing_public_key(),
            kind: PrivateAccountKind::Pda { account_id: self.program, seed: seed(&self.create_key) },
            opening: None,
        }
    }

    /// The vault's recovery binding, for a private transaction's `recoveries`.
    pub fn vault_binding(&self) -> RecipientEncryption {
        RecipientEncryption { recipient: self.vault_recipient(), esk: EphemeralSecretKey(random32()) }
    }

    /// A deposit to the vault from outside the group, from a publication the zone holds: its body
    /// when the message is addressed to the vault and the vault's recovery binding opens with the
    /// group's keys. LEZ v0.4.1 publishes a clear message bare and serves each address's binding
    /// beside the page (`getPublications`' `recovery_bindings`), where v0.4.0-rc3 carried it in
    /// the publication.
    pub fn inbound(&self, publication: &Publication, bindings: &BTreeMap<AccountId, EncryptedNote>) -> Option<MessageBody> {
        self.inbound_with(publication, bindings.get(&self.account()))
    }

    /// `inbound`, given the vault's recovery binding as the zone holds it (`V03State::recovery_binding`).
    pub fn inbound_with(&self, publication: &Publication, recovery: Option<&EncryptedNote>) -> Option<MessageBody> {
        let Publication::Clear(body) = publication else { return None };
        if body.to.account_id != self.account() {
            return None;
        }
        let recovery = recovery?;
        let vsk = &self.keys.as_ref()?.pda.viewing_secret_key;
        Recipient::recover(body.to.account_id, recovery, &vsk.d, &vsk.z).map(|_| body.clone())
    }

    /// The nullifier a deposit's claim spends: once the chain holds it, the deposit is collected.
    /// Read from blocks, it tells a member who lost the room's cursor which deposits are taken.
    pub fn deposit_nullifier(&self, publication: &Publication, position: u64) -> Option<Nullifier> {
        let k = &self.keys.as_ref()?.pda;
        Some(Nullifier::for_message(&k.nullifier_secret_key(), &publication.commitment(), position))
    }

    /// The claim that collects a deposit inside the next private transaction: its body and the
    /// membership path of its leaf (`getMessagePath`), with a filler note the padding's length.
    pub fn claim(&self, body: MessageBody, membership_proof: MembershipProof) -> MessageWitness {
        let throwaway = lee_core::encryption::ViewingPublicKey::from_seed(&random32(), &random32());
        let (_, epk) = SharedSecretKey::encapsulate(&throwaway);
        let mut pad = vec![0u8; PAD as usize];
        getrandom_vec(&mut pad);
        MessageWitness {
            body,
            rho: None,
            membership_proof,
            filler: DummyOutput {
                commitment_seed: random32(),
                note: EncryptedNote { ciphertext: lee_core::encryption::Ciphertext::from_inner(pad), epk },
            },
        }
    }

    /// A deposit into the private vault: a native transfer from the public account `from`, which
    /// signs the result's `hash()`; the vault's credit is promoted into its note in the same proof.
    pub fn deposit_tx(
        &self,
        from: AccountId,
        from_nonce: u128,
        amount: u128,
        pre: Option<(Account, MembershipProof)>,
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
    ) -> Result<Proven, lee::error::LeeError> {
        let sender = Actor::native_balance(from);
        let message = borsh::to_vec(&NativeMessage::Transfer { to: self.account(), amount }).expect("borsh");
        let root = TransactionEntry::Sync(RootCall { to: sender, message });
        self.prove(root, &mut vec![sender], vec![from], vec![self.pda_witness(pre)], fee.map(Fee::Note), public_states,
                   BTreeMap::from([(from, Nonce(from_nonce))]), &[self.account()], &Extras::default())
    }

    /// A top-up of the group's fee account (D17) from the public account `from`, which signs the
    /// result's `hash()`. The credit is promoted into the fee account's note, witnessed with its full
    /// key (every member holds it), so the group starts with no funds of its own. LEZ v0.4.1: the
    /// depositor pays this transaction's fee publicly, declared in the message it signs. A fee paid
    /// in the proof by the fee account would need a fallback the zone can settle alone when the
    /// public debit fails, which an account with no note yet cannot give ("a public part that can
    /// fail but no fee fallback"). `pre` is the fee account's current note, None the first time.
    pub fn top_up_fee_tx(
        &self,
        from: AccountId,
        from_nonce: u128,
        amount: u128,
        pre: Option<(Account, MembershipProof)>,
        public_states: HashMap<Actor, ActorState>,
    ) -> Result<Proven, lee::error::LeeError> {
        let sender = Actor::native_balance(from);
        let to = self.fee_account().expect("a private multisig has a fee account");
        let message = borsh::to_vec(&NativeMessage::Transfer { to, amount }).expect("borsh");
        let root = TransactionEntry::Sync(RootCall { to: sender, message });
        let k = &self.keys().fee;
        let witness = PrivateWitness {
            vpk: k.generate_viewing_public_key(),
            random_seed: random32(),
            kind: WitnessKind::Regular(RegularKey::Authorized(k.authorization_secret_key)),
            nullifier: match pre {
                None => NullifierWitness::Init { commitment_root: DUMMY_COMMITMENT_HASH },
                Some((account, membership_proof)) => NullifierWitness::Update { account, membership_proof },
            },
            address_openings: Default::default(),
            signer_programs: Default::default(),
        };
        self.prove(root, &mut vec![sender], vec![from], vec![witness], Some(Fee::Declared { payer: from }),
                   public_states, BTreeMap::from([(from, Nonce(from_nonce))]), &[to], &Extras::default())
    }

    /// D19: proves a rotation, `op` an `Execute` or `ExecuteQueued` of an approved `Rotate` naming
    /// `next`'s create key and account. One proof over both private PDAs: this one's note (`pre`)
    /// is updated to its retired record, `next`'s is created (Init) with the handed-over state and
    /// the whole balance, promoted from this account's transfer. The fee comes from `next`'s fee
    /// account (`fee` is its note): sweep the old one first (`fee_sweep_tx`). The successor's
    /// recovery binding is registered, so it can be paid from outside the group. `next` must prove
    /// with this guest (`with_guest`). Read `next`'s note back with `Proven::note_of(next)`.
    pub fn rotate_tx(
        &self,
        next: &Msig,
        op: Instruction,
        pre: (Account, MembershipProof),
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
    ) -> Result<Proven, lee::error::LeeError> {
        self.successor_tx(next, op, pre, None, fee, public_states, vec![])
    }

    /// D19: proves a `Sweep` at this retired multisig: everything it holds (a deposit that reached
    /// it after the rotation) goes to `next`, whose note (`next_pre`) takes the credit. Fee from
    /// `next`'s fee account.
    pub fn sweep_tx(
        &self,
        next: &Msig,
        pre: (Account, MembershipProof),
        next_pre: (Account, MembershipProof),
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
    ) -> Result<Proven, lee::error::LeeError> {
        self.sweep_tx_collecting(next, pre, next_pre, fee, public_states, vec![])
    }

    /// `sweep_tx`, also collecting deposits paid to this retired vault's address from outside the
    /// group (`claims`, from its recovery binding: `inbound`, `claim`). A claimed credit lands in
    /// this account before the root call runs, so the sweep forwards it with the rest.
    pub fn sweep_tx_collecting(
        &self,
        next: &Msig,
        pre: (Account, MembershipProof),
        next_pre: (Account, MembershipProof),
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
        claims: Vec<MessageWitness>,
    ) -> Result<Proven, lee::error::LeeError> {
        self.successor_tx(next, Instruction::Sweep, pre, Some(next_pre), fee, public_states, claims)
    }

    fn successor_tx(
        &self,
        next: &Msig,
        op: Instruction,
        pre: (Account, MembershipProof),
        next_pre: Option<(Account, MembershipProof)>,
        fee: Option<PrivateFee>,
        public_states: HashMap<Actor, ActorState>,
        claims: Vec<MessageWitness>,
    ) -> Result<Proven, lee::error::LeeError> {
        let old = self.paying_fees_of(next);
        let mut actors = old.private_public_actors(&op);
        let message = Program::serialize_message(old.envelope(op))?;
        let root = TransactionEntry::Sync(RootCall { to: old.root(), message });
        // The successor's recovery binding is registered once, when it is created (a binding exists
        // once per account).
        let recoveries = if next_pre.is_none() { vec![next.vault_binding()] } else { vec![] };
        let witnesses = vec![old.pda_witness(Some(pre)), next.pda_witness(next_pre)];
        let extras = Extras { recoveries, claims, ..Default::default() };
        // the successor takes the forwarded balance; a collected deposit lands in this account first
        old.prove(root, &mut actors, vec![], witnesses, fee.map(Fee::Note), public_states, BTreeMap::new(),
                  &[next.account(), self.account()], &extras)
    }

    /// D19: before a rotation, moves the old fee account's whole balance (`amount`, its note
    /// `old_note`) into this successor's fee account, which pays this transaction's fee out of the
    /// credit, as a top-up does. Separate from the rotation because a transaction has one root
    /// call and the program does not hold the fee account. `pre` is this fee account's note, None
    /// the first time. The old fee account's new note: `Proven::fee_note_of(old)`.
    #[allow(clippy::too_many_arguments)]
    pub fn fee_sweep_tx(
        &self,
        old: &Msig,
        old_note: (Account, MembershipProof),
        amount: u128,
        pre: Option<(Account, MembershipProof)>,
        fee_amount: u128,
        inbox: AccountId,
        public_states: HashMap<Actor, ActorState>,
    ) -> Result<Proven, lee::error::LeeError> {
        let from = old.fee_account().expect("a private multisig has a fee account");
        let to = self.fee_account().expect("a private multisig has a fee account");
        let message = borsh::to_vec(&NativeMessage::Transfer { to, amount }).expect("borsh");
        let root = TransactionEntry::Sync(RootCall { to: Actor::native_balance(from), message });
        // v0.4.1: an authorized witness grants the root only the programs it names; the old fee
        // account is debited by the native program, the new one only credited
        let authorized = |k: &PrivateKeyHolder, pre: Option<(Account, MembershipProof)>, debited: bool| PrivateWitness {
            vpk: k.generate_viewing_public_key(),
            random_seed: random32(),
            kind: WitnessKind::Regular(RegularKey::Authorized(k.authorization_secret_key)),
            nullifier: match pre {
                None => NullifierWitness::Init { commitment_root: DUMMY_COMMITMENT_HASH },
                Some((account, membership_proof)) => NullifierWitness::Update { account, membership_proof },
            },
            address_openings: Default::default(),
            signer_programs: if debited { [NATIVE_TOKEN_PROGRAM_ID].into() } else { Default::default() },
        };
        let witnesses = vec![authorized(&old.keys().fee, Some(old_note), true), authorized(&self.keys().fee, pre, false)];
        self.prove(root, &mut vec![], vec![], witnesses, Some(Fee::Credit { amount: fee_amount, inbox }), public_states,
                   BTreeMap::new(), &[to], &Extras::default())
    }

    #[allow(clippy::too_many_arguments)]
    fn prove(
        &self,
        root: TransactionEntry<lee_core::MessageWitness>,
        actors: &mut Vec<Actor>,
        authorized: Vec<AccountId>,
        mut witnesses: Vec<PrivateWitness>,
        fee: Option<Fee>,
        public_states: HashMap<Actor, ActorState>,
        nonces: BTreeMap<AccountId, Nonce>,
        promote: &[AccountId],
        extras: &Extras,
    ) -> Result<Proven, lee::error::LeeError> {
        let payer = self.fee_account().expect("private");
        let mut declared_by = None;
        let transfer = fee.and_then(|f| {
            let (amount, inbox) = match f {
                Fee::Note(f) => {
                    witnesses.push(self.fee_witness(f.note, f.proof));
                    (f.amount, f.inbox)
                }
                Fee::Credit { amount, inbox } => (amount, inbox),
                Fee::Declared { payer } => {
                    declared_by = Some(payer);
                    return None;
                }
            };
            actors.push(Actor::native_balance(inbox));
            Some(FeeTransfer { payer, recipient: inbox, amount, refund_to: None, tip: 0 })
        });
        // v0.4.1: a declared public actor is authorized only when it carries Signer authority and
        // its account signs (a depositor's native balance); every other is not
        let declared: Vec<(Actor, Authority)> = actors
            .iter()
            .map(|a| (*a, if authorized.contains(&a.account_id) { Authority::Signer } else { Authority::None }))
            .collect();
        let mut input = ProvingInput {
            claims: extras.claims.clone(),
            root,
            public_context: PublicExecutionContext::new(declared, authorized),
            private_witnesses: witnesses,
            dummy_inputs: vec![],
            ciphertext_padding: Some(PAD),
            recoveries: extras.recoveries.clone(),
            private_promotions: Default::default(),
            fee: transfer,
        };
        let simulation = Simulation { public_actor_states: public_states, admitted_accounts: None };
        let mut programs = ProgramCatalog::from([(self.program, self.guest.clone())]);
        if let Some((header, proof)) = &self.undisclosed {
            programs = programs.with_undisclosed(self.program, *header, proof.clone());
        }
        let mut measured = (0, 0);
        if let (Some((exec, stor)), true) = (self.pricing, input.fee.is_some()) {
            let (cycles, bytes) = within_bounds(measure(&input, &simulation, &programs, &nonces, None, promote, &extras.seals)?)?;
            measured = (cycles, bytes);
            let amount = private_reserve(cycles, bytes, exec, stor);
            if let Some(f) = input.fee.as_mut() {
                f.amount = amount;
            }
        }
        // a fee a public signer declares: a gas limit over the measured cycles and the proof's
        // verification, capped at the next block's ceilings for the measured size
        let declaration = match declared_by {
            None => None,
            Some(payer) => Some(match self.pricing {
                None => FeeDeclaration { payer, gas_limit: fee_core::market::PRIVATE_VERIFY_GAS + 2_000_000, tip: 0, max_fee: 0 },
                Some((exec, stor)) => {
                    let probe = FeeDeclaration { payer, gas_limit: 0, tip: 0, max_fee: 0 };
                    let (cycles, bytes) = within_bounds(measure(&input, &simulation, &programs, &nonces, Some(probe), promote, &extras.seals)?)?;
                    measured = (cycles, bytes);
                    let gas_limit = declared_gas_limit(cycles);
                    FeeDeclaration { payer, gas_limit, tip: 0, max_fee: fee_core::assess::fee_for(gas_limit, bytes, 0, exec, stor) }
                }
            }),
        };
        let paid = input.fee.as_ref().map_or(declaration.map_or(0, |d| d.max_fee), |f| f.amount);
        let (output, proof) = lee::execute_and_prove(
            input,
            &simulation,
            &programs,
            |_| SenderPresentation::Canonical,
            |_, body: &MessageBody| promote.contains(&body.to.account_id),
            |bodies: &[MessageBody]| choose(&extras.seals, bodies),
        )?;
        let actions = output.execution.private_actions.clone();
        let post = self.decrypt(&actions);
        let fee_post = self.decrypt_fee(&actions);
        let mut message = PpMessage::from_circuit_output(nonces, output);
        message.fee = declaration;
        Ok(Proven { message, proof, post, fee_post, actions, fee: paid, cycles: measured.0, bytes: measured.1 })
    }

    /// The multisig's note among a transaction's private actions, as a member decrypts it.
    pub fn decrypt(&self, actions: &[PrivateAction]) -> Option<Account> {
        decrypt_with(&self.keys.as_ref()?.pda, self.account(), actions)
    }

    /// The fee account's note among a transaction's private actions.
    pub fn decrypt_fee(&self, actions: &[PrivateAction]) -> Option<Account> {
        decrypt_with(&self.keys.as_ref()?.fee, self.fee_account()?, actions)
    }

    /// What the program's shard holds (D19): an active multisig, or a retired one naming its
    /// successor.
    pub fn stored_of(&self, account: &Account) -> Option<Stored> {
        Stored::decode(account.data.actor_state(self.program).as_ref())
    }

    /// The multisig's state from its account: the program's own actor state (None once retired).
    pub fn state_of(&self, account: &Account) -> Option<State> {
        let data: &[u8] = account.data.actor_state(self.program).as_ref();
        if data.is_empty() {
            return None;
        }
        borsh::from_slice(data).ok()
    }
}

/// An account's new note among a transaction's private actions. A note is keyed by its action's
/// nullifier, but the commitments are not kept in the same action as the note they commit to
/// (`PrivateAction`'s own comment), so the decrypted account is checked against every commitment
/// the transaction makes.
fn decrypt_with(k: &PrivateKeyHolder, id: AccountId, actions: &[PrivateAction]) -> Option<Account> {
    // LEZ v0.4.1 keys a note by the commitment it opens (v0.4.0-rc3: by its action's nullifier),
    // and that commitment may sit in another action, so each is tried
    let vsk = &k.viewing_secret_key;
    actions.iter().find_map(|action| {
        let ss = SharedSecretKey::decapsulate(&action.encrypted_post_state.epk, &vsk.d, &vsk.z)?;
        actions.iter().find_map(|x| {
            let (_, account) = EncryptionScheme::decrypt(&action.encrypted_post_state.ciphertext, &ss, &x.commitment)?;
            (Commitment::new(&id, &account) == x.commitment).then_some(account)
        })
    })
}

/// How each durable async message is published (LEZ v0.4.1 chooses for all at once): sealed to
/// the one recipient whose address it goes to; a message to anyone else is refused (`seal_for`).
fn choose(seals: &[Recipient], bodies: &[MessageBody]) -> Result<Vec<PublicationMode>, lee::error::LeeError> {
    bodies.iter().map(|b| seal_for(seals, b).map(PublicationMode::Sealed)).collect()
}

/// What LEZ v0.4.1 charges a private transaction for: its effect cycles and its charged bytes,
/// measured on an unproven run whose in-proof fee is zero (the amount is fixed-width, so the size
/// does not depend on it), with `declared` in the message when a public signer pays, each signer's
/// witness at its full size and the proof at LEZ's fixed size, as LEZ's wallet measures it.
#[allow(clippy::too_many_arguments)]
fn measure(
    input: &ProvingInput,
    simulation: &Simulation,
    programs: &ProgramCatalog,
    nonces: &BTreeMap<AccountId, Nonce>,
    declared: Option<FeeDeclaration>,
    promote: &[AccountId],
    seals: &[Recipient],
) -> Result<(u64, u64), lee::error::LeeError> {
    let mut free = input.clone();
    if let Some(f) = free.fee.as_mut() {
        f.amount = 0;
    }
    let cycles = lee::simulate_privacy_preserving_transaction(
        &free,
        simulation,
        programs,
        |_| SenderPresentation::Canonical,
        |_, body: &MessageBody| promote.contains(&body.to.account_id),
    )?;
    let output = lee::execute_unproven(
        free,
        simulation,
        programs,
        |_| SenderPresentation::Canonical,
        |_, body: &MessageBody| promote.contains(&body.to.account_id),
        |bodies: &[MessageBody]| choose(seals, bodies),
    )?;
    let mut message = PpMessage::from_circuit_output(nonces.clone(), output);
    message.fee = declared;
    let key = SigningKeyState { key_type: lee_core::signing_key::KeyType::Schnorr, key_commitment: [0; 32] };
    let entries = nonces
        .values()
        .map(|n| WitnessEntry { auth_data: vec![0; if *n == Nonce(0) { 129 } else { 96 }], next: key })
        .collect();
    let tx = PrivacyPreservingTransaction::new(message, PpWitnessSet::from_raw_parts(entries, Proof::from_inner(Vec::new())));
    let bytes = common::transaction::LeeTransaction::PrivacyPreserving(tx)
        .charged_bytes()
        .map_err(|e| lee::error::LeeError::InvalidInput(format!("measuring the transaction: {e}")))?;
    Ok((cycles, bytes))
}

/// Whether a witness entry's authentication data signs `message`: a BIP-340 signature by the key
/// it reveals (64-byte signature, then the 32-byte key), after, at nonce 0, the account's initial
/// key state (33 bytes), which must be that key's (LEZ v0.4.1's Schnorr scheme).
pub fn signs(auth_data: &[u8], message: &[u8; 32]) -> bool {
    use lee::signature::KeyScheme as _;
    let (initial, rest) = match auth_data.len() {
        96 => (None, auth_data),
        129 => (Some(&auth_data[..33]), &auth_data[33..]),
        _ => return false,
    };
    let Ok(pk) = PublicKey::try_new(rest[64..].try_into().expect("32 bytes")) else { return false };
    if let Some(initial) = initial {
        if borsh::from_slice::<SigningKeyState>(initial).ok() != Some(Schnorr::key_state(&pk)) {
            return false;
        }
    }
    let sig = Signature { value: rest[..64].try_into().expect("64 bytes") };
    Schnorr::verify(&pk, message, &sig).is_ok()
}

/// Each secret's signer at its account's nonce in `nonces`, a Schnorr key rotating to the next
/// nonce's (LEZ v0.4.1). A secret whose account `nonces` does not name is a caller's error.
pub fn signers_for(nonces: &BTreeMap<AccountId, Nonce>, secrets: &[&PublicAccountSecret]) -> Vec<Signer> {
    use lee_core::signing_key::KeyType;
    secrets
        .iter()
        .map(|s| {
            let id = lee::signature::public_account_id(s);
            let nonce = *nonces.get(&id).unwrap_or_else(|| panic!("signer {id} is not in the message's nonces"));
            Signer::new(s, nonce, KeyType::Schnorr, KeyType::Schnorr)
        })
        .collect()
}

fn random32() -> [u8; 32] {
    // The seed only blinds the note; any unpredictable value does.
    let mut b = [0u8; 32];
    getrandom(&mut b);
    b
}

fn getrandom_vec(b: &mut [u8]) {
    use std::io::Read;
    std::fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(b)).expect("/dev/urandom");
}

fn getrandom(b: &mut [u8; 32]) {
    use std::io::Read;
    std::fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(b)).expect("/dev/urandom");
}

/// The zone's fee inbox: every in-proof fee goes to it (fee_core).
pub fn fee_inbox() -> AccountId {
    fee_core::compute_fee_inbox_account_id(fee_core::fee_account_id())
}

/// The reserve a private transaction carries: LEZ's private fee
/// (`(PRIVATE_VERIFY_GAS + effect cycles)·exec + charged bytes·stor`) at the next block's highest
/// base fees, so it still covers the fee if the market steps once. LEZ v0.4.1 charges a private
/// transaction by its size (v0.4.0-rc3: a flat `PRIVATE_GAS_STOR`), so the bytes are measured
/// (`Msig::with_fee_pricing`).
pub fn private_reserve(effect_cycles: u64, charged_bytes: u64, next_exec_ceiling: u64, next_stor_ceiling: u64) -> u128 {
    fee_core::assess::private_fee_required(effect_cycles, charged_bytes, next_exec_ceiling, next_stor_ceiling)
}

/// The effect cycles a private lez-msig transaction's public part may meter: a public payee's
/// credit, a deposit's or top-up's public debit, a Call's public rows. The executor refuses to prove
/// one that meters more (`fee-over-bound`), so the bounds below hold for every fee it pays, and a
/// member's client can judge a fee account (and a top-up's payer) before anything is built.
/// Measured on LEE v0.4.1 state (`v04_fee_bound.rs`): every step here meters well under it.
pub const PRIVATE_EFFECT_CYCLES_BOUND: u64 = 200_000;

/// A private transaction's in-proof fee at most, at these base fees: what a fee account must hold
/// for the next one (`fee-too-low`, Muster's `feeAccountStatus`). The measured fee never exceeds it.
pub fn private_fee_bound(exec: u64, stor: u64) -> u128 {
    private_reserve(PRIVATE_EFFECT_CYCLES_BOUND, PRIVATE_TX_BYTES_BOUND, exec, stor)
}

/// The gas limit a top-up's payer declares for `cycles` measured: the proof's verification, the
/// cycles and an eighth more, and 20,000 of slack.
pub fn declared_gas_limit(cycles: u64) -> u64 {
    (fee_core::market::PRIVATE_VERIFY_GAS + cycles + cycles / 8 + 20_000).min(fee_core::market::MAX_GAS_EXEC)
}

/// A top-up's declared fee at most, at these base fees: what its payer must hold beside the amount.
/// The declared cap never exceeds it.
pub fn top_up_fee_bound(exec: u64, stor: u64) -> u128 {
    fee_core::assess::fee_for(declared_gas_limit(PRIVATE_EFFECT_CYCLES_BOUND), PRIVATE_TX_BYTES_BOUND, 0, exec, stor)
}

/// A measurement within the bounds every fee bound assumes, else the refusal that keeps them true.
fn within_bounds((cycles, bytes): (u64, u64)) -> Result<(u64, u64), lee::error::LeeError> {
    if cycles > PRIVATE_EFFECT_CYCLES_BOUND || bytes > PRIVATE_TX_BYTES_BOUND {
        return Err(lee::error::LeeError::InvalidInput(format!(
            "fee-over-bound: the transaction meters {cycles} effect cycles and {bytes} charged bytes, past the \
             {PRIVATE_EFFECT_CYCLES_BOUND} and {PRIVATE_TX_BYTES_BOUND} its fee is bounded by"
        )));
    }
    Ok((cycles, bytes))
}

/// The charged size a private lez-msig transaction stays under: LEZ's fixed proof size and 16 KiB
/// for the rest (3 to 7 KB measured on a local v0.4.1 zone: a Create, a deposit, a payment; each
/// private action's note is padded to 1 KiB, at most 8 of them). What a fee account is judged
/// against before any transaction is built (D17's `low` and `covers`), and `fee-too-low`'s bound.
pub const PRIVATE_TX_BYTES_BOUND: u64 = fee_core::market::PROOF_BYTES + 16_384;

/// The native balance's actor state as a public account holds it (a payee's, the fee inbox's).
pub fn native_state(account: &Account) -> ActorState {
    account.data.actor_state(NATIVE_TOKEN_PROGRAM_ID).clone()
}

/// The vault's balance: the native balance of the multisig's account.
pub fn vault_balance(account: &Account) -> u128 {
    account.data.native_balance().unwrap_or(0)
}
