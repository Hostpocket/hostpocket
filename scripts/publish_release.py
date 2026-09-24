#!/usr/bin/env python3
"""Publish a Tether release to GitHub WITHOUT the gh CLI (not installed here).

Usage: publish_release.py VERSION [--asset path]... [--appcast sig length]
- creates/reuses the vVERSION release on ggaryaman12/tether-releases
- uploads every --asset (clobbers)
- with --appcast, rewrites appcast.xml (newest item only for now)
Token comes from the git credential store (same auth git push uses).
"""
import base64
import json
import subprocess
import sys
import urllib.request
import urllib.error
from datetime import datetime, timezone
from pathlib import Path

REPO = "ggaryaman12/tether-releases"


def token() -> str:
    out = subprocess.run(["git", "credential", "fill"],
                         input="protocol=https\nhost=github.com\n",
                         capture_output=True, text=True).stdout
    for line in out.splitlines():
        if line.startswith("password="):
            return line.split("=", 1)[1]
    raise SystemExit("no github token in git credential store")


def api(path: str, data=None, method=None, raw: bytes | None = None,
        content_type="application/json", host="api.github.com"):
    req = urllib.request.Request(
        f"https://{host}{path}",
        data=raw if raw is not None else (json.dumps(data).encode() if data else None),
        headers={"Authorization": f"Bearer {TOKEN}",
                 "Content-Type": content_type},
        method=method or ("POST" if (data or raw) else "GET"))
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        return {"_error": e.code, "_body": e.read().decode()[:200]}


def main():
    version = sys.argv[1]
    assets, appcast = [], None
    args = sys.argv[2:]
    while args:
        if args[0] == "--asset":
            assets.append(Path(args[1])); args = args[2:]
        elif args[0] == "--appcast":
            appcast = (args[1], args[2]); args = args[3:]
        else:
            raise SystemExit(f"unknown arg {args[0]}")

    rel = api(f"/repos/{REPO}/releases", {"tag_name": f"v{version}",
              "name": f"Tether {version}", "body": f"Tether {version}"})
    if "_error" in rel:  # exists
        rel = api(f"/repos/{REPO}/releases/tags/v{version}")
    rid = rel["id"]
    existing = {a["name"]: a["id"] for a in rel.get("assets", [])}
    print(f"release v{version} id={rid}")

    # Each asset is uploaded under BOTH its given name AND a stable, version-
  # less alias (tether-macos-0.15.0.zip -> also tether-macos.zip) so the
  # website's fixed `releases/latest/download/tether-<os>.<ext>` links never
  # break across versions. Stable-alias regex strips a -X.Y.Z before the ext.
    import re
    for p in assets:
        names = [p.name]
        alias = re.sub(r'-\d+\.\d+\.\d+(\.\w+)$', r'\1', p.name)
        if alias != p.name:
            names.append(alias)
        data = p.read_bytes()
        for name in names:
            if name in existing:  # clobber
                api(f"/repos/{REPO}/releases/assets/{existing[name]}",
                    method="DELETE")
            r = api(f"/repos/{REPO}/releases/{rid}/assets?name={name}",
                    raw=data, content_type="application/octet-stream",
                    host="uploads.github.com")
            print("uploaded:", r.get("name") or r)

    if appcast:
        sig, length = appcast
        pubdate = datetime.now(timezone.utc).strftime(
            "%a, %d %b %Y %H:%M:%S +0000")
        url = (f"https://github.com/{REPO}/releases/download/"
               f"v{version}/tether-macos-{version}.zip")
        cast = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Tether</title>
    <item>
      <title>Tether {version}</title>
      <pubDate>{pubdate}</pubDate>
      <sparkle:version>{version}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
      <enclosure url="{url}" sparkle:edSignature="{sig}" length="{length}" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
"""
        cur = api(f"/repos/{REPO}/contents/appcast.xml")
        body = {"message": f"appcast: {version}",
                "content": base64.b64encode(cast.encode()).decode()}
        if "sha" in cur:
            body["sha"] = cur["sha"]
        r = api(f"/repos/{REPO}/contents/appcast.xml", body, method="PUT")
        print("appcast:", r.get("commit", {}).get("sha", r)[:8]
              if isinstance(r.get("commit", {}).get("sha", ""), str) else r)


TOKEN = token()
if __name__ == "__main__":
    main()
