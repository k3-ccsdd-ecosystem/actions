// 自己試験の見本: TST-2 の check が不合格になる外部結合試験（BE に無いパスを読む）
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  scenarios: {
    integration: { executor: 'shared-iterations', vus: 1, iterations: 1 },
  },
  thresholds: {
    'checks{tst:TST-1}': ['rate==1'],
    'checks{tst:TST-2}': ['rate==1'],
  },
};

export default function () {
  const page = http.get(`${__ENV.FE_URL}/`, { tags: { tst: 'TST-1' } });
  check(page, { 'TST-1 FE が HTML を返す': (r) => r.status === 200 }, { tst: 'TST-1' });

  const health = http.get(`${__ENV.BE_URL}/missing.json`, { tags: { tst: 'TST-2' } });
  check(health, { 'TST-2 BE が状態を返す': (r) => r.status === 200 }, { tst: 'TST-2' });
}
