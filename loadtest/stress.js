// Stress: 50 to 400 requests per second in 8 steps, 15 minutes in total.
// Other steps: make loadtest SCRIPT=stress RATES=500,600,700
// Each step is its own scenario, so the summary shows p99 and errors per request rate. The
// knee point is the first rate whose thresholds fail.
import { commonOptions, mixedRequest, setup } from './common.js';

export { setup };
export default mixedRequest;

const RATES = (__ENV.RATES || '50,100,150,200,250,300,350,400').split(',').map(Number);
const STEP_SECONDS = 110;

const scenarios = {};
const thresholds = {};
RATES.forEach((rate, i) => {
  const name = `rate_${String(rate).padStart(4, '0')}`;
  scenarios[name] = {
    executor: 'constant-arrival-rate',
    rate,
    timeUnit: '1s',
    duration: `${STEP_SECONDS}s`,
    startTime: `${i * (STEP_SECONDS + 3)}s`,
    gracefulStop: '3s',
    preAllocatedVUs: 50,
    maxVUs: 400,
  };
  thresholds[`http_req_duration{scenario:${name}}`] = ['p(99)<300'];
  thresholds[`http_req_failed{scenario:${name}}`] = ['rate<0.005'];
  thresholds[`http_reqs{scenario:${name}}`] = ['count>0']; // only so the summary shows it
  thresholds[`dropped_iterations{scenario:${name}}`] = ['count<1']; // requests k6 could not send
});

export const options = { ...commonOptions, scenarios, thresholds };
