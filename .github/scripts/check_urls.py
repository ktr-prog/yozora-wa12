"""every pinned download of core/*.json asked once, so a moved archive shows before the build reaches it"""
import json
import sys
import urllib.request
from pathlib import Path


def addresses(value):
    if isinstance(value, dict):
        for key, item in value.items():
            if key in ("url", "mirrors"):
                for url in item if isinstance(item, list) else [item]:
                    if isinstance(url, str) and url.startswith("http"):
                        yield url
            else:
                yield from addresses(item)
    elif isinstance(value, list):
        for item in value:
            yield from addresses(item)


dead = []
for path in sorted(Path("core").glob("*.json")):
    for url in addresses(json.loads(path.read_text())):
        if url.endswith(".git"):
            continue
        try:
            request = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "curl/8"})
            status = urllib.request.urlopen(request, timeout=30).status
        except urllib.error.HTTPError as error:
            status = error.code
        except OSError as error:
            status = str(error)
        print(f"{status}  {path.name}  {url}", flush=True)
        if status != 200:
            dead.append(url)
print(f"{len(dead)} address(es) did not answer 200" if dead else "every address answered")
sys.exit(0)
