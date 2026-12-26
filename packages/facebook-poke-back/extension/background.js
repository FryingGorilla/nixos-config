const pokesUrl = "https://www.facebook.com/pokes/";
const alarmName = "check-facebook-pokes";
const checkMinutes = 15;
let running = false;

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
function isPokesPage(address) {
  const url = new URL(address);
  return url.origin === new URL(pokesUrl).origin && /^\/pokes\/?$/.test(url.pathname);
}

// Counts "poke back" markers in the page source without opening a tab. Returns
// null if the page could not be read, for example because of a login redirect.
async function countMarkers() {
  try {
    const response = await fetch(pokesUrl, { credentials: "include", cache: "no-store" });
    if (!response.ok || !isPokesPage(response.url)) return null;
    return (await response.text()).match(/poke[\s_-]*back/gi)?.length ?? 0;
  } catch {
    return null;
  }
}

// Facebook's markup is undocumented, so the marker count is only trusted after
// it has risen above the empty-page baseline for a poke that really existed.
// Until then a tab checks the page every time.
async function checkInBackground() {
  if (running) return;
  running = true;
  let open = false;
  try {
    const { baseline = null, confirmed = false } = await browser.storage.local.get();
    const markers = await countMarkers();
    const risen = markers !== null && baseline !== null && markers > baseline;
    const trusted = confirmed && markers !== null && baseline !== null;
    open = risen || !trusted;
  } finally {
    running = false;
  }
  if (open) await checkPokes();
}

// Compares what the source showed before the tab ran with what the tab found.
async function calibrate(before, result) {
  const { baseline = null, confirmed = false } = await browser.storage.local.get();
  const update = {};
  if (before !== null && baseline !== null && result.count > 0) update.confirmed = before > baseline;
  if (result.complete) {
    const after = await countMarkers();
    if (after !== null) {
      update.baseline = after;
      // Also learn from the first check, which has no earlier baseline.
      if (baseline === null && before !== null && result.count > 0) update.confirmed = before > after;
    }
  }
  await browser.storage.local.set({ confirmed, ...update });
}

// Returns the pokes in a tab. The tab's loading state is ignored, because Facebook
// can keep a page loading long after it is usable.
async function returnPokes(tabId) {
  const started = Date.now();
  let quietSince = started;
  let count = 0;
  let seen = false;
  while (Date.now() - started < 120_000) {
    await wait(1000);
    const tab = await browser.tabs.get(tabId);
    if (tab.url === "about:blank") continue;
    if (!isPokesPage(tab.url)) return { count, complete: false, reason: "Facebook opened another page. Check your login." };
    // Fails or never answers if the page reloads meanwhile; the next run goes on.
    const [injection] = await Promise.race([
      browser.scripting.executeScript({ target: { tabId }, files: ["poke-back.js"] }),
      wait(5000).then(() => []),
    ]).catch(() => []);
    const page = injection?.result;
    if (!page) continue;
    count += page.returned;
    if (page.stuck) return { count, complete: false, reason: "A Poke back button did not react." };
    if (!seen || page.returned || page.pending) quietSince = Date.now();
    seen = true;
    // An unfinished page gets longer, as its buttons may still be missing.
    if (Date.now() - quietSince > (page.loaded ? 5_000 : 20_000)) return { count, complete: true };
  }
  return { count, complete: false, reason: seen ? "The check took too long." : "The pokes page did not load." };
}

async function checkPokes() {
  if (running) return;
  running = true;
  let tabId;
  let badge = "!";
  let title = "Poke check failed. Click to try again.";
  try {
    const before = await countMarkers();
    const window = await browser.windows.getLastFocused({ windowTypes: ["normal"] });
    ({ id: tabId } = await browser.tabs.create({ windowId: window.id, url: pokesUrl, active: false }));
    await browser.action.setBadgeText({ text: "…" });
    const result = await returnPokes(tabId);
    badge = result.complete ? String(result.count) : "!";
    title = `Returned ${result.count} Facebook poke(s). ${result.reason ?? "Click to check again."}`;
    await calibrate(before, result);
  } catch (error) {
    console.warn("Facebook Poke Back check failed", error.message);
  } finally {
    if (tabId !== undefined) {
      // If the user took over the tab, leave it open.
      const tab = await browser.tabs.get(tabId).catch(() => null);
      if (tab && !tab.active) await browser.tabs.remove(tabId).catch(() => {});
    }
    running = false;
    await browser.action.setBadgeText({ text: badge });
    await browser.action.setTitle({ title });
  }
}

browser.action.onClicked.addListener(checkPokes);
browser.alarms.onAlarm.addListener(({ name }) => {
  if (name === alarmName) return checkInBackground();
});

async function scheduleChecks() {
  const alarm = await browser.alarms.get(alarmName);
  if (alarm?.periodInMinutes !== checkMinutes) {
    await browser.alarms.create(alarmName, { periodInMinutes: checkMinutes });
  }
}

browser.runtime.onStartup.addListener(scheduleChecks);
browser.runtime.onInstalled.addListener(scheduleChecks);
scheduleChecks().catch(console.error);
