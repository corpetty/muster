//! The fee bounds a member's client judges before anything is built (LEZ v0.4.1): every private
//! step's measured fee, and a top-up's declared cap, stay within `private_fee_bound` and
//! `top_up_fee_bound`, which Muster's `privateReserve` / `topUpFeeBound` mirror. On LEE's own state,
//! dev-mode proofs, priced at base fees 9/9 (`with_fee_pricing`), as the executor prices them:
//! a top-up, a private Create, a deposit, a 2-of-3 payment to a public payee, and a private Call.
//! Each step prints what it metered.

use std::collections::HashMap;

use key_protocol::key_management::group_key_holder::GroupKeyHolder;
use lee::V03State;
use lee_core::{
    account::{Account, AccountId, Actor},
    native_token::{Message as NativeMessage, NATIVE_TOKEN_PROGRAM_ID},
    Commitment, MembershipProof,
};
#[allow(unused_imports)]
use lee::test_utils::{privacy_witness_for, signed_by, witness_for, TestSigner};
use msig_core::sign::Signer;
use msig_core::*;
use msig_host04::{
    native_state, private_fee_bound, program, top_up_fee_bound, Msig, PrivateFee, Proven, PRIVATE_EFFECT_CYCLES_BOUND,
    PRIVATE_TX_BYTES_BOUND,
};

const ZONE: Key = [0x2e; 32];
const INBOX: [u8; 32] = [0xfe; 32];
const PAYEE: [u8; 32] = [0x0e; 32];
const CEILING: u64 = 9;

struct Room {
    state: V03State,
    m: Msig,
    s: Vec<Signer>,
    note: Option<Account>,
    fee_note: Account,
    block: u64,
}

impl Room {
    fn proof(&self, id: AccountId, note: &Account) -> MembershipProof {
        self.state.get_proof_for_commitment(&Commitment::new(&id, note)).expect("the note is in the set")
    }
    fn fee(&self) -> PrivateFee {
        // the amount is the bound; the proof pays what it measures
        PrivateFee { note: self.fee_note.clone(), proof: self.proof(self.m.fee_account().unwrap(), &self.fee_note),
                     amount: private_fee_bound(CEILING, CEILING), inbox: AccountId::new(INBOX) }
    }
    fn pre(&self) -> Option<(Account, MembershipProof)> {
        self.note.clone().map(|n| (n.clone(), self.proof(self.m.account(), &n)))
    }
    fn states(&self, ids: &[AccountId]) -> HashMap<Actor, lee_core::account::ActorState> {
        ids.iter().map(|id| (Actor::native_balance(*id), native_state(&self.state.get_account_by_id(*id)))).collect()
    }
    fn land(&mut self, step: &str, p: Proven, keys: &[&TestSigner], bound: u128) {
        eprintln!("{step}: {} effect cycles, {} charged bytes, fee {} (bound {bound})", p.cycles, p.bytes, p.fee);
        assert!(p.cycles <= PRIVATE_EFFECT_CYCLES_BOUND && p.bytes <= PRIVATE_TX_BYTES_BOUND, "{step}: within its bounds");
        assert!(p.fee > 0 && p.fee <= bound, "{step}: the fee {} is within the bound {bound}", p.fee);
        self.block += 1;
        let tx = lee::PrivacyPreservingTransaction::new(p.message.clone(), privacy_witness_for(&p.message, p.proof.clone(), keys));
        self.state.transition_from_privacy_preserving_transaction(&tx, self.block, self.block * 1000).expect("accepted");
        if p.post.is_some() {
            self.note = p.post;
        }
        self.fee_note = p.fee_post.expect("the fee note decrypts");
    }
}

