// 違反の見本: maxVUs（10）が同時数の上限（5）を超える
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  scenarios: {
    load: { executor: 'constant-arrival-rate', rate: 5, timeUnit: '1s', duration: '2s', preAllocatedVUs: 10, maxVUs: 10 },
  },
  thresholds: {
    http_reqs: [{ threshold: 'count<=100', abortOnFail: true }],
    'checks{tst:TST-3}': ['rate==1'],
  },
};

export default function () {
  const res = http.get(`${__ENV.BE_URL}/health.json`, { tags: { tst: 'TST-3' } });
  check(res, { 'TST-3 BE が状態を返す': (r) => r.status === 200 }, { tst: 'TST-3' });
}
