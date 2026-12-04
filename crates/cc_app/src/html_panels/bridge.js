(() => {
  if (window.top !== window || window.constructcraft) return;
  const pending = new Map();
  const page = Array.from(crypto.getRandomValues(new Uint32Array(4)), value => value.toString(16)).join("-");
  let sequence = 0;
  const timeout = (id, delay) => setTimeout(() => {
    const task = pending.get(id);
    pending.delete(id);
    task?.reject(new Error("ConstructCraft request timed out"));
  }, delay);
  const request = (method, command = "", args = {}) => new Promise((resolve, reject) => {
    if (pending.size >= 64) throw new Error("Too many pending ConstructCraft requests. Try again shortly.");
    const id = page + "-" + String(++sequence);
    // Serialize and validate before retaining callbacks or starting a timer.
    const message = JSON.stringify({ id, method, command, args });
    if (new TextEncoder().encode(message).length > 256 * 1024) {
      throw new Error("ConstructCraft panel message exceeds 256 KiB");
    }
    const timer = timeout(id, 30000);
    pending.set(id, { resolve, reject, timer, method, accepted: false });
    try {
      window.ipc.postMessage(message);
    } catch (error) {
      clearTimeout(timer);
      pending.delete(id);
      reject(error);
    }
  });
  window.__constructcraftReply = reply => {
    const task = pending.get(reply.id);
    if (!task) return;
    if (reply.accepted) {
      if (task.method === "run" && !task.accepted) {
        task.accepted = true;
        clearTimeout(task.timer);
        // External plugin tools can run for up to two hours after acceptance.
        task.timer = timeout(reply.id, 7260000);
      }
      return;
    }
    clearTimeout(task.timer);
    pending.delete(reply.id);
    if (reply.ok) task.resolve(reply.result);
    else task.reject(new Error(reply.error));
  };
  window.__constructcraftRejectAll = message => {
    for (const task of pending.values()) {
      clearTimeout(task.timer);
      task.reject(new Error(message));
    }
    pending.clear();
  };
  window.addEventListener("pagehide", () => window.__constructcraftRejectAll("ConstructCraft panel was closed or reloaded"));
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
