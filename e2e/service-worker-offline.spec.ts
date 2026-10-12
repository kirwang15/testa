import { expect, test } from "@playwright/test";

const PROBE_CACHE = "wt-content-e2e-probe";
const UNKNOWN_CACHE = "wt-content-unknown";
const MANIFEST_GLOB = "**/content/runtime/manifest.json";
const REGISTRATION_GATE = "wt-e2e-allow-service-worker";
const SEEDED_BUNDLE = "/content/runtime/levels/ielts-nawl-v1-level-002.json";
const SEEDED_BODY = '{"seeded":true}';

/**
 * Regression guard for the offline self-destruct in `public/sw.js`.
 *
 * The bug: when the worker could not confirm the curriculum version (offline,
 * or the manifest probe failing) `readContentCacheName()` fell back to the
 * `wt-content-unknown` bucket. `activate` then treated every real
 * `wt-content-*` bucket as stale and deleted it — wiping the learner's offline
 * library at exactly the moment it was the only copy left.
 *
 * This drives the shipped worker through a real first activation:
 *
 *   1. Hold registration back so a probe curriculum bucket can be seeded,
 *      standing in for the offline library left by the previous session.
 *   2. Release registration, load the page again, and let `public/sw.js`
 *      install and activate for the first time.
 *   3. Only the worker's own version probes fail, so `activate` has to decide
 *      what to keep without being able to confirm the curriculum version.
 *
 * Two things then have to hold. The seeded bucket has to survive the cleanup
 * decision, and the worker has to resolve its content cache back to that real
 * bucket rather than inventing an `unknown` one — the seeded bundle is served
 * from cache only when it does.
 */
test("a version-less activate never wipes the cached curriculum", async ({ page, context }) => {
  test.setTimeout(90_000);

  // Count the probes we actually intercepted. Without this, a broken
  // interception would silently turn the test into "the version resolved fine
  // and the probe was legitimately replaced" — a different scenario wearing
  // the same green tick.
  let interceptedProbes = 0;

  // Only the worker's own version probes fail. The page keeps its manifest so
  // the rest of the app still renders normally.
  await context.route(MANIFEST_GLOB, (route, request) => {
    if (request.serviceWorker()) {
      interceptedProbes += 1;
      return route.abort();
    }
    return route.continue();
  });

  // Registration has to happen for the bug to be reachable, but it has to
  // happen *after* the seeded bucket exists. Gating it in the page (rather
  // than intercepting /sw.js) keeps the test independent of how the browser
  // fetches worker scripts.
  await context.addInitScript((gateKey) => {
    const register = navigator.serviceWorker.register.bind(navigator.serviceWorker);
    navigator.serviceWorker.register = ((...args: unknown[]) => {
      if (window.localStorage.getItem(gateKey)) {
        return (register as (...inner: unknown[]) => Promise<ServiceWorkerRegistration>)(...args);
      }
      return Promise.reject(new Error("registration gated while the probe is seeded"));
    }) as typeof navigator.serviceWorker.register;
  }, REGISTRATION_GATE);

  await page.goto("/");

  // No worker has claimed the page yet, which is what makes the seeded bucket
  // the sole copy of the curriculum.
  expect(
    await page.evaluate(() => Boolean(navigator.serviceWorker.controller)),
    "a worker claimed the page before the probe bucket was seeded, so this run would not exercise the bug"
  ).toBe(false);

  // The seeded bundle is a real runtime URL whose cached copy is a marker
  // payload, so a later read tells us which bucket the worker actually used.
  await page.evaluate(
    async ({ name, url, body }) => {
      const cache = await caches.open(name);
      await cache.put(
        url,
        new Response(body, { headers: { "content-type": "application/json" } })
      );
    },
    { name: PROBE_CACHE, url: SEEDED_BUNDLE, body: SEEDED_BODY }
  );

  expect(await page.evaluate(() => caches.keys())).toContain(PROBE_CACHE);

  // Let the shipped worker register on the next load.
  await page.evaluate((gateKey) => window.localStorage.setItem(gateKey, "1"), REGISTRATION_GATE);
  await page.reload();

  // `activate` calls `clients.claim()` last in every branch, so gaining a
  // controller means the cleanup decision has already been made and applied.
  await page.waitForFunction(() => Boolean(navigator.serviceWorker?.controller), null, {
    timeout: 30_000
  });

  const keysAfterActivate = await page.evaluate(() => caches.keys());

  expect(
    interceptedProbes,
    "the worker's version probe was never intercepted, so activate never had to guess"
  ).toBeGreaterThan(0);

  expect(
    keysAfterActivate,
    `activate dropped the offline library; caches were ${JSON.stringify(keysAfterActivate)}`
  ).toContain(PROBE_CACHE);

  // The worker is still running with an unconfirmed version. Serving the
  // seeded marker back means it resolved to the real bucket on disk; getting
  // the live bundle back means it silently fell through to `unknown`.
  const served = await page.evaluate(
    async (url) => (await fetch(url)).text(),
    SEEDED_BUNDLE
  );

  expect(
    served,
    "the worker served the live bundle instead of the cached one, so it never adopted the existing bucket"
  ).toContain("seeded");

  expect(await page.evaluate(() => caches.keys())).not.toContain(UNKNOWN_CACHE);
});
