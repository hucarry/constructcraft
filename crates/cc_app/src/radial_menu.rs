//! A pointer-anchored shortcut to the same tools used by the ribbon.

use crate::commands::{self, UiCommand};
use crate::state::{AppState, RibbonTab};
use crate::{icons, t, theme};
use cc_core::{Category, ViewId};
use egui::{
    Align2, Area, Color32, Context, Event, FontId, Frame, Id, Key, Modal, Modifiers, Order, Pos2, Rect, Sense, Stroke,
    UiKind, Vec2, WidgetInfo, WidgetType, pos2, vec2,
};
use std::f32::consts::{FRAC_PI_2, TAU};

const TOOLS: [UiCommand; 6] = [
    UiCommand::Place(Category::Wall),
    UiCommand::Place(Category::Door),
    UiCommand::Place(Category::Window),
    UiCommand::Place(Category::Floor),
    UiCommand::Measure,
    UiCommand::Select,
];

#[derive(Default)]
pub struct RadialMenu {
    pub view: Option<(ViewId, Rect)>,
    pub anchor: Option<Pos2>,
}

fn id() -> Id {
    Id::new("radial-tool-menu")
}

pub fn keys(ctx: &Context, state: &mut AppState) -> bool {
    let view = state.radial_menu.view.filter(|(id, _)| Some(*id) == state.active_view);
    if view.is_none()
        || state.show_home
        || !state.project_open
        || state.ribbon_tab == RibbonTab::File
        || state.sketch.is_some()
        || state.component_env.is_some()
        || crate::jobs::busy(state)
        || state.palette.is_some()
        || ctx.memory(|memory| memory.top_modal_layer().is_some_and(|layer| layer.id != id()))
        || egui::Popup::is_any_open(ctx)
        || !ctx.input(|input| input.focused)
    {
        state.radial_menu.anchor = None;
        return false;
    }

    let toggle = ctx.input_mut(|input| {
        let mut pressed = false;
        input.events.retain(|event| {
            if let Event::Key { key: Key::F4, modifiers: Modifiers::NONE, pressed: true, repeat, .. } = event {
                pressed |= !repeat;
                false
            } else {
                true
            }
        });
        pressed
    });
    if state.radial_menu.anchor.is_some() {
        if ctx.input_mut(|input| input.consume_key(Modifiers::NONE, Key::Escape)) || toggle {
            state.radial_menu.anchor = None;
        }
        return true;
    }
    if toggle
        && !ctx.egui_wants_keyboard_input()
        && let Some((_, rect)) = view
        && let Some(pointer) = ctx.pointer_hover_pos().filter(|&point| rect.contains(point))
    {
        state.key_buffer.clear();
        state.radial_menu.anchor = Some(pointer);
        return true;
    }
    false
}

pub fn show(ctx: &Context, state: &mut AppState) {
    let (Some(anchor), Some((view, bounds))) = (state.radial_menu.anchor, state.radial_menu.view) else { return };
    let margin = (bounds.width().min(bounds.height()) * 0.5 - 4.0).min(122.0);
    if margin < 70.0 || Some(view) != state.active_view {
        state.radial_menu.anchor = None;
        return;
    }
    let bounds = bounds.shrink(margin);
    let center = pos2(anchor.x.clamp(bounds.left(), bounds.right()), anchor.y.clamp(bounds.top(), bounds.bottom()));
    let scale = margin / 122.0;
    let half = vec2(margin, margin);
    let in_3d = crate::modify3d::active_3d(state);
    let area = Area::new(id())
        .kind(UiKind::Modal)
        .order(Order::Foreground)
        .sense(Sense::hover())
        .fixed_pos(center - half)
        .default_size(half * 2.0)
        .constrain(false)
        .fade_in(false);
    let modal =
        Modal::new(id()).area(area).frame(Frame::NONE).backdrop_color(Color32::from_black_alpha(24)).show(ctx, |ui| {
            let (rect, _) = ui.allocate_exact_size(half * 2.0, Sense::hover());
            let center = rect.center();
            let colors = theme::palette(ctx);
            let ring = 84.0 * scale;
            let radius = 27.0 * scale;
            let painter = ui.painter().clone();
            painter.circle_stroke(center, ring, Stroke::new(1.0, colors.border_strong));

            let mut choice = None;
            let mut label = ui.ctx().format_shortcut(&egui::KeyboardShortcut::new(Modifiers::NONE, Key::Escape));
            for (index, command) in TOOLS.into_iter().enumerate() {
                let angle = index as f32 * TAU / TOOLS.len() as f32 - FRAC_PI_2;
                let point = center + vec2(angle.cos(), angle.sin()) * ring;
                let tool_label = command.label(state);
                let unavailable = command.unavailable(state).or_else(|| {
                    (in_3d && matches!(command, UiCommand::Place(Category::Floor) | UiCommand::Measure))
                        .then(|| t!("msg-plan-only"))
                });
                let enabled = unavailable.is_none();
                let response = ui.interact(
                    Rect::from_center_size(point, Vec2::splat(radius * 2.0)),
                    id().with(index),
                    Sense::click(),
                );
                response.widget_info(|| WidgetInfo::labeled(WidgetType::Button, enabled, &tool_label));
                let over = response.hovered() || response.has_focus();
                if over {
                    label = tool_label;
                }
                if let Some(reason) = unavailable {
                    response.clone().on_hover_text(reason);
                }
                let (fill, outline, ink) = if enabled && (over || command.selected(state)) {
                    (colors.accent_soft, colors.accent, colors.accent_text)
                } else {
                    (colors.surface, colors.border, if enabled { colors.icon_ink } else { colors.text_faint })
                };
                painter.circle_filled(point + vec2(0.0, 3.0 * scale), radius, Color32::from_black_alpha(22));
                painter.circle(point, radius, fill, Stroke::new(if over && enabled { 2.0 } else { 1.0 }, outline));
                icons::paint(&painter, Rect::from_center_size(point, Vec2::splat(26.0 * scale)), command.icon(), ink);
                if enabled && response.clicked() {
                    choice = Some(command);
                }
            }

            let hub_radius = 36.0 * scale;
            let hub = ui.interact(
                Rect::from_center_size(center, Vec2::splat(hub_radius * 2.0)),
                id().with("close"),
                Sense::click(),
            );
            hub.widget_info(|| WidgetInfo::labeled(WidgetType::Button, true, t!("action-close")));
            painter.circle(center, hub_radius, colors.surface, Stroke::new(1.0, colors.border));
            painter.text(center, Align2::CENTER_CENTER, label, FontId::proportional(13.0 * scale), colors.text);
            (choice, hub.clicked())
        });
    let (choice, close_clicked) = modal.inner;
    if choice.is_some() || close_clicked || modal.should_close() {
        state.radial_menu.anchor = None;
    }
    if let Some(command) = choice {
        commands::invoke(state, ctx, command);
    }
}
