// Optional workstation test. Requires Playwright with Chromium, and a disposable local demo.
const { chromium } = require('playwright');
const { randomUUID } = require('node:crypto');
const assert = require('node:assert/strict');
async function check() {
  const origin = new URL(process.argv[2] || 'http://127.0.0.1:8000');
  assert(['localhost', '127.0.0.1'].includes(origin.hostname));
  let token;
  async function api(path, data, method = data ? 'POST' : 'GET') {
    const result = await fetch(new URL('/api/v1/' + path, origin), {
      method, redirect: 'error', headers: { Accept: 'application/json',
        'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
      body: data ? JSON.stringify(data) : undefined
    });
    assert(result.ok, 'HTTP ' + result.status + ' for ' + path.split('/')[0]);
    return result.status === 204 ? null : result.json();
  }
  token = (await api('session', {login:'reader', password:'Noviman-demo-2026!'})).token;
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || undefined });
  try {
    const wallet = await api('wallet');
    assert.equal(wallet.mode, 'simulator');
    const pack = wallet.packages[0];
    const order = await api('orders', {kind:'topup', item:pack.id, operation:randomUUID()});
    const page = await browser.newPage();
    await page.goto(new URL(order.path,origin).href);
    assert.equal((await api('wallet')).balance, wallet.balance);
    await page.getByRole('button', {name:'تأیید و ادامه'}).click();
    await page.getByRole('button', {name:'موفق',exact:true}).click();
    await page.getByRole('heading', {name:'بازگشت به نویمَن'}).waitFor();
    await page.reload();
    assert.equal((await api('orders/' + order.id)).state,'completed');
    assert.equal((await api('wallet')).balance, wallet.balance + pack.coins);
    console.log('Browser simulator verified one credit after an explicit submission and callback replay.');
  } finally {
    await browser.close();
    await api('session',undefined,'DELETE');
  }
}
check().catch(e=>{console.error(e.message);process.exitCode=1;});
