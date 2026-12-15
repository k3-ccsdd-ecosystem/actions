// 違反の見本: 外部結合試験が 2 反復
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  scenarios: {
    integration: { executor: 'shared-iterations', vus: 1, iterations: 2 },
  },
  thresholds: {
    'checks{tst:TST-1}': ['rate==1'],
  },
};

export default function () {
  const res = http.get(`${__ENV.FE_URL}/`, { tags: { tst: 'TST-1' } });
  check(res, { 'TST-1 FE が HTML を返す': (r) => r.status === 200 }, { tst: 'TST-1' });
}
