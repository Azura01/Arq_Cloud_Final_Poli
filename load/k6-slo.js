// Prueba de carga que valida los SLO de latencia y disponibilidad.
// Uso: k6 run -e BASE_URL=https://.../v1 load/k6-slo.js
// Exporta p95/p99 y falla el job si se violan los umbrales (thresholds).
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE = __ENV.BASE_URL;

export const options = {
  scenarios: {
    ramp: {
      executor: 'ramping-arrival-rate',
      startRate: 5,
      timeUnit: '1s',
      preAllocatedVUs: 50,
      maxVUs: 200,
      stages: [
        { target: 20, duration: '1m' },  // calentamiento
        { target: 100, duration: '2m' }, // carga sostenida -> dispara autoescalado
        { target: 0, duration: '30s' },
      ],
    },
  },
  thresholds: {
    'http_req_duration{endpoint:create}': ['p(95)<300', 'p(99)<800'],
    'http_req_duration{endpoint:get}': ['p(95)<200', 'p(99)<500'],
    http_req_failed: ['rate<0.001'], // SLO 99.9 %
    checks: ['rate>0.999'],
  },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const payload = JSON.stringify({
    customer_id: `load-${__VU}`,
    items: [{ sku: 'SKU-LOAD', quantity: 1, unit_price: '5.00' }],
  });
  const res = http.post(`${BASE}/orders`, payload, {
    headers: { 'Content-Type': 'application/json' },
    tags: { endpoint: 'create' },
  });
  check(res, { 'create 201': (r) => r.status === 201 });

  if (res.status === 201) {
    const id = res.json('order_id');
    const g = http.get(`${BASE}/orders/${id}`, { tags: { endpoint: 'get' } });
    check(g, { 'get 200': (r) => r.status === 200 });
  }
  sleep(0.1);
}
