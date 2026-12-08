## GENERATED from muster_module by logos_sdk lidl-gen — do not edit.
## The author supplies one `proc muster<Method>*(...)` per method.
import std/json
import logos_sdk/api

proc musterHealth(): string
proc musterIdentity(): string
proc musterDescribe(): string
proc musterSettings(): string
proc musterSet_setting(key: string, value: string): string
proc musterPropose(effect_json: string): string
proc musterTxhash(intent_id: string): string
proc musterApprove(intent_id: string, signature_hex: string): string
proc musterStatus(intent_id: string): string
proc musterSubmit(intent_id: string): string
proc musterCoordinate_join(topic: string): string
proc musterCoordinate_propose(effect_json: string): string
proc musterCoordinate_reannounce(): string
proc musterCoordinate_contribute(intent_id: string, signature_hex: string, key_ref: string): string
proc musterCoordinate_intents(): string
proc musterCoordinate_readiness(intent_id: string): string
proc musterCoordinate_decline(intent_id: string): string
proc musterCoordinate_offers(intent_id: string): string
proc musterCompose_offers(effect_json: string): string
proc musterCoordinate_share_material(intent_id: string, requirement: string, public_face: string): string
proc musterCoordinate_provenance(): string
proc musterCoordinate_proof(): string
proc musterCoordinate_verify_proof(proof_json: string): string
proc musterCoordinate_audit(intent_id: string): string
proc musterCoordinate_verify_audit(file_hex: string): string
proc musterCoordinate_flow(): string
proc musterCoordinate_graph(room_topic: string): string
proc musterCoordinate_authorization(intent_id: string): string
proc musterCoordinate_check_authorization(auth_json: string): string
proc musterCoordinate_activity(): string
proc musterConnectivity(): string
proc musterRln_status(): string
proc musterKeystore_status(): string
proc musterKeystore_requests(): string
proc musterKeystore_select(address: string): string
proc musterCoordinate_account(): string
proc musterCoordinate_submit(intent_id: string): string
proc musterCoordinate_execute(intent_id: string): string
proc musterCoordinate_available_actions(): string
proc musterCoordinate_export_outside(intent_id: string): string
proc musterCoordinate_import_outside(intent_id: string, encoded: string): string
proc musterCoordinate_propose_btc_spend(pay_to: string, amount_sat: string, fee_rate: string): string
proc musterFrost_ceremony_open(ceremony_id: string, network: string, t: string, n: string): string
proc musterFrost_ceremony_join(ceremony_id: string): string
proc musterFrost_ceremonies(): string
proc musterXmr_msig_setup_open(ceremony_id: string, chain: string, k: string, members_json: string): string
proc musterXmr_msig_setup_join(ceremony_id: string): string
proc musterXmr_msig_setups(): string
proc musterCoordinate_propose_xmr_msig(account: string, recipients_json: string, fee_cap: string, memo: string): string
proc musterXmr_msig_spends(): string
proc musterCoordinate_vote(intent_id: string): string
proc musterCoordinate_propose_split(chain: string, total: string, shares_json: string, memo: string): string
proc musterCoordinate_settle_part(intent_id: string): string
proc musterCoordinate_report_paid(intent_id: string, tx: string): string
proc musterCoordinate_confirm_part(intent_id: string, part: string, tx: string): string
proc musterCoordinate_propose_settle_up(chain: string, asset: string, memo: string): string
proc musterCoordinate_open_assets(): string
proc musterCoordinate_propose_settle_up_across(chain: string, asset: string, rates: string, memo: string): string
proc musterCoordinate_share_address(chain: string): string
proc musterCoordinate_renew_split(intent_id: string): string
proc musterCoordinate_token_info(chain: string, token: string): string
proc musterCoordinate_propose_lez(action_json: string): string
proc musterCoordinate_propose_lez_transfer(recipient: string, amount: string): string
proc musterCoordinate_propose_lez_vault_init(definition: string): string
proc musterLez_member_account(index: string): string
proc musterLez_pay(funding_code: string, amount: string): string
proc musterLez_multisig_create(threshold: string, members: string): string
proc musterLez_pending(): string
proc musterLez_msig_open(spec_json: string): string
proc musterCoordinate_disclose_my_account(spec_json: string): string
proc musterCoordinate_member_accounts(): string
proc musterCoordinate_retract_my_account(account_id: string): string
proc musterLez_msig_ceremonies(): string
proc musterCoordinate_propose_lez_msig(action_json: string): string
proc musterLez_msig_fund(account: string, amount: string): string
proc musterLez_msig_topup(account: string, amount: string): string
proc musterLez_msig_recover(account: string): string
proc musterLez_msig_sweep(account: string): string
proc musterLez_msig_state(account: string): string
proc musterCoordinate_propose_quest(terms_json: string): string
proc musterCoordinate_propose_quest_close(quest_id: string): string
proc musterCoordinate_propose_quest_cancel(quest_id: string): string
proc musterCoordinate_quest_accept(quest_id: string, account: string): string
proc musterCoordinate_quest_confirm(quest_id: string, account: string): string
proc musterCoordinate_charter(): string
proc musterCoordinate_propose_charter(spec_json: string): string
proc musterCoordinate_propose_lez_config(spec_json: string): string
proc musterCoordinate_circle(): string
proc musterCoordinate_circle_pay_in(round: string): string
proc musterCoordinate_propose_circle_payout(round: string): string
proc musterCoordinate_quests(): string
proc musterCoordinate_verify_quest(ref_json: string): string
proc musterCoordinate_accounts(): string
proc musterCoordinate_disclose_account(account_json: string): string
proc musterCoordinate_drivers(): string
proc musterCoordinate_set_policy(kind: string): string
proc musterCoordinate_policy(): string
proc musterCoordinate_request_join(): string
proc musterCoordinate_pending(): string
proc musterCoordinate_admit(identity_hex: string): string
proc musterCoordinate_post_message(body: string): string
proc musterCoordinate_messages(): string
proc musterCoordinate_members(): string
proc musterCoordinate_conversations(): string
proc musterSecurity_levels(): string
proc musterCoordinate_start_inbox(): string
proc musterCoordinate_invite(peer_chat_id_hex: string, room_topic: string, note: string): string
proc musterCoordinate_invites(): string
proc musterCoordinate_dismiss_invite(room_topic: string): string
proc musterCoordinate_leave(room_topic: string): string
proc musterCoordinate_set_room_title(room_topic: string, title: string): string
proc musterFileshare_status(): string
proc musterFileshare_share(path: string): string
proc musterFileshare_files(): string
proc musterFileshare_fetch(file_id: string, folder: string, privately: string): string
proc musterFileshare_seed(file_id: string, on: string): string
proc musterFileshare_retract(file_id: string): string
proc musterContacts(): string
proc musterContact_add(identity_hex: string, alias: string): string
proc musterContact_set_alias(identity_hex: string, alias: string): string
proc musterContact_remove(identity_hex: string): string
proc musterWallet_accounts(): string
proc musterWallet_balances(): string
proc musterWallet_summary(): string
proc musterWallet_estimate_fee(chain: string, from_id: string, to: string, asset_symbol: string, raw: string): string
proc musterWallet_send(chain: string, from_id: string, to: string, asset_symbol: string, raw: string): string
proc musterWallet_lez_setup(): string
proc musterWallet_finality(chain: string, tx_id: string): string
proc musterSupport_options(): string
proc musterSupport_send(option_id: string, from_id: string, asset_symbol: string, amount: string): string
proc musterWallet_verified_balance(account_id: string, state_root_hex: string): string

