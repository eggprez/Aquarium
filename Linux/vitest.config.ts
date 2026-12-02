import { defineConfig } from "vitest/config";

// Tests live in tests/, outside src/, so `npm run build` (tsc + vite) never
// sees them. Everything runs in jsdom: even the "pure" modules touch
// localStorage or document at import time.
// Node 22+ has a localStorage of its own, which without a backing file is
// undefined and shadows jsdom's (from Node 26 every test failed on it).
const nodeMajor = Number(process.versions.node.split(".")[0]);
const execArgv = nodeMajor >= 22 ? ["--no-experimental-webstorage"] : [];

export default defineConfig({
  test: {
    environment: "jsdom",
    poolOptions: { forks: { execArgv }, threads: { execArgv } },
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
