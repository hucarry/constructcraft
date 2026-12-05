use super::*;
use egui_kittest::Harness;

fn harness() -> Harness<'static, AppState> {
    let project = crate::home::sample_project("casa_simples").unwrap();
    let mut state = AppState::new(cc_core::Document::new(project));
    state.project_open = true;
    state.show_home = false;
    state.active_view = state.project().views.values().find(|v| v.is_plan()).map(|v| v.id);
    state.radial_menu.slots = Some(DEFAULTS.map(Slot::Tool));
    let mut h = Harness::builder().with_size(egui::vec2(600.0, 500.0)).build_ui_state(
        |ui, state| {
            crate::app::shortcuts(ui.ctx(), state);
            let view = state.active_view.unwrap();
            note_canvas(ui, state, view, state.project().view(view).unwrap().category());
        },
        state,
    );
    crate::theme::apply(&h.ctx);
    h.run();
    h
}

#[test]
fn marking_gesture_dispatches_wall_and_cancels_in_center() {
    let mut h = harness();
    let center = egui::pos2(250.0, 220.0);
    h.event(egui::Event::PointerMoved(center));
    h.key_down(Key::F4);
    h.run();
    assert!(h.state().radial_menu.is_open());
    h.event(egui::Event::PointerMoved(center + egui::vec2(0.0, -72.0)));
    h.key_up(Key::F4);
    h.run();
    assert!(!h.state().radial_menu.is_open());
    assert!(matches!(h.state().tool, crate::tools::Tool::Wall { .. }));

    h.event(egui::Event::PointerMoved(center));
    h.key_down(Key::F4);
    h.run();
    h.event(egui::Event::PointerMoved(center + egui::vec2(0.0, 75.0)));
    h.run();
    h.event(egui::Event::PointerMoved(center));
    h.key_up(Key::F4);
    h.run();
    assert!(!h.state().radial_menu.is_open());
    assert!(matches!(h.state().tool, crate::tools::Tool::Wall { .. }));
}

#[test]
fn side_button_taps_latch_and_escape_dismisses() {
    let mut h = harness();
    let pos = egui::pos2(25.0, 26.0);
    h.event(egui::Event::PointerMoved(pos));
    for pressed in [true, false] {
        h.event(egui::Event::PointerButton { pos, button: PointerButton::Extra2, pressed, modifiers: Modifiers::NONE });
        h.run();
    }
    assert!(h.state().radial_menu.is_open());
    h.key_press(Key::Escape);
    h.run();
    assert!(!h.state().radial_menu.is_open());
    assert_eq!(h.state().tool, crate::tools::Tool::Select);
}

#[test]
fn slots_accept_native_and_plugin_bindings() {
    let path = std::env::temp_dir().join(format!("ccad-wheel-{}.json", std::process::id()));
    let mut ids = DEFAULTS.map(UiCommand::id);
    ids[1] = "service_points_html__open".into();
    std::fs::write(&path, serde_json::to_vec(&ids).unwrap()).unwrap();
    let slots = read_slots(&path).unwrap();
    assert!(matches!(slots[0], Slot::Tool(UiCommand::Place(Category::Wall))));
    assert!(matches!(&slots[1], Slot::Button(name) if name == &ids[1]));
    std::fs::write(&path, serde_json::to_vec(&ids[..DIRECTIONS]).unwrap()).unwrap();
    let legacy = read_slots(&path).unwrap();
    assert!(matches!(&legacy[1], Slot::Button(name) if name == &ids[1]));
    assert!(matches!(&legacy[DIRECTIONS], Slot::Tool(UiCommand::CopyElements)));
    assert!(matches!(&legacy[DIRECTIONS * 2], Slot::Tool(UiCommand::ZoomFit)));
    std::fs::write(&path, "[]").unwrap();
    assert!(read_slots(&path).is_err());
    std::fs::remove_file(&path).unwrap();
}

