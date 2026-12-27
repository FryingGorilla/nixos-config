"""Opens pages that scripts build, with Chromium's interface for programs."""
import json, os, select, signal, subprocess, tempfile, time

# The page as it is by then, with the parts that its components keep to themselves.
PAGE = """(() => {
  const roots = []
  const walk = (at) => at.querySelectorAll('*').forEach((e) => e.shadowRoot && (roots.push(e.shadowRoot), walk(e.shadowRoot)))
  walk(document)
  // A page can have led to another one, and its links count from there.
  return `<base href="${document.baseURI.split(/[?#]/)[0]}">` + document.documentElement.getHTML({ shadowRoots: roots })
})()"""
# Requests that bring no text, or whose end Chromium reports elsewhere, as for frames and workers.
UNSEEN = {"Document", "Image", "Media", "Font", "Ping", "WebSocket", "EventSource", "Prefetch"}

def built(url, limit=15):
    (hers, mine), (ours, theirs) = os.pipe(), os.pipe()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        command = ["chromium", "--headless", "--disable-gpu", "--remote-debugging-pipe", f"--user-data-dir={profile}", "--no-first-run",
                   "--blink-settings=imagesEnabled=false", "about:blank"]
        # Chromium listens on file 3 and answers on file 4.
        run = subprocess.Popen(["sh", "-c", f'exec "$@" 3<&{hers} 4>&{theirs}', "sh", *command], pass_fds=(hers, theirs), start_new_session=True,
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.close(hers); os.close(theirs)
        end, number, rest, session = time.time() + limit, 0, b"", {}
        def say(method, **what):
            nonlocal number; number += 1
            os.write(mine, json.dumps({"id": number, "method": method, "params": what, **session}).encode() + b"\0")
            return number
        def hear(until):
            """Its messages, and None whenever there is none for a moment."""
            nonlocal rest
            while True:
                while b"\0" in rest: message, rest = rest.split(b"\0", 1); yield json.loads(message)
                if (left := until - time.time()) <= 0: return
                if not select.select([ours], [], [], min(left, .1))[0]: yield None; continue
                if not (more := os.read(ours, 1 << 20)): return
                rest += more
        def answer(asked, until):
            for message in hear(until):
                if message and message.get("id") == asked: return message.get("result") or {}
            raise TimeoutError("Chromium doesn't answer")
        try:
            target = answer(say("Target.createTarget", url="about:blank"), end)["targetId"]
            session = {"sessionId": answer(say("Target.attachToTarget", targetId=target, flatten=True), end)["sessionId"]}
            say("Page.enable"); say("Network.enable"); say("Page.navigate", url=url)
            waiting, loaded, quiet, asked, size = set(), False, time.time(), None, None
            for message in hear(end):
                kind, what = (message.get("method"), message.get("params", {})) if message else (None, {})
                busy = kind == "Network.dataReceived"
                if kind == "Network.requestWillBeSent" and what.get("type") not in UNSEEN and what["request"]["url"].startswith("http"): waiting.add(what["requestId"]); busy = True
                elif kind in ("Network.loadingFinished", "Network.loadingFailed") and what["requestId"] in waiting: waiting.discard(what["requestId"]); busy = True
                elif kind == "Page.loadEventFired": loaded = busy = True
                elif kind == "Page.javascriptDialogOpening": say("Page.handleJavaScriptDialog", accept=False)
                elif asked and message and message.get("id") == asked: size, asked = message.get("result", {}).get("result", {}).get("value") or 0, None
                if busy: quiet, size = time.time(), None
                if not loaded or time.time() - quiet < 1 or asked: continue
                # A page that is still at work answers later. One without text may only be slow, as on a computer with much to do.
                if size is None: asked = say("Runtime.evaluate", expression="document.body?.innerText.length", returnByValue=True)
                # Some pages keep a connection open for as long as they are shown.
                elif time.time() - quiet > (3 if waiting or size < 400 else 1): break
            return answer(say("Runtime.evaluate", expression=PAGE, returnByValue=True), time.time() + 5)["result"].get("value") or ""
        finally:
            os.close(mine); os.close(ours)
            try: os.killpg(run.pid, signal.SIGKILL)
            except ProcessLookupError: pass
            run.wait()
