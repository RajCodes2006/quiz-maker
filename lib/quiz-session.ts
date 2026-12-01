export function isSessionExpired(expiresAt: string | number, now = Date.now()): boolean {
  const expiry = typeof expiresAt === "number" ? expiresAt : Date.parse(expiresAt);
  return !Number.isFinite(expiry) || expiry <= now;
}

export function sortQuestionReview<T extends { question_index: number }>(rows: T[]): T[] {
  return [...rows].sort((a, b) => a.question_index - b.question_index);
}
