const api = window.constructcraft;
const tbody = document.querySelector("#mapping-body");
const statusEl = document.querySelector("#status");

const CATEGORIES = [
  { value: "keep", label: "保持原 SU 构件" },
  { value: "wall", label: "墙 (Wall)" },
  { value: "column", label: "柱 (Column)" },
  { value: "beam", label: "梁 (Beam)" },
  { value: "floor", label: "楼板 (Floor)" },
  { value: "component", label: "替换为其他族 (Component)" },
];

let scanData = { groups: [], available_types: {} };

function setStatus(msg, isError = false) {
  statusEl.textContent = msg;
  statusEl.classList.toggle("error", isError);
}

function buildTypeOptions(category) {
  if (category === "keep") {
    return `<option value="">— 不转换 —</option>`;
  }
  const raw = scanData.available_types && scanData.available_types[category];
  const list = Array.isArray(raw) ? raw : [];
  if (list.length === 0) {
    return `<option value="">(使用默认类型)</option>`;
  }
  const defaultOpt = category === "component" ? "" : `<option value="">(使用默认类型)</option>`;
  return defaultOpt + list.map(t => new Option(t.name, String(t.id)).outerHTML).join("");
}

function renderTable() {
  const groups = Array.isArray(scanData.groups) ? scanData.groups : [];
  if (groups.length === 0) {
    tbody.innerHTML = `<tr><td colspan="5" class="empty">未检测到带 SketchUp 标签的构件。请先导入含 Tag 的 .skp 模型，然后点击“重新扫描模型”。</td></tr>`;
    return;
  }

  tbody.innerHTML = groups.map((g, idx) => {
    const dim = `${g.sample_dx.toFixed(2)} × ${g.sample_dy.toFixed(2)} × ${g.sample_dz.toFixed(2)}`;
    const catOpts = CATEGORIES.map(c =>
      `<option value="${c.value}" ${c.value === g.guessed_category ? "selected" : ""}>${c.label}</option>`
    ).join("");
    return `
      <tr data-idx="${idx}">
        <td><strong></strong></td>
        <td>${g.count}</td>
        <td>${dim}</td>
        <td><select class="cat-select">${catOpts}</select></td>
        <td><select class="type-select">${buildTypeOptions(g.guessed_category)}</select></td>
      </tr>
    `;
  }).join("");

  tbody.querySelectorAll("tr[data-idx]").forEach(row => {
    row.querySelector("strong").textContent = groups[Number(row.dataset.idx)].tag;
    const catSel = row.querySelector(".cat-select");
    const typeSel = row.querySelector(".type-select");
    catSel.onchange = () => {
      typeSel.innerHTML = buildTypeOptions(catSel.value);
    };
  });
}

async function scan() {
  try {
    setStatus("扫描中...");
    const res = await api.run("scan_skp_tags", {});
    scanData = {
      groups: Array.isArray(res && res.groups) ? res.groups : [],
      available_types: (res && res.available_types) || {},
    };
    renderTable();
    setStatus(`扫描完成，共发现 ${scanData.groups.length} 个 SU 标签`);
  } catch (err) {
    setStatus("扫描失败: " + err.message, true);
  }
}

document.querySelector("#btn-scan").onclick = scan;

document.querySelector("#btn-apply").onclick = async () => {
  try {
    const mappings = [];
    tbody.querySelectorAll("tr[data-idx]").forEach(row => {
      const tag = scanData.groups[Number(row.dataset.idx)].tag;
      const target_category = row.querySelector(".cat-select").value;
      const typeVal = row.querySelector(".type-select").value;
      mappings.push({
        tag,
        target_category,
        target_type_id: typeVal ? Number(typeVal) : null,
      });
    });
    const delete_original = document.querySelector("#chk-delete").checked;
    setStatus("正在转换...");
    const res = await api.run("apply_tag_mapping", { mappings, delete_original });
    setStatus(`转换完成：新建 ${res.converted} 个，删除原网格 ${res.deleted} 个`);
    await scan();
  } catch (err) {
    setStatus("转换失败: " + err.message, true);
  }
};

scan();
