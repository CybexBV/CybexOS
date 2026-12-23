//! Compiles the screens, with the translations in lang/, and gives the Rust
//! side the same catalogue (src/lang.rs).
use std::{env, fs, path::Path};

/// The messages of a .po file: msgid and msgstr, joined over their lines.
fn messages(text: &str) -> Vec<(String, String)> {
    let (mut found, mut id, mut value, mut into_value) = (Vec::new(), String::new(), String::new(), false);
    let unquote = |line: &str| line.trim().trim_start_matches('"').trim_end_matches('"').replace("\\n", "\n").replace("\\\"", "\"");
    for line in text.lines().chain(["msgid \"\""]) {
        if let Some(rest) = line.strip_prefix("msgid ") {
            if !id.is_empty() && !value.is_empty() {
                found.push((std::mem::take(&mut id), std::mem::take(&mut value)));
            }
            (id, value, into_value) = (unquote(rest), String::new(), false);
        } else if let Some(rest) = line.strip_prefix("msgstr ") {
            (value, into_value) = (unquote(rest), true);
        } else if line.starts_with('"') {
            if into_value { &mut value } else { &mut id }.push_str(&unquote(line));
        }
    }
    found
}

fn main() {
    let config = slint_build::CompilerConfiguration::new()
        .with_bundled_translations("lang")
        .with_default_translation_context(slint_build::DefaultTranslationContext::None);
    slint_build::compile_with_config("ui/app.slint", config).expect("compile ui/app.slint");
    println!("cargo:rerun-if-changed=lang");
    let dutch = messages(&fs::read_to_string("lang/nl/LC_MESSAGES/cybexos-installer.po").expect("read the Dutch catalogue"));
    let entries: String = dutch.iter().map(|(id, value)| format!("    ({id:?}, {value:?}),\n")).collect();
    let out = Path::new(&env::var("OUT_DIR").expect("OUT_DIR")).join("dutch.rs");
    fs::write(out, format!("pub static DUTCH: &[(&str, &str)] = &[\n{entries}];\n")).expect("write the catalogue");
}
