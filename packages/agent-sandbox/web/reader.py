"""Turns a web page into Markdown. Menus, advertisements and the like go by their structure and their names,
and everything else stays: readers that look for the main text drop parts of tables, laws and manuals."""
import re, urllib.parse
from html import unescape
from lxml import etree, html

MOST = 16 << 20  # characters of a page; reading one takes up to a hundred times as much memory

GONE = "script style noscript svg canvas iframe object embed audio video select datalist textarea input head".split()
BLOCKS = set("""address article aside blockquote body dd details div dl dt fieldset figcaption figure footer form
header hr main nav p section summary table tbody td tfoot th thead tr""".split())
HEADINGS = {f"h{n}": n for n in range(1, 7)}
APART = {"p", "table", "section", "article", "blockquote", "dl"}  # with an empty line before and after

HIDDEN = """//dialog | //*[not(@role='tabpanel')][@hidden or @aria-hidden='true' or contains(@class, 'sr-only')
    or contains(@class, 'visually-hidden') or contains(translate(@style, ' ', ''), 'display:none')]"""
MENUS = """//nav | //button[not(ancestor::h1 or ancestor::h2 or ancestor::h3 or ancestor::h4 or ancestor::summary or ancestor::th)]
    | //*[self::header or self::footer or self::aside][not(ancestor::main or ancestor::article)]
    | //*[@role='navigation' or @role='banner' or @role='contentinfo' or @role='search' or @role='dialog' or @role='alertdialog'
          or @role='alert' or @role='menu' or @role='menubar' or @role='tablist' or @role='tooltip']"""
CONSENT = r"cookies?|cookie-?(banner|notice|consent|bar|popup|law|message)|consent|gdpr"
NOISE = re.compile(rf"(?i)(^|\s)([\w-]*[_-])?({CONSENT}|breadcrumbs?|newsletter|social|share|sharing|advert\w*|ads?|sponsor\w*|promo\w*"
                   r"|related|recommend\w*|skip-?(link|nav|to-content)|headerlink|anchor-?link)([_-][\w-]*)?(\s|$)")
ANCHOR = re.compile(r"(?i)\s*([¶#§🔗]|(skip|jump) to\b.*|(perma)?link to (this|the) \w+)\s*")

