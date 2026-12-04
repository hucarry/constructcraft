if (!window.bridgeTestsStarted) {
  window.bridgeTestsStarted = true;
  (async () => {
    const sandbox = { ipc: { postMessage() {} }, addEventListener() {} };
    sandbox.top = sandbox;
    ((window) => {
      BRIDGE_SOURCE
    })(sandbox);
    const api = sandbox.constructcraft;
    const check = (condition, message) => { if (!condition) throw new Error(message); };
    const rejects = async (promise, text) => {
      try { await promise; } catch (error) {
        check(error.message.includes(text), error.message);
        return;
      }
      throw new Error("Expected rejection containing " + text);
    };
    const cycle = {};
    cycle.self = cycle;
    for (let index = 0; index < 80; index++) {
      await rejects(api.run("echo", cycle), "circular");
    }
    await rejects(api.run("echo", {text: "水".repeat(90000)}), "256 KiB");
    const send = sandbox.ipc.postMessage;
    try {
      sandbox.ipc.postMessage = () => { throw new Error("simulated send failure"); };
      for (let index = 0; index < 80; index++) {
        await rejects(api.context(), "simulated send failure");
      }
      const sent = [];
      sandbox.ipc.postMessage = message => sent.push(JSON.parse(message));
      const waiting = Array.from({length: 64}, () => api.context());
      await rejects(api.context(), "Too many pending");
      for (const request of sent) sandbox.__constructcraftReply({id: request.id, ok: true, result: "ok"});
      await Promise.all(waiting);
      let settled = false;
      const running = api.run("echo", {}).then(value => { settled = true; return value; });
      const last = sent.at(-1);
      sandbox.__constructcraftReply({id: last.id, accepted: true});
      await Promise.resolve();
      check(!settled, "acceptance must wait for command completion");
      sandbox.__constructcraftReply({id: last.id, ok: true, result: "finished"});
      check(await running === "finished", "command result was lost");
    } finally {
      sandbox.ipc.postMessage = send;
      sandbox.__constructcraftRejectAll("test finished");
    }
    await constructcraft.context();
    window.ipc.postMessage(JSON.stringify({id: "bridge-checked", method: "context"}));
  })().catch(error => window.ipc.postMessage(JSON.stringify({id: "test-error", method: error.message})));
}
