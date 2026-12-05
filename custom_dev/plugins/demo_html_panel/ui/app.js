const api = window.constructcraft;
const statusEl = document.querySelector("#status");
const countEl = document.querySelector("#wall-count");
const listEl = document.querySelector("#wall-list");

function setStatus(msg, isError = false) {
  statusEl.textContent = msg;
  statusEl.classList.toggle("error", isError);
}

async function refreshWalls() {
  try {
    const res = await api.run("list_walls", {});
    countEl.textContent = String(res.count ?? 0);
    listEl.textContent = JSON.stringify(res.items ?? [], null, 2);
    setStatus("已刷新模型墙体列表");
  } catch (err) {
    setStatus("查询失败: " + err.message, true);
  }
}

document.querySelector("#btn-refresh").onclick = refreshWalls;

document.querySelector("#btn-create").onclick = async () => {
  try {
    const payload = {
      x1: Number(document.querySelector("#x1").value),
      y1: Number(document.querySelector("#y1").value),
      x2: Number(document.querySelector("#x2").value),
      y2: Number(document.querySelector("#y2").value),
      height: Number(document.querySelector("#height").value),
    };
    const res = await api.run("create_wall", payload);
    setStatus("创建成功，墙体 ID = " + res.id);
    await refreshWalls();
  } catch (err) {
    setStatus("创建失败: " + err.message, true);
  }
};

refreshWalls();
