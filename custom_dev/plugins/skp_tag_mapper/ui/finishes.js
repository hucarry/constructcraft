const refresh = document.getElementById("refresh");
const statusText = document.getElementById("status");
const totals = document.getElementById("totals");
const items = document.getElementById("items");
const format = new Intl.NumberFormat("zh-CN", {maximumFractionDigits: 6});
function quantity(row) {
  return format.format(row.quantity) + " " + row.unit;
}
function appendRow(body, values) {
  const tr = body.insertRow();
  for (const value of values) tr.insertCell().textContent = value;
}
async function calculate() {
  refresh.disabled = true;
  try {
    const report = await window.constructcraft.run("finish_quantities", {});
    totals.replaceChildren();
    items.replaceChildren();
    for (const row of Object.values(report.totals)) appendRow(totals, [row.category, row.count, quantity(row)]);
    for (const row of [...report.items, ...report.review]) {
      appendRow(items, [row.id, row.level, row.category, row.name, row.reason || quantity(row)]);
    }
    statusText.textContent = report.items.length || report.review.length
      ? "已计量 " + report.items.length + " 个，待核对 " + report.review.length + " 个"
      : "工程中还没有通过 SU 联动同步的装修面层或踢脚线。";
  } catch (error) {
    totals.replaceChildren();
    items.replaceChildren();
    statusText.textContent = error.message;
  } finally {
    refresh.disabled = false;
  }
}
refresh.onclick = calculate;
calculate();