proc dispatch(meth: string, args: JsonNode): JsonNode =
  case meth
  of "health":
    %musterHealth()
  of "identity":
    %musterIdentity()
  of "describe":
    %musterDescribe()
  of "settings":
    %musterSettings()
  of "set_setting":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterSet_setting(args[0].getStr(), args[1].getStr())
  of "propose":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterPropose(args[0].getStr())
  of "txhash":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterTxhash(args[0].getStr())
  of "approve":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterApprove(args[0].getStr(), args[1].getStr())
  of "status":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterStatus(args[0].getStr())
  of "submit":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterSubmit(args[0].getStr())
  of "coordinate_join":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_join(args[0].getStr())
  of "coordinate_propose":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose(args[0].getStr())
  of "coordinate_reannounce":
    %musterCoordinate_reannounce()
  of "coordinate_contribute":
    if args.kind != JArray or args.len < 3: return newJNull()
    %musterCoordinate_contribute(args[0].getStr(), args[1].getStr(), args[2].getStr())
  of "coordinate_intents":
    %musterCoordinate_intents()
  of "coordinate_readiness":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_readiness(args[0].getStr())
  of "coordinate_decline":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_decline(args[0].getStr())
  of "coordinate_offers":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_offers(args[0].getStr())
  of "compose_offers":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCompose_offers(args[0].getStr())
  of "coordinate_share_material":
    if args.kind != JArray or args.len < 3: return newJNull()
    %musterCoordinate_share_material(args[0].getStr(), args[1].getStr(), args[2].getStr())
  of "coordinate_provenance":
    %musterCoordinate_provenance()
  of "coordinate_proof":
    %musterCoordinate_proof()
  of "coordinate_verify_proof":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_verify_proof(args[0].getStr())
  of "coordinate_audit":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_audit(args[0].getStr())
  of "coordinate_verify_audit":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_verify_audit(args[0].getStr())
  of "coordinate_flow":
    %musterCoordinate_flow()
  of "coordinate_graph":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_graph(args[0].getStr())
  of "coordinate_authorization":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_authorization(args[0].getStr())
  of "coordinate_check_authorization":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_check_authorization(args[0].getStr())
  of "coordinate_activity":
    %musterCoordinate_activity()
  of "connectivity":
    %musterConnectivity()
  of "rln_status":
    %musterRln_status()
  of "keystore_status":
    %musterKeystore_status()
  of "keystore_requests":
    %musterKeystore_requests()
  of "keystore_select":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterKeystore_select(args[0].getStr())
  of "coordinate_account":
    %musterCoordinate_account()
  of "coordinate_submit":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_submit(args[0].getStr())
  of "coordinate_execute":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_execute(args[0].getStr())
  of "coordinate_available_actions":
    %musterCoordinate_available_actions()
  of "coordinate_export_outside":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_export_outside(args[0].getStr())
  of "coordinate_import_outside":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterCoordinate_import_outside(args[0].getStr(), args[1].getStr())
  of "coordinate_propose_btc_spend":
    if args.kind != JArray or args.len < 3: return newJNull()
    %musterCoordinate_propose_btc_spend(args[0].getStr(), args[1].getStr(), args[2].getStr())
  of "frost_ceremony_open":
    if args.kind != JArray or args.len < 4: return newJNull()
    %musterFrost_ceremony_open(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr())
  of "frost_ceremony_join":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterFrost_ceremony_join(args[0].getStr())
  of "frost_ceremonies":
    %musterFrost_ceremonies()
  of "xmr_msig_setup_open":
    if args.kind != JArray or args.len < 4: return newJNull()
    %musterXmr_msig_setup_open(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr())
  of "xmr_msig_setup_join":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterXmr_msig_setup_join(args[0].getStr())
  of "xmr_msig_setups":
    %musterXmr_msig_setups()
  of "coordinate_propose_xmr_msig":
    if args.kind != JArray or args.len < 4: return newJNull()
    %musterCoordinate_propose_xmr_msig(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr())
  of "xmr_msig_spends":
    %musterXmr_msig_spends()
  of "coordinate_vote":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_vote(args[0].getStr())
  of "coordinate_propose_split":
    if args.kind != JArray or args.len < 4: return newJNull()
    %musterCoordinate_propose_split(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr())
  of "coordinate_settle_part":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_settle_part(args[0].getStr())
  of "coordinate_report_paid":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterCoordinate_report_paid(args[0].getStr(), args[1].getStr())
  of "coordinate_confirm_part":
    if args.kind != JArray or args.len < 3: return newJNull()
    %musterCoordinate_confirm_part(args[0].getStr(), args[1].getStr(), args[2].getStr())
  of "coordinate_propose_settle_up":
    if args.kind != JArray or args.len < 3: return newJNull()
    %musterCoordinate_propose_settle_up(args[0].getStr(), args[1].getStr(), args[2].getStr())
  of "coordinate_open_assets":
    %musterCoordinate_open_assets()
  of "coordinate_propose_settle_up_across":
    if args.kind != JArray or args.len < 4: return newJNull()
    %musterCoordinate_propose_settle_up_across(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr())
  of "coordinate_share_address":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_share_address(args[0].getStr())
  of "coordinate_renew_split":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_renew_split(args[0].getStr())
  of "coordinate_token_info":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterCoordinate_token_info(args[0].getStr(), args[1].getStr())
  of "coordinate_propose_lez":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_lez(args[0].getStr())
  of "coordinate_propose_lez_transfer":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterCoordinate_propose_lez_transfer(args[0].getStr(), args[1].getStr())
  of "coordinate_propose_lez_vault_init":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_lez_vault_init(args[0].getStr())
  of "lez_member_account":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterLez_member_account(args[0].getStr())
  of "lez_pay":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterLez_pay(args[0].getStr(), args[1].getStr())
  of "lez_multisig_create":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterLez_multisig_create(args[0].getStr(), args[1].getStr())
  of "lez_pending":
    %musterLez_pending()
  of "lez_msig_open":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterLez_msig_open(args[0].getStr())
  of "coordinate_disclose_my_account":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_disclose_my_account(args[0].getStr())
  of "coordinate_member_accounts":
    %musterCoordinate_member_accounts()
  of "coordinate_retract_my_account":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_retract_my_account(args[0].getStr())
  of "lez_msig_ceremonies":
    %musterLez_msig_ceremonies()
  of "coordinate_propose_lez_msig":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_lez_msig(args[0].getStr())
  of "lez_msig_fund":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterLez_msig_fund(args[0].getStr(), args[1].getStr())
  of "lez_msig_topup":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterLez_msig_topup(args[0].getStr(), args[1].getStr())
  of "lez_msig_recover":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterLez_msig_recover(args[0].getStr())
  of "lez_msig_sweep":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterLez_msig_sweep(args[0].getStr())
  of "lez_msig_state":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterLez_msig_state(args[0].getStr())
  of "coordinate_propose_quest":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_quest(args[0].getStr())
  of "coordinate_propose_quest_close":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_quest_close(args[0].getStr())
  of "coordinate_propose_quest_cancel":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_quest_cancel(args[0].getStr())
  of "coordinate_quest_accept":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterCoordinate_quest_accept(args[0].getStr(), args[1].getStr())
  of "coordinate_quest_confirm":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterCoordinate_quest_confirm(args[0].getStr(), args[1].getStr())
  of "coordinate_charter":
    %musterCoordinate_charter()
  of "coordinate_propose_charter":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_charter(args[0].getStr())
  of "coordinate_propose_lez_config":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_lez_config(args[0].getStr())
  of "coordinate_circle":
    %musterCoordinate_circle()
  of "coordinate_circle_pay_in":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_circle_pay_in(args[0].getStr())
  of "coordinate_propose_circle_payout":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_propose_circle_payout(args[0].getStr())
  of "coordinate_quests":
    %musterCoordinate_quests()
  of "coordinate_verify_quest":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_verify_quest(args[0].getStr())
  of "coordinate_accounts":
    %musterCoordinate_accounts()
  of "coordinate_disclose_account":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_disclose_account(args[0].getStr())
  of "coordinate_drivers":
    %musterCoordinate_drivers()
  of "coordinate_set_policy":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_set_policy(args[0].getStr())
  of "coordinate_policy":
    %musterCoordinate_policy()
  of "coordinate_request_join":
    %musterCoordinate_request_join()
  of "coordinate_pending":
    %musterCoordinate_pending()
  of "coordinate_admit":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_admit(args[0].getStr())
  of "coordinate_post_message":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_post_message(args[0].getStr())
  of "coordinate_messages":
    %musterCoordinate_messages()
  of "coordinate_members":
    %musterCoordinate_members()
  of "coordinate_conversations":
    %musterCoordinate_conversations()
  of "security_levels":
    %musterSecurity_levels()
  of "coordinate_start_inbox":
    %musterCoordinate_start_inbox()
  of "coordinate_invite":
    if args.kind != JArray or args.len < 3: return newJNull()
    %musterCoordinate_invite(args[0].getStr(), args[1].getStr(), args[2].getStr())
  of "coordinate_invites":
    %musterCoordinate_invites()
  of "coordinate_dismiss_invite":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_dismiss_invite(args[0].getStr())
  of "coordinate_leave":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterCoordinate_leave(args[0].getStr())
  of "coordinate_set_room_title":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterCoordinate_set_room_title(args[0].getStr(), args[1].getStr())
  of "fileshare_status":
    %musterFileshare_status()
  of "fileshare_share":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterFileshare_share(args[0].getStr())
  of "fileshare_files":
    %musterFileshare_files()
  of "fileshare_fetch":
    if args.kind != JArray or args.len < 3: return newJNull()
    %musterFileshare_fetch(args[0].getStr(), args[1].getStr(), args[2].getStr())
  of "fileshare_seed":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterFileshare_seed(args[0].getStr(), args[1].getStr())
  of "fileshare_retract":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterFileshare_retract(args[0].getStr())
  of "contacts":
    %musterContacts()
  of "contact_add":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterContact_add(args[0].getStr(), args[1].getStr())
  of "contact_set_alias":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterContact_set_alias(args[0].getStr(), args[1].getStr())
  of "contact_remove":
    if args.kind != JArray or args.len < 1: return newJNull()
    %musterContact_remove(args[0].getStr())
  of "wallet_accounts":
    %musterWallet_accounts()
  of "wallet_balances":
    %musterWallet_balances()
  of "wallet_summary":
    %musterWallet_summary()
  of "wallet_estimate_fee":
    if args.kind != JArray or args.len < 5: return newJNull()
    %musterWallet_estimate_fee(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr(), args[4].getStr())
  of "wallet_send":
    if args.kind != JArray or args.len < 5: return newJNull()
    %musterWallet_send(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr(), args[4].getStr())
  of "wallet_lez_setup":
    %musterWallet_lez_setup()
  of "wallet_finality":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterWallet_finality(args[0].getStr(), args[1].getStr())
  of "support_options":
    %musterSupport_options()
  of "support_send":
    if args.kind != JArray or args.len < 4: return newJNull()
    %musterSupport_send(args[0].getStr(), args[1].getStr(), args[2].getStr(), args[3].getStr())
  of "wallet_verified_balance":
    if args.kind != JArray or args.len < 2: return newJNull()
    %musterWallet_verified_balance(args[0].getStr(), args[1].getStr())
  else:
    nil

