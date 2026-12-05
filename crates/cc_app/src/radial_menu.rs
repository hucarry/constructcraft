//! Canvas-local marking menu. Only the bindings are stored outside the editor.
mod editor;

use crate::commands::{self, UiCommand};
use crate::icons::{self, Icon};
use crate::state::{AppState, RibbonTab};
use crate::{t, theme};
use cc_core::{Category, ViewCategory, ViewId};
use egui::{
    Align2, Area, Color32, Context, FontId, Frame, Id, Key, Modal, Modifiers, Order, PointerButton, Pos2, Rect, Sense,
    Shape, Stroke, Ui, UiKind, Vec2, WidgetInfo, WidgetType,
};
use std::f32::consts::{FRAC_PI_2, FRAC_PI_4};
use std::io::{self, Read};
use std::path::Path;

const DIRECTIONS: usize = 8;
const RINGS: usize = 3;
const MAX_CONFIG_BYTES: usize = 8192;
const COUNT: usize = DIRECTIONS * RINGS;
const MAX_RADIUS: f32 = 192.0;
const HUB: f32 = 36.0 / MAX_RADIUS;
// The same boundaries place the icons and determine the ring under the pointer.
const RADII: [f32; RINGS + 1] = [HUB, 88.0 / MAX_RADIUS, 140.0 / MAX_RADIUS, 1.0];
const DEFAULTS: [UiCommand; COUNT] = [
    UiCommand::Place(Category::Wall),
    UiCommand::Place(Category::Door),
    UiCommand::Place(Category::Window),
    UiCommand::Place(Category::Floor),
    UiCommand::Select,
    UiCommand::Measure,
    UiCommand::Move,
    UiCommand::Undo,
    UiCommand::CopyElements,
    UiCommand::Rotate,
    UiCommand::MirrorPick,
    UiCommand::Array,
    UiCommand::Align,
    UiCommand::Offset,
    UiCommand::Split,
    UiCommand::Redo,
    UiCommand::ZoomFit,
    UiCommand::Default3D,
    UiCommand::Section,
    UiCommand::VisibilityGraphics,
    UiCommand::Materials,
    UiCommand::Levels,
    UiCommand::ProjectInfo,
    UiCommand::CommandPalette,
];

#[derive(Clone, Debug, PartialEq, Eq)]
enum Slot {
    Tool(UiCommand),
    Button(String),
}

