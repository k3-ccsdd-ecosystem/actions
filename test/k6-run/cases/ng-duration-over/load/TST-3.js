// 違反の見本: duration 50s は時間の上限（1 分）に収まるが、既定の gracefulStop 30s を足すと 80s で超える
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  scenarios: {
    load: { executor: 'constant-arrival-rate', rate: 1, timeUnit: '1s', duration: '50s', preAllocatedVUs: 2, maxVUs: 2 },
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