proc logos_module_get_methods(): cstring {.exportc, cdecl.} =
  allocCString($parseJson("""[{"isInvokable":true,"name":"health","parameters":[],"returnType":"QString","signature":"health()"},{"isInvokable":true,"name":"identity","parameters":[],"returnType":"QString","signature":"identity()"},{"isInvokable":true,"name":"describe","parameters":[],"returnType":"QString","signature":"describe()"},{"isInvokable":true,"name":"settings","parameters":[],"returnType":"QString","signature":"settings()"},{"isInvokable":true,"name":"set_setting","parameters":[{"name":"key","type":"QString"},{"name":"value","type":"QString"}],"returnType":"QString","signature":"set_setting(QString,QString)"},{"isInvokable":true,"name":"propose","parameters":[{"name":"effect_json","type":"QString"}],"returnType":"QString","signature":"propose(QString)"},{"isInvokable":true,"name":"txhash","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"txhash(QString)"},{"isInvokable":true,"name":"approve","parameters":[{"name":"intent_id","type":"QString"},{"name":"signature_hex","type":"QString"}],"returnType":"QString","signature":"approve(QString,QString)"},{"isInvokable":true,"name":"status","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"status(QString)"},{"isInvokable":true,"name":"submit","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"submit(QString)"},{"isInvokable":true,"name":"coordinate_join","parameters":[{"name":"topic","type":"QString"}],"returnType":"QString","signature":"coordinate_join(QString)"},{"isInvokable":true,"name":"coordinate_propose","parameters":[{"name":"effect_json","type":"QString"}],"returnType":"QString","signature":"coordinate_propose(QString)"},{"isInvokable":true,"name":"coordinate_reannounce","parameters":[],"returnType":"QString","signature":"coordinate_reannounce()"},{"isInvokable":true,"name":"coordinate_contribute","parameters":[{"name":"intent_id","type":"QString"},{"name":"signature_hex","type":"QString"},{"name":"key_ref","type":"QString"}],"returnType":"QString","signature":"coordinate_contribute(QString,QString,QString)"},{"isInvokable":true,"name":"coordinate_intents","parameters":[],"returnType":"QString","signature":"coordinate_intents()"},{"isInvokable":true,"name":"coordinate_readiness","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_readiness(QString)"},{"isInvokable":true,"name":"coordinate_decline","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_decline(QString)"},{"isInvokable":true,"name":"coordinate_offers","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_offers(QString)"},{"isInvokable":true,"name":"compose_offers","parameters":[{"name":"effect_json","type":"QString"}],"returnType":"QString","signature":"compose_offers(QString)"},{"isInvokable":true,"name":"coordinate_share_material","parameters":[{"name":"intent_id","type":"QString"},{"name":"requirement","type":"QString"},{"name":"public_face","type":"QString"}],"returnType":"QString","signature":"coordinate_share_material(QString,QString,QString)"},{"isInvokable":true,"name":"coordinate_provenance","parameters":[],"returnType":"QString","signature":"coordinate_provenance()"},{"isInvokable":true,"name":"coordinate_proof","parameters":[],"returnType":"QString","signature":"coordinate_proof()"},{"isInvokable":true,"name":"coordinate_verify_proof","parameters":[{"name":"proof_json","type":"QString"}],"returnType":"QString","signature":"coordinate_verify_proof(QString)"},{"isInvokable":true,"name":"coordinate_audit","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_audit(QString)"},{"isInvokable":true,"name":"coordinate_verify_audit","parameters":[{"name":"file_hex","type":"QString"}],"returnType":"QString","signature":"coordinate_verify_audit(QString)"},{"isInvokable":true,"name":"coordinate_flow","parameters":[],"returnType":"QString","signature":"coordinate_flow()"},{"isInvokable":true,"name":"coordinate_graph","parameters":[{"name":"room_topic","type":"QString"}],"returnType":"QString","signature":"coordinate_graph(QString)"},{"isInvokable":true,"name":"coordinate_authorization","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_authorization(QString)"},{"isInvokable":true,"name":"coordinate_check_authorization","parameters":[{"name":"auth_json","type":"QString"}],"returnType":"QString","signature":"coordinate_check_authorization(QString)"},{"isInvokable":true,"name":"coordinate_activity","parameters":[],"returnType":"QString","signature":"coordinate_activity()"},{"isInvokable":true,"name":"connectivity","parameters":[],"returnType":"QString","signature":"connectivity()"},{"isInvokable":true,"name":"rln_status","parameters":[],"returnType":"QString","signature":"rln_status()"},{"isInvokable":true,"name":"keystore_status","parameters":[],"returnType":"QString","signature":"keystore_status()"},{"isInvokable":true,"name":"keystore_requests","parameters":[],"returnType":"QString","signature":"keystore_requests()"},{"isInvokable":true,"name":"keystore_select","parameters":[{"name":"address","type":"QString"}],"returnType":"QString","signature":"keystore_select(QString)"},{"isInvokable":true,"name":"coordinate_account","parameters":[],"returnType":"QString","signature":"coordinate_account()"},{"isInvokable":true,"name":"coordinate_submit","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_submit(QString)"},{"isInvokable":true,"name":"coordinate_execute","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_execute(QString)"},{"isInvokable":true,"name":"coordinate_available_actions","parameters":[],"returnType":"QString","signature":"coordinate_available_actions()"},{"isInvokable":true,"name":"coordinate_export_outside","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_export_outside(QString)"},{"isInvokable":true,"name":"coordinate_import_outside","parameters":[{"name":"intent_id","type":"QString"},{"name":"encoded","type":"QString"}],"returnType":"QString","signature":"coordinate_import_outside(QString,QString)"},{"isInvokable":true,"name":"coordinate_propose_btc_spend","parameters":[{"name":"pay_to","type":"QString"},{"name":"amount_sat","type":"QString"},{"name":"fee_rate","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_btc_spend(QString,QString,QString)"},{"isInvokable":true,"name":"frost_ceremony_open","parameters":[{"name":"ceremony_id","type":"QString"},{"name":"network","type":"QString"},{"name":"t","type":"QString"},{"name":"n","type":"QString"}],"returnType":"QString","signature":"frost_ceremony_open(QString,QString,QString,QString)"},{"isInvokable":true,"name":"frost_ceremony_join","parameters":[{"name":"ceremony_id","type":"QString"}],"returnType":"QString","signature":"frost_ceremony_join(QString)"},{"isInvokable":true,"name":"frost_ceremonies","parameters":[],"returnType":"QString","signature":"frost_ceremonies()"},{"isInvokable":true,"name":"xmr_msig_setup_open","parameters":[{"name":"ceremony_id","type":"QString"},{"name":"chain","type":"QString"},{"name":"k","type":"QString"},{"name":"members_json","type":"QString"}],"returnType":"QString","signature":"xmr_msig_setup_open(QString,QString,QString,QString)"},{"isInvokable":true,"name":"xmr_msig_setup_join","parameters":[{"name":"ceremony_id","type":"QString"}],"returnType":"QString","signature":"xmr_msig_setup_join(QString)"},{"isInvokable":true,"name":"xmr_msig_setups","parameters":[],"returnType":"QString","signature":"xmr_msig_setups()"},{"isInvokable":true,"name":"coordinate_propose_xmr_msig","parameters":[{"name":"account","type":"QString"},{"name":"recipients_json","type":"QString"},{"name":"fee_cap","type":"QString"},{"name":"memo","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_xmr_msig(QString,QString,QString,QString)"},{"isInvokable":true,"name":"xmr_msig_spends","parameters":[],"returnType":"QString","signature":"xmr_msig_spends()"},{"isInvokable":true,"name":"coordinate_vote","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_vote(QString)"},{"isInvokable":true,"name":"coordinate_propose_split","parameters":[{"name":"chain","type":"QString"},{"name":"total","type":"QString"},{"name":"shares_json","type":"QString"},{"name":"memo","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_split(QString,QString,QString,QString)"},{"isInvokable":true,"name":"coordinate_settle_part","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_settle_part(QString)"},{"isInvokable":true,"name":"coordinate_report_paid","parameters":[{"name":"intent_id","type":"QString"},{"name":"tx","type":"QString"}],"returnType":"QString","signature":"coordinate_report_paid(QString,QString)"},{"isInvokable":true,"name":"coordinate_confirm_part","parameters":[{"name":"intent_id","type":"QString"},{"name":"part","type":"QString"},{"name":"tx","type":"QString"}],"returnType":"QString","signature":"coordinate_confirm_part(QString,QString,QString)"},{"isInvokable":true,"name":"coordinate_propose_settle_up","parameters":[{"name":"chain","type":"QString"},{"name":"asset","type":"QString"},{"name":"memo","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_settle_up(QString,QString,QString)"},{"isInvokable":true,"name":"coordinate_open_assets","parameters":[],"returnType":"QString","signature":"coordinate_open_assets()"},{"isInvokable":true,"name":"coordinate_propose_settle_up_across","parameters":[{"name":"chain","type":"QString"},{"name":"asset","type":"QString"},{"name":"rates","type":"QString"},{"name":"memo","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_settle_up_across(QString,QString,QString,QString)"},{"isInvokable":true,"name":"coordinate_share_address","parameters":[{"name":"chain","type":"QString"}],"returnType":"QString","signature":"coordinate_share_address(QString)"},{"isInvokable":true,"name":"coordinate_renew_split","parameters":[{"name":"intent_id","type":"QString"}],"returnType":"QString","signature":"coordinate_renew_split(QString)"},{"isInvokable":true,"name":"coordinate_token_info","parameters":[{"name":"chain","type":"QString"},{"name":"token","type":"QString"}],"returnType":"QString","signature":"coordinate_token_info(QString,QString)"},{"isInvokable":true,"name":"coordinate_propose_lez","parameters":[{"name":"action_json","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_lez(QString)"},{"isInvokable":true,"name":"coordinate_propose_lez_transfer","parameters":[{"name":"recipient","type":"QString"},{"name":"amount","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_lez_transfer(QString,QString)"},{"isInvokable":true,"name":"coordinate_propose_lez_vault_init","parameters":[{"name":"definition","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_lez_vault_init(QString)"},{"isInvokable":true,"name":"lez_member_account","parameters":[{"name":"index","type":"QString"}],"returnType":"QString","signature":"lez_member_account(QString)"},{"isInvokable":true,"name":"lez_pay","parameters":[{"name":"funding_code","type":"QString"},{"name":"amount","type":"QString"}],"returnType":"QString","signature":"lez_pay(QString,QString)"},{"isInvokable":true,"name":"lez_multisig_create","parameters":[{"name":"threshold","type":"QString"},{"name":"members","type":"QString"}],"returnType":"QString","signature":"lez_multisig_create(QString,QString)"},{"isInvokable":true,"name":"lez_pending","parameters":[],"returnType":"QString","signature":"lez_pending()"},{"isInvokable":true,"name":"lez_msig_open","parameters":[{"name":"spec_json","type":"QString"}],"returnType":"QString","signature":"lez_msig_open(QString)"},{"isInvokable":true,"name":"coordinate_disclose_my_account","parameters":[{"name":"spec_json","type":"QString"}],"returnType":"QString","signature":"coordinate_disclose_my_account(QString)"},{"isInvokable":true,"name":"coordinate_member_accounts","parameters":[],"returnType":"QString","signature":"coordinate_member_accounts()"},{"isInvokable":true,"name":"coordinate_retract_my_account","parameters":[{"name":"account_id","type":"QString"}],"returnType":"QString","signature":"coordinate_retract_my_account(QString)"},{"isInvokable":true,"name":"lez_msig_ceremonies","parameters":[],"returnType":"QString","signature":"lez_msig_ceremonies()"},{"isInvokable":true,"name":"coordinate_propose_lez_msig","parameters":[{"name":"action_json","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_lez_msig(QString)"},{"isInvokable":true,"name":"lez_msig_fund","parameters":[{"name":"account","type":"QString"},{"name":"amount","type":"QString"}],"returnType":"QString","signature":"lez_msig_fund(QString,QString)"},{"isInvokable":true,"name":"lez_msig_topup","parameters":[{"name":"account","type":"QString"},{"name":"amount","type":"QString"}],"returnType":"QString","signature":"lez_msig_topup(QString,QString)"},{"isInvokable":true,"name":"lez_msig_recover","parameters":[{"name":"account","type":"QString"}],"returnType":"QString","signature":"lez_msig_recover(QString)"},{"isInvokable":true,"name":"lez_msig_sweep","parameters":[{"name":"account","type":"QString"}],"returnType":"QString","signature":"lez_msig_sweep(QString)"},{"isInvokable":true,"name":"lez_msig_state","parameters":[{"name":"account","type":"QString"}],"returnType":"QString","signature":"lez_msig_state(QString)"},{"isInvokable":true,"name":"coordinate_propose_quest","parameters":[{"name":"terms_json","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_quest(QString)"},{"isInvokable":true,"name":"coordinate_propose_quest_close","parameters":[{"name":"quest_id","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_quest_close(QString)"},{"isInvokable":true,"name":"coordinate_propose_quest_cancel","parameters":[{"name":"quest_id","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_quest_cancel(QString)"},{"isInvokable":true,"name":"coordinate_quest_accept","parameters":[{"name":"quest_id","type":"QString"},{"name":"account","type":"QString"}],"returnType":"QString","signature":"coordinate_quest_accept(QString,QString)"},{"isInvokable":true,"name":"coordinate_quest_confirm","parameters":[{"name":"quest_id","type":"QString"},{"name":"account","type":"QString"}],"returnType":"QString","signature":"coordinate_quest_confirm(QString,QString)"},{"isInvokable":true,"name":"coordinate_charter","parameters":[],"returnType":"QString","signature":"coordinate_charter()"},{"isInvokable":true,"name":"coordinate_propose_charter","parameters":[{"name":"spec_json","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_charter(QString)"},{"isInvokable":true,"name":"coordinate_propose_lez_config","parameters":[{"name":"spec_json","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_lez_config(QString)"},{"isInvokable":true,"name":"coordinate_circle","parameters":[],"returnType":"QString","signature":"coordinate_circle()"},{"isInvokable":true,"name":"coordinate_circle_pay_in","parameters":[{"name":"round","type":"QString"}],"returnType":"QString","signature":"coordinate_circle_pay_in(QString)"},{"isInvokable":true,"name":"coordinate_propose_circle_payout","parameters":[{"name":"round","type":"QString"}],"returnType":"QString","signature":"coordinate_propose_circle_payout(QString)"},{"isInvokable":true,"name":"coordinate_quests","parameters":[],"returnType":"QString","signature":"coordinate_quests()"},{"isInvokable":true,"name":"coordinate_verify_quest","parameters":[{"name":"ref_json","type":"QString"}],"returnType":"QString","signature":"coordinate_verify_quest(QString)"},{"isInvokable":true,"name":"coordinate_accounts","parameters":[],"returnType":"QString","signature":"coordinate_accounts()"},{"isInvokable":true,"name":"coordinate_disclose_account","parameters":[{"name":"account_json","type":"QString"}],"returnType":"QString","signature":"coordinate_disclose_account(QString)"},{"isInvokable":true,"name":"coordinate_drivers","parameters":[],"returnType":"QString","signature":"coordinate_drivers()"},{"isInvokable":true,"name":"coordinate_set_policy","parameters":[{"name":"kind","type":"QString"}],"returnType":"QString","signature":"coordinate_set_policy(QString)"},{"isInvokable":true,"name":"coordinate_policy","parameters":[],"returnType":"QString","signature":"coordinate_policy()"},{"isInvokable":true,"name":"coordinate_request_join","parameters":[],"returnType":"QString","signature":"coordinate_request_join()"},{"isInvokable":true,"name":"coordinate_pending","parameters":[],"returnType":"QString","signature":"coordinate_pending()"},{"isInvokable":true,"name":"coordinate_admit","parameters":[{"name":"identity_hex","type":"QString"}],"returnType":"QString","signature":"coordinate_admit(QString)"},{"isInvokable":true,"name":"coordinate_post_message","parameters":[{"name":"body","type":"QString"}],"returnType":"QString","signature":"coordinate_post_message(QString)"},{"isInvokable":true,"name":"coordinate_messages","parameters":[],"returnType":"QString","signature":"coordinate_messages()"},{"isInvokable":true,"name":"coordinate_members","parameters":[],"returnType":"QString","signature":"coordinate_members()"},{"isInvokable":true,"name":"coordinate_conversations","parameters":[],"returnType":"QString","signature":"coordinate_conversations()"},{"isInvokable":true,"name":"security_levels","parameters":[],"returnType":"QString","signature":"security_levels()"},{"isInvokable":true,"name":"coordinate_start_inbox","parameters":[],"returnType":"QString","signature":"coordinate_start_inbox()"},{"isInvokable":true,"name":"coordinate_invite","parameters":[{"name":"peer_chat_id_hex","type":"QString"},{"name":"room_topic","type":"QString"},{"name":"note","type":"QString"}],"returnType":"QString","signature":"coordinate_invite(QString,QString,QString)"},{"isInvokable":true,"name":"coordinate_invites","parameters":[],"returnType":"QString","signature":"coordinate_invites()"},{"isInvokable":true,"name":"coordinate_dismiss_invite","parameters":[{"name":"room_topic","type":"QString"}],"returnType":"QString","signature":"coordinate_dismiss_invite(QString)"},{"isInvokable":true,"name":"coordinate_leave","parameters":[{"name":"room_topic","type":"QString"}],"returnType":"QString","signature":"coordinate_leave(QString)"},{"isInvokable":true,"name":"coordinate_set_room_title","parameters":[{"name":"room_topic","type":"QString"},{"name":"title","type":"QString"}],"returnType":"QString","signature":"coordinate_set_room_title(QString,QString)"},{"isInvokable":true,"name":"fileshare_status","parameters":[],"returnType":"QString","signature":"fileshare_status()"},{"isInvokable":true,"name":"fileshare_share","parameters":[{"name":"path","type":"QString"}],"returnType":"QString","signature":"fileshare_share(QString)"},{"isInvokable":true,"name":"fileshare_files","parameters":[],"returnType":"QString","signature":"fileshare_files()"},{"isInvokable":true,"name":"fileshare_fetch","parameters":[{"name":"file_id","type":"QString"},{"name":"folder","type":"QString"},{"name":"privately","type":"QString"}],"returnType":"QString","signature":"fileshare_fetch(QString,QString,QString)"},{"isInvokable":true,"name":"fileshare_seed","parameters":[{"name":"file_id","type":"QString"},{"name":"on","type":"QString"}],"returnType":"QString","signature":"fileshare_seed(QString,QString)"},{"isInvokable":true,"name":"fileshare_retract","parameters":[{"name":"file_id","type":"QString"}],"returnType":"QString","signature":"fileshare_retract(QString)"},{"isInvokable":true,"name":"contacts","parameters":[],"returnType":"QString","signature":"contacts()"},{"isInvokable":true,"name":"contact_add","parameters":[{"name":"identity_hex","type":"QString"},{"name":"alias","type":"QString"}],"returnType":"QString","signature":"contact_add(QString,QString)"},{"isInvokable":true,"name":"contact_set_alias","parameters":[{"name":"identity_hex","type":"QString"},{"name":"alias","type":"QString"}],"returnType":"QString","signature":"contact_set_alias(QString,QString)"},{"isInvokable":true,"name":"contact_remove","parameters":[{"name":"identity_hex","type":"QString"}],"returnType":"QString","signature":"contact_remove(QString)"},{"isInvokable":true,"name":"wallet_accounts","parameters":[],"returnType":"QString","signature":"wallet_accounts()"},{"isInvokable":true,"name":"wallet_balances","parameters":[],"returnType":"QString","signature":"wallet_balances()"},{"isInvokable":true,"name":"wallet_summary","parameters":[],"returnType":"QString","signature":"wallet_summary()"},{"isInvokable":true,"name":"wallet_estimate_fee","parameters":[{"name":"chain","type":"QString"},{"name":"from_id","type":"QString"},{"name":"to","type":"QString"},{"name":"asset_symbol","type":"QString"},{"name":"raw","type":"QString"}],"returnType":"QString","signature":"wallet_estimate_fee(QString,QString,QString,QString,QString)"},{"isInvokable":true,"name":"wallet_send","parameters":[{"name":"chain","type":"QString"},{"name":"from_id","type":"QString"},{"name":"to","type":"QString"},{"name":"asset_symbol","type":"QString"},{"name":"raw","type":"QString"}],"returnType":"QString","signature":"wallet_send(QString,QString,QString,QString,QString)"},{"isInvokable":true,"name":"wallet_lez_setup","parameters":[],"returnType":"QString","signature":"wallet_lez_setup()"},{"isInvokable":true,"name":"wallet_finality","parameters":[{"name":"chain","type":"QString"},{"name":"tx_id","type":"QString"}],"returnType":"QString","signature":"wallet_finality(QString,QString)"},{"isInvokable":true,"name":"support_options","parameters":[],"returnType":"QString","signature":"support_options()"},{"isInvokable":true,"name":"support_send","parameters":[{"name":"option_id","type":"QString"},{"name":"from_id","type":"QString"},{"name":"asset_symbol","type":"QString"},{"name":"amount","type":"QString"}],"returnType":"QString","signature":"support_send(QString,QString,QString,QString)"},{"isInvokable":true,"name":"wallet_verified_balance","parameters":[{"name":"account_id","type":"QString"},{"name":"state_root_hex","type":"QString"}],"returnType":"QString","signature":"wallet_verified_balance(QString,QString)"}]"""))

