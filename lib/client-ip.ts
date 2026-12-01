import { isIP } from "node:net";
type HeaderReader = Pick<Headers, "get">;
/** Vercel overwrites x-forwarded-for with the connecting client IP. */
export function getTrustedClientIp(source: HeaderReader): string | null {
  const forwarded = source.get("x-forwarded-for")?.split(",")[0]?.trim();
  const realIp = source.get("x-real-ip")?.trim();
  for (const candidate of [forwarded, realIp]) {
    if (candidate && isIP(candidate) !== 0) return candidate;
  }
  return null;
}
