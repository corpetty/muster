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
    # Every other dependency (delivery, lez_core, keystore, signer_manager, eth_rpc, tx_sender,
    # and the optional monero backend, modules_state and storage) comes in as a BINARY: its
    # released .lgx, pinned by url + sha256 in deps/deps.json, and its contract vendored in
    # deps/lidl (deps/default.nix). No dependency's source flake is an input
    # (docs/design/build-streamline.md, change 1). The pins are the releases Basecamp 0.4.0's
    # catalogue serves (infra/basecamp/bundle-0.4.2.tsv; same SDK as 0.4.0), built from the commits the source
    # inputs used to name.
  };

  outputs = inputs@{ self, logos-module-builder, ... }:
    let
      nixpkgs = logos-module-builder.inputs.nixpkgs;
      systems = [ "aarch64-darwin" "x86_64-darwin" "aarch64-linux" "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems f;
      # name -> { packages.<sys> = { lidl; lgx; lgx-portable; }; config; inputs; }, the shape
      # the builder reads from a dependency input. The UI's flake reads the same set (binDeps)
      # for its own dependencies and its runner. The .lgx tool is the one the builder's own
      # bundler uses (nix-bundle-lgx's logos-package), so it adds no input.
      binDeps = import ./deps {
        inherit nixpkgs systems;
        lgxTool = system:
          logos-module-builder.inputs.nix-bundle-lgx.inputs.logos-package.packages.${system}.lgx;
      };
    in {
      inherit binDeps;
      packages = forAllSystems (system:
        (logos-module-builder.lib.mkLogosModule {
          src = ./.;
          configFile = ./metadata.json;
          flakeInputs = binDeps // inputs;
        }).packages.${system});
    };
}
