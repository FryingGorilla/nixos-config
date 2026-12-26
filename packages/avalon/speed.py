"""Measures the running server as an agent uses it: its own sampling, new
subjects, long prompts and a file that is written again with a small change."""
import json, os, threading, time, urllib.request

QUESTIONS = [
    "Explain how a Bloom filter works, when it is useful, and work out the size needed for a million entries at one percent false positives.",
    "Write a Python script that watches a folder and converts new PNG files to WebP. Include error handling and a short explanation.",
    "My laptop's battery drains overnight while it sleeps on Linux. How do I find out which device or driver keeps it awake? Give the commands.",
    "Describe the life cycle of a star of eight solar masses, with the time each stage takes.",
    "Write a SQL schema for a library with members, books, copies and loans, then five useful queries with explanations.",
    "Selgita lihtsas eesti keeles, kuidas töötab soojuspump ja millal see kodus ära tasub.",
]
CODE = open(os.environ["ENGINE"] + "/tools/server/server-context.cpp", errors="replace").read()
OWN = open(__file__).read()
least = [1e9]


def watch_ram():
    while True:
        line = next(l for l in open("/proc/meminfo") if l.startswith("MemAvailable"))
        least[0] = min(least[0], int(line.split()[1]) / 1048576)
        time.sleep(0.5)


def ask(text, length, **options):
    body = dict(messages=[dict(role="user", content=text)], max_tokens=length, cache_prompt=False, **options)
    request = urllib.request.Request("http://127.0.0.1:8090/v1/chat/completions", json.dumps(body).encode(),
                                     {"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(request, timeout=900))["timings"]


def written(answers):
    return 1000 * sum(a["predicted_n"] for a in answers) / sum(a["predicted_ms"] for a in answers)


threading.Thread(target=watch_ram, daemon=True).start()
time.sleep(10)  # after a start the store fills for a few seconds more
row = []
short = [ask(q, 600, seed=100 + i) for i, q in enumerate(QUESTIONS)]
row.append(f"{written(short[1:]):.0f}")
print(f"new text                     written at {row[-1]:>5} tokens/s (first answer {written(short[:1]):.0f})", flush=True)
for chars, at in (32000, 0), (96000, 40000):
    a = ask(CODE[at:at + chars] + "\nExplain this code step by step and name three possible bugs.", 600, seed=7)
    row += [f"{a['prompt_per_second']:.0f}", f"{written([a]):.0f}"]
    print(f"after {a['prompt_n']:>6} tokens, read at {row[-2]:>5}, written at {row[-1]:>5} tokens/s", flush=True)
again = ask(f"Here is a file:\n```python\n{OWN}\n```\nReturn the whole file again, unchanged, except: rename the variable `row` to `cells`.",
            2000, seed=7, reasoning_effort="low")
row.append(f"{written([again]):.0f}")
print(f"a file with a small change   written at {row[-1]:>5} tokens/s ({again['predicted_n']} tokens)", flush=True)
print(f"least RAM left for other programs: {least[0]:.1f} GB\n| {' | '.join(row)} | {least[0]:.1f} GB |")
