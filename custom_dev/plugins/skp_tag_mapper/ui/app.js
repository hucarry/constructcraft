const api = window.constructcraft;
const tbody = document.querySelector("#mapping-body");
const statusEl = document.querySelector("#status");
const progress = document.querySelector("#mapping-progress");
const alignLevels = document.querySelector("#align-levels");
const deleteOriginal = document.querySelector("#chk-delete");
const applyButton = document.querySelector("#btn-apply");
const scanButton = document.querySelector("#btn-scan");
const categories = {keep:"保持原构件", wall:"墙", window:"窗", door:"门", column:"柱", beam:"梁", floor:"楼板", component:"其他构件"};
let data, rows = [], generation = 0;

function status(message, error = false, working = false) {
  progress.hidden = !working;
  statusEl.textContent = message;
  statusEl.classList.toggle("error", error);
}

function select(label, options) {
  const control = document.createElement("select");
  control.setAttribute("aria-label", label);
  for (const [value, text] of options) control.add(new Option(text, value));
  return control;
}

function mappings() {
  return rows.map(row => ({
    tag: row.tag, target_category: row.category.value, target_type_id: Number(row.type.value) || null,
    align_levels: alignLevels.checked,
    ...(!row.role.hidden && row.role.value ? {structural: row.role.value === "structural"} : {}),
    size_mode: row.mode.value, layer_index: Number(row.layer.value) || null
  }));
}

function refreshControls(row, changeType) {
  row.role.hidden = !["wall","column","floor"].includes(row.category.value);
  const types = data.available_types[row.category.value] || [];
  if (changeType) {
    row.type.replaceChildren(...types.map(t => new Option(t.name + (t.size ? "（" + t.size + "）" : ""), t.id)));
    const preferred = types.find(t => t.default);
    if (preferred) row.type.value = String(preferred.id);
  }
  const selected = types.find(t => t.id === Number(row.type.value));
  const opening = {door:"门",window:"窗"}[row.category.value];
  row.mode.options[0].text = opening ? `保留 SU 原${opening}外观和尺寸` : "按 SU 实测尺寸";
  row.mode.options[1].text = opening ? `使用所选原生${opening}型` : "按所选类型尺寸";
  row.type.hidden = !selected || (opening && row.mode.value === "su");
  row.mode.hidden = ["keep", "component"].includes(row.category.value);
  const layers = selected?.layers || [];
  const lastLayer = row.layer.value;
  row.layer.replaceChildren(new Option("选择需调整的构造层", ""));
  layers.forEach((l, i) => row.layer.add(new Option(
    (i + 1) + ". " + l.material + " · " + Math.round(l.thickness * 1000) + " mm", i + 1)));
  const structural = layers.map((l, i) => l.function === "Structure" ? i + 1 : 0).filter(Boolean);
  if (structural.length === 1) row.layer.value = String(structural[0]);
  if (!changeType && lastLayer && row.previousType === selected?.id) row.layer.value = lastLayer;
  row.previousType = selected?.id;
  row.layer.hidden = layers.length < 2 || row.mode.value === "type";
}

function renderRows() {
  tbody.replaceChildren();
  rows = (Array.isArray(data.groups) ? data.groups : []).map(group => {
    const tr = tbody.insertRow();
    const tagCell = tr.insertCell();
    tagCell.textContent = group.tag;
    if (typeof group.sample_dx === "number") {
      const sample = document.createElement("small");
      sample.textContent = "首件外包尺寸 " + [group.sample_dx, group.sample_dy, group.sample_dz]
        .map(v => Math.round(v * 1000)).join(" × ") + " mm";
      tagCell.append(sample);
    }
    tr.insertCell().textContent = group.count;
    const row = {tag:group.tag, category:select("目标类别", Object.entries(categories)),
      type:select("基础类型", []), mode:select("尺寸来源", [["su","按 SU 实测尺寸"],["type","按所选类型尺寸"]]),
      role:select("构件用途", [["","按类型默认用途"],["structural","结构"],["architectural","建筑"]]),
      layer:select("调整厚度的构造层", [])};
    row.category.value = group.guessed_category;
    if (/^S[-_]|结构|剪力墙/i.test(group.tag)) row.role.value = "structural";
    else if (/^A[-_]|建筑/i.test(group.tag)) row.role.value = "architectural";
    tr.insertCell().append(row.category,row.role);
    tr.insertCell().append(row.type, row.layer);
    tr.insertCell().append(row.mode);
    row.preview = tbody.insertRow().insertCell();
    row.preview.colSpan = 5;
    refreshControls(row, true);
    for (const control of [row.category,row.type,row.mode,row.layer,row.role]) {
      control.onchange = () => {
        if (control !== row.layer) refreshControls(row, control === row.category);
        preview();
      };
    }
    return row;
  });
  if (!rows.length) {
    const cell = tbody.insertRow().insertCell();
    cell.colSpan = 5;
    cell.textContent = "未找到带 SketchUp 标签的构件。";
  }
}

