import Link from "next/link";
import { notFound } from "next/navigation";
import { requireUser } from "@/lib/auth";
import LocalDate from "@/components/local-date";
import { sortQuestionReview } from "@/lib/quiz-session";

type Props = { params: Promise<{ attemptId: string }> };
type ReviewRow = {
  id: string;
  question_text: string;
  question_index: number;
  is_correct: boolean;
  selected_option: string | null;
  selected_option_text: string | null;
  correct_answer: string | null;
};

export default async function ResultPage({ params }: Props) {
  const { attemptId } = await params;
  const { user, supabase } = await requireUser();
  const { data: attempt } = await supabase
    .from("quiz_attempts")
    .select("id, subject_id, score, correct_count, total_questions, completed_at")
    .eq("id", attemptId).eq("user_id", user.id).maybeSingle();
  if (!attempt) notFound();

  const [subjectResult, responsesResult, reviewResult] = await Promise.all([
    supabase.from("subjects").select("name").eq("id", attempt.subject_id).maybeSingle(),
    supabase.from("quiz_responses").select("question_id").eq("attempt_id", attempt.id),
    supabase.rpc("get_quiz_attempt_review", { p_attempt_id: attempt.id })
  ]);
  const reviewRows = sortQuestionReview((reviewResult.data ?? []) as ReviewRow[]);
  const resultsUnavailable = Boolean(responsesResult.error || reviewResult.error);
  const percentage = attempt.total_questions > 0
    ? Math.round((attempt.correct_count / attempt.total_questions) * 100) : 0;

  return (
    <main className="quiz-wrap">
      <div className="panel">
        <div className="eyebrow">QUIZ COMPLETED</div>
        <h1 className="page-heading" style={{ marginTop: 12 }}>{subjectResult.data?.name || "Quiz result"}</h1>
        <p className="page-subtitle">Your result has been saved to your account.</p>
        <div style={{ marginTop: 34 }}>
          <div className="result-score">{percentage}%</div>
          <p className="muted">Overall score</p>
        </div>
        <div className="result-metrics">
          <div className="metric"><strong>{attempt.correct_count}</strong><span>Correct</span></div>
          <div className="metric"><strong>{attempt.total_questions - attempt.correct_count}</strong><span>Incorrect</span></div>
          <div className="metric"><strong>{attempt.total_questions}</strong><span>Total questions</span></div>
        </div>
        <p className="muted">Completed <LocalDate value={attempt.completed_at} /></p>
        <div className="question-results">
          <div className="question-results-heading">
            <h2>Question results</h2>
            {!resultsUnavailable && <span>{reviewRows.filter((item) => item.is_correct).length} of {attempt.total_questions} correct</span>}
          </div>
          {resultsUnavailable || reviewRows.length === 0 ? (
            <div className="notice notice-error" role="status">
              Your score was saved, but the question-by-question results could not be loaded.
            </div>
          ) : (
            <ol className="question-results-list">
              {reviewRows.map((question, index) => (
                <li className={"question-result-item " + (question.is_correct ? "is-correct" : "is-incorrect")} key={question.id}>
                  <div className="question-result-topline">
                    <span className="question-result-number">Question {index + 1}</span>
                    <span className={"question-result-status " + (question.is_correct ? "status-correct" : "status-incorrect")}>
                      {question.is_correct ? "✓ Correct" : "✕ Incorrect"}
                    </span>
                  </div>
                  <h3>{question.question_text}</h3>
                  <div className="question-answer-details">
                    <p className="question-answer-line your-answer">
                      <strong>Your answer:</strong>{" "}
                      {question.selected_option_text
                        ? `${question.selected_option ? question.selected_option + ". " : ""}${question.selected_option_text}`
                        : "Not recorded for this attempt"}
                    </p>
                    {!question.is_correct && (
                      <p className="question-answer-line correct-answer">
                        <strong>Correct answer:</strong> {question.correct_answer || "Unavailable"}
                      </p>
                    )}
                  </div>
                </li>
              ))}
            </ol>
          )}
        </div>
        <div className="hero-actions">
          <Link className="button" href="/dashboard">Back to subjects</Link>
          <Link className="button button-quiet" href={"/quiz/" + attempt.subject_id}>Try again</Link>
        </div>
      </div>
    </main>
  );
}
