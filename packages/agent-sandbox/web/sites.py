"""Sites that have an interface for programs. It answers faster than their pages and leaves nothing out;
some of these sites refuse programs everywhere else."""
import concurrent.futures, html, json, re, urllib.error
from common import Problem, get


def load(url, timeout=12):
    # npm's record of Vite has 39 MB.
    return json.loads(get(url, timeout=timeout, most=100 << 20)[0])

def together(*calls):
    with concurrent.futures.ThreadPoolExecutor() as pool: return [job.result() for job in [pool.submit(*call) for call in calls]]

def page(title, *parts):
    return "\n\n".join([f"Title: {title}", *(str(part).strip() for part in parts if part and str(part).strip())])

def facts(**some):
    return "\n".join(f"{name.replace('_', ' ')}: {what}" for name, what in some.items() if what)


# --- Packages

def pairs(some):
    return ", ".join(f"{k} {v}" for k, v in some.items()) if isinstance(some, dict) else str(some or "")

def package(name, version, days, bad, about, known, text):
    newest = [f"{v} ({days[v][:10]}{', ' + bad[v] if v in bad else ''})" for v in sorted(days, key=days.get, reverse=True)]
    return page(f"{name} {version}" + (f", released {days[version][:10]}" if version in days else ""), about,
                facts(**known, Newest_versions=", ".join(newest[:12])), text, f"All {len(newest)} versions: {', '.join(newest)}")

def pypi(name, version):
    said = load(f"https://pypi.org/pypi/{name}/json")
    info = load(f"https://pypi.org/pypi/{name}/{version}/json")["info"] if version else said["info"]
    files = {v: found for v, found in said.get("releases", {}).items() if found}
    # Files can be added to a release years later.
    days, bad = {v: min(f["upload_time"] for f in files[v]) for v in files}, {v: "yanked" for v in files if files[v][0].get("yanked")}
    known = {"Python": info["requires_python"], "License": info.get("license_expression") or (info["license"] or "")[:80], "Homepage": info["home_page"],
             **(info["project_urls"] or {}), "Needs": ", ".join(n for n in info["requires_dist"] or [] if "extra ==" not in n)}
    return package(name, info["version"], days, bad, info["summary"], known, info["description"])

def npm(name, version):
    said = load(f"https://registry.npmjs.org/{name.replace('/', '%2f')}")
    tags, versions = said.get("dist-tags", {}), said.get("versions", {})
    info = versions.get(version := version or tags.get("latest"))
    if not info: raise Problem(f"There is no such version. The newest are: {', '.join(list(versions)[-5:])}")
    days, bad = {v: day for v, day in said["time"].items() if v in versions}, {v: "deprecated" for v in versions if versions[v].get("deprecated")}
    source = info.get("repository") or ""
    known = {"Deprecated": info.get("deprecated"), "Tags": pairs(tags)[:300], "Engines": pairs(info.get("engines")), "License": info.get("license"),
             "Homepage": info.get("homepage"), "Source": re.sub(r"^git\+|\.git$", "", source if isinstance(source, str) else source.get("url", "")),
             "Needs": pairs(info.get("dependencies"))}
    return package(name, version, days, bad, info.get("description"), known, said.get("readme"))


def docker(owner, name, tags, wanted):
    """An image on Docker Hub, whose pages show only some of the platforms."""
    at = f"https://hub.docker.com/v2/repositories/{owner or 'library'}/{name}"
    about, found = together((load, at), (load, f"{at}/tags?page_size=40&name={wanted or ''}"))
    def platforms(tag):
        return ", ".join(f"{i['os']}/{i['architecture']}{'/' + i['variant'] if i.get('variant') else ''} {i['size'] / 1e6:.0f} MB" for i in tag["images"] if i["os"] != "unknown")
    rows = [f"- {tag['name']} ({(tag.get('tag_last_pushed') or tag.get('last_updated') or '')[:10]}): {platforms(tag)}" for tag in found["results"]]
    listed = f"## Tags{f' with {wanted}' if wanted else ''}, {len(rows)} of {found['count']}, and what one downloads for each platform\n" + "\n".join(rows)
    text = about.get("full_description")
    return page(f"{owner + '/' if owner else ''}{name} (Docker Hub)", about["description"], facts(Changed=(about.get("last_updated") or "")[:10], Pulls=about.get("pull_count")), *((listed, text) if tags else (text, listed)))


