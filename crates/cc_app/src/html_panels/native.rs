use super::{Incoming, Pending, Spec, assets};
use serde_json::{Value, json};
use std::borrow::Cow;
use std::collections::BTreeMap;
use std::sync::mpsc::{self, Receiver, Sender, SyncSender, TrySendError};
use std::time::Duration;
use tao::{
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder, EventLoopProxy, EventLoopWindowTarget},
    platform::{
        run_return::EventLoopExtRunReturn,
        windows::{EventLoopBuilderExtWindows, WindowBuilderExtWindows},
    },
    window::{Window, WindowBuilder},
};
use wry::{WebContext, WebView, WebViewBuilder, http};

#[derive(Debug)]
pub enum ToApp {
    Message(Incoming),
    Error(String),
}

#[cfg_attr(test, derive(Debug))]
enum Action {
    #[cfg(test)]
    Script(String, String),
    #[cfg(test)]
    Resize(String, tao::dpi::PhysicalSize<u32>),
    #[cfg(test)]
    Inspect(String, Sender<(u64, tao::dpi::PhysicalSize<u32>)>),
    #[cfg(test)]
    Evaluate(String, String, Sender<String>),
    Open(Spec, bool, Option<Pending>),
    Reply(Pending, Value),
    Reject(String, u64, String),
    Reload(BTreeMap<String, Spec>),
    Captured(String, Spec, String),
    Clear,
    Close(String),
    Shutdown,
}

pub struct Bridge {
    proxy: EventLoopProxy<Action>,
    receive: Receiver<Incoming>,
    errors: Receiver<String>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl std::fmt::Debug for Bridge {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("HtmlPanelBridge")
    }
}

#[derive(Clone)]
struct Host {
    proxy: EventLoopProxy<Action>,
    output: SyncSender<Incoming>,
    errors: Sender<String>,
    ctx: egui::Context,
}

impl Host {
    fn report(&self, error: String) {
        let _ = self.errors.send(error);
        self.ctx.request_repaint();
    }

    fn submit(&self, incoming: Incoming) {
        let pending = match super::request(&incoming.body) {
            Ok(request) => Pending { key: incoming.key.clone(), epoch: incoming.epoch, id: request.id },
            Err(error) => {
                let _ = self.proxy.send_event(Action::Reject(incoming.key, incoming.epoch, error));
                return;
            }
        };
        let error = match self.output.try_send(incoming) {
            Ok(()) => {
                self.ctx.request_repaint();
                return;
            }
            Err(TrySendError::Full(_)) => "HTML panel request queue is full. Try again shortly.",
            Err(TrySendError::Disconnected(_)) => "HTML panel service is unavailable",
        };
        let packet = json!({"id": pending.id, "ok": false, "error": error});
        let _ = self.proxy.send_event(Action::Reply(pending, packet));
    }
}

