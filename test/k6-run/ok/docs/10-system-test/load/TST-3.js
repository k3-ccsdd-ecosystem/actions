// 自己試験の見本: 上限（同時数 5、時間 1 分、総リクエスト数 100）に収まる負荷試験
// totalDuration は duration 2s と gracefulStop 3s の和の 5s になるはず（自己試験が確かめる）
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  scenarios: {
    load: {
      executor: 'constant-arrival-rate',
      rate: 5,
      timeUnit: '1s',
      duration: '2s',
      preAllocatedVUs: 2,
      maxVUs: 2,
      gracefulStop: '3s',
    },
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
