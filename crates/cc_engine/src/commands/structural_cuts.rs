//! Directed joins between intersecting native structural and architectural elements.
use super::edit;
use crate::error::{EngineError, Result};
use crate::registry::{Command, CommandKind};
use crate::session::Session;
use crate::t;
use cc_core::{Element, ElementId, ElementKind, Project};
use cc_geom::ModelGeometry;
use glam::DVec3;
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::BTreeSet;

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Deserialize, Serialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Body {
    StructuralColumn,
    ArchitecturalColumn,
    Beam,
    Floor,
    StructuralWall,
    ArchitecturalWall,
    Foundation,
}

impl Body {
    fn of(e: &Element) -> Option<Self> {
        Some(match &e.kind {
            ElementKind::Column(c) if c.structural => Self::StructuralColumn,
            ElementKind::Column(_) => Self::ArchitecturalColumn,
            ElementKind::Beam(_) => Self::Beam,
            ElementKind::Floor(_) => Self::Floor,
            ElementKind::Wall(w) if w.structural => Self::StructuralWall,
            ElementKind::Wall(_) => Self::ArchitecturalWall,
            ElementKind::Foundation(_) => Self::Foundation,
            _ => return None,
        })
    }
}

#[derive(Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct CutScope {
    /// Directed category pairs [cutter, target]. Opposite rules are mutually exclusive.
    pub rules: BTreeSet<(Body, Body)>,
    /// Only consider elements assigned to these level ids. Omit for all levels.
    pub levels: Option<BTreeSet<u64>>,
    /// Only these elements may cut. Omit for all eligible cutters.
    pub cutters: Option<BTreeSet<u64>>,
    /// Only these elements may be cut. Omit for all eligible targets.
    pub targets: Option<BTreeSet<u64>>,
}

struct Entry {
    id: ElementId,
    body: Body,
    lo: DVec3,
    hi: DVec3,
}

impl CutScope {
    fn pairs(&self, project: &Project, current: &ModelGeometry) -> Result<Vec<(ElementId, ElementId)>> {
        for &(a, b) in &self.rules {
            if a == b || self.rules.contains(&(b, a)) {
                return Err(EngineError::invalid("choose one cutting direction per pair of categories"));
            }
        }
        let permitted = |ids: &Option<BTreeSet<u64>>, id: ElementId| ids.as_ref().is_none_or(|s| s.contains(&id.0));
        // Reversing a prior join must test the bodies before their overlap was removed.
        let mut unjoined;
        let original;
        let geom = if project.joins.is_empty() {
            current
        } else {
            unjoined = project.clone();
            unjoined.joins.clear();
            original = ModelGeometry::build(&unjoined);
            &original
        };
        let mut entries = Vec::new();
        for e in project.elements.values() {
            if self.levels.as_ref().is_some_and(|s| !s.contains(&e.level.0)) {
                continue;
            }
            let Some(body) = Body::of(e) else { continue };
            if !self.rules.iter().any(|&(a, b)| {
                (body == a && permitted(&self.cutters, e.id)) || (body == b && permitted(&self.targets, e.id))
            }) {
                continue;
            }
            if let Some((lo, hi)) =
                geom.body_of(e.id).filter_map(cc_geom::Solid::bounds).reduce(|(a, b), (c, d)| (a.min(c), b.max(d)))
            {
                entries.push(Entry { id: e.id, body, lo, hi });
            }
        }
        entries.sort_by(|a, b| a.lo.x.total_cmp(&b.lo.x).then(a.id.cmp(&b.id)));
        let mut pairs = Vec::new();
        for (i, a) in entries.iter().enumerate() {
            for b in entries.iter().skip(i + 1).take_while(|b| b.lo.x < a.hi.x) {
                if !(a.hi.min(b.hi) - a.lo.max(b.lo)).cmpgt(DVec3::splat(1e-6)).all() {
                    continue;
                }
                let (c, t) = if self.rules.contains(&(a.body, b.body)) {
                    (a.id, b.id)
                } else if self.rules.contains(&(b.body, a.body)) {
                    (b.id, a.id)
                } else {
                    continue;
                };
                if !permitted(&self.cutters, c)
                    || !permitted(&self.targets, t)
                    || project.is_pinned(t)
                    || project.join_of(c, t) == Some((c, t))
                {
                    continue;
                }
                if geom.shared_volume(c, t) > 1e-9 {
                    pairs.push((c, t));
                }
            }
        }
        Ok(pairs)
    }
}

/// Preview directed solid cuts for the given levels, categories and selection.
#[derive(Deserialize, Serialize, JsonSchema)]
pub struct StructuralCutsPreview {
    #[serde(flatten)]
    pub scope: CutScope,
}
impl Command for StructuralCutsPreview {
    const NAME: &'static str = "structural_cuts_preview";
    const KIND: CommandKind = CommandKind::Query;
    fn run(self, s: &mut Session) -> Result<Value> {
        let (p, g) = s.project_and_geometry();
        let pairs = self.scope.pairs(p, g)?;
        Ok(json!({"count":pairs.len(),"sample":pairs.iter().take(20).map(|(a,b)|[a.0,b.0]).collect::<Vec<_>>()}))
    }
}

/// Apply the directed cuts that have a positive common volume as one undoable edit.
#[derive(Deserialize, Serialize, JsonSchema)]
pub struct StructuralCutsApply {
    #[serde(flatten)]
    pub scope: CutScope,
}
impl Command for StructuralCutsApply {
    const NAME: &'static str = "structural_cuts_apply";
    const KIND: CommandKind = CommandKind::Edit;
    fn run(self, s: &mut Session) -> Result<Value> {
        let (p, g) = s.project_and_geometry();
        let pairs = self.scope.pairs(p, g)?;
        if !pairs.is_empty() {
            edit(s, t!("tx-join-geometry"), |e| {
                for &(cutting, cut) in &pairs {
                    e.set_joined(cutting, cut, true);
                }
                Ok(())
            })?;
        }
        Ok(json!({"count":pairs.len()}))
    }
}