# --- Vulnerabilities

def ranges(affected):
    """Which versions a vendor calls affected, as lines."""
    lines = []
    for part in affected:
        spans = [f"{v.get('status', '')} {v.get('version', '')}" + (f" before {v['lessThan']}" if v.get("lessThan") else f" up to {v['lessThanOrEqual']}" if v.get("lessThanOrEqual") else "") for v in part.get("versions", [])]
        maker, name = part.get("vendor") or "", part.get("product") or part.get("packageName") or ""
        lines.append(f"- {name if name.startswith(maker) else f'{maker} {name}'}: {'; '.join(spans[:8]) or part.get('defaultStatus', '')}")
    return lines and "## Affected, says the vendor\n" + "\n".join(list(dict.fromkeys(lines))[:40])

def register(name):
    """The record of a vulnerability from the CVE programme. It has less than NVD, but also the newest ones."""
    try: it = load(f"https://cveawg.mitre.org/api/cve/{name.upper()}")
    except urllib.error.HTTPError as error:
        if error.code == 404: raise Problem(f"There is no record of {name}. Search for it.")
        raise
    about, first = it["cveMetadata"], it["containers"]["cna"]; said = [first, *it["containers"].get("adp", [])]
    metrics = [(part["providerMetadata"].get("shortName", ""), m) for part in said for m in part.get("metrics", [])]
    scores = [f"CVSS {c['version']}: {c['baseScore']} {c.get('baseSeverity', '')}, {c['vectorString']} ({who})" for who, m in metrics for key, c in m.items() if key.startswith("cvss")]
    listed = next((m["other"]["content"].get("dateAdded") for _, m in metrics if m.get("other", {}).get("type") == "kev"), None)
    links = {r["url"]: ", ".join(t for t in r.get("tags", []) if not t.startswith("x_")) for part in reversed(said) for r in part.get("references", [])}
    return page(f"{about['cveId']} (CVE programme)", first.get("title"), next((d["value"] for d in first.get("descriptions") or first.get("rejectedReasons", []) if d["lang"].startswith("en")), ""), "\n".join(dict.fromkeys(scores)),
                facts(Published=about.get("datePublished", "")[:10], Changed=about.get("dateUpdated", "")[:10], Status=about["state"].lower(),
                      Weakness=", ".join(dict.fromkeys(d["description"] for part in said for p in part.get("problemTypes", []) for d in p["descriptions"])), Known_to_be_exploited=listed and f"since {listed} in CISA's list."),
                ranges(first.get("affected", [])), "## Links\n" + "\n".join(f"- {to}" + (f" ({tags})" if tags else "") for to, tags in list(links.items())[:60]))

