/*
 * Offline shell for the web client.
 *
 * Two cache families, deliberately separated:
 *
 *   wt-shell-v*    App shell: HTML routes, RSC payloads, hashed Next assets.
 *   wt-content-*   Answer-bearing runtime bundles, one cache per
 *                  contentVersion. Runtime bundle URLs have no hash, so the
 *                  cache name is the only thing keeping a refreshed curriculum
 *                  from being served out of a stale cache.
 *
 * Answer-bearing bundles are only ever fetched on demand by the browser, so
 * caching them does not move any answer into the SSR payload; the existing
 * bundle-boundary gate is untouched.
 */

const SHELL_CACHE = "wt-shell-v1";
const CONTENT_CACHE_PREFIX = "wt-content-";
const UNKNOWN_CONTENT_CACHE = `${CONTENT_CACHE_PREFIX}unknown`;
const RUNTIME_MANIFEST_PATH = "/content/runtime/manifest.json";
const HOME_PATH = "/";

let contentCacheNamePromise = null;

function resolveContentCacheName() {
  if (!contentCacheNamePromise) {
    contentCacheNamePromise = readContentCacheName();
  }
  return contentCacheNamePromise;
}

/**
 * Cache buckets already on disk, oldest-bucket guess excluded: the `unknown`
 * fallback bucket is never a real curriculum and must not be treated as the
 * one worth preserving.
 */
async function existingContentCacheNames() {
  const names = await caches.keys();
  return names
    .filter(
      (name) =>
        name.startsWith(CONTENT_CACHE_PREFIX) && name !== UNKNOWN_CONTENT_CACHE
    )
    .sort();
}

async function readContentCacheName() {
  try {
    const response = await fetch(RUNTIME_MANIFEST_PATH, { cache: "no-store" });
    if (response.ok) {
      const manifest = await response.json();
      const version =
        manifest && typeof manifest.contentVersion === "string"
          ? manifest.contentVersion
          : "";
      if (version) {
        return `${CONTENT_CACHE_PREFIX}${version}`;
      }
    }
  } catch (error) {
    // Offline: fall through and hold on to whatever curriculum is cached.
  }

  /*
   * Critical: falling back to `unknown` here would make the next activate
   * treat every real content bucket as expired and delete it, wiping the
   * offline library exactly when the learner needs it. Prefer an existing
   * bucket, even if its version cannot be confirmed right now.
   */
  const existing = await existingContentCacheNames();
  return existing.length ? existing[existing.length - 1] : UNKNOWN_CONTENT_CACHE;
}

async function putSafe(cache, request, response) {
  try {
    await cache.put(request, response.clone());
  } catch (error) {
    // Quota pressure or an uncacheable response: caching is best effort and
    // must never break the response already heading to the page.
  }
}

async function cacheFirst(request, cacheName) {
  const cache = await caches.open(cacheName);
  const cached = await cache.match(request);
  if (cached) {
    return cached;
  }
  const response = await fetch(request);
  if (response && response.ok) {
    await putSafe(cache, request, response);
  }
  return response;
}

async function networkFirst(request, cacheName) {
  const cache = await caches.open(cacheName);
  try {
    const response = await fetch(request);
    if (response && response.ok) {
      await putSafe(cache, request, response);
    }
    return response;
  } catch (error) {
    const cached = await cache.match(request);
    if (cached) {
      return cached;
    }
    if (request.mode === "navigate") {
      const home = await cache.match(HOME_PATH);
      if (home) {
        return home;
      }
    }
    throw error;
  }
}

async function contentFirst(request) {
  return cacheFirst(request, await resolveContentCacheName());
}

self.addEventListener("install", () => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      const current = await resolveContentCacheName();

      /*
       * If the version could not be determined (offline with an empty cache)
       * there is no bucket we can prove is current, so deleting anything would
       * destroy the offline library on a guess. Leave the content buckets
       * alone and try again on the next activation.
       */
      if (current === UNKNOWN_CONTENT_CACHE) {
        await self.clients.claim();
        return;
      }

      const keep = new Set([SHELL_CACHE, current]);
      const names = await caches.keys();
      await Promise.all(
        names
          .filter(
            (name) =>
              name === SHELL_CACHE || name.startsWith(CONTENT_CACHE_PREFIX)
          )
          .filter((name) => !keep.has(name))
          .map((name) => caches.delete(name))
      );
      await self.clients.claim();
    })()
  );
});

/*
 * Sent once per page load. The cached contentVersion is otherwise pinned for
 * the lifetime of the worker, which would leave a learner on a stale
 * curriculum until the worker itself happened to be replaced.
 */
self.addEventListener("message", (event) => {
  const data = event.data || {};
  if (data.type !== "refresh-content") {
    return;
  }

  event.waitUntil(
    (async () => {
      const previous = contentCacheNamePromise
        ? await contentCacheNamePromise
        : null;
      contentCacheNamePromise = readContentCacheName();
      const next = await contentCacheNamePromise;
      if (!previous || previous === next) {
        return;
      }
      const names = await caches.keys();
      await Promise.all(
        names.filter((name) => name === previous).map((name) => caches.delete(name))
      );
    })()
  );
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") {
    return;
  }

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) {
    return;
  }

  const { pathname } = url;

  // The version marker has to stay fresh: if it were served from cache, an
  // updated curriculum would never be recognised and its old cache would
  // survive every activate.
  if (pathname === RUNTIME_MANIFEST_PATH) {
    event.respondWith(networkFirst(request, SHELL_CACHE));
    return;
  }

  if (pathname.startsWith("/content/runtime/")) {
    event.respondWith(contentFirst(request));
    return;
  }

  // Hashed build output is content addressed and immutable.
  if (pathname.startsWith("/_next/static/")) {
    event.respondWith(cacheFirst(request, SHELL_CACHE));
    return;
  }

  const accepts = request.headers.get("accept") || "";
  const isNavigation =
    request.mode === "navigate" || accepts.includes("text/html");
  if (isNavigation || pathname.endsWith(".rsc")) {
    event.respondWith(networkFirst(request, SHELL_CACHE));
    return;
  }
});
