//! The guest is the program to deploy: its image id is the program id on chain, and every private
//! PDA derives from it. So the committed `artifacts/msig.bin` is the source of truth, as LEZ
//! commits its own `artifacts/`. Its image id is computed here, and nix never needs the risc0 guest
//! toolchain. Set MSIG_BUILD_GUEST=1 to rebuild the guest with risc0-build (rzup's toolchain); then
//! commit its .bin and deploy that build (`methods/guest`, programs/lez-msig/lez04/CLAUDE.md).
//!
//! Since LEZ v0.4.1 there is ONE v0.4 guest, the current core and adapter with D19's rotation
//! (docs/design/lez-msig.md D20): the 0.4.0-rc3 line's two (the deployed program and the next one)
//! were both rebuilt anyway, and nothing older is deployed on a v0.4.1 zone.
use std::{env, fs, path::PathBuf};

fn embed(name: &str, file: &str) -> String {
    let dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let bin = dir.join("../artifacts").join(file).canonicalize().unwrap_or_else(|_| panic!("artifacts/{file}"));
    println!("cargo:rerun-if-changed={}", bin.display());
    let elf = fs::read(&bin).unwrap_or_else(|_| panic!("artifacts/{file} (or set MSIG_BUILD_GUEST=1)"));
    let id: [u32; 8] = risc0_binfmt::compute_image_id(&elf).expect("a valid R0BF guest").into();
    format!(
        "pub const {name}_ELF: &[u8] = include_bytes!(r#\"{p}\"#);\npub const {name}_PATH: &str = r#\"{p}\"#;\npub const {name}_ID: [u32; 8] = {id:?};\n",
        p = bin.display()
    )
}

fn main() {
    println!("cargo:rerun-if-env-changed=MSIG_BUILD_GUEST");
    if env::var_os("MSIG_BUILD_GUEST").is_some() {
        risc0_build::embed_methods();
        return;
    }
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    fs::write(out.join("methods.rs"), embed("MSIG", "msig.bin")).unwrap();
}
