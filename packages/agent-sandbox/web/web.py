"""web search QUESTION [-q KEYWORDS]...            the best passages from three search engines at once
web open ADDRESS [--line N | --find TEXT]       a page as text, with line numbers
web code TEXT [--also TEXT] [--language L] [--repo OWNER/NAME]  where a piece of code is in public repositories
web save ADDRESS... --into FOLDER [--follow N]  whole pages as files, and N pages below them

Made after the browser that OpenAI publishes for its open models: search, open, find. The engines
are made for programs and may be used without an account. Each has its own index, so together
they find more than one alone, and a page that several of them return is probably a good one.
"""
import argparse, collections, concurrent.futures, contextlib, fcntl, hashlib, html, http.client, io, itertools, json, math
import os, queue, re, shutil, signal, sys, textwrap, threading, time
import urllib.error, urllib.parse, urllib.robotparser
from pathlib import Path
from common import Problem, get, request

CACHE = Path("/tmp/web")
RESULTS = 8       # pages in the answer to a search
SEARCH = 6000     # characters in it; 4,000 were enough for every answer that the engines had, in 60 questions
VIEW = 6000       # characters of a page at a time
REFUSED = {401, 402, 403, 406, 429, 451, 999}


# --- Searching

def tool(url, name, arguments, timeout=15):
    """Calls a tool of an MCP server."""
    call = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments}}
    with request(url, call, {"Accept": "application/json, text/event-stream"}, timeout) as answer: text = answer.read().decode()
    for line in [l[5:] for l in text.splitlines() if l.startswith("data:")] or [text]:
        found = json.loads(line)
        if "error" in found: raise Problem(found["error"].get("message", "error"))
        if "result" in found:
            said = "\n".join(c.get("text", "") for c in found["result"]["content"])
            if found["result"].get("isError"): raise Problem(said)
            return said
    raise Problem("empty answer")

def exa(question, queries):
    # It takes only a question, so a site that every search names has to be in there.
    sites = {tuple(re.findall(r"site:\S+", q)) for q in queries}
    if len(sites) == 1: question = " ".join([question, *sites.pop()])
    said = tool("https://mcp.exa.ai/mcp", "web_search_exa", {"query": question, "objective": question, "numResults": RESULTS})
    form = r"Title: (.*?)\nURL: (\S+)\nPublished: (\S*).*?\n(?:Highlights|Text):?\n?(.*)"
    pages = [re.match(form, block, re.S) for block in re.split(r"\n+---\n+(?=Title: )", said)]
    return [(p[1], p[2], p[3].replace("N/A", "")[:10], p[4]) for p in pages if p]

def parallel(question, queries):
    said = tool("https://search.parallel.ai/mcp", "web_search", {"objective": question, "search_queries": queries})
    return [(p.get("title"), p["url"], p.get("publish_date"), "\n\n".join(p.get("excerpts") or [])) for p in json.loads(said)["results"]]

def keenable(question, queries):
    def one(query):
        body = {"query": query, "objective": question[:1000], "max_results": RESULTS, "snippet_max_length": 1500}
        with request("https://api.keenable.ai/v1/search/public", body, {"X-Keenable-Title": "sec-web"}) as answer:
            return [(p.get("title"), p["url"], (p.get("published_at") or "")[:10], p.get("snippet") or "") for p in json.load(answer)["results"]]
    with concurrent.futures.ThreadPoolExecutor() as pool: lists = list(pool.map(one, queries))
    return [page for rank in range(RESULTS) for pages in lists for page in pages[rank:rank + 1]]

ENGINES = {"Exa": exa, "Parallel": parallel, "Keenable": keenable}

