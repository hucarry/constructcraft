//! The non-modal service points panel. Its controls edit only the panel's in-memory preview.

use crate::i18n::tr;
use crate::icons::{self, Icon};
use crate::settings;
use crate::t;
use crate::theme::PALETTE;
use egui::{
    Align, Button, Context, DragValue, FontId, Frame, Grid, Id, Layout, Pos2, Rect, RichText, ScrollArea, Sense,
    Stroke, StrokeKind, Ui, WidgetInfo, WidgetType, pos2, vec2,
};

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub enum Tab {
    Power,
    LowVoltage,
    #[default]
    Water,
}

impl Tab {
    fn groups(self) -> [GroupLabels; 2] {
        match self {
            Self::Power => [
                GroupLabels("service-points-outlets", ["device-outlet", "device-dedicated-outlet"]),
                GroupLabels("comp-kind-lighting", ["device-switch", "device-ceiling-light"]),
            ],
            Self::LowVoltage => [
                GroupLabels("system-data", ["device-data-outlet", "service-points-voice-outlet"]),
                GroupLabels("service-points-television", ["service-points-tv-outlet", "device-data-outlet"]),
            ],
            Self::Water => [
                GroupLabels("system-cold-water", ["service-points-cold-valve", "service-points-faucet"]),
                GroupLabels("system-hot-water", ["service-points-hot-valve", "service-points-faucet"]),
            ],
        }
    }
}

struct GroupLabels(&'static str, [&'static str; 2]);

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub enum Route {
    #[default]
    Floor,
    Ceiling,
    Wall,
}

impl Route {
    fn label(self) -> String {
        match self {
            Self::Floor => t!("service-points-route-floor"),
            Self::Ceiling => t!("service-points-route-ceiling"),
            Self::Wall => t!("service-points-route-wall"),
        }
    }
}

#[derive(Clone, Copy)]
struct Visibility {
    group: bool,
    rows: [bool; 2],
}

impl Default for Visibility {
    fn default() -> Self {
        Self { group: true, rows: [true; 2] }
    }
}

#[derive(Default)]
pub struct Panel {
    pub open: bool,
    tab: Tab,
    routes: [Route; 3],
    visibility: [[Visibility; 2]; 3],
    detail: Option<Detail>,
    fields: PreviewFields,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Detail {
    Adjust,
    Connect,
    Path,
    Spec,
    Materials,
}

impl Detail {
    const ALL: [Self; 5] = [Self::Adjust, Self::Connect, Self::Path, Self::Spec, Self::Materials];

