'use strict';
// Pruebas de humo sin dependencias: `node test.js`. Las corre CodeBuild antes de construir la imagen.
process.env.BASE_PATH = '/ecs';
process.env.APP_ENV = 'test';
const assert = require('assert');
const http = require('http');
const { server } = require('./server');

function get(port, path) {
  return new Promise((resolve, reject) => {
    http.get({ port, path }, (res) => {
      let data = '';
      res.on('data', (c) => (data += c));
      res.on('end', () => resolve({ status: res.statusCode, body: JSON.parse(data) }));
    }).on('error', reject);
  });
}

server.listen(0, async () => {
  const { port } = server.address();
  try {
    const cases = [
      ['/health', 200], ['/ecs/health', 200], ['/api/info', 200],
      ['/api/clientes', 200], ['/api/clientes/1', 200], ['/api/clientes/99', 404],
      ['/api/productos', 200], ['/api/productos/2', 200], ['/no-existe', 404],
    ];
    for (const [path, status] of cases) {
      const r = await get(port, path);
      assert.strictEqual(r.status, status, `${path} esperaba ${status}, obtuvo ${r.status}`);
    }
    const h = await get(port, '/ecs/health');
    assert.strictEqual(h.body.servicio, 'app-ecs');
    console.log(`OK: ${cases.length} casos`);
    server.close();
  } catch (e) {
    console.error(e.message);
    process.exit(1);
  }
});
