//! Ribbon API 1 sidecar. Kept outside the upstream Lua manifest format.

use cc_plugins::{Locales, When};
use serde::Deserialize;
use std::collections::BTreeSet;
use std::io::Read;
use std::path::{Component, Path, PathBuf};

const MAX_BYTES: u64 = 64 * 1024;

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Declaration {
    pub version: u32,
    pub tabs: Vec<Tab>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Tab {
    pub id: String,
    pub label: String,
    #[serde(default)]
    pub order: i32,
    #[serde(default)]
    pub when: Option<String>,
    pub panels: Vec<Panel>,
    #[serde(skip)]
    pub conditions: Vec<When>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Panel {
    pub id: String,
    pub label: String,
    #[serde(default)]
    pub order: i32,
    #[serde(default)]
    pub when: Option<String>,
    pub items: Vec<Item>,
    #[serde(skip)]
    pub conditions: Vec<When>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    #[default]
    Button,
    Pulldown,
    Split,
    Stack,
    Separator,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Size {
    #[default]
    Large,
    Small,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Item {
    pub id: String,
    #[serde(default)]
    pub kind: Kind,
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub command: Option<String>,
    #[serde(default)]
    pub tooltip: String,
    #[serde(default)]
    pub icon: Option<String>,
    #[serde(default)]
    pub size: Size,
    #[serde(default)]
    pub when: Option<String>,
    #[serde(default)]
    pub items: Vec<Item>,
    #[serde(skip)]
    pub conditions: Vec<When>,
    #[serde(skip)]
    pub icon_path: Option<PathBuf>,
}

fn identifier(value: &str) -> Result<(), String> {
    if value.is_empty()
        || value.len() > 64
        || !value.bytes().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_')
    {
        return Err(format!("invalid ribbon id or command: {value}"));
    }
    Ok(())
}

fn unique(ids: &mut BTreeSet<String>, id: &str) -> Result<(), String> {
    identifier(id)?;
    if !ids.insert(id.to_owned()) {
        return Err(format!("duplicate ribbon id: {id}"));
    }
    Ok(())
}

fn label(value: &mut String, locales: &Locales) -> Result<(), String> {
    *value = locales.resolve(value);
    if value.trim().is_empty() || value.chars().count() > 100 {
        return Err("ribbon labels require 1 to 100 characters".into());
    }
    Ok(())
}

fn conditions(value: &Option<String>) -> Result<Vec<When>, String> {
    value.as_deref().map(When::parse_list).transpose().map(Option::unwrap_or_default)
}

fn local_file(root: &Path, relative: &str) -> Result<PathBuf, String> {
    if relative.is_empty()
        || relative.contains(['\\', ':'])
        || Path::new(relative).components().any(|part| !matches!(part, Component::Normal(_)))
    {
        return Err("ribbon paths must stay inside the plugin folder".into());
    }
    let path = root.join(relative).canonicalize().map_err(|e| e.to_string())?;
    if !path.starts_with(root) || !path.is_file() {
        return Err("ribbon file is outside the plugin folder".into());
    }
    Ok(path)
}

/// Load and validate a whole sidecar before publishing any of its tabs.
pub fn load(root: &Path, plugin: &str, commands: &[(String, String)]) -> Result<Vec<Tab>, String> {
    if !root.join("ribbon.toml").try_exists().map_err(|e| e.to_string())? {
        return Ok(Vec::new());
    }
    let root = root.canonicalize().map_err(|e| e.to_string())?;
    let path = local_file(&root, "ribbon.toml")?;
    let mut source = String::new();
    std::fs::File::open(path)
        .map_err(|e| e.to_string())?
        .take(MAX_BYTES + 1)
        .read_to_string(&mut source)
        .map_err(|e| e.to_string())?;
    if source.len() as u64 > MAX_BYTES {
        return Err("ribbon.toml exceeds 64 KiB".into());
    }
    let mut declaration: Declaration = toml::from_str(&source).map_err(|e| e.to_string())?;
    if declaration.version != 1 || declaration.tabs.is_empty() || declaration.tabs.len() > 8 {
        return Err("ribbon.toml requires version = 1 and 1 to 8 tabs".into());
    }
    let locales = Locales::load(&root)?;
    let mut tab_ids = BTreeSet::new();
    let mut count = 0;
    for tab in &mut declaration.tabs {
        unique(&mut tab_ids, &tab.id)?;
        label(&mut tab.label, &locales)?;
        tab.conditions = conditions(&tab.when)?;
        if tab.panels.is_empty() || tab.panels.len() > 16 {
            return Err("a ribbon tab requires 1 to 16 panels".into());
        }
        let mut panel_ids = BTreeSet::new();
        for panel in &mut tab.panels {
            unique(&mut panel_ids, &panel.id)?;
            label(&mut panel.label, &locales)?;
            panel.conditions = conditions(&panel.when)?;
            if panel.items.is_empty() {
                return Err("a ribbon panel requires items".into());
            }
            let mut item_ids = BTreeSet::new();
            for item in &mut panel.items {
                validate_item(item, &root, plugin, commands, &locales, &mut item_ids, &mut count)?;
            }
        }
        tab.panels.sort_by_key(|panel| panel.order);
    }
    declaration.tabs.sort_by_key(|tab| tab.order);
    Ok(declaration.tabs)
}

fn validate_item(
    item: &mut Item,
    root: &Path,
    plugin: &str,
    commands: &[(String, String)],
    locales: &Locales,
    ids: &mut BTreeSet<String>,
    count: &mut usize,
) -> Result<(), String> {
    *count += 1;
    if *count > 256 {
        return Err("a plugin ribbon may contain at most 256 items".into());
    }
    unique(ids, &item.id)?;
    item.conditions = conditions(&item.when)?;
    item.tooltip = locales.resolve(&item.tooltip);
    if item.tooltip.len() > 4096 {
        return Err("ribbon tooltip exceeds 4096 bytes".into());
    }
    if !matches!(item.kind, Kind::Stack | Kind::Separator) {
        label(&mut item.label, locales)?;
    }
    if let Some(icon) = &item.icon {
        let path = local_file(root, icon)?;
        if path.extension().and_then(|x| x.to_str()) != Some("svg")
            || path.metadata().map_err(|e| e.to_string())?.len() > cc_plugins::contributions::MAX_ICON
        {
            return Err("ribbon icons must be SVG files of at most 64 KiB".into());
        }
        item.icon_path = Some(path);
    }
    if item.kind == Kind::Button {
        let short = item.command.as_deref().ok_or("a ribbon button requires a command")?;
        identifier(short)?;
        let full = format!("{plugin}__{short}");
        if !commands.iter().any(|(name, _)| name == &full) {
            return Err(format!("ribbon command {full} is not registered by this plugin"));
        }
        if !item.items.is_empty() {
            return Err("a ribbon button cannot contain items".into());
        }
        item.command = Some(full);
    } else if item.command.is_some() {
        return Err("only ribbon buttons declare commands".into());
    }
    match item.kind {
        Kind::Stack
            if !(2..=3).contains(&item.items.len())
                || item
                    .items
                    .iter()
                    .any(|child| !matches!(child.kind, Kind::Button | Kind::Pulldown | Kind::Split)) =>
        {
            return Err("a stack requires 2 or 3 buttons, pulldowns or split buttons".into());
        }
        Kind::Pulldown | Kind::Split
            if item.items.is_empty()
                || item.items.len() > 32
                || !item.items.iter().any(|child| child.kind == Kind::Button)
                || item.items.iter().any(|child| !matches!(child.kind, Kind::Button | Kind::Separator)) =>
        {
            return Err("a menu requires 1 to 32 buttons or separators, including a button".into());
        }
        Kind::Separator if !item.items.is_empty() => return Err("a separator cannot contain items".into()),
        _ => {}
    }
    // Allowed child kinds bound recursion to stack -> menu -> button.
    for child in &mut item.items {
        validate_item(child, root, plugin, commands, locales, ids, count)?;
    }
    Ok(())
}