impl Bridge {
    pub fn start(ctx: egui::Context) -> Result<Self, String> {
        let (ready_tx, ready_rx) = mpsc::sync_channel(1);
        let (out_tx, out_rx) = mpsc::sync_channel(128);
        let (error_tx, error_rx) = mpsc::channel();
        let thread = std::thread::Builder::new()
            .name("constructcraft-html-panels".into())
            .spawn(move || {
                let report = error_tx.clone();
                let repaint = ctx.clone();
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    let mut builder = EventLoopBuilder::<Action>::with_user_event();
                    builder.with_any_thread(true);
                    let mut event_loop = builder.build();
                    let proxy = event_loop.create_proxy();
                    if ready_tx.send(proxy.clone()).is_err() {
                        return;
                    }
                    let host = Host { proxy, output: out_tx, errors: error_tx, ctx };
                    let mut panels: BTreeMap<String, OpenPanel> = BTreeMap::new();
                    event_loop.run_return(move |event, target, flow| {
                        *flow = ControlFlow::Wait;
                        match event {
                            #[cfg(test)]
                            Event::UserEvent(Action::Script(key, script)) => {
                                if let Some(panel) = panels.get(&key) {
                                    let _ = panel.webview.evaluate_script(&script);
                                }
                            }
                            #[cfg(test)]
                            Event::UserEvent(Action::Resize(key, size)) => {
                                if let Some(panel) = panels.get(&key) {
                                    panel.window.set_inner_size(size);
                                }
                            }
                            #[cfg(test)]
                            Event::UserEvent(Action::Inspect(key, sender)) => {
                                if let Some(panel) = panels.get(&key) {
                                    let _ = sender.send((panel.spec.epoch, panel.window.inner_size()));
                                }
                            }
                            #[cfg(test)]
                            Event::UserEvent(Action::Evaluate(key, script, sender)) => {
                                if let Some(panel) = panels.get(&key) {
                                    let _ = panel.webview.evaluate_script_with_callback(&script, move |value| {
                                        let _ = sender.send(value);
                                    });
                                }
                            }
                            Event::UserEvent(Action::Open(spec, dev, pending)) => {
                                let result = open(target, &mut panels, &host, spec, dev);
                                if let Some(pending) = pending {
                                    let packet = match result {
                                        Ok(()) => json!({"id": pending.id, "ok": true, "result": null}),
                                        Err(error) => json!({"id": pending.id, "ok": false, "error": error}),
                                    };
                                    reply(&panels, &pending, &packet);
                                } else if let Err(error) = result {
                                    host.report(error);
                                }
                            }
                            Event::UserEvent(Action::Reply(pending, packet)) => reply(&panels, &pending, &packet),
                            Event::UserEvent(Action::Reject(key, epoch, error)) => {
                                if let Some(panel) = panels.get(&key).filter(|panel| panel.spec.epoch == epoch) {
                                    let error = json!(error);
                                    let _ = panel
                                        .webview
                                        .evaluate_script(&format!("window.__constructcraftRejectAll({error});"));
                                }
                            }
                            Event::UserEvent(Action::Close(key)) => {
                                panels.remove(&key);
                            }
                            Event::UserEvent(Action::Clear) => panels.clear(),
                            Event::UserEvent(Action::Reload(specs)) => {
                                panels.retain(|key, _| specs.contains_key(key));
                                for (key, panel) in &mut panels {
                                    let Some(spec) = specs.get(key) else { continue };
                                    if spec.epoch == panel.spec.epoch || panel.reloading == Some(spec.epoch) {
                                        continue;
                                    }
                                    panel.reloading = Some(spec.epoch);
                                    let proxy = host.proxy.clone();
                                    let key = key.clone();
                                    let spec = spec.clone();
                                    if let Err(error) = panel.webview.evaluate_script_with_callback(
                                        "window.__constructcraftCaptureState()",
                                        move |state| {
                                            let _ =
                                                proxy.send_event(Action::Captured(key.clone(), spec.clone(), state));
                                        },
                                    ) {
                                        panel.reloading = None;
                                        host.report(format!("HTML panel state capture failed: {error}"));
                                    }
                                }
                            }
                            Event::UserEvent(Action::Captured(key, spec, state)) => {
                                let Some(previous) = panels.get_mut(&key).filter(|p| p.reloading == Some(spec.epoch))
                                else {
                                    return;
                                };
                                previous.reloading = None;
                                let snapshot = match parse_snapshot(&state) {
                                    Ok(snapshot) => snapshot,
                                    Err(error) => {
                                        host.report(error);
                                        return;
                                    }
                                };
                                match create(target, spec, previous.dev, &host, Some((previous, snapshot))) {
                                    Ok(panel) => {
                                        panels.insert(key, panel);
                                    }
                                    Err(error) => host.report(error),
                                }
                            }
                            Event::UserEvent(Action::Shutdown) => {
                                panels.clear();
                                *flow = ControlFlow::Exit;
                            }
                            Event::WindowEvent { window_id, event: WindowEvent::CloseRequested, .. } => {
                                panels.retain(|_, panel| panel.window.id() != window_id);
                            }
                            _ => {}
                        }
                    });
                }));
                if result.is_err() {
                    let _ = report.send("HTML panel window initialization failed".into());
                    repaint.request_repaint();
                }
            })
            .map_err(|e| e.to_string())?;
        let proxy = ready_rx.recv_timeout(Duration::from_secs(10)).map_err(|e| e.to_string())?;
        Ok(Self { proxy, receive: out_rx, errors: error_rx, thread: Some(thread) })
    }

    pub fn receive(&self) -> Option<ToApp> {
        self.errors.try_recv().ok().map(ToApp::Error).or_else(|| self.receive.try_recv().ok().map(ToApp::Message))
    }
    pub fn open(&self, spec: Spec, dev: bool, pending: Option<Pending>) -> Result<(), String> {
        self.proxy.send_event(Action::Open(spec, dev, pending)).map_err(|_| "HTML panel service is unavailable".into())
    }
    pub fn reply(&self, pending: &Pending, packet: Value) {
        let _ = self.proxy.send_event(Action::Reply(pending.clone(), packet));
    }
    pub fn reload(&self, specs: BTreeMap<String, Spec>) {
        let _ = self.proxy.send_event(Action::Reload(specs));
    }
    pub fn clear(&self) {
        let _ = self.proxy.send_event(Action::Clear);
    }
    pub fn close(&self, key: &str) {
        let _ = self.proxy.send_event(Action::Close(key.into()));
    }
}

