use std::io::Read;
use std::path::{Component, Path, PathBuf};

pub fn local_file(root: &Path, relative: &str) -> Result<PathBuf, String> {
    if relative.is_empty()
        || relative.contains(['\\', ':', '?', '#', '\0'])
        || relative.split('/').any(|part| part.is_empty() || part == "." || part == ".." || part.starts_with('.'))
        || Path::new(relative).components().any(|part| !matches!(part, Component::Normal(_)))
    {
        return Err("panel paths must stay inside the plugin folder".into());
    }
    let path = root.join(relative).canonicalize().map_err(|e| e.to_string())?;
    if !path.starts_with(root) || !path.is_file() {
        return Err("panel asset is outside the plugin folder".into());
    }
    Ok(path)
}

pub fn read(root: &Path, encoded: &str) -> Result<(&'static str, Vec<u8>), String> {
    let relative = percent_encoding::percent_decode_str(encoded.trim_start_matches('/'))
        .decode_utf8()
        .map_err(|e| e.to_string())?;
    let path = local_file(root, &relative)?;
    let mime = match path.extension().and_then(|ext| ext.to_str()).unwrap_or_default() {
        "html" => "text/html; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "js" => "text/javascript; charset=utf-8",
        "json" => "application/json",
        "svg" => "image/svg+xml",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "webp" => "image/webp",
        "woff2" => "font/woff2",
        _ => return Err("unsupported panel asset type".into()),
    };
    const MAX_ASSET: u64 = 8 * 1024 * 1024;
    let mut data = Vec::new();
    std::fs::File::open(path)
        .map_err(|e| e.to_string())?
        .take(MAX_ASSET + 1)
        .read_to_end(&mut data)
        .map_err(|e| e.to_string())?;
    if data.len() as u64 > MAX_ASSET {
        return Err("panel asset exceeds 8 MiB".into());
    }
    Ok((mime, data))
}
