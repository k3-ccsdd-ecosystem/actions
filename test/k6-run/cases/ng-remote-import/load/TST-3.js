// 違反の見本: URL のモジュールを import する（静的な検査で止まり、k6 inspect も動かさない）
import http from 'k6/http';
import { check } from 'k6';
import { randomString } from 'https://jslib.k6.io/k6-utils/1.4.0/index.js';

export const options = {
  scenarios: {
    load: { executor: 'constant-arrival-rate', rate: 5, timeUnit: '1s', duration: '2s', preAllocatedVUs: 2, maxVUs: 2 },
  },
  thresholds: {
    http_reqs: [{ threshold: 'count<=100', abortOnFail: true }],
    'checks{tst:TST-3}': ['rate==1'],
  },
};

export default function () {
  const res = http.get(`${__ENV.BE_URL}/health.json?${randomString(4)}`, { tags: { tst: 'TST-3' } });
  check(res, { 'TST-3 BE が状態を返す': (r) => r.status === 200 }, { tst: 'TST-3' });
}