proc logos_module_dispatch(meth: cstring, argsJson: cstring): cstring {.exportc, cdecl.} =
  if meth == nil: return nil
  var args = newJArray()
  if argsJson != nil:
    try:
      let parsed = parseJson($argsJson)
      if parsed.kind == JArray: args = parsed
      else: return nil
    except CatchableError: return nil
  let res =
    try:
      dispatch($meth, args)
    except CatchableError as e:
      # A handler raised. Never let it escape this C-ABI boundary: an unhandled Nim
      # exception here crashes the whole module process, taking down every OTHER call
      # with it (e.g. describe(), so the UI blanks with no explanation). Return the
      # message as a structured error the caller can surface instead.
      %*{"error": e.msg}
    except Defect as e:
      # A Defect (an index or range check, an overflow) is a bug in the handler, not a
      # refusal — but one call's bug must not take down the module and every other call
      # with it. Report it as an error; with --panics:on there is nothing to catch.
      %*{"error": "internal error: " & e.msg}
  if res == nil or res.isNil: return nil
  allocCString($res)

proc logos_module_set_context(modulePath: cstring, instanceId: cstring,
                              instancePersistencePath: cstring) {.exportc, cdecl.} =
  proc s(p: cstring): string = (if p == nil: "" else: $p)
  setContext(s(modulePath), s(instanceId), s(instancePersistencePath))

