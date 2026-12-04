use super::*;
use cc_core::{Document, Project};
use egui::accesskit::Role;
use egui_kittest::Harness;
use egui_kittest::kittest::{NodeT, Queryable};
use std::path::PathBuf;

const RIBBON: &str = r#"
version = 1
[[tabs]]
id = 'tools'
label = 'Test tools'
[[tabs.panels]]
id = 'model'
label = 'Model tools'
[[tabs.panels.items]]
id = 'create'
label = 'Create wall'
command = 'wall'
[[tabs.panels.items]]
id = 'draw'
kind = 'split'
label = 'Drawing choices'
items = [
  {id='line', label='Draw line', command='wall'},
  {id='arc', label='Draw arc', command='arc'},
]
[[tabs.panels.items]]
id = 'reports'
kind = 'pulldown'
label = 'Reports'
items = [{id='report', label='Report command', command='report'}]
[[tabs.panels.items]]
id = 'stack'
kind = 'stack'
items = [
  {id='selected', label='Selected walls', command='report', when='selection:wall'},
  {id='panel', label='HTML window', command='panel'},
]

[[tabs]]
id = 'selected'
label = 'Selection tools'
when = 'selection:wall'
[[tabs.panels]]
id = 'inspect'
label = 'Inspection'
items = [{id='inspect', label='Inspect walls', command='report'}]
"#;

