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
    coverage: {
      provider: "v8",
      include: ["src/**/*.ts"],
      reporter: ["text-summary", "json-summary", "html"],
      reportsDirectory: "coverage",
    },
  },
});
