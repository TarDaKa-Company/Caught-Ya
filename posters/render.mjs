// node render.mjs <file.html> <out.png> <scale>
import { spawn } from 'child_process';
const [,, file, out, scale = '1'] = process.argv;
const list = await (await fetch('http://127.0.0.1:9333/json/new?about:blank', { method: 'PUT' })).json();
const ws = new WebSocket(list.webSocketDebuggerUrl);
await new Promise(r => ws.onopen = r);
let id = 0; const pending = {};
ws.onmessage = e => { const m = JSON.parse(e.data); if (m.id && pending[m.id]) { pending[m.id](m); delete pending[m.id]; } };
const send = (method, params = {}) => new Promise(r => { const i = ++id; pending[i] = r; ws.send(JSON.stringify({ id: i, method, params })); });
await send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 750, deviceScaleFactor: +scale, mobile: false });
await send('Page.navigate', { url: 'file://' + file });
await new Promise(r => setTimeout(r, 2500));
await send('Runtime.evaluate', { expression: 'document.fonts.ready.then(()=>1)', awaitPromise: true });
const r = await send('Page.captureScreenshot', { format: 'png', clip: { x: 0, y: 0, width: 1280, height: 750, scale: 1 } });
(await import('fs')).writeFileSync(out, Buffer.from(r.result.data, 'base64'));
await fetch('http://127.0.0.1:9333/json/close/' + list.id);
console.log('ok', out);
process.exit(0);
