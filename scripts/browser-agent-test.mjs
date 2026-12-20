// Drives the web app the way a browser agent does: it reads the page's
// accessibility tree and uses things by role and name, never by position.
//   node scripts/browser-agent-test.mjs <web app url> <computer id> <password> <folder for pictures>
// The computer is app/integration_test/full_host_test.dart. Node 22+.
import { spawn, execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const [, , url, id, password, out] = process.argv;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const chrome = ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/usr/bin/google-chrome'].find(fs.existsSync);
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'hpch'));
fs.mkdirSync(out, { recursive: true });
const proc = spawn(chrome, ['--headless=new', '--remote-debugging-port=9351', `--user-data-dir=${dir}`, '--no-first-run',
  // Test runs must never count as use.
  '--host-resolver-rules=MAP hostpocket-stats.vercel.app ~NOTFOUND', 'about:blank'], { stdio: 'ignore' });
let target;
for (let i = 0; i < 80 && !target; i++) { await sleep(250); try { target = (await (await fetch('http://127.0.0.1:9351/json')).json()).find((t) => t.type === 'page'); } catch {} }
const errors = [];
const tab = async (address) => {
  const ws = new WebSocket(address);
  await new Promise((r) => { ws.onopen = r; });
  let n = 0; const wait = {};
  ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id) wait[m.id]?.(m); else if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text); };
  return (method, params = {}) => new Promise((r) => { wait[++n] = r; ws.send(JSON.stringify({ id: n, method, params })); });
};
let cmd = await tab(target.webSocketDebuggerUrl); // the tab in use
const shot = async (name) => fs.writeFileSync(path.join(out, `${name}.png`), Buffer.from((await cmd('Page.captureScreenshot')).result.data, 'base64'));

/** Everything with a role and a name, as an agent sees it. */
const tree = async () => ((await cmd('Accessibility.getFullAXTree')).result?.nodes ?? [])
  .filter((x) => !x.ignored && x.role?.value)
  .map((x) => ({ role: x.role.value, name: (x.name?.value ?? '').trim(), node: x.backendDOMNodeId }));
