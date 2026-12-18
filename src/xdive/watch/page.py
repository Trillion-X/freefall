"""The live-watch page: one static HTML page that reads its own job's events every second.

The page never invents text. Every line it shows is an event from the store (store.py), and
it writes event text with textContent, never as HTML.
"""

PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Live watch</title>
<style>
:root { color-scheme: light dark; --bg: #f6f6f4; --fg: #1d1d1b; --muted: #6b6b66; --line: #d9d9d4; --bad: #b42318; --ok: #1f7a3a; }
@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { --bg: #161615; --fg: #ecece8; --muted: #9b9b94; --line: #33332f; --bad: #ff8a80; --ok: #7fd29a; } }
:root[data-theme="dark"] { --bg: #161615; --fg: #ecece8; --muted: #9b9b94; --line: #33332f; --bad: #ff8a80; --ok: #7fd29a; }
body { margin: 0; background: var(--bg); color: var(--fg); font: 16px/1.5 -apple-system, system-ui, sans-serif; }
main { max-width: 760px; margin: 0 auto; padding: 24px 16px 48px; }
h1 { font-size: 22px; margin: 0 0 4px; text-wrap: balance; }
h2 { font-size: 15px; margin: 28px 0 8px; color: var(--muted); font-weight: 600; }
.now { font-size: 18px; margin: 8px 0 0; text-wrap: pretty; }
.meta { color: var(--muted); font-size: 14px; }
ol, ul { list-style: none; margin: 0; padding: 0; }
li { border-top: 1px solid var(--line); padding: 8px 0; display: grid; grid-template-columns: 96px 1fr; gap: 12px; }
li .when { color: var(--muted); font-variant-numeric: tabular-nums; font-size: 14px; }
li.failed .text { color: var(--bad); }
li.check .text { color: var(--ok); }
.empty { color: var(--muted); }
</style>
</head>
<body>
<main data-screen="app">
  <h1 id="title">Live watch</h1>
  <p class="now" id="now"></p>
  <p class="meta" id="state"></p>
  <h2>Steps and checks</h2>
  <ol id="steps"></ol>
  <h2>Words heard</h2>
  <ul id="words"></ul>
</main>
<script>
(function () {
  var job = decodeURIComponent(location.pathname.split("/").pop());
  var after = 0, events = [], words = [];
  var titleEl = document.getElementById("title"), nowEl = document.getElementById("now"),
      stateEl = document.getElementById("state"), stepsEl = document.getElementById("steps"),
      wordsEl = document.getElementById("words");
  var fmt = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit", second: "2-digit", timeZoneName: "short" });
  function row(list, cls, when, text) {
    var li = document.createElement("li");
    if (cls) li.className = cls;
    var w = document.createElement("span"); w.className = "when"; w.textContent = when;
    var t = document.createElement("span"); t.className = "text"; t.textContent = text;
    li.appendChild(w); li.appendChild(t); list.appendChild(li);
  }
  function render() {
    stepsEl.textContent = ""; wordsEl.textContent = "";
    var last = null;
    events.forEach(function (e) {
      var cls = e.kind === "failed" ? "failed" : (e.kind === "check" ? "check" : "");
      row(stepsEl, cls, fmt.format(new Date(e.ts * 1000)), e.text);
      if (e.kind !== "silence") last = e;
    });
    if (!events.length) { var p = document.createElement("li"); p.className = "empty"; p.textContent = "No events yet."; stepsEl.appendChild(p); }
    words.forEach(function (w) { row(wordsEl, "", fmt.format(new Date(w.ts * 1000)), w.text); });
    if (!words.length) { var q = document.createElement("li"); q.className = "empty"; q.textContent = "No words heard yet."; wordsEl.appendChild(q); }
    nowEl.textContent = last ? "Now: " + last.text : "Waiting for the first event.";
  }
  function poll() {
    fetch("/watch/" + encodeURIComponent(job) + ".json?after=" + after, { cache: "no-store" })
      .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then(function (d) {
        titleEl.textContent = d.title || "Live watch";
        events = events.concat(d.events); words = words.concat(d.words);
        after = d.last_seq;
        var parts = [d.state === "finished" ? "Job finished" : "Job running"];
        parts.push(d.progress ? "progress speech on" : "progress speech off");
        stateEl.textContent = parts.join(" · ");
        render();
        setTimeout(poll, 1000);
      })
      .catch(function () { stateEl.textContent = "No live link to this job right now. Retrying."; setTimeout(poll, 2000); });
  }
  poll();
})();
</script>
</body>
</html>
"""