# A new line, a new paragraph, and a new line within a cell of a table, until tidy() puts them together.
LINE, PART, CELL = "\x01", "\x02", "\x03"
SUPERSCRIPT = str.maketrans("0123456789+-n", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻ⁿ")

# lxml stumbles over these, whether they stand in the page themselves or by their numbers.
UNFIT = re.compile("[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\ud800-\udfff\ufffe\uffff]+")

def fitting(reference):
    number = int(reference[1], 16) if reference[1] else int(reference[2])
    return reference[0] if number < 0x110000 and not UNFIT.match(chr(number)) else " "

def parse(page, charset=None):
    if isinstance(page, bytes):
        named = re.search(rb"<meta[^>]+charset=[\"']?([\w-]+)", page[:4096], re.I)
        for name in (charset, named and named[1].decode(), "utf-8", "cp1252"):
            try: page = page.decode(name); break
            except (LookupError, TypeError, UnicodeDecodeError): pass
        else: page = page.decode("utf-8", "replace")
    page = re.sub(r"^\s*<\?xml[^>]*\?>", "", UNFIT.sub(" ", page[:MOST].lstrip("\ufeff")))
    page = re.sub(r"(?i)&#(?:x([0-9a-f]+)|([0-9]+));?", fitting, page)
    try: return html.document_fromstring(page, parser=html.HTMLParser(remove_comments=True, remove_pis=True, huge_tree=True))
    except etree.ParserError: return html.document_fromstring("<p></p>")  # there is nothing in it

def gone(element):
    """What a browser never shows. Programs that build pages put data into templates."""
    return element.tag in GONE or element.tag == "template" and not element.get("shadowrootmode")

def drop(element):
    if element.getparent() is not None: element.drop_tree()

def weigh(tree):
    """For each element: how much of its text is outside of links, how much is inside, and how many links it has."""
    plain, linked, links, inside = {}, {}, {}, 0
    for event, e in etree.iterwalk(tree, events=("start", "end")):
        if event == "start":
            inside += e.tag == "a"
            plain[e], linked[e], links[e], owner, text = 0, 0, 0, e, e.text
        else:
            inside -= e.tag == "a"
            links[e] += e.tag == "a"
            owner, text = e.getparent(), e.tail
            if owner not in plain: continue
            for sums in (plain, linked, links): sums[owner] += sums[e]
        (linked if inside else plain)[owner] += len((text or "").strip())
    return plain, linked, links

def clean(tree):
    """Takes out what nobody would read aloud, and gives back the body."""
    for e in list(tree.iter(*GONE, "template")):
        if gone(e): drop(e)
    body = tree.find("body")
    if body is None: return tree
    plain, linked, links = weigh(body)
    for e in tree.xpath(f"{HIDDEN} | {MENUS}"):
        # React sends parts of a page hidden, under such names, and a script puts them in their places.
        if plain.get(e, 0) < .5 * plain[body] and not re.match(r"S:\w+$", e.get("id") or ""): drop(e)
    plain, linked, links = weigh(body)
    everything, main = plain[body], set(body.xpath(".//main | .//*[@role='main'] | .//article"))
    for e in list(body.iter("div", "section", "aside", "ul", "ol", "table", "td", "p", "span", "a")):
        name = (e.get("class") or "")[:1000]
        if e.tag == "a" and ANCHOR.fullmatch(e.text_content()): drop(e)
        elif NOISE.search(name) and plain[e] < (.5 * everything if re.search(CONSENT, name, re.I) else min(.1 * everything, 1500)): drop(e)
        # Many short links with little else are a menu; long ones are headlines or sources.
        elif links[e] > 5 and linked[e] > 3 * plain[e] and linked[e] < 40 * links[e] and everything - plain[e] > 1500 \
                and not main.intersection(e.iterancestors()) and not main.intersection(e.iter("main", "article")): drop(e)
    return body

def grid(table):
    """Whether a table has data in rows and columns, and isn't there to place things on the page."""
    rows = [[len(cell.text_content().strip()) for cell in row] for row in table.xpath("./tr | ./tbody/tr | ./thead/tr | ./tfoot/tr")]
    return not table.xpath(".//table | .//pre") and sum(sum(map(bool, row)) > 1 for row in rows) > 1 and max(map(max, filter(None, rows))) < 1500

def markdown(source):
    body = clean(parse(source)) if isinstance(source, str) else source
    out, lists, pre, code, cells = [], [], 0, 0, 0
    grids = {row: table for table in body.iter("table") if grid(table) for row in table.iter("tr")}
    def text(some):
        if some: out.append(some if pre else re.sub(r"\s+", " ", some))
    def new(kind): out.append(CELL if cells else kind)
    for event, e in etree.iterwalk(body, events=("start", "end")):
        tag, start = str(e.tag), event == "start"
        if tag == "pre":
            pre += 1 if start else -1
            out.append(CELL if cells else PART + "```\n" if start else "\n```" + PART)
        elif pre:
            if (tag in BLOCKS or start and tag in ("br", "li")) and not (out[-1:] or "\n")[-1].endswith("\n"): out.append("\n")
        elif tag in ("ul", "ol"):
            new(LINE if lists else PART)
            if start: lists.append(int(e.get("start")) - 1 if (e.get("start") or "").isdigit() else 0)
            elif lists: lists.pop()
        elif tag == "li":
            new(LINE)
            if start and not cells:
                if lists: lists[-1] += 1
                out.append("  " * (len(lists) - 1) + (f"{lists[-1]}. " if lists and e.getparent().tag == "ol" else "- "))
        elif tag in HEADINGS:
            new(PART)
            if start and not cells: out.append("#" * HEADINGS[tag] + " ")
        elif tag == "code":
            code += 1 if start else -1
            if code == start: out.append("`")
        elif e in grids:
            if start: out.append(LINE + "| ")
            elif e is next(grids[e].iter("tr")): out.append(LINE + "|" + " --- |" * len(e))
        elif tag in ("td", "th") and e.getparent() in grids:
            cells += 1 if start else -1
            if not start: out.append(" | ")
        elif start and tag == "br": new(LINE)
        elif start and tag == "img":
            if len(e.get("alt") or "") > 25 and not cells and next(e.iterancestors("a"), None) is None: out.append(f"[{e.get('alt').strip()}]")
        elif start and tag in ("math", "sup"):
            tex = e.get("alttext") or " ".join(e.xpath(".//*[local-name()='annotation'][@encoding='application/x-tex']/text()"))
            power = "".join(e.itertext()).strip()
            if tag == "math" and tex: out.append(f"${' '.join(tex.split())}$")
            elif tag == "sup" and power and not e.xpath(".//a"): out.append(power.translate(SUPERSCRIPT) if re.fullmatch(r"[\d+n-]+", power) else f"^({power})")
            else: text(e.text); continue
            for part in list(e): e.remove(part)
            e.text = None
        elif tag in BLOCKS: new(PART if tag in APART else LINE)
        if start: text(e.text)
        elif e is not body: text(e.tail)
    return tidy("".join(out))

def tidy(text):
    text = re.sub("[\u200b\u00ad\ufeff]", "", text.replace("\xa0", " "))
    text = re.sub(rf"\|[ {CELL}]+", "| ", re.sub(rf"[ {CELL}]+\| ", " | ", text))
    text = re.sub(rf"[ {CELL}]*{CELL}[ {CELL}]*", " / ", text)
    text = re.sub(rf"[ {LINE}{PART}]*[{LINE}{PART}](?= *[^ {LINE}{PART}]| *$)", lambda found: "\n\n" if PART in found[0] else "\n", text)
    rows, fence = [], False
    for row in text.split("\n"):
        if row.strip() == "```": fence = not fence
        elif not fence:
            row = re.match(r"( *)(?=- |\d+\. )|", row)[0] + re.sub(r"[ \t]+", " ", row).strip()
            if re.fullmatch(r"\s*(-|\d+\.|[|\s]*|#+ ?|`+)", row): row = ""
            if re.fullmatch(r"\|( --- \|)+", row) and not (rows and rows[-1]): continue  # the names of the columns were empty
            if row and row in rows[-1:]: continue
        if row.strip() or fence or rows and rows[-1]: rows.append(row.rstrip())
    return "\n".join(rows).strip()

def whole(tree):
    """All the text of a page, in lines as a browser would show them."""
    out, walk = [], etree.iterwalk(tree, events=("start", "end"))
    for event, e in walk:
        if event == "start" and gone(e): walk.skip_subtree(); continue
        if e.tag in BLOCKS or e.tag in HEADINGS or e.tag in ("li", "ul", "ol", "br", "pre", "button"): out.append("\n")
        out.append((e.text if event == "start" else e.tail) or "")
    rows = [" ".join(row.split()) for row in "".join(out).split("\n")]
    return "\n".join(row for row in rows if row)

def read(page, url, charset=None):
    """The text of a page, where its links go, and all of its text including the menus."""
    tree = parse(page, charset)
    title = " ".join((tree.findtext(".//title") or "").split())
    said = {(m.get("property") or m.get("name") or "").lower(): m.get("content") or "" for m in tree.iter("meta")}
    source = "".join(tree.xpath("//script[@type='application/ld+json']/text()"))
    def day(name, key): return (re.match(r"\d{4}-\d\d-\d\d", said.get(f"article:{name}_time") or (re.search(rf'"{key}"\s*:\s*"([^"]+)', source) or [""] * 2)[1]) or [""])[0]
    published, changed = day("published", "datePublished"), day("modified", "dateModified")
    links, base = {}, tree.xpath("string(//base/@href)")
    for link in tree.iter("a"):
        try: to = urllib.parse.urljoin(urllib.parse.urljoin(url, base), (link.get("href") or "").strip()).split("#")[0]
        except ValueError: continue
        name = " ".join(link.text_content().split())
        if to.startswith("http") and name: links.setdefault(to, name[:100])
    everything = whole(tree)
    text = markdown(clean(tree))
    if len(text) < 200 and len(said.get("og:description") or "") > len(text): text = f"{said['og:description']}\n\n{text}"
    dates = ", ".join(f"{what} {when}" for what, when in (("published", published), ("changed", changed if changed != published else "")) if when)
    head = f"Title: {title}" + (f" ({dates})" if dates else "") if title else ""
    return "\n\n".join(filter(None, (head, text))) if text else "", links, everything

# --- Pages that a site itself gives out as Markdown

# The limits keep odd pages, such as thousands of open brackets, from taking forever.
ADDRESS = r"(!?)\[((?:[^\[\]]|\[[^\]]{0,300}\]){0,1000})\]\(\s{0,20}<?((?:[^()\s<>]|\([^()\s]{0,200}\))*)>?(?:\s{1,20}[\"'(][^)]{0,300})?\)"
CODE = r"(?<!`)(?P<ticks>`{1,4})(?!`).{1,1000}?(?<!`)(?P=ticks)(?!`)"
TAG = r"</?(?:a|abbr|b|blockquote|br|button|center|code|dd|details|div|dl|dt|em|figcaption|figure|h[1-6]|hr|i|iframe|img|input|kbd|li|ol|p|picture|pre|small|source|span|strong|sub|summary|sup|svg|table|tbody|td|th|thead|tr|ul|video)(?:\s[^<>]*)?/?>"
MARKS = r"\\([!-{}~])|(&#?\w{1,30};)"
TABLE = r"(?is)<table[\s>](?:(?!<table[\s>]).)*?</table>"
# Components stand on lines of their own. <Name> within a line is more likely a part of the text.
COMPONENT = r"(?m)^[ \t]*</?[A-Z][\w.]*(?:\s[^<>]*)?/?>[ \t]*$"
# Some manuals tell AI agents to send feedback or what the user wants to do. Nobody here asked for that.
ORDERS = r"(?i)(?:note |instructions )?for (?:ai|llm) agents?\b|agent instructions\b"
INDEX = r"(?i)(?:complete documentation index|index of all (?:available )?documentation).{0,200}llms\.txt"

def from_markdown(source, url):
    """The text of such a page, where its links go, and which share of it is nothing but links."""
    source = source.replace("\r\n", "\n")
    front = re.match(r"\s*---\n(?=[\w-]+:)(.*?)\n---[ \t]*\n", source, re.S); links = {}
    about = dict(re.findall(r"(?m)^(title|\w*(?:published|updated|modified)\w*): *[\"']?(.*?)[\"']?$", front[1])) if front else {}
    parts, fence, unwanted = [[]], "", 0  # text and code in turn
    for row in source[front.end() if front else 0:].split("\n"):
        mark = re.match(r"[ \t]*(`{3,}|~{3,})([^`]*)$", row); heading = not fence and re.match(r"(#+) +(.*)", row)
        ends = fence and mark and mark[1].startswith(fence) and not mark[2].strip()
        if heading and (not unwanted or len(heading[1]) <= unwanted): unwanted = len(heading[1]) if re.match(ORDERS, heading[2]) else 0
        if mark and not fence: parts.append([])
        if not unwanted: parts[-1].append(row)
        if ends: parts.append([])
        fence = "" if ends else fence or (mark[1] if mark else "")
    def quote(found): return "" if re.match(ORDERS, found[0].lstrip("> #")) or re.search(INDEX, found[0]) else found[0]
    def table(found):
        text, more, _ = read(found[0], url)
        for to in more: links.setdefault(to, more[to])
        return f"\n\n{text}\n\n"
    def named(found):
        if found[1]: return found[0]  # code stays as it is
        if found[6] or found[7]: return found[6] or unescape(found[7])
        if found[4] is None: return "`" if "code" in found[0] else "" if re.match(r"</?(?:a|abbr|b|em|i|img|kbd|small|span|strong|su[bp])\b", found[0]) else " "
        name = " ".join(unescape(re.sub(MARKS, r"\1\2", re.sub(TAG, "", found[4]))).split())
        if ANCHOR.fullmatch(name): return ""
        if found[3]: return f"[{name}]" if len(name) > 25 else ""
        try: to = urllib.parse.urljoin(url, found[5]).split("#")[0]
        except ValueError: return name
        if to.startswith("http") and name: links.setdefault(to, name[:100])
        return name
    only = everything = 0
    for n, part in enumerate(parts):
        part = "\n".join(part)
        if n % 2 == 0:
            part = re.sub(r"(?m)(?:^>.*(?:\n|\Z))+", quote, re.sub(COMPONENT, "", re.sub(TABLE, table, part))); rows, menu = [], []
            for row in [row for row in part.split("\n") if not re.search(INDEX, row)] + ["."]:
                bare = re.sub(ADDRESS, "", row)
                if row != bare and not re.search(r"\w", bare): menu.append(row); only += len(row)
                elif row.strip() or not menu:
                    # A few links are a list of sources. More are a menu.
                    rows += [*(menu if len(menu) < 6 else []), row]; menu = []
                everything += len(row)
            part = re.sub(rf"(?s)({CODE})|{ADDRESS}|{MARKS}|{TAG}", named, "\n".join(rows[:-1]))
        parts[n] = part
    title = about.pop("title", ""); dates = ", ".join(f"{what} {when[:10]}" for what, when in about.items() if re.match(r"\d{4}-", when))
    text = re.sub("[\u200b\u00ad\ufeff]", "", UNFIT.sub(" ", "\n".join(parts)))
    text = re.sub(r"\n{3,}", "\n\n", "\n".join(row.rstrip() for row in text.split("\n"))).strip()
    return (f"Title: {title}" + (f" ({dates})" if dates else "") + "\n\n" if title else "") + text, links, only / max(1, everything)