fn read_slots(path: &Path) -> io::Result<[Slot; COUNT]> {
    let file = match std::fs::File::open(path) {
        Ok(file) => file,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(DEFAULTS.map(Slot::Tool)),
        Err(e) => return Err(e),
    };
    let mut bytes = Vec::new();
    file.take(MAX_CONFIG_BYTES as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > MAX_CONFIG_BYTES {
        return Err(io::Error::from(io::ErrorKind::InvalidData));
    }
    let entries: Vec<String> = serde_json::from_slice(&bytes)?;
    if !matches!(entries.len(), DIRECTIONS | COUNT) {
        return Err(io::Error::from(io::ErrorKind::InvalidData));
    }
    // The original eight entries configure the inner ring of the expanded menu.
    let mut slots = DEFAULTS.map(Slot::Tool);
    for (slot, name) in slots.iter_mut().zip(entries) {
        *slot = UiCommand::from_id(&name).map(Slot::Tool).unwrap_or(Slot::Button(name));
    }
    Ok(slots)
}

#[derive(Clone, Copy, Debug)]
enum Trigger {
    F4,
    Side,
}

#[derive(Clone, Copy, Debug)]
struct Gesture {
    view: ViewId,
    origin: Pos2,
    held: Option<Trigger>,
    moved: bool,
}

#[derive(Default, Debug)]
pub struct RadialMenu {
    canvas: Option<(ViewId, Rect, u64)>,
    gesture: Option<Gesture>,
    slots: Option<[Slot; COUNT]>,
    editor: Option<editor::Editor>,
}

impl RadialMenu {
    pub fn is_open(&self) -> bool {
        self.gesture.is_some() || self.editor.is_some()
    }
}

pub fn note_canvas(ui: &Ui, state: &mut AppState, view: ViewId, category: ViewCategory) {
    if state.active_view == Some(view)
        && matches!(category, ViewCategory::FloorPlan | ViewCategory::CeilingPlan | ViewCategory::ThreeD)
    {
        state.radial_menu.canvas = Some((view, ui.clip_rect().intersect(ui.max_rect()), ui.ctx().cumulative_pass_nr()));
    }
}

fn sector(delta: Vec2, radius: f32) -> Option<usize> {
    let distance = delta.length();
    if distance < radius * HUB || distance > radius {
        return None;
    }
    let ring = RADII[1..].iter().position(|limit| distance < radius * limit).unwrap_or(RINGS - 1);
    let clockwise = (delta.angle() + FRAC_PI_2) / FRAC_PI_4;
    let direction = (clockwise.round() as i32).rem_euclid(DIRECTIONS as i32) as usize;
    Some(ring * DIRECTIONS + direction)
}

fn id() -> Id {
    Id::new("radial-tool-menu")
}

fn pressed(ctx: &Context) -> Option<Trigger> {
    ctx.input(|i| {
        if i.modifiers != Modifiers::NONE {
            return None;
        }
        if i.events.iter().any(|event| {
            matches!(
                event,
                egui::Event::Key { key: Key::F4, modifiers: Modifiers::NONE, pressed: true, repeat: false, .. }
            )
        }) {
            Some(Trigger::F4)
        } else if i.pointer.button_pressed(PointerButton::Extra2) {
            Some(Trigger::Side)
        } else {
            None
        }
    })
}

/// Returns true when the wheel owns the editor shortcuts for this frame.
pub fn frame(ctx: &Context, state: &mut AppState) -> bool {
    if let Some(mut editor) = state.radial_menu.editor.take() {
        if editor.show(ctx, state) {
            state.radial_menu.editor = Some(editor);
        }
        return true;
    }
    let trigger = pressed(ctx);
    let old = state.radial_menu.gesture;
    if old.is_none() && trigger.is_none() {
        return false;
    }
    let Some((view, bounds, _)) = state
        .radial_menu
        .canvas
        .filter(|(v, _, pass)| Some(*v) == state.active_view && ctx.cumulative_pass_nr().saturating_sub(*pass) <= 1)
    else {
        state.radial_menu.gesture = None;
        return false;
    };
    let radius = (bounds.size().min_elem() * 0.5 - 3.0).min(MAX_RADIUS);
    if radius < 58.0
        || state.show_home
        || !state.project_open
        || state.ribbon_tab == RibbonTab::File
        || state.sketch.is_some()
        || state.component_env.is_some()
        || crate::profile_sketch::is_open(state)
        || state.palette.is_some()
        || crate::jobs::busy(state)
        || egui::Popup::is_any_open(ctx)
        || old.is_some_and(|g| g.view != view)
        || !ctx.input(|i| i.focused)
        || ctx.memory(|m| m.top_modal_layer().is_some_and(|layer| layer.id != id()))
    {
        state.radial_menu.gesture = None;
        return false;
    }
    let pointer = ctx.pointer_hover_pos();
    let mut gesture = if let Some(g) = old {
        if trigger.is_some() || ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)) {
            state.radial_menu.gesture = None;
            return true;
        }
        g
    } else {
        let Some(origin) = pointer.filter(|p| bounds.contains(*p)) else { return false };
        if ctx.egui_wants_keyboard_input()
            || ctx.input(|i| i.pointer.primary_down() || i.pointer.secondary_down() || i.pointer.middle_down())
        {
            return false;
        }
        state.key_buffer.clear();
        if state.radial_menu.slots.is_none() {
            let slots = crate::recovery::data_dir().map(|d| read_slots(&d.join("radial-menu.json"))).transpose();
            state.radial_menu.slots = Some(match slots {
                Ok(Some(slots)) => slots,
                Ok(None) => DEFAULTS.map(Slot::Tool),
                Err(error) => {
                    state.message = t!("msg-open-failed", "error" => format!("radial-menu.json ({error})"));
                    DEFAULTS.map(Slot::Tool)
                }
            });
        }
        Gesture { view, origin, held: trigger, moved: false }
    };
    let center = gesture.origin.clamp(bounds.min + Vec2::splat(radius), bounds.max - Vec2::splat(radius));
    gesture.moved |= pointer.is_some_and(|p| p.distance(gesture.origin) > 8.0);
    let hot = pointer.filter(|_| gesture.moved || gesture.held.is_none()).and_then(|p| sector(p - center, radius));
    let released = ctx.input(|i| match gesture.held {
        Some(Trigger::F4) => i.key_released(Key::F4),
        Some(Trigger::Side) => i.pointer.button_released(PointerButton::Extra2),
        None => false,
    });
    let Some(slots) = state.radial_menu.slots.as_ref() else { return false };
    let area = Area::new(id())
        .kind(UiKind::Modal)
        .order(Order::Foreground)
        .sense(Sense::hover())
        .fixed_pos(center - Vec2::splat(radius))
        .default_size(Vec2::splat(radius * 2.0))
        .constrain(false)
        .fade_in(false);
    let modal = Modal::new(id())
        .area(area)
        .frame(Frame::NONE)
        .backdrop_color(Color32::TRANSPARENT)
        .show(ctx, |ui| draw(ui, state, slots, hot, radius));
    let (clicked, dismiss, configure) = modal.inner;
    if configure {
        state.radial_menu.editor = Some(editor::Editor::new(slots, state));
        state.radial_menu.gesture = None;
        ctx.request_repaint();
        return true;
    }
    let choice = clicked.or_else(|| (released && gesture.moved).then_some(hot).flatten());
    let action = choice.and_then(|index| slots.get(index)).cloned();
    if action.is_some() || dismiss || modal.should_close() || (released && gesture.moved) {
        state.radial_menu.gesture = None;
    } else {
        if released {
            gesture.held = None;
        }
        state.radial_menu.gesture = Some(gesture);
    }
    if let Some(slot) = action.filter(|slot| slot.info(state).2) {
        match slot {
            Slot::Tool(command) => commands::invoke(state, ctx, command),
            Slot::Button(name) => crate::plugin_form::open(state, &name),
        }
    }
    true
}