def cve(name):
    """The record of a vulnerability from NVD, which has more than the pages of most other databases."""
    # NVD allows few requests in a minute and then lets others wait. It also knows new ones later.
    try: found = load(f"https://services.nvd.nist.gov/rest/json/cves/2.0?cveId={name.upper()}", 8)["vulnerabilities"]
    except (OSError, ValueError, LookupError): found = []
    if not found: return register(name)
    it = found[0]["cve"]
    def source(entry): return "NVD" if entry["source"] == "nvd@nist.gov" else entry["source"]
    scores = [f"CVSS {m['cvssData']['version']}: {m['cvssData']['baseScore']} {m['cvssData'].get('baseSeverity') or m.get('baseSeverity', '')}, {m['cvssData']['vectorString']} ({source(m)})"
              for kind in sorted(it.get("metrics", {}), reverse=True) for m in it["metrics"][kind] if "cvssData" in m]
    def span(match):
        what = " ".join(p.replace("_", " ").replace("\\", "") for p in match["criteria"].split(":")[3:6] if p not in "*-")
        ends = [f"{sign} {match[key]}" for key, sign in (("versionStartIncluding", "from"), ("versionStartExcluding", "after"), ("versionEndIncluding", "up to"), ("versionEndExcluding", "before")) if key in match]
        return f"- {' '.join([what, *ends])}"
    spans = list(dict.fromkeys(span(m) for c in it.get("configurations", []) for n in c["nodes"] for m in n["cpeMatch"] if m["vulnerable"]))
    links = sorted(it.get("references", []), key=lambda r: -len(r.get("tags", [])))
    return page(f"{it['id']} (NVD)", next((d["value"] for d in it["descriptions"] if d["lang"] == "en"), ""), "\n".join(dict.fromkeys(scores)),
                facts(Published=it["published"][:10], Changed=it["lastModified"][:10], Status=it["vulnStatus"], Weakness=", ".join(dict.fromkeys(d["value"] for w in it.get("weaknesses", []) for d in w["description"])),
                      Known_to_be_exploited=it.get("cisaExploitAdd") and f"since {it['cisaExploitAdd']} in CISA's list. {it.get('cisaRequiredAction', '')}"),
                ranges(a for entry in it.get("affected", []) for a in entry.get("affectedData", [])), spans and "## Affected, says NVD\n" + "\n".join(spans[:60]) + (f"\n- and {len(spans) - 60} more" if len(spans) > 60 else ""),
                "## Links\n" + "\n".join(f"- {r['url']}" + (f" ({', '.join(r['tags'])})" if r.get("tags") else "") for r in links[:60]))


# --- Discussions

def stack(site, number):
    """A question with its best answers."""
    from reader import markdown
    def said(what): return load(f"https://api.stackexchange.com/2.3/questions/{number}{what}site={site}&filter=withbody")["items"]
    question, answers = together((said, "?"), (said, "/answers?sort=votes&pagesize=6&"))
    if not question: raise Problem("There is no such question.")
    parts = [f"{question[0]['score']} votes, {question[0]['answer_count']} answers\n\n{markdown(question[0]['body'])}"]
    parts += [f"## Answer, {a['score']} votes{', accepted' if a['is_accepted'] else ''}\n\n{markdown(a['body'])}" for a in answers]
    return page(markdown(question[0]["title"]), *parts)

def github(path): return load(f"https://api.github.com/repos/{path}")

