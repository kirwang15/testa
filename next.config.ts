import type { NextConfig } from "next";

/**
 * `cpus: 1` / `workerThreads: false` keeps static export single worker.
 *
 * With the default fan-out, prerendering the 800 level routes aborts on this
 * machine with `connect ECONNREFUSED .../broker.sock` — the worker cannot reach
 * its IPC broker. Serialising it costs nothing here (~70s total) but removes
 * the dependency on that socket. Delete this block if your environment builds
 * fine without it.
 */
const nextConfig: NextConfig = {
  experimental: {
    cpus: 1,
    workerThreads: false
  }
};

export default nextConfig;
