// k6 load test for the cardsharp gateway.
//
//   k6 run loadtest/ingest.js                       # ramp to find the knee
//   PEAK=600 k6 run loadtest/ingest.js              # ramp higher (batches/s)
//   PROFILE=steady RATE=50 DURATION=6m k6 run ...   # constant load (chaos runs)
//
// Each request is a batch of BATCH transactions, the way a payment terminal
// uploads. Transaction ids are unique per run so cmd/audit can match what
// k6 saw acknowledged against what is in Kafka.
import http from 'k6/http';
import { check } from 'k6';
import { Counter, Trend } from 'k6/metrics';

const BASE = __ENV.GATEWAY || 'http://localhost:30080';
const BATCH = parseInt(__ENV.BATCH || '20');
const RUN = __ENV.RUN_ID || `k6-${Date.now().toString(36)}`;
const PROFILE = __ENV.PROFILE || 'ramp';
const PEAK = parseInt(__ENV.PEAK || '200');      // batches/s at the top of the ramp
const CARDS = parseInt(__ENV.CARDS || '200000'); // a big pool keeps each card's pace human

const accepted = new Counter('txns_accepted');
const refused = new Counter('txns_refused');
const batchLatency = new Trend('batch_latency', true);

const ramp = {
  executor: 'ramping-arrival-rate',
  startRate: 10, timeUnit: '1s',
  preAllocatedVUs: 50, maxVUs: 400,
  stages: [
    { target: Math.round(PEAK / 8), duration: '30s' },
    { target: Math.round(PEAK / 4), duration: '1m' },
    { target: Math.round(PEAK / 2), duration: '1m' },
    { target: Math.round(PEAK * 3 / 4), duration: '1m' },
    { target: PEAK, duration: '1m' },
    { target: PEAK, duration: '1m' },   // hold at the top long enough for KEDA to act
    { target: 0, duration: '15s' },
  ],
};
const steady = {
  executor: 'constant-arrival-rate',
  rate: parseInt(__ENV.RATE || '50'), timeUnit: '1s',
  duration: __ENV.DURATION || '6m',
  preAllocatedVUs: 50, maxVUs: 300,
};

export const options = {
  scenarios: { ingest: PROFILE === 'steady' ? steady : ramp },
  thresholds: {
    // The ingest SLO is 99.9% stored. The test fails if the gateway does worse.
    http_req_failed: ['rate<0.001'],
    'http_req_duration{expected_response:true}': ['p(99)<500'],
  },
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

const CITIES = [[43.4643, -80.5204], [43.4516, -80.4925], [43.6532, -79.3832], [45.5019, -73.5674]];
const CATS = ['grocery', 'gas', 'restaurant', 'coffee', 'pharmacy', 'clothing', 'online_retail'];

// Each card behaves like one person: a home city, a handful of regular
// shops, and a typical ticket size, all derived from its number. Purely
// random traffic (any card, any city, any shop) looks like a fraud ring to
// the scorer, which is fine for throughput but makes the alert numbers
// meaningless.
function txn(i) {
  const n = Math.floor(Math.random() * CARDS);
  const home = CITIES[n % 7 < 4 ? 0 : n % 7 < 6 ? 1 : 2];
  const cat = CATS[(n + Math.floor(Math.random() * 3)) % CATS.length];
  const typical = 400 + (n % 40) * 150;
  return {
    v: 2,
    id: `${RUN}-${__VU}-${__ITER}-${i}`,
    card_id: `card-k6-${n.toString().padStart(6, '0')}`,
    merchant_id: `m-k6-${(n * 7 + Math.floor(Math.random() * 6)) % 500}`,
    category: cat,
    amount_cents: Math.round(typical * (0.6 + Math.random() * 0.8)),
    currency: 'CAD',
    lat: home[0] + (Math.random() - 0.5) * 0.04,
    lon: home[1] + (Math.random() - 0.5) * 0.04,
    channel: cat === 'online_retail' ? 'online' : 'card_present',
    event_time: new Date().toISOString(),
  };
}

export default function () {
  const body = JSON.stringify(Array.from({ length: BATCH }, (_, i) => txn(i)));
  const res = http.post(`${BASE}/v1/transactions`, body, { headers: { 'Content-Type': 'application/json' }, timeout: '10s' });
  batchLatency.add(res.timings.duration);
  if (check(res, { 'stored (202)': (r) => r.status === 202 })) {
    accepted.add(BATCH);
  } else {
    refused.add(BATCH);
  }
}

export function handleSummary(data) {
  const out = __ENV.SUMMARY || `loadtest/results/${PROFILE}-summary.json`;
  return { [out]: JSON.stringify(data, null, 2), stdout: textSummary(data) };
}

function textSummary(d) {
  const m = d.metrics;
  const v = (k, s) => (m[k] && m[k].values[s] !== undefined ? m[k].values[s] : 0);
  return [
    `run ${RUN}`,
    `requests      ${v('http_reqs', 'count')} (${v('http_reqs', 'rate').toFixed(1)}/s)`,
    `transactions  ${v('txns_accepted', 'count')} accepted, ${v('txns_refused', 'count')} refused`,
    `failed        ${(v('http_req_failed', 'rate') * 100).toFixed(3)}%`,
    `latency       p50 ${v('http_req_duration', 'p(50)').toFixed(1)} ms, p95 ${v('http_req_duration', 'p(95)').toFixed(1)} ms, p99 ${v('http_req_duration', 'p(99)').toFixed(1)} ms`,
    '',
  ].join('\n');
}
