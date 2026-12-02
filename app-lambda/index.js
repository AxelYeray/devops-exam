'use strict';
// app-lambda: función para AWS Lambda (handler index.handler), sin dependencias.
// Contextos: /health, /api/pedidos[/{id}], /api/reportes[/{id}]
//
// Funciona detrás de un ALB (target group tipo Lambda) y también con
// API Gateway HTTP API o Function URL (eventos v2 con rawPath).
//
// Variables de entorno:
//   APP_ENV     desarrollo | qa | prod (default desarrollo)
//   BASE_PATH   Prefijo opcional (ej. /lambda) que se quita antes de enrutar
//   APP_VERSION Versión/commit (lo inyecta el pipeline)

const APP_ENV = process.env.APP_ENV || 'desarrollo';
const BASE_PATH = (process.env.BASE_PATH || '').replace(/\/+$/, '');
// AWS_LAMBDA_FUNCTION_VERSION la pone Lambda sola: muestra la versión publicada que atiende (vía alias "live").
const APP_VERSION = process.env.APP_VERSION || process.env.AWS_LAMBDA_FUNCTION_VERSION || 'local';
const SERVICE = 'app-lambda';

const pedidos = [
  { id: 1, clienteId: 1, total: 748.5, estado: 'entregado' },
  { id: 2, clienteId: 2, total: 2899.0, estado: 'en camino' },
  { id: 3, clienteId: 3, total: 499.0, estado: 'pendiente' },
];
const reportes = [
  { id: 'ventas-mensuales', titulo: 'Ventas del mes', valor: pedidos.reduce((s, p) => s + p.total, 0) },
  { id: 'pedidos-por-estado', titulo: 'Pedidos por estado',
    valor: pedidos.reduce((acc, p) => ({ ...acc, [p.estado]: (acc[p.estado] || 0) + 1 }), {}) },
];

function response(statusCode, body) {
  // Formato válido para ALB (statusDescription) y para API Gateway / Function URL.
  const text = { 200: 'OK', 404: 'Not Found', 405: 'Method Not Allowed', 500: 'Internal Server Error' }[statusCode] || '';
  return {
    statusCode,
    statusDescription: `${statusCode} ${text}`.trim(),
    isBase64Encoded: false,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'X-Service': SERVICE,
      'X-App-Env': APP_ENV,
    },
    body: JSON.stringify(body),
  };
}

function stripBase(p) {
  if (BASE_PATH && (p === BASE_PATH || p.startsWith(BASE_PATH + '/'))) return p.slice(BASE_PATH.length) || '/';
  return p;
}

function collection(items, id, nombre) {
  if (id === undefined) return response(200, { servicio: SERVICE, ambiente: APP_ENV, total: items.length, data: items });
  const item = items.find((x) => String(x.id) === id);
  if (!item) return response(404, { error: `${nombre} ${id} no encontrado` });
  return response(200, { servicio: SERVICE, ambiente: APP_ENV, data: item });
}

exports.handler = async (event = {}) => {
  const method = event.httpMethod || event.requestContext?.http?.method || 'GET';
  const rawPath = event.path || event.rawPath || '/';
  const path = stripBase(rawPath).replace(/\/+$/, '') || '/';
  console.log(JSON.stringify({ level: 'info', method, path: rawPath }));

  try {
    if (method !== 'GET') return response(405, { error: 'Método no permitido' });
    if (path === '/health') return response(200, { status: 'ok', servicio: SERVICE, ambiente: APP_ENV, version: APP_VERSION });

    let m = path.match(/^\/api\/pedidos(?:\/([^/]+))?$/);
    if (m) return collection(pedidos, m[1], 'Pedido');
    m = path.match(/^\/api\/reportes(?:\/([^/]+))?$/);
    if (m) return collection(reportes, m[1], 'Reporte');

    return response(404, { error: 'Ruta no encontrada', ruta: rawPath, servicio: SERVICE });
  } catch (err) {
    console.error(JSON.stringify({ level: 'error', msg: err.message }));
    return response(500, { error: 'Error interno' });
  }
};
