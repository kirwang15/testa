import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
  testDir: "./e2e",
  fullyParallel: true,
  forbidOnly: true,
  retries: 0,
  reporter: [["list"], ["html", { open: "never" }]],
  /*
   * Playwright's default assertion budget is 5s. A level screen has to
   * navigate, rehydrate the game store from localStorage, fetch its runtime
   * bundle through the service worker and render before the grid assertion
   * can pass, and the suite runs five browser contexts against one local
   * server. 5s flakes under that load without saying anything about the
   * product. 10s keeps the happy path just as fast while giving the loaded
   * case room, at the cost of tolerating a genuine 5-10s regression.
   */
  expect: { timeout: 10_000 },
  use: {
    baseURL: "http://127.0.0.1:3000",
    trace: "retain-on-failure",
    screenshot: "only-on-failure"
  },
  webServer: {
    command: "npm run start",
    url: "http://127.0.0.1:3000",
    reuseExistingServer: true,
    timeout: 30_000
  },
  projects: [
    {
      name: "desktop-chromium",
      use: { ...devices["Desktop Chrome"], viewport: { width: 1440, height: 900 } }
    },
    {
      name: "mobile-chromium",
      use: { ...devices["Desktop Chrome"], viewport: { width: 390, height: 844 } }
    }
  ]
});