async function preview(message) {
  const token = ++generation;
  applyButton.disabled = true;
  status(message ? message + " · 正在更新预览…" : "正在计算转换预览…", false, true);
  for (const row of rows) row.preview.textContent = "正在计算规格…";
  try {
    const result = await api.run("preview_tag_mapping", {mappings:mappings()});
    if (token !== generation) return;
    let ready = 0;
    for (const row of rows) {
      const specs = Object.hasOwn(result.groups, row.tag) ? result.groups[row.tag] : [];
      row.preview.replaceChildren();
      if (row.category.value === "keep") { row.preview.textContent = "保留原件"; continue; }
      const details = document.createElement("details");
      const summary = document.createElement("summary");
      const labels = [];
      details.append(summary);
      for (const spec of specs) {
        const title = spec.reason ? "待确认 · " + spec.reason :
          (spec.action === "create" ? "新建类型 " : "使用 ") + spec.name + (spec.target ? "（" + spec.target + "）" : "");
        const label = (spec.source ? spec.source + " → " : "") + title + " · " + spec.ids.length + " 个";
        const line = document.createElement("p");
        line.textContent = label + (spec.location ? " ｜ " + spec.location : "") + " ｜ 构件 ID " + spec.ids.join("、");
        details.append(line);
        labels.push(label);
        if (!spec.reason) ready += spec.ids.length;
      }
      summary.textContent = labels.length === 1 ? labels[0] : labels.length + " 项规格与处理结果";
      row.preview.append(details);
    }
    applyButton.disabled = ready === 0;
    status(message || ("可转换 " + ready + " 个，待确认 " + result.review + " 个"));
  } catch (err) {
    if (token === generation) status((message ? message + " · " : "") + "规格预览失败：" + err.message, true);
  }
}

async function scan(message) {
  ++generation;
  applyButton.disabled = scanButton.disabled = true;
  tbody.replaceChildren();
  rows = [];
  alignLevels.disabled = true;
  status(message ? message + " · 正在刷新模型…" : "正在扫描模型…", false, true);
  try {
    data = await api.run("scan_skp_tags", {});
    renderRows();
    await preview(message);
  } catch (err) {
    status((message ? message + " · " : "") + "扫描失败：" + err.message, true);
  } finally { scanButton.disabled = alignLevels.disabled = false; }
}
alignLevels.onchange = () => preview();
scanButton.onclick = () => scan();
applyButton.onclick = async () => {
  const args = {mappings:mappings(), delete_original:deleteOriginal.checked};
  applyButton.disabled = scanButton.disabled = true;
  tbody.inert = alignLevels.disabled = deleteOriginal.disabled = true;
  status("正在应用映射并转换…", false, true);
  try {
    const result = await api.run("apply_tag_mapping", args);
    await scan("已转换 " + result.converted + " 个，删除原件 " + result.deleted + " 个，待确认 " + result.review + " 个");
  } catch (err) {
    status("转换失败：" + err.message, true);
    scanButton.disabled = false;
    applyButton.disabled = false;
  } finally { tbody.inert = alignLevels.disabled = deleteOriginal.disabled = false; }
};
scan();
