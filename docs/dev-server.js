// 待办内测版本地服务：只在本机 127.0.0.1:8765 提供 docs 目录
// 额外提供 /__reload 接口，返回 prototype.html 的修改时间，供页面自动刷新
const http = require('http');
const fs = require('fs');
const path = require('path');
const url = require('url');

const ROOT = __dirname;
const PORT = 8765;
const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.json': 'application/json; charset=utf-8',
  '.ico': 'image/x-icon'
};

const server = http.createServer((req, res) => {
  const parsed = url.parse(req.url, true);

  if (parsed.pathname === '/__reload') {
    try {
      const st = fs.statSync(path.join(ROOT, 'prototype.html'));
      res.writeHead(200, { 'Content-Type': 'text/plain', 'Cache-Control': 'no-store' });
      res.end(String(st.mtimeMs));
    } catch (e) {
      res.writeHead(500, { 'Cache-Control': 'no-store' });
      res.end('0');
    }
    return;
  }

  let p = decodeURIComponent(parsed.pathname || '/');
  if (p === '/') p = '/prototype.html';
  const file = path.join(ROOT, p);
  if (!file.startsWith(ROOT)) {
    res.writeHead(403);
    res.end('forbidden');
    return;
  }

  fs.readFile(file, (err, data) => {
    if (err) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('not found');
      return;
    }
    const type = MIME[path.extname(file).toLowerCase()] || 'application/octet-stream';
    res.writeHead(200, { 'Content-Type': type, 'Cache-Control': 'no-store' });
    res.end(data);
  });
});

server.listen(PORT, '127.0.0.1', () => {
  console.log('todo-demo serving at http://127.0.0.1:' + PORT + '/');
});
