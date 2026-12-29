"""Fills a local dev server with test singers who share packs in Discover, to
show or record reporting and blocking. `make web-demo` runs it.

It signs in through /api/v1/auth/dev, which production doesn't have.
Running it again changes nothing."""
import json
import sys
import time
import urllib.error
import urllib.request
import uuid

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:8080"
NOW = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())

# Name, then packs: name, colour, routines (name, description, seed exercises).
SINGERS = [
    ("Mara Vale", [("Musical Theatre Call", "#C8643B", [
        ("Half-hour call", "Gentle hums into bright, forward vowels.", ["Five-note hum", "Lip roll arpeggio", "Slides on nay", "Ah arpeggio ladder"]),
        ("Between shows", "Short and easy, to stay loose.", ["Five-note mum", "Ng slides"])])]),
    ("Theo Lind", [("Choir Warm Ups", "#D9788C", [
        ("Sunday morning", "Wakes the voice up slowly.", ["Five-note hum", "Downward slides on shoo", "Boop arpeggio"])])]),
    ("Rex Howl", [("Push Till It Hurts", "#D9788C", [
        ("No pain no gain", "Skip the gentle stuff. If your throat burns, sing louder.", ["Ah leaps", "Runs on ee and ah"])])]),
    ("Best Vocal Deals", [("CHEAP LESSONS!!! 90% OFF", "#C8643B", [
        ("Buy now", "Limited offer! Message us for cheap lessons and followers!!!", ["Yeah, five notes down"])])]),
]


def call(method, path, token=None, body=None):
    req = urllib.request.Request(BASE + path, method=method, data=None if body is None else json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    if token:
        req.add_header("Authorization", "Bearer " + token)
    with urllib.request.urlopen(req, timeout=10) as res:
        return json.loads(res.read() or b"{}")


def wait():
    for _ in range(240):
        try:
            return call("GET", "/healthz")
        except (urllib.error.URLError, ConnectionError):
            time.sleep(0.25)
        except json.JSONDecodeError:
            return None
    sys.exit(f"No server at {BASE}. Start one with make web-demo.")


wait()
for name, packs in SINGERS:
    slug = name.lower().replace(" ", "-")
    token = call("POST", "/api/v1/auth/dev?singer=" + slug)["access_token"]
    call("PATCH", "/api/v1/me", token, {"display_name": name})
    library = call("GET", "/api/v1/sync", token)
    exercises = {e["name"]: e["id"] for e in library["exercises"]}
    ident = lambda *parts: str(uuid.uuid5(uuid.NAMESPACE_URL, "ziren-demo/" + "/".join((slug,) + parts)))
    out = {"packs": [], "routines": [], "exercises": []}
    for i, (pack, color, routines) in enumerate(packs):
        out["packs"].append({"id": ident(pack), "updated_at": NOW, "deleted_at": None, "name": pack, "color": color,
                             "sort": i + 1, "shared": True})
        for j, (routine, about, steps) in enumerate(routines):
            out["routines"].append({
                "id": ident(pack, routine), "updated_at": NOW, "deleted_at": None, "pack_id": ident(pack), "name": routine,
                "description": about, "kind": "custom", "target_minutes": 5, "widget_pinned": False, "sort": j, "origin": "user",
                "steps": [{"exercise_id": exercises[s], "repeat_count": 1, "rest_seconds": 0} for s in steps]})
    answer = call("POST", "/api/v1/sync", token, out)
    if answer.get("rejected"):
        sys.exit(f"{name}: the server refused {answer['rejected']}")

print("Discover now lists:", flush=True)
for p in call("GET", "/api/v1/discover")["packs"]:
    print(f"  {p['name']} by {p.get('owner_name')}", flush=True)
