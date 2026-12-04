(() => {
  if (window.top !== window) return;
  const controls = () => {
    const counts = new Map();
    return Array.from(document.querySelectorAll("input, textarea, select, details")).flatMap(element => {
      if (["password", "file", "hidden", "submit", "button", "reset"].includes(element.type)
          || element.closest('[data-cc-persist="off"]')) return [];
      const identity = element.id ? "id:" + element.id
        : element.dataset.key ? "key:" + element.dataset.key
        : element.name ? "name:" + element.name : "";
      if (!identity) return [];
      const occurrence = counts.get(identity) || 0;
      counts.set(identity, occurrence + 1);
      return [{ element, key: identity + ":" + occurrence, type: element.tagName + ":" + (element.type || "") }];
    });
  };
  window.__constructcraftCaptureState = () => {
    const fields = controls().map(({ element, key, type }) => ({
      key, type,
      value: ["checkbox", "radio"].includes(element.type) ? undefined : element.value,
      checked: element.checked,
      open: element.open,
      selected: element.tagName === "SELECT" ? Array.from(element.selectedOptions, option => option.value) : undefined,
      focused: element === document.activeElement,
      start: element.selectionStart,
      end: element.selectionEnd
    }));
    return { fields, x: window.scrollX, y: window.scrollY };
  };
  window.__constructcraftRestoreState = state => {
    const restore = () => {
      if (!Array.isArray(state?.fields)) return;
      const saved = new Map(state.fields.map(field => [field.key, field]));
      for (const { element, key, type } of controls()) {
        const field = saved.get(key);
        if (!field || field.type !== type) continue;
        if (element.tagName === "SELECT" && Array.isArray(field.selected)) {
          const available = Array.from(element.options).filter(option => field.selected.includes(option.value));
          if (available.length) {
            for (const option of element.options) option.selected = available.includes(option);
          }
        } else if (typeof field.value === "string") {
          element.value = field.value;
        }
        if (typeof field.checked === "boolean") element.checked = field.checked;
        if (typeof field.open === "boolean") element.open = field.open;
        if (field.focused) {
          element.focus({ preventScroll: true });
          if (typeof field.start === "number" && typeof field.end === "number") {
            element.setSelectionRange(field.start, field.end);
          }
        }
      }
      requestAnimationFrame(() => window.scrollTo(Number(state.x) || 0, Number(state.y) || 0));
      window.dispatchEvent(new Event("constructcraft:restored"));
    };
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", restore, { once: true });
    else restore();
  };
})();
