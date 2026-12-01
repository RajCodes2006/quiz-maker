import assert from "node:assert/strict";
import test from "node:test";
import { isAdminRole } from "../lib/authorization.ts";
test("only the exact database admin role grants admin access", () => {
  assert.equal(isAdminRole("admin"), true);
  for (const value of ["student", "Admin", "owner", null, undefined, {}, 0]) {
    assert.equal(isAdminRole(value), false);
  }
});
