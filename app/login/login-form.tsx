"use client";

import { useRouter } from "next/navigation";
import { useState, useTransition } from "react";
import { signInDemo } from "@/lib/actions";
import type { Dictionary, Locale } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/client";

const input =
  "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink outline-none placeholder:text-ink-3 focus:border-brand";

export function LoginForm({ t, demoEnabled, locale }: { t: Dictionary["auth"]; demoEnabled: boolean; locale: Locale }) {
  const router = useRouter();
  const [mode, setMode] = useState<"signin" | "signup">("signin");
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const submit = (formData: FormData) => {
    setError(null);
    setInfo(null);
    const email = String(formData.get("email"));
    const password = String(formData.get("password"));
    startTransition(async () => {
      const supabase = createClient();
      if (mode === "signin") {
        const { error } = await supabase.auth.signInWithPassword({ email, password });
        if (error) return setError(error.message);
        router.push("/dashboard");
        router.refresh();
      } else {
        const { data, error } = await supabase.auth.signUp({
          email,
          password,
          options: {
            data: { full_name: String(formData.get("full_name") ?? ""), locale },
            emailRedirectTo: `${window.location.origin}/auth/callback`,
          },
        });
        if (error) return setError(error.message);
        if (data.session) {
          router.push("/onboarding");
          router.refresh();
        } else {
          setInfo(t.checkEmail);
          setMode("signin");
        }
      }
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
          <input name="email" type="email" required autoComplete="email" className={input} />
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
