// Loaded into the gate by the test: its list lets everything through, to see what macOS's sandbox does by itself.
import { registerHooks } from 'node:module';
registerHooks({ load: (url, context, next) => (url.endsWith('/box-browser/rules.mjs') ? { format: 'module', shortCircuit: true, source: 'export const refusal = () => null;' } : next(url, context)) });
