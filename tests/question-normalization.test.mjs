import assert from "node:assert/strict";
import test from "node:test";
import { normalizeQuestionPrompt } from "../lib/question-normalization.ts";
test("normalizes case, unicode compatibility forms, whitespace and punctuation", () => {
  assert.equal(normalizeQuestionPrompt("  WHAT—IS  NFKC?? "), "what is nfkc");
  assert.equal(normalizeQuestionPrompt("ＡＢＣ  DEF"), "abc def");
});
