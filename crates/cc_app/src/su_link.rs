//! Manual opt-in for applying changes to one selection file in the current desktop document.
use crate::state::AppState;
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime};

const START: &str = "skp_tag_mapper__sync_auto_start";
const STOP: &str = "skp_tag_mapper__sync_auto_stop";
const RECEIVE: &str = "skp_tag_mapper__sync_auto_receive";
const INTERVAL: Duration = Duration::from_millis(450);

pub struct Receiver {
    path: PathBuf,
    source: String,
    stamp: Option<(SystemTime, u64)>,
    next: Instant,
}

fn stamp(path: &Path) -> Option<(SystemTime, u64)> {
    let meta = std::fs::metadata(path).ok()?;
    Some((meta.modified().ok()?, meta.len()))
}

pub fn prepare(command: &str, args: &Value) -> Option<Receiver> {
    if command != START {
        return None;
    }
    let path = PathBuf::from(args.get("path")?.as_str()?);
    Some(Receiver { stamp: stamp(&path), path, source: String::new(), next: Instant::now() })
}

pub fn configure(state: &mut AppState, command: &str, receiver: Option<Receiver>, report: &Value) {
    if command == STOP || command == START {
        state.su_link = receiver.and_then(|mut r| {
            if report.get("applied")?.as_bool()? {
                r.source = report.get("source")?.as_str()?.to_owned();
                Some(r)
            } else {
                None
            }
        });
        if let Some(text) = report.get("status").and_then(Value::as_str) {
            state.message = text.to_owned();
        }
    }
}

pub fn poll(ctx: &egui::Context, state: &mut AppState) {
    if state.su_link.is_none() {
        return;
    }
    ctx.request_repaint_after(INTERVAL);
    if state.show_home
        || state.sketch.is_some()
        || state.component_env.is_some()
        || state.interaction.drag.is_some()
        || state.interaction.anchor.is_some()
        || state.dialogs.plugin_form.is_some()
        || crate::jobs::busy(state)
        || ctx.memory(|m| m.top_modal_layer().is_some())
        || ctx.input(|i| i.pointer.any_down())
    {
        return;
    }
    poll_at(state, Instant::now());
}

pub(crate) fn poll_at(state: &mut AppState, now: Instant) {
    let Some(receiver) = &mut state.su_link else { return };
    if now < receiver.next {
        return;
    }
    receiver.next = now + INTERVAL;
    let stamp = stamp(&receiver.path);
    if stamp == receiver.stamp {
        return;
    }
    receiver.stamp = stamp;
    if stamp.is_none() {
        return;
    } // A sender can temporarily move or replace the file.
    let args = json!({"path":receiver.path,"source":receiver.source});
    match state.session.execute(RECEIVE, args) {
        Ok(report) => {
            if report.get("applied").and_then(Value::as_bool) != Some(true) {
                state.su_link = None;
            }
            if let Some(text) = report.get("status").and_then(Value::as_str) {
                state.message = text.to_owned();
            }
            state.sync();
        }
        Err(e) => {
            state.su_link = None;
            state.message = e.message;
        }
    }
}
