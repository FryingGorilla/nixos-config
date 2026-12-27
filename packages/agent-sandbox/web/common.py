import json, urllib.request, zlib

AGENT = {"User-Agent": "sec-web/1.0"}
MOST = 30 << 20  # bytes of a page


class Problem(Exception):
    """Something the model should read, instead of a traceback."""


def request(url, body=None, headers={}, timeout=15):
    data = json.dumps(body).encode() if body is not None else None
    kind = {"Content-Type": "application/json"} if data else {}
    return urllib.request.urlopen(urllib.request.Request(url, data, {**AGENT, **kind, **headers}), timeout=timeout)

def get(url, headers={}, timeout=25, most=MOST):
    """What is at an address, what the server says about it, and the address that it led to."""
    with request(url, headers={"Accept-Encoding": "gzip", **headers}, timeout=timeout) as answer:
        said, about = answer.read(most), answer.headers
    if about.get("Content-Encoding") == "gzip": said = zlib.decompressobj(31).decompress(said, most)
    return said, about, answer.url
