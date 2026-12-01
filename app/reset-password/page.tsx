import Link from "next/link";
import { updatePassword } from "@/app/actions";
type Props = { searchParams: Promise<{ error?: string }> };
export default async function ResetPasswordPage({ searchParams }: Props) {
  const params = await searchParams;
  return (
    <main className="auth-wrap auth-wrap-standard">
      <section className="auth-card auth-card-standard">
        <aside className="auth-aside auth-aside-standard">
          <Link className="brand" href="/"><span className="brand-mark">CU</span><span>CU Quiz</span></Link>
          <div className="auth-aside-copy"><span className="eyebrow">SECURE YOUR ACCOUNT</span><h1>Choose a new password.</h1><p>Use a password you don’t use on other websites.</p></div>
          <div className="auth-aside-bottom"><span className="auth-aside-dot" /><span>CU Quiz · Chandigarh University</span></div>
        </aside>
        <section className="auth-content auth-content-standard">
          <div className="auth-content-heading"><span className="auth-section-label">NEW PASSWORD</span><h2>Reset password</h2><p>Enter your new password below.</p></div>
          {params.error && <div className="notice notice-error" role="alert">{params.error}</div>}
          <form action={updatePassword} className="auth-form">
            <div className="field"><label htmlFor="new-password">New password</label><input id="new-password" name="password" type="password" autoComplete="new-password" minLength={8} maxLength={1024} required /></div>
            <div className="field"><label htmlFor="confirm-password">Confirm new password</label><input id="confirm-password" name="confirm_password" type="password" autoComplete="new-password" minLength={8} maxLength={1024} required /></div>
            <button className="button auth-submit" type="submit">Update password →</button>
          </form>
          <div className="auth-panel-footer"><Link href="/login">Back to sign in</Link></div>
        </section>
      </section>
    </main>
  );
}