proc logos_module_set_emit_callback(cb: EmitCb, userData: pointer) {.exportc, cdecl.} =
  setEmitCallback(cb, userData)

# Save the token in THIS plugin's protocol stack, or every outbound lp_invoke is
# rejected and the target's node never boots. Delegates to the SDK's saveToken so
# a regen can never drop it (the lesson of muster's cross-host regression).
proc logos_module_accept_token(moduleName: cstring, token: cstring): cint {.exportc, cdecl.} =
  if moduleName == nil or token == nil: return -1
  discard saveToken($moduleName, $token)
  0

# THE INBOUND DOOR (protocol 0.8): a CALLER's token, never filed with the outbound ones.
proc logos_module_accept_inbound_token(caller: cstring, token: cstring): cint {.exportc, cdecl.} =
  if caller == nil or token == nil: return -1
  acceptInboundToken($caller, $token)

# The host's grant of privileged services, into THIS image's gate state (protocol 0.3).
proc logos_module_grant_host_services(servicesJson: cstring): cint {.exportc, cdecl.} =
  if servicesJson == nil: return -1
  grantHostServices($servicesJson)

# Teardown (protocol 0.5): the done-callback, then the question.
proc logos_module_set_unload_done_callback(cb: UnloadDoneCb, userData: pointer) {.exportc, cdecl.} =
  setUnloadDoneCallback(cb, userData)

proc logos_module_about_to_unload(): cint {.exportc, cdecl.} =
  aboutToUnload()

# Who called this dispatch (protocol 0.6): non-nil pushes, nil pops the innermost.
proc logos_module_set_call_caller(callerJson: cstring) {.exportc, cdecl.} =
  if callerJson == nil: popCaller() else: pushCaller($callerJson)

# The protocol this module linked, forwarded (a static string: the host does not free it).
proc logos_module_get_protocol_version(): cstring {.exportc, cdecl.} =
  protocolVersionC()

proc logos_module_string_free(s: cstring) {.exportc, cdecl.} =
  freeCString(s)

{.emit: "extern void NimMain(void); static void __attribute__((constructor)) logos_module_ctor(void) { NimMain(); }".}
