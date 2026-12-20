#!/usr/bin/env python3
# Set chrome://flags experiments on the Air via CDP tunnel :19222. Usage: set_flags.py id=OptionText ...
import json, sys, urllib.request, websocket
BASE = "http://127.0.0.1:19222"
pages = json.load(urllib.request.urlopen(BASE + "/json/list"))
pg = next(p for p in pages if p["type"] == "page" and p["url"].startswith("chrome://flags"))
ws = websocket.create_connection(pg["webSocketDebuggerUrl"], timeout=30, suppress_origin=True)
want = dict(a.split("=", 1) for a in sys.argv[1:])
js = r"""
((want) => {
  const res = {};
  const walk = (root) => root.querySelectorAll('*').forEach(el => {
    if (el.shadowRoot) walk(el.shadowRoot);
    if (el.classList && el.classList.contains('experiment') && want[el.id] !== undefined) {
      const sel = el.querySelector('select') || (el.shadowRoot && el.shadowRoot.querySelector('select'));
      if (!sel) { res[el.id] = 'no select'; return; }
      const i = Array.from(sel.options).findIndex(o => o.text === want[el.id]);
      if (i < 0) { res[el.id] = 'option not found'; return; }
      sel.selectedIndex = i;
      sel.dispatchEvent(new Event('change', {bubbles: true}));
      res[el.id] = 'set ' + sel.options[i].text;
    }
  });
  walk(document);
  return JSON.stringify(res);
})(%s)
""" % json.dumps(want)
ws.send(json.dumps({"id": 1, "method": "Runtime.evaluate", "params": {"expression": js, "returnByValue": True}}))
while True:
    r = json.loads(ws.recv())
    if r.get("id") == 1:
        print(r["result"]["result"].get("value", r)); break
