const facebook = /(^|\.)facebook\.com$/i.test(location.hostname);
const homeFeed = /^\/(?:home\.php|feeds?)?\/?$/i;
const reelPlayer = facebook
  ? /^\/(?:reels?|watch\/reels?|videos\/reels?|share\/r)(?:\/|$)/i
  : /^\/reels?(?:\/|$)/i;
const playerContent = 'main, [role="main"], [role="dialog"]';

function updatePage() {
  const isFeed = facebook && homeFeed.test(location.pathname);
  const isReel = reelPlayer.test(location.pathname);
  document.documentElement?.toggleAttribute("data-social-feed-blocker-home", isFeed);
  document.documentElement?.toggleAttribute("data-social-feed-blocker-reels", isReel);
  if (isReel) {
    for (const media of document.querySelectorAll("video, audio")) {
      if (media.closest(playerContent)) media.pause();
    }
  }
}

// Meta routes between screens without a document reload.
window.navigation?.addEventListener("currententrychange", updatePage);
window.addEventListener("pageshow", updatePage);
document.addEventListener("DOMContentLoaded", updatePage, { once: true });
document.addEventListener("play", ({ target }) => {
  if (target instanceof HTMLMediaElement && reelPlayer.test(location.pathname) && target.closest(playerContent)) {
    target.pause();
  }
}, true);
updatePage();