impl Drop for Bridge {
    fn drop(&mut self) {
        let _ = self.proxy.send_event(Action::Shutdown);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

#[cfg(test)]
impl Bridge {
    pub fn test_script(&self, key: &str, script: &str) {
        let _ = self.proxy.send_event(Action::Script(key.into(), script.into()));
    }
    pub fn test_resize(&self, key: &str, width: u32, height: u32) {
        let _ = self.proxy.send_event(Action::Resize(key.into(), tao::dpi::PhysicalSize::new(width, height)));
    }
    pub fn test_inspect(&self, key: &str) -> (u64, tao::dpi::PhysicalSize<u32>) {
        let (sender, receiver) = mpsc::channel();
        self.proxy.send_event(Action::Inspect(key.into(), sender)).unwrap();
        receiver.recv_timeout(Duration::from_secs(10)).unwrap()
    }
    pub fn test_evaluate(&self, key: &str, script: &str) -> Value {
        let (sender, receiver) = mpsc::channel();
        self.proxy.send_event(Action::Evaluate(key.into(), script.into(), sender)).unwrap();
        serde_json::from_str(&receiver.recv_timeout(Duration::from_secs(10)).unwrap()).unwrap()
    }
}

// Drop the WebView before its native window.
struct OpenPanel {
    webview: WebView,
    window: Window,
    _context: WebContext,
    spec: Spec,
    dev: bool,
    reloading: Option<u64>,
}

fn reply(panels: &BTreeMap<String, OpenPanel>, pending: &Pending, packet: &Value) {
    if let Some(panel) = panels.get(&pending.key).filter(|panel| panel.spec.epoch == pending.epoch) {
        let _ = panel.webview.evaluate_script(&format!("window.__constructcraftReply({packet});"));
    }
}

fn open(
    target: &EventLoopWindowTarget<Action>,
    panels: &mut BTreeMap<String, OpenPanel>,
    host: &Host,
    spec: Spec,
    dev: bool,
) -> Result<(), String> {
    if let Some(panel) = panels.get(&spec.key) {
        if panel.spec.epoch != spec.epoch {
            return Err("HTML panel is reloading. Try again shortly.".into());
        }
        panel.window.set_visible(true);
        panel.window.set_focus();
    } else {
        let panel = create(target, spec.clone(), dev, host, None)?;
        panels.insert(spec.key, panel);
    }
    Ok(())
}

fn parse_snapshot(text: &str) -> Result<Value, String> {
    if text.len() > super::MAX_MESSAGE {
        return Err("HTML panel form state exceeds 256 KiB".into());
    }
    let value: Value = serde_json::from_str(text).map_err(|e| format!("HTML panel state capture failed: {e}"))?;
    if !value.is_object() {
        return Err("HTML panel state capture failed".into());
    }
    Ok(value)
}

fn create(
    target: &EventLoopWindowTarget<Action>,
    spec: Spec,
    dev: bool,
    host: &Host,
    previous: Option<(&OpenPanel, Value)>,
) -> Result<OpenPanel, String> {
    // Fail the open request if its entry was removed or became unreadable after registration.
    assets::read(&spec.root, &spec.panel.entry)?;
    let mut builder = WindowBuilder::new()
        .with_window_classname("ConstructCraft HTML Panel")
        .with_title(&spec.panel.title)
        .with_inner_size(tao::dpi::LogicalSize::new(spec.panel.width, spec.panel.height))
        .with_min_inner_size(tao::dpi::LogicalSize::new(240, 180));
    if let Some((previous, _)) = &previous {
        builder = builder
            .with_inner_size(previous.window.inner_size())
            .with_maximized(previous.window.is_maximized())
            .with_focused(previous.window.is_focused());
        if let Ok(position) = previous.window.outer_position() {
            builder = builder.with_position(position);
        }
    }
    let window = builder.build(target).map_err(|e| e.to_string())?;
    #[cfg(not(test))]
    let data = crate::recovery::data_dir().map(|root| root.join("html-panels").join(&spec.plugin));
    #[cfg(test)]
    let data = Some(std::env::temp_dir().join(format!("cc-html-profile-{}", std::process::id())).join(&spec.plugin));
    if let Some(path) = &data {
        std::fs::create_dir_all(path).map_err(|e| e.to_string())?;
    }
    let mut context = WebContext::new(data);
    let root = spec.root.clone();
    let navigation = format!("{}/", spec.origin());
    let source = navigation.clone();
    let key = spec.key.clone();
    let epoch = spec.epoch;
    let host = host.clone();
    let mut webview = WebViewBuilder::new_with_web_context(&mut context)
        .with_custom_protocol("ccpanel".into(), move |_, req| asset_response(&root, req))
        .with_url(spec.url())
        .with_initialization_script(include_str!("bridge.js"))
        .with_initialization_script(include_str!("form_state.js"))
        .with_navigation_handler(move |url| url.starts_with(&navigation))
        .with_new_window_req_handler(|_, _| wry::NewWindowResponse::Deny)
        .with_download_started_handler(|_, _| false)
        .with_devtools(dev)
        .with_ipc_handler(move |request| {
            if request.uri().to_string().starts_with(&source) {
                host.submit(Incoming { epoch, key: key.clone(), body: request.into_body() });
            }
        });
    if let Some((_, snapshot)) = previous {
        webview = webview.with_initialization_script(format!("window.__constructcraftRestoreState({snapshot});"));
    }
    let webview = webview.build(&window).map_err(|e| format!("HTML panel: {e}"))?;
    Ok(OpenPanel { webview, window, _context: context, spec, dev, reloading: None })
}

fn asset_response(root: &std::path::Path, request: http::Request<Vec<u8>>) -> http::Response<Cow<'static, [u8]>> {
    let (status, mime, body) = match assets::read(root, request.uri().path()) {
        Ok((mime, body)) => (http::StatusCode::OK, mime, body),
        Err(_) => (http::StatusCode::NOT_FOUND, "text/plain", b"Panel asset unavailable".to_vec()),
    };
    let mut response = http::Response::new(Cow::Owned(body));
    *response.status_mut() = status;
    let headers = response.headers_mut();
    headers.insert(http::header::CONTENT_TYPE, http::HeaderValue::from_static(mime));
    headers.insert(http::header::CACHE_CONTROL, http::HeaderValue::from_static("no-store"));
    headers.insert("X-Content-Type-Options", http::HeaderValue::from_static("nosniff"));
    headers.insert("Content-Security-Policy", http::HeaderValue::from_static(
        "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"
    ));
    response
}
