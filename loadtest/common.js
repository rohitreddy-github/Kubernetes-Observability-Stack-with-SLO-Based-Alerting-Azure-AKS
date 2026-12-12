// Shared by all load tests: the same request mix as the traffic generator.
import http from 'k6/http';

const BASE = __ENV.BASE_URL || 'http://urlshort-api';

// A 404 for an unknown code is a correct answer, so it must not count as a failed request.
http.setResponseCallback(http.expectedStatuses(200, 201, 302, 404));

// maxRedirects 0: measure our 302, never call the target site.
export const commonOptions = {
  maxRedirects: 0,
  discardResponseBodies: true,
  summaryTrendStats: ['avg', 'med', 'p(95)', 'p(99)', 'max'],
};

function create(params) {
  const body = JSON.stringify({ url: `https://example.com/${Math.random()}` });
  return http.post(`${BASE}/api/v1/urls`, body, {
    headers: { 'Content-Type': 'application/json' },
    ...params,
  });
}

export function setup() {
  const codes = [];
  for (let i = 0; i < 100 && codes.length < 20; i++) {
    const res = create({ responseType: 'text' });
    if (res.status === 201) codes.push(res.json('code'));
  }
  if (codes.length < 20) throw new Error('could not create test codes; is the API up?');
  return codes;
}

// 80% redirects, 15% creates, 5% stats or misses.
export function mixedRequest(codes) {
  const code = codes[Math.floor(Math.random() * codes.length)];
  const dice = Math.random();
  if (dice < 0.8) {
    http.get(`${BASE}/${code}`, { tags: { name: 'redirect' } });
  } else if (dice < 0.95) {
    create({ tags: { name: 'create' } });
  } else if (dice < 0.975) {
    http.get(`${BASE}/api/v1/urls/${code}`, { tags: { name: 'stats' } });
  } else {
    http.get(`${BASE}/0000000`, { tags: { name: 'miss' } });
  }
}
