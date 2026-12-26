// Runs about once a second while the pokes page is open. Each run is short, so a
// reload of the page or a suspended background script cannot lose the check.
(() => {
  // Survives between runs, but not a reload.
  const state = globalThis.pokeBackState ??= { clicked: new Map() };

  function isPokeBack(button) {
    if (!(button instanceof HTMLElement) || button.matches(":disabled, [aria-disabled='true']")
        || button.closest("[hidden], [inert], [aria-hidden='true']") || !button.getClientRects().length) {
      return false;
    }
    return [button.getAttribute("aria-label"), button.innerText].some(
      (label) => label?.replace(/\s+/g, " ").trim().toLowerCase() === "poke back",
    );
  }

  // A poke counts as returned once its button is gone or has changed.
  let returned = 0;
  for (const button of state.clicked.keys()) {
    if (button.isConnected && isPokeBack(button)) continue;
    state.clicked.delete(button);
    returned++;
  }

  // One click at a time. A button that did not react is not clicked again.
  if (!state.clicked.size) {
    const button = Array.from(document.querySelectorAll("button, [role='button']")).find(isPokeBack);
    if (button) {
      state.clicked.set(button, Date.now());
      button.click();
    } else {
      // Allow lazy-loaded incoming pokes to appear at the end of the list.
      window.scrollTo(0, document.scrollingElement?.scrollHeight ?? 0);
    }
  }
  const waited = Math.max(0, ...Array.from(state.clicked.values(), (time) => Date.now() - time));
  return { returned, pending: state.clicked.size > 0, stuck: waited > 10_000, loaded: document.readyState === "complete" };
})();