#[test]
fn point_and_click_opens_the_configured_plugin_form() {
    let mut h = harness();
    let state = h.state_mut();
    state.prefs.plugin_dev_folder = Some(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/plugins"));
    state.prefs.plugin_dev_mode = true;
    crate::plugins_ui::load(state);
    let mut slots = DEFAULTS.map(Slot::Tool);
    slots[2 * DIRECTIONS] = Slot::Button("quick_rooms__rectangle_room".into());
    state.radial_menu.slots = Some(slots);

    let center = egui::pos2(250.0, 220.0);
    h.event(egui::Event::PointerMoved(center));
    h.key_press(Key::F4);
    h.run();
    assert!(h.state().radial_menu.is_open());
    let pos = center + egui::vec2(0.0, -166.0);
    h.event(egui::Event::PointerMoved(pos));
    h.run();
    for pressed in [true, false] {
        h.event(egui::Event::PointerButton {
            pos,
            button: PointerButton::Primary,
            pressed,
            modifiers: Modifiers::NONE,
        });
        h.run();
    }
    assert!(!h.state().radial_menu.is_open());
    assert!(h.state().dialogs.plugin_form.is_some());
}

#[test]
fn all_three_rings_select_distinct_commands_in_the_same_direction() {
    for radius in [58.0, MAX_RADIUS] {
        for ring in 0..RINGS {
            let distance = radius * (RADII[ring] + RADII[ring + 1]) * 0.5;
            for direction in 0..DIRECTIONS {
                let offset = Vec2::angled(direction as f32 * FRAC_PI_4 - FRAC_PI_2) * distance;
                assert_eq!(sector(offset, radius), Some(ring * DIRECTIONS + direction));
            }
        }
        assert_eq!(sector(Vec2::ZERO, radius), None);
        assert_eq!(sector(Vec2::new(0.0, -radius), radius), Some(2 * DIRECTIONS));
        assert_eq!(sector(Vec2::new(0.0, -radius - 1.0), radius), None);
    }
    // Exercise the middle band through the editor's normal held-key dispatch.
    let mut h = harness();
    let mut slots = DEFAULTS.map(Slot::Tool);
    slots[DIRECTIONS] = Slot::Tool(UiCommand::Place(Category::Wall));
    h.state_mut().radial_menu.slots = Some(slots);
    let center = egui::pos2(250.0, 220.0);
    h.event(egui::Event::PointerMoved(center));
    h.key_down(Key::F4);
    h.run();
    h.event(egui::Event::PointerMoved(center + egui::vec2(0.0, -115.0)));
    h.key_up(Key::F4);
    h.run();
    assert!(matches!(h.state().tool, crate::tools::Tool::Wall { .. }));
}

fn open_settings(h: &mut Harness<'static, AppState>) {
    use egui_kittest::kittest::Queryable;
    h.event(egui::Event::PointerMoved(egui::pos2(250.0, 220.0)));
    h.key_press(Key::F4);
    h.run();
    h.get_by_role_and_label(egui::accesskit::Role::Button, &t!("radial-settings")).click();
    h.run();
    assert!(h.state().radial_menu.editor.is_some());
}

#[test]
fn settings_save_cancel_and_reset() {
    use egui_kittest::kittest::{NodeT, Queryable};
    let mut h = harness();
    let path = std::env::temp_dir().join(format!("ccad-wheel-settings-{}.json", std::process::id()));
    let mut before = DEFAULTS.map(Slot::Tool);
    before[DIRECTIONS] = Slot::Button("missing__action".into());
    h.state_mut().radial_menu.slots = Some(before.clone());
    open_settings(&mut h);
    h.get_by_label(&t!("units-reset")).click();
    h.run();
    h.query_all_by_role_and_label(egui::accesskit::Role::Button, &t!("action-cancel"))
        .find(|n| n.accesskit_node().toggled().is_none())
        .unwrap()
        .click();
    h.run();
    assert_eq!(h.state().radial_menu.slots.as_ref(), Some(&before));
    open_settings(&mut h);
    editor::set_test_path(h.state_mut().radial_menu.editor.as_mut().unwrap(), path.clone());
    h.get_by_label(&t!("radial-middle")).click();
    h.run();
    let name = UiCommand::Place(Category::Wall).label(h.state());
    h.get_by_role(egui::accesskit::Role::TextInput).focus();
    h.get_by_role(egui::accesskit::Role::TextInput).type_text("Place(Wall)");
    h.run();
    h.get_by_label(&name).click();
    h.run();
    h.get_by_label(&t!("action-save")).click();
    h.run();
    assert!(h.state().radial_menu.editor.is_none());
    let saved = read_slots(&path).unwrap();
    assert_eq!(saved[DIRECTIONS], Slot::Tool(UiCommand::Place(Category::Wall)));
    assert_eq!(h.state().radial_menu.slots.as_ref(), Some(&saved));
    std::fs::remove_file(path).unwrap();
}

pub(crate) fn settings_layout() {
    let mut h = harness();
    open_settings(&mut h);
    h.run();
}
