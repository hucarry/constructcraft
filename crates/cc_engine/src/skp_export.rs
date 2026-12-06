//! A SketchUp reference model of the solids visible in a 3D view.
use crate::error::{EngineError, Result};
use crate::refs::{self, Ref};
use crate::registry::{Command, CommandKind};
use crate::session::{Session, guard};
use cc_core::{ElementId, Project, View};
use cc_geom::{ModelGeometry, Solid};
use cc_skp::create::{FaceOptions, GroupOptions, create};
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::io::Write;
use std::path::PathBuf;

/// Export visible solids of a 3D view as a SketchUp reference model, grouped by element
/// with category tags, face colors and opacity. Coordinates use the project's origin.
#[derive(Deserialize, Serialize, JsonSchema)]
pub struct SkpExport {
    /// Destination .skp file.
    pub path: PathBuf,
    /// 3D view id or name (default: the first 3D view).
    pub view: Option<Ref>,
}

impl Command for SkpExport {
    const NAME: &'static str = "skp_export";
    const KIND: CommandKind = CommandKind::File;
    const CHECKS_PATHS: bool = true;
    fn run(self, s: &mut Session) -> Result<Value> {
        s.require_write("path", &self.path)?;
        if !self.path.extension().is_some_and(|e| e.eq_ignore_ascii_case("skp")) {
            return Err(EngineError::invalid("expected a .skp destination"));
        }
        let id = match &self.view {
            Some(r) => refs::view(s.project(), r)?,
            None => s
                .project()
                .views
                .values()
                .find(|v| v.kind.takes_render())
                .map(|v| v.id)
                .ok_or_else(|| EngineError::invalid("a 3D view is required"))?,
        };
        s.view_geometry(id);
        let project = s.project();
        let view = project
            .view(id)
            .filter(|v| v.kind.takes_render())
            .ok_or_else(|| EngineError::invalid("a 3D view is required"))?;
        let (bytes, groups) = guard(|| encode(project, s.geom_for(id), view))??;
        let dir = self.path.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or_else(|| std::path::Path::new("."));
        let mut tmp = tempfile::NamedTempFile::new_in(dir)?;
        tmp.write_all(&bytes)?;
        tmp.persist(&self.path).map_err(|e| EngineError::from(e.error))?;
        Ok(json!({"path": self.path, "elements": groups, "bytes": bytes.len()}))
    }
}

fn color(s: &Solid, index: usize) -> ([u8; 3], u8) {
    let (rgb, transparency) =
        s.paint_of(index).map_or((s.appearance, s.transparency), |p| (p.appearance, p.transparency));
    (rgb, ((1.0 - transparency).clamp(0.0, 1.0) * 255.0).round() as u8)
}

fn encode(project: &Project, geom: &ModelGeometry, view: &View) -> Result<(Vec<u8>, usize)> {
    let mut builder = create();
    let mut resolver = cc_views::graphics::Resolver::new(project, geom, view, None);
    let mut groups = BTreeMap::<ElementId, Vec<&Solid>>::new();
    let mut colors = BTreeMap::new();
    let mut layers = BTreeMap::new();
    let mut faces = 0usize;
    let err = |e: cc_skp::create::SkpWriteError| EngineError::invalid(e.to_string());
    for solid in &geom.solids {
        if !solid.detail.shows(view.detail) || solid.faces.is_empty() || resolver.style(solid.element).is_none() {
            continue;
        }
        faces = faces.saturating_add(solid.faces.len());
        if faces > crate::skp::MAX_FACES {
            return Err(EngineError::invalid("SketchUp export exceeds the face limit"));
        }
        for index in 0..solid.faces.len() {
            let (rgb, alpha) = color(solid, index);
            if let std::collections::btree_map::Entry::Vacant(entry) = colors.entry((rgb, alpha)) {
                let [r, g, b] = rgb;
                entry.insert(
                    builder
                        .add_material(
                            &format!("CC-{r:02x}{g:02x}{b:02x}-{alpha:02x}"),
                            rgb,
                            Some(f64::from(alpha) / 255.0),
                        )
                        .map_err(err)?,
                );
            }
        }
        groups.entry(solid.element).or_default().push(solid);
        layers.entry(refs::category_name(solid.category)).or_insert(0);
    }
    for (name, slot) in &mut layers {
        *slot = builder.add_layer(name, &Default::default()).map_err(err)?;
    }
    let mut count = 0;
    for (id, solids) in groups {
        let Some(e) = project.element(id) else { continue };
        let category = refs::category_name(e.category());
        let label = project.element_type(e.type_id).map_or(category.as_str(), |t| t.name.as_str());
        let mut group = builder
            .add_group(&GroupOptions {
                name: Some(format!("{label} [E{}]", id.0)),
                layer: layers.get(&category).copied(),
                ..Default::default()
            })
            .map_err(err)?;
        let mut written = 0;
        for solid in solids {
            let inner = solid.inner_faces();
            for (i, face) in solid.faces.iter().enumerate() {
                if inner.get(i) == Some(&true) || face.verts.len() < 3 || face.area() < 1e-12 {
                    continue;
                }
                let mut points: Vec<_> = face.verts.iter().map(|p| (*p / 0.0254).to_array()).collect();
                let winding = face
                    .verts
                    .iter()
                    .zip(face.verts.iter().cycle().skip(1))
                    .map(|(a, b)| a.cross(*b))
                    .sum::<glam::DVec3>();
                if winding.dot(face.normal) < 0.0 {
                    points.reverse();
                }
                let material = colors.get(&color(solid, i)).copied();
                group
                    .add_face(&points, &FaceOptions { material, back_material: material, ..Default::default() })
                    .map_err(err)?;
                written += 1;
            }
        }
        if written == 0 {
            return Err(EngineError::invalid("visible element has no exportable faces"));
        }
        group.close().map_err(err)?;
        count += 1;
    }
    if count == 0 {
        return Err(EngineError::invalid("no visible solids to export"));
    }
    Ok((builder.reference_bytes().map_err(err)?, count))
}
