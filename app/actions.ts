"use server";

import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/env";
import { enforceRateLimits, getTrustedClientIp } from "@/lib/rate-limit";

async function enforceAuthRateLimit(
  flow: "signin" | "signup",
  email: string,
  ipLimit: number,
  accountLimit: number,
  windowSeconds: number
) {
  const ip = getTrustedClientIp(await headers());
  // Never rate-limit sign-in by email alone: that enables victim lockouts.
  // Pair the account bucket with the source IP and retain an independent IP ceiling.
  const rules = flow === "signin"
    ? ip ? [
        { namespace: "auth:signin:ip-email", identifier: ip + ":" + email.toLowerCase(), limit: accountLimit, windowSeconds },
        { namespace: "auth:signin:ip", identifier: ip, limit: ipLimit, windowSeconds }
      ] : []
    : [
        { namespace: "auth:signup:email", identifier: email.toLowerCase(), limit: accountLimit, windowSeconds },
        ...(ip ? [{ namespace: "auth:signup:ip", identifier: ip, limit: ipLimit, windowSeconds }] : [])
      ];

  try {
    return await enforceRateLimits(rules);
  } catch {
    redirect("/login?mode=" + flow + "&error=Security+checks+are+temporarily+unavailable");
  }
}

export async function signIn(formData: FormData) {
  if (!isSupabaseConfigured()) {
    redirect("/login?mode=signin&error=Add+your+Supabase+environment+variables");
  }

  const email = String(formData.get("email") || "").trim();
  const password = String(formData.get("password") || "");

  if (!email || email.length > 320 || !password || password.length > 1024) {
    redirect("/login?mode=signin&error=Enter+a+valid+email+and+password");
  }

  const allowed = await enforceAuthRateLimit("signin", email, 120, 20, 900);
  if (!allowed) {
    redirect("/login?mode=signin&error=Too+many+sign-in+attempts.+Wait+15+minutes+and+try+again");
  }

  const supabase = await createClient();
  const { data, error } = await supabase.auth.signInWithPassword({
    email,
    password
  });

  if (error || !data.user) {
    redirect("/login?mode=signin&error=" + encodeURIComponent(error?.message || "Login failed"));
  }

  const { data: profile } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", data.user.id)
    .single();

  redirect(profile?.role === "admin" ? "/admin" : "/dashboard");
}

export async function signUp(formData: FormData) {
  if (!isSupabaseConfigured()) {
    redirect("/login?mode=signup&error=Add+your+Supabase+environment+variables");
  }

  const fullName = String(formData.get("full_name") || "").trim();
  const email = String(formData.get("email") || "").trim();
  const password = String(formData.get("password") || "");

  if (!fullName || fullName.length > 120 || !email || email.length > 320 || password.length < 8 || password.length > 1024) {
    redirect("/login?mode=signup&error=Enter+your+name,+valid+email,+and+a+password+of+at+least+8+characters");
  }

  const allowed = await enforceAuthRateLimit("signup", email, 30, 5, 3600);
  if (!allowed) {
    redirect("/login?mode=signup&error=Too+many+registration+attempts.+Try+again+later");
  }

  const supabase = await createClient();
  const { error } = await supabase.auth.signUp({
    email,
    password,
    options: {
      data: { full_name: fullName },
      emailRedirectTo: process.env.NEXT_PUBLIC_SITE_URL
        ? process.env.NEXT_PUBLIC_SITE_URL + "/auth/callback"
        : undefined
    }
  });

  if (error) {
    redirect("/login?mode=signup&error=" + encodeURIComponent(error.message));
  }

  redirect("/login?mode=signin&message=Account+created.+Check+your+email+if+confirmation+is+enabled.");
}


export async function requestPasswordReset(formData: FormData) {
  if (!isSupabaseConfigured()) redirect("/forgot-password?error=Password+reset+is+not+configured");
  const email = String(formData.get("email") || "").trim();
  if (!email || email.length > 320) redirect("/forgot-password?error=Enter+a+valid+email+address");
  const ip = getTrustedClientIp(await headers());
  const resetRules = [
    { namespace: "auth:password-reset:email", identifier: email.toLowerCase(), limit: 3, windowSeconds: 3600 },
    ...(ip ? [{ namespace: "auth:password-reset:ip", identifier: ip, limit: 10, windowSeconds: 3600 }] : [])
  ];
  let allowed = false;
  try { allowed = await enforceRateLimits(resetRules); }
  catch { redirect("/forgot-password?error=Password+reset+is+temporarily+unavailable"); }
  if (!allowed) redirect("/forgot-password?message=If+the+account+exists,+a+reset+link+will+be+sent");

  const supabase = await createClient();
  const siteUrl = (process.env.NEXT_PUBLIC_SITE_URL || "http://localhost:3000").replace(/\/$/, "");
  await supabase.auth.resetPasswordForEmail(email, {
    redirectTo: siteUrl + "/auth/callback?next=%2Freset-password"
  });
  redirect("/forgot-password?message=If+the+account+exists,+a+reset+link+will+be+sent");
}

export async function updatePassword(formData: FormData) {
  if (!isSupabaseConfigured()) redirect("/login?error=Password+update+is+not+configured");
  const password = String(formData.get("password") || "");
  const confirmPassword = String(formData.get("confirm_password") || "");
  if (password.length < 8 || password.length > 1024 || password !== confirmPassword) {
    redirect("/reset-password?error=Passwords+must+match+and+contain+at+least+8+characters");
  }
  const supabase = await createClient();
  const { data: { user }, error: userError } = await supabase.auth.getUser();
  if (userError || !user) redirect("/login?error=Your+reset+session+is+invalid.+Request+a+new+link");
  const ip = getTrustedClientIp(await headers());
  const updateRules = [
    { namespace: "auth:password-update:user", identifier: user.id, limit: 5, windowSeconds: 900 },
    ...(ip ? [{ namespace: "auth:password-update:ip", identifier: ip, limit: 30, windowSeconds: 900 }] : [])
  ];
  let allowed = false;
  try { allowed = await enforceRateLimits(updateRules); }
  catch { redirect("/reset-password?error=Password+update+is+temporarily+unavailable"); }
  if (!allowed) redirect("/reset-password?error=Too+many+password+updates.+Try+again+later");
  const { error } = await supabase.auth.updateUser({ password });
  if (error) redirect("/reset-password?error=Could+not+update+password.+Request+a+new+link");
  redirect("/login?message=Password+updated.+Sign+in+with+your+new+password");
}

export async function signOut() {
  if (isSupabaseConfigured()) {
    const supabase = await createClient();
    await supabase.auth.signOut();
  }
  redirect("/");
}
