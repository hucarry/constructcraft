//! A draft of the user's wheel. Only Save updates the file and the active bindings.
use super::{COUNT, DEFAULTS, DIRECTIONS, Slot};
use crate::commands::UiCommand;
use crate::dialog::Dialog;
use crate::state::AppState;
use crate::{settings, t};
use egui::{Button, Context, ScrollArea, Ui};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

const ARROWS: [&str; DIRECTIONS] = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"];

#[derive(Debug)]
pub(super) struct Editor {
    slots: [Slot; COUNT],
    ring: usize,
    direction: usize,
    search: String,
    choices: Vec<(Slot, String, String)>,
    error: Option<String>,
    path: Option<PathBuf>,
}

impl Editor {
    pub(super) fn new(slots: &[Slot; COUNT], state: &AppState) -> Self {
        let tools = UiCommand::all().into_iter().map(|tool| (Slot::Tool(tool), tool.label(state), tool.id()));
        let plugins = state.plugins.buttons.iter().map(|entry| {
            let id = entry.button.command.clone();
            (Slot::Button(id.clone()), format!("{} · {}", entry.plugin, entry.button.label), id)
        });
        let mut choices: Vec<_> = tools.chain(plugins).collect();
        choices.sort_by(|a, b| a.1.cmp(&b.1).then_with(|| a.2.cmp(&b.2)));
        Self {
            slots: slots.clone(),
            ring: 0,
            direction: 0,
            choices,
            search: String::new(),
            error: None,
            path: crate::recovery::data_dir().map(|dir| dir.join("radial-menu.json")),
        }
    }

    pub(super) fn show(&mut self, ctx: &Context, state: &mut AppState) -> bool {
        let width = (ctx.content_rect().width() - 56.0).clamp(280.0, 600.0);
        let result = Dialog::new("radial-settings", t!("radial-settings")).width(width).show(
            ctx,
            |ui| {
                self.body(ui, state);
                if let Some(error) = &self.error {
                    ui.colored_label(crate::theme::PALETTE.danger, error);
                }
            },
            |footer| {
                footer.primary(t!("action-save"));
                footer.secondary(t!("action-cancel"));
                footer.extra(t!("units-reset"));
            },
        );
        match result.clicked {
            Some(0) => {
                let saved = self
                    .path
                    .as_deref()
                    .ok_or(io::ErrorKind::NotFound.into())
                    .and_then(|path| write_slots(path, &self.slots));
                match saved {
                    Ok(()) => {
                        state.radial_menu.slots = Some(self.slots.clone());
                        return false;
                    }
                    Err(error) => {
                        self.error = Some(t!("msg-save-failed", "error" => format!("radial-menu.json ({error})")))
                    }
                }
            }
            Some(1) => return false,
            Some(1000) => self.slots = DEFAULTS.map(Slot::Tool),
            _ => {}
        }
        !result.dismissed
    }

    fn body(&mut self, ui: &mut Ui, state: &AppState) {
        ui.horizontal_wrapped(|ui| {
            for (ring, name) in [t!("radial-inner"), t!("radial-middle"), t!("radial-outer")].into_iter().enumerate() {
                ui.selectable_value(&mut self.ring, ring, name);
            }
        });
        ui.separator();
        settings::columns(ui, 16.0, |ui, column| {
            if column == 0 {
                settings::field(ui, &t!("prop-direction"), None, |ui| {
                    for (direction, arrow) in ARROWS.iter().enumerate() {
                        let slot = &self.slots[self.ring * DIRECTIONS + direction];
                        let name = slot.info(state).0;
                        let label = format!("{arrow}  {name}");
                        let button = Button::selectable(self.direction == direction, &label).truncate();
                        if ui.add_sized([ui.available_width(), 25.0], button).on_hover_text(label).clicked() {
                            self.direction = direction;
                        }
                    }
                });
            } else {
                settings::field(ui, &t!("plug-commands"), None, |ui| {
                    ui.add(settings::text_edit(&mut self.search, f32::INFINITY).hint_text(t!("pref-shortcuts-search")));
                    let query = self.search.trim().to_lowercase();
                    let slot = &mut self.slots[self.ring * DIRECTIONS + self.direction];
                    ScrollArea::vertical()
                        .id_salt("radial-commands")
                        .max_height(205.0)
                        .auto_shrink([false, false])
                        .show(ui, |ui| {
                            let mut matches = false;
                            for (choice, name, id) in &self.choices {
                                if !query.is_empty()
                                    && !name.to_lowercase().contains(&query)
                                    && !id.to_lowercase().contains(&query)
                                {
                                    continue;
                                }
                                matches = true;
                                let r = ui
                                    .push_id(id, |ui| {
                                        ui.add_sized(
                                            [ui.available_width(), 22.0],
                                            Button::selectable(slot == choice, name).truncate(),
                                        )
                                    })
                                    .inner;
                                if r.on_hover_text(id).clicked() {
                                    *slot = choice.clone();
                                }
                            }
                            if !matches {
                                ui.label(t!("pref-shortcuts-none"));
                            }
                        });
                });
            }
        });
    }
}

fn write_slots(path: &Path, slots: &[Slot; COUNT]) -> io::Result<()> {
    let ids = slots.each_ref().map(|slot| match slot {
        Slot::Tool(tool) => tool.id(),
        Slot::Button(name) => name.clone(),
    });
    let bytes = serde_json::to_vec(&ids)?;
    if bytes.len() > super::MAX_CONFIG_BYTES {
        return Err(io::ErrorKind::InvalidData.into());
    }
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let temporary = path.with_extension(format!("{}.tmp", std::process::id()));
    let mut file = std::fs::File::create(&temporary)?;
    let result = file.write_all(&bytes).and_then(|()| file.sync_all());
    drop(file);
    let result = result.and_then(|()| std::fs::rename(&temporary, path));
    if result.is_err() {
        let _ = std::fs::remove_file(&temporary);
    }
    result
}

#[cfg(test)]
pub(super) fn set_test_path(editor: &mut Editor, path: PathBuf) {
    editor.path = Some(path);
}
