import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE = __ENV.TARGET_URL || 'http://localhost:8080';
const PRODUCTS = ['OLJCESPC7Z', '66VCHSJNUP', '1YMWWN1N4O', 'L9ECAV7KIM', '2ZYFJ3GM2N'];

const stage = (duration, target) => ({ duration, target });
const PROFILES = {
  smoke: [stage('30s', 2), stage('30s', 2)],
  load: [stage('1m', 30), stage('4m', 30), stage('30s', 0)],
  stress: [stage('90s', 40), stage('90s', 80), stage('90s', 120), stage('90s', 160), stage('30s', 0)],
  spike: [stage('1m', 5), stage('10s', 150), stage('2m', 150), stage('10s', 5), stage('2m', 5)],
  soak: [stage('1m', 30), stage('20m', 30), stage('30s', 0)],
};

export const options = {
  scenarios: {
    journey: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: PROFILES[__ENV.PROFILE || 'smoke'],
    },
  },
  summaryTrendStats: ['avg', 'med', 'p(95)', 'p(99)', 'max'],
};

const pick = () => PRODUCTS[Math.floor(Math.random() * PRODUCTS.length)];
const ok = (res) => check(res, { 'status is 200': (r) => r.status === 200 });

export default function () {
  ok(http.get(`${BASE}/`));
  const id = pick();
  ok(http.get(`${BASE}/product/${id}`));
  if (Math.random() < 0.3) {
    ok(http.post(`${BASE}/cart`, { product_id: id, quantity: '1' }));
    ok(http.get(`${BASE}/cart`));
    if (Math.random() < 0.3) {
      ok(http.post(`${BASE}/cart/checkout`, {
        email: 'tester@example.com',
        street_address: '1 Test Street',
        zip_code: '411057',
        city: 'Pune',
        state: 'MH',
        country: 'India',
        credit_card_number: '4111111111111111',
        credit_card_expiration_month: '1',
        credit_card_expiration_year: '2035',
        credit_card_cvv: '123',
      }));
    }
  }
  sleep(1);
}

export function handleSummary(data) {
  return { stdout: `\nK6SUMMARY ${JSON.stringify(data.metrics)}\n` };
}
