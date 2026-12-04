{
  description = "Muster module — Nim core behind the muster.lidl contract (P0 loading spike)";

  inputs = {
    # The Nim cdylib authoring path (B1), on Basecamp 0.4.0's SDK generation (exo-7a3.14). PR
    # #202 landed codegen.nim upstream, stdlib-only; this module also needs codegen.nim.packages
    # (the pinned nimble deps the ADR-014 Nimbus/Status reuse rides on: stint, nim-eth, nim-web3,
    # nimcrypto, nim-secp256k1 with submodules) and the RUNPATH half of nim.link, without which
    # logos-core's LD_LIBRARY_PATH-less load cannot dlopen libsodium. Both are upstream-pending
    # in logos-co/logos-module-builder#226, so this pins the fork's branch
    # codegen-on-basecamp-0.4: c1572d8f (the builder ui/flake.nix uses) plus #226's two commits.
    # Its SDK inputs are pinned to the set Basecamp 0.4.0 itself builds with (its flake.lock at
    # tag 0.4.0, 4ae39f36), not the builder's own, which are newer than that host. The module's
    # exports come from logos-nim-sdk (metadata.json), which emits every export that set's
    # protocol (0.9.0) declares: before it did, a module built here failed at dlopen with
    # "undefined symbol: logos_module_set_call_caller". Until 0.7.x this pinned c10a94c on the
    # 4717b9af set, captured for Basecamp 0.3.x (exo-222,
    # docs/labbook/basecamp-sdk-skew-unload-callback.md). Repoint at logos-co once #226 merges;
    # re-capture these if Basecamp's host SDK moves again.
    logos-module-builder = {
      url = "github:corpetty/logos-module-builder/e561d9f08a94a64866ba09aa99c1153e108bcb57";
      inputs.logos-cpp-sdk.url = "github:logos-co/logos-cpp-sdk/05e14426d73e798d4e000e1e8e47372b0fb40f37";
      inputs.logos-module.url = "github:logos-co/logos-module/a6ac9bd1fd291df3d024898616e286096fb4048d";
      inputs.logos-plugin-qt.url = "github:logos-co/logos-plugin-qt/98519c78ec2130fc3dabf61931e65f1fff008012";
      inputs.logos-plugin-core.url = "github:logos-co/logos-plugin-qt/98519c78ec2130fc3dabf61931e65f1fff008012";
      inputs.logos-qt-sdk.url = "github:logos-co/logos-qt-sdk/b0c57af85a9600bfe29be536696863f002eb6bdd";
      inputs.logos-protocol.url = "github:logos-co/logos-protocol/9d59f5de526624b120d42f4c422a3d83c0b9d64f";
    };
    # chat_module 0.4.0's own contract, for metadata.json's dependency_overrides: this builder
    # generates a wrapper for every dependency, optional ones included, from its LIDL, and
    # refuses one that publishes none. Read from this source, never built (the commit
    # logos-modules-release tagged chat_module-v0.4.0). The lez-msig provers' contracts are
    # copies in src/api/deps/, held to programs/lez-msig's by tests/dependency_contracts_test.nim.
    logos-chat-module = { url = "github:logos-co/logos-chat-module/2d1bb98a1876b614df6601fe6182e83b0da943da"; flake = false; };
    # The real transport (P3): muster_module calls delivery_module over the lp_*
    # C ABI (src/transport/delivery.nim) — it boots delivery's embedded Waku node
    # and carries the sealed coordination frames. v0.3.x is Testnet v0.3's
    # (exo-eb6.1); v0.3.2 (logos-delivery v0.39.1) is Basecamp 0.3.2's catalog release,
    # and its own store catch-up keeps to the store's 24 h query limit, where v0.3.0's
    # is refused on every first launch (exo-dcc.12). Mapped to the module name
    # `delivery_module` below so metadata.json#dependencies resolves it into the host
    # module set. 0.4.0 since Muster 0.7.0 (exo-7a3.5), the release Basecamp 0.4.0's catalog
    # serves (acfe102, logos-delivery v0.40): it needs rln_module, the RLN modules renamed.
    logos-delivery-module.url = "github:logos-co/logos-delivery-module/acfe1027050fd5eb9e6283daec77ba41634a5473";
    # The Logos Execution Zone wallet (P-L3): muster_module calls lez_core over lp_*
    # (src/wallet/lez_lp.nim) to send assets on the zone. lez_core 0.8.0, LEZ v0.4.1
    # (bffb708, the commit logos-modules-release tagged lez_core-v0.8.0; exo-7a3.11): open
    # and create_new take a password and force_rpc, every send fee params and dry_run, and
    # the wallet config names one sequencer. Mapped to the module name `lez_core` so
    # lp_client_create("lez_core") resolves in the standalone runner.
    lez_core.url = "github:logos-blockchain/logos-execution-zone-module/bffb7082b15a942055e7f0e0f4f847baa3d37396";
    # The official EVM keystore (exo-149): muster_module reads its accounts and requests
    # signatures from it over lp_* (src/wallet/keystore_probe.nim). Pinned to the commit
    # Basecamp 0.4.0's catalog released as keystore_module 0.2.1 (logos-modules-release's
    # submodule); mapped to the module name `keystore_module` below.
    logos-evm-keystore-module.url = "github:logos-co/logos-evm-keystore-module/de0b8a11634cd5b88085c1a21ccfc5a0e9d3cac3";
    # The platform's EVM RPC (exo-d4d.3): muster_module reads the person's chains through it
    # over lp_* (src/wallet/eth_rpc_lp.nim). Pinned to the commit Basecamp 0.4.0's catalog
    # released as eth_rpc_module 0.2.0; mapped to the module name `eth_rpc_module`.
    logos-evm-eth-rpc-module.url = "github:logos-co/logos-evm-eth-rpc-module/9590ff37ab4a93f579fb71a3de35cff9139633ac";
    # The platform's one EVM sender (exo-d4d.5): muster pays a share through it over lp_*
    # (src/wallet/tx_sender_lp.nim). The catalog's tx_sender_module 0.2.0.
    logos-evm-tx-sender-module.url = "github:logos-co/logos-evm-tx-sender-module/f1754c3b13c7c580ee449116ba8982ca193e114d";
    # The signer manager (exo-7a3.5): since the 0.2.x wallet modules muster asks it, not
    # keystore_module, for signing approvals (src/wallet/keystore_probe.nim); the Signer shows
    # only its requests. tx_sender_module 0.2.0 needs it too. The catalog's 0.2.1.
    logos-signer-manager-module.url = "github:logos-co/logos-signer-manager-module/152c96d185f4b31d11485e5b0dca4b6266615e57";
    # The Monero wallet's coordinator (exo-dcc.1): muster calls it over lp_* for XMR
    # payment requests. An OPTIONAL dependency (metadata.json#optional_dependencies): a
    # missing or failing Monero stack never fails Muster's load, and Basecamp 0.3.2 starts
    # it with Muster once installed. Pinned to the commit Basecamp 0.4.0's catalog
    # released as monero_wallet_backend 0.2.0; mapped to the module name below. The builder
    # reads its contract for a typed wrapper muster does not use (muster calls it over raw lp_*).
    # The standalone runner does not bundle the Monero stack (ui/flake.nix).
    logos-monero-wallet-backend.url = "github:logos-co/logos-monero-wallet-backend/34f2c86decec60d93df230653d2957f8432e74ee";
    # The host's module registry (exo-dcc.11): readiness asks modules_state.module_record
    # whether a module is installed, starting or running (coordination/module_registry.nim).
    # Under `--access-policy enforce` Basecamp refuses a callee muster does not declare, so
    # this is declared — OPTIONAL (metadata.json#optional_dependencies, which count as
    # declared under enforce, exo-dcc.1): Basecamp bundles and always loads it, the
    # standalone runner has none and Muster must still load there. Pinned to the
    # modules_state Basecamp 0.3.2 bundles; mapped to the module name below. Like the Monero
    # backend's, only its contract is read here (muster calls it over raw lp_*).
    logos-modules-state-module.url = "github:logos-co/logos-modules-state-module/c70da49aa56e48f867d50b9ff58679749f09dbcf";
    # Logos Storage (exo-4d0, FileShare): muster calls storage_module over lp_* to upload and
    # fetch a room's sealed blobs (src/storage/). OPTIONAL: a room works without it, and the
    # FileShare panel names what is missing. Pinned to 3.0.2 (7548f41), the storage_module
    # Basecamp 0.3.2 bundles; mapped to the module name below. Like the Monero backend's,
    # only its contract is read here (muster calls it over raw lp_*).
    logos-storage-module.url = "github:logos-co/logos-storage-module/7548f41ae189917d58c37f0fb6d3a2700b99f59b";
  };

  outputs = inputs@{ self, logos-module-builder, ... }:
    let
      nixpkgs = logos-module-builder.inputs.nixpkgs;
      systems = [ "aarch64-darwin" "x86_64-darwin" "aarch64-linux" "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems f;
    in {
      packages = forAllSystems (system:
        (logos-module-builder.lib.mkLogosModule {
          src = ./.;
          configFile = ./metadata.json;
          flakeInputs = inputs // { delivery_module = inputs.logos-delivery-module; lez_core = inputs.lez_core;
                         keystore_module = inputs.logos-evm-keystore-module;
                         signer_manager_module = inputs.logos-signer-manager-module;
                         eth_rpc_module = inputs.logos-evm-eth-rpc-module;
                         tx_sender_module = inputs.logos-evm-tx-sender-module;
                         monero_wallet_backend = inputs.logos-monero-wallet-backend;
                         modules_state = inputs.logos-modules-state-module;
                         storage_module = inputs.logos-storage-module; };
        }).packages.${system});
    };
}
