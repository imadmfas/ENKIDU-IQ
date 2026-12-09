import 'reflect-metadata';
import { createApp } from './bootstrap';
import { loadConfig } from './common/config';

async function main() {
  const cfg = loadConfig();
  const app = await createApp();
  app.enableShutdownHooks();
  await app.listen(cfg.port, '0.0.0.0');
  console.log(`Enkidu IQ API listening on :${cfg.port} (${cfg.env})`);
}

main().catch((e) => {
  console.error(`Startup failed: ${(e as Error).message}`);
  process.exit(1);
});
