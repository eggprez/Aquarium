import { defineConfig } from "vitest/config";

// Tests live in tests/, outside src/, so `npm run build` (tsc + vite) never
// sees them. Everything runs in jsdom: even the "pure" modules touch
// localStorage or document at import time.
export default defineConfig({
  test: {
    environment: "jsdom",
    environmentOptions: { jsdom: { url: "http://localhost/" } },
    include: ["tests/**/*.test.ts"],
    setupFiles: ["tests/setup.ts"],
    css: false,
    testTimeout: 15000,
    // Node 25+ has a built-in Web Storage `localStorage` global. Without
    // --localstorage-file it is undefined, and it shadows jsdom's, so every
    // module that reads localStorage at import time throws. Turn it off.
    poolOptions: {
      forks: { execArgv: ["--no-experimental-webstorage"] },
      threads: { execArgv: ["--no-experimental-webstorage"] },
    },
    coverage: {
      provider: "v8",
      include: ["src/**/*.ts"],
      reporter: ["text-summary", "json-summary", "html"],
      reportsDirectory: "coverage",
    },
  },
});
