// 自己試験の見本: 合格する外部結合試験（1 VU・1 反復）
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
  const script = http.get(`${__ENV.FE_URL}/app.js`, { tags: { tst: 'TST-1' } });
  check(page, { 'TST-1 FE が HTML を返す': (r) => r.status === 200 && r.body.includes('app.js') }, { tst: 'TST-1' });
  check(script, { 'TST-1 HTML が読むスクリプトに BE の URL がある': (r) => r.body.includes(__ENV.BE_URL) }, { tst: 'TST-1' });

  const health = http.get(`${__ENV.BE_URL}/health.json`, { tags: { tst: 'TST-2' } });
  check(health, { 'TST-2 BE が状態を返す': (r) => r.status === 200 && r.json('status') === 'ok' }, { tst: 'TST-2' });
}
