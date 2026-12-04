//! Optional declarative ribbon extension. The host integration is limited to
//! plugin loading, tab titles and the active row; model commands stay upstream.

mod schema;
#[cfg(test)]
mod tests;

use super::{Glyph, big_button, group, medium_button, plugin_tooltip, stack_columns};
use crate::plugins_ui::RibbonButton;
use crate::state::{AppState, RibbonTab};
use cc_plugins::{ButtonSize, When};
use egui::{Response, Ui};
use schema::{Item, Kind, Size, Tab};
use std::collections::HashMap;

#[derive(Clone, Debug)]
struct LoadedTab {
    plugin: String,
    name: String,
    tab: Tab,
}

#[derive(Debug, Default)]
pub struct Runtime {
    /// Qualified plugin/tab id; the upstream enum remains the native tab selector.
    pub active: Option<String>,
    tabs: Vec<LoadedTab>,
    /// Last invoked command of each split button, keyed by stable UI identity.
    split_commands: HashMap<egui::Id, String>,
}

pub fn reload(state: &mut AppState) {
    let mut tabs = Vec::new();
    for plugin in &state.plugins.listed {
        if plugin.error.is_some() || plugin.commands.is_empty() || state.prefs.plugins_off.contains(&plugin.id) {
            continue;
        }
        match schema::load(&plugin.dir, &plugin.id, &plugin.commands) {
            Ok(declarations) => tabs.extend(declarations.into_iter().map(|mut tab| {
                tab.id = format!("{}/{}", plugin.id, tab.id);
                LoadedTab { plugin: plugin.id.clone(), name: plugin.name.clone(), tab }
            })),
            Err(error) => state.plugins.console.push(
                &plugin.id,
                crate::plugin_console::Kind::Error,
                format!("ribbon.toml: {error}"),
            ),
        }
    }
    tabs.sort_by_key(|loaded| loaded.tab.order);
    state.plugins.ribbon.tabs = tabs;
    // A reload can remove commands or plugins; no old command is invoked by a split button.
    state.plugins.ribbon.split_commands.clear();
    visible_tabs(state);
}

/// Contextual tabs hide when their condition stops holding. Native selections
/// and a removed/disabled plugin cannot leave an orphaned custom row.
pub fn visible_tabs(state: &mut AppState) -> Vec<(String, String)> {
    let tabs: Vec<_> = state
        .plugins
        .ribbon
        .tabs
        .iter()
        .filter(|loaded| crate::plugins_ui::unavailable(state, &loaded.tab.conditions).is_none())
        .map(|loaded| (loaded.tab.id.clone(), loaded.tab.label.clone()))
        .collect();
    if state.plugins.ribbon.active.as_ref().is_some_and(|active| !tabs.iter().any(|(id, _)| id == active)) {
        state.plugins.ribbon.active = None;
        if state.ribbon_tab == RibbonTab::Plugins && state.plugins.buttons.is_empty() {
            state.ribbon_tab = RibbonTab::Manage;
        }
    }
    tabs
}

/// Draw the selected custom tab, returning false for the original Plugins row.
pub fn show(ui: &mut Ui, state: &mut AppState) -> bool {
    let selected = state
        .plugins
        .ribbon
        .tabs
        .iter()
        .find(|loaded| state.plugins.ribbon.active.as_deref() == Some(&loaded.tab.id))
        .cloned();
    let Some(loaded) = selected else { return false };
    ui.push_id(&loaded.tab.id, |ui| {
        for panel in &loaded.tab.panels {
            let scope = egui::Id::new((&loaded.tab.id, &panel.id));
            ui.push_id(&panel.id, |ui| {
                group(ui, panel.label.clone(), |ui| {
                    let why = crate::plugins_ui::unavailable(state, &panel.conditions);
                    for item in &panel.items {
                        draw_item(ui, state, &loaded, item, false, why.as_deref(), scope);
                    }
                });
            });
        }
    });
    true
}

fn unavailable(state: &AppState, conditions: &[When], parent: Option<&str>) -> Option<String> {
    parent
        .map(str::to_owned)
        .or_else(|| crate::plugins_ui::unavailable(state, conditions))
        .or_else(|| crate::jobs::busy(state).then(|| crate::t!("plug-reload-busy")))
}

fn contribution(loaded: &LoadedTab, item: &Item) -> RibbonButton {
    RibbonButton {
        plugin_id: loaded.plugin.clone(),
        plugin: loaded.name.clone(),
        description: item.tooltip.clone(),
        button: cc_plugins::Button {
            command: item.command.clone().unwrap_or_default(),
            label: item.label.clone(),
            panel: String::new(),
            icon: item.icon_path.clone(),
            size: if item.size == Size::Small { ButtonSize::Small } else { ButtonSize::Large },
            when: item.conditions.clone(),
        },
    }
}