def ask(name, question, queries):
    """The pages of one engine. It gets one search at a time, and a rest after it refuses twice."""
    rest = CACHE / f"rest-{name}"
    with open(CACHE / f"turn-{name}", "w") as turn:
        fcntl.flock(turn, fcntl.LOCK_EX)
        for wait in (1.5, 0):
            if rest.exists() and time.time() < float(rest.read_text() or 0): raise Problem("busy, has a short rest")
            try: return ENGINES[name](question, queries)
            except (urllib.error.HTTPError, Problem) as error:
                if getattr(error, "code", 0) != 429 and "limit" not in str(error).lower(): raise Problem(str(error)[:120])
                after = error.headers.get("Retry-After") or "" if isinstance(error, urllib.error.HTTPError) else ""
                if wait and not (after.isdigit() and int(after) > 2): time.sleep(wait); continue
                rest.write_text(str(time.time() + (int(after) if after.isdigit() else 60)))
                raise Problem("too many searches at the moment")
            except OSError as error: raise Problem(f"no connection: {getattr(error, 'reason', error)}")
            except (ValueError, KeyError, TypeError): raise Problem("unreadable answer")

def same(url):
    """One spelling for the addresses of a page."""
    parts = urllib.parse.urlsplit(url)
    host = re.sub(r"^(www|m|amp)\.", "", parts.netloc.lower()).replace(".m.wikipedia.", ".wikipedia.")
    query = "&".join(p for p in parts.query.split("&") if p and not p.startswith(("utm_", "ref=", "fbclid", "gclid", ":~:")))
    return host + re.sub("//+", "/", urllib.parse.unquote(parts.path)).rstrip("/") + (f"?{query}" if query else "")

COMMON = set("""a an and are as at be been by can could did do does for from had has have he her his how i in into is it
its of on or she should so than that the their them then there these they this to was we were what when where which who
whom whose why will with would you your""".split())

def words(text):
    found = re.findall(r"\w+", text.lower())
    return [w[:-1] if len(w) > 3 and w.endswith("s") and not w.endswith("ss") else w for w in found if w not in COMMON]

