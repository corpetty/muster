{
  description = "muster-ui — QML view + C++ backend calling muster_module through the logos API (P4 loading spike)";

  inputs = {
    # The muster core module — kept as an input ONLY so its published `.lidl`
    # output (packages.<sys>.lidl, a copy of the committed muster.lidl) is read
    # to generate the typed modules().muster_module client. Its own plugin is
    # built by its own flake (the Nim-cdylib builder) and is NOT rebuilt here.
    # git+file (not path:) so only the git-TRACKED tree is read — a path: input
    # copies untracked build symlinks/scratch, which changes muster_module's
    # derivation and breaks its Nim build (pkg/results). Tracked tree == what
    # `cd module && nix build` uses. Commit module changes for them to be seen.
    # RELATIVE (`../` = the repo root from ui/), so it resolves from any clone —
    # not a machine-local absolute path (exo-1ec.2). A plain `nix build` here uses this
    # pin directly. NOTE (exo-fb7): nix re-fetches a relative git input at eval time
    # ("file:../ not supported") and that fetch + the eval cache can go stale, so
    # `make build` does NOT rely on this ref — it OVERRIDES muster_module with an absolute
    # git+file path derived from $(CURDIR) (portable, computed at build time) and disables
    # the eval cache, making .run/runner a deterministic function of the committed tree.
    muster_module.url = "git+file:../?dir=module";
    # ADR-013: build the UI on a basecamp-COHERENT builder instead of following
    # muster_module's Nim-cdylib builder, so the generated client + QtRO view-glue
    # compile against basecamp's own cpp-sdk/qt-sdk/protocol and ABI-match its
    # host (exo-c6a). Pinned to the builder Basecamp 0.4.0's own apps build with
    # (logos-package-manager-ui 6a84d7f, logos-app-manager-ui ae5a7c0): it builds the
    # backend as the core module muster_ui_backend (`"backend": "module"`, exo-c67),
    # and `nix run` hands the app to Basecamp's own `dev` command instead of
    # logos-standalone-app.
    logos-module-builder.url = "github:logos-co/logos-module-builder/c1572d8fab858151e2547c752a856dc96215c290";
    # intents_module's contract (contracts/intents.lidl) for the backend's
    # modules().bind_intents() (exo-c67): Package Manager answers packages.install and
    # packages.show only through intents_module since Basecamp 0.4, so the backend asks
    # there. The file only: nothing of intents_module is built or bundled. Basecamp 0.4.0's rev.
    logos-intents-module.url = "github:logos-co/logos-intents-module/76b1901b9dd6d76991ba58c1bdae78708354a8b8";
    logos-intents-module.inputs.logos-module-builder.follows = "logos-module-builder";
    # The host the runner (`.#runner`, `make build`) runs the app in (exo-c67): Basecamp
    # 0.4.0 in standalone mode, the release Muster is built for. The builder's own `nix run`
    # asks Basecamp's `dev` command to build and resolve everything at launch; the runner
    # does that once, at build time, so a self-test starting three instances builds nothing.
    # Not followed: Basecamp keeps its own coherent stack. The 0.4.0 tag.
    logos-basecamp.url = "github:logos-co/logos-basecamp/4ae39f36da61b9b0dda3d0ac3aecaf1eba73f40c";
    # The real transport (P3): muster_module depends on delivery_module (it calls it
    # over the lp_* ABI to boot delivery's Waku node and carry the sealed room
    # frames). It must therefore be in the runner's module set, so coordinate_join's
    # lp_client_create("delivery_module") resolves. 0.4.0 (acfe102, logos-delivery v0.40),
    # the release Basecamp 0.4.0's catalog serves (exo-7a3.5): it requires rln_module, and its
    # flake brings rln_module and the modules it needs into the runner by itself. Same pin as
    # module/flake.nix. Mapped to the module name `delivery_module` below.
    logos-delivery-module.url = "github:logos-co/logos-delivery-module/acfe1027050fd5eb9e6283daec77ba41634a5473";
    # The LEZ wallet (P-L3): muster_module calls lez_core over lp_* to send assets on
    # the zone, so it must be in the runner's module set for lp_client_create("lez_core")
    # to resolve. lez_core 0.5.0, LEZ 0.3.0 (b89e5d2, exo-eb6.4): lez_core 0.8.0 is LEZ
    # v0.4.1, a migration of its own (exo-ca2). The demo/ speed build keeps its own older pin.
    lez_core.url = "github:logos-blockchain/logos-execution-zone-module/b89e5d24df5babc2490d2e5d47756fb1f33435dd";
    # The platform's EVM wallet modules, at the 0.2.x line Basecamp 0.4.0's catalog serves
    # (exo-7a3.5); same pins as module/flake.nix. muster_module calls keystore_module (accounts),
    # signer_manager_module (signing approvals), eth_rpc_module (chains) and tx_sender_module
    # (sends) over lp_*, so they ride the runner's module set; fee_module is tx_sender's.
    # muster_ui calls none of them.
    logos-evm-keystore-module.url = "github:logos-co/logos-evm-keystore-module/de0b8a11634cd5b88085c1a21ccfc5a0e9d3cac3";
    logos-signer-manager-module.url = "github:logos-co/logos-signer-manager-module/152c96d185f4b31d11485e5b0dca4b6266615e57";
    logos-evm-eth-rpc-module.url = "github:logos-co/logos-evm-eth-rpc-module/9590ff37ab4a93f579fb71a3de35cff9139633ac";
    logos-evm-tx-sender-module.url = "github:logos-co/logos-evm-tx-sender-module/f1754c3b13c7c580ee449116ba8982ca193e114d";
    logos-evm-fee-module.url = "github:logos-co/logos-evm-fee-module/f2065e787eebcd7fa49f6cf6ab1dc39457cba981";
    # Logos Storage (exo-4d0, FileShare): muster_module uploads and fetches a room's sealed
    # blobs through storage_module over lp_*, so it rides the runner's module set. Basecamp
    # 0.3.2 bundles the same 3.0.2 (7548f41). Same pin as module/flake.nix; muster_ui does
    # not call it.
    logos-storage-module.url = "github:logos-co/logos-storage-module/7548f41ae189917d58c37f0fb6d3a2700b99f59b";
    # lez-msig's provers (exo-efa, exo-e77, exo-cc7): a private lez-msig's transactions are proved
    # by lez_msig_module on a LEZ v0.3 zone (programs/lez-msig) and lez_msig_v04_module on a v0.4
    # one (programs/lez-msig/lez04), Rust modules in this repo. muster_module calls the zone's one
    # over lp_* (src/wallet/msig_prover_lp.nim) and declares it optional, so it rides the
    # RUNNER's module set only (runnerUi below); the published muster_ui does not require it,
    # since it builds for linux-amd64 alone. This tree's copy, as muster_module is; `make
    # build` overrides it with an absolute path.
    lez_msig_module.url = "git+file:../?dir=programs/lez-msig";
    lez_msig_v04_module.url = "git+file:../?dir=programs/lez-msig/lez04";
  };

  outputs = inputs@{ logos-module-builder, ... }:
    let
      # delivery_module as this builder sees it (exo-eb6.1). The runner bundles the
      # real module (its packages.<sys>.lgx, untouched). But this builder's code
      # generator also parses every dependency's packages.<sys>.lidl, and delivery
      # v0.3.0's contract declares `optional_depends [...]`, which its LIDL parser
      # (basecamp's, ADR-013) predates. muster_ui never calls delivery, so its contract
      # is handed over without that one line; nothing the UI uses changes.
      deliveryForUi =
        let d = inputs.logos-delivery-module;
        in d // {
          packages = builtins.mapAttrs (system: ps: ps // {
            lidl = (import logos-module-builder.inputs.nixpkgs { inherit system; }).runCommand
              "delivery_module-lidl-for-muster-ui" { } ''
                mkdir -p $out
                sed '/^[[:space:]]*optional_depends[[:space:]]/d' ${ps.lidl}/delivery_module.lidl > $out/delivery_module.lidl
              '';
          }) d.packages;
        };
      # storage_module as this builder sees it (exo-4d0). The runner bundles the real module
      # (its packages.<sys>.lgx, untouched), but this builder's code generator parses every
      # dependency's contract, and storage_module 3.0.2's declares `importFiles(path: tstr)`
      # with no return type, which this builder's LIDL parser (basecamp's, ADR-013) refuses.
      # muster_ui never calls storage_module, so its contract is handed over without that
      # one method; muster_module calls it over raw lp_* (src/storage/storage_lp.nim).
      storageForUi =
        let d = inputs.logos-storage-module;
        in d // {
          packages = builtins.mapAttrs (system: ps: ps // {
            lidl = (import logos-module-builder.inputs.nixpkgs { inherit system; }).runCommand
              "storage_module-lidl-for-muster-ui" { } ''
                mkdir -p $out
                sed '/^[[:space:]]*method importFiles(/d' ${ps.lidl}/storage_module.lidl > $out/storage_module.lidl
              '';
          }) d.packages;
        };
      # metadata.json#dependencies = ["muster_module", …], resolved from the input of the
      # same name so the generated modules().muster_module client is typed, and so
      # muster_module is bundled into the runner's module set. delivery_module is
      # muster_module's transitive dependency; it is provided here (mapped from
      # logos-delivery-module) so the builder can pull it into the same module set —
      # muster_ui does not call it, so it declares no client.
      uiInputs = {
        delivery_module = deliveryForUi;
        lez_core = inputs.lez_core;
        keystore_module = inputs.logos-evm-keystore-module;
        signer_manager_module = inputs.logos-signer-manager-module;
        eth_rpc_module = inputs.logos-evm-eth-rpc-module;
        tx_sender_module = inputs.logos-evm-tx-sender-module;
        fee_module = inputs.logos-evm-fee-module;
        storage_module = storageForUi;
      } // inputs;
      uiWith = configFile: logos-module-builder.lib.mkLogosQmlModule {
        src = ./.;
        inherit configFile;
        flakeInputs = uiInputs;
      };

      # Every dependency of muster_ui carries a version range, and the one muster_module asks
      # for the same package; muster_module itself is "~<its version>". Basecamp resolves each
      # dependency of the app it installs, and a bare name resolves to the newest release: a
      # second copy beside the one muster_module accepts, of which Basecamp loads the newest
      # (exo-7a3: lez_core 0.5.1 and 0.8.0, tx_sender 0.1.0 and 0.2.0 in one install plan).
      moduleCfg = builtins.fromJSON (builtins.readFile "${inputs.muster_module}/metadata.json");
      moduleRanges = builtins.listToAttrs (map (d: { inherit (d) name; value = d.version; })
        (moduleCfg.dependencies ++ (moduleCfg.optional_dependencies or [ ])));
      rangeErrors = cfg: builtins.filter (e: e != null) (map (d:
        if builtins.isString d then "${d} names no version range"
        else if d.name == "muster_module" then
          (if d.version == "~${moduleCfg.version}" then null
           else "muster_module is ${d.version}; it must be ~${moduleCfg.version}")
        else if moduleRanges ? ${d.name} && moduleRanges.${d.name} != d.version then
          "${d.name} is ${d.version}; muster_module asks ${moduleRanges.${d.name}}"
        else null) cfg.dependencies);
      checked = file:
        let errs = rangeErrors (builtins.fromJSON (builtins.readFile file));
        in if errs == [ ] then uiWith file
           else throw "ui/${baseNameOf file}: ${builtins.concatStringsSep "; " errs}";

      base = checked ./metadata.json;
      # The runner's muster_ui: the same, with storage_module and both provers among its
      # dependencies, because the builder puts only `dependencies` in the runner's module set
      # (exo-e77). muster_module declares all three optional; the published muster_ui does not
      # require storage_module, since every Basecamp ships its own and requiring it made
      # Basecamp 0.4 swap its signed copy for the catalogue's (exo-991). It is a file beside
      # metadata.json, because the runner reads the icon relative to it; evaluation refuses it
      # unless it is metadata.json plus those three, so the two never drift.
      runnerUi =
        let cfg = builtins.fromJSON (builtins.readFile ./metadata.json);
            runnerCfg = builtins.fromJSON (builtins.readFile ./metadata.runner.json);
            optional = name: { inherit name; version = moduleRanges.${name}; };
            extra = map optional [ "storage_module" "lez_msig_module" "lez_msig_v04_module" ];
        in if runnerCfg == cfg // { dependencies = cfg.dependencies ++ extra; }
           then checked ./metadata.runner.json
           else throw "ui/metadata.runner.json must be ui/metadata.json with storage_module, lez_msig_module and lez_msig_v04_module appended to dependencies";

      nixpkgs = logos-module-builder.inputs.nixpkgs;

      # `.#runner`: the app in Basecamp 0.4.0's standalone mode (exo-c67), exposed as a
      # buildable PACKAGE so `make build` builds all of it ahead. The same launch as the
      # builder's `nix run` (Basecamp's `dev` command: `--module <the app's install root>
      # --modules-dir <its dependencies, installed>`), resolved here at build time instead
      # of at every launch: the dependency closure is the builder's (collectModuleDeps, what
      # it hands `dev` as --dep-package), installed into one root by Basecamp's own
      # nix/devDeps.nix with its lgpm. muster_ui's backend runs as the core module
      # muster_ui_backend beside muster_module. Arguments (--user-dir) pass through.
      basecamp = inputs.logos-basecamp;
      runnerPkg = system:
        let
          pkgs = import nixpkgs { inherit system; };
          deps = logos-module-builder.lib.common.collectModuleDeps { } system uiInputs
            runnerUi.config.dependencies;
          depsRoot = import "${basecamp}/nix/devDeps.nix" {
            inherit pkgs system;
            lgpm = basecamp.inputs.logos-package-manager.packages.${system}.cli;
          } {
            packages = pkgs.lib.mapAttrsToList (name: package: { inherit name package; }) deps;
            exclude = [ "muster_ui" ];
          };
        in pkgs.writeShellScriptBin "muster-ui" ''
          exec ${basecamp.packages.${system}.app-standalone}/bin/LogosBasecamp \
            --module ${runnerUi.packages.${system}.install} --modules-dir ${depsRoot} "$@"
        '';
    in
      base // {
        packages = builtins.mapAttrs
          (system: sysPkgs: sysPkgs // { runner = runnerPkg system; })
          base.packages;
      };
}
