{
  description = "Muster module — Nim core behind the muster.lidl contract (P0 loading spike)";

  inputs = {
    # The Nim cdylib authoring path (B1). PR #202 landed codegen.nim upstream
    # (2026-08-31, master 65c3b58) but stdlib-only; this module additionally
    # needs codegen.nim.packages — the pinned nimble deps the whole ADR-014
    # Nimbus/Status reuse rides on (stint, nim-eth, nim-web3, nimcrypto,
    # nim-secp256k1 with submodules) — and the RUNPATH half of nim.link, without
    # which logos-core's LD_LIBRARY_PATH-less load cannot dlopen libsodium.
    # Both are upstream-pending in logos-co/logos-module-builder#226, so this
    # pins the PR's own rev on the fork. It is a real github ref, not a machine
    # path: a fresh clone builds from it. Repoint at logos-co master once #226
    # merges.
    # The builder floats ALL its SDK inputs (logos-cpp-sdk.url et al. carry no rev),
    # so a plain pin drifts them to latest — which is how muster_module came to build
    # against logos-cpp-sdk@58c65737, a NEWER module-load contract than the shipping
    # logos-basecamp host provides. The module then imports a host symbol the host
    # doesn't export (logos_module_set_unload_done_callback) and crashes on load
    # (exo-222; docs/labbook/basecamp-sdk-skew-unload-callback.md). Pin the builder's
    # SDK set to basecamp's coherent generation (its own logos-co/4717b9af builder
    # set, captured 2026-09-03) so muster_module builds the SAME contract the host
    # loads. Re-capture these if basecamp's host SDK moves.
    logos-module-builder = {
      # basecamp's coherent builder (logos-co/4717b9af) + ONLY the three codegen
      # commits muster needs (65c3b58 #202, 165839f nim.packages, 720ac2f RUNPATH),
      # NONE of the fork's 78 SDK-bump commits that drift the load contract newer.
      # Branch: corpetty/logos-module-builder@codegen-on-basecamp. A fresh clone
      # builds from this github ref. Rebase onto basecamp's builder if the host SDK
      # generation moves (see docs/labbook/basecamp-sdk-skew-unload-callback.md).
      url = "github:corpetty/logos-module-builder/c10a94cd61f46777c799cef96d68b18bc898a479";
      inputs.logos-cpp-sdk.url = "github:logos-co/logos-cpp-sdk/c3fa1b5ad34f2afc113c9d6ca63bc29879d4868e";
      inputs.logos-qt-sdk.url = "github:logos-co/logos-qt-sdk/2ec59459a3a6ad541eab1b3b10861ae76575e488";
      inputs.logos-module.url = "github:logos-co/logos-module/2ec64c4a65f8966b5137cdba3a19a6498ce17b6d";
      inputs.logos-protocol.url = "github:logos-co/logos-protocol/6401e30ae1cfabac77285ee8e7a82c2cef3858f1";
      inputs.logos-plugin-qt.url = "github:logos-co/logos-plugin-qt/f33f264abb6d628cc78cf926f9f33c7cc8252151";
      inputs.logos-design-system.url = "github:logos-co/logos-design-system/94092b07d66df91ffdabb14495a1c90d6116b1b2";
      inputs.logos-rust-sdk.url = "github:logos-co/logos-rust-sdk/a55fdac1a202ff2a4cf9d562a263ab41db17d99f";
      inputs.logos-standalone-app.url = "github:logos-co/logos-standalone-app/c25aa61e3ad69358bbd9c8192c319ffcbf774189";
      inputs.logos-test-framework.url = "github:logos-co/logos-test-framework/eb1600cc6f61b66f6d75edd4773a58f0d1fa1ca4";
      inputs.logos-nix.url = "github:logos-co/logos-nix/e637a1f5e871244d1c2df1e3c52a067f2eb406f2";
      # The .lgx bundler, alone, at upstream main (c8c4659, 2026-10-08) rather than the
      # June b49074a basecamp's builder set carried: b49074a copies only `dependencies`
      # into the package manifest and drops `optional_dependencies` (and `provides`),
      # so the installed manifest never named the Monero backend (exo-dcc.1). d0828e0
      # (#14) added them; c8c4659 also relocks logos-package to c25a116, the lgx
      # Basecamp 0.3.2 itself ships. The plugin's own embedded metadata (what liblogos
      # loads by) carries the key either way; Package Manager reads the manifest.
      inputs.nix-bundle-lgx.url = "github:logos-co/nix-bundle-lgx/c8c46595114d64526cb48dab6a9bf83f298473a9";
      inputs.nix-bundle-logos-module-install.url = "github:logos-co/nix-bundle-logos-module-install/55de9a6fce755387224ececd0493f46b028ee0a3";
      inputs.rust-overlay.url = "github:oxalica/rust-overlay/14f58845249f3552a89b07772626b8d3c632fa86";
    };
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
    # the wallet config names one sequencer. Its contract goes to the builder through
    # lezCoreForModule below. Mapped to the module name `lez_core` so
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
    # released as monero_wallet_backend 0.2.0; mapped to the module name below. This
    # builder ignores optional_dependencies (no typed wrapper; muster calls it raw), so the
    # pin records the contract muster targets and is ready for a builder that reads them.
    # The standalone runner does not bundle the Monero stack (ui/flake.nix).
    logos-monero-wallet-backend.url = "github:logos-co/logos-monero-wallet-backend/34f2c86decec60d93df230653d2957f8432e74ee";
    # The host's module registry (exo-dcc.11): readiness asks modules_state.module_record
    # whether a module is installed, starting or running (coordination/module_registry.nim).
    # Under `--access-policy enforce` Basecamp refuses a callee muster does not declare, so
    # this is declared — OPTIONAL (metadata.json#optional_dependencies, which count as
    # declared under enforce, exo-dcc.1): Basecamp bundles and always loads it, the
    # standalone runner has none and Muster must still load there. Pinned to the
    # modules_state Basecamp 0.3.2 bundles; mapped to the module name below. Like the Monero
    # backend's, this builder ignores the key (muster calls it over raw lp_*), so the pin
    # records the contract muster targets.
    logos-modules-state-module.url = "github:logos-co/logos-modules-state-module/c70da49aa56e48f867d50b9ff58679749f09dbcf";
    # Logos Storage (exo-4d0, FileShare): muster calls storage_module over lp_* to upload and
    # fetch a room's sealed blobs (src/storage/). OPTIONAL: a room works without it, and the
    # FileShare panel names what is missing. Pinned to 3.0.2 (7548f41), the storage_module
    # Basecamp 0.3.2 bundles; mapped to the module name below. Like the Monero backend's,
    # this builder ignores optional_dependencies (muster calls it over raw lp_*).
    logos-storage-module.url = "github:logos-co/logos-storage-module/7548f41ae189917d58c37f0fb6d3a2700b99f59b";
  };

  outputs = inputs@{ self, logos-module-builder, ... }:
    let
      nixpkgs = logos-module-builder.inputs.nixpkgs;
      systems = [ "aarch64-darwin" "x86_64-darwin" "aarch64-linux" "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems f;
      # delivery_module as this builder sees it (exo-eb6.1). The host module set gets
      # the real module (its packages.<sys>.lgx, untouched). But this builder also
      # generates a wrapper from every dependency's packages.<sys>.lidl, and delivery
      # v0.3.0's contract declares `optional_depends [...]`, which its LIDL parser
      # predates. muster calls delivery over raw lp_* (src/transport/delivery.nim),
      # never through that wrapper, so the contract is handed over without that line.
      deliveryForModule =
        let d = inputs.logos-delivery-module;
        in d // {
          packages = builtins.mapAttrs (system: ps: ps // {
            lidl = (import nixpkgs { inherit system; }).runCommand
              "delivery_module-lidl-for-muster-module" { } ''
                mkdir -p $out
                sed '/^[[:space:]]*optional_depends[[:space:]]/d' ${ps.lidl}/delivery_module.lidl > $out/delivery_module.lidl
              '';
          }) d.packages;
        };
      # lez_core as this builder sees it (exo-7a3.11), for the same reason: lez_core 0.8.0's
      # contract has a method that returns nothing (init_logger), which this builder's LIDL
      # parser predates (it wants `->`). muster calls lez_core over raw lp_*
      # (src/wallet/lez_lp.nim) and never init_logger, so the contract is handed over
      # without such methods. Basecamp 0.4.0's builder reads them, but a Nim module built on
      # it needs the Nim SDK to emit 0.4's cdylib ABI first (exo-7a3.14).
      lezCoreForModule =
        let d = inputs.lez_core;
        in d // {
          packages = builtins.mapAttrs (system: ps: ps // {
            lidl = (import nixpkgs { inherit system; }).runCommand
              "lez_core-lidl-for-muster-module" { } ''
                mkdir -p $out
                awk '!(/^[[:space:]]*method[[:space:]]/ && !/->/)' ${ps.lidl}/lez_core.lidl > $out/lez_core.lidl
              '';
          }) d.packages;
        };
    in {
      packages = forAllSystems (system:
        (logos-module-builder.lib.mkLogosModule {
          src = ./.;
          configFile = ./metadata.json;
          # inputs first: the derived contracts below win over a same-named raw input (lez_core)
          flakeInputs = inputs // { delivery_module = deliveryForModule; lez_core = lezCoreForModule;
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