def pieces(text, size=600):
    """Splits a text into passages at empty lines, or else at the ends of lines and sentences."""
    text = re.sub(r"\n[ \t]*(\.\.\.|…|\[\.\.\.\])[ \t]*(?=\n|$)", "\n\n", html.unescape(text or ""))
    passage = ""
    for part in re.split(r"\n\s*\n", text):
        while part := part.strip():
            if len(part) > 1.5 * size:
                cut = max(part.rfind("\n", size // 2, size), part.rfind(". ", size // 2, size) + 1)
                part, rest = part[:cut if cut > 0 else size], part[cut if cut > 0 else size:]
            else: rest = ""
            if passage and len(passage) + len(part) > size: yield passage; passage = ""
            passage += ("\n\n" if passage else "") + part.strip()
            part = rest
    if passage: yield passage

def scores(passages, wanted):
    """How well each passage fits the words, as BM25 does it: rare words count more than frequent ones."""
    split = [collections.Counter(words(p)) for p in passages]
    average = sum(map(sum, (c.values() for c in split))) / max(1, len(split)) or 1
    rare = {w: math.log(1 + len(split) / (1 + sum(w in c for c in split))) for w in set(wanted)}
    return [sum(rare[w] * c[w] * 2.2 / (c[w] + 1.2 * (.25 + .75 * sum(c.values()) / average)) for w in rare if c[w]) for c in split]

def merge(lists, wanted, budget=SEARCH):
    """The best pages of all lists, each with the passages that fit the question best."""
    pages = {}
    for name, found in lists.items():
        seen = set()
        for title, url, date, text in found:
            page = pages.setdefault(same(url), {"title": title, "url": url, "date": date, "by": [], "points": 0, "text": []})
            page["text"] += pieces(text)
            if same(url) in seen: continue
            seen.add(same(url))
            page["points"] += 1 / (10 + len(seen)); page["by"].append(name)
            page["title"] = page["title"] or title; page["date"] = page["date"] or date
    passages = [(page, i, text) for page in pages.values() for i, text in enumerate(page["text"])]
    fit = scores([f"{page['title']} {text}" for page, i, text in passages], wanted)
    top, most = max(fit, default=0) or 1, max((p["points"] for p in pages.values()), default=1)
    for (page, i, text), score in zip(passages, fit): page.setdefault("fit", {})[i] = score / top
    for page in pages.values(): page["rank"] = page["points"] / most + max(page.get("fit", {0: 0}).values())
    best = sorted(pages.values(), key=lambda p: -p["rank"])[:RESULTS]
    # Every page may show its best passage; the rest of the room goes to whatever fits best.
    order = sorted(((page.get("fit", {}).get(i, 0) + (1 if i == max(page["fit"], key=page["fit"].get) else 0) + page["rank"] / 4, n, i)
                    for n, page in enumerate(best) for i in range(len(page["text"]))), reverse=True)
    shown, room = [collections.OrderedDict() for page in best], budget - 150 * len(best)
    def repeats(some, others): return some and len(some & set().union(*others)) > .6 * len(some)
    for score, n, i in order:
        text = best[n]["text"][i]
        phrases = {tuple(p) for p in zip(*(words(text)[k:] for k in range(4)))}
        if len(text) > room or repeats(phrases, [s for one in shown for s in one.values()]): continue
        # The engines cut the same page in different ways, so a longer passage may contain a shorter one.
        for old in [k for k, had in shown[n].items() if repeats(had, [phrases])]:
            room += len(best[n]["text"][old]); del shown[n][old]
        shown[n][i] = phrases; room -= len(text)
    return [{**page, "text": [page["text"][i] for i in sorted(shown[n])]} for n, page in enumerate(best)]

def search(question, queries):
    queries = list(dict.fromkeys(q.strip() for q in queries if q.strip()))[:4] or [question]
    CACHE.mkdir(exist_ok=True)
    lists, answers, end = {}, queue.SimpleQueue(), time.time() + 20
    problems = dict.fromkeys(ENGINES, "too slow")
    def work(name):
        try: answers.put((name, ask(name, question, queries), None))
        except Exception as error: answers.put((name, None, str(error)[:120]))
    for name in ENGINES: threading.Thread(target=work, args=(name,), daemon=True).start()
    for name in ENGINES:
        try: name, pages, problem = answers.get(timeout=max(0, end - time.time()))
        except queue.Empty: break
        if problem: problems[name] = problem; continue
        lists[name] = pages; del problems[name]
        end = min(end, time.time() + 3)  # a slow engine must not slow down every search
    if not lists: raise Problem("No search engine answered. This does NOT mean that nothing exists. Wait a minute and try again.\n"
                                + "\n".join(f"{n}: {p}" for n, p in problems.items()))
    pages = merge(lists, words(" ".join([question, *queries])))
    if not pages: raise Problem("Nothing found. Try fewer, simpler or different words.")
    for n, page in enumerate(pages, 1):
        date = f", {page['date'][:10]}" if page["date"] else ""
        print(f"[{n}] {' '.join((page['title'] or 'no title').split())[:150]}{date} (found by {len(page['by'])} of {len(lists)})\n{page['url']}")
        print("\n...\n".join(page["text"]), end="\n\n")
    if problems: print("Did not answer: " + "; ".join(f"{n} ({p})" for n, p in problems.items()))
    print("Not answered? Search again with other words, or open a page.")


# --- Searching in source code

def together(url, one, other):
    """How many lines are between two texts in a file on GitHub where they are closest, and the lines around them."""
    for form, plain in PLAIN: url = re.sub(form, plain, url)
    file = get(url, timeout=6)[0].decode("utf-8", "replace"); lines = file.split("\n")
    places = [[file.count("\n", 0, found.start()) for found in itertools.islice(re.finditer(some, file), 200)] for some in (one, other)]
    first, last = sorted(min(itertools.product(*places), key=lambda pair: abs(pair[0] - pair[1])))
    parts = [(first, last)] if last - first < 9 else [(first, first), (last, last)]
    return last - first, [(max(0, start - 3) + 1, "\n".join(lines[max(0, start - 3):end + 6])) for start, end in parts]

def code(text, also, repo, path, language, regex):
    """Where a piece of code is in the public repositories on GitHub, as grep.app knows them."""
    def expression(some, ready):
        # grep.app doesn't understand "\-" from re.escape, and misses some expressions with a plain space.
        return (some if ready else re.sub(r"[\\.+*?()|\[\]{}^$]", r"\\\g<0>", some)).replace(" ", r"\s+")
    if also:
        one, other = expression(text, regex), expression(also, False)
        text, regex = f"(?s){one}.*{other}|{other}.*{one}", True
    elif regex: text = expression(text, True)
    wanted = {"query": text, "useRegexp": regex, "repo": repo, "path": path, "language": language and [language]}
    CACHE.mkdir(exist_ok=True)
    with open(CACHE / "turn-code", "w") as turn:
        fcntl.flock(turn, fcntl.LOCK_EX)
        for wait in (1, 3, 6, 0):
            # It answers within a second, or not at all. Then it helps to ask again.
            try: said = tool("https://mcp.grep.app", "searchGitHub", {k: v for k, v in wanted.items() if v}, 4); break
            except (OSError, Problem) as error:
                if not re.search(r"Too Many|HTTP Error (429|5)|timed out", str(error)): raise Problem(f"The code search says: {str(error)[:300]}")
                if not wait: raise Problem("The code search is busy, or this is too much for it. Rarer words, a language or a repository make it easier.")
                time.sleep(wait)
    files = re.findall(r"Repository: (\S+)\nPath: ([^\n]+)\nURL: (\S+)\n.*?Snippets:\n(.*?)(?=\n+Repository: |\Z)", said, re.S)
    if not files: raise Problem(f"{said.strip()[:300]} It looks for the exact text. Try a shorter piece of code, or another language or repository.")
    files = [(repo, path, url, re.findall(r"--- Snippet \d+ \(Line (\d+)\) ---\n(.*?)(?=\n+--- Snippet |\Z)", snippets, re.S)[:2]) for repo, path, url, snippets in files]
    if also:
        def closer(file):
            try: apart, parts = together(file[2], one, other); return apart, (*file[:3], parts)
            except (OSError, ValueError, re.error) as error:
                # grep.app knows an older state of some files.
                old = " (by now changed or gone)" if isinstance(error, ValueError) or getattr(error, "code", 0) == 404 else ""
                return 1 << 30, (file[0], file[1] + old, *file[2:])
        with concurrent.futures.ThreadPoolExecutor(10) as pool: files = [file for _, file in sorted(pool.map(closer, files), key=lambda found: found[0])]
    room = VIEW
    for n, (repo, path, url, parts) in enumerate(files, 1):
        block = f"[{n}] {repo}: {path}\n{url}\n" + "\n".join(f"line {line}:\n{textwrap.dedent(some).strip(chr(10))[:900].rstrip()}" for line, some in parts) + "\n"
        if (room := room - len(block)) < 0 and n > 1: print(f"({len(files) - n + 1} more files)"); break
        print(block)


# --- Reading

GUARD = r"captcha|you.{1,5}(are )?(a )?human|human verification|not a (ro)?bot|unusual traffic|enable javascript and cookies|just a moment"

# Addresses that have the same without the page around it.
PLAIN = [
    (r"^https?://github\.com/([^/]+/[^/]+)/blob/", r"https://raw.githubusercontent.com/\1/"),
    (r"^(https?://github\.com/[^/]+/[^/]+/commit/\w+)/?$", r"\1.patch"),
    (r"^(https?://github\.com/[^/]+/[^/]+/pull/\d+)/(files|changes)\b.*", r"\1.diff"),
    (r"^(https?://[^/]*gitlab[^/]*/.+)/-/blob/", r"\1/-/raw/"),
    # The details of an option, which otherwise need a click.
    (r"(https://search\.nixos\.org/options\?(?!.*show=)(?:.*&)?query=([^&\s]+\.[^&\s]+))", r"\1&show=option%3A\2"),
]

def refusal(url, how):
    return Problem(f"{urllib.parse.urlsplit(url).netloc} refuses programs ({how}). Use what the search showed of it, or another page.")

def download(url, markdown=True):
    """The page as the site sends it to programs. Many manuals have it as Markdown, which leaves nothing out."""
    for attempt in range(2):
        try: return get(url, {"Accept": ("text/markdown," if markdown else "") + "text/html;q=0.9,application/pdf;q=0.9,text/*;q=0.8,*/*;q=0.5"})
        except urllib.error.HTTPError as error:
            # Some sites say after how many seconds the next request is welcome.
            wait = error.headers.get("Retry-After") or ""
            if attempt or error.code not in (429, 503) or not wait.isdigit() or int(wait) > 15: raise
            time.sleep(int(wait))

def decoded(body, charset):
    try: return body.decode(charset or "utf-8", "replace")
    except LookupError: return body.decode("utf-8", "replace")

def readable(page, url, charset=None):
    """The text of a web page, where its links go, and all of its text including the menus."""
    from reader import read
    text, links, everything = read(page, url, charset)
    if len(text) < 1000 and re.search(GUARD, text or everything[:1000], re.I): raise refusal(url, "asks for a human")
    return text, links, everything

def scripted(url):
    """The same from Chromium, for pages that scripts build. Two at a time have to be enough, for the memory."""
    from browser import built
    with open(CACHE / f"browser-{os.getpid() % 2}", "w") as turn:
        fcntl.flock(turn, fcntl.LOCK_EX)
        try: return readable(built(url), url)
        except (OSError, ValueError, KeyError): return "", {}, ""

def fetch(url):
    """What readable() says about any address, and whether scripts could add something to it."""
    import sites
    from reader import from_markdown
    for form, plain in PLAIN: url = re.sub(form, plain, url)
    host = urllib.parse.urlsplit(url).netloc
    try:
        said, busy = sites.ask(url)
        if said: return said, {}, "", False
        body, about, url = download(url)
        if posts := sites.forum(url, about, body): return posts, {}, "", False
        kind, charset = about.get_content_type(), about.get_content_charset()
        if kind == "text/markdown":
            text, links, only = from_markdown(decoded(body, charset), url)
            # Some sites convert the whole page with its menus, or list only the parts of it.
            if only > .3 or len(text) < 1500: body, about, url = download(url, markdown=False); kind, charset = about.get_content_type(), about.get_content_charset()
            if kind == "text/markdown": return text, links, "", False
    except urllib.error.HTTPError as error:
        if error.code in REFUSED or re.search(GUARD.encode(), error.read(100_000), re.I): raise refusal(url, f"HTTP {error.code}")
        if error.code in (404, 410): raise Problem(f"There is no such page (HTTP {error.code}). Don't guess addresses, search for the page.")
        raise Problem(f"{host} has a problem (HTTP {error.code}). Try another page.")
    except (OSError, ValueError, http.client.HTTPException) as error: raise Problem(f"Can't reach {host or url}: {getattr(error, 'reason', error)}")
    if body[:5] == b"%PDF-":
        import pdf
        return pdf.text(body) or "(This PDF has no text, only pictures. Download it and use ocrmypdf.)", {}, "", False
    if kind not in ("text/html", "application/xhtml+xml"):
        if b"\0" in body[:8000]: raise Problem(f"This is a file ({kind}, {len(body) >> 10} KB). Download it with curl.")
        text = decoded(body, charset)
        if "json" in kind and text.count("\n") < 10:
            with contextlib.suppress(ValueError): text = json.dumps(json.loads(text), indent=1, ensure_ascii=False)
        return text, {}, "", False
    text, links, everything = readable(body, url, charset)
    scripts = shutil.which("chromium") is not None
    if len(text) < 400 and scripts:
        other, scripts = scripted(url), False
        if len(other[0]) > len(text): text, links, everything = other
    if len(text) < 400 and len(everything) > 2 * len(text): text, everything = everything, ""
    # GitHub answers programs without an account 60 times in an hour.
    if busy: text = f"(This is the page itself, because the site's interface for programs is busy. In a long discussion it leaves out comments.)\n\n{text}"
    return text, links, everything, scripts

def lines_of(text):
    lines = [part for row in text.splitlines() for part in textwrap.wrap(row, 160, drop_whitespace=False, replace_whitespace=False) or [""]]
    return [l for i, l in enumerate(lines) if l.strip() or i and lines[i - 1].strip()]

def plain(text, loose=False):
    return " ".join(re.findall(r"\w+", text.lower()) if loose else text.lower().split())

def places(find, lines, end):
    """Where a text is: first exactly, then without punctuation; first in the text, then in the rest."""
    for loose, first, last in ((False, 0, end), (False, end, len(lines)), (True, 0, end), (True, end, len(lines))):
        wanted, rows = plain(find, loose), [plain(l, loose) for l in lines[first:last]] + [""]
        # A phrase may go on in the next line.
        if hits := wanted and [first + i for i, row in enumerate(rows[:-1]) if wanted in row or wanted in f"{row} {rows[i + 1]}" and wanted not in rows[i + 1]]:
            return hits
    return []

def keep(path, *page):
    # All at once, because a search that is stopped must not leave half a page behind.
    new = path.with_suffix(".new"); new.write_text(json.dumps(page)); new.replace(path)

def address(url):
    if not re.match(r"https?://", url): url = "https://" + url
    return urllib.parse.quote(url.split("#")[0], safe=":/?[]@!$&'()*+,;=%~")

@contextlib.contextmanager
def cached(url):
    """The file with a page, and what fetch() said about it in the last hour."""
    CACHE.mkdir(exist_ok=True)
    kept = CACHE / hashlib.sha1(url.encode()).hexdigest()
    with open(f"{kept}.turn", "w") as turn:  # models like to look for several things in a page at once
        fcntl.flock(turn, fcntl.LOCK_EX)
        if not kept.exists() or time.time() - kept.stat().st_mtime > 3600: keep(kept, *fetch(url))
        yield kept, json.loads(kept.read_text())

def open_page(url, line, find):
    anchor = re.sub(r"[-_.]+", " ", urllib.parse.unquote(url.partition("#")[2])).strip()
    url = address(url)
    with cached(url) as (kept, (text, links, everything, scripts)):
        def look():
            """The lines, how many of them are the text, and where the wanted phrase is."""
            lines = lines_of(text); end = len(lines)
            lines += lines_of(everything)  # only find looks at these, for what was mistaken for a menu
            return lines, end, places(find, lines, end) if find else []
        lines, end, hits = look()
        if find and scripts and not hits and len(text) < 200_000:
            # Perhaps scripts bring it. That takes seconds, so it happens only once, and only when something is missing.
            with contextlib.suppress(Problem):
                other = scripted(url)
                if len(other[0]) > .8 * len(text): text, links, everything = other; lines, end, hits = look()
            keep(kept, text, links, everything, False)
    if not any(l.strip() for l in lines): raise Problem("This page has no text.")
    def show(first, last):
        for i in range(first, last): print(f"{i + 1}: {lines[i].rstrip()}")
    if not find:
        if anchor and line == 1:
            # The part that the address points to: a line of a program, or else a heading.
            there = re.fullmatch(r"L(\d+)\b.*", anchor)
            hits = [int(there[1]) - 1] if there else [n for n in places(anchor, lines[:end], end) if lines[n].startswith("#") or plain(lines[n], True) == plain(anchor, True)]
            line = hits[0] + 1 if hits else 1
        first = last = min(max(line, 1), len(lines)) - 1; room = VIEW
        if first >= end: end = len(lines)
        while last < end and (room := room - len(lines[last]) - 6) > 0: last += 1
        last = max(last, first + 1)
        print(f"{url}, lines {first + 1} to {last} of {end}"); show(first, last)
        if last < end: print(f"(more: line {last + 1})")
        return
    if hits:
        print(f"{url}: {len(hits)} {'place' if len(hits) == 1 else 'places'} with \"{find}\" " + (f"in {end} lines" if hits[0] < end else "around the text"))
    else:
        blocks = range(0, end, 6)
        fit = scores(["\n".join(lines[i:i + 6]) for i in blocks], words(find))
        hits = sorted(i + 2 for f, i in sorted(zip(fit, blocks), reverse=True)[:4] if f > .4 * max(fit))
        print(f"{url}: \"{find}\" is not in the {end} lines." + (" The closest parts:" if hits else ""))
    start, stop = (0, end) if not hits or hits[0] < end else (end, len(lines))
    for after in range(15, 3, -1):  # as much around each place as there is room for
        around = sorted({n for i in hits for n in range(max(start, i - 2), min(stop, i + after))})
        if sum(len(lines[n]) + 6 for n in around) < VIEW: break
    room = VIEW
    for before, n in zip([-1, *around], around):
        if (room := room - len(lines[n]) - 6) < 0: print(f"(more places from line {n + 1})"); break
        if n > before + 1 > 0: print("...")
        show(n, n + 1)
    matching = [(to, name) for to, name in links.items() if plain(find) in f"{name} {to}".lower()]
    if matching: print("Links:")
    for to, name in matching[:10]: print(f"- {name}: {to}")


# --- Saving

FILES = r"(?i)\.(png|jpe?g|gif|svg|webp|avif|ico|css|m?js|json|xml|zip|gz|tgz|bz2|xz|zst|tar|7z|exe|msi|dmg|deb|rpm|iso|mp[34]|webm|woff2?|ttf)$"

def rules(url):
    """What a site allows programs that follow links."""
    said = urllib.robotparser.RobotFileParser()
    try: said.parse(get(urllib.parse.urljoin(url, "/robots.txt"))[0].decode("utf-8", "replace").splitlines())
    except urllib.error.HTTPError as error:
        if error.code in REFUSED: said.disallow_all = True
        else: said.allow_all = True
    return said

def file_for(url):
    """A name for a page that can't lead out of the folder."""
    parts = urllib.parse.urlsplit(url)
    names = [re.sub(r"[^\w.~-]+", "_", urllib.parse.unquote(name)).lstrip(".")[:80] or "_" for name in [parts.netloc, *parts.path.split("/")] if name]
    if len(names) == 1: names.append("index")
    names[-1] = re.sub(r"\.(html?|md)$", "", names[-1]) + (re.sub(r"[^\w.~-]+", "_", f"_{parts.query}")[:80] if parts.query else "")
    return Path(*names[:-1], names[-1] + ".md")

def save(addresses, folder, follow):
    """Writes whole pages into files, and on request also the pages below them that they link to."""
    folder, waiting = Path(folder), list(dict.fromkeys(map(address, addresses)))
    starts, below = set(waiting), ()  # only what is in the same part of the same site
    def page(url): return re.sub(r"\.md$", "", same(url))  # many manuals have each page under both addresses
    left, seen, turn, free, allowed, files, problems = len(waiting) + follow, set(map(page, waiting)), threading.Lock(), {}, {}, {}, []
    def one(url):
        host = urllib.parse.urlsplit(url).netloc
        with turn:
            if follow and host not in allowed: allowed[host] = rules(url)
            pause = min(10, max(1, follow and allowed[host].crawl_delay("sec-web") or 0))
            start = max(time.time(), free.get(host, 0)); free[host] = start + pause
        if follow and not allowed[host].can_fetch("sec-web", url): raise Problem("the site doesn't want programs to follow links here (robots.txt)")
        time.sleep(max(0, start - time.time()))
        with cached(url) as (kept, (text, links, everything, scripts)): pass
        to = url
        if follow and url in starts:
            # Markdown has no menu, and the menu has all pages.
            with contextlib.suppress(Exception):
                body, about, to = download(url, markdown=False)
                if "html" in about.get_content_type(): links = {**links, **readable(body, to, about.get_content_charset())[1]}
        with turn:
            if text in files: raise Problem(f"the same text as {files[text]}")
            file = folder / file_for(url)
            while file in files.values(): file = file.with_stem(file.stem + "-2")
            files[text] = file
        file.parent.mkdir(parents=True, exist_ok=True); file.write_text(f"Source: {url}\n\n{text}\n")
        return file, len(text), links, to
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        while waiting and left > 0:
            now, waiting, found = waiting[:left], waiting[left:], []; left -= len(now)
            for url, job in [(url, pool.submit(one, url)) for url in now]:
                try: file, size, links, to = job.result()
                except Exception as error: problems.append(f"{url}: {error}"); continue
                print(f"{file} ({size} characters)", file=sys.__stdout__, flush=True)
                if url in starts:
                    # Whether "docs" is a page or a folder, its links tell.
                    folders = [same(to) + "/", same(to)[:same(to).rfind("/") + 1]]; seen.add(page(to))
                    below += (next((part for part in folders if part and any(same(link).startswith(part) for link in links)), folders[0]),)
                found += [to for to in links if follow and same(to).startswith(below) and "?" not in to and not re.search(FILES, to)]
            for to in map(address, found):
                if page(to) not in seen: seen.add(page(to)); waiting.append(to)
    print(f"Saved {len(files)} pages." + (f" {len(waiting)} more are linked there." if waiting else ""))
    for problem in problems[:20]: print(f"Not saved: {problem}")
    if not files: raise Problem(f"Nothing was saved. {problems[0] if problems else ''}")


parser = argparse.ArgumentParser(prog="web", description="Search the web, and read pages.")
commands = parser.add_subparsers(dest="command", required=True)
p = commands.add_parser("search"); p.add_argument("question", nargs="+", help="what you want to know, as a full sentence")
p.add_argument("-q", "--query", action="append", default=[], metavar="KEYWORDS", help="3 to 6 words to search for; up to four times")
p = commands.add_parser("code"); p.add_argument("text", help="a piece of code, exactly as it is in the files")
for name in ("--also", "--repo", "--path", "--language"): p.add_argument(name)
p.add_argument("--regex", action="store_true")
p = commands.add_parser("save"); p.add_argument("address", nargs="+"); p.add_argument("--into", required=True, metavar="FOLDER")
p.add_argument("--follow", type=int, default=0, metavar="N", help="also save up to N pages below these that they link to")
p = commands.add_parser("open"); p.add_argument("address"); p.add_argument("--line", type=int, default=1); p.add_argument("--find", metavar="TEXT")

if __name__ == "__main__":
    args, out = parser.parse_args(), io.StringIO()
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    # A page must not send escape sequences to the terminal.
    def clean(text): return re.sub(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]", "", str(text))
    try:
        with contextlib.redirect_stdout(out):
            if args.command == "search": search(" ".join(args.question), args.query)
            elif args.command == "save": save(args.address, args.into, args.follow)
            elif args.command == "code": code(args.text, args.also, args.repo, args.path, args.language, args.regex)
            else: open_page(args.address, args.line, args.find)
    except Problem as problem: sys.exit(clean(problem))
    except Exception as error: sys.exit(clean(f"web failed: {type(error).__name__}: {error}"))
    print(clean(out.getvalue()), end="")