fn button(
    ui: &mut Ui,
    state: &AppState,
    loaded: &LoadedTab,
    item: &Item,
    small: bool,
    dropdown: bool,
    why: Option<String>,
) -> Response {
    let enabled = why.is_none() && ui.is_enabled();
    let glyph = Glyph::File(item.icon_path.as_deref());
    let response = if small {
        let text =
            ui.painter().layout_no_wrap(item.label.clone(), egui::FontId::proportional(12.0), super::PALETTE.text);
        let extra = if dropdown { 14.0 } else { 0.0 };
        let r = medium_button(ui, glyph, &item.label, text.size().x + 32.0 + extra, enabled, false);
        if dropdown {
            let rect =
                egui::Rect::from_center_size(r.rect.right_center() - egui::vec2(8.0, 0.0), egui::vec2(12.0, 12.0));
            let ink = if enabled { super::PALETTE.text } else { super::PALETTE.text_faint };
            super::icons::paint(ui.painter(), rect, super::Icon::ChevronDown, ink);
        }
        r
    } else {
        big_button(ui, glyph, &item.label, false, enabled, dropdown)
    };
    plugin_tooltip(response, state, &contribution(loaded, item), why)
}

fn activate(state: &mut AppState, item: &Item) {
    if let Some(command) = &item.command {
        state.ribbon_peek = false;
        crate::plugin_form::open(state, command);
    }
}

fn draw_item(
    ui: &mut Ui,
    state: &mut AppState,
    loaded: &LoadedTab,
    item: &Item,
    stacked: bool,
    parent: Option<&str>,
    scope: egui::Id,
) {
    let why = unavailable(state, &item.conditions, parent);
    let small = stacked || item.size == Size::Small;
    ui.push_id(&item.id, |ui| match item.kind {
        Kind::Button => {
            if button(ui, state, loaded, item, small, false, why).clicked() {
                activate(state, item);
            }
        }
        Kind::Separator => {
            ui.separator();
        }
        Kind::Stack => {
            stack_columns(ui, &item.items, |ui, child| {
                draw_item(ui, state, loaded, child, true, why.as_deref(), scope)
            });
        }
        Kind::Pulldown => {
            let r = button(ui, state, loaded, item, small, true, why.clone());
            egui::Popup::menu(&r).show(|ui| {
                menu(ui, state, loaded, item, why.as_deref());
            });
        }
        Kind::Split => {
            let id = scope.with(&item.id);
            let previous = state.plugins.ribbon.split_commands.get(&id);
            let current = item
                .items
                .iter()
                .find(|child| child.kind == Kind::Button && child.command.as_ref() == previous)
                .or_else(|| item.items.iter().find(|child| child.kind == Kind::Button));
            if let Some(current) = current {
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 0.0;
                    let main_why = unavailable(state, &current.conditions, why.as_deref());
                    if button(ui, state, loaded, current, small, false, main_why).clicked() {
                        activate(state, current);
                    }
                    let height = if small { super::STACK_BUTTON.y } else { super::BUTTON_HEIGHT };
                    let r = ui
                        .add_enabled_ui(why.is_none(), |ui| {
                            ui.add_sized(egui::vec2(18.0, height), egui::Button::new(""))
                        })
                        .inner;
                    let rect = egui::Rect::from_center_size(r.rect.center(), egui::vec2(12.0, 12.0));
                    let ink = if why.is_none() { super::PALETTE.text } else { super::PALETTE.text_faint };
                    super::icons::paint(ui.painter(), rect, super::Icon::ChevronDown, ink);
                    let label = format!("{} ▾", item.label);
                    r.widget_info(|| egui::WidgetInfo::labeled(egui::WidgetType::Button, why.is_none(), &label));
                    let r = plugin_tooltip(r, state, &contribution(loaded, item), why.clone());
                    egui::Popup::menu(&r).show(|ui| {
                        if let Some(command) = menu(ui, state, loaded, item, why.as_deref()) {
                            state.plugins.ribbon.split_commands.insert(id, command);
                        }
                    });
                });
            }
        }
    });
}

fn menu(ui: &mut Ui, state: &mut AppState, loaded: &LoadedTab, item: &Item, parent: Option<&str>) -> Option<String> {
    let mut clicked = None;
    for child in &item.items {
        ui.push_id(&child.id, |ui| {
            if child.kind == Kind::Separator {
                ui.separator();
            } else {
                let why = unavailable(state, &child.conditions, parent);
                if button(ui, state, loaded, child, true, false, why).clicked() {
                    clicked = child.command.clone();
                    ui.close();
                    activate(state, child);
                }
            }
        });
    }
    clicked
}