const fits = (x, role, name) => (!role || role.includes(x.role)) && (name instanceof RegExp ? name.test(x.name) : x.name === name);
const find = async (role, name, ms = 15000) => {
  const end = Date.now() + ms;
  do { const hit = (await tree()).find((x) => fits(x, role, name)); if (hit) return hit; await sleep(300); } while (Date.now() < end);
  await shot('missing');
  throw new Error(`Nothing with role ${role ?? 'any'} and name ${name}. There is: ${(await tree()).filter((x) => x.name).map((x) => `${x.role} "${x.name.slice(0, 60)}"`).join(', ').slice(0, 3000)}`);
};
const BUTTON = ['button', 'link', 'menuitem', 'tab', 'listitem'], FIELD = ['textbox', 'searchbox'];
const press = async (name, role = BUTTON, ms) => {
  const { node } = await find(role, name, ms);
  await cmd('DOM.scrollIntoViewIfNeeded', { backendNodeId: node });
  const box = (await cmd('DOM.getBoxModel', { backendNodeId: node })).result?.model?.content;
  if (!box) throw new Error(`${name} has no place on the page`);
  const x = (box[0] + box[4]) / 2, y = (box[1] + box[5]) / 2;
  for (const type of ['mousePressed', 'mouseReleased']) await cmd('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
  await sleep(700);
};
/** Like a password manager: set the value, say so, never focus the field. */
const fill = async (name, text) => {
  const { node } = await find(FIELD, name);
  const { objectId } = (await cmd('DOM.resolveNode', { backendNodeId: node })).result.object;
  const r = await cmd('Runtime.callFunctionOn', { objectId, arguments: [{ value: text }], returnByValue: true, functionDeclaration: `function (v) {
    const f = this.matches('input,textarea') ? this : this.querySelector('input,textarea');
    if (!f) return 'no field';
    Object.getOwnPropertyDescriptor(Object.getPrototypeOf(f), 'value').set.call(f, v);
    f.dispatchEvent(new Event('input', { bubbles: true })); f.dispatchEvent(new Event('change', { bubbles: true }));
    return f.tagName + ' ' + f.type + ' ' + f.autocomplete;
  }` });
  return r.result.result.value;
};
const type = async (text) => { await cmd('Input.insertText', { text }); await sleep(300); };

let failed = 0;
/** Back to the dashboard, so one failure doesn't take the rest with it. */
const home = async () => {
  for (let i = 0; i < 6; i++) {
    const t = await tree();
    if (t.some((x) => fits(x, BUTTON, /^terminal/i)) || t.some((x) => fits(x, FIELD, /computer id/i))) return;
    const b = t.find((x) => fits(x, BUTTON, /^(close.*|end|back|go back|dismiss|scrim)$/i));
    if (!b) return;
    await press(b.name, BUTTON, 1000).catch(() => {});
  }
};
const step = async (name, f) => {
  const t = Date.now();
  try { const r = await f();  console.log(`ok    ${name} (${Date.now() - t} ms)${r ? `: ${r}` : ''}`); } catch (e) { failed++; console.log(`FAIL  ${name}: ${e.message}`); await shot(`fail-${failed}`); await home(); }
};

const open = async (address = url) => {
  for (const d of ['Page', 'Runtime', 'DOM', 'Accessibility']) await cmd(`${d}.enable`);
  await cmd('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  await cmd('Page.navigate', { url: address });
};
const textMode = `${url}${url.includes('?') ? '&' : '?'}a11y=1`;
await open();

const skip = async () => { for (let i = 0; i < 12; i++) { const t = await tree(); if (t.some((x) => fits(x, FIELD, /computer id/i))) return; const b = t.find((x) => BUTTON.includes(x.role) && /skip|get started|next|continue|got it/i.test(x.name)); if (b) await press(b.name); else await sleep(1000); } };
await step('text mode is off for people, and easy to find for an agent', async () => {
  await find(['link'], /text mode/i, 20000); await sleep(5000);
  const fields = (await tree()).filter((x) => FIELD.includes(x.role));
  if (fields.length) throw new Error('fields without text mode: typing in the terminal would break');
  await open(textMode);
});
await step('the page has fields with names', async () => { await skip(); await find(FIELD, /computer id/i, 30000); await find(FIELD, /master password/i); await shot('1-start'); });
await step('fields can be filled without focusing them', async () => `${await fill(/computer id/i, id)}; ${await fill(/master password/i, password)}`);
await step('connect by name', async () => { await press(/^connect$/i); await find(BUTTON, /^terminal/i, 40000); await shot('2-dashboard'); });
await step('every button on the dashboard has a name', async () => {
  const t = await tree(), bare = t.filter((x) => ['button', 'link', 'switch', 'checkbox'].includes(x.role) && !x.name);
  if (bare.length) throw new Error(`${bare.length} without a name`);
  return t.filter((x) => x.role === 'button').map((x) => x.name).join(' | ').slice(0, 600);
});
/** Run something in the terminal and read what it printed. */
const runs = async (word) => {
  await press(/^terminal/i); await find(FIELD, /^command/i);
  await fill(/^command/i, `echo $((6*7))-${word} | tee ${out}/${word}.txt`); await press(/^run$/i);
  await find(null, new RegExp(`Terminal output[^]*42-${word}`));
  if (!fs.existsSync(`${out}/${word}.txt`)) throw new Error('the command did not run');
  await shot(`terminal-${word}`);
  await press(/^back$/i); await sleep(500);
  const close = (await tree()).find((x) => fits(x, BUTTON, /^(close|end|leave)/i)); if (close) await press(close.name);
  await find(BUTTON, /^screen/i);
};
await step('terminal: write a command, read its output', () => runs('one'));
await step('screen: every button has a name, Actions opens', async () => {
  await press(/^screen/i); await sleep(3500); await shot('4-screen');
  const bare = (await tree()).filter((x) => x.role === 'button' && !x.name);
  if (bare.length) throw new Error(`without a name: ${(await Promise.all(bare.map(async (x) => (await cmd('DOM.getOuterHTML', { backendNodeId: x.node })).result?.outerHTML?.slice(0, 400)))).join(' || ')}`);
  await press(/^actions/i); await find(null, /open an app/i); await find(null, /send keys/i); await find(null, /paste text/i); await shot('5-actions');
  await press(/^close actions/i); await press(/^(go )?back$/i);
});
let link;
await step('an invitation can be read as text', async () => {
  await press(/ai agents/i); await press(/invite an agent/i); await press(/make its link/i); await sleep(1500);
  const hit = (await tree()).map((x) => x.name).join(' ').match(/https:\/\/\S+\/agent\/#[a-z0-9]{15}\.[a-z0-9]{40}(\.[\w-]+)?/);
  await shot('6-invitation');
  if (!hit) throw new Error('no link in the text of the page');
  link = hit[0];
});
const agent = (...a) => new Promise((ok) => execFile(process.execPath, ['app/web/agent/hostpocket.mjs', link, ...a], { timeout: 60000 }, (e, so, se) => ok(`${so}${se}`.trim())));
await step('the link works: status and a command', async () => {
  if (!link) throw new Error('no link');
  const s = await agent('status'); if (!/"?name"?/.test(s)) throw new Error(s.slice(0, 300));
  const r = await agent('run', 'git --version'); if (!/git version/.test(r)) throw new Error(r.slice(0, 300));
});
await step('a change asks the owner, with what a yes means', async () => {
  if (!link) throw new Error('no link');
  const going = agent('run', `touch ${out}/agent.txt`);
  await press(/^answer/i, BUTTON, 20000);
  await find(null, /allow runs exactly this command/i, 20000); await shot('7-request');
  await press(/^allow$/i);
  const r = await going; if (!fs.existsSync(`${out}/agent.txt`)) throw new Error(r.slice(0, 300));
});
// A second device: another browser profile, so another identity.
await home();
await step('a second device signs in and the first stays connected', async () => {
  const first = cmd;
  const browser = await tab((await (await fetch('http://127.0.0.1:9351/json/version')).json()).webSocketDebuggerUrl);
  const context = (await browser('Target.createBrowserContext')).result.browserContextId;
  const made = (await browser('Target.createTarget', { url: 'about:blank', browserContextId: context })).result.targetId;
  cmd = await tab(`ws://127.0.0.1:9351/devtools/page/${made}`);
  const second = cmd;
  await open(textMode); await skip();
  await fill(/computer id/i, id); await fill(/master password/i, password);
  await press(/^connect$/i); await find(BUTTON, /^terminal/i, 40000);
  await runs('second');
  cmd = first; await runs('first');
  cmd = second; await press(/^screen/i); await sleep(3000); await shot('8-second-screen');
  cmd = first; await press(/^screen/i); await sleep(3000); await shot('9-first-screen');
  const lost = (await tree()).find((x) => /another device|reconnect/i.test(x.name));
  if (lost) throw new Error(`the first device says: ${lost.name}`);
  return (fs.existsSync(`${out}/../status`) && fs.readFileSync(`${out}/../status`, 'utf8')) || '';
});
console.log(errors.length ? `page errors: ${errors.slice(0, 3).join(' / ')}` : 'no page errors');
console.log(failed ? `${failed} steps failed` : 'all steps passed');
proc.kill(); await sleep(300); fs.rmSync(dir, { recursive: true, force: true });
process.exit(failed ? 1 : 0);
