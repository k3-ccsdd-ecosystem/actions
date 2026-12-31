// 自己試験の見本: ブラウザ（k6/browser）で FE の画面を開く負荷試験。上限（同時数 5、時間 1 分、総リクエスト数 100）に収まる
// 反復ごとに、ブラウザで FE の画面を開き、その後にタグ tst を付けた目印の HTTP 要求を 1 回送る。ブラウザの要求には tst を付けない
// 自己試験は、結果の行の requests が反復の数（3）になることを確かめる（ブラウザの要求は http_reqs に入らず、タグ tst も付かない）
import { browser } from 'k6/browser';
import http from 'k6/http';
import { check } from 'k6';

const FE = (__ENV.FE_URL || '').replace(/\/+$/, '');

export const options = {
  scenarios: {
    load: {
      executor: 'shared-iterations',
      vus: 1,
      iterations: 3,
      maxDuration: '40s',
      gracefulStop: '5s',
      options: {
        browser: { type: 'chromium' },
      },
    },
  },
  thresholds: {
    'checks{tst:TST-4}': ['rate==1'],
    http_reqs: [{ threshold: 'count<=100', abortOnFail: true }],
  },
};

export default async function () {
  const tag = 'TST-4';
  const page = await browser.newPage();
  let shown = false;
  try {
    const res = await page.goto(FE + '/', { waitUntil: 'networkidle' });
    shown = res !== null && res.status() === 200;
    check(res, { 'TST-4 FE の画面が表示される': () => shown }, { tst: tag });
  } finally {
    await page.close();
  }
  const mark = http.get(FE + '/', { tags: { tst: tag } });
  check(mark, { 'TST-4 目印の要求が応答する': (r) => r.status === 200 }, { tst: tag });
}
