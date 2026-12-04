use super::{Incoming, Spec, assets};
use std::borrow::Cow;
use std::collections::BTreeMap;
use std::sync::mpsc::{self, Receiver, SyncSender};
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

enum Action {
    #[cfg(test)]
    Script(String, String),
    Open(Spec, bool),
    Reply(String, serde_json::Value),
    Reload(u64, BTreeMap<String, Spec>),
    Clear(u64),
    Close(String),
    Shutdown,
}

pub struct Bridge {
    proxy: EventLoopProxy<Action>,
    receive: Receiver<ToApp>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl std::fmt::Debug for Bridge {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("HtmlPanelBridge")
    }
}

impl Bridge {
    pub fn start(ctx: egui::Context, epoch: u64) -> Result<Self, String> {
        let (ready_tx, ready_rx) = mpsc::sync_channel(1);
        let (out_tx, out_rx) = mpsc::sync_channel(128);
        let thread = std::thread::Builder::new()
            .name("constructcraft-html-panels".into())
            .spawn(move || {
                let report = out_tx.clone();
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    let mut builder = EventLoopBuilder::<Action>::with_user_event();
                    builder.with_any_thread(true);
                    let mut event_loop = builder.build();
                    if ready_tx.send(event_loop.create_proxy()).is_err() {
                        return;
                    }
                    let mut epoch = epoch;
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
                            Event::UserEvent(Action::Open(spec, dev)) => {
                                if let Some(panel) = panels.get(&spec.key) {
                                    panel.window.set_visible(true);
                                    panel.window.set_focus();
                                } else {
                                    match create(target, spec.clone(), dev, epoch, out_tx.clone(), ctx.clone()) {
                                        Ok(panel) => {
                                            panels.insert(spec.key, panel);
                                        }
                                        Err(error) => {
                                            let _ = out_tx.try_send(ToApp::Error(error));
                                            ctx.request_repaint();
                                        }
                                    }
                                }
                            }
                            Event::UserEvent(Action::Reply(key, packet)) => {
                                if let Some(panel) = panels.get(&key) {
                                    let script = format!("window.__constructcraftReply({packet});");
                                    let _ = panel.webview.evaluate_script(&script);
                                }
                            }
                            Event::UserEvent(Action::Close(key)) => {
                                panels.remove(&key);
                            }
                            Event::UserEvent(Action::Clear(new_epoch)) => {
                                panels.clear();
                                epoch = new_epoch;
                            }
                            Event::UserEvent(Action::Reload(new_epoch, specs)) => {
                                epoch = new_epoch;
                                // Recreate callbacks too, so queued messages from old pages become stale.
                                let reopen: Vec<_> = panels
                                    .iter()
                                    .filter_map(|(key, panel)| {
                                        specs
                                            .get(key)
                                            .map(|spec| (spec.clone(), panel.dev, panel.window.outer_position().ok()))
                                    })
                                    .collect();
                                panels.clear();
                                for (spec, dev, position) in reopen {
                                    match create(target, spec.clone(), dev, epoch, out_tx.clone(), ctx.clone()) {
                                        Ok(panel) => {
                                            if let Some(position) = position {
                                                panel.window.set_outer_position(position);
                                            }
                                            panels.insert(spec.key, panel);
                                        }
                                        Err(error) => {
                                            let _ = out_tx.try_send(ToApp::Error(error));
                                            ctx.request_repaint();
                                        }
                                    }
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
                    let _ = report.try_send(ToApp::Error("HTML panel window initialization failed".into()));
                }
            })
            .map_err(|e| e.to_string())?;
        let proxy = ready_rx.recv_timeout(Duration::from_secs(10)).map_err(|e| e.to_string())?;
        Ok(Self { proxy, receive: out_rx, thread: Some(thread) })
    }

    pub fn receive(&self) -> Option<ToApp> {
        self.receive.try_recv().ok()
    }
    pub fn open(&self, spec: Spec, dev: bool) {
        let _ = self.proxy.send_event(Action::Open(spec, dev));
    }
    pub fn reply(&self, key: &str, packet: serde_json::Value) {
        let _ = self.proxy.send_event(Action::Reply(key.into(), packet));
    }
    pub fn reload(&self, epoch: u64, specs: BTreeMap<String, Spec>) {
        let _ = self.proxy.send_event(Action::Reload(epoch, specs));
    }
    pub fn clear(&self, epoch: u64) {
        let _ = self.proxy.send_event(Action::Clear(epoch));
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
}

// Drop the WebView before its native window.
struct OpenPanel {
    webview: WebView,
    window: Window,
    _context: WebContext,
    dev: bool,
}

fn create(
    target: &EventLoopWindowTarget<Action>,
    spec: Spec,
    dev: bool,
    epoch: u64,
    output: SyncSender<ToApp>,
    ctx: egui::Context,
) -> Result<OpenPanel, String> {
    let window = WindowBuilder::new()
        .with_window_classname("ConstructCraft HTML Panel")
        .with_title(&spec.panel.title)
        .with_inner_size(tao::dpi::LogicalSize::new(spec.panel.width, spec.panel.height))
        .with_min_inner_size(tao::dpi::LogicalSize::new(240, 180))
        .build(target)
        .map_err(|e| e.to_string())?;
    let data = crate::recovery::data_dir().map(|root| root.join("html-panels").join(&spec.plugin));
    if let Some(path) = &data {
        std::fs::create_dir_all(path).map_err(|e| e.to_string())?;
    }
    let mut context = WebContext::new(data);
    let root = spec.root.clone();
    let origin = spec.origin();
    let navigation = format!("{origin}/");
    let source = navigation.clone();
    let key = spec.key.clone();
    let webview = WebViewBuilder::new_with_web_context(&mut context)
        .with_custom_protocol("ccpanel".into(), move |_, req| asset_response(&root, req))
        .with_url(spec.url())
        .with_initialization_script(include_str!("bridge.js"))
        .with_navigation_handler(move |url| url.starts_with(&navigation))
        .with_new_window_req_handler(|_, _| wry::NewWindowResponse::Deny)
        .with_download_started_handler(|_, _| false)
        .with_devtools(dev)
        .with_ipc_handler(move |request| {
            if request.uri().to_string().starts_with(&source) && request.body().len() <= super::MAX_MESSAGE {
                let message = Incoming { epoch, key: key.clone(), body: request.into_body() };
                let _ = output.try_send(ToApp::Message(message));
                ctx.request_repaint();
            }
        })
        .build(&window)
        .map_err(|e| format!("HTML panel: {e}"))?;
    Ok(OpenPanel { webview, window, _context: context, dev })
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
