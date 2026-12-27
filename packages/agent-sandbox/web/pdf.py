"""Turns a PDF into text. pdftotext either keeps the lines of a page, which mixes the columns of an article,
or follows the text, which tears tables apart. This keeps the lines, but reads one column after the other."""
import re, subprocess

GAP = re.compile(r"\S {3,}\S")


def gutter(lines):
    """The place between two columns of running text, if a page has them."""
    lines = [line for line in lines if line.strip()]
    if len(lines) < 12: return None
    # A wide table or a page number in the margin says nothing about the width of the text.
    ends, starts = sorted(map(len, lines)), sorted(len(line) - len(line.lstrip()) for line in lines)
    first, last = starts[len(lines) // 10], ends[len(lines) * 8 // 10]
    def full(line, at):
        """Whether text fills both sides. In tables there are gaps, and cells of different lengths."""
        left, right = line[:at].strip(), line[at + 2:].strip()
        return len(left) > .7 * (at - first) and len(right) > .7 * (last - at) and not (line[at:at + 2].strip() or GAP.search(left) or GAP.search(right))
    share, at = max(((sum(full(line, at) for line in lines) / len(lines), at) for at in range(first + (last - first) // 3, last - (last - first) // 3)), default=(0, None))
    return at if share > .1 and last - first > 70 else None

def columns(lines):
    """The lines of a page in the order in which one reads them."""
    at = gutter(lines)
    if at is None: return lines
    out, left, right = [], [], []
    for line in [*lines, None]:
        if line is not None and not line[at:at + 2].strip(): left.append(line[:at].rstrip()); right.append(line[at + 2:].rstrip()); continue
        # A line across both columns, such as a title, ends what stood in them before.
        out += [*left, "", *right, ""]; left, right = [], []
        if line is not None: out.append(line)
    return out

def tidy(lines):
    """Keeps the columns of tables below each other, but no closer and no wider than necessary."""
    out, i = [], 0
    gaps = [bool(GAP.search(line)) for line in lines]
    while i < len(lines):
        end = i
        if gaps[i]:
            for j in range(i + 1, len(lines)):
                if gaps[j]: end = j
                elif j - end > 2: break
        if end == i: out.append(re.sub(r" {4,}", "   ", re.sub(r"(?<! )  (?! )", " ", lines[i].strip()))); i += 1; continue
        rows = lines[i:end + 1]; wide = max(map(len, rows)); rows = [row.ljust(wide) for row in rows]
        empty = [all(row[n] == " " for row in rows) for n in range(wide)]
        kept = [n for n in range(wide) if not (empty[n] and (n < 2 or empty[n - 1] and empty[n - 2] or not any(not e for e in empty[:n])))]
        out += ["".join(row[n] for n in kept).rstrip() for row in rows]; i = end + 1
    return out

def text(body):
    run = subprocess.run(["pdftotext", "-layout", "-", "-"], input=body, capture_output=True)
    pages = [tidy(columns(page.split("\n"))) for page in run.stdout.decode(errors="replace").split("\f")]
    said = "\n\n".join("\n".join(page) for page in pages)
    # A word that goes on in the next line.
    said = re.sub(r"([a-z])-\n([a-z]\S*) ?", r"\1\2\n", said)
    return re.sub(r"\n{3,}", "\n\n", said).strip()