#[test]
fn every_private_steps_fee_is_within_the_bound_a_client_checks() {
    std::env::set_var("RISC0_DEV_MODE", "1");
    let m = Msig::private(AccountId::new([0xa4; 32]), &program().id(), rand::random(), &GroupKeyHolder::new())
        .with_fee_pricing(CEILING, CEILING);
    let s: Vec<Signer> = (0..3).map(|_| Signer::random()).collect();
    let depositor = TestSigner::new(7);
    let dep = depositor.account_id();
    let (inbox, payee) = (AccountId::new(INBOX), AccountId::new(PAYEE));
    let state = V03State::new()
        .with_programs_at([(m.program, program(), false)])
        .with_public_account_balances([(inbox, 1), (payee, 1), (dep, 1_000_000_000)]);
    let mut r = Room { state, m, s, note: None, fee_note: Account::default(), block: 0 };
    let private = private_fee_bound(CEILING, CEILING);

    let p = r.m.top_up_fee_tx(dep, 0, 200_000_000, None, r.states(&[dep, inbox])).expect("top-up proves");
    r.land("top-up (declared publicly)", p, &[&depositor], top_up_fee_bound(CEILING, CEILING));

    let config = Config {
        members: r.s.iter().map(|x| Member { key: x.key(), roles: role::ALL, weight: 1 }).collect(),
        threshold: 2, timelock_ms: 0, open_execution: true, actions: action_kind::ALL, targets: vec![], limits: vec![],
    };
    let p = r.m.private_tx(Instruction::Create { zone: ZONE, config }, None, Some(r.fee()), r.states(&[inbox])).expect("create");
    r.land("create", p, &[], private);

    let p = r.m.deposit_tx(dep, 1, 50_000, r.pre(), Some(r.fee()), r.states(&[dep, inbox])).expect("deposit");
    r.land("deposit", p, &[&depositor], private);

    let pay = Proposal { multisig: r.m.key(), zone: ZONE, epoch: 0, nonce: 0, action: Action::Transfer { to: PAYEE, amount: 1_000 },
                         expires_ms: 1_000_000, proposer: r.s[0].key() };
    let ins = Instruction::Execute { proposal: pay.clone(), approvals: vec![r.s[0].approve(&pay), r.s[1].approve(&pay)], executor: None };
    let p = r.m.private_tx(ins, r.pre(), Some(r.fee()), r.states(&[payee, inbox])).expect("payment");
    r.land("a 2-of-3 payment to a public payee", p, &[], private);

    let native: Key = NATIVE_TOKEN_PROGRAM_ID.as_ref().try_into().unwrap();
    let a: Key = r.m.account().as_ref().try_into().unwrap();
    let data = borsh::to_vec(&NativeMessage::Transfer { to: payee, amount: 900 }).unwrap();
    let call = Proposal { multisig: r.m.key(), zone: ZONE, epoch: 0, nonce: 1,
                          action: Action::Call { program: native, rows: vec![Row { account: a, program: native }, Row { account: PAYEE, program: native }], data },
                          expires_ms: 1_000_000, proposer: r.s[0].key() };
    let ins = Instruction::Execute { proposal: call.clone(), approvals: vec![r.s[0].approve(&call), r.s[1].approve(&call)], executor: None };
    let p = r.m.private_tx(ins, r.pre(), Some(r.fee()), r.states(&[payee, inbox])).expect("call");
    r.land("a private Call", p, &[], private);
}

#[test]
fn the_bounds_are_the_formulas_muster_mirrors() {
    // Muster's lez/msig_gas.nim privateReserve and topUpFeeBound, at 8/8 and 10/3
    assert_eq!(private_fee_bound(8, 8), ((409_764 + PRIVATE_EFFECT_CYCLES_BOUND) * 8 + PRIVATE_TX_BYTES_BOUND * 8) as u128);
    assert_eq!(private_fee_bound(10, 3), ((409_764 + PRIVATE_EFFECT_CYCLES_BOUND) * 10 + PRIVATE_TX_BYTES_BOUND * 3) as u128);
    let gas = 409_764 + PRIVATE_EFFECT_CYCLES_BOUND + PRIVATE_EFFECT_CYCLES_BOUND / 8 + 20_000;
    assert_eq!(top_up_fee_bound(10, 3), (gas * 10 + PRIVATE_TX_BYTES_BOUND * 3) as u128);
    eprintln!("bounds at 9/9: private {}, top-up {}", private_fee_bound(9, 9), top_up_fee_bound(9, 9));
}
