// 違反の見本: 負荷試験の executor が ramping-vus
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  scenarios: {
    load: { executor: 'ramping-vus', startVUs: 1, stages: [{ duration: '2s', target: 2 }] },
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
