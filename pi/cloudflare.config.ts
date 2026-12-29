import { defineConfig } from "cf/config";
import * as entrypoint from "./worker.ts" with { type: "cf-worker" };

export default defineConfig({
  worker: {
    name: "pi",
    entrypoint,
    compatibilityDate: "2026-12-01",
    domains: ["pi.yjm.app"],
    workersDev: false,
  },
});
