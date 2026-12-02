'use strict';
// app-ecs: servicio HTTP en Node.js sin dependencias externas.
// Contextos: /health, /api/clientes[/{id}], /api/productos[/{id}], /api/info
//
// Variables de entorno:
//   PORT       Puerto de escucha (default 3000)
//   APP_ENV    Ambiente: desarrollo | qa | prod (default desarrollo)
//   BASE_PATH  Prefijo opcional (ej. /ecs). Si la ruta empieza con él, se quita
//              antes de enrutar; así /ecs/health y /health llegan al mismo handler.
//   APP_VERSION Versión/commit de la imagen (lo inyecta el pipeline)

const http = require('http');

const PORT = parseInt(process.env.PORT || '3000', 10);
const APP_ENV = process.env.APP_ENV || 'desarrollo';
const BASE_PATH = (process.env.BASE_PATH || '').replace(/\/+$/, '');
const APP_VERSION = process.env.APP_VERSION || 'local';
const SERVICE = 'app-ecs';
const startedAt = new Date();

const clientes = [
  { id: 1, nombre: 'Ana Torres', email: 'ana@example.com' },
  { id: 2, nombre: 'Luis Pérez', email: 'luis@example.com' },
  { id: 3, nombre: 'María López', email: 'maria@example.com' },
];
const productos = [
  { id: 1, nombre: 'Teclado', precio: 499.0 },
  { id: 2, nombre: 'Mouse', precio: 249.5 },
  { id: 3, nombre: 'Monitor 24"', precio: 2899.0 },
];

function send(res, status, body) {
  const payload = JSON.stringify(body);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(payload),
    'X-Service': SERVICE,
    'X-App-Env': APP_ENV,
  });
  res.end(payload);
}

function stripBase(pathname) {
  if (BASE_PATH && (pathname === BASE_PATH || pathname.startsWith(BASE_PATH + '/'))) {
    return pathname.slice(BASE_PATH.length) || '/';
  }
  return pathname;
}

function collection(res, items, id, nombre) {
  if (id === undefined) return send(res, 200, { servicio: SERVICE, ambiente: APP_ENV, total: items.length, data: items });
  const item = items.find((x) => String(x.id) === id);
  if (!item) return send(res, 404, { error: `${nombre} ${id} no encontrado` });
  return send(res, 200, { servicio: SERVICE, ambiente: APP_ENV, data: item });
}

function route(req, res) {
  const url = new URL(req.url, 'http://localhost');
  const path = stripBase(url.pathname).replace(/\/+$/, '') || '/';

  if (req.method !== 'GET') return send(res, 405, { error: 'Método no permitido' });

  if (path === '/health') {
    return send(res, 200, { status: 'ok', servicio: SERVICE, ambiente: APP_ENV, version: APP_VERSION });
  }
  if (path === '/api/info') {
    return send(res, 200, {
      servicio: SERVICE,
      ambiente: APP_ENV,
      version: APP_VERSION,
      basePath: BASE_PATH || '/',
      node: process.version,
      iniciado: startedAt.toISOString(),
      uptimeSegundos: Math.round(process.uptime()),
    });
  }

  let m = path.match(/^\/api\/clientes(?:\/([^/]+))?$/);
  if (m) return collection(res, clientes, m[1], 'Cliente');
  m = path.match(/^\/api\/productos(?:\/([^/]+))?$/);
  if (m) return collection(res, productos, m[1], 'Producto');

  return send(res, 404, { error: 'Ruta no encontrada', ruta: url.pathname, servicio: SERVICE });
}

const server = http.createServer((req, res) => {
  try {
    route(req, res);
  } catch (err) {
    console.error(JSON.stringify({ level: 'error', msg: err.message }));
    send(res, 500, { error: 'Error interno' });
  }
  console.log(JSON.stringify({ level: 'info', method: req.method, path: req.url, status: res.statusCode }));
});

if (require.main === module) {
  server.listen(PORT, () => {
    console.log(JSON.stringify({ level: 'info', msg: `${SERVICE} escuchando`, port: PORT, env: APP_ENV, basePath: BASE_PATH || '/' }));
  });
  // ECS manda SIGTERM al detener la tarea: cerramos limpio.
  process.on('SIGTERM', () => server.close(() => process.exit(0)));
}

module.exports = { server };
