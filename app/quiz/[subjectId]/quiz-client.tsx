"use client";

import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { isSessionExpired } from "@/lib/quiz-session";

type OptionKey = "A" | "B" | "C" | "D";
type QuizQuestion = { id: string; question_text: string; options: { token: string; label: OptionKey; text: string }[] };
type SavedQuiz = {
  userId: string; subjectId: string; sessionId: string; expiresAt: number;
  questions: QuizQuestion[]; current: number; answers: Record<string, string>; questionCount: number;
};
type Props = { userId: string; subjectId: string; subjectName: string; availableQuestionCount: number };
const QUESTION_COUNTS = [10, 20, 40, 80] as const;

export default function QuizClient({ userId, subjectId, subjectName, availableQuestionCount }: Props) {
  const router = useRouter();
  const storageKey = useMemo(() => `cu-quiz:active:${userId}:${subjectId}`, [userId, subjectId]);
  const availableCounts = QUESTION_COUNTS.filter((count) => count <= availableQuestionCount);
  const [questionCount, setQuestionCount] = useState<number>(availableCounts[0] ?? 0);
  const [quizStarted, setQuizStarted] = useState(false);
  const [starting, setStarting] = useState(false);
  const [hydrated, setHydrated] = useState(false);
  const [sessionId, setSessionId] = useState("");
  const [expiresAt, setExpiresAt] = useState<number | null>(null);
  const [now, setNow] = useState(Date.now());
  const [quizQuestions, setQuizQuestions] = useState<QuizQuestion[]>([]);
  const [current, setCurrent] = useState(0);
  const [answers, setAnswers] = useState<Record<string, string>>({});
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState("");

  function clearSavedQuiz() {
    try { window.sessionStorage.removeItem(storageKey); } catch { /* storage unavailable */ }
  }

  useEffect(() => {
    try {
      const raw = window.sessionStorage.getItem(storageKey);
      if (raw) {
        const saved = JSON.parse(raw) as SavedQuiz;
        const valid = saved.userId === userId && saved.subjectId === subjectId &&
          typeof saved.sessionId === "string" && Number.isFinite(saved.expiresAt) &&
          !isSessionExpired(saved.expiresAt) && Array.isArray(saved.questions) &&
          saved.questions.length > 0 && saved.questions.every((question) =>
            typeof question.id === "string" && Array.isArray(question.options) &&
            question.options.length === 4 && question.options.every((option) =>
              typeof option.token === "string" && ["A", "B", "C", "D"].includes(option.label) &&
              typeof option.text === "string"
            )
          );
        if (valid) {
          setSessionId(saved.sessionId); setExpiresAt(saved.expiresAt);
          setQuizQuestions(saved.questions);
          setCurrent(Math.min(Math.max(saved.current, 0), saved.questions.length - 1));
          setAnswers(saved.answers && typeof saved.answers === "object" ? saved.answers : {});
          setQuestionCount(saved.questionCount); setQuizStarted(true);
        } else clearSavedQuiz();
      }
    } catch { clearSavedQuiz(); }
    finally { setHydrated(true); }
  }, [storageKey, userId, subjectId]);

  useEffect(() => {
    if (!quizStarted || !expiresAt) return;
    const tick = () => setNow(Date.now());
    tick();
    const interval = window.setInterval(tick, 1000);
    return () => window.clearInterval(interval);
  }, [quizStarted, expiresAt]);

  const remainingSeconds = expiresAt === null ? 0 : Math.max(0, Math.ceil((expiresAt - now) / 1000));

  useEffect(() => {
    if (!hydrated || !quizStarted || !sessionId || expiresAt === null) return;
    const saved: SavedQuiz = { userId, subjectId, sessionId, expiresAt, questions: quizQuestions, current, answers, questionCount };
    try { window.sessionStorage.setItem(storageKey, JSON.stringify(saved)); }
    catch { setError("This browser could not save quiz progress. Keep this tab open until submission."); }
  }, [hydrated, quizStarted, storageKey, userId, subjectId, sessionId, expiresAt, quizQuestions, current, answers, questionCount]);

  useEffect(() => {
    if (quizStarted && expiresAt !== null && remainingSeconds === 0) {
      clearSavedQuiz(); setQuizStarted(false); setSessionId(""); setExpiresAt(null);
      setQuizQuestions([]); setAnswers({}); setCurrent(0);
      setError("Your quiz session expired. Start a new quiz to continue.");
    }
  }, [quizStarted, expiresAt, remainingSeconds]);

  async function startQuiz() {
    if (starting || !hydrated ||
      !availableCounts.includes(questionCount as (typeof QUESTION_COUNTS)[number])) return;
    setStarting(true); setError("");
    try {
      const response = await fetch("/api/quiz/start", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ subjectId, questionCount })
      });
      const result = await response.json();
      if (!response.ok) { setError(result.error || "Could not start this quiz."); return; }

      const returnedCount = Array.isArray(result.questions) ? result.questions.length : 0;
      if (typeof result.sessionId !== "string" ||
          !QUESTION_COUNTS.includes(returnedCount as (typeof QUESTION_COUNTS)[number]) ||
          (!result.resumed && returnedCount !== questionCount)) {
        setError("The quiz server returned an incomplete question set. Please retry.");
        return;
      }
      const expiry = result.expiresAt ? Date.parse(result.expiresAt) : Date.now() + 2 * 60 * 60 * 1000;
      if (isSessionExpired(expiry)) { setError("The quiz session has expired. Please start again."); return; }
      setSessionId(result.sessionId); setExpiresAt(expiry);
      setQuizQuestions(result.questions as QuizQuestion[]); setCurrent(0); setAnswers({});
      setQuestionCount(returnedCount); setNow(Date.now()); setQuizStarted(true);
    } catch { setError("Network error. Please try again."); }
    finally { setStarting(false); }
  }

  async function submitQuiz() {
    if (submitting || !sessionId || Object.keys(answers).length !== quizQuestions.length) return;
    setSubmitting(true); setError("");
    try {
      const response = await fetch("/api/quiz/submit", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ sessionId, answers })
      });
      const result = await response.json();
      if (!response.ok) {
        if ([404, 409, 410].includes(response.status)) clearSavedQuiz();
        setError(result.error || "Could not submit this quiz.");
        return;
      }
      clearSavedQuiz();
      router.push("/result/" + result.attemptId);
    } catch { setError("Network error. Your answers remain saved in this tab. Retry submission."); }
    finally { setSubmitting(false); }
  }

  if (!hydrated) return (
    <section className="panel quiz-question" aria-live="polite">
      <div className="question-kicker">RESTORING YOUR SESSION</div>
      <h1>Checking saved quiz progress…</h1>
      <p className="muted">Your current attempt will be restored when available.</p>
    </section>
  );

  if (!quizStarted) return (
    <section className="panel quiz-question">
      <div className="quiz-top"><span className="eyebrow">{subjectName}</span><span>{availableQuestionCount} eligible questions available</span></div>
      <div className="question-kicker">CUSTOMIZE YOUR QUIZ</div>
      <h1>How many questions do you want to attempt?</h1>
      <p className="muted">Choose your quiz length. The server randomizes questions and options. An active attempt is resumed instead of consuming another start allowance.</p>
      <div role="radiogroup" aria-label="Number of questions" style={{ display: "grid", gridTemplateColumns: "repeat(4, minmax(0, 1fr))", gap: 12, margin: "24px 0" }}>
        {QUESTION_COUNTS.map((count) => {
          const disabled = count > availableQuestionCount;
          const selected = questionCount === count;
          return <button key={count} type="button" role="radio" aria-checked={selected} aria-label={count + " questions"}
            className={"button" + (selected ? "" : " button-quiet")} disabled={disabled || starting}
            onClick={() => setQuestionCount(count)} style={{ opacity: disabled ? 0.4 : 1, minWidth: 0 }}>{count}</button>;
        })}
      </div>
      {availableCounts.length === 0 && <p className="notice notice-error">At least 10 published questions with answer keys are required.</p>}
      {error && <div className="notice notice-error" role="alert">{error}</div>}
      <button className="button" type="button" onClick={startQuiz} disabled={starting || questionCount === 0}>
        {starting ? "Preparing quiz..." : "Start / resume quiz →"}
      </button>
    </section>
  );

  const question = quizQuestions[current];
  const answered = Object.keys(answers).length;
  const progress = Math.round(((current + 1) / quizQuestions.length) * 100);
  if (!question) return null;
  const timeLabel = [Math.floor(remainingSeconds / 3600), Math.floor((remainingSeconds % 3600) / 60), remainingSeconds % 60]
    .map((value) => String(value).padStart(2, "0")).join(":");

  return (
    <section className="panel quiz-question">
      <div className="quiz-top"><span className="eyebrow">{subjectName}</span><span>Question {current + 1} of {quizQuestions.length}</span></div>
      <div className="quiz-top"><span className="muted">{answered} answered</span><span aria-label="Time remaining" className="pill">Time left {timeLabel}</span></div>
      <div className="quiz-progress"><span style={{ width: progress + "%" }} /></div>
      <div className="question-kicker">SELECT ONE OPTION</div>
      <h1>{question.question_text}</h1>
      <div role="radiogroup" aria-label="Answer options">
        {question.options.map((option) => (
          <label className={"quiz-option" + (answers[question.id] === option.token ? " active" : "")} key={option.token}>
            <input type="radio" name={"question-" + question.id} value={option.token}
              checked={answers[question.id] === option.token}
              onChange={() => setAnswers((previous) => ({ ...previous, [question.id]: option.token }))} />
            <strong>{option.label}.</strong><span>{option.text}</span>
          </label>
        ))}
      </div>
      {error && <div className="notice notice-error" role="alert">{error}</div>}
      <div className="quiz-controls">
        <button className="button button-quiet" type="button" onClick={() => setCurrent((value) => Math.max(0, value - 1))}
          disabled={current === 0 || submitting}>Previous</button>
        {current < quizQuestions.length - 1 ? (
          <button className="button" type="button" onClick={() => setCurrent((value) => value + 1)} disabled={submitting}>Next question →</button>
        ) : (
          <button className="button" type="button" onClick={submitQuiz} disabled={submitting || answered !== quizQuestions.length}>
            {submitting ? "Submitting..." : "Submit quiz"}
          </button>
        )}
      </div>
      <p className="muted" style={{ marginTop: 16 }}>{answered} of {quizQuestions.length} answered. Answer every question to submit.</p>
    </section>
  );
}
