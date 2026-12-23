const pokesUrl = "https://www.facebook.com/pokes/";
const alarmName = "check-facebook-pokes";
const fallbackInterval = 60 * 60 * 1000;
let running = false;

// Counts "poke back" markers in the page source without opening a tab. Returns
// null if the page could not be read, for example because of a login redirect.
async function countMarkers() {
  try {
    const response = await fetch(pokesUrl, { credentials: "include", cache: "no-store" });
    const url = new URL(response.url);
    if (!response.ok || url.origin !== new URL(pokesUrl).origin
        || !["/pokes", "/pokes/"].includes(url.pathname)) return null;
    return (await response.text()).match(/poke[\s_-]*back/gi)?.length ?? 0;
  } catch {
    return null;
  }
}

// Facebook's markup is undocumented, so the marker count is only trusted after
// it has risen above the empty-page baseline for a poke that really existed.
// Until then a tab still checks the page, at most once an hour.
async function checkInBackground() {
  if (running) return;
  running = true;
  let open = false;
  try {
    const { baseline = null, confirmed = false, lastTabCheck = 0 } = await browser.storage.local.get();
    const markers = await countMarkers();
    const risen = markers !== null && baseline !== null && markers > baseline;
    const trusted = confirmed && markers !== null && baseline !== null;
    open = risen || (!trusted && Date.now() - lastTabCheck >= fallbackInterval);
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

async function checkPokes() {
  if (running) return;
  running = true;
  let tabId;
  let badge = "!";
  let title = "Poke check could not finish. Check your Facebook login.";
  try {
    await browser.storage.local.set({ lastTabCheck: Date.now() });
    const before = await countMarkers();
    const window = await browser.windows.getLastFocused({ windowTypes: ["normal"] });
    ({ id: tabId } = await browser.tabs.create({ windowId: window.id, url: pokesUrl, active: false }));
    await browser.action.setBadgeText({ text: "…" });
    for (let attempt = 0; attempt < 30; attempt++) {
      const tab = await browser.tabs.get(tabId);
      if (tab.status === "complete" && tab.url !== "about:blank") {
        const url = new URL(tab.url);
        if (url.origin !== new URL(pokesUrl).origin || !["/pokes", "/pokes/"].includes(url.pathname)) break;
        const [{ result }] = await browser.scripting.executeScript({
          target: { tabId },
          files: ["poke-back.js"],
        });
        if (result) {
          badge = result.complete ? String(result.count) : "!";
          title = result.complete
            ? `Returned ${result.count} Facebook poke(s). Click to check again.`
            : `Returned ${result.count} Facebook poke(s) before the check stopped.`;
          await calibrate(before, result);
        }
        break;
      }
      await new Promise((resolve) => setTimeout(resolve, 750));
    }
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
  if (alarm?.periodInMinutes !== 5) {
    await browser.alarms.create(alarmName, { periodInMinutes: 5 });
  }
}

browser.runtime.onStartup.addListener(scheduleChecks);
browser.runtime.onInstalled.addListener(scheduleChecks);
scheduleChecks().catch(console.error);