    fn button(self) -> (Icon, String) {
        match self {
            Self::Adjust => (Icon::Move, t!("service-points-adjust")),
            Self::Connect => (Icon::Connect, t!("service-points-connect")),
            Self::Path => (Icon::DrawLine, t!("service-points-path")),
            Self::Spec => (Icon::PipeCatalog, t!("service-points-spec")),
            Self::Materials => (Icon::Schedule, t!("service-points-materials")),
        }
    }
}

struct PreviewFields {
    x: f64,
    y: f64,
    height: f64,
    start: usize,
    end: usize,
    offset: f64,
    diameter: f64,
    material: usize,
}

impl Default for PreviewFields {
    fn default() -> Self {
        Self { x: 0.0, y: 0.0, height: 450.0, start: 0, end: 1, offset: 0.0, diameter: 20.0, material: 0 }
    }
}

pub fn show(ctx: &Context, panel: &mut Panel) {
    if !panel.open {
        return;
    }
    let body_height = (ctx.content_rect().height() - 245.0).clamp(180.0, 480.0);
    let mut open = panel.open;
    let main_window = egui::Window::new(t!("service-points-title"))
        .id(Id::new("service-points"))
        .open(&mut open)
        .default_width(370.0)
        .default_pos(ctx.content_rect().right_top() + vec2(-412.0, 138.0))
        .collapsible(false)
        .resizable(false)
        .show(ctx, |ui| {
            ui.set_width(370.0);
            tabs(ui, &mut panel.tab);
            let index = panel.tab as usize;
            route(ui, &mut panel.routes[index]);
            ScrollArea::vertical().id_salt(index).max_height(body_height).min_scrolled_height(body_height).show(
                ui,
                |ui| {
                    ui.set_min_height(body_height);
                    for (i, (labels, values)) in
                        panel.tab.groups().into_iter().zip(&mut panel.visibility[index]).enumerate()
                    {
                        ui.push_id(i, |ui| point_group(ui, labels, values, i));
                        ui.add_space(8.0);
                    }
                },
            );
            ui.separator();
            footer(ui, &mut panel.detail);
        });
    panel.open = open;
    if !open {
        panel.detail = None;
    }
    if let (Some(detail), Some(main_window)) = (panel.detail, main_window) {
        show_detail(ctx, panel, detail, main_window.response.rect);
    }
}

fn tabs(ui: &mut Ui, active: &mut Tab) {
    let labels = [
        (Tab::Power, t!("service-points-power")),
        (Tab::LowVoltage, t!("service-points-low-voltage")),
        (Tab::Water, t!("service-points-water")),
    ];
    ui.columns(labels.len(), |columns| {
        for (ui, (tab, label)) in columns.iter_mut().zip(labels) {
            let selected = *active == tab;
            let ink = if selected { PALETTE.accent_text } else { PALETTE.text_muted };
            let button = ui.add_sized(
                [ui.available_width(), 34.0],
                Button::selectable(selected, RichText::new(&label).color(ink)),
            );
            if selected {
                ui.painter().hline(button.rect.x_range(), button.rect.bottom() - 1.0, Stroke::new(2.0, PALETTE.accent));
            }
            if button.clicked() {
                *active = tab;
            }
        }
    });
    ui.add_space(6.0);
}

fn route(ui: &mut Ui, route: &mut Route) {
    Frame::new().fill(PALETTE.canvas).stroke(Stroke::new(1.0, PALETTE.border)).corner_radius(5).inner_margin(8).show(
        ui,
        |ui| {
            ui.set_width(ui.available_width());
            ui.horizontal(|ui| {
                let label = ui.label(RichText::new(t!("service-points-routing")).strong());
                egui::ComboBox::from_id_salt("routing")
                    .width(ui.available_width().max(100.0))
                    .selected_text(route.label())
                    .show_ui(ui, |ui| {
                        for option in [Route::Floor, Route::Ceiling, Route::Wall] {
                            ui.selectable_value(route, option, option.label());
                        }
                    })
                    .response
                    .labelled_by(label.id);
            });
        },
    );
}

fn point_group(ui: &mut Ui, labels: GroupLabels, values: &mut Visibility, group_index: usize) {
    let title = tr(labels.0);
    let color = if group_index == 0 { PALETTE.success } else { PALETTE.danger };
    Frame::new().fill(PALETTE.canvas).stroke(Stroke::new(1.0, PALETTE.border)).corner_radius(5).inner_margin(9).show(
        ui,
        |ui| {
            ui.set_width(ui.available_width());
            ui.horizontal(|ui| {
                let (rect, _) = ui.allocate_exact_size(vec2(5.0, 18.0), Sense::hover());
                ui.painter().rect_filled(rect, 1.0, color);
                ui.label(RichText::new(&title).strong().size(15.0));
                let gear = settings::icon_button(ui, Icon::Settings, &t!("group-settings"), true, false);
                egui::Popup::menu(&gear).show(|ui| {
                    if ui.button(t!("qat-reset")).clicked() {
                        *values = Visibility::default();
                        ui.close();
                    }
                });
                ui.with_layout(Layout::right_to_left(Align::Center), |ui| {
                    settings::switch(ui, &mut values.group, &title);
                });
            });
            ui.add_space(5.0);

            let main_width = 85.0;
            let related_width = (ui.available_width() - main_width - 94.0).max(100.0);
            settings::card(ui, |ui| {
                settings::card_header(
                    ui,
                    &[
                        (0.0, t!("service-points-main")),
                        (main_width + settings::CELL_GAP, t!("service-points-related")),
                        (main_width + related_width + settings::CELL_GAP * 2.0, t!("callout-shows")),
                    ],
                );
                for (index, (name, visible)) in labels.1.into_iter().zip(&mut values.rows).enumerate() {
                    let name = tr(name);
                    settings::card_row(ui, index, 42.0, false, index == 1, |ui| {
                        settings::cell(ui, main_width, |ui| {
                            if index == 0 {
                                ui.add(egui::Label::new(RichText::new(&title).color(PALETTE.accent_text)).truncate());
                            }
                        });
                        settings::cell(ui, related_width, |ui| {
                            ui.add(egui::Label::new(&name).truncate());
                        });
                        ui.add_enabled_ui(values.group, |ui| settings::switch(ui, visible, &name));
                    });
                }
            });
        },
    );
}

fn footer(ui: &mut Ui, active: &mut Option<Detail>) {
    ui.columns(Detail::ALL.len(), |columns| {
        for (ui, detail) in columns.iter_mut().zip(Detail::ALL) {
            let (icon, title) = detail.button();
            let (rect, response) = ui.allocate_exact_size(vec2(ui.available_width(), 57.0), Sense::click());
            let painter = ui.painter_at(rect);
            let selected = *active == Some(detail);
            if selected || response.hovered() {
                let fill = if selected { PALETTE.accent_soft } else { PALETTE.hover };
                painter.rect_filled(rect, 5.0, fill);
            }
            if response.has_focus() {
                painter.rect_stroke(rect, 5.0, Stroke::new(1.0, PALETTE.accent), StrokeKind::Inside);
            }
            let ink = if selected { PALETTE.accent_text } else { PALETTE.text };
            let glyph = Rect::from_center_size(rect.center_top() + vec2(0.0, 16.0), vec2(22.0, 22.0));
            icons::paint(&painter, glyph, icon, ink);
            let label = painter.layout(title.clone(), FontId::proportional(11.0), ink, rect.width() - 4.0);
            painter.galley(pos2(rect.center().x - label.size().x / 2.0, rect.top() + 30.0), label, ink);
            response.widget_info(|| WidgetInfo::labeled(WidgetType::Button, true, &title));
            if response.on_hover_text(title).clicked() {
                *active = Some(detail);
            }
        }
    });
}

fn show_detail(ctx: &Context, panel: &mut Panel, detail: Detail, main_rect: Rect) {
    const WIDTH: f32 = 330.0;
    let start = detail_position(ctx.content_rect(), main_rect, WIDTH + 24.0);
    let (_, title) = detail.button();
    let mut open = true;
    egui::Window::new(title)
        .id(Id::new("service-points-detail"))
        .open(&mut open)
        .default_pos(start)
        .default_width(WIDTH)
        .collapsible(false)
        .resizable(false)
        .show(ctx, |ui| {
            ui.set_width(WIDTH);
            ui.push_id(detail as u8, |ui| detail_body(ui, panel, detail));
            ui.separator();
            ui.horizontal(|ui| {
                ui.weak(t!("service-points-preview"));
                ui.with_layout(Layout::right_to_left(Align::Center), |ui| {
                    if settings::button(ui, true, &t!("action-close")).clicked() {
                        ui.close();
                    }
                });
            });
        });
    if !open {
        panel.detail = None;
    }
}

fn detail_position(screen: Rect, main: Rect, width: f32) -> Pos2 {
    let gap = 12.0;
    let to_left = main.left() - width - gap;
    let to_right = main.right() + gap;
    let x = if to_left >= screen.left() {
        to_left
    } else if to_right + width <= screen.right() {
        to_right
    } else {
        screen.left() + gap
    };
    pos2(x, main.top())
}

fn detail_body(ui: &mut Ui, panel: &mut Panel, detail: Detail) {
    let fields = &mut panel.fields;
    match detail {
        Detail::Adjust => {
            number(ui, &t!("comp-field-x"), &mut fields.x, -100_000.0..=100_000.0);
            number(ui, &t!("comp-field-y"), &mut fields.y, -100_000.0..=100_000.0);
            number(ui, &t!("prop-height"), &mut fields.height, 0.0..=100_000.0);
        }
        Detail::Connect => {
            let groups = panel.tab.groups().map(|group| tr(group.0));
            choice(ui, &t!("prop-start"), &mut fields.start, &groups);
            choice(ui, &t!("prop-end"), &mut fields.end, &groups);
        }
        Detail::Path => {
            route(ui, &mut panel.routes[panel.tab as usize]);
            number(ui, &t!("opt-offset"), &mut fields.offset, -100_000.0..=100_000.0);
        }
        Detail::Spec => {
            let materials = ["PVC", "PPR", "PE-X"];
            choice(ui, &t!("prop-material"), &mut fields.material, &materials);
            number(ui, &t!("prop-diameter"), &mut fields.diameter, 1.0..=1000.0);
        }
        Detail::Materials => materials_table(ui, panel.tab),
    }
}

fn number(ui: &mut Ui, label: &str, value: &mut f64, range: std::ops::RangeInclusive<f64>) {
    settings::field(ui, label, None, |ui| {
        settings::drag_wide(
            ui,
            DragValue::new(value).range(range).speed(1.0).suffix(format!(" {}", t!("cad-unit-millimeters"))),
        );
    });
}

fn choice(ui: &mut Ui, label: &str, value: &mut usize, options: &[impl AsRef<str>]) {
    settings::field(ui, label, None, |ui| {
        settings::combo(ui, label, ui.available_width(), value, 0..options.len(), |index| {
            options.get(index).map(|option| option.as_ref().to_owned()).unwrap_or_default()
        });
    });
}

fn materials_table(ui: &mut Ui, tab: Tab) {
    let line = if tab == Tab::Water { t!("category-pipe") } else { t!("category-conduit") };
    let groups = tab.groups();
    let rows = [
        (tr(groups[0].1[0]), 2, "—".to_string()),
        (tr(groups[1].1[0]), 1, "—".to_string()),
        (line, 12, t!("cad-unit-meters")),
    ];
    Grid::new("service-points-materials-table").striped(true).num_columns(3).min_row_height(28.0).show(ui, |ui| {
        for title in [t!("col-name"), t!("col-quantity"), t!("units-unit")] {
            ui.strong(title);
        }
        ui.end_row();
        for (name, quantity, unit) in rows {
            ui.label(name);
            ui.label(quantity.to_string());
            ui.label(unit);
            ui.end_row();
        }
    });
}
