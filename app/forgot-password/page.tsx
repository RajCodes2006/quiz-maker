import Link from "next/link";
import { requestPasswordReset } from "@/app/actions";
type Props = { searchParams: Promise<{ error?: string; message?: string }> };
export default async function ForgotPasswordPage({ searchParams }: Props) {
  const params = await searchParams;
  return (
    <main className="auth-wrap auth-wrap-standard">
      <section className="auth-card auth-card-standard">
        <aside className="auth-aside auth-aside-standard">
          <Link className="brand" href="/"><span className="brand-mark">CU</span><span>CU Quiz</span></Link>
          <div className="auth-aside-copy">
            <span className="eyebrow">ACCOUNT RECOVERY</span>
            <h1>Get back to practising.</h1>
            <p>Enter the email linked to your CU Quiz account. We’ll send a reset link when an account matches.</p>
          </div>
          <div className="auth-aside-bottom"><span className="auth-aside-dot" /><span>CU Quiz · Chandigarh University</span></div>
        </aside>
        <section className="auth-content auth-content-standard">
          <div className="auth-content-heading"><span className="auth-section-label">PASSWORD RESET</span><h2>Forgot your password?</h2><p>We’ll email you a secure reset link.</p></div>
          {params.error && <div className="notice notice-error" role="alert">{params.error}</div>}
          {params.message && <div className="notice" role="status">{params.message}</div>}
          <form action={requestPasswordReset} className="auth-form">
            <div className="field"><label htmlFor="reset-email">Email address</label><input id="reset-email" name="email" type="email" autoComplete="email" required maxLength={320} /></div>
            <button className="button auth-submit" type="submit">Send reset link →</button>
          </form>
          <div className="auth-panel-footer"><Link href="/login">Back to sign in</Link><Link href="/">Home</Link></div>
        </section>
      </section>
    </main>
  );
}
