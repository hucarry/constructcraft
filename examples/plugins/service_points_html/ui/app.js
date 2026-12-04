const api = window.constructcraft;
const storageKey = "service-points-v1";
const definitions = {
  water: [["冷水", "冷水点位", ["冷水角阀", "水龙头"]], ["热水", "热水点位", ["热水角阀", "水龙头"]]],
  power: [["电源插座", "电源点位", ["普通插座", "专用插座"]], ["照明", "照明点位", ["开关", "灯具"]]],
  low: [["综合布线", "信息点位", ["信息插座", "电话插座"]], ["电视", "电视点位", ["电视插座", "信息插座"]]]
};
let saved;
try { saved = JSON.parse(localStorage.getItem(storageKey) || "{}"); } catch { saved = null; }
const record = value => value !== null && typeof value === "object" && !Array.isArray(value);
const state = { tab: record(saved) && Object.hasOwn(definitions, saved.tab) ? saved.tab : "water" };
const boolean = value => typeof value === "boolean" ? value : true;
for (const tab of Object.keys(definitions)) {
  const values = record(saved) && record(saved[tab]) ? saved[tab] : {};
  state[tab] = {
    route: Number.isInteger(values.route) && values.route >= 0 && values.route <= 2 ? values.route : 0,
    enabled: [0, 1].map(index => boolean(values.enabled?.[index])),
    rows: [0, 1].map(index => [0, 1].map(row => boolean(values.rows?.[index]?.[row])))
  };
}
const save = () => {
  try { localStorage.setItem(storageKey, JSON.stringify(state)); }
  catch { showError(new Error("设置暂时无法保存，当前窗口仍可使用。")); }
};
const switchHtml = (name, checked, disabled = false) =>
  `<label class="switch"><input type="checkbox" aria-label="${name}" ${checked ? "checked" : ""} ${disabled ? "disabled" : ""}><span></span></label>`;
function render() {
  const values = state[state.tab];
  document.querySelectorAll("[data-tab]").forEach(button => {
    const active = button.dataset.tab === state.tab;
    button.classList.toggle("active", active);
    button.setAttribute("aria-selected", String(active));
  });
  document.querySelector("#route").selectedIndex = values.route;
  document.querySelector("#groups").innerHTML = definitions[state.tab].map(([title, main, rows], index) => `
    <section class="group card" data-group="${index}">
      <header class="group-head"><h2>${title}</h2><button class="reset" aria-label="重置${title}" title="重置">⚙</button>${switchHtml(title, values.enabled[index])}</header>
      <table><thead><tr><th>主点位</th><th>关联点位</th><th>显示</th></tr></thead><tbody>
        ${rows.map((row, i) => `<tr>${i === 0 ? `<td rowspan="2">${main}</td>` : ""}<td>${row}</td><td>${switchHtml(row, values.rows[index][i], !values.enabled[index])}</td></tr>`).join("")}
      </tbody></table>
    </section>`).join("");
  document.querySelectorAll("[data-group]").forEach(group => {
    const index = Number(group.dataset.group);
    group.querySelector(".group-head input").onchange = event => { values.enabled[index] = event.target.checked; save(); render(); };
    group.querySelector(".reset").onclick = () => { values.enabled[index] = true; values.rows[index] = [true, true]; save(); render(); };
    group.querySelectorAll("tbody input").forEach((input, row) => {
      input.onchange = () => { values.rows[index][row] = input.checked; save(); };
    });
  });
}
document.querySelectorAll("[data-tab]").forEach(button => {
  button.onclick = () => { state.tab = button.dataset.tab; save(); render(); };
});
document.querySelector("#route").onchange = event => { state[state.tab].route = event.target.selectedIndex; save(); };
document.querySelectorAll("[data-panel]").forEach(button => {
  button.onclick = () => api.open(button.dataset.panel).catch(showError);
});
const response = document.querySelector("#response");
function showError(error) { response.textContent = error.message; response.classList.add("error"); }
document.querySelector("#send").onclick = async () => {
  try {
    const result = await api.run("echo", { text: document.querySelector("#message").value });
    response.classList.remove("error");
    response.textContent = result.text + "\n" + result.plugin;
  } catch (error) { showError(error); }
};
render();
