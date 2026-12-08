// Prueba de carga contra los SLO (Entrega 3). Uso:
//   k6 run -e GATEWAY_URL=https://... -e API_KEY=... load/k6-slo.js
// Falla (código != 0) si se violan los umbrales: queda como validación del pipeline.
import http from 'k6/http';
import { check } from 'k6';
import { uuidv4 } from 'https://jslib.k6.io/k6-utils/1.4.0/index.js';

export const options = {
  scenarios: {
    rampa: {
      executor: 'ramping-arrival-rate',
      startRate: 2, timeUnit: '1s', preAllocatedVUs: 20, maxVUs: 100,
      stages: [
        { target: 5, duration: '1m' },   // calentamiento (1 instancia)
        { target: 8, duration: '2m' },   // carga sostenida bajo la cuota de 600/min
        { target: 0, duration: '30s' },
      ],
    },
  },
  thresholds: {
    'http_req_duration{endpoint:eventos}': ['p(95)<300', 'p(99)<1000'],
    'checks{tipo:aceptado}': ['rate>0.999'],   // SLO de disponibilidad 99,9 %
  },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const r = http.post(`${__ENV.GATEWAY_URL}/eventos`,
    JSON.stringify({ tipo_evento: 'TRANSACCION_REGISTRADA', monto: 1000 + __ITER, moneda: 'COP' }),
    { headers: { 'Content-Type': 'application/json', 'x-api-key': __ENV.API_KEY, 'Idempotency-Key': uuidv4() },
      tags: { endpoint: 'eventos' } });
  check(r, { '202 aceptado': (x) => x.status === 202 }, { tipo: 'aceptado' });
}
