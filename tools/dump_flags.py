#!/usr/bin/env python3
# Dump chrome://flags experiments from the Air via the CDP tunnel on :19222 (uses/creates a page via HTTP API).
import json, sys, time, urllib.request, websocket
BASE = "http://127.0.0.1:19222"
pages = json.load(urllib.request.urlopen(BASE + "/json/list"))
pg = next((p for p in pages if p["type"] == "page" and p["url"].startswith("chrome://flags")), None)
if not pg:
    req = urllib.request.Request(BASE + "/json/new?chrome://flags", method="PUT")
    pg = json.load(urllib.request.urlopen(req))
    time.sleep(4)
ws = websocket.create_connection(pg["webSocketDebuggerUrl"], timeout=30, suppress_origin=True)
mid = 0
def call(method, params=None):
    global mid
    mid += 1
    ws.send(json.dumps({"id": mid, "method": method, "params": params or {}}))
    while True:
        r = json.loads(ws.recv())
        if r.get("id") == mid:
            if "error" in r: raise RuntimeError(r["error"])
            return r["result"]
js = r"""
(() => {
  const out = [];
  const walk = (root) => {
    root.querySelectorAll('*').forEach(el => {
      if (el.shadowRoot) walk(el.shadowRoot);
      if (el.classList && el.classList.contains('experiment') && el.id) {
        const q = s => el.querySelector(s) || (el.shadowRoot && el.shadowRoot.querySelector(s));
        const t = s => { const n = q(s); return n ? n.innerText.trim() : ''; };
        const sel = q('select');
        out.push({id: el.id, name: t('.experiment-name, h2'), desc: t('.description'),
                  state: sel ? sel.options[sel.selectedIndex].text : '',
                  options: sel ? Array.from(sel.options).map(o => o.text) : []});
      }
    });
  };
  walk(document);
  return JSON.stringify(out);
})()
"""
res = call("Runtime.evaluate", {"expression": js, "returnByValue": True})
data = json.loads(res["result"]["value"])
json.dump(data, open(sys.argv[1] if len(sys.argv) > 1 else "flags.json", "w"), indent=1)
print(len(data), "experiments; page", pg["id"])
