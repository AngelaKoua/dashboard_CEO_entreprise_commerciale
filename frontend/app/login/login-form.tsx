"use client";

import { useRouter } from "next/navigation";
import { useState, useTransition } from "react";
import { signInDemo } from "@ceo/backend/actions/account";
import type { Dictionary, Locale } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/client";

const input =
  "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink outline-none placeholder:text-ink-3 focus:border-brand";

export type AuthNotice = "confirmed" | "link_expired" | "link_invalid";

export function LoginForm({ t, demoEnabled, locale, notice }: {
  t: Dictionary["auth"];
  demoEnabled: boolean;
  locale: Locale;
  notice?: AuthNotice;
}) {
  const router = useRouter();
  const [mode, setMode] = useState<"signin" | "signup">("signin");
  const [error, setError] = useState<string | null>(
    notice === "link_expired" ? t.linkExpired : notice === "link_invalid" ? t.linkInvalid : null,
  );
  const [info, setInfo] = useState<string | null>(notice === "confirmed" ? t.emailConfirmed : null);
  // Contrôlé : conserve l'e-mail après l'envoi du formulaire (utile pour « Renvoyer l'e-mail »)
  const [email, setEmail] = useState("");
  const [canResend, setCanResend] = useState(notice === "link_expired" || notice === "link_invalid");
  const [pending, startTransition] = useTransition();

  const emailRedirectTo = () => `${window.location.origin}/auth/confirm`;

  const submit = (formData: FormData) => {
    setError(null);
    setInfo(null);
    const password = String(formData.get("password"));
    startTransition(async () => {
      const supabase = createClient();
      if (mode === "signin") {
        const { error } = await supabase.auth.signInWithPassword({ email, password });
        if (error) {
          if (error.code === "email_not_confirmed") {
            setCanResend(true);
            return setError(t.emailNotConfirmed);
          }
          return setError(error.message);
        }
        router.push("/dashboard");
        router.refresh();
      } else {
        const { data, error } = await supabase.auth.signUp({
          email,
          password,
          options: {
            data: { full_name: String(formData.get("full_name") ?? ""), locale },
            emailRedirectTo: emailRedirectTo(),
          },
        });
        if (error) return setError(error.message);
        if (data.session) {
          router.push("/onboarding");
          router.refresh();
        } else {
          setInfo(t.checkEmail);
          setCanResend(true);
          setMode("signin");
        }
      }
    });
  };

  const resend = () => {
    setError(null);
    setInfo(null);
    if (!email) return setError(t.emailRequired);
    startTransition(async () => {
      const { error } = await createClient().auth.resend({ type: "signup", email, options: { emailRedirectTo: emailRedirectTo() } });
      if (error) return setError(error.message);
      setInfo(t.resent);
    });
  };

  const demo = () => {
    setError(null);
    startTransition(async () => {
      const res = await signInDemo();
      if (res?.error) setError(res.error);
    });
  };

  return (
    <div>
      <h1 className="text-xl font-semibold tracking-tight text-ink">{mode === "signin" ? t.title : t.signUpTitle}</h1>

      <form action={submit} className="mt-6 space-y-3">
        {mode === "signup" && (
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-ink-2">{t.fullName}</span>
            <input name="full_name" autoComplete="name" className={input} />
          </label>
        )}
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.email}</span>
          <input
            name="email"
            type="email"
            required
            autoComplete="email"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            className={input}
          />
        </label>
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.password}</span>
          <input
            name="password"
            type="password"
            required
            minLength={6}
            autoComplete={mode === "signin" ? "current-password" : "new-password"}
            className={input}
          />
        </label>

        {error && (
          <p role="alert" className="rounded-md bg-critical/10 px-3 py-2 text-sm text-critical-text">
            {error}
          </p>
        )}
        {info && <p className="rounded-md bg-good/10 px-3 py-2 text-sm text-good-text">{info}</p>}

        <button
          type="submit"
          disabled={pending}
          className="w-full rounded-lg bg-brand px-3 py-2 text-sm font-semibold text-white transition-opacity hover:opacity-90 disabled:opacity-60"
        >
          {mode === "signin" ? t.signIn : t.signUp}
        </button>

        {canResend && mode === "signin" && (
          <button
            type="button"
            onClick={resend}
            disabled={pending}
            className="w-full text-center text-sm font-medium text-brand hover:underline disabled:opacity-60"
          >
            {t.resend}
          </button>
        )}
      </form>

      <p className="mt-4 text-center text-sm text-ink-3">
        {mode === "signin" ? t.noAccount : t.haveAccount}{" "}
        <button type="button" className="font-medium text-brand hover:underline" onClick={() => setMode(mode === "signin" ? "signup" : "signin")}>
          {mode === "signin" ? t.signUpTitle : t.signIn}
        </button>
      </p>

      {demoEnabled && (
        <>
          <div className="my-6 flex items-center gap-3 text-xs text-ink-3">
            <span className="h-px flex-1 bg-line" />
            {t.or}
            <span className="h-px flex-1 bg-line" />
          </div>
          <button
            type="button"
            onClick={demo}
            disabled={pending}
            className="w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm font-semibold text-ink hover:bg-surface-2 disabled:opacity-60"
          >
            {t.demo}
          </button>
          <p className="mt-2 text-center text-xs text-ink-3">{t.demoHint}</p>
        </>
      )}
    </div>
  );
}
