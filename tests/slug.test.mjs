import assert from "node:assert/strict";
import test from "node:test";
import { slugifySubjectName } from "../lib/slug.ts";
test("slugifies Latin text and accents", () => {
  assert.equal(slugifySubjectName("Éthique & Values 101"), "ethique-values-101");
});
test("non-Latin-only names get stable URL-safe fallback slugs", () => {
  const first = slugifySubjectName("中文课程");
  assert.match(first, /^subject-[a-f0-9]{12}$/);
  assert.equal(slugifySubjectName("中文课程"), first);
  assert.notEqual(slugifySubjectName("हिन्दी"), first);
});
