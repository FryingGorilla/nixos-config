(async () => {
  const onPokesPage = () => location.origin === "https://www.facebook.com"
    && ["/pokes", "/pokes/"].includes(location.pathname);
  const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  const clicked = new WeakSet();
  const deadline = Date.now() + 120_000;
  let count = 0;
  let quietSince = Date.now();

  function isPokeBack(button) {
    if (!(button instanceof HTMLElement) || button.matches(":disabled, [aria-disabled='true']")
        || button.closest("[hidden], [inert], [aria-hidden='true']") || !button.getClientRects().length) {
      return false;
    }
    return [button.getAttribute("aria-label"), button.innerText].some(
      (label) => label?.replace(/\s+/g, " ").trim().toLowerCase() === "poke back",
    );
  }

  while (onPokesPage() && Date.now() < deadline) {
    const buttons = Array.from(document.querySelectorAll("button, [role='button']")).filter(isPokeBack);
    const button = buttons.find((candidate) => !clicked.has(candidate));
    if (button) {
      clicked.add(button);
      button.click();
      await wait(750);
      const responseDeadline = Date.now() + 3_000;
      while (onPokesPage() && button.isConnected && isPokeBack(button) && Date.now() < responseDeadline) {
        await wait(250);
      }
      if (!onPokesPage() || (button.isConnected && isPokeBack(button))) return { count, complete: false };
      count++;
      quietSince = Date.now();
    } else {
      // Allow lazy-loaded incoming pokes to appear at the end of the list.
      window.scrollTo(0, document.scrollingElement?.scrollHeight ?? 0);
      if (Date.now() - quietSince > 5_000) return { count, complete: true };
      await wait(350);
    }
  }
  return { count, complete: false };
})();
