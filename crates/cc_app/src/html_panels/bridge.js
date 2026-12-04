(() => {
  if (window.top !== window || window.constructcraft) return;
  const pending = new Map();
  const page = Array.from(crypto.getRandomValues(new Uint32Array(4)), value => value.toString(16)).join("-");
  let sequence = 0;
  const request = (method, command = "", args = {}) => new Promise((resolve, reject) => {
    const id = page + "-" + String(++sequence);
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error("ConstructCraft request timed out"));
    }, method === "run" ? 7260000 : 30000);
    pending.set(id, { resolve, reject, timer });
    window.ipc.postMessage(JSON.stringify({ id, method, command, args }));
  });
  window.__constructcraftReply = reply => {
    const task = pending.get(reply.id);
    if (!task) return;
    clearTimeout(task.timer);
    pending.delete(reply.id);
    if (reply.ok) task.resolve(reply.result);
    else task.reject(new Error(reply.error));
  };
  Object.defineProperty(window, "constructcraft", {
    value: Object.freeze({
      api: 1,
      run: (command, args = {}) => request("run", command, args),
      context: () => request("context"),
      open: command => request("open", command),
      close: () => request("close")
    })
  });
})();
