// Spike: 20 requests per second jump to 300 within 10 s, hold for 2 minutes, and drop back.
import { commonOptions, mixedRequest, setup } from './common.js';

export { setup };
export default mixedRequest;

export const options = {
  ...commonOptions,
  scenarios: {
    spike: {
      executor: 'ramping-arrival-rate',
      startRate: 20,
      timeUnit: '1s',
      preAllocatedVUs: 100,
      maxVUs: 400,
      stages: [
        { target: 20, duration: '1m' },
        { target: 300, duration: '10s' },
        { target: 300, duration: '2m' },
        { target: 20, duration: '10s' },
        { target: 20, duration: '2m' },
      ],
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.005'],
    http_req_duration: ['p(99)<300'],
  },
};
