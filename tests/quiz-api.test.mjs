import assert from "node:assert/strict";
import test from "node:test";
import { mapQuizStartError, mapQuizSubmitError } from "../lib/quiz-api-errors.ts";
import { isSessionExpired, sortQuestionReview } from "../lib/quiz-session.ts";
test("quiz start errors map to the intended HTTP statuses", () => {
  assert.equal(mapQuizStartError({ code: "22023" }).status, 400);
  assert.equal(mapQuizStartError({ code: "42501" }).status, 403);
  assert.equal(mapQuizStartError({ message: "subject is inactive or unavailable" }).status, 404);
  assert.equal(mapQuizStartError({ message: "Quiz start limit reached" }).status, 429);
  assert.equal(mapQuizStartError({ message: "database connection failed" }).status, 500);
});
test("quiz submit errors distinguish input, authorization, expiry, conflict and server failures", () => {
  assert.equal(mapQuizSubmitError({ code: "22023" }).status, 400);
  assert.equal(mapQuizSubmitError({ code: "42501" }).status, 403);
  assert.equal(mapQuizSubmitError({ message: "Quiz session was not found" }).status, 404);
  assert.equal(mapQuizSubmitError({ message: "Quiz session expired" }).status, 410);
  assert.equal(mapQuizSubmitError({ message: "This quiz has already been submitted" }).status, 409);
  assert.equal(mapQuizSubmitError({ message: "database unavailable" }).status, 500);
});
test("session expiry uses the session's absolute deadline", () => {
  assert.equal(isSessionExpired(1000, 999), false);
  assert.equal(isSessionExpired(1000, 1000), true);
  assert.equal(isSessionExpired("invalid", 0), true);
});
test("question review restores original display order", () => {
  const rows = [{ question_index: 2, id: "c" }, { question_index: 0, id: "a" }, { question_index: 1, id: "b" }];
  assert.deepEqual(sortQuestionReview(rows).map((row) => row.id), ["a", "b", "c"]);
});
