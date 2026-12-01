import "server-only";

import { createHash } from "node:crypto";
import { getTrustedClientIp } from "@/lib/client-ip";
export { getTrustedClientIp } from "@/lib/client-ip";
import { headers } from "next/headers";
import { createAdminClient } from "@/lib/supabase/admin";

export type RateLimitRule = {
  namespace: string;
  identifier: string;
  limit: number;
  windowSeconds: number;
};


function bucketKey(namespace: string, identifier: string): string {
  const digest = createHash("sha256")
    .update(namespace + ":" + identifier)
    .digest("hex");
  return namespace + ":" + digest;
}

/**
 * Checks limits in the database so counters are shared across Vercel instances.
 * Database errors fail closed; the caller should return an unavailable response.
 */
export async function enforceRateLimits(rules: RateLimitRule[]): Promise<boolean> {
  if (rules.length === 0) return true;

  const admin = createAdminClient();

  const startedAt = performance.now();
  const results = await Promise.all(
    rules.map(async (rule) => {
      const { data, error } = await admin.rpc("consume_api_rate_limit", {
        p_bucket_key: bucketKey(rule.namespace, rule.identifier),
        p_limit: rule.limit,
        p_window_seconds: rule.windowSeconds
      });
      return { allowed: data === true, error };
    })
  );

  const failed = results.find((result) => result.error);
  if (failed?.error) {
    console.error("Rate-limit service failed:", { code: failed.error.code });
    throw new Error("Rate limiting is unavailable.");
  }

  console.info("[rate-limit] checks completed", {
    ruleCount: rules.length,
    durationMs: Number((performance.now() - startedAt).toFixed(1))
  });

  return results.every((result) => result.allowed);
}

export async function getCurrentRequestIp(): Promise<string | null> {
  return getTrustedClientIp(await headers());
}
