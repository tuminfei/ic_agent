const { createSecureServer, constants } = require('node:http2');
const fs = require('node:fs');
const server = createSecureServer({
  key: fs.readFileSync(process.argv[2]), cert: fs.readFileSync(process.argv[3]), allowHTTP1: true
});
server.on('request', (req, res) => {
  req.resume();
  res.on('error', () => {});
  if (req.url === '/reset') return req.stream.close(constants.NGHTTP2_CANCEL);
  if (req.stream) res.setHeader('x-stream', String(req.stream.id));
  res.setHeader('x-protocol', req.socket.alpnProtocol || 'http/1.1');
  res.setHeader('x-connection', String(req.socket.remotePort));
  setTimeout(() => res.end('ok'), req.url === '/slow' ? 500 : Number(process.env.IC_DELAY_MS || 5));
});
server.listen(0, '127.0.0.1', () => console.log(server.address().port));
