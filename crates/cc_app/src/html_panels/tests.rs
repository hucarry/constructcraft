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
fn html_panels_reload_only_the_changed_plugin() {
    let mut state = state();
    let root = std::env::temp_dir().join(format!("cc-html-selective-{}", std::process::id()));
    std::fs::create_dir_all(&root).unwrap();
    std::fs::write(root.join("index.html"), "<!doctype html><input id='text'>").unwrap();
    std::fs::write(root.join("ui.toml"), "version=1\n[[panels]]\ncommand='open'\ntitle='Other'\nentry='index.html'")
        .unwrap();
    let mut other = state.plugins.listed.iter().find(|plugin| plugin.id == "service_points_html").unwrap().clone();
    other.id = "panel_other".into();
    other.dir = root.clone();
    other.commands = vec![("panel_other__open".into(), "Other".into())];
    state.plugins.listed.push(other);
    reload(&mut state);
    let main = "service_points_html__open";
    let other = "panel_other__open";
    let main_epoch = state.plugins.html.specs[main].epoch;
    let other_epoch = state.plugins.html.specs[other].epoch;
    reload(&mut state);
    assert_eq!(state.plugins.html.specs[main].epoch, main_epoch);
    assert_eq!(state.plugins.html.specs[other].epoch, other_epoch);
    std::fs::write(root.join("new.css"), "input {color: red}").unwrap();
    reload(&mut state);
    assert_eq!(state.plugins.html.specs[main].epoch, main_epoch);
    assert_ne!(state.plugins.html.specs[other].epoch, other_epoch);
    state.prefs.plugins_off.insert("panel_other".into());
    reload(&mut state);
    assert!(!state.plugins.html.specs.contains_key(other));
    assert_eq!(state.plugins.html.specs[main].epoch, main_epoch);
    state.plugins.html.close_all();
    assert_ne!(state.plugins.html.specs[main].epoch, main_epoch, "document replacement invalidates every page");
    std::fs::remove_dir_all(root).unwrap();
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
    let suite = std::env::temp_dir().join(format!("cc-html-native-{}", std::process::id()));
    let root = suite.join("service_points_html");
    std::fs::create_dir_all(root.join("ui")).unwrap();
    for file in ["plugin.toml", "ui.toml", "main.lua"] {
        std::fs::copy(example().join(file), root.join(file)).unwrap();
    }
    for file in std::fs::read_dir(example().join("ui")).unwrap() {
        let file = file.unwrap();
        std::fs::copy(file.path(), root.join("ui").join(file.file_name())).unwrap();
    }
    let other = suite.join("panel_other");
    std::fs::create_dir_all(&other).unwrap();
    std::fs::write(other.join("plugin.toml"), "id='panel_other'\nname='Other'\nversion='0.1.0'\napi=2").unwrap();
    std::fs::write(other.join("ui.toml"), "version=1\n[[panels]]\ncommand='open'\ntitle='Other'\nentry='index.html'")
        .unwrap();
    std::fs::write(other.join("main.lua"), "ccad.command { name='open', title='Other', run=function() return {} end }")
        .unwrap();
    std::fs::write(other.join("index.html"), "<!doctype html><input id='other' value='unchanged'>").unwrap();
    state.prefs.plugin_dev_folder = Some(suite.clone());
    crate::plugins_ui::load(&mut state);
    let bridge = native::Bridge::start(egui::Context::default()).unwrap();
    let main = "service_points_html__open";
    let other_key = "panel_other__open";
    assert!(state.plugins.html.specs.contains_key(main), "{:?}", state.plugins.listed);
    assert!(state.plugins.html.specs.contains_key(other_key), "{:?}", state.plugins.listed);
    bridge.open(state.plugins.html.specs[main].clone(), false, None).unwrap();
    bridge.open(state.plugins.html.specs[other_key].clone(), false, None).unwrap();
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
            state.plugins.html.bridge.as_ref().unwrap().open(spec, false, None).unwrap();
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

    // Fill the host queue without draining it. The API call must reject immediately.
    let bridge = state.plugins.html.bridge.as_ref().unwrap();
    bridge.test_evaluate(
        main,
        r#"(() => {
      for (let i = 0; i < 128; i++) window.ipc.postMessage(JSON.stringify({id:'fill-' + i, method:'context'}));
      constructcraft.context().then(() => window.queueError = 'unexpected success', e => window.queueError = e.message);
    })()"#,
    );
    let started = Instant::now();
    loop {
        let result = bridge.test_evaluate(main, "window.queueError || ''");
        if result.as_str().is_some_and(|text| text.contains("queue is full")) {
            break;
        }
        assert!(started.elapsed() < Duration::from_secs(5), "queue overflow must reject promptly: {result}");
        std::thread::sleep(Duration::from_millis(30));
    }
    while let Some(event) = state.plugins.html.bridge.as_ref().unwrap().receive() {
        match event {
            native::ToApp::Message(message) => dispatch(&mut state, message),
            native::ToApp::Error(error) => panic!("{error}"),
        }
    }

    // A missing entry must reject the originating open Promise.
    state.plugins.html.bridge.as_ref().unwrap().close("service_points_html__materials");
    let materials = root.join("ui/materials.html");
    let contents = std::fs::read_to_string(&materials).unwrap();
    std::fs::remove_file(&materials).unwrap();
    wait_for_native_marker(
        &mut state,
        main,
        r#"
      if (!window.openFailureChecked) {
        window.openFailureChecked = true;
        constructcraft.open('materials').then(
          () => window.ipc.postMessage(JSON.stringify({id:'test-error',method:'open unexpectedly succeeded'})),
          () => window.ipc.postMessage(JSON.stringify({id:'open-rejected',method:'context'}))
        );
      }
    "#,
        "open-rejected",
    );
    std::fs::write(&materials, contents).unwrap();

    // Serialization and send failures must not leak pending slots or timers.
    let bridge_test = include_str!("bridge_tests.js").replace("BRIDGE_SOURCE", include_str!("bridge.js"));
    wait_for_native_marker(&mut state, main, &bridge_test, "bridge-checked");

    // Re-run the example against corrupt/old storage in its real DOM.
    let app_source = include_str!("../../../../examples/plugins/service_points_html/ui/app.js");
    let storage_test = include_str!("storage_tests.js").replace("APP_SOURCE", app_source);
    wait_for_native_marker(&mut state, main, &storage_test, "storage-checked");

    let bridge = state.plugins.html.bridge.as_ref().unwrap();
    bridge.test_evaluate(main, "document.querySelector('#message').value = 'unsaved input'; document.querySelector('#connection').open = true;");
    bridge.test_evaluate(other_key, "window.keepAliveMarker = 'same page'");
    bridge.test_resize(main, 580, 680);
    let (_, size) = bridge.test_inspect(main);
    let other_before = bridge.test_inspect(other_key);
    // The page source is read from disk again, with fresh callback epochs.
    let index = root.join("ui/index.html");
    let html = std::fs::read_to_string(&index).unwrap();
    std::fs::write(index, html.replace("<body>", "<body data-reloaded='yes'>")).unwrap();
    crate::plugins_ui::load(&mut state);
    wait_for_native_marker(
        &mut state,
        main,
        r#"
      if(document.body?.dataset.reloaded === 'yes' && document.querySelector('#message').value === 'unsaved input'
          && document.querySelector('#connection').open && !window.__reloadChecked) {
        window.__reloadChecked = true;
        constructcraft.run('echo', {text:'after reload'}).then(reply => {
          if(reply.text === 'after reload') window.ipc.postMessage(JSON.stringify({id:'reloaded',method:'context'}));
        });
      }
    "#,
        "reloaded",
    );
    let bridge = state.plugins.html.bridge.as_ref().unwrap();
    assert_eq!(bridge.test_inspect(main).1, size, "resized dimensions survive a reload");
    assert_eq!(bridge.test_inspect(other_key), other_before, "unrelated plugin keeps its revision and geometry");
    assert_eq!(bridge.test_evaluate(other_key, "window.keepAliveMarker"), "same page");
    assert_eq!(bridge.test_evaluate(other_key, "document.querySelector('#other').value"), "unchanged");
    state.plugins.html.close_all();
    drop(state);
    std::fs::remove_dir_all(suite).unwrap();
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
                    let request = request(&incoming.body).unwrap();
                    assert_ne!(request.id, "test-error", "{}", request.method);
                    let done = incoming.key == key && request.id == marker;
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
