import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { isSupabaseAdminConfigured } from "@/lib/supabase/env";
import { enforceRateLimits, getTrustedClientIp } from "@/lib/rate-limit";
import { HttpRequestError, isSameOriginRequest, readJsonRequest } from "@/lib/http";

const QUESTION_COUNTS = [10, 20, 40, 80] as const;
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
type StartBody = { subjectId?: unknown; questionCount?: unknown };

export async function POST(request: Request) {
  if (!isSameOriginRequest(request)) {
    return NextResponse.json({ error: "Cross-origin requests are not allowed." }, { status: 403 });
  }
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return NextResponse.json({ error: "Sign in to start a quiz." }, { status: 401 });

  let body: StartBody;
  try {
    body = await readJsonRequest<StartBody>(request, 2_048);
  } catch (error) {
    const status = error instanceof HttpRequestError ? error.status : 400;
    const message = error instanceof HttpRequestError ? error.message : "Invalid request body.";
    return NextResponse.json({ error: message }, { status });
  }
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    return NextResponse.json({ error: "Invalid request body." }, { status: 400 });
  }
  const subjectId = body.subjectId;
  const questionCount = body.questionCount;
  if (typeof subjectId !== "string" || !UUID_PATTERN.test(subjectId) ||
      typeof questionCount !== "number" ||
      !QUESTION_COUNTS.includes(questionCount as (typeof QUESTION_COUNTS)[number])) {
    return NextResponse.json({ error: "Choose a valid subject and quiz length." }, { status: 400 });
  }

  const { data: resumedSession, error: resumeError } = await supabase.rpc(
    "resume_quiz_session", { p_subject_id: subjectId }
  );
  if (resumeError) {
    console.error("Quiz session resume failed:", { code: resumeError.code });
    return NextResponse.json({ error: "Could not check your active quiz. Please retry." }, { status: 500 });
  }
  if (resumedSession && typeof resumedSession === "object" && "sessionId" in resumedSession) {
    return NextResponse.json({ ...resumedSession, resumed: true }, {
      headers: { "Cache-Control": "no-store" }
    });
  }

  if (!isSupabaseAdminConfigured()) {
    return NextResponse.json({ error: "Quiz sessions are not configured on the server." }, { status: 503 });
  }
  const ip = getTrustedClientIp(request.headers);
  const limits = [
    { namespace: "api:quiz-start:user", identifier: user.id, limit: 10, windowSeconds: 60 },
    ...(ip ? [{ namespace: "api:quiz-start:ip", identifier: ip, limit: 180, windowSeconds: 60 }] : [])
  ];
  try {
    if (!(await enforceRateLimits(limits))) {
      return NextResponse.json({ error: "Too many quiz requests. Please wait before trying again." }, { status: 429 });
    }
  } catch {
    return NextResponse.json({ error: "Security checks are temporarily unavailable. Please retry." }, { status: 503 });
  }

  try {
    const { data, error } = await createAdminClient().rpc("create_quiz_session", {
      p_user_id: user.id, p_subject_id: subjectId, p_question_count: questionCount
    });
    if (error) {
      console.error("Quiz session creation failed:", { code: error.code, message: error.message });
      if (error.code === "42501") return NextResponse.json({ error: "You are not authorized to start this quiz." }, { status: 403 });
      if (error.code === "22023") return NextResponse.json({ error: "Choose a valid subject and quiz length." }, { status: 400 });
      if (/limit reached|wait before starting/i.test(error.message)) return NextResponse.json({ error: "Quiz start limit reached. Please wait before trying again." }, { status: 429 });
      if (/not enough published questions/i.test(error.message)) return NextResponse.json({ error: "There are not enough eligible questions for this quiz length." }, { status: 409 });
      if (/subject is inactive or unavailable/i.test(error.message)) return NextResponse.json({ error: "This subject is currently unavailable." }, { status: 404 });
      return NextResponse.json({ error: "Could not create this quiz. Please retry." }, { status: 500 });
    }
    if (!data || typeof data !== "object" || !("sessionId" in data) || !("questions" in data)) {
      console.error("Quiz session RPC returned an invalid payload.");
      return NextResponse.json({ error: "Could not create this quiz." }, { status: 500 });
    }
    return NextResponse.json(data, { headers: { "Cache-Control": "no-store" } });
  } catch (error) {
    console.error("Quiz session service failed:", error);
    return NextResponse.json({ error: "Quiz service is temporarily unavailable." }, { status: 500 });
  }
}
