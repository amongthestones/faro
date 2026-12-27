/// The page itself. Plain system look, light and dark.
let phonePageHTML = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="Faro">
<meta name="color-scheme" content="light dark">
<link rel="apple-touch-icon" href="/icon.png">
<link rel="icon" href="/icon.png">
<title>Faro</title>
<style>
:root { --page: #f2f2f7; --group: #fff; --text: #000; --quiet: #63636a; --line: #d8d8dc; --press: #e3e3e8; --on: #248a3d; --bad: #b3261e; }
@media (prefers-color-scheme: dark) {
  :root { --page: #000; --group: #1c1c1e; --text: #fff; --quiet: #a1a1a8; --line: #38383a; --press: #2c2c2e; --on: #30d158; --bad: #ff8a80; }
}
* { box-sizing: border-box; }
body { margin: 0 auto; max-width: 40rem; background: var(--page); color: var(--text); font: -apple-system-body; font-family: -apple-system, system-ui, sans-serif;
  padding: calc(env(safe-area-inset-top) + 1rem) max(1rem, env(safe-area-inset-right)) calc(env(safe-area-inset-bottom) + 2rem) max(1rem, env(safe-area-inset-left)); -webkit-text-size-adjust: 100%; }
h1 { font-size: 2em; margin: .5rem 0 1rem; }
h2 { font-size: .85em; font-weight: 400; color: var(--quiet); margin: 1.5rem 1rem .4rem; }
ul { list-style: none; margin: 0; padding: 0; background: var(--group); border-radius: 12px; overflow: hidden; }
li { display: flex; }
li + li { border-top: 1px solid var(--line); }
button { display: flex; align-items: center; justify-content: space-between; gap: 1rem; width: 100%; min-height: 48px; padding: .6rem 1rem; border: 0; background: none; color: inherit; font: inherit; text-align: left; overflow-wrap: anywhere; touch-action: manipulation; }
button:active, button[aria-busy=true] { background: var(--press); }
button:focus-visible { outline: 3px solid var(--on); outline-offset: -3px; }
button span:last-child { color: var(--quiet); font-size: .85em; flex: none; }
.on span:last-child { color: var(--on); }
.stop { flex: none; width: auto; color: var(--bad); font-size: .85em; border-left: 1px solid var(--line); }
#message { margin: 0 1rem; color: var(--bad); }
#app { margin: 1.5rem 1rem; font-size: .85em; }
#app a { color: var(--on); }
#message:empty { display: none; }
</style>
</head>
<body>
<h1>Faro</h1>
<p id="message" role="status"></p>
<main id="list"></main>
<p id="app"><a>Use this Mac in the Faro app</a></p>
<script>
const list = document.getElementById("list"), message = document.getElementById("message");
let busy = false;
document.querySelector("#app a").href = "faro://connect?mac=" + encodeURIComponent(location.origin);

async function load() {
  if (busy) return;
  try {
    const sites = await (await fetch("/sites")).json();
    if (busy) return;
    list.replaceChildren(...group("Running", sites.filter(s => s.isRunning)), ...group("Not running", sites.filter(s => !s.isRunning)));
    message.textContent = sites.length ? "" : "No sites in the sites folder.";
  } catch {
    message.textContent = "The Mac isn't answering. It may be asleep, or Tailscale may be off.";
  }
}

function group(title, sites) {
  if (!sites.length) return [];
  const heading = document.createElement("h2"), ul = document.createElement("ul");
  heading.textContent = title;
  for (const site of sites) {
    const li = document.createElement("li"), button = document.createElement("button"), name = document.createElement("span"), state = document.createElement("span");
    name.textContent = site.name;
    state.textContent = site.isRunning ? "Open" : "Start";
    if (site.isRunning) button.className = "on";
    button.append(name, state);
    button.onclick = () => open(site, button, state);
    li.append(button);
    if (site.isRunning) {
      const quit = document.createElement("button");
      quit.className = "stop";
      quit.textContent = "Stop";
      quit.setAttribute("aria-label", "Stop " + site.name);
      quit.onclick = () => stop(site, quit);
      li.append(quit);
    }
    ul.append(li);
  }
  return [heading, ul];
}

async function open(site, button, state, restart = false) {
  if (busy) return;
  busy = true;
  message.textContent = "";
  button.setAttribute("aria-busy", "true");
  state.textContent = site.isRunning && !restart ? "Opening…" : "Starting…";
  let result;
  try {
    const query = new URLSearchParams({ site: site.name, restart: restart ? "1" : "0" });
    result = await (await fetch("/open?" + query, { method: "POST", headers: { "X-Faro": "1" } })).json();
  } catch {
    result = { error: "The Mac stopped answering." };
  }
  busy = false;
  if (result.needsRestart && confirm(site.name + " was started in a way the phone can't open. Restart it?")) {
    return open(site, button, state, true);
  }
  if (result.url) location.href = result.url;
  await load();
  if (result.error) { message.textContent = result.error; scrollTo(0, 0); }
}

async function stop(site, button) {
  if (busy) return;
  if (site.isStartedElsewhere && !confirm(site.name + " wasn't started by Faro, so Claude may be using it. Stop it?")) return;
  busy = true;
  message.textContent = "";
  button.setAttribute("aria-busy", "true");
  button.textContent = "Stopping…";
  let result;
  try {
    result = await (await fetch("/stop?" + new URLSearchParams({ site: site.name }), { method: "POST", headers: { "X-Faro": "1" } })).json();
  } catch {
    result = { error: "The Mac stopped answering." };
  }
  busy = false;
  await load();
  if (result.error) { message.textContent = result.error; scrollTo(0, 0); }
}

addEventListener("pageshow", load);
document.addEventListener("visibilitychange", () => { if (!document.hidden) load(); });
</script>
</body>
</html>
"""#
