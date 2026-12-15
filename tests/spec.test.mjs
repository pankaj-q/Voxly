import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const VECTOR_PATH = path.resolve(__dirname, "..", "shared", "spec", "text_pipeline_vectors.json");

test("shared cross-platform text & security vectors file is valid and complete", () => {
  const raw = JSON.parse(fs.readFileSync(VECTOR_PATH, "utf8"));
  assert.ok(Array.isArray(raw.ruleCleanup) && raw.ruleCleanup.length >= 4);
  assert.ok(Array.isArray(raw.hinglishTransliteration) && raw.hinglishTransliteration.length >= 4);
  assert.ok(Array.isArray(raw.fidelityGuard) && raw.fidelityGuard.length >= 3);
  assert.ok(Array.isArray(raw.urlSecurity) && raw.urlSecurity.length >= 5);
});
