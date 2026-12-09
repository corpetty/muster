{
  # lez_msig_v04_module 0.3.0: lez-msig's private posture on LEZ v0.4 as a Logos module, named apart
  # from the v0.3 lez_msig_module so a host can hold both (exo-cc7;
  # docs/design/lez-msig.md §6, RFP-005 U.1). The v0.3 module (0.1.0) is ../flake.nix; the two
  # LEZ lines cannot share a dependency graph, so each is its own build of the same contract. The
  # cargo workspace here is the module package: the builder copies this directory and builds
  # `-p lez_msig_v04_module` (metadata.json's nix.rust.env), whose staticlib links into the plugin.
  # linux-amd64 first: risc0 on darwin needs LEZ's Metal workaround.
  description = "lez_msig_v04_module: proves and sends lez-msig's private transactions (LEZ v0.4)";

  nixConfig = {
    extra-substituters = [ "https://cache.nix.logos.co/public" ];
    extra-trusted-public-keys = [ "public:l4HrXgL4nw246+LBh2SOJyhz64BoGegOYLheT/iIAPU=" ];
  };

  inputs = {
    # Basecamp 0.3.2's generation: protocol 9d59f5de (0.9.0), cpp-sdk 3bf5365c, rust-sdk
    # 040e94e8 (Cargo.toml pins the same rev; tools/regen.sh checks). No SDK overrides.
    logos-module-builder.url = "github:logos-co/logos-module-builder/0.3.3";

    # LEZ at the tag Cargo.lock pins: only its artifacts/ is read. lee's and programs' build
    # scripts embed the privacy circuit and the built-in programs from it (build_utils), found
    # by walking up from the crate, which a vendored crate cannot (see lezArtifactsHook).
    lez-src = { url = "github:logos-blockchain/logos-execution-zone/v0.4.1"; flake = false; };

    # The pins LEZ v0.4.1's own flake builds its wallet with (the same as v0.3.0's and v0.4.0-rc3's);
    # keep them in step with Cargo.lock.
    logos-blockchain-circuits.url = "github:logos-blockchain/logos-blockchain-circuits/2846ee7a4cfa24458bb8063412ab2e753b344d2f";
    rust-rapidsnark.url = "github:logos-blockchain/logos-blockchain-rust-rapidsnark/e91187f8ccb5bbfc7bb00dac88169112428da78f";
  };

  outputs = inputs@{ self, logos-module-builder, lez-src, logos-blockchain-circuits, rust-rapidsnark, ... }:
    let
      nixpkgs = logos-module-builder.inputs.nixpkgs;
      systems = [ "x86_64-linux" ];
      forAllSystems = fn: nixpkgs.lib.genAttrs systems fn;

      module = system:
        let
          pkgs = import nixpkgs { inherit system; };
          # LEZ v0.4.1 locks risc0 3.1.0, whose risc0-circuit-recursion 4.1.0 ships its zkr files as
          # crates (risc0-circuit-recursion-zkrs): no build.rs download, so no RECURSION_SRC_PATH, and
          # risc0's S3 bucket (403 since 2026-11-23, exo-ba5) is out of the build. LEZ's own flake
          # dropped its recursionZkr fetch at v0.4.1 too.
          # Put LEZ's artifacts/ where build_utils' upward walk looks from a vendored crate. The
          # builder takes no preBuild; a setup hook registers one (logos-co/lez-payment-streams'
          # flake does the same).
          lezArtifactsHook = pkgs.makeSetupHook { name = "lez-artifacts-hook"; }
            (pkgs.writeText "lez-artifacts-hook.sh" ''
              lezArtifactsLink() {
                for d in "$NIX_BUILD_TOP/cargo-vendor-dir" "$NIX_BUILD_TOP"; do
                  [ -d "$d" ] && ln -sfn ${lez-src}/artifacts "$d/artifacts"
                done
              }
              preBuildHooks+=(lezArtifactsLink)
            '');
          # The staticlib holds five static GMPs: 6.2.1 in each of LEZ's four circuit libraries, 6.3.0 in
          # rapidsnark's. The plugin's link takes 6.2.1's errno.o first; then 6.3.0's realloc.o needs
          # __gmp_overflow_in_mpz, which only 6.3.0's errno.o defines, and both errno.o define the rest
          # ("multiple definition of `__gmp_exception'"). Keep 6.3.0's alone, a superset; refuse an
          # archive that no longer looks like this.
          oneGmpErrnoHook = pkgs.makeSetupHook { name = "one-gmp-errno-hook"; }
            (pkgs.writeText "one-gmp-errno-hook.sh" ''
              oneGmpErrno() {
                local a t n
                t=$(mktemp -d)
                for a in "$out"/lib/*.a; do
                  n=$(ar t "$a" | grep -cx errno.o || true)
                  while [ "$n" -gt 1 ]; do
                    (cd "$t" && rm -f errno.o && ar xN 1 "$a" errno.o)
                    if nm --defined-only "$t/errno.o" | grep -q __gmp_overflow_in_mpz; then break; fi
                    nm --defined-only "$t/errno.o" | grep -q __gmp_exception || { echo "errno.o in $a is not GMP's" >&2; return 1; }
                    ar dN 1 "$a" errno.o
                    n=$((n - 1))
                  done
                  ranlib "$a"
                  [ "$n" -eq 1 ] || { echo "$a holds $n errno.o, expected GMP 6.3's alone" >&2; return 1; }
                done
              }
              postInstallHooks+=(oneGmpErrno)
            '');
          # The builder compiles only this directory, but msig_core lives in ../core (the same rules
          # for both LEZ lines). Stage a copy with core inside and the workspace pointing at it.
          moduleSrc = pkgs.runCommand "lez-msig-v04-module-src" {} ''
            cp -R --no-preserve=mode,ownership ${./.} $out
            cp -R --no-preserve=mode,ownership ${../core} $out/core
            sed -i 's|msig_core = { path = "../core" }|msig_core = { path = "core" }|' $out/Cargo.toml
            grep -q 'msig_core = { path = "core" }' $out/Cargo.toml
            # a path dependency inside the workspace directory becomes a member, and would pull
            # msig_core's dev-dependencies into a lockfile that does not hold them
            sed -i 's|exclude = \["methods/guest"\]|exclude = ["methods/guest", "core"]|' $out/Cargo.toml
            grep -q 'exclude = \["methods/guest", "core"\]' $out/Cargo.toml
          '';
        in
        logos-module-builder.lib.mkLogosModule {
          src = moduleSrc;
          configFile = ./metadata.json;
          flakeInputs = inputs;
          # glibc 2.41 and later refuse to dlopen a library whose PT_GNU_STACK asks for an executable
          # stack ("cannot enable executable stack as shared object requires"), and the staticlib
          # carries rapidsnark's fq_asm.o, which has no .note.GNU-stack, so the link marks the plugin
          # RWE. Nothing in it runs code on the stack: clear the flag, and fail the build if any shipped
          # library still asks for one. Seen 2026-12-09 on glibc 2.43; glibc 2.39 loads it either way.
          postInstall = ''
            for so in $out/lib/*.so*; do
              [ -f "$so" ] && [ ! -L "$so" ] || continue
              ${pkgs.python3}/bin/python3 ${./tools/clear_execstack.py} "$so"
              if ${pkgs.binutils}/bin/readelf -lW "$so" | grep GNU_STACK | grep -q RWE; then
                echo "$so still asks for an executable stack" >&2; exit 1
              fi
            done
          '';
          rustExtraNativeBuildInputs = [ lezArtifactsHook oneGmpErrnoHook pkgs.llvmPackages.libclang ];
          rustEnv = {
            LBC_ROOT_DIR = "${logos-blockchain-circuits.packages.${system}.default}";
            RAPIDSNARK_LIB_DIR = "${rust-rapidsnark.packages.${system}.rapidsnark}";
            LIBCLANG_PATH = "${pkgs.llvmPackages.libclang.lib}/lib";
            # rocksdb + the risc0 prover + the LEZ graph: bound rustc's parallelism
            CARGO_BUILD_JOBS = "16";
          };
        };
    in
    {
      packages = forAllSystems (system: (module system).packages.${system});
    };
}
