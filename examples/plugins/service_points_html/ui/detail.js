const api = window.constructcraft;
const page = location.pathname.split("/").pop().replace(".html", "");
const titles = { adjust: "点位调整", connect: "链接线路", path: "路径调整", spec: "管线规格", materials: "材料表" };
document.title = titles[page] || "水电点位";
document.querySelector("h1").textContent = document.title;
const number = (name, key, value) => `<label class="field">${name}<input data-key="${key}" type="number" value="${value}" step="1"></label>`;
const choice = (name, key, options) => `<label class="field">${name}<select data-key="${key}">${options.map(x => `<option>${x}</option>`).join("")}</select></label>`;
const contents = {
  adjust: number("X 偏移（毫米）", "x", 0) + number("Y 偏移（毫米）", "y", 0) + number("安装高度（毫米）", "height", 450),
  connect: choice("起点", "start", ["冷水角阀", "热水角阀", "水龙头"]) + choice("终点", "end", ["水龙头", "冷水角阀", "热水角阀"]),
  path: choice("走线方式", "route", ["地面走线", "顶面走线", "墙面走线"]) + number("偏移（毫米）", "offset", 0),
  spec: choice("管材", "material", ["PPR", "PVC", "PE-X"]) + choice("管径", "diameter", ["DN 20", "DN 25", "DN 32", "DN 40"]),
  materials: '<table><thead><tr><th>名称</th><th>数量</th><th>单位</th></tr></thead><tbody><tr><td>冷水角阀</td><td>2</td><td>个</td></tr><tr><td>水龙头</td><td>1</td><td>个</td></tr><tr><td>PPR 管</td><td>12</td><td>米</td></tr></tbody></table>'
};
document.querySelector("#fields").innerHTML = contents[page] || "";
document.querySelectorAll("[data-key]").forEach(input => {
  const key = `service-points-${page}-${input.dataset.key}`;
  try {
    const saved = localStorage.getItem(key);
    const valid = input.tagName === "SELECT"
      ? Array.from(input.options).some(option => option.value === saved)
      : saved !== null && saved.trim() !== "" && Number.isFinite(Number(saved));
    if (valid) input.value = input.tagName === "SELECT" ? saved : String(Number(saved));
  } catch { showStorageError(); }
  input.oninput = () => {
    try { localStorage.setItem(key, input.value); }
    catch { showStorageError(); }
  };
});
function showStorageError() {
  const status = document.querySelector(".detail-footer span");
  status.setAttribute("role", "status");
  status.textContent = "设置暂时无法保存，当前窗口仍可使用。";
}
document.querySelector("#close").onclick = () => api.close();
