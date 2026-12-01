import { NextResponse, type NextRequest } from "next/server";
import { createClient } from "@/lib/supabase/server";

function loginError(request: NextRequest, message: string) {
  const url = new URL("/login", request.url);
  url.searchParams.set("error", message);
  return NextResponse.redirect(url);
}

export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get("code");
  const providerError = request.nextUrl.searchParams.get("error_description")
    || request.nextUrl.searchParams.get("error");

  if (providerError) {
    return loginError(request, providerError);
  }

  if (!code) {
    return loginError(request, "The sign-in or confirmation link could not be completed. Request a fresh link and try again.");
  }

  const supabase = await createClient();
  const { error } = await supabase.auth.exchangeCodeForSession(code);

  if (error) {
    console.error("OAuth callback session exchange failed:", error.message);
    return loginError(request, "Could not complete authentication. Please request a fresh link and try again.");
  }

  const { data: { user } } = await supabase.auth.getUser();

  if (!user) {
    return loginError(request, "Your session could not be verified. Please sign in again.");
  }

  const { data: profile } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .maybeSingle();

  const nextPath = request.nextUrl.searchParams.get("next");
  if (nextPath === "/reset-password") {
    return NextResponse.redirect(new URL("/reset-password", request.url));
  }
  return NextResponse.redirect(new URL(profile?.role === "admin" ? "/admin" : "/dashboard", request.url));
}
