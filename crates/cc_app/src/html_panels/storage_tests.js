if (!window.storageTestsStarted) {
  window.storageTestsStarted = true;
  try {
  (() => {
    const check = (condition, message) => { if (!condition) throw new Error(message); };
    const initialize = () => {
      APP_SOURCE
    };
    for (const value of ["null", "[]", "5", "true", '"text"', "{broken", '{"tab":"constructor"}',
      '{"tab":"water","water":{"route":999,"enabled":null,"rows":[null,2]}}']) {
      localStorage.setItem("service-points-v1", value);
      initialize();
      check(document.querySelectorAll("#groups .group").length === 2, "corrupt storage broke rendering");
      check(document.querySelector("#route").selectedIndex === 0, "invalid route was retained");
    }
    localStorage.setItem("service-points-v1", JSON.stringify({tab: "water", water: {route: 2, enabled: [false], rows: [[false]]}}));
    initialize();
    check(document.querySelector("#route").selectedIndex === 2, "valid route was lost");
    check(!document.querySelector('.group-head input').checked, "valid disabled group was lost");
    check(!document.querySelector('tbody input').checked, "valid disabled row was lost");
    const get = Storage.prototype.getItem;
    const set = Storage.prototype.setItem;
    try {
      Storage.prototype.getItem = () => { throw new Error("unavailable storage"); };
      Storage.prototype.setItem = () => { throw new Error("full storage"); };
      initialize();
      document.querySelector('[data-tab="power"]').click();
      check(document.querySelector('[data-tab="power"]').getAttribute("aria-selected") === "true", "storage failure blocked interaction");
      check(document.querySelector("#response").textContent.includes("无法保存"), "storage error was hidden");
    } finally {
      Storage.prototype.getItem = get;
      Storage.prototype.setItem = set;
      localStorage.removeItem("service-points-v1");
      initialize();
    }
    window.ipc.postMessage(JSON.stringify({id: "storage-checked", method: "context"}));
  })();
  } catch (error) {
    window.ipc.postMessage(JSON.stringify({id: "test-error", method: error.message}));
  }
}