def thread(repo, number):
    """An issue or pull request with all of its comments; the page itself hides most of a long one."""
    it = github(f"{repo}/issues/{number}"); count = it["comments"]; pull = it.get("pull_request")
    last = -(-count // 100); wanted = [n for n in range(1, last + 1) if n < 3 or n > last - 3]
    calls = [(github, f"{repo}/issues/{number}/comments?per_page=100&page={n}") for n in wanted]
    if pull: calls += [(github, f"{repo}/pulls/{number}/reviews?per_page=100"), (github, f"{repo}/pulls/{number}/comments?per_page=100")]
    said = [c for part in together(*calls) for c in part if c.get("body")] if calls else []
    def head(c):
        liked = (c.get("reactions") or {}).get("+1")
        return f"{(c.get('user') or {}).get('login', 'someone')}, {(c.get('created_at') or c.get('submitted_at') or '')[:10]}" + (f", {c['path']}" if c.get("path") else "") + (f", {liked} 👍" if liked else "")
    said.sort(key=lambda c: c.get("created_at") or c.get("submitted_at") or "")
    state = "merged " + pull["merged_at"][:10] if pull and pull.get("merged_at") else it["state"] + (f" {it['closed_at'][:10]}" if it.get("closed_at") else "") + (f" ({it['state_reason']})" if it.get("state_reason") else "")
    return page(f"{it['title']} · {'Pull request' if pull else 'Issue'} #{number} · {repo}", facts(State=state, Labels=", ".join(l["name"] for l in it["labels"]), Comments=count),
                f"## {head(it)}\n\n{it['body'] or ''}", len(wanted) < last and f"(Comments 201 to {100 * (last - 3)} are left out.)", *(f"## {head(c)}\n\n{c['body']}" for c in said))

def releases(repo, which):
    found = github(f"{repo}/releases" + (f"/{which}" if which else "?per_page=15")); found = found if isinstance(found, list) else [found]
    def one(r):
        files = r is found[0] and ", ".join(f"{a['name']} ({a['size'] / 1e6:.1f} MB)" for a in r["assets"][:60])
        return f"## {r['name'] or r['tag_name']}\n\nTag {r['tag_name']}, {(r['published_at'] or '')[:10]}{', pre-release' if r['prerelease'] else ''}\n\n{(r['body'] or '')[:20000 if which else 3000]}\n\n" + (f"Files: {files}" if files else "")
    if not found: raise Problem("This project has no releases on GitHub. Look at its tags instead.")
    return page(f"Releases · {repo}", *map(one, found))

def forum(url, about, body):
    """All posts of a topic in a Discourse forum, of which the page shows only the first twenty."""
    topic = re.match(r"(https?://[^/]+)/t/(?:[^/]+/)?(\d+)", url); posts = []
    if not topic or not about.get("X-Discourse-Route") and b'content="Discourse' not in body[:50_000]: return None
    for n in range(1, 6):
        try: some = get(f"{topic[1]}/raw/{topic[2]}?page={n}")[0].decode("utf-8", "replace").strip()
        except urllib.error.HTTPError: break
        if some: posts.append(some)
        if len(re.findall(r"(?m)^\S+ \| \d{4}-\d\d-\d\d [\d:]+ UTC \| #\d+$", some)) < 100: break
    title = re.search(r"(?m)<title[^>]*>\s*([^<]+?)\s*<|^(?:title:|#) *(.+?)\s*$", body.decode("utf-8", "replace"))
    return page(html.unescape(title[1] or title[2]) if title else f"Topic {topic[2]}", *posts) if posts else None


SITES = [
    (r"https?://(?:www\.)?pypi\.org/project/([^/?]+)(?:/([^/?]+))?/?$", pypi),
    (r"https?://(?:www\.)?npmjs\.com/package/((?:@[^/?]+/)?[^/?]+)(?:/v/([^/?]+))?/?(?:\?.*)?$", npm),
    (r"https?://hub\.docker\.com/(?:_|r/([\w.-]+))/([\w.-]+)(/tags)?/?(?:\?(?:.*&)?name=([\w.-]+).*|\?.*)?$", docker),
    (r"https?://(?:nvd\.nist\.gov/vuln/detail/|(?:www\.)?cve\.org/CVERecord\?id=|cve\.mitre\.org/cgi-bin/cvename\.cgi\?name=|(?:www\.)?cvedetails\.com/cve/)(CVE-\d+-\d+)", cve),
    (r"https?://(?:www\.)?((?:\w+\.)?stackexchange|stackoverflow|serverfault|superuser|askubuntu|mathoverflow)\.(?:com|net)/(?:questions|q)/(\d+)", stack),
    (r"https?://github\.com/([^/]+/[^/]+)/(?:issues|pull)/(\d+)/?(?:\?.*)?$", thread),
    (r"https?://github\.com/([^/]+/[^/]+)/releases(?:/(latest|tag/[^?]+))?/?(?:\?.*)?$", lambda repo, which: releases(repo, which and which.replace("tag/", "tags/"))),
]

def ask(url):
    """What the interface of a site says about a page, if there is one, and whether it is too busy to say it."""
    for form, what in SITES:
        if found := re.match(form, url):
            try: return what(*found.groups()), False
            except urllib.error.HTTPError as error:
                if error.code not in (403, 429, 500, 502, 503, 504): raise
                return None, True
            except OSError: return None, True
            except (ValueError, LookupError, TypeError, AttributeError): return None, False  # it answers in another form now
    return None, False