struct Fixture(PathBuf);
impl Fixture {
    fn new(name: &str) -> Self {
        let root = std::env::temp_dir().join(format!("cc-ribbon-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::write(root.join("plugin.toml"), "id='ribbon_test'\nname='Ribbon test'\nversion='1.0.0'\napi=2\n")
            .unwrap();
        std::fs::write(root.join("ribbon.toml"), RIBBON).unwrap();
        std::fs::write(
            root.join("main.lua"),
            r#"
            ccad.command {name='wall', title='Wall', run=function()
                ccad.run('wall_create', {start={0,0}, ['end']={4,0}, height=3})
            end}
            ccad.command {name='arc', title='Arc', run=function()
                ccad.run('wall_create', {start={0,5}, mid={2,7}, ['end']={4,5}, height=3})
            end}
            ccad.command {name='report', title='Report', kind='query', run=function() print('ribbon report') end}
            ccad.command {name='panel', title='HTML', kind='query', run=function() error('must open HTML') end}
        "#,
        )
        .unwrap();
        std::fs::write(
            root.join("ui.toml"),
            "version=1\n[[panels]]\ncommand='panel'\ntitle='Panel'\nentry='index.html'",
        )
        .unwrap();
        std::fs::write(root.join("index.html"), "<!doctype html><p>Ribbon panel</p>").unwrap();
        Self(root)
    }
    fn state(&self) -> AppState {
        let mut state = AppState::new(Document::new(Project::from_template()));
        state.project_open = true;
        state.show_home = false;
        state.prefs.plugin_dev_mode = true;
        state.prefs.plugin_dev_folder = Some(self.0.clone());
        crate::plugins_ui::load(&mut state);
        state
    }
    fn read(&self, source: &str) -> Result<Vec<Tab>, String> {
        std::fs::write(self.0.join("ribbon.toml"), source).unwrap();
        let commands = ["wall", "arc", "report", "panel"].map(|s| (format!("ribbon_test__{s}"), String::new()));
        schema::load(&self.0, "ribbon_test", &commands)
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn harness(state: AppState, width: f32) -> Harness<'static, AppState> {
    let mut themed = false;
    let mut h = Harness::builder().with_size(egui::vec2(width, 500.0)).build_ui_state(
        move |ui, state: &mut AppState| {
            if !themed {
                crate::theme::apply(ui.ctx());
                themed = true;
                return;
            }
            crate::theme::sync(ui.ctx());
            super::super::ribbon(ui, state);
        },
        state,
    );
    h.run();
    h
}

fn click(h: &mut Harness<'static, AppState>, label: &str) {
    h.get_by_role_and_label(Role::Button, label).click();
    h.run();
}

#[test]
fn ribbon_schema_rejects_invalid_versions_commands_paths_and_nesting() {
    let fixture = Fixture::new("invalid");
    assert_eq!(fixture.read(RIBBON).unwrap().len(), 2);
    for source in [
        RIBBON.replace("version = 1", "version = 2"),
        RIBBON.replace("command = 'wall'", "command = 'foreign__wall'"),
        RIBBON.replace("command = 'wall'", "command = 'missing'"),
        RIBBON.replace("id = 'draw'", "id = 'create'"),
        RIBBON.replace("kind = 'split'", "kind = 'unknown'"),
        RIBBON.replace("command = 'wall'", "command = 'wall'\nicon='../outside.svg'"),
        RIBBON.replace("command = 'wall'", "command = 'wall'\nunknown=true"),
        RIBBON.replace("when = 'selection:wall'", "when = 'selection:unknown'"),
        RIBBON.replace("kind = 'pulldown'", "kind = 'stack'"),
        RIBBON.replace("command='arc'", "kind='pulldown', items=[]"),
    ] {
        assert!(fixture.read(&source).is_err(), "{source}");
    }
    assert!(fixture.read(&format!("{}{}", RIBBON, " ".repeat(65536))).is_err());
}

#[test]
fn ribbon_schema_resolves_locales_and_orders_panels() {
    let fixture = Fixture::new("locales");
    std::fs::create_dir_all(fixture.0.join("locales")).unwrap();
    std::fs::write(fixture.0.join("locales/en.toml"), "tools='Localized tools'\n").unwrap();
    let source = RIBBON
        .replace("label = 'Test tools'", "label = '%tools%'")
        .replace("id = 'selected'\nlabel = 'Selection tools'", "id = 'selected'\norder=-1\nlabel = 'Selection tools'");
    let tabs = fixture.read(&source).unwrap();
    assert_eq!(tabs[0].id, "selected");
    assert_eq!(tabs[1].label, "Localized tools");
}

#[test]
fn ribbon_tabs_execute_model_commands_and_keep_undo() {
    let fixture = Fixture::new("execute");
    let state = fixture.state();
    let walls = state.project().walls().count();
    let undo = state.session.doc.undo_depth();
    let mut h = harness(state, 2200.0);
    click(&mut h, "Test tools");
    click(&mut h, "Create wall");
    assert_eq!(h.state().project().walls().count(), walls + 1);
    assert_eq!(h.state().session.doc.undo_depth(), undo + 1);
    h.state_mut().session.execute("undo", serde_json::json!({})).unwrap();
    assert_eq!(h.state().project().walls().count(), walls);
}

#[test]
fn ribbon_menus_dispatch_and_split_remembers_the_last_command() {
    let fixture = Fixture::new("menus");
    let mut h = harness(fixture.state(), 2200.0);
    click(&mut h, "Test tools");
    click(&mut h, "Drawing choices ▾");
    click(&mut h, "Draw arc");
    assert_eq!(h.state().project().walls().count(), 1);
    assert!(h.query_by_role_and_label(Role::Button, "Draw line").is_none());
    click(&mut h, "Draw arc");
    assert_eq!(h.state().project().walls().count(), 2);
    click(&mut h, "Reports");
    click(&mut h, "Report command");
    assert!(h.state().plugins.console.text().contains("ribbon report"));
}

#[test]
fn ribbon_context_conditions_and_reload_remove_stale_tabs() {
    let fixture = Fixture::new("reload");
    let mut h = harness(fixture.state(), 2200.0);
    click(&mut h, "Test tools");
    assert!(h.get_by_role_and_label(Role::Button, "Selected walls").accesskit_node().is_disabled());
    assert!(h.query_by_role_and_label(Role::Button, "Selection tools").is_none());
    click(&mut h, "Create wall");
    let wall = h.state().project().walls().next().unwrap().0.id;
    h.state_mut().selection.insert(wall);
    h.run();
    assert!(!h.get_by_role_and_label(Role::Button, "Selected walls").accesskit_node().is_disabled());
    click(&mut h, "Selection tools");
    h.state_mut().selection.clear();
    h.run();
    assert_eq!(h.state().ribbon_tab, RibbonTab::Manage);
    click(&mut h, "Test tools");
    std::fs::write(fixture.0.join("ribbon.toml"), RIBBON.replace("Test tools", "Renamed tools")).unwrap();
    crate::plugins_ui::load(h.state_mut());
    h.run();
    assert_eq!(h.state().plugins.ribbon.active.as_deref(), Some("ribbon_test/tools"));
    assert!(h.query_by_role_and_label(Role::Button, "Renamed tools").is_some());
    h.state_mut().prefs.plugins_off.insert("ribbon_test".into());
    crate::plugins_ui::load(h.state_mut());
    h.run();
    assert!(h.state().plugins.ribbon.tabs.is_empty());
    assert_eq!(h.state().ribbon_tab, RibbonTab::Manage);
}

#[test]
fn ribbon_invalid_sidecar_keeps_legacy_buttons_and_commands() {
    let fixture = Fixture::new("fallback");
    let path = fixture.0.join("plugin.toml");
    let mut manifest = std::fs::read_to_string(&path).unwrap();
    manifest.push_str("\n[[buttons]]\ncommand='wall'\nlabel='Legacy wall'\n");
    std::fs::write(path, manifest).unwrap();
    std::fs::write(fixture.0.join("ribbon.toml"), "version=99\ntabs=[]").unwrap();
    let state = fixture.state();
    assert!(state.plugins.ribbon.tabs.is_empty());
    assert_eq!(state.plugins.buttons.len(), 1);
    assert!(state.session.describe("ribbon_test__wall").is_some());
    assert!(state.plugins.console.text().contains("ribbon.toml"));
}

#[cfg(all(windows, feature = "html-panels"))]
#[test]
fn ribbon_button_routes_to_html_without_running_its_lua_placeholder() {
    let fixture = Fixture::new("html");
    let mut h = harness(fixture.state(), 2200.0);
    click(&mut h, "Test tools");
    click(&mut h, "HTML window");
    assert!(h.state().dialogs.plugin_form.is_none());
    assert!(!h.state().plugins.console.text().contains("must open HTML"));
    assert!(crate::html_panels::open(h.state_mut(), "ribbon_test__panel"));
}

#[test]
fn ribbon_switches_back_to_native_tabs_and_supports_collapsed_rows() {
    let fixture = Fixture::new("switch");
    let mut h = harness(fixture.state(), 2200.0);
    click(&mut h, "Test tools");
    click(&mut h, &crate::t!("ribbon-manage"));
    assert!(h.state().plugins.ribbon.active.is_none());
    assert!(h.query_by_role_and_label(Role::Button, "Create wall").is_none());
    h.state_mut().ribbon_collapsed = true;
    h.run();
    click(&mut h, "Test tools");
    assert!(h.state().ribbon_peek);
    click(&mut h, "Create wall");
    assert!(!h.state().ribbon_peek);
}

#[test]
fn ribbon_narrow_window_keeps_custom_groups_accessible() {
    let fixture = Fixture::new("narrow");
    let mut state = fixture.state();
    state.ribbon_tab = RibbonTab::Plugins;
    state.plugins.ribbon.active = Some("ribbon_test/tools".into());
    let mut h = harness(state, 600.0);
    // Narrow rows may compact the group to a menu, using the same host rules.
    if h.query_by_role_and_label(Role::Button, "Create wall").is_none() {
        click(&mut h, "Model tools");
    }
    click(&mut h, "Create wall");
    assert_eq!(h.state().project().walls().count(), 1);
}

#[test]
fn ribbon_examples_load_with_locales_and_render() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../examples/plugins");
    let mut state = AppState::new(Document::new(Project::from_template()));
    state.project_open = true;
    state.show_home = false;
    state.prefs.plugin_dev_mode = true;
    state.prefs.plugin_dev_folder = Some(root);
    crate::actions::set_language(&mut state, crate::i18n::Language::ZhCn);
    crate::plugins_ui::load(&mut state);
    assert!(state.plugins.ribbon.tabs.iter().any(|tab| tab.tab.label == "装修工具"));
    assert!(state.plugins.ribbon.tabs.iter().any(|tab| tab.tab.label == "水电工具"));
    let mut h = harness(state, 1600.0);
    click(&mut h, "装修工具");
    assert!(h.query_by_role_and_label(Role::Button, "直墙").is_some());
    if let Some(directory) = std::env::var_os("CC_RIBBON_RENDER_DIR") {
        let directory = PathBuf::from(directory);
        std::fs::create_dir_all(&directory).unwrap();
        h.render().unwrap().save(directory.join("ribbon-tools.png")).unwrap();
        click(&mut h, "绘制墙体 ▾");
        h.render().unwrap().save(directory.join("ribbon-split.png")).unwrap();
        click(&mut h, "弧形墙");
        h.state_mut().dialogs.plugin_form = None;
        h.run();
        click(&mut h, "水电工具");
        h.render().unwrap().save(directory.join("ribbon-services.png")).unwrap();
    }
    crate::actions::set_language(h.state_mut(), crate::i18n::Language::En);
    assert!(h.state().plugins.ribbon.tabs.iter().any(|tab| tab.tab.label == "Design tools"));
    crate::actions::set_language(h.state_mut(), crate::i18n::Language::PtBr);
}
