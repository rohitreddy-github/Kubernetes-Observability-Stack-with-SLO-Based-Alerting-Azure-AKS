// Baseline: 50 requests per second for 10 minutes. The service should meet both SLOs easily.
import { commonOptions, mixedRequest, setup } from './common.js';

export { setup };
export default mixedRequest;

export const options = {
  ...commonOptions,
  scenarios: {
    baseline: {
      executor: 'constant-arrival-rate',
      rate: 50,
      timeUnit: '1s',
      duration: '10m',
      preAllocatedVUs: 50,
      maxVUs: 200,
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.005'],
    http_req_duration: ['p(99)<300'],
  },
};
