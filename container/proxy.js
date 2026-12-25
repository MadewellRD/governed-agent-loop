// The only way out of a seat's network (SEAT-092). An HTTP CONNECT proxy that
// reaches the hosts named on its command line, on port 443, and nothing else.
// It logs each decision with the host name and never sees decrypted traffic.
'use strict';
const http = require('http');
const net = require('net');

const allowed = new Set(process.argv.slice(2).map((h) => h.toLowerCase()));

const server = http.createServer((req, res) => {
  console.log('DENY not-connect');
  res.writeHead(403, { 'content-type': 'text/plain' });
  res.end('GAL proxy: refused\n');
});

server.on('connect', (req, client, head) => {
  client.on('error', () => {});
  const m = /^([a-z0-9.-]+):([0-9]+)$/.exec(String(req.url).toLowerCase());
  if (!m || m[2] !== '443' || !allowed.has(m[1])) {
    console.log('DENY ' + JSON.stringify(String(req.url).slice(0, 200)));
    client.end('HTTP/1.1 403 Forbidden\r\n\r\n');
    return;
  }
  console.log('ALLOW ' + m[1]);
  const upstream = net.connect(443, m[1], () => {
    client.write('HTTP/1.1 200 OK\r\n\r\n');
    upstream.write(head);
    upstream.pipe(client);
    client.pipe(upstream);
  });
  upstream.on('error', () => client.destroy());
  client.on('close', () => upstream.destroy());
});

if (allowed.size === 0) {
  console.error('GAL proxy: no host is allowed; refusing to start');
  process.exit(1);
}
process.on('SIGTERM', () => process.exit(0));
server.listen(3128, '0.0.0.0', () => console.log('READY'));
