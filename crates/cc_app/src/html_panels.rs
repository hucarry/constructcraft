//! Versioned HTML panels contributed by loaded Lua plugins.
//!
//! ui.toml lives beside plugin.toml. Only the plugin's own registered commands
//! cross the bridge, through the existing Session and its permission/undo rules.

mod assets;
#[cfg(all(windows, feature = "html-panels"))]
mod native;
#[cfg(test)]
mod tests;

use crate::state::AppState;
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

const MAX_MESSAGE: usize = 256 * 1024;

pub fn watched(path: &Path) -> bool {
    if path.components().any(|part| part.as_os_str().to_string_lossy().starts_with('.')) {
        return false;
    }
    path.extension().and_then(|ext| ext.to_str()).is_some_and(|ext| {
        ["html", "css", "js", "json", "png", "jpg", "jpeg", "webp", "woff2"]
            .iter()
            .any(|known| ext.eq_ignore_ascii_case(known))
    })
}

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct Declaration {
    version: u32,
    panels: Vec<Panel>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Panel {
    command: String,
    title: String,
    entry: String,
    #[serde(default = "default_width")]
    width: u32,
    #[serde(default = "default_height")]
    height: u32,
}

fn default_width() -> u32 {
    400
}
fn default_height() -> u32 {
    720
}

#[derive(Clone, Debug)]
struct Spec {
    key: String,
    plugin: String,
    root: PathBuf,
    panel: Panel,
    epoch: u64,
}

impl Spec {
    fn origin(&self) -> String {
        format!("http://ccpanel.{}", self.plugin)
    }
    fn url(&self) -> String {
        format!("{}/{}", self.origin(), self.panel.entry)
    }
}

fn declarations(root: &Path, plugin: &str, commands: &[(String, String)]) -> Result<Vec<Spec>, String> {
    let path = root.join("ui.toml");
    if !path.exists() {
        return Ok(Vec::new());
    }
    if std::fs::metadata(&path).map_err(|e| e.to_string())?.len() > 64 * 1024 {
        return Err("ui.toml exceeds 64 KiB".into());
    }
    let source = std::fs::read_to_string(path).map_err(|e| e.to_string())?;
    let declaration: Declaration = toml::from_str(&source).map_err(|e| e.to_string())?;
    if declaration.version != 1 || declaration.panels.len() > 32 {
        return Err("ui.toml requires version = 1 and at most 32 panels".into());
    }
    let root = root.canonicalize().map_err(|e| e.to_string())?;
    let mut result = BTreeMap::new();
    for panel in declaration.panels {
        let key = format!("{plugin}__{}", panel.command);
        if !commands.iter().any(|(name, _)| name == &key) {
            return Err(format!("panel command {key} is not registered by this plugin"));
        }
        if panel.title.trim().is_empty()
            || panel.title.len() > 256
            || !(240..=1600).contains(&panel.width)
            || !(180..=1200).contains(&panel.height)
        {
            return Err(format!("invalid title or dimensions for {key}"));
        }
        let entry = assets::local_file(&root, &panel.entry)?;
        if entry.extension().and_then(|x| x.to_str()) != Some("html") {
            return Err(format!("{} must be an HTML entry", panel.entry));
        }
        let spec = Spec { key: key.clone(), plugin: plugin.into(), root: root.clone(), panel, epoch: 0 };
        if result.insert(key, spec).is_some() {
            return Err("duplicate panel command".into());
        }
    }
    Ok(result.into_values().collect())
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    id: String,
    method: String,
    #[serde(default)]
    command: String,
    #[serde(default)]
    args: Value,
}

fn request(text: &str) -> Result<Request, String> {
    if text.len() > MAX_MESSAGE {
        return Err("panel message exceeds 256 KiB".into());
    }
    let request: Request = serde_json::from_str(text).map_err(|e| e.to_string())?;
    if request.id.is_empty() || request.id.len() > 128 {
        return Err("invalid request id".into());
    }
    Ok(request)
}

fn own_command(spec: &Spec, short: &str, state: &AppState) -> Result<String, String> {
    if short.is_empty()
        || short.len() > 64
        || !short.bytes().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_')
    {
        return Err("use a short command name registered by this plugin".into());
    }
    let name = format!("{}__{short}", spec.plugin);
    if state.session.describe(&name).is_none() {
        return Err(format!("unknown plugin command {name}"));
    }
    Ok(name)
}

#[derive(Debug)]
struct Incoming {
    epoch: u64,
    key: String,
    body: String,
}

#[derive(Clone, Debug)]
struct Pending {
    key: String,
    id: String,
    epoch: u64,
}

#[derive(Debug, Default)]
pub struct Runtime {
    specs: BTreeMap<String, Spec>,
    queued: Vec<Spec>,
    pending: Option<Pending>,
    epoch: u64,
    snapshots: BTreeMap<String, crate::plugin_dev::Snapshot>,
    #[cfg(all(windows, feature = "html-panels"))]
    bridge: Option<native::Bridge>,
}

impl Runtime {
    pub fn close_all(&mut self) {
        self.epoch = self.epoch.wrapping_add(1);
        for spec in self.specs.values_mut() {
            spec.epoch = self.epoch;
        }
        self.queued.clear();
        self.pending = None;
        #[cfg(all(windows, feature = "html-panels"))]
        if let Some(bridge) = &self.bridge {
            bridge.clear();
        }
    }

    pub fn complete_pending(&mut self, result: &cc_engine::Result<Value>) -> bool {
        let Some(pending) = self.pending.take() else { return false };
        self.reply(&pending, result.clone().map_err(|e| e.message));
        true
    }

    fn reply(&self, pending: &Pending, result: Result<Value, String>) {
        if self.specs.get(&pending.key).is_none_or(|spec| spec.epoch != pending.epoch) {
            return;
        }
        let packet = match result {
            Ok(value) => json!({"id": pending.id, "ok": true, "result": value}),
            Err(error) => json!({"id": pending.id, "ok": false, "error": error}),
        };
        #[cfg(all(windows, feature = "html-panels"))]
        if let Some(bridge) = &self.bridge {
            bridge.reply(pending, packet);
        }
        #[cfg(not(all(windows, feature = "html-panels")))]
        let _ = (pending, packet);
    }
}

pub fn reload(state: &mut AppState) {
    use crate::plugin_console::Kind;
    let mut specs = BTreeMap::new();
    let mut snapshots = BTreeMap::new();
    state.plugins.html.epoch = state.plugins.html.epoch.wrapping_add(1);
    for plugin in &state.plugins.listed {
        if plugin.error.is_some() || plugin.commands.is_empty() || state.prefs.plugins_off.contains(&plugin.id) {
            continue;
        }
        match declarations(&plugin.dir, &plugin.id, &plugin.commands) {
            Ok(mut panels) => {
                if panels.is_empty() {
                    continue;
                }
                let snapshot = crate::plugin_dev::plugin_snapshot(&plugin.dir);
                let unchanged = state.plugins.html.snapshots.get(&plugin.id) == Some(&snapshot);
                for spec in &mut panels {
                    spec.epoch = state.plugins.html.epoch;
                    if let Some(previous) = state.plugins.html.specs.get(&spec.key)
                        && unchanged
                        && previous.root == spec.root
                        && previous.panel == spec.panel
                    {
                        spec.epoch = previous.epoch;
                    }
                }
                snapshots.insert(plugin.id.clone(), snapshot);
                specs.extend(panels.into_iter().map(|spec| (spec.key.clone(), spec)));
            }
            Err(error) => state.plugins.console.push(&plugin.id, Kind::Error, format!("ui.toml: {error}")),
        }
    }
    state.plugins.html.specs = specs;
    state.plugins.html.snapshots = snapshots;
    state.plugins.html.queued.clear();
    #[cfg(all(windows, feature = "html-panels"))]
    if let Some(bridge) = &state.plugins.html.bridge {
        bridge.reload(state.plugins.html.specs.clone());
    }
}

/// Returns true when a declared HTML panel took this command.
pub fn open(state: &mut AppState, command: &str) -> bool {
    let Some(spec) = state.plugins.html.specs.get(command).cloned() else { return false };
    #[cfg(all(windows, feature = "html-panels"))]
    if !state.plugins.html.queued.iter().any(|item| item.key == spec.key) {
        state.plugins.html.queued.push(spec);
    }
    #[cfg(not(all(windows, feature = "html-panels")))]
    {
        let _ = spec;
        state.message = "HTML panels require the Windows html-panels build.".into();
    }
    true
}

pub fn poll(ctx: &egui::Context, state: &mut AppState) {
    #[cfg(all(windows, feature = "html-panels"))]
    {
        let runtime = &mut state.plugins.html;
        if !runtime.queued.is_empty() && runtime.bridge.is_none() {
            match native::Bridge::start(ctx.clone()) {
                Ok(bridge) => runtime.bridge = Some(bridge),
                Err(error) => {
                    runtime.queued.clear();
                    state.message = error;
                    return;
                }
            }
        }
        if let Some(bridge) = &runtime.bridge {
            for spec in runtime.queued.drain(..) {
                if let Err(error) = bridge.open(spec, state.prefs.plugin_dev_mode, None) {
                    state.message = error;
                }
            }
        }
        // Bound work per frame so a page cannot starve the editor.
        for _ in 0..32 {
            let event = state.plugins.html.bridge.as_ref().and_then(native::Bridge::receive);
            match event {
                Some(native::ToApp::Message(message)) => {
                    dispatch(state, message);
                    ctx.request_repaint();
                }
                Some(native::ToApp::Error(error)) => state.message = error,
                None => break,
            }
        }
    }
    #[cfg(not(all(windows, feature = "html-panels")))]
    let _ = (ctx, state);
}

fn dispatch(state: &mut AppState, incoming: Incoming) {
    let runtime = &state.plugins.html;
    let Some(spec) = runtime.specs.get(&incoming.key).cloned() else { return };
    if incoming.epoch != spec.epoch {
        return;
    }
    let request = match request(&incoming.body) {
        Ok(request) => request,
        Err(error) => {
            state.plugins.console.push(&spec.plugin, crate::plugin_console::Kind::Error, error);
            return;
        }
    };
    let pending = Pending { key: spec.key.clone(), id: request.id.clone(), epoch: spec.epoch };
    if request.method == "open" {
        let result = open_requested(state, &spec, &request.command, &pending);
        if let Err(error) = result {
            state.plugins.html.reply(&pending, Err(error));
        }
        return;
    }
    let result = match request.method.as_str() {
        "context" => Ok(json!({
            "api": 1,
            "plugin": spec.plugin,
            "projectOpen": state.project_open && !state.show_home,
            "selection": state.selection.iter().map(|id| id.0).collect::<Vec<_>>(),
            "units": "m"
        })),
        "run" => own_command(&spec, &request.command, state).and_then(|name| {
            if crate::jobs::busy(state) || state.plugins.html.pending.is_some() {
                return Err("another command is running".into());
            }
            if !state.project_open || state.show_home {
                return Err("open a project before running a model command".into());
            }
            if !request.args.is_object() {
                return Err("command arguments must be an object".into());
            }
            #[cfg(all(windows, feature = "html-panels"))]
            if let Some(bridge) = &state.plugins.html.bridge {
                bridge.reply(&pending, json!({"id": request.id, "accepted": true}));
            }
            match state.session.execute(&name, request.args) {
                Ok(value) => Ok(value),
                Err(error) if error.code == cc_engine::ErrorCode::Pending => {
                    state.plugins.html.pending = Some(pending.clone());
                    Ok(Value::Null)
                }
                Err(error) => Err(error.message),
            }
        }),
        "close" => {
            #[cfg(all(windows, feature = "html-panels"))]
            if let Some(bridge) = &state.plugins.html.bridge {
                bridge.close(&spec.key);
            }
            Ok(Value::Null)
        }
        _ => Err("unknown panel method".into()),
    };
    let printed = state.session.take_extension_messages();
    crate::plugin_console::record(state, &printed);
    if !state.plugins.html.pending.as_ref().is_some_and(|p| p.id == request.id && p.key == spec.key) {
        state.plugins.html.reply(&pending, result);
    }
}

fn open_requested(state: &AppState, spec: &Spec, command: &str, pending: &Pending) -> Result<(), String> {
    let name = own_command(spec, command, state)?;
    let target = state.plugins.html.specs.get(&name).ok_or("this command has no HTML panel")?;
    #[cfg(all(windows, feature = "html-panels"))]
    {
        let bridge = state.plugins.html.bridge.as_ref().ok_or("HTML panel service is unavailable")?;
        bridge.open(target.clone(), state.prefs.plugin_dev_mode, Some(pending.clone()))
    }
    #[cfg(not(all(windows, feature = "html-panels")))]
    {
        let _ = (target, pending);
        Err("HTML panels require the Windows html-panels build.".into())
    }
}
