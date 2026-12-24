"""Download records copied off the phone.

`recent <files.json> <days> <most>`: folders changed lately, newest first.
`where <meta.json>`: the path of a converted download's package, if it is one.
`checked <files.json>`: every converted download there, by its repair.json.
`show <folder>`: what each copied record says, and how its check went.
"""
import datetime, json, pathlib, sys, urllib.parse

if sys.argv[1] == "recent":
    since = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=float(sys.argv[3]))
    found = []
    for f in json.load(open(sys.argv[2]))["result"]["files"]:
        at = datetime.datetime.fromisoformat(f["metadata"]["lastModDate"].replace("Z", "+00:00"))
        if f["resources"]["isDirectory"] and at > since:
            found.append((at, f["name"]))
    print("\n".join(n for _, n in sorted(found, reverse=True)[: int(sys.argv[4])]))
elif sys.argv[1] == "checked":
    print("\n".join(sorted({f["relativePath"].split("/")[-2] for f in json.load(open(sys.argv[2]))["result"]["files"]
                            if f["relativePath"].endswith("/repair.json")})))
elif sys.argv[1] == "where":
    r = json.load(open(sys.argv[2]))
    print(urllib.parse.unquote(r.get("record", r).get("hlsPath") or ""))
else:
    for meta in sorted(pathlib.Path(sys.argv[2]).glob("*/meta.json")):
        r = json.load(open(meta))
        r = r.get("record", r)
        note = meta.parent / "repair.json"
        said = ""
        if note.exists():
            n = json.load(open(note))
            said = "check v{} mended {} left {}{}".format(n.get("version"), n.get("mended"), n.get("left"), " UNREAD" if n.get("unread") else "")
        if r.get("fetchedAgain"):
            said += " MADE AGAIN"
        if r.get("remadePath"):
            said += " (new copy waiting to go on)"
        # Named fields only: a record can hold an address with the server's key in it.
        print(" | ".join(str(x) for x in (meta.parent.name, r.get("title") or r.get("name"), r.get("quality"),
                                          r.get("status"), r.get("loadedFraction"), said, r.get("fault") or "")))
