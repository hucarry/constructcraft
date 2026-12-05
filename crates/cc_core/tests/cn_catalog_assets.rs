//! The downloadable China catalogs mirror the assets embedded in cc_core.
use std::collections::BTreeSet;
use std::fs;
use std::path::Path;

fn filenames(dir: &Path, prefix: &str, extension: &str) -> BTreeSet<String> {
    fs::read_dir(dir)
        .unwrap()
        .map(|entry| entry.unwrap().file_name().into_string().unwrap())
        .filter(|name| name.starts_with(prefix) && name.ends_with(extension))
        .collect()
}

#[test]
fn china_resource_pack_matches_embedded_catalogs() {
    let core = Path::new(env!("CARGO_MANIFEST_DIR"));
    for (folder, prefix, extension) in
        [("materials", "cn-", ".json"), ("pipes", "cn-", ".json"), ("profiles", "gb_", ".csv")]
    {
        let embedded = core.join("assets").join(folder);
        let pack = core.join("../../cn-standards").join(folder);
        let files = filenames(&embedded, prefix, extension);
        assert!(!files.is_empty(), "no China catalogs in {}", embedded.display());
        assert_eq!(files, filenames(&pack, "", extension), "{folder}: catalog filenames differ");
        for file in files {
            let original = fs::read_to_string(embedded.join(&file)).unwrap();
            let copy = fs::read_to_string(pack.join(&file)).unwrap();
            if extension == ".json" {
                let data = |text: &str| serde_json::from_str::<serde_json::Value>(text).unwrap();
                assert_eq!(data(&original), data(&copy), "{folder}/{file}");
            } else {
                assert!(original.lines().eq(copy.lines()), "{folder}/{file}: catalog rows differ");
            }
        }
    }
}
