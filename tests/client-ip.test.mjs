import assert from "node:assert/strict";
import test from "node:test";
import { getTrustedClientIp } from "../lib/client-ip.ts";
test("uses the first valid forwarded IP", () => {
  const headers = new Headers({ "x-forwarded-for": "203.0.113.4, 10.0.0.1", "x-real-ip": "198.51.100.2" });
  assert.equal(getTrustedClientIp(headers), "203.0.113.4");
});
test("falls back to a valid x-real-ip", () => {
  const headers = new Headers({ "x-forwarded-for": "spoofed", "x-real-ip": "198.51.100.2" });
  assert.equal(getTrustedClientIp(headers), "198.51.100.2");
});
test("returns null when neither address is valid", () => {
  assert.equal(getTrustedClientIp(new Headers({ "x-forwarded-for": "unknown" })), null);
});
