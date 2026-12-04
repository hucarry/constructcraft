use super::*;
use cc_core::{Document, Project};

fn example() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../examples/plugins/service_points_html")
}

fn state() -> AppState {
    let mut state = AppState::new(Document::new(Project::from_template()));
    state.project_open = true;
    state.show_home = false;
    state.prefs.plugin_dev_mode = true;
    state.prefs.plugin_dev_folder = Some(example());
    crate::plugins_ui::load(&mut state);
    state
}

#[test]
fn html_panels_validate_paths_and_messages() {
    let root = example().canonicalize().unwrap();
    assert!(assets::local_file(&root, "ui/index.html").is_ok());
    for path in
        ["../main.lua", "/ui/index.html", "ui/../../secret.html", "C:/secret.html", "ui\\index.html", ".git/config"]
    {
        assert!(assets::local_file(&root, path).is_err(), "{path}");
    }
    assert!(assets::read(&root, "/%2e%2e/main.lua").is_err());
    assert!(request(&" ".repeat(MAX_MESSAGE + 1)).is_err());
    assert!(request(r#"{"id":"","method":"context"}"#).is_err());
}

#[test]
fn html_panels_open_commands_and_reload_assets() {
    let mut state = state();
    let name = "service_points_html__open";
    assert!(state.plugins.html.specs.contains_key(name));
    crate::plugin_form::open(&mut state, name);
    assert!(state.dialogs.plugin_form.is_none());
    #[cfg(all(windows, feature = "html-panels"))]
    assert_eq!(state.plugins.html.queued.len(), 1);
    for path in ["ui/index.html", "ui/styles.css", "ui/app.js"] {
        assert!(crate::plugin_dev::watched(Path::new(path)));
    }
    state.prefs.plugins_off.insert("service_points_html".into());
    crate::plugins_ui::load(&mut state);
    assert!(state.plugins.html.specs.is_empty());
    assert!(state.plugins.html.queued.is_empty());
}

#[test]
fn html_panels_restrict_bridge_to_own_commands_and_stale_pages() {
    let mut state = state();
    let spec = state.plugins.html.specs["service_points_html__open"].clone();
    assert!(own_command(&spec, "echo", &state).is_ok());
    for name in ["project_open", "other__edit", "wall_create"] {
        assert!(own_command(&spec, name, &state).is_err());
    }
    let revision = state.session.doc.revision();
    dispatch(
        &mut state,
        Incoming {
            epoch: 999,
            key: spec.key,
            body: r#"{"id":"1","method":"run","command":"echo","args":{"text":"test"}}"#.into(),
        },
    );
    assert_eq!(revision, state.session.doc.revision());
}

#[test]
fn html_panels_keep_model_changes_transactional() {
    let root = std::env::temp_dir().join(format!("cc-html-transaction-{}", std::process::id()));
    std::fs::create_dir_all(root.join("ui")).unwrap();
    std::fs::write(root.join("ui/index.html"), "<!doctype html>").unwrap();
    std::fs::write(root.join("plugin.toml"), "id='panel_test'\nname='test'\nversion='0.1.0'\napi=2").unwrap();
    std::fs::write(root.join("ui.toml"), "version=1\n[[panels]]\ncommand='draw'\ntitle='Test'\nentry='ui/index.html'")
        .unwrap();
    std::fs::write(
        root.join("main.lua"),
        r#"
      ccad.command {
        name = "draw", title = "draw",
        run = function(args)
          local wall = ccad.run("wall_create", {start={0,0}, ["end"]={3,0}, height=2.8})
          if args.fail then error("deliberate failure") end
          return wall
        end
      }
    "#,
    )
    .unwrap();
    let mut state = AppState::new(Document::new(Project::from_template()));
    state.project_open = true;
    state.show_home = false;
    state.prefs.plugin_dev_mode = true;
    state.prefs.plugin_dev_folder = Some(root.clone());
    crate::plugins_ui::load(&mut state);
    let epoch = state.plugins.html.epoch;
    let walls = state.project().walls().count();
    let undo = state.session.doc.undo_depth();
    for fail in [true, false] {
        dispatch(
            &mut state,
            Incoming {
                epoch,
                key: "panel_test__draw".into(),
                body: json!({"id": "1", "method": "run", "command": "draw", "args": {"fail": fail}}).to_string(),
            },
        );
        let added = usize::from(!fail);
        assert_eq!(state.project().walls().count(), walls + added);
        assert_eq!(state.session.doc.undo_depth(), undo + added);
    }
    state.session.execute("undo", json!({})).unwrap();
    assert_eq!(state.project().walls().count(), walls);
    drop(state);
    std::fs::remove_dir_all(root).unwrap();
}

#[cfg(all(windows, feature = "html-panels"))]
#[test]
#[ignore = "requires a Windows desktop and the WebView2 runtime"]
fn html_panels_native_webview_smoke() {
    use std::time::{Duration, Instant};
    use winit::platform::windows::EventLoopBuilderExtWindows;
    let editor_events = winit::event_loop::EventLoop::builder().with_any_thread(true).build().unwrap();
    // Register the same window class used by eframe before opening a Tao panel.
    // Sharing the default class would dispatch Tao events through winit's callback.
    #[allow(deprecated)]
    let _editor = editor_events.create_window(winit::window::Window::default_attributes().with_visible(false)).unwrap();
    let mut state = state();
    let root = std::env::temp_dir().join(format!("cc-html-native-{}", std::process::id()));
    std::fs::create_dir_all(root.join("ui")).unwrap();
    for file in ["plugin.toml", "ui.toml", "main.lua"] {
        std::fs::copy(example().join(file), root.join(file)).unwrap();
    }
    for file in std::fs::read_dir(example().join("ui")).unwrap() {
        let file = file.unwrap();
        std::fs::copy(file.path(), root.join("ui").join(file.file_name())).unwrap();
    }
    state.prefs.plugin_dev_folder = Some(root.clone());
    crate::plugins_ui::load(&mut state);
    let epoch = state.plugins.html.epoch;
    let bridge = native::Bridge::start(egui::Context::default(), epoch).unwrap();
    let main = "service_points_html__open";
    bridge.open(state.plugins.html.specs[main].clone(), false);
    state.plugins.html.bridge = Some(bridge);
    let test = r#"
      if (document.querySelector('#groups .group') && !window.__smoke) {
        window.__smoke = true;
        (async () => {
          const reply = await constructcraft.run('echo', {text:'native bridge works'});
          if(reply.text !== 'native bridge works') throw new Error('echo mismatch');
          for (const name of ['adjust','connect','path','spec','materials']) await constructcraft.open(name);
          window.ipc.postMessage(JSON.stringify({id:'smoke-done',method:'context'}));
        })().catch(e => window.ipc.postMessage(JSON.stringify({id:'smoke-error',method:e.message})));
      }
    "#;
    let start = Instant::now();
    let mut complete = false;
    while start.elapsed() < Duration::from_secs(35) {
        let bridge = state.plugins.html.bridge.as_ref().unwrap();
        bridge.test_script(main, test);
        if let Some(message) = bridge.receive() {
            match message {
                native::ToApp::Error(error) => panic!("{error}"),
                native::ToApp::Message(incoming) => {
                    let message = request(&incoming.body).unwrap();
                    assert_ne!(message.id, "smoke-error", "{}", message.method);
                    complete = message.id == "smoke-done";
                    dispatch(&mut state, incoming);
                }
            }
        }
        let queued = std::mem::take(&mut state.plugins.html.queued);
        for spec in queued {
            state.plugins.html.bridge.as_ref().unwrap().open(spec, false);
        }
        if complete {
            break;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    assert!(complete, "HTML, CSS, JavaScript, Lua replies and child panels must all run");
    for name in ["adjust", "connect", "path", "spec", "materials"] {
        let key = format!("service_points_html__{name}");
        wait_for_native_marker(
            &mut state,
            &key,
            r#"
          if(document.querySelector('#fields').children.length > 0) {
            window.ipc.postMessage(JSON.stringify({id:'ready',method:'context'}));
          }
        "#,
            "ready",
        );
    }
    // The page source is read from disk again, with fresh callback epochs.
    let index = root.join("ui/index.html");
    let html = std::fs::read_to_string(&index).unwrap();
    std::fs::write(index, html.replace("<body>", "<body data-reloaded='yes'>")).unwrap();
    crate::plugins_ui::load(&mut state);
    wait_for_native_marker(
        &mut state,
        main,
        r#"
      if(document.body?.dataset.reloaded === 'yes' && !window.__reloadChecked) {
        window.__reloadChecked = true;
        constructcraft.run('echo', {text:'after reload'}).then(reply => {
          if(reply.text === 'after reload') window.ipc.postMessage(JSON.stringify({id:'reloaded',method:'context'}));
        });
      }
    "#,
        "reloaded",
    );
    state.plugins.html.close_all();
    drop(state);
    std::fs::remove_dir_all(root).unwrap();
}

#[cfg(all(windows, feature = "html-panels"))]
fn wait_for_native_marker(state: &mut AppState, key: &str, script: &str, marker: &str) {
    use std::time::{Duration, Instant};
    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(15) {
        let bridge = state.plugins.html.bridge.as_ref().unwrap();
        bridge.test_script(key, script);
        if let Some(message) = bridge.receive() {
            match message {
                native::ToApp::Error(error) => panic!("{error}"),
                native::ToApp::Message(incoming) => {
                    let done = incoming.key == key && request(&incoming.body).unwrap().id == marker;
                    dispatch(state, incoming);
                    if done {
                        return;
                    }
                }
            }
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    panic!("missing {marker} from {key}");
}