impl Slot {
    fn info(&self, state: &AppState) -> (String, Icon, bool) {
        match self {
            Slot::Tool(cmd) => {
                let plan_only = matches!(cmd, UiCommand::Place(Category::Floor) | UiCommand::Measure)
                    && crate::modify3d::active_3d(state);
                (cmd.label(state), cmd.icon(), !plan_only && cmd.unavailable(state).is_none())
            }
            Slot::Button(name) => {
                if let Some(entry) = state.plugins.buttons.iter().find(|b| b.button.command == *name) {
                    (
                        entry.button.label.clone(),
                        Icon::Plugin,
                        crate::plugins_ui::unavailable(state, &entry.button.when).is_none(),
                    )
                } else {
                    (name.clone(), Icon::Plugin, false)
                }
            }
        }
    }
}

fn draw(
    ui: &mut Ui,
    state: &AppState,
    slots: &[Slot; COUNT],
    hot: Option<usize>,
    radius: f32,
) -> (Option<usize>, bool, bool) {
    let (rect, disc) = ui.allocate_exact_size(Vec2::splat(radius * 2.0), Sense::click());
    let center = rect.center();
    let palette = theme::palette(ui.ctx());
    let painter = ui.painter().clone();
    let mut clicked = None;
    let mut label = None;
    // Paint large wedges first; each smaller circle covers the tips of the previous wedges.
    for (index, slot) in slots.iter().enumerate().rev() {
        let ring = index / DIRECTIONS;
        let inner = radius * RADII[ring];
        let outer = radius * RADII[ring + 1];
        let width = outer - inner;
        let (name, icon, enabled) = slot.info(state);
        let angle = (index % DIRECTIONS) as f32 * FRAC_PI_4 - FRAC_PI_2;
        let mut points = vec![center];
        for i in 0..=10 {
            let a = angle + (i as f32 / 10.0 - 0.5) * FRAC_PI_4;
            points.push(center + Vec2::angled(a) * outer);
        }
        let highlight = hot == Some(index);
        painter.add(Shape::convex_polygon(
            points,
            if enabled && highlight {
                palette.accent_soft
            } else if ring == 1 {
                palette.panel
            } else {
                palette.surface
            },
            Stroke::new(1.0, palette.border),
        ));
        let icon_center = center + Vec2::angled(angle) * ((outer + inner) * 0.5);
        let response = ui.interact(
            Rect::from_center_size(icon_center, Vec2::splat(width * 0.68)),
            id().with(index),
            Sense::click(),
        );
        response.widget_info(|| WidgetInfo::labeled(WidgetType::Button, enabled, &name));
        if highlight || response.has_focus() {
            label = Some(name);
        }
        let ink = if !enabled {
            palette.text_faint
        } else if highlight {
            palette.accent_text
        } else {
            palette.icon_ink
        };
        icons::paint(&painter, Rect::from_center_size(icon_center, Vec2::splat(width * 0.50)), icon, ink);
        if response.clicked() {
            clicked = Some(index);
        }
    }
    if disc.clicked() {
        clicked = hot;
    }
    let hub = radius * HUB;
    painter.circle(center, hub, palette.panel, Stroke::new(1.0, palette.border));
    if let Some(label) = label {
        let galley = painter.layout(label, FontId::proportional((hub * 0.35).max(9.0)), palette.text, hub * 1.7);
        painter.with_clip_rect(Rect::from_center_size(center, Vec2::splat(hub * 1.8))).galley(
            Align2::CENTER_CENTER.anchor_size(center, galley.size()).min,
            galley,
            palette.text,
        );
    } else {
        icons::paint(
            &painter,
            Rect::from_center_size(center, Vec2::splat(hub * 0.85)),
            Icon::Settings,
            palette.icon_ink,
        );
    }
    let settings =
        ui.interact(Rect::from_center_size(center, Vec2::splat(hub * 1.4)), id().with("settings"), Sense::click());
    let title = t!("radial-settings");
    settings.widget_info(|| WidgetInfo::labeled(WidgetType::Button, true, &title));
    (clicked, disc.clicked() && hot.is_none(), settings.on_hover_text(title).clicked())
}

#[cfg(test)]
mod tests;
#[cfg(test)]
pub(crate) use tests::settings_layout;
