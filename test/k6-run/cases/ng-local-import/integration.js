// 違反の見本: ファイルのモジュールを import する
import http from 'k6/http';
import { check } from 'k6';
import { helper } from './lib.js';

export const options = {
  scenarios: {
    integration: { executor: 'shared-iterations', vus: 1, iterations: 1 },
  },
  thresholds: {
    'checks{tst:TST-1}': ['rate==1'],
  },
};

export default function () {
  const res = http.get(`${__ENV.FE_URL}/`, { tags: { tst: 'TST-1' } });
  check(res, { 'TST-1 FE が HTML を返す': (r) => helper(r) }, { tst: 'TST-1' });
}
