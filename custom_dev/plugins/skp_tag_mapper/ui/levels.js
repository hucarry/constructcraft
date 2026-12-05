const api = window.constructcraft;
const el = id => document.getElementById(id);
const groups = {all:"全部墙、柱、梁、板",structural_wall:"结构墙",structural_column:"结构柱",
  structural_beam:"结构梁",structural_floor:"结构板",architectural_wall:"建筑墙",
  architectural_column:"建筑柱",architectural_floor:"建筑板"};
let generation = 0;
let busy = false;
let choices = [];
function args() {
  const result = {group:el("group").value,mode:el("mode").value};
  if (el("level").value) result.level = Number(el("level").value);
  if (!el("top").disabled && el("top").value) result.top_level = Number(el("top").value);
  return result;
}
function count() {
  const n = choices.filter(x => x.checked).length;
  el("all").checked = n > 0 && n === choices.length;
  el("all").indeterminate = n > 0 && n < choices.length;
  el("apply").disabled = busy || !n;
  return n;
}
function status(message, error = false) {
  el("status").textContent = message;
  el("status").classList.toggle("error", error);
}
async function preview(note = "") {
  const token = ++generation;
  choices = [];
  count();
  el("items").replaceChildren();
  el("top").disabled = ["structural_beam","structural_floor","architectural_floor"].includes(el("group").value);
  try {
    const result = await api.run("preview_levels",args());
    if (token !== generation) return;
    for (const item of result.rows) {
      const row = el("items").insertRow();
      const check = document.createElement("input");
      check.type = "checkbox";
      check.setAttribute("aria-label","选择构件 " + item.id);
      check.checked = item.changed;
      check.disabled = !item.changed;
      check.dataset.id = item.id;
      row.insertCell().append(check);
      if (item.changed) choices.push(check);
      check.onchange = count;
      row.insertCell().textContent = item.id;
      row.insertCell().textContent = groups[item.group];
      row.insertCell().textContent = item.from;
      row.insertCell().textContent = item.reason || (item.changed ? "" : "已对齐 · ") + item.description;
    }
    status(note || ("可对齐 " + result.changed + " 个，待确认 " + result.review + " 个"));
    count();
  } catch (err) { if (token === generation) status(err.message,true); }
}
async function refresh() {
  const token = ++generation;
  choices = [];
  count();
  try {
    const levels = await api.run("open_levels",{});
    if (token !== generation) return;
    for (const id of ["level","top"]) {
      const menu = el(id);
      const old = menu.value;
      menu.replaceChildren(new Option(id === "top" ? "基准层的紧邻上层" : "墙柱用所属层，梁板自动匹配",""));
      for (const level of levels) menu.add(new Option(level.name + " · " + level.elevation + " m",level.id));
      if (levels.some(level => String(level.id) === old)) menu.value = old;
    }
    await preview();
  } catch (err) { if (token === generation) status(err.message,true); }
}
el("apply").onclick = async () => {
  const request = {...args(),ids:choices.filter(x => x.checked).map(x => Number(x.dataset.id))};
  busy = true;
  document.querySelector(".level-controls").inert = el("items").inert = true;
  el("refresh").disabled = true;
  count();
  try {
    const result = await api.run("apply_levels",request);
    await preview("已对齐 " + result.changed + " 个构件，待确认 " + result.review + " 个");
  } catch (err) { status(err.message,true); }
  finally {
    document.querySelector(".level-controls").inert = el("items").inert = false;
    el("refresh").disabled = false;
    busy = false;
    count();
  }
};
el("all").onchange = () => { for (const box of choices) box.checked = el("all").checked; count(); };
for (const [key,label] of Object.entries(groups)) el("group").add(new Option(label,key));
for (const id of ["group","mode","level","top"]) el(id).onchange = () => preview();
el("refresh").onclick = refresh;
refresh();
