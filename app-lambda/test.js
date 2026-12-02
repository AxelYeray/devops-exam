'use strict';
// Pruebas sin dependencias: `node test.js`. Simula eventos de ALB y de API Gateway v2.
process.env.BASE_PATH = '/lambda';
process.env.APP_ENV = 'test';
const assert = require('assert');
const { handler } = require('./index');

(async () => {
  const alb = (path, httpMethod = 'GET') => ({ requestContext: { elb: {} }, httpMethod, path, headers: {} });
  const cases = [
    [alb('/health'), 200], [alb('/lambda/health'), 200],
    [alb('/api/pedidos'), 200], [alb('/api/pedidos/2'), 200], [alb('/api/pedidos/99'), 404],
    [alb('/api/reportes'), 200], [alb('/api/reportes/ventas-mensuales'), 200],
    [alb('/api/pedidos', 'POST'), 405], [alb('/otra'), 404],
    [{ rawPath: '/api/reportes', requestContext: { http: { method: 'GET' } } }, 200],
  ];
  for (const [event, status] of cases) {
    const r = await handler(event);
    assert.strictEqual(r.statusCode, status, `${event.path || event.rawPath} esperaba ${status}, obtuvo ${r.statusCode}`);
    assert.ok(r.statusDescription, 'ALB requiere statusDescription');
  }
  const h = JSON.parse((await handler(alb('/lambda/health'))).body);
  assert.strictEqual(h.servicio, 'app-lambda');
  console.log(`OK: ${cases.length} casos`);
})().catch((e) => { console.error(e.message); process.exit(1); });
